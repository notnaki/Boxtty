import Foundation

enum Provider: String, Codable, CaseIterable {
    case gmail, outlook
    var label: String { self == .gmail ? "Gmail" : "Outlook" }
}

struct Account: Identifiable, Hashable {
    let id: Int
    var email: String
    var provider: Provider
    var initial: String { String(email.first ?? "?").uppercased() }
}

struct MailThread: Identifiable, Hashable, Codable {
    let id: Int
    var accountId: Int
    var sender: String
    var subject: String
    var snippet: String
    var date: Date
    var unread: Bool
    var starred: Bool
    var messageCount: Int
    var archived: Bool = false
    var trashed: Bool = false
    var outbound: Bool = false
    var draft: Bool = false
    var snoozedUntil: Date? = nil
    var gmailId: String? = nil
    // reply targeting — captured from the latest message's headers (optional ⇒ old threads.json still decodes)
    var fromEmail: String? = nil      // who a reply should go to (Reply-To ?? From of the last message)
    var lastMessageId: String? = nil  // RFC Message-ID of the last message ⇒ In-Reply-To
    var references: String? = nil     // References chain ⇒ keeps the reply in the conversation
}

enum Folder: String, CaseIterable, Hashable {
    case inbox, starred, snoozed, sent, drafts, trash
    var title: String { rawValue }
    var icon: String {
        switch self {
        case .inbox: return "tray"
        case .starred: return "star"
        case .snoozed: return "moon.zzz"
        case .sent: return "paperplane"
        case .drafts: return "doc"
        case .trash: return "trash"
        }
    }
    func contains(_ t: MailThread) -> Bool {
        let snoozed = t.snoozedUntil != nil
        switch self {
        case .trash:   return t.trashed
        case .inbox:   return !t.trashed && !t.archived && !t.outbound && !t.draft && !snoozed
        case .starred: return !t.trashed && t.starred && !snoozed
        case .snoozed: return !t.trashed && snoozed
        case .sent:    return !t.trashed && t.outbound
        case .drafts:  return !t.trashed && t.draft
        }
    }
}

struct MailAttachment: Hashable {
    var name: String
    var mime: String
    var size: Int            // bytes
    var attachmentId: String
    var partIndex: Int
    var humanSize: String { Boxtty.humanSize(size) }
}

struct Message: Identifiable, Hashable {
    let id: Int
    var threadId: Int
    var from: String
    var fromEmail: String
    var to: [String]
    var date: Date
    var bodyText: String
    var html: String? = nil   // rendered in a WebView when present
    var cc: [String] = []
    var rfcMessageId: String? = nil   // this message's RFC Message-ID
    var references: String? = nil     // this message's References chain
    var replyTo: String? = nil        // Reply-To address if the sender set one
    var attachments: [MailAttachment] = []
    var gmailMessageId: String? = nil   // Gmail message id, for downloading attachments
}

enum MailboxScope: Hashable {
    case allInboxes
    case account(Int)
}

extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }

extension Folder {
    /// Gmail search query for paging older mail in this view (nil ⇒ local-only, no server paging).
    var gmailQuery: String? {
        switch self {
        case .inbox:   return "in:inbox"
        case .sent:    return "in:sent"
        case .drafts:  return "in:drafts"
        case .trash:   return "in:trash"
        case .starred: return "is:starred"
        case .snoozed: return nil
        }
    }
}

func humanSize(_ bytes: Int) -> String {
    let kb = 1024, mb = kb * 1024, gb = mb * 1024
    if bytes >= gb { return String(format: "%.1f GB", Double(bytes) / Double(gb)) }
    if bytes >= mb { return String(format: "%.1f MB", Double(bytes) / Double(mb)) }
    if bytes >= kb { return "\(bytes / kb) KB" }
    return "\(bytes) B"
}

func shortTime(_ date: Date) -> String {
    let cal = Calendar.current
    let f = DateFormatter()
    if cal.isDateInToday(date) {
        f.dateFormat = "h:mm a"
    } else if cal.isDate(date, equalTo: .now, toGranularity: .year) {
        f.dateFormat = "MMM d"
    } else {
        f.dateFormat = "MMM d, yyyy"
    }
    return f.string(from: date)
}
