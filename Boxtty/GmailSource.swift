import Foundation

struct GmailSource: MailSource {
    let label = "gmail"
    private let base = "https://gmail.googleapis.com/gmail/v1/users/me/"
    var accountEmail: String = ""   // used as the From: header when sending
    var accountId: Int = 1

    /// One Gmail REST call. Retries once on 401 with a force-refreshed token —
    /// a server-side-invalidated token would otherwise brick every request.
    private func request(_ path: String, method: String = "GET", json: [String: Any]? = nil) async throws -> Data {
        func attempt(_ token: String) async throws -> (Data, Int) {
            var req = URLRequest(url: URL(string: base + path)!)
            req.httpMethod = method
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            if let json {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = try JSONSerialization.data(withJSONObject: json)
            }
            let (data, resp) = try await URLSession.shared.data(for: req)
            return (data, (resp as? HTTPURLResponse)?.statusCode ?? 0)
        }
        var token = try await GmailAuth.accessToken(for: accountEmail)
        var (data, status) = try await attempt(token)
        if status == 401 {
            token = try await GmailAuth.accessToken(for: accountEmail, forceRefresh: true)
            (data, status) = try await attempt(token)
        }
        guard (200..<300).contains(status) else {
            throw AuthError.token("gmail \(status): \(String(data: data, encoding: .utf8) ?? "")")
        }
        return data
    }

    private struct ThreadList: Decodable { let threads: [Ref]?; struct Ref: Decodable { let id: String } }
    private struct GThread: Decodable { let id: String; let messages: [GMessage] }
    private struct GMessage: Decodable {
        let id: String?; let internalDate: String?; let snippet: String?; let labelIds: [String]?; let payload: GPayload?
    }
    private struct GPayload: Decodable {
        let headers: [GHeader]?; let mimeType: String?; let filename: String?; let body: GBody?; let parts: [GPayload]?
    }
    private struct GHeader: Decodable { let name: String; let value: String }
    private struct GBody: Decodable { let data: String?; let size: Int?; let attachmentId: String? }

    // metadata fields we need for a thread summary
    private static let metaQuery = "format=metadata&metadataHeaders=From&metadataHeaders=Subject&metadataHeaders=Date&metadataHeaders=To&metadataHeaders=Reply-To&metadataHeaders=Message-ID&metadataHeaders=References"

    func loadThreads() async throws -> [MailThread] {
        var ids: [String] = []      // ordered + de-duped across the folders
        var seen = Set<String>()
        for q in ["INBOX&maxResults=30", "SENT&maxResults=15", "DRAFT&maxResults=15", "TRASH&maxResults=30"] {
            if let data = try? await request("threads?labelIds=\(q)"),
               let list = try? JSONDecoder().decode(ThreadList.self, from: data) {
                for ref in list.threads ?? [] where seen.insert(ref.id).inserted { ids.append(ref.id) }
            }
        }
        // also pull the latest of each tab category — the top-30 INBOX is often all Primary, which
        // would leave Social/Promotions/Updates looking empty until you paged in.
        for cat in ["social", "promotions", "updates"] {
            let raw = "in:inbox category:\(cat)"
            let cq = raw.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? raw
            if let data = try? await request("threads?q=\(cq)&maxResults=15"),
               let list = try? JSONDecoder().decode(ThreadList.self, from: data) {
                for ref in list.threads ?? [] where seen.insert(ref.id).inserted { ids.append(ref.id) }
            }
        }
        var out: [MailThread] = []
        // ONE batch request per 100 threads instead of one GET each (the old N+1, ~60 round-trips).
        for chunk in stride(from: 0, to: ids.count, by: 100).map({ Array(ids[$0..<min($0+100, ids.count)]) }) {
            if let summaries = try? await batchSummaries(chunk) {
                out.append(contentsOf: summaries)
            } else {
                // fallback: per-thread, in parallel, if the batch endpoint misbehaves
                await withTaskGroup(of: MailThread?.self) { group in
                    for id in chunk { group.addTask { try? await self.summary(id) } }
                    for await t in group { if let t { out.append(t) } }
                }
            }
        }
        return out.sorted { $0.date > $1.date }
    }

