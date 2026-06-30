import Foundation

@MainActor
enum SelfCheck {
    static func run() -> Never {
        var failures = 0
        func check(_ cond: Bool, _ msg: String) {
            if cond { print("  ok   \(msg)") } else { failures += 1; print("  FAIL \(msg)") }
        }

        let s = AppState(persisted: false)
        check(s.folder == .inbox, "default folder is inbox")
        let inbox = s.visibleThreads.count
        check(inbox > 0, "inbox is populated (\(inbox) threads)")

        s.go(.starred)
        check(s.visibleThreads.allSatisfy { $0.starred }, "starred folder shows only starred")

        s.go(.inbox)
        let firstId = s.visibleThreads.first!.id
        let before = s.visibleThreads.count
        s.archive(firstId)
        check(s.visibleThreads.count == before - 1, "archive removes from inbox")
        check(s.toast?.undoable == true, "archive raises an undoable toast")
        s.undo()
        check(s.visibleThreads.count == before, "undo restores the archived thread")

        s.go(.inbox)
        let tId = s.visibleThreads.first!.id
        s.trash(tId)
        check(!s.visibleThreads.contains { $0.id == tId }, "trash removes from inbox")
        s.go(.trash)
        check(s.visibleThreads.contains { $0.id == tId }, "trashed thread appears in Trash")
        s.untrash(tId)
        check(!s.visibleThreads.contains { $0.id == tId }, "untrash leaves Trash")
        s.go(.inbox)
        check(s.visibleThreads.contains { $0.id == tId }, "untrash restores to inbox")

        s.go(.inbox)
        let dId = s.visibleThreads.first!.id
        s.trash(dId); s.deleteForever(dId)
        check(!s.threads.contains { $0.id == dId }, "delete forever removes the thread entirely")

        s.go(.inbox)
        if let unread = s.threads.first(where: { $0.unread && !$0.archived && !$0.trashed }) {
            s.open(unread.id)
            check(s.threads.first { $0.id == unread.id }?.unread == false, "opening a thread marks it read")
        }

        s.back(); s.go(.inbox)
        let n = s.visibleThreads.count
        for _ in 0..<(n + 5) { s.move(by: 1) }
        check(s.cursorId == s.visibleThreads.last?.id, "j past the end clamps to last row")

        s.back(); s.go(.inbox)
        s.open(s.visibleThreads[0].id)
        s.split(s.visibleThreads[1].id)
        check(s.panes.count == 2, "split opens a second pane")

        let f = AppState(persisted: false)
        f.search = "zzz-no-such-thing"
        check(f.visibleThreads.isEmpty, "search with no match yields empty list")
        f.search = "is:unread"
        check(!f.visibleThreads.isEmpty && f.visibleThreads.allSatisfy { $0.unread }, "is:unread filters to unread")
        f.search = "is:starred"
        check(f.visibleThreads.allSatisfy { $0.starred }, "is:starred filters to starred")
        f.search = "from:linear"
        check(f.visibleThreads.allSatisfy { $0.sender.lowercased().contains("linear") }, "from: filters by sender")

        let z = AppState(persisted: false)
        z.go(.inbox)
        let zid = z.visibleThreads.first!.id
        let zInbox = z.visibleThreads.count
        z.snooze(zid)
        check(z.visibleThreads.count == zInbox - 1, "snooze removes from inbox")
        z.go(.snoozed)
        check(z.visibleThreads.contains { $0.id == zid }, "snoozed thread appears in Snoozed")
        z.unsnooze(zid)
        check(!z.visibleThreads.contains { $0.id == zid }, "unsnooze leaves Snoozed")

        let m = AppState(persisted: false)
        m.go(.inbox)
        let inboxN = m.visibleThreads.count
        m.visibleThreads.prefix(2).map(\.id).forEach { m.toggleSelect($0) }
        check(m.selectedIds.count == 2, "toggleSelect builds a selection")
        m.archiveSelected()
        check(m.visibleThreads.count == inboxN - 2, "bulk archive removes selected")
        check(!m.hasSelection, "bulk action clears the selection")
        m.undo()
        check(m.visibleThreads.count == inboxN, "undo restores the bulk archive")

        // bulk read keeps the authoritative inbox-unread count in sync (drives the dock badge)
        let u = AppState(persisted: false); u.go(.inbox)
        let unreadIds = u.visibleThreads.filter { $0.unread }.prefix(2).map(\.id)
        u.serverInboxUnread = 10
        unreadIds.forEach { u.toggleSelect($0) }
        u.readSelected()
        check(u.serverInboxUnread == 10 - unreadIds.count, "bulk read decrements the inbox-unread count")
        u.undo()
        check(u.serverInboxUnread == 10, "undo restores the inbox-unread count")

        if let data = try? JSONEncoder().encode(m.threads),
           let decoded = try? JSONDecoder().decode([MailThread].self, from: data) {
            check(decoded == m.threads, "threads survive a JSON round-trip")
        } else { check(false, "threads survive a JSON round-trip") }

        let c = AppState(persisted: false)
        let r = c.handleControl("unread", [:])
        check((r["ok"] as? Bool) == true && r["count"] != nil, "control: unread verb returns a count")

        s.go(.sent)
        let sentBefore = s.visibleThreads.count
        s.send(to: "a@b.com", subject: "hi", body: "yo")
        check(s.visibleThreads.count == sentBefore + 1, "send adds a thread to Sent")

        // ── Gmail RFC-822 send builder (threading + encoding parity with Caelis) ──
        let reply = Outgoing(to: "her@x.com", cc: "c@x.com", bcc: "b@x.com", subject: "re: hi",
                             body: "hello", from: "me@x.com",
                             inReplyTo: "<parent@mail>", references: "<root@mail>", threadId: "T1")
        let raw = GmailSource.buildRFC822(reply, from: "me@x.com")
        check(raw.contains("From: me@x.com"), "send: From header present")
        check(raw.contains("To: her@x.com"), "send: To header present")
        check(raw.contains("Cc: c@x.com") && raw.contains("Bcc: b@x.com"), "send: Cc/Bcc carried")
        check(raw.contains("In-Reply-To: <parent@mail>"), "send: In-Reply-To set for a reply")
        check(raw.contains("References: <root@mail>"), "send: References chain set")
        check(raw.contains("\r\n\r\nhello"), "send: blank line then body (RFC-822 framing)")
        let bare = Outgoing(to: "x@y.com", subject: "plain", body: "b")
        check(!GmailSource.buildRFC822(bare, from: "").contains("In-Reply-To"), "send: no threading headers on a fresh compose")
        let withAtt = Outgoing(to: "x@y.com", subject: "files", body: "see attached",
                               attachments: [OutgoingAttachment(filename: "a.txt", mimeType: "text/plain", data: Data("hi".utf8))])
        let attRaw = GmailSource.buildRFC822(withAtt, from: "me@x.com")
        check(attRaw.contains("multipart/mixed"), "send: attachments wrap body in multipart/mixed")
        check(attRaw.contains("Content-Disposition: attachment; filename=\"a.txt\""), "send: attachment disposition + filename")
        check(attRaw.contains("Content-Transfer-Encoding: base64"), "send: attachment base64-encoded")
        check(GmailSource.attachmentNameParams("a.txt").disp == "filename=\"a.txt\"", "send: ASCII filename stays quoted")
        check(GmailSource.attachmentNameParams("résumé.pdf").disp.hasPrefix("filename*=UTF-8''"), "send: non-ASCII filename uses RFC-2231")
        check(GmailSource.encodeHeader("café 🚀").hasPrefix("=?UTF-8?B?"), "send: non-ASCII subject RFC-2047 encoded")
        check(GmailSource.encodeHeader("plain ascii") == "plain ascii", "send: ASCII subject left as-is")
        let b64 = Data("a+b/c==".utf8).base64URLString
        check(!b64.contains("+") && !b64.contains("/") && !b64.contains("="), "send: base64url alphabet (no +/=)")

        // ── Gmail batch multipart parser (perf path: N+1 -> 1 request) ──
        check(GmailSource.boundary(fromContentType: "multipart/mixed; boundary=batch_xyz") == "batch_xyz", "batch: boundary parsed")
        check(GmailSource.boundary(fromContentType: "multipart/mixed; boundary=\"b_q\"") == "b_q", "batch: quoted boundary parsed")
        let synthetic = "--bnd\r\nContent-Type: application/http\r\n\r\nHTTP/1.1 200 OK\r\nContent-Type: application/json\r\n\r\n{\"id\":\"t1\",\"messages\":[]}\r\n--bnd\r\nContent-Type: application/http\r\n\r\nHTTP/1.1 200 OK\r\nContent-Type: application/json\r\n\r\n{\"id\":\"t2\",\"messages\":[]}\r\n--bnd--\r\n"
        let parsed = GmailSource.multipartJSONBodies(synthetic, boundary: "bnd")
        check(parsed.count == 2, "batch: two JSON payloads recovered")
        check(parsed.first?.contains("\"id\":\"t1\"") == true, "batch: first payload is the thread JSON")

        // ── T1: Caelis label->folder projection (TRASH > SPAM > DRAFT > SENT > INBOX > archive) ──
        check(GmailSource.folderFromLabels(["INBOX", "UNREAD"]) == "inbox", "folders: INBOX -> inbox")
        check(GmailSource.folderFromLabels(["SENT"]) == "sent", "folders: SENT -> sent")
        check(GmailSource.folderFromLabels(["TRASH", "INBOX"]) == "trash", "folders: TRASH wins over INBOX")
        check(GmailSource.folderFromLabels(["DRAFT", "SENT"]) == "drafts", "folders: DRAFT wins over SENT")
        check(GmailSource.folderFromLabels(["SPAM", "INBOX"]) == "spam", "folders: SPAM wins over INBOX")
        check(GmailSource.folderFromLabels(["CATEGORY_PERSONAL"]) == "archive", "folders: no system label -> archive")

        // ── T2: incremental sync — history.list change detection ──
        let noChange = "{\"historyId\":\"555\"}".data(using: .utf8)!
        let changed = "{\"history\":[{\"id\":\"1\"}],\"historyId\":\"556\"}".data(using: .utf8)!
        check(GmailSource.historyChanged(noChange).changed == false, "history: no records -> not changed")
        check(GmailSource.historyChanged(noChange).newHistoryId == "555", "history: cursor advanced on no-change")
        check(GmailSource.historyChanged(changed).changed == true, "history: records present -> changed")

        // ── IMAP IDLE (instant push) — pure helpers ──
        check(GmailIdle.isChangeNotification("* 4 EXISTS"), "imap: EXISTS is a change")
        check(GmailIdle.isChangeNotification("* 2 EXPUNGE"), "imap: EXPUNGE is a change")
        check(!GmailIdle.isChangeNotification("a3 OK IDLE terminated"), "imap: tagged OK is not a change")
        let sasl = Data(base64Encoded: GmailIdle.xoauth2(user: "a@b.com", token: "TOK")).flatMap { String(data: $0, encoding: .utf8) }
        check(sasl == "user=a@b.com\u{01}auth=Bearer TOK\u{01}\u{01}", "imap: xoauth2 SASL format")

        // ── T3: attachments — size formatting + base64url decode (download path) ──
        check(humanSize(500) == "500 B", "attach: bytes")
        check(humanSize(2048) == "2 KB", "attach: KB")
        check(humanSize(5 * 1024 * 1024) == "5.0 MB", "attach: MB")
        let dec = GmailSource.decodeBase64URLData("aGVsbG8")   // "hello", unpadded base64url
        check(dec.flatMap { String(data: $0, encoding: .utf8) } == "hello", "attach: base64url decodes to bytes")

        // ── T4: HTML compose + drafts ──
        check(GmailSource.plainToHTML("a <b> & c\nd") == "a &lt;b&gt; &amp; c<br>\nd", "compose: plainToHTML escapes + nl2br")
        let alt = GmailSource.buildRFC822(Outgoing(to: "x@y.com", subject: "s", body: "hi", htmlBody: "<p>hi</p>"), from: "me@x.com")
        check(alt.contains("multipart/alternative"), "compose: html -> multipart/alternative")
        check(alt.contains("text/html") && alt.contains("text/plain"), "compose: both alt parts present")
        check(alt.contains("--==boxtty-alt==--"), "compose: alternative boundary closed")
        let plain = GmailSource.buildRFC822(Outgoing(to: "x@y.com", subject: "s", body: "hi"), from: "me@x.com")
        check(!plain.contains("multipart"), "compose: no htmlBody -> stays text/plain")

        // ── pagination: per-folder Gmail query ──
        check(Folder.inbox.gmailQuery == "in:inbox", "page: inbox -> in:inbox")
        check(Folder.starred.gmailQuery == "is:starred", "page: starred -> is:starred")
        check(Folder.snoozed.gmailQuery == nil, "page: snoozed has no server query")

        // ── snooze presets compute future dates ──
        let snow = Date(timeIntervalSince1970: 1_700_000_000)   // fixed reference
        check(SnoozePreset.laterToday.date(now: snow) > snow, "snooze: later today is in the future")
        check(SnoozePreset.tomorrow.date(now: snow) > snow, "snooze: tomorrow is in the future")
        check(SnoozePreset.allCases.allSatisfy { $0.date(now: snow) > snow }, "snooze: every preset is in the future")

        // ── reading: remote-image blocking ──
        check(MailWebView.hasRemoteImages("<img src=\"https://x.com/a.png\">"), "img: detects remote image")
        check(!MailWebView.hasRemoteImages("<img src=\"cid:logo\">"), "img: inline cid image not flagged")
        check(!MailWebView.blockRemoteImages("<img src=\"https://x/a.png\">").contains("https://"), "img: remote src stripped")
        check(MailWebView.blockRemoteImages("<img src=\"cid:x\">").contains("cid:x"), "img: inline src kept")

        // ── triage categories + all-mail ──
        check(GmailSource.triageFromLabels(["INBOX", "CATEGORY_PROMOTIONS"]) == "promotions", "triage: promotions")
        check(GmailSource.triageFromLabels(["INBOX"]) == nil, "triage: primary (no category)")
        check(InboxCategory.primary.matches(nil), "category: primary matches no-category")
        check(InboxCategory.social.matches("social") && !InboxCategory.social.matches("promotions"), "category: social filters")
        check(InboxCategory.all.matches("promotions"), "category: all matches everything")
        check(Folder.archive.gmailQuery?.contains("-in:inbox") == true, "all-mail: archive query excludes inbox")

        // ── filter rules matching ──
        let rt = MailThread(id: 1, accountId: 1, sender: "The Boss", subject: "Q3 report", snippet: "", date: snow, unread: true, starred: false, messageCount: 1, fromEmail: "boss@co.com")
        check(MailRule(field: "from", op: "contains", value: "boss", action: "archive").matches(rt), "rule: from contains (name/email)")
        check(MailRule(field: "subject", op: "contains", value: "report", action: "read").matches(rt), "rule: subject contains")
        check(!MailRule(field: "from", op: "is", value: "nope", action: "trash").matches(rt), "rule: is rejects mismatch")
        check(!MailRule(field: "from", op: "contains", value: "", action: "star").matches(rt), "rule: empty value never matches")
        check(MailRule(field: "from", op: "is", value: "boss@co.com", action: "trash").matches(rt), "rule: is matches email exactly")

        // ── markdown compose ──
        check(GmailSource.markdownToHTML("a **b** c").contains("<strong>b</strong>"), "md: bold")
        check(GmailSource.markdownToHTML("a *b* c").contains("<em>b</em>"), "md: italic")
        check(GmailSource.markdownToHTML("[x](https://y.com)").contains("<a href=\"https://y.com\">x</a>"), "md: link")
        check(GmailSource.markdownToHTML("`c`").contains("<code>c</code>"), "md: code")
        check(!GmailSource.markdownToHTML("a * b *").contains("<em>"), "md: spaced asterisks not italic")
        let q = GmailSource.bodyHTML("hi\n> On x wrote:\n> line1", markdown: true)
        check(q.contains("<blockquote") && q.contains("line1") && !q.contains("&gt; line1"), "compose: > lines become a real blockquote, not literal &gt;")
        check(GmailSource.bodyHTML(">> deep", markdown: false).contains("<blockquote class=\"gmail_quote\" style=\"margin:0 0 0 .8ex;border-left:1px solid #ccc;padding-left:1ex\"><blockquote"), "compose: nested quotes nest blockquotes")

        // ── multi-account routing (prefix/split) ──
        check(AggregateSource.prefix(2, "abc") == "2\u{1}abc", "multi: prefix encodes account")
        check(AggregateSource.split("2\u{1}abc")?.0 == 2 && AggregateSource.split("2\u{1}abc")?.1 == "abc", "multi: split decodes account + id")
        check(AggregateSource.split("noprefix") == nil, "multi: unprefixed id has no account")

        // ── contact autocomplete ──
        check(ContactBook.parse("Ada Lovelace <ada@x.io>") == ("Ada Lovelace", "ada@x.io"), "contacts: parse name <email>")
        check(ContactBook.parse("bare@x.io") == ("", "bare@x.io"), "contacts: parse bare email")
        let cb = ContactBook(persisted: false)   // isolated: don't load the real contacts.json
        cb.remember(name: "Ada Lovelace", email: "ada@x.io")
        cb.remember(name: "Adam", email: "adam@y.io")
        check(cb.suggest("ada").first?.email == "ada@x.io", "contacts: prefix match ranks first")
        check(cb.suggest("ada", excluding: ["ada@x.io"]).first?.email == "adam@y.io", "contacts: excludes already-entered")
        check(cb.suggest("zzz").isEmpty, "contacts: no match is empty")
        check(Contact(name: "Ada", email: "ada@x.io").formatted == "Ada <ada@x.io>", "contacts: formatted name <email>")
        check(Contact(name: "", email: "ada@x.io").formatted == "ada@x.io", "contacts: formatted bare email")

        // ── search operators ──
        let sq = AppState.parseSearch("subject:report is:unread budget")
        check(sq.subject == "report" && sq.unread == true && sq.text == "budget", "search: subject + is:unread + text")
        check(AppState.parseSearch("to:bob hi").serverOnly && AppState.parseSearch("to:bob hi").text == "hi", "search: to: is server-only, kept out of local text")
        check(AppState.parseSearch("has:attachment").serverOnly, "search: has:attachment is server-only")
        check(!AppState.parseSearch("to:bob").hasLocalCriteria, "search: pure server query has no local criteria (no inbox dump)")
        check(AppState.parseSearch("budget").hasLocalCriteria, "search: text query is locally filterable")

        // open-in-Gmail deep link
        check(ThreadDetailView.gmailWebURL(messageId: "<abc@mail.gmail.com>", email: "me@x.io")?.absoluteString
              == "https://mail.google.com/mail/u/me@x.io/#search/rfc822msgid%3Aabc@mail.gmail.com", "gmail link: strips <> + uses account")
        check(ThreadDetailView.gmailWebURL(messageId: "  ", email: "me@x.io") == nil, "gmail link: blank id ⇒ nil")

        // saved (pinned) searches: toggle adds then removes
        let ss = AppState(persisted: false)
        let savedBefore = ss.savedSearches.count
        ss.toggleSavedSearch("is:unread from:boss")
        check(ss.isSearchSaved("is:unread from:boss") && ss.savedSearches.count == savedBefore + 1, "saved search: pin adds")
        ss.toggleSavedSearch(" is:unread from:boss ")   // trims, matches
        check(!ss.isSearchSaved("is:unread from:boss") && ss.savedSearches.count == savedBefore, "saved search: unpin removes")

        // a modal sheet up ⇒ list shortcuts must be suppressed
        let mm = AppState(persisted: false)
        check(!mm.anyModalOpen, "no modal ⇒ shortcuts live")
        mm.composeOpen = true
        check(mm.anyModalOpen, "compose open ⇒ shortcuts suppressed")

        // reply/forward send from the thread's own account (not a hardcoded first account)
        let rp = AppState(persisted: false); rp.go(.inbox)
        let rpThread = rp.visibleThreads.first!
        rp.reply(rpThread)
        check(rp.composeSeed.fromEmail == rp.accountEmail(rpThread.accountId), "reply: from = the thread's account")

        // ── recipient validation ──
        check(ContactBook.isEmail("a@b.com"), "email: plain valid")
        check(ContactBook.isEmail("a.b+x@sub.co.uk"), "email: dotted/plus/subdomain valid")
        check(!ContactBook.isEmail("foo@gmail"), "email: missing TLD invalid")
        check(!ContactBook.isEmail("a b@x.com"), "email: space invalid")
        check(!ContactBook.isEmail("a@@x.com"), "email: double-@ invalid")
        check(ContactBook.recipientsValid(""), "recipients: empty field is valid")
        check(ContactBook.recipientsValid("Ada <a@b.com>, c@d.io"), "recipients: list of named + bare valid")
        check(!ContactBook.recipientsValid("a@b.com, nope"), "recipients: one bad address fails the list")

        // ── List-Unsubscribe parsing ──
        check(MessageBlock.unsubURL("<https://h/u>, <mailto:u@h>")?.scheme == "https", "unsub: https preferred over mailto")
        check(MessageBlock.unsubURL("<mailto:u@h?subject=stop>")?.scheme == "mailto", "unsub: mailto-only parses")
        check(MessageBlock.unsubURL("not a url") == nil, "unsub: garbage yields nil")

        let nowRef = Date(timeIntervalSince1970: 1_700_000_000)
        check(shortTime(nowRef.addingTimeInterval(-30), now: nowRef) == "now", "time: <1m reads 'now'")
        check(shortTime(nowRef.addingTimeInterval(-300), now: nowRef) == "5m", "time: 5 minutes reads '5m'")

        print(failures == 0 ? "selfcheck: OK" : "selfcheck: \(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
