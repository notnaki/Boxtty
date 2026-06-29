import Foundation
import Network
import CryptoKit
import AppKit

enum AuthError: Error { case noCreds, listener, noCode, token(String) }

struct GoogleCreds {
    let clientId: String
    let clientSecret: String
    static func load() -> GoogleCreds? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/boxtty/oauth.toml")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let kv = Config.parseTOML(text)
        guard let id = kv["client_id"], !id.isEmpty, let secret = kv["client_secret"] else { return nil }
        return GoogleCreds(clientId: id, clientSecret: secret)
    }
}

struct OAuthTokens: Codable {
    var accessToken: String
    var refreshToken: String?
    var expiry: Date
    var isExpired: Bool { Date() >= expiry.addingTimeInterval(-60) }

    private static var dir: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/boxtty") }
    static var legacyURL: URL { dir.appendingPathComponent("tokens.json") }
    static func safe(_ email: String) -> String { email.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "..", with: "_") }
    static func url(_ email: String) -> URL { dir.appendingPathComponent("tokens-\(safe(email)).json") }
    static func load(_ email: String) -> OAuthTokens? {
        guard let d = try? Data(contentsOf: url(email)) else { return nil }
        return try? JSONDecoder().decode(OAuthTokens.self, from: d)
    }
    static func loadLegacy() -> OAuthTokens? {
        guard let d = try? Data(contentsOf: legacyURL) else { return nil }
        return try? JSONDecoder().decode(OAuthTokens.self, from: d)
    }
    func save(_ email: String) {
        try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(self) { try? d.write(to: Self.url(email)) }
    }
    static func clear(_ email: String) { try? FileManager.default.removeItem(at: url(email)) }
}

/// The list of connected account emails (multi-account).
enum ConnectedAccounts {
    static var url: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/boxtty/accounts.json") }
    static func load() -> [String] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: d)) ?? []
    }
    static func save(_ emails: [String]) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(emails) { try? d.write(to: url) }
    }
    static func add(_ email: String) { var l = load(); if !l.contains(email) { l.append(email); save(l) } }
    static func remove(_ email: String) { save(load().filter { $0 != email }) }
}

private extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

enum GmailAuth {
    static let redirect = "http://127.0.0.1:8000"
    static let scope = "https://mail.google.com/ openid email"
    static var accounts: [String] { ConnectedAccounts.load() }
    static var isConnected: Bool { !accounts.isEmpty || OAuthTokens.loadLegacy() != nil }

