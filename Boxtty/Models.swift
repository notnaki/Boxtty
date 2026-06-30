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
    /// Local part of the address, shown as the account's name in the sidebar (e.g. "jr.nuhnaci").
    var displayName: String { String(email.prefix { $0 != "@" }) }
    /// 1–2 letter avatar initials: first letter of the first two name tokens, else the first two chars.
    var avatarInitials: String {
        let toks = displayName.split { !$0.isLetter && !$0.isNumber }.filter { !$0.isEmpty }
        if toks.count >= 2 { return (String(toks[0].first!) + String(toks[1].first!)).uppercased() }
        return String(displayName.prefix(2)).uppercased()
    }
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
    var triage: String? = nil         // Gmail category: social/promotions/updates/forums (nil = primary)
    var labels: [String] = []         // user (non-system) label IDs, resolved to names in the UI
}

enum Folder: String, CaseIterable, Hashable {
    case inbox, starred, snoozed, sent, drafts, archive, trash
    var title: String { rawValue }
    var icon: String {
        switch self {
        case .inbox: return "tray"
        case .starred: return "star"
        case .snoozed: return "moon.zzz"
        case .sent: return "paperplane"
        case .drafts: return "doc"
        case .archive: return "archivebox"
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
        case .archive: return t.archived && !t.trashed && !t.outbound && !t.draft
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
    var allRecipients: [String] = []  // raw To+Cc address strings, for reply-all
    var listUnsubscribe: String? = nil   // List-Unsubscribe header (https/mailto)
    var listUnsubscribeOneClick: Bool = false   // List-Unsubscribe-Post: One-Click (RFC 8058)
}

enum MailboxScope: Hashable {
    case allInboxes
    case account(Int)
}

extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }

struct MailRule: Codable, Identifiable, Hashable {
    var id = UUID()
    var enabled = true
    var field = "from"        // from | subject
    var op = "contains"       // contains | not_contains | is
    var value = ""
    var action = "archive"    // archive | trash | read | star | label
    var labelName = ""        // for action == "label"
    func matches(_ t: MailThread) -> Bool {
        let v = value.lowercased().trimmingCharacters(in: .whitespaces)
        guard !v.isEmpty else { return false }
        if op == "is" {
            if field == "subject" { return t.subject.lowercased() == v }
            return t.sender.lowercased() == v || (t.fromEmail ?? "").lowercased() == v
        }
        let hay = (field == "subject" ? t.subject : "\(t.sender) \(t.fromEmail ?? "")").lowercased()
        return op == "not_contains" ? !hay.contains(v) : hay.contains(v)
    }
    static var url: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/boxtty/rules.json") }
    static func load() -> [MailRule] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([MailRule].self, from: d)) ?? []
    }
    static func save(_ rules: [MailRule]) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(rules) { try? d.write(to: url) }
    }
}

struct ScheduledItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var to: String; var cc: String = ""; var bcc: String = ""
    var subject: String; var body: String
    var inReplyTo: String? = nil; var references: String? = nil; var threadId: String? = nil
    var sendAt: Date
    static var url: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/boxtty/scheduled.json") }
    static func load() -> [ScheduledItem] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([ScheduledItem].self, from: d)) ?? []
    }
    static func save(_ items: [ScheduledItem]) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(items) { try? d.write(to: url) }
    }
}

enum InboxCategory: String, CaseIterable, Identifiable {
    case all, primary, social, promotions, updates
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .all: return "tray.full"
        case .primary: return "person.crop.circle"
        case .social: return "person.2"
        case .promotions: return "tag"
        case .updates: return "bell"
        }
    }
    func matches(_ triage: String?) -> Bool {
        switch self {
        case .all: return true
        case .primary: return triage == nil || triage == "forums"   // forums fold into primary
        default: return triage == rawValue
        }
    }
    var gmailQuery: String { self == .all ? "" : "category:\(rawValue)" }   // paging the tab fetches that tab's older mail
}

enum SnoozePreset: String, CaseIterable, Identifiable {
    case laterToday, thisEvening, tomorrow, thisWeekend, nextWeek
    var id: String { rawValue }
    var label: String {
        switch self {
        case .laterToday: return "later today"
        case .thisEvening: return "this evening"
        case .tomorrow:    return "tomorrow"
        case .thisWeekend: return "this weekend"
        case .nextWeek:    return "next week"
        }
    }
    var icon: String {
        switch self {
        case .laterToday: return "clock"
        case .thisEvening: return "sunset"
        case .tomorrow: return "sun.max"
        case .thisWeekend: return "beach.umbrella"
        case .nextWeek: return "calendar"
        }
    }
    func date(now: Date = Date(), cal: Calendar = .current) -> Date {
        switch self {
        case .laterToday: return now.addingTimeInterval(3 * 3600)
        case .thisEvening:
            let e = cal.date(bySettingHour: 18, minute: 0, second: 0, of: now) ?? now
            return e > now ? e : (cal.date(byAdding: .day, value: 1, to: e) ?? e)
        case .tomorrow:
            let t = cal.date(byAdding: .day, value: 1, to: now) ?? now
            return cal.date(bySettingHour: 8, minute: 0, second: 0, of: t) ?? t
        case .thisWeekend: return Self.next(weekday: 7, hour: 8, from: now, cal)   // Saturday
        case .nextWeek:    return Self.next(weekday: 2, hour: 8, from: now, cal)   // Monday
        }
    }
    private static func next(weekday: Int, hour: Int, from now: Date, _ cal: Calendar) -> Date {
        var c = DateComponents(); c.weekday = weekday; c.hour = hour; c.minute = 0
        return cal.nextDate(after: now, matching: c, matchingPolicy: .nextTime) ?? now.addingTimeInterval(86400)
    }
}

extension Folder {
    /// Gmail search query for paging older mail in this view (nil ⇒ local-only, no server paging).
    var gmailQuery: String? {
        switch self {
        case .inbox:   return "in:inbox"
        case .sent:    return "in:sent"
        case .drafts:  return "in:drafts"
        case .trash:   return "in:trash"
        case .archive: return "-in:inbox -in:sent -in:draft -in:trash -in:spam -in:chats"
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

// DateFormatter() init is expensive; shortTime runs per row per render, so reuse one per format.
// ponytail: main-thread-only cache (called from SwiftUI bodies), add a lock if ever used off-main.
private var _fmtCache = [String: DateFormatter]()
private func fmt(_ format: String, _ date: Date) -> String {
    let f = _fmtCache[format] ?? { let f = DateFormatter(); f.dateFormat = format; _fmtCache[format] = f; return f }()
    return f.string(from: date)
}
func shortTime(_ date: Date, now: Date = Date()) -> String {
    let cal = Calendar.current
    let secs = now.timeIntervalSince(date)
    if secs >= 0 && secs < 60 { return "now" }
    if secs >= 60 && secs < 3600 { return "\(Int(secs / 60))m" }
    if cal.isDateInToday(date) { return fmt("h:mm a", date) }
    if cal.isDateInYesterday(date) { return "Yesterday" }
    if cal.isDate(date, equalTo: now, toGranularity: .weekOfYear) { return fmt("EEE", date) }   // this week ⇒ weekday
    if cal.isDate(date, equalTo: now, toGranularity: .year) { return fmt("MMM d", date) }
    return fmt("MMM d, yyyy", date)
}
