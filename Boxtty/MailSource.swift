import Foundation

protocol MailSource: Sendable {
    var label: String { get }
    func loadThreads() async throws -> [MailThread]
    func messages(for thread: MailThread) async throws -> [Message]
    func setRead(_ gmailId: String, _ read: Bool) async throws
    func setStarred(_ gmailId: String, _ starred: Bool) async throws
    func archive(_ gmailId: String) async throws
    func trash(_ gmailId: String) async throws
    func send(to: String, subject: String, body: String) async throws
}

struct MockMailSource: MailSource {
    let label = "mock"
    func loadThreads() async -> [MailThread] { Mock.threads }
    func messages(for thread: MailThread) async -> [Message] { Mock.messages(for: thread) }
    func setRead(_ gmailId: String, _ read: Bool) async {}
    func setStarred(_ gmailId: String, _ starred: Bool) async {}
    func archive(_ gmailId: String) async {}
    func trash(_ gmailId: String) async {}
    func send(to: String, subject: String, body: String) async {}
}