    /// Run the OAuth flow, store tokens under the resolved email, register the account. Returns the email.
    static func connect() async throws -> String {
        guard let creds = GoogleCreds.load() else { throw AuthError.noCreds }
        let verifier = pkceVerifier()
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        c.queryItems = [
            .init(name: "client_id", value: creds.clientId),
            .init(name: "redirect_uri", value: redirect),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: scope),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "access_type", value: "offline"),
            .init(name: "prompt", value: "consent"),
        ]
        let catcher = Loopback()
        try catcher.start()
        if let url = c.url { NSWorkspace.shared.open(url) }
        let code = try await catcher.code()
        let tokens = try await exchange(code: code, verifier: verifier, creds: creds)
        let email = try await userEmail(token: tokens.accessToken)
        guard email.contains("@") else { throw AuthError.token("could not resolve account email") }
        tokens.save(email)
        ConnectedAccounts.add(email)
        return email
    }

    static func userEmail(token: String) async throws -> String {
        var req = URLRequest(url: URL(string: "https://openidconnect.googleapis.com/v1/userinfo")!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (d, _) = try await URLSession.shared.data(for: req)
        struct U: Decodable { let email: String? }
        return (try? JSONDecoder().decode(U.self, from: d))?.email ?? "gmail"
    }

    static func accessToken(for email: String, forceRefresh: Bool = false) async throws -> String {
        // Legacy fallback only pre-migration (no per-account files yet) — otherwise account B could
        // pick up account A's leftover legacy token.
        let stored = OAuthTokens.load(email) ?? (accounts.isEmpty ? OAuthTokens.loadLegacy() : nil)
        guard var t = stored else { throw AuthError.token("not connected") }
        if t.isExpired || forceRefresh {
            // must refresh, but can't ⇒ surface it instead of handing back a dead token that 401s every call
            guard let rt = t.refreshToken, let creds = GoogleCreds.load() else { throw AuthError.token("session expired — reconnect the account") }
            t = try await refresh(rt, creds); t.save(email)
        }
        return t.accessToken
    }

    static func disconnect(_ email: String) { OAuthTokens.clear(email); ConnectedAccounts.remove(email) }
    static func disconnectAll() {
        for e in accounts { OAuthTokens.clear(e) }
        ConnectedAccounts.save([])
        try? FileManager.default.removeItem(at: OAuthTokens.legacyURL)
    }
    /// Migrate a pre-multi-account tokens.json into the per-account scheme (run once on launch).
    static func migrateLegacyIfNeeded() async {
        guard accounts.isEmpty, var t = OAuthTokens.loadLegacy() else { return }
        if t.isExpired, let rt = t.refreshToken, let creds = GoogleCreds.load() { t = (try? await refresh(rt, creds)) ?? t }
        // Don't finalize on a failed email lookup — that permanently mislabels the account "gmail"
        // (breaks IMAP IDLE auth + send From). Bail and retry next launch; legacy file stays put.
        guard let email = try? await userEmail(token: t.accessToken), email.contains("@") else { return }
        t.save(email); ConnectedAccounts.add(email)
        try? FileManager.default.removeItem(at: OAuthTokens.legacyURL)
    }

    private static func pkceVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 64)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64URL
    }

    private struct TokenResp: Decodable {
        let access_token: String; let refresh_token: String?; let expires_in: Double
    }

    private static func post(form: [String: String]) async throws -> OAuthTokens {
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var comps = URLComponents()
        comps.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
        req.httpBody = comps.percentEncodedQuery?.data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw AuthError.token(String(data: data, encoding: .utf8) ?? "token error")
        }
        let r = try JSONDecoder().decode(TokenResp.self, from: data)
        return OAuthTokens(accessToken: r.access_token, refreshToken: r.refresh_token,
                           expiry: Date().addingTimeInterval(r.expires_in))
    }

    private static func exchange(code: String, verifier: String, creds: GoogleCreds) async throws -> OAuthTokens {
        try await post(form: ["code": code, "client_id": creds.clientId, "client_secret": creds.clientSecret,
                              "redirect_uri": redirect, "grant_type": "authorization_code", "code_verifier": verifier])
    }
    private static func refresh(_ refreshToken: String, _ creds: GoogleCreds) async throws -> OAuthTokens {
        var t = try await post(form: ["refresh_token": refreshToken, "client_id": creds.clientId,
                                      "client_secret": creds.clientSecret, "grant_type": "refresh_token"])
        if t.refreshToken == nil { t.refreshToken = refreshToken }
        return t
    }
}

private final class Loopback: @unchecked Sendable {
    private var listener: NWListener?
    private var cont: CheckedContinuation<String, Error>?
    private var done = false

    func start() throws {
        let l = try NWListener(using: .tcp, on: 8000)
        listener = l
        l.newConnectionHandler = { [weak self] conn in
            conn.start(queue: .main)
            conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, _, _ in
                let req = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                let firstLine = req.split(separator: "\r\n").first.map(String.init) ?? ""
                let body = "<html><body style='font-family:-apple-system;background:#13161c;color:#ebeff4;text-align:center;padding-top:80px'><h2>boxtty connected</h2><p>You can close this tab.</p></body></html>"
                let resp = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nConnection: close\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
                conn.send(content: resp.data(using: .utf8), completion: .contentProcessed { _ in conn.cancel() })
                self?.finish(Self.parseCode(firstLine))
            }
        }
        l.start(queue: .main)
    }
    func code() async throws -> String {
        try await withCheckedThrowingContinuation { c in self.cont = c }
    }
    private func finish(_ code: String?) {
        guard !done else { return }
        done = true
        listener?.cancel()
        if let code { cont?.resume(returning: code) } else { cont?.resume(throwing: AuthError.noCode) }
        cont = nil
    }
    private static func parseCode(_ line: String) -> String? {
        guard let path = line.split(separator: " ").dropFirst().first else { return nil }
        guard let comps = URLComponents(string: "http://localhost" + path) else { return nil }
        return comps.queryItems?.first { $0.name == "code" }?.value
    }
}
