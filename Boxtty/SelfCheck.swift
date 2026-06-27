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

        print(failures == 0 ? "selfcheck: OK" : "selfcheck: \(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