    /// Page older threads for a view via a timestamp cursor (Caelis approach): threads.list?q=<view> before:<epoch>.
    func loadOlder(query: String, beforeEpoch: Int, max: Int) async throws -> [MailThread] {
        let raw = "\(query) before:\(beforeEpoch)"
        let q = raw.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? raw
        guard let data = try? await request("threads?q=\(q)&maxResults=\(max)"),
              let list = try? JSONDecoder().decode(ThreadList.self, from: data) else { return [] }
        let ids = (list.threads ?? []).map(\.id)
        if ids.isEmpty { return [] }
        if let s = try? await batchSummaries(ids) { return s }
        var out: [MailThread] = []
        await withTaskGroup(of: MailThread?.self) { g in
            for id in ids { g.addTask { try? await self.summary(id) } }
            for await t in g { if let t { out.append(t) } }
        }
        return out
    }

    /// Server-side search across ALL mail with Gmail operators (from:/to:/subject:/is:/has:/label:/before:...).
    func searchThreads(_ query: String) async throws -> [MailThread] {
        let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        guard let data = try? await request("threads?q=\(q)&maxResults=100"),
              let list = try? JSONDecoder().decode(ThreadList.self, from: data) else { return [] }
        let ids = (list.threads ?? []).map(\.id)
        if ids.isEmpty { return [] }
        if let s = try? await batchSummaries(ids) { return s }
        var out: [MailThread] = []
        await withTaskGroup(of: MailThread?.self) { g in
            for id in ids { g.addTask { try? await self.summary(id) } }
            for await t in g { if let t { out.append(t) } }
        }
        return out
    }

    /// Authoritative inbox unread, from Gmail label stats — independent of how many threads are loaded.
    func inboxUnreadCount() async throws -> Int? {
        guard let data = try? await request("labels/INBOX") else { return nil }
        struct L: Decodable { let threadsUnread: Int? }
        return (try? JSONDecoder().decode(L.self, from: data))?.threadsUnread
    }

    private func summary(_ gid: String) async throws -> MailThread {
        let data = try await request("threads/\(gid)?\(Self.metaQuery)")
        let gt = try JSONDecoder().decode(GThread.self, from: data)
        return threadSummary(gt, gid: gid)
    }

