import Foundation
import Network

/// Holds an IMAP IDLE connection to Gmail so new mail (and flag changes) push
/// instantly instead of waiting for the poll. Best-effort: on any error it
/// reconnects with backoff, and the periodic poll stays as a backstop. Ported
/// from Caelis `src-tauri/src/mail/idle.rs`.
final class GmailIdle: @unchecked Sendable {
    private let email: String
    private let onChange: @Sendable () -> Void
    private static let queue = DispatchQueue(label: "boxtty.imap.idle")

    private var conn: NWConnection?          // all access confined to `Self.queue`
    private var running = false
    private var buffer = Data()              // only touched by the single loop task
    private var tag = 0

    init(email: String, onChange: @escaping @Sendable () -> Void) {
        self.email = email
        self.onChange = onChange
    }

    func start() {
        guard !running else { return }
        running = true
        Task.detached { [weak self] in await self?.loop() }
    }

    func stop() {
        running = false
        cancelConn()
    }

    // ── conn access (serialized on Self.queue to avoid a cross-thread ARC race) ──
    private func setConn(_ c: NWConnection?) { Self.queue.sync { conn = c } }
    private func currentConn() -> NWConnection? { Self.queue.sync { conn } }
    private func cancelConn() { Self.queue.sync { conn?.cancel(); conn = nil } }

    // ── reconnect loop ────────────────────────────────────────────────────
    private func loop() async {
        var backoff: UInt64 = 2
        while running {
            do {
                try await session()
                backoff = 2
            } catch {
                if !running { break }
                try? await Task.sleep(nanoseconds: backoff * 1_000_000_000)
                backoff = min(backoff * 2, 60)
            }
            cancelConn(); buffer.removeAll()
        }
    }

    /// One connected session: auth, SELECT INBOX, then IDLE until a change,
    /// the connection drops, or a ~25-min refresh fires (to renew the token).
    private func session() async throws {
        let token = try await GmailAuth.accessToken(for: email)
        try await openTLS()
        _ = try await readLine()                                  // server greeting
        try await command("AUTHENTICATE XOAUTH2 \(Self.xoauth2(user: email, token: token))")
        try await command("SELECT INBOX")

        // force the session to recycle before the access token expires
        let refresh = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 25 * 60 * 1_000_000_000)
            self?.cancelConn()
        }
        defer { refresh.cancel() }

        while running {
            let t = nextTag()
            try send("\(t) IDLE")
            while true { let l = try await readLine(); if l.hasPrefix("+") { break } }   // "+ idling"
            var changed = false
            while running {
                let l = try await readLine()
                if Self.isChangeNotification(l) { changed = true; break }
            }
            try send("DONE")
            while true { let l = try await readLine(); if l.hasPrefix("\(t) ") { break } }
            if changed { onChange() }
        }
    }

    // ── IMAP helpers ──────────────────────────────────────────────────────
    private func nextTag() -> String { tag += 1; return "a\(tag)" }

    private func command(_ cmd: String) async throws {
        let t = nextTag()
        try send("\(t) \(cmd)")
        while true {
            let l = try await readLine()
            if l.hasPrefix("\(t) ") {
                if l.uppercased().contains(" OK") { return }
                throw AuthError.token("imap: \(l)")
            }
        }
    }

    private func send(_ line: String) throws {
        guard let c = currentConn() else { throw CancellationError() }
        c.send(content: (line + "\r\n").data(using: .utf8), completion: .contentProcessed { _ in })
    }

    private func readLine() async throws -> String {
        let crlf = Data([13, 10])
        while true {
            if let r = buffer.firstRange(of: crlf) {
                let line = buffer.subdata(in: buffer.startIndex..<r.lowerBound)
                buffer.removeSubrange(buffer.startIndex..<r.upperBound)
                return String(data: line, encoding: .utf8) ?? ""
            }
            buffer.append(try await recv())
        }
    }

    private func recv() async throws -> Data {
        guard let c = currentConn() else { throw CancellationError() }
        return try await withCheckedThrowingContinuation { cont in
            c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, err in
                if let err { cont.resume(throwing: err); return }
                if let data, !data.isEmpty { cont.resume(returning: data); return }
                cont.resume(throwing: CancellationError())   // EOF / closed
            }
        }
    }

    private func openTLS() async throws {
        let params = NWParameters(tls: NWProtocolTLS.Options())
        let c = NWConnection(host: "imap.gmail.com", port: 993, using: params)
        setConn(c)
        let lock = NSLock()
        var resumed = false
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            c.stateUpdateHandler = { st in
                lock.lock(); defer { lock.unlock() }
                if resumed { return }
                switch st {
                case .ready:           resumed = true; cont.resume()
                case .failed(let e):   resumed = true; cont.resume(throwing: e)
                case .waiting(let e):  resumed = true; cont.resume(throwing: e)   // no connectivity ⇒ fail into backoff, don't hang
                case .cancelled:       resumed = true; cont.resume(throwing: CancellationError())
                default: break
                }
            }
            c.start(queue: Self.queue)
        }
        c.stateUpdateHandler = { _ in }
    }

    // ── pure helpers (covered by selfcheck) ───────────────────────────────
    /// XOAUTH2 SASL initial response, base64-encoded.
    static func xoauth2(user: String, token: String) -> String {
        let s = "user=\(user)\u{01}auth=Bearer \(token)\u{01}\u{01}"
        return Data(s.utf8).base64EncodedString()
    }
    /// An untagged IMAP response signalling the mailbox changed.
    static func isChangeNotification(_ line: String) -> Bool {
        guard line.hasPrefix("*") else { return false }
        let up = line.uppercased()
        return up.contains("EXISTS") || up.contains("EXPUNGE") || up.contains("RECENT") || up.contains("FETCH")
    }
}
