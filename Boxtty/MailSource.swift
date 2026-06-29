import Foundation

/// A message to send. Carries everything a real client needs: real recipients,
/// CC/BCC, the sender identity, and the threading headers that keep a reply in
/// its conversation (ported from Caelis `compose.rs`).
struct OutgoingAttachment: Hashable {
    var filename: String
    var mimeType: String
    var data: Data
}

struct Outgoing {
    var to: String
    var cc: String = ""
    var bcc: String = ""
    var subject: String
    var body: String
    var htmlBody: String? = nil       // when set, send multipart/alternative (text + html)
    var from: String = ""             // account email; filled in by the source if blank
    var inReplyTo: String? = nil      // parent RFC Message-ID
    var references: String? = nil     // full References chain
    var threadId: String? = nil       // Gmail threadId ⇒ server keeps the reply in-thread
    var attachments: [OutgoingAttachment] = []
}

protocol MailSource: Sendable {
    var label: String { get }
    func loadThreads() async throws -> [MailThread]
    func messages(for thread: MailThread) async throws -> [Message]
    func setRead(_ gmailId: String, _ read: Bool) async throws
    func setStarred(_ gmailId: String, _ starred: Bool) async throws
    func archive(_ gmailId: String) async throws
    func unarchive(_ gmailId: String) async throws
    func trash(_ gmailId: String) async throws
    func untrash(_ gmailId: String) async throws
    func send(_ msg: Outgoing) async throws
    func saveDraft(_ msg: Outgoing) async throws
    func deleteThread(_ gmailId: String) async throws
    // incremental sync cursor (Gmail historyId); default impls make it optional for sources that don't support it
    func currentHistoryId() async throws -> String?
    func changesSince(_ historyId: String) async throws -> (changed: Bool, newHistoryId: String?)
    func attachmentData(messageId: String, attachmentId: String) async throws -> Data
    func loadOlder(query: String, beforeEpoch: Int, max: Int) async throws -> [MailThread]
    func inboxUnreadCount() async throws -> Int?
    func markSpam(_ gmailId: String) async throws
    func markAllInboxRead() async throws
    func searchThreads(_ query: String) async throws -> [MailThread]
    func applyLabel(_ gmailId: String, name: String) async throws
    func removeLabel(_ gmailId: String, labelId: String) async throws
    func accountLabelNames() async throws -> [Int: [String: String]]
}
extension MailSource {
    func currentHistoryId() async throws -> String? { nil }
    func changesSince(_ historyId: String) async throws -> (changed: Bool, newHistoryId: String?) { (true, nil) }
    func attachmentData(messageId: String, attachmentId: String) async throws -> Data { Data() }
    func saveDraft(_ msg: Outgoing) async throws {}
    func deleteThread(_ gmailId: String) async throws {}
    func loadOlder(query: String, beforeEpoch: Int, max: Int) async throws -> [MailThread] { [] }
    func inboxUnreadCount() async throws -> Int? { nil }
    func markSpam(_ gmailId: String) async throws {}
    func markAllInboxRead() async throws {}
    func searchThreads(_ query: String) async throws -> [MailThread] { [] }
    func applyLabel(_ gmailId: String, name: String) async throws {}
    func removeLabel(_ gmailId: String, labelId: String) async throws {}
    func accountLabelNames() async throws -> [Int: [String: String]] { [:] }
}

struct MockMailSource: MailSource {
    let label = "mock"
    func loadThreads() async -> [MailThread] { Mock.threads }
    func messages(for thread: MailThread) async -> [Message] { Mock.messages(for: thread) }
    func setRead(_ gmailId: String, _ read: Bool) async {}
    func setStarred(_ gmailId: String, _ starred: Bool) async {}
    func archive(_ gmailId: String) async {}
    func unarchive(_ gmailId: String) async {}
    func trash(_ gmailId: String) async {}
    func untrash(_ gmailId: String) async {}
    func send(_ msg: Outgoing) async {}
}