    /// Fetch many thread summaries in a single Gmail batch request (multipart/mixed).
    private func batchSummaries(_ gids: [String]) async throws -> [MailThread] {
        guard !gids.isEmpty else { return [] }
        let boundary = "batch_boxtty"
        var body = ""
        for gid in gids {
            body += "--\(boundary)\r\n"
            body += "Content-Type: application/http\r\n\r\n"
            body += "GET /gmail/v1/users/me/threads/\(gid)?\(Self.metaQuery)\r\n\r\n"
        }
        body += "--\(boundary)--\r\n"

        func attempt(_ token: String) async throws -> (Data, String?, Int) {
            var req = URLRequest(url: URL(string: "https://gmail.googleapis.com/batch/gmail/v1")!)
            req.httpMethod = "POST"
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("multipart/mixed; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            req.httpBody = body.data(using: .utf8)
            let (data, resp) = try await URLSession.shared.data(for: req)
            let http = resp as? HTTPURLResponse
            return (data, http?.value(forHTTPHeaderField: "Content-Type"), http?.statusCode ?? 0)
        }
        var token = try await GmailAuth.accessToken(for: accountEmail)
        var (data, ctype, status) = try await attempt(token)
        if status == 401 { token = try await GmailAuth.accessToken(for: accountEmail, forceRefresh: true); (data, ctype, status) = try await attempt(token) }
        guard (200..<300).contains(status) else { throw AuthError.token("gmail batch \(status)") }
        guard let respBoundary = Self.boundary(fromContentType: ctype),
              let text = String(data: data, encoding: .utf8) else { throw AuthError.token("gmail batch: no boundary") }

        var out: [MailThread] = []
        for json in Self.multipartJSONBodies(text, boundary: respBoundary) {
            if let d = json.data(using: .utf8), let gt = try? JSONDecoder().decode(GThread.self, from: d) {
                out.append(threadSummary(gt, gid: gt.id))
            }
        }
        if out.isEmpty { throw AuthError.token("gmail batch: parsed nothing") }   // ⇒ caller falls back
        return out
    }

    /// `multipart/mixed; boundary=batch_xyz` → `batch_xyz`
    static func boundary(fromContentType ctype: String?) -> String? {
        guard let ctype, let r = ctype.range(of: "boundary=") else { return nil }
        var b = String(ctype[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        if b.hasPrefix("\"") { b = String(b.dropFirst()) }
        if b.hasSuffix("\"") { b = String(b.dropLast()) }
        return b.isEmpty ? nil : b
    }

    /// Pull the JSON payload out of each part of a Gmail batch response. Each part is a
    /// MIME header block, then an embedded HTTP response (status line + headers), then the body.
    static func multipartJSONBodies(_ text: String, boundary: String) -> [String] {
        var bodies: [String] = []
        for part in text.components(separatedBy: "--\(boundary)") {
            // two blank-line separators: end of MIME headers, then end of embedded HTTP headers
            guard let r1 = part.range(of: "\r\n\r\n") else { continue }
            let afterMime = part[r1.upperBound...]
            guard let r2 = afterMime.range(of: "\r\n\r\n") else { continue }
            let payload = afterMime[r2.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            if payload.hasPrefix("{") { bodies.append(payload) }
        }
        return bodies
    }

    private func threadSummary(_ gt: GThread, gid: String) -> MailThread {
        let msgs = gt.messages
        let last = msgs.last
        let headers = last?.payload?.headers ?? []
        func header(_ n: String) -> String { headers.first { $0.name.lowercased() == n }?.value ?? "" }
        func hasLabel(_ l: String) -> Bool { msgs.contains { $0.labelIds?.contains(l) ?? false } }
        let subject = header("subject")
        let allLabels = msgs.flatMap { $0.labelIds ?? [] }
        let isTrash = allLabels.contains("TRASH")
        let isDraft = hasLabel("DRAFT")
        let isSent = hasLabel("SENT") && !hasLabel("INBOX") && !isDraft   // INBOX wins so replied-to threads stay in inbox
        let isArchived = Self.folderFromLabels(allLabels) == "archive"
        let replyTarget = header("reply-to").isEmpty ? header("from") : header("reply-to")
        let partyField = (isSent || isDraft) ? header("to") : replyTarget
        let display = Self.displayName(partyField)
        return MailThread(
            id: Self.stableId(gid) &+ (accountId &* 1_000_000_007), accountId: accountId,
            sender: display.isEmpty ? "(no recipient)" : display,
            subject: subject.isEmpty ? "(no subject)" : subject,
            snippet: (last?.snippet ?? "").decodingHTMLEntities,
            date: Self.date(last?.internalDate),
            unread: hasLabel("UNREAD"), starred: hasLabel("STARRED"),
            messageCount: msgs.count, archived: isArchived, trashed: isTrash,
            outbound: isSent, draft: isDraft, gmailId: gid,
            fromEmail: Self.email(partyField),
            lastMessageId: header("message-id").nilIfEmpty,
            references: header("references").nilIfEmpty,
            triage: Self.triageFromLabels(allLabels),
            labels: Array(Set(allLabels.filter { $0.hasPrefix("Label_") })))
    }

    func messages(for thread: MailThread) async throws -> [Message] {
        guard let gid = thread.gmailId else { return [] }
        let data = try await request("threads/\(gid)?format=full")
        let gt = try JSONDecoder().decode(GThread.self, from: data)
        return Array(gt.messages.reversed()).enumerated().map { i, m in
            let headers = m.payload?.headers ?? []
            func header(_ n: String) -> String { headers.first { $0.name.lowercased() == n }?.value ?? "" }
            let from = header("from")
            let ccList = Self.addresses(header("cc"))
            return Message(id: thread.id &* 100 &+ i, threadId: thread.id,   // &ops: gmail ids are huge, avoid overflow
                from: Self.displayName(from), fromEmail: Self.email(from),
                to: Self.addresses(header("to")).map(Self.displayName),
                date: Self.date(m.internalDate),
                bodyText: Self.plainText(m.payload) ?? (m.snippet ?? "").decodingHTMLEntities,
                html: Self.htmlPart(m.payload),
                cc: ccList.map(Self.displayName),
                rfcMessageId: header("message-id").nilIfEmpty,
                references: header("references").nilIfEmpty,
                replyTo: Self.email(header("reply-to")).nilIfEmpty,
                attachments: Self.attachments(m.payload),
                gmailMessageId: m.id,
allRecipients: Self.addresses(header("to")) + Self.addresses(header("cc")),
                listUnsubscribe: header("list-unsubscribe").nilIfEmpty,
                listUnsubscribeOneClick: header("list-unsubscribe-post").localizedCaseInsensitiveContains("one-click"))
        }
    }

    func setRead(_ gid: String, _ read: Bool) async throws { try await label(gid, read ? "removeLabelIds" : "addLabelIds", "UNREAD") }
    func setStarred(_ gid: String, _ s: Bool) async throws { try await label(gid, s ? "addLabelIds" : "removeLabelIds", "STARRED") }
    func archive(_ gid: String) async throws { try await label(gid, "removeLabelIds", "INBOX") }
    func unarchive(_ gid: String) async throws { _ = try await request("threads/\(gid)/modify", method: "POST", json: ["addLabelIds": ["INBOX"], "removeLabelIds": ["SPAM"]]) }
    func trash(_ gid: String) async throws { _ = try await request("threads/\(gid)/trash", method: "POST", json: [:]) }
    func untrash(_ gid: String) async throws { _ = try await request("threads/\(gid)/untrash", method: "POST", json: [:]) }
    func deleteThread(_ gid: String) async throws { _ = try await request("threads/\(gid)", method: "DELETE") }
    func markSpam(_ gid: String) async throws {
        _ = try await request("threads/\(gid)/modify", method: "POST", json: ["addLabelIds": ["SPAM"], "removeLabelIds": ["INBOX"]])
    }
    func markAllInboxRead() async throws {
        var ids: [String] = []
        var pageToken: String? = nil
        let q = "in:inbox is:unread".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "in:inbox"
        repeat {
            let pt = pageToken.map { "&pageToken=\($0)" } ?? ""
            guard let data = try? await request("messages?q=\(q)&maxResults=500\(pt)") else { break }
            struct R: Decodable { let messages: [M]?; let nextPageToken: String?; struct M: Decodable { let id: String } }
            let r = try? JSONDecoder().decode(R.self, from: data)
            ids.append(contentsOf: r?.messages?.map(\.id) ?? [])
            pageToken = r?.nextPageToken
        } while pageToken != nil && ids.count < 5000   // ponytail: cap the sweep; rare to need more in one go
        for chunk in stride(from: 0, to: ids.count, by: 1000).map({ Array(ids[$0..<min($0+1000, ids.count)]) }) {
            _ = try await request("messages/batchModify", method: "POST", json: ["ids": chunk, "removeLabelIds": ["UNREAD"]])
        }
    }
    private func label(_ gid: String, _ key: String, _ value: String) async throws {
        _ = try await request("threads/\(gid)/modify", method: "POST", json: [key: [value]])
    }
    /// Add a user label to a thread, creating the label if it doesn't exist yet.
    /// This account's user labels, keyed by accountId so the aggregate keeps per-account IDs distinct.
    func accountLabelNames() async throws -> [Int: [String: String]] {
        guard let data = try? await request("labels") else { return [accountId: [:]] }
        struct R: Decodable { let labels: [L]?; struct L: Decodable { let id: String; let name: String; let type: String? } }
        let ls = (try? JSONDecoder().decode(R.self, from: data))?.labels ?? []
        var out: [String: String] = [:]
        for l in ls where l.type != "system" { out[l.id] = l.name }
        return [accountId: out]
    }
    func applyLabel(_ gid: String, name: String) async throws {
        let id = try await ensureLabelId(name)
        _ = try await request("threads/\(gid)/modify", method: "POST", json: ["addLabelIds": [id]])
    }
    func removeLabel(_ gid: String, labelId: String) async throws {
        _ = try await request("threads/\(gid)/modify", method: "POST", json: ["removeLabelIds": [labelId]])
    }
    private func ensureLabelId(_ name: String) async throws -> String {
        struct R: Decodable { let labels: [L]?; struct L: Decodable { let id: String; let name: String } }
        if let data = try? await request("labels"),
           let hit = (try? JSONDecoder().decode(R.self, from: data))?.labels?.first(where: { $0.name.lowercased() == name.lowercased() }) {
            return hit.id
        }
        let data = try await request("labels", method: "POST",
            json: ["name": name, "labelListVisibility": "labelShow", "messageListVisibility": "show"])
        struct C: Decodable { let id: String }
        return try JSONDecoder().decode(C.self, from: data).id
    }

    func currentHistoryId() async throws -> String? {
        let data = try await request("profile")
        struct P: Decodable { let historyId: String? }
        return (try? JSONDecoder().decode(P.self, from: data))?.historyId
    }

    /// Cheap poll: has anything changed since `historyId`? Falls back to a full sync on
    /// a 404 (cursor expired). We only need *whether* there are changes, not the deltas —
    /// any change triggers a normal loadThreads, which is already a single batch request.
    func changesSince(_ historyId: String) async throws -> (changed: Bool, newHistoryId: String?) {
        // not via request(): request() throws on non-2xx, but a 404 here is expected (cursor expired) and must become a resync signal, not an error
        func attempt(_ token: String) async throws -> (Data, Int) {
            var req = URLRequest(url: URL(string: base + "history?startHistoryId=\(historyId)")!)
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (d, r) = try await URLSession.shared.data(for: req)
            return (d, (r as? HTTPURLResponse)?.statusCode ?? 0)
        }
        var token = try await GmailAuth.accessToken(for: accountEmail)
        var (data, status) = try await attempt(token)
        if status == 401 { token = try await GmailAuth.accessToken(for: accountEmail, forceRefresh: true); (data, status) = try await attempt(token) }
        if status == 404 { return (true, nil) }                 // cursor too old ⇒ force full resync
        guard (200..<300).contains(status) else { throw AuthError.token("gmail history \(status)") }
        return Self.historyChanged(data)
    }

    /// Parse a Gmail history.list response: changed == any history records present.
    static func historyChanged(_ data: Data) -> (changed: Bool, newHistoryId: String?) {
        struct Resp: Decodable { let history: [Rec]?; let historyId: String?; struct Rec: Decodable {} }
        guard let r = try? JSONDecoder().decode(Resp.self, from: data) else { return (true, nil) }
        return (!(r.history?.isEmpty ?? true), r.historyId)
    }

    func attachmentData(messageId: String, attachmentId: String) async throws -> Data {
        let data = try await request("messages/\(messageId)/attachments/\(attachmentId)")
        struct A: Decodable { let data: String? }
        guard let b64 = (try? JSONDecoder().decode(A.self, from: data))?.data,
              let bytes = Self.decodeBase64URLData(b64) else { throw AuthError.token("attachment decode failed") }
        return bytes
    }

    func send(_ msg: Outgoing) async throws {
        let raw = Self.buildRFC822(msg, from: msg.from.isEmpty ? accountEmail : msg.from)
        let encoded = Data(raw.utf8).base64URLString
        var body: [String: Any] = ["raw": encoded]
        if let tid = msg.threadId { body["threadId"] = tid }   // keep the reply in its conversation
        _ = try await request("messages/send", method: "POST", json: body)
    }

    func saveDraft(_ msg: Outgoing) async throws {
        let raw = Self.buildRFC822(msg, from: msg.from.isEmpty ? accountEmail : msg.from)
        var message: [String: Any] = ["raw": Data(raw.utf8).base64URLString]
        if let tid = msg.threadId { message["threadId"] = tid }
        _ = try await request("drafts", method: "POST", json: ["message": message])
    }

    /// Hand-built RFC-5322 message (ports Caelis `compose.rs::build_send_bytes`).
    /// MIME name/filename params: plain quoted for ASCII, RFC-2047 (name) + RFC-2231 (filename*) otherwise.
    static func attachmentNameParams(_ filename: String) -> (name: String, disp: String) {
        if filename.allSatisfy({ $0.isASCII }) {
            return ("name=\"\(filename)\"", "filename=\"\(filename)\"")
        }
        let pct = filename.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? filename
        return ("name=\"\(encodeHeader(filename))\"", "filename*=UTF-8''\(pct)")
    }
    static func buildRFC822(_ m: Outgoing, from: String) -> String {
        func clean(_ s: String) -> String { s.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ") }
        var lines: [String] = []
        if !from.isEmpty { lines.append("From: \(clean(from))") }
        lines.append("To: \(clean(m.to))")
        let cc = clean(m.cc).trimmingCharacters(in: .whitespaces)
        if !cc.isEmpty { lines.append("Cc: \(cc)") }
        let bcc = clean(m.bcc).trimmingCharacters(in: .whitespaces)
        if !bcc.isEmpty { lines.append("Bcc: \(bcc)") }   // Gmail strips Bcc from the stored copy
        lines.append("Subject: \(encodeHeader(clean(m.subject)))")
        if let irt = m.inReplyTo?.nilIfEmpty {
            lines.append("In-Reply-To: \(clean(irt))")
            lines.append("References: \(clean(m.references?.nilIfEmpty ?? irt))")
        } else if let refs = m.references?.nilIfEmpty {
            lines.append("References: \(clean(refs))")
        }
        lines.append("MIME-Version: 1.0")
        var content: [String] = []
        if let html = m.htmlBody?.nilIfEmpty {
            let b = "==boxtty-alt=="
            content.append("Content-Type: multipart/alternative; boundary=\"\(b)\"")
            content.append("")
            content.append("--\(b)")
            content.append("Content-Type: text/plain; charset=UTF-8")
            content.append("Content-Transfer-Encoding: 8bit")
            content.append("")
            content.append(m.body)
            content.append("--\(b)")
            content.append("Content-Type: text/html; charset=UTF-8")
            content.append("Content-Transfer-Encoding: 8bit")
            content.append("")
            content.append(html)
            content.append("--\(b)--")
        } else {
            content.append("Content-Type: text/plain; charset=UTF-8")
            content.append("Content-Transfer-Encoding: 8bit")
            content.append("")
            content.append(m.body)
        }
        if m.attachments.isEmpty {
            lines.append(contentsOf: content)
        } else {
            let mb = "==boxtty-mixed=="
            lines.append("Content-Type: multipart/mixed; boundary=\"\(mb)\"")
            lines.append("")
            lines.append("--\(mb)")
            lines.append(contentsOf: content)
            for a in m.attachments {
                let name = clean(a.filename)
                let (nameParam, dispParam) = Self.attachmentNameParams(name)
                lines.append("--\(mb)")
                lines.append("Content-Type: \(a.mimeType); \(nameParam)")
                lines.append("Content-Transfer-Encoding: base64")
                lines.append("Content-Disposition: attachment; \(dispParam)")
                lines.append("")
                lines.append(a.data.base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed]))
            }
            lines.append("--\(mb)--")
        }
        return lines.joined(separator: "\r\n")
    }

    /// Markdown-lite ⇒ HTML: **bold**, *italic*, `code`, [text](url), on top of escape+nl2br.
    static func markdownToHTML(_ text: String) -> String {
        var html = plainToHTML(text)
        func sub(_ pat: String, _ rep: String) {
            html = html.replacingOccurrences(of: pat, with: rep, options: .regularExpression)
        }
        sub("\\[([^\\]]+)\\]\\((https?://[^)\\s]+)\\)", "<a href=\"$2\">$1</a>")   // [text](url)
        sub("\\*\\*([^*]+)\\*\\*", "<strong>$1</strong>")                                    // **bold**
        sub("(^|[^*])\\*(\\S(?:[^*\\n]*\\S)?)\\*", "$1<em>$2</em>")                          // *italic* (non-space bounded)
        sub("`([^`]+)`", "<code>$1</code>")                                                         // `code`
        return html
    }
    /// Compose body ⇒ HTML: runs of `>`-quoted lines become Gmail-style <blockquote>s
    /// (recursing for nesting), other lines go through markdown or plain conversion.
    /// Without this, `>` quote prefixes get escaped to literal `&gt;` in the sent mail.
    static func bodyHTML(_ text: String, markdown: Bool) -> String {
        let lines = text.components(separatedBy: "\n")
        var out = "", i = 0
        while i < lines.count {
            if lines[i].hasPrefix(">") {
                var block: [String] = []
                while i < lines.count, lines[i].hasPrefix(">") {
                    var l = lines[i]; l.removeFirst(); if l.hasPrefix(" ") { l.removeFirst() }
                    block.append(l); i += 1
                }
                out += "<blockquote class=\"gmail_quote\" style=\"margin:0 0 0 .8ex;border-left:1px solid #ccc;padding-left:1ex\">"
                out += bodyHTML(block.joined(separator: "\n"), markdown: markdown)
                out += "</blockquote>"
            } else {
                var block: [String] = []
                while i < lines.count, !lines[i].hasPrefix(">") { block.append(lines[i]); i += 1 }
                out += markdown ? markdownToHTML(block.joined(separator: "\n")) : plainToHTML(block.joined(separator: "\n"))
            }
        }
        return out
    }
    /// Plain text ⇒ a minimal, safe HTML alternative (escape, then newlines to <br>).
    static func plainToHTML(_ text: String) -> String {
        let esc = text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        return esc.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "<br>\n")
    }

    /// RFC 2047 encoded-word for headers with non-ASCII (e.g. an emoji subject).
    static func encodeHeader(_ s: String) -> String {
        if s.allSatisfy({ $0.isASCII }) { return s }
        return "=?UTF-8?B?\(Data(s.utf8).base64EncodedString())?="
    }

    static func stableId(_ gid: String) -> Int { Int(gid.suffix(15), radix: 16) ?? abs(gid.hashValue) }
    /// Walk the MIME tree and collect downloadable attachment leaves (Caelis mime.rs parse_payload).
    private static func attachments(_ payload: GPayload?) -> [MailAttachment] {
        guard let payload else { return [] }
        var out: [MailAttachment] = []
        var idx = 0
        func walk(_ p: GPayload) {
            let mime = (p.mimeType ?? "").lowercased()
            let isMultipart = mime.hasPrefix("multipart/")
            let name = p.filename ?? ""
            let attId = p.body?.attachmentId
            if !isMultipart, !name.isEmpty || (attId?.isEmpty == false) {
                out.append(MailAttachment(name: name.isEmpty ? "attachment" : name,
                                          mime: p.mimeType ?? "application/octet-stream",
                                          size: p.body?.size ?? 0,
                                          attachmentId: attId ?? "",
                                          partIndex: idx))
            }
            for sub in p.parts ?? [] { idx += 1; walk(sub) }
        }
        walk(payload)
        return out.filter { !$0.attachmentId.isEmpty }
    }
    static func decodeBase64URLData(_ b64url: String) -> Data? {
        var t = b64url.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        return Data(base64Encoded: t)
    }
    /// Gmail smart-category from labels (nil = primary).
    static func triageFromLabels(_ labels: [String]) -> String? {
        if labels.contains("CATEGORY_SOCIAL") { return "social" }
        if labels.contains("CATEGORY_PROMOTIONS") { return "promotions" }
        if labels.contains("CATEGORY_UPDATES") { return "updates" }
        if labels.contains("CATEGORY_FORUMS") { return "forums" }
        return nil
    }
    /// Caelis label→folder projection. Priority: TRASH > SPAM > DRAFT > SENT > INBOX > archive.
    static func folderFromLabels(_ labels: [String]) -> String {
        func has(_ l: String) -> Bool { labels.contains(l) }
        if has("TRASH")  { return "trash" }
        if has("SPAM")   { return "spam" }
        if has("DRAFT")  { return "drafts" }
        if has("SENT")   { return "sent" }
        if has("INBOX")  { return "inbox" }
        return "archive"
    }
    static func date(_ internalDate: String?) -> Date {
        guard let ms = internalDate.flatMap(Double.init) else { return Date() }
        return Date(timeIntervalSince1970: ms / 1000)
    }
    /// Split a header address list on commas (outside angle brackets is good enough here).
    static func addresses(_ field: String) -> [String] {
        field.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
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

extension Data {
    var base64URLString: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
