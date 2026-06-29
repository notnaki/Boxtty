import Foundation

/// Multi-account router. Wraps one GmailSource per account and presents them as a single
/// MailSource: thread/message gmail ids are prefixed with the account id ("<id>\u{1}<gid>")
/// so every action, body fetch and attachment download routes back to the owning account.
final class AggregateSource: MailSource, @unchecked Sendable {
    let label = "gmail"
    private let sources: [(id: Int, src: GmailSource)]

    init(_ s: [(Int, GmailSource)]) { sources = s.map { (id: $0.0, src: $0.1) } }
    private func src(_ id: Int) -> GmailSource? { sources.first { $0.id == id }?.src }

    static func prefix(_ id: Int, _ g: String) -> String { "\(id)\u{1}\(g)" }
    static func split(_ p: String) -> (Int, String)? {
        guard let r = p.range(of: "\u{1}"), let a = Int(p[..<r.lowerBound]) else { return nil }
        return (a, String(p[r.upperBound...]))
    }
    private static func prefixThread(_ t: MailThread, _ id: Int) -> MailThread {
        var x = t; if let g = t.gmailId { x.gmailId = prefix(id, g) }; return x
    }

    // ── fan-out reads ─────────────────────────────────────────────────────
    private func fanout(_ each: @escaping (GmailSource) async -> [MailThread]) async -> [MailThread] {
        var out: [MailThread] = []
        await withTaskGroup(of: [MailThread].self) { g in
            for (id, s) in sources { g.addTask { (await each(s)).map { Self.prefixThread($0, id) } } }
            for await ts in g { out.append(contentsOf: ts) }
        }
        return out.sorted { $0.date > $1.date }
    }
    func loadThreads() async throws -> [MailThread] { await fanout { (try? await $0.loadThreads()) ?? [] } }
    func loadOlder(query: String, beforeEpoch: Int, max: Int) async throws -> [MailThread] {
        await fanout { (try? await $0.loadOlder(query: query, beforeEpoch: beforeEpoch, max: max)) ?? [] }
    }
    func searchThreads(_ query: String) async throws -> [MailThread] { await fanout { (try? await $0.searchThreads(query)) ?? [] } }

    func messages(for thread: MailThread) async throws -> [Message] {
        guard let pg = thread.gmailId, let (id, real) = Self.split(pg), let s = src(id) else { return [] }
        var t = thread; t.gmailId = real
        let msgs = try await s.messages(for: t)
        return msgs.map { var m = $0; if let gm = m.gmailMessageId { m.gmailMessageId = Self.prefix(id, gm) }; return m }
    }
    func attachmentData(messageId: String, attachmentId: String) async throws -> Data {
        guard let (id, real) = Self.split(messageId), let s = src(id) else { return Data() }
        return try await s.attachmentData(messageId: real, attachmentId: attachmentId)
    }

    // ── routed actions ────────────────────────────────────────────────────
    private func route(_ pg: String, _ op: (GmailSource, String) async throws -> Void) async throws {
        guard let (id, real) = Self.split(pg), let s = src(id) else { return }
        try await op(s, real)
    }
    func setRead(_ g: String, _ r: Bool) async throws { try await route(g) { try await $0.setRead($1, r) } }
    func setStarred(_ g: String, _ v: Bool) async throws { try await route(g) { try await $0.setStarred($1, v) } }
    func archive(_ g: String) async throws { try await route(g) { try await $0.archive($1) } }
    func unarchive(_ g: String) async throws { try await route(g) { try await $0.unarchive($1) } }
    func trash(_ g: String) async throws { try await route(g) { try await $0.trash($1) } }
    func untrash(_ g: String) async throws { try await route(g) { try await $0.untrash($1) } }
    func markSpam(_ g: String) async throws { try await route(g) { try await $0.markSpam($1) } }
    func deleteThread(_ g: String) async throws { try await route(g) { try await $0.deleteThread($1) } }
    func applyLabel(_ g: String, name: String) async throws { try await route(g) { try await $0.applyLabel($1, name: name) } }
    func removeLabel(_ g: String, labelId: String) async throws { try await route(g) { try await $0.removeLabel($1, labelId: labelId) } }
    func accountLabelNames() async throws -> [Int: [String: String]] {
        var out: [Int: [String: String]] = [:]
        for (_, src) in sources { if let m = try? await src.accountLabelNames() { out.merge(m) { a, _ in a } } }
        return out
    }

    func send(_ msg: Outgoing) async throws { try await dispatch(msg) { try await $0.send($1) } }
    func saveDraft(_ msg: Outgoing) async throws { try await dispatch(msg) { try await $0.saveDraft($1) } }
    private func dispatch(_ msg: Outgoing, _ op: (GmailSource, Outgoing) async throws -> Void) async throws {
        var m = msg
        if let tid = msg.threadId, let (id, real) = Self.split(tid), let s = src(id) {
            m.threadId = real; m.from = s.accountEmail            // reply ⇒ send from the thread's account
            try await op(s, m); return
        }
        m.threadId = nil
        let s = sources.first { $0.src.accountEmail.lowercased() == msg.from.lowercased() }?.src ?? sources.first?.src
        if let s { m.from = s.accountEmail; try await op(s, m) }
    }

    func markAllInboxRead() async throws { for (_, s) in sources { try? await s.markAllInboxRead() } }
    func inboxUnreadCount() async throws -> Int? {
        var sum = 0, any = false
        for (_, s) in sources { if let n = try? await s.inboxUnreadCount() { sum += n; any = true } }
        return any ? sum : nil
    }

    // ── composite history cursor across accounts ──────────────────────────
    func currentHistoryId() async throws -> String? {
        var parts: [String] = []
        for (id, s) in sources { if let h = try? await s.currentHistoryId() { parts.append("\(id)=\(h)") } }
        return parts.isEmpty ? nil : parts.joined(separator: ";")
    }
    func changesSince(_ composite: String) async throws -> (changed: Bool, newHistoryId: String?) {
        let map = Dictionary(uniqueKeysWithValues: composite.split(separator: ";").compactMap { p -> (Int, String)? in
            let kv = p.split(separator: "="); guard kv.count == 2, let a = Int(kv[0]) else { return nil }
            return (a, String(kv[1]))
        })
        var changed = false; var parts: [String] = []
        for (id, s) in sources {
            if let h = map[id] {
                let r: (changed: Bool, newHistoryId: String?) = (try? await s.changesSince(h)) ?? (true, nil)
                if r.changed { changed = true }
                if let nh = r.newHistoryId { parts.append("\(id)=\(nh)") }
                else if let fresh = try? await s.currentHistoryId() { parts.append("\(id)=\(fresh)") }  // cursor expired ⇒ re-baseline so we don't full-reload every poll
            } else {                                  // a newly-added account ⇒ force a full sync
                changed = true
                if let nh = try? await s.currentHistoryId() { parts.append("\(id)=\(nh)") }
            }
        }
        return (changed, parts.isEmpty ? nil : parts.joined(separator: ";"))
    }
}
