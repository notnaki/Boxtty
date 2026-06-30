import Foundation

struct Contact: Identifiable, Hashable {
    let name: String
    let email: String
    var id: String { email }
    var formatted: String { name.isEmpty || name.lowercased() == email.lowercased() ? email : "\(name) <\(email)>" }
}

/// Remembered recipients harvested from mail + things you've sent, persisted to contacts.json.
/// Map of lowercased email -> best display name seen ("" when only the bare address is known).
final class ContactBook {
    static let shared = ContactBook()
    private var byEmail: [String: String] = [:]
    private var dirty = false
    private static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/boxtty/contacts.json")
    }

    // persisted: false ⇒ start empty without reading contacts.json (isolated for tests)
    init(persisted: Bool = true) {
        guard persisted else { return }
        byEmail = (try? Data(contentsOf: Self.url)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }

    func remember(name: String, email: String) {
        let e = email.lowercased().trimmingCharacters(in: .whitespaces)
        guard e.contains("@"), !e.contains(" ") else { return }
        let n = name.trimmingCharacters(in: .whitespaces)
        let cur = byEmail[e]
        // keep the first record, but upgrade "" / shorter to a real longer name
        if cur == nil || (!n.isEmpty && n.lowercased() != e && n.count > (cur ?? "").count) {
            byEmail[e] = n.lowercased() == e ? "" : n
            dirty = true
        }
    }
    func rememberRaw(_ s: String) { let (n, e) = Self.parse(s); if !e.isEmpty { remember(name: n, email: e) } }

    func save() {
        guard dirty else { return }; dirty = false
        try? FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(byEmail) { try? d.write(to: Self.url) }
    }

    /// Best-first suggestions for the token being typed; matches name or email substring.
    func suggest(_ token: String, excluding: Set<String> = [], limit: Int = 6) -> [Contact] {
        let q = token.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        return byEmail
            .filter { e, n in !excluding.contains(e) && (e.contains(q) || n.lowercased().contains(q)) }
            .map { Contact(name: $0.value, email: $0.key) }
            .sorted { a, b in
                let ap = a.email.hasPrefix(q) || a.name.lowercased().hasPrefix(q)
                let bp = b.email.hasPrefix(q) || b.name.lowercased().hasPrefix(q)
                if ap != bp { return ap }
                return a.email < b.email
            }
            .prefix(limit).map { $0 }
    }

    /// Parse "Name <email>" or a bare "email" into (name, email).
    static func parse(_ s: String) -> (name: String, email: String) {
        let t = s.trimmingCharacters(in: .whitespaces)
        if let lt = t.range(of: "<"), let gt = t.range(of: ">"), lt.upperBound <= gt.lowerBound {
            let email = String(t[lt.upperBound..<gt.lowerBound]).trimmingCharacters(in: .whitespaces)
            let name = String(t[..<lt.lowerBound]).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            return (name, email)
        }
        return ("", t)
    }

    /// Basic sanity check for a bare address: one @, non-empty local part, a dotted domain. Not RFC-complete,
    /// just enough to catch typos ("foo@gmail", "a b@x.com") before a silent bounce.
    static func isEmail(_ e: String) -> Bool {
        guard e.filter({ $0 == "@" }).count == 1, !e.contains(" "),
              let at = e.firstIndex(of: "@"), at != e.startIndex else { return false }
        let domain = e[e.index(after: at)...]
        guard let dot = domain.lastIndex(of: ".") else { return false }
        return dot != domain.startIndex && dot != domain.index(before: domain.endIndex)
    }

    /// True if every comma-separated recipient in `field` looks valid. An empty field is valid (cc/bcc optional).
    static func recipientsValid(_ field: String) -> Bool {
        field.components(separatedBy: ",")
            .map { parse($0).email }.filter { !$0.isEmpty }
            .allSatisfy(isEmail)
    }
}
