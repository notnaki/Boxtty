import Foundation

struct GmailSource: MailSource {
    let label = "gmail"
    private let base = "https://gmail.googleapis.com/gmail/v1/users/me/"

    private func request(_ path: String, method: String = "GET", json: [String: Any]? = nil) async throws -> Data {
        let token = try await GmailAuth.accessToken()
        var req = URLRequest(url: URL(string: base + path)!)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let json {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
            throw AuthError.token("gmail \(h.statusCode): \(String(data: data, encoding: .utf8) ?? "")")
        }
        return data
    }

    private struct ThreadList: Decodable { let threads: [Ref]?; struct Ref: Decodable { let id: String } }
    private struct GThread: Decodable { let id: String; let messages: [GMessage] }
    private struct GMessage: Decodable {
        let internalDate: String?; let snippet: String?; let labelIds: [String]?; let payload: GPayload?
    }
    private struct GPayload: Decodable {
        let headers: [GHeader]?; let mimeType: String?; let body: GBody?; let parts: [GPayload]?
    }
    private struct GHeader: Decodable { let name: String; let value: String }
    private struct GBody: Decodable { let data: String? }

    func loadThreads() async throws -> [MailThread] {
        var ids = Set<String>()
        for q in ["INBOX&maxResults=30", "SENT&maxResults=15", "DRAFT&maxResults=15"] {
            if let data = try? await request("threads?labelIds=\(q)"),
               let list = try? JSONDecoder().decode(ThreadList.self, from: data) {
                (list.threads ?? []).forEach { ids.insert($0.id) }
            }
        }
        var out: [MailThread] = []
        try await withThrowingTaskGroup(of: MailThread?.self) { group in
            for id in ids { group.addTask { try? await self.summary(id) } }
            for try await t in group { if let t { out.append(t) } }
        }
        return out.sorted { $0.date > $1.date }
    }

    private func summary(_ gid: String) async throws -> MailThread {
        let data = try await request("threads/\(gid)?format=metadata&metadataHeaders=From&metadataHeaders=Subject&metadataHeaders=Date&metadataHeaders=To")
        let gt = try JSONDecoder().decode(GThread.self, from: data)
        let msgs = gt.messages
        let last = msgs.last
        let headers = last?.payload?.headers ?? []
        func header(_ n: String) -> String { headers.first { $0.name.lowercased() == n }?.value ?? "" }
        func hasLabel(_ l: String) -> Bool { msgs.contains { $0.labelIds?.contains(l) ?? false } }
        let subject = header("subject")
        let isDraft = hasLabel("DRAFT")
        let isSent = hasLabel("SENT") && !hasLabel("INBOX") && !isDraft
        let display = (isSent || isDraft) ? Self.displayName(header("to")) : Self.displayName(header("from"))
        return MailThread(
            id: Self.stableId(gid), accountId: 1,
            sender: display.isEmpty ? "(no recipient)" : display,
            subject: subject.isEmpty ? "(no subject)" : subject,
            snippet: (last?.snippet ?? "").decodingHTMLEntities,
            date: Self.date(last?.internalDate),
            unread: hasLabel("UNREAD"), starred: hasLabel("STARRED"),
            messageCount: msgs.count, outbound: isSent, draft: isDraft, gmailId: gid)
    }

    func messages(for thread: MailThread) async throws -> [Message] {
        guard let gid = thread.gmailId else { return [] }
        let data = try await request("threads/\(gid)?format=full")
        let gt = try JSONDecoder().decode(GThread.self, from: data)
        return Array(gt.messages.reversed()).enumerated().map { i, m in
            let headers = m.payload?.headers ?? []
            func header(_ n: String) -> String { headers.first { $0.name.lowercased() == n }?.value ?? "" }
            let from = header("from")
            return Message(id: thread.id &* 100 &+ i, threadId: thread.id,   // &ops: gmail ids are huge, avoid overflow
                from: Self.displayName(from), fromEmail: Self.email(from),
                to: [Self.displayName(header("to"))].filter { !$0.isEmpty },
                date: Self.date(m.internalDate),
                bodyText: Self.plainText(m.payload) ?? (m.snippet ?? "").decodingHTMLEntities,
                html: Self.htmlPart(m.payload))
        }
    }

    func setRead(_ gid: String, _ read: Bool) async throws { try await label(gid, read ? "removeLabelIds" : "addLabelIds", "UNREAD") }
    func setStarred(_ gid: String, _ s: Bool) async throws { try await label(gid, s ? "addLabelIds" : "removeLabelIds", "STARRED") }
    func archive(_ gid: String) async throws { try await label(gid, "removeLabelIds", "INBOX") }
    func trash(_ gid: String) async throws { _ = try await request("threads/\(gid)/trash", method: "POST", json: [:]) }
    private func label(_ gid: String, _ key: String, _ value: String) async throws {
        _ = try await request("threads/\(gid)/modify", method: "POST", json: [key: [value]])
    }

    func send(to: String, subject: String, body: String) async throws {
        let raw = [
            "MIME-Version: 1.0",
            "To: \(to)",
            "Subject: \(subject)",
            "Content-Type: text/plain; charset=UTF-8",
            "Content-Transfer-Encoding: 8bit",
            "",
            body,
        ].joined(separator: "\r\n")
        let encoded = Data(raw.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        _ = try await request("messages/send", method: "POST", json: ["raw": encoded])
    }

    static func stableId(_ gid: String) -> Int { Int(gid.suffix(15), radix: 16) ?? abs(gid.hashValue) }
    static func date(_ internalDate: String?) -> Date {
        guard let ms = internalDate.flatMap(Double.init) else { return Date() }
        return Date(timeIntervalSince1970: ms / 1000)
    }
    static func displayName(_ from: String) -> String {
        if let lt = from.firstIndex(of: "<") {
            let name = from[..<lt].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            return name.isEmpty ? email(from) : name
        }
        return from.trimmingCharacters(in: .whitespaces)
    }
    static func email(_ from: String) -> String {
        if let lt = from.firstIndex(of: "<"), let gt = from.firstIndex(of: ">"), lt < gt {
            return String(from[from.index(after: lt)..<gt])
        }
        return from.trimmingCharacters(in: .whitespaces)
    }
    private static func plainText(_ payload: GPayload?) -> String? {
        guard let payload else { return nil }
        if payload.mimeType == "text/plain", let d = payload.body?.data, let s = decode(d) { return s }
        for part in payload.parts ?? [] { if let s = plainText(part) { return s } }
        if payload.mimeType == "text/html", let d = payload.body?.data, let s = decode(d) {
            return s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression).decodingHTMLEntities
        }
        return nil
    }
    private static func htmlPart(_ payload: GPayload?) -> String? {
        guard let payload else { return nil }
        if payload.mimeType == "text/html", let d = payload.body?.data, let s = decode(d) { return s }
        for part in payload.parts ?? [] { if let s = htmlPart(part) { return s } }
        return nil
    }
    private static func decode(_ b64url: String) -> String? {
        var t = b64url.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        return Data(base64Encoded: t).flatMap { String(data: $0, encoding: .utf8) }
    }
}

private extension String {
    var decodingHTMLEntities: String {
        replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&nbsp;", with: " ")
    }
}
