import Foundation

enum Mock {
    static func ago(_ minutes: Int) -> Date { Date().addingTimeInterval(-Double(minutes) * 60) }

    static let accounts: [Account] = [
        Account(id: 1, email: "jr.nuhnaci@gmail.com", provider: .gmail),
        Account(id: 2, email: "nuh@boxtty.so", provider: .outlook),
    ]

    static let threads: [MailThread] = [
        MailThread(id: 101, accountId: 1, sender: "Vercel", subject: "Your deployment is live",
                   snippet: "boxtty-mac pushed to production in 41s. View the deployment and logs.",
                   date: ago(7), unread: true, starred: false, messageCount: 1),
        MailThread(id: 102, accountId: 2, sender: "Linear", subject: "3 issues assigned to you this cycle",
                   snippet: "CON-214 Sync engine backoff · CON-219 Undo-send buffer · CON-220 Webhook signing",
                   date: ago(38), unread: true, starred: true, messageCount: 2),
        MailThread(id: 103, accountId: 1, sender: "Maya Chen", subject: "Re: design review — reading pane",
                   snippet: "Pushed the spacing fixes. The headline feels right now. Want to look before I merge?",
                   date: ago(96), unread: false, starred: false, messageCount: 4),
        MailThread(id: 104, accountId: 1, sender: "GitHub", subject: "[boxtty] CI passed on main",
                   snippet: "All checks have passed. 0 failures.",
                   date: ago(180), unread: false, starred: false, messageCount: 1),
        MailThread(id: 105, accountId: 2, sender: "Stripe", subject: "Your receipt from Anthropic",
                   snippet: "Amount paid $20.00 · Visa ending 4242 · Invoice 9F2A-1185",
                   date: ago(640), unread: false, starred: false, messageCount: 1),
        MailThread(id: 106, accountId: 1, sender: "The Browser Company", subject: "What we shipped in Arc this month",
                   snippet: "Spaces get smarter, a faster command bar, and a calmer new tab.",
                   date: ago(1480), unread: false, starred: false, messageCount: 1),
        MailThread(id: 107, accountId: 1, sender: "Dad", subject: "flights for december",
                   snippet: "Found a good one out of YYZ on the 21st. Sending the link — tell me if the times work.",
                   date: ago(2880), unread: false, starred: true, messageCount: 6),
    ]

    static func messages(for thread: MailThread) -> [Message] {
        (0..<min(thread.messageCount, 3)).map { i in
            let outbound = i % 2 == 1
            return Message(
                id: thread.id * 10 + i,
                threadId: thread.id,
                from: outbound ? "You" : thread.sender,
                fromEmail: outbound ? "jr.nuhnaci@gmail.com"
                    : "\(thread.sender.lowercased().replacingOccurrences(of: " ", with: "."))@example.com",
                to: ["jr.nuhnaci@gmail.com"],
                date: ago(7 + i * 30),
                bodyText: "\(thread.snippet)\n\nThis is mock content so the reading pane can be designed against realistic copy. Once you connect a real account, parsed mail renders here.\n\n— \(outbound ? "You" : thread.sender)"
            )
        }
    }
}
