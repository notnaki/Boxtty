import SwiftUI
import Combine
import AppKit

@MainActor
final class Config: ObservableObject {
    enum Mode: String { case system, light, dark }

    @Published var mode: Mode = .dark
    @Published var accent: Color = Color(hex: 0x2F5BF1)

    var colorScheme: ColorScheme? {
        switch mode { case .light: return .light; case .dark: return .dark; case .system: return nil }
    }
    @Published var radius: CGFloat = 10
    @Published var sidebarWidth: CGFloat = 240
    @Published var listWidth: CGFloat = {
        let v = UserDefaults.standard.double(forKey: "listWidth")
        return v >= 280 && v <= 620 ? CGFloat(v) : 360
    }()
    @Published var dividerWidth: CGFloat = 8
    @Published var fontSize: CGFloat = 13
    @Published var fontDesign: String = "monospaced" {   // monospaced | sans | rounded | serif
        didSet { Theme.applyFontDesign(fontDesign) }
    }
    @Published var compact: Bool = false

    // mail behavior
    @Published var markReadOnOpen: Bool = true
    @Published var notifyOnArrival: Bool = true
    // per-account category allow-list for notifications (email → enabled categories). Absent ⇒ all.
    @Published var notifyCategories: [String: [String]] = [:]
    static let categories = ["primary", "social", "promotions", "updates", "forums"]
    /// Should an arriving thread (this account, this Gmail category) raise a notification?
    func notifyAllowed(_ email: String?, _ triage: String?) -> Bool {
        guard let e = email?.lowercased(), let cats = notifyCategories[e] else { return true }
        return cats.contains(triage ?? "primary")
    }
    func notifyEnabled(_ email: String, _ category: String) -> Bool {
        notifyCategories[email.lowercased()]?.contains(category) ?? true   // no prefs yet ⇒ everything on
    }
    func setNotify(_ email: String, _ category: String, _ on: Bool) {
        let e = email.lowercased()
        var cats = Set(notifyCategories[e] ?? Config.categories)
        if on { cats.insert(category) } else { cats.remove(category) }
        notifyCategories[e] = Config.categories.filter { cats.contains($0) }   // keep canonical order
    }
    @Published var darkEmail: Bool = true
    @Published var blockRemoteImages: Bool = true   // privacy: hide remote images until asked
    // compose
    @Published var undoSendSeconds: Int = 5     // 0 = send immediately, max 30
    @Published var markdownCompose: Bool = true  // compile **markdown** to HTML on send
    @Published var composeSnippets: [String] = ["Hi ,", "Thanks,", "Best,", "Following up on this — ", "Sounds good.", "Let me know."]
    @Published var signature: String = ""        // global default, stored in signature.txt (multi-line)
    @Published var signatures: [String: String] = [:]   // per-account override (email → sig), signatures.json
    /// The signature for a sending account, falling back to the global one.
    func signature(for email: String?) -> String {
        if let e = email, let s = signatures[e.lowercased()], !s.isEmpty { return s }
        return signature
    }
    // sync
    @Published var syncIdle: Bool = true
    @Published var cacheAllOnConnect: Bool = false   // download the whole inbox after connecting
    @Published var pollSeconds: Int = 20
    // ai
    @Published var aiProvider: String = "apple"    // apple | anthropic | openai | gemini | ollama
    @Published var aiKey: String = ""              // API key (stored in ai-key.txt)
    @Published var aiBaseUrl: String = ""          // for openai-compatible / ollama
    @Published var aiModel: String = ""            // empty ⇒ provider default
    @Published var aiAutoLabel: Bool = false       // classify arriving inbox mail into a label with AI
    @Published var aiLabels: [String] = []         // candidate labels for auto-labeling
    // keyboard: single-key action bindings (vim-style)
    static let keyActions: [(String, String)] = [
        ("next", "next message"), ("prev", "previous message"), ("open", "open"), ("back", "back to list"),
        ("select", "select"), ("archive", "archive"), ("star", "star"), ("read", "toggle read"),
        ("snooze", "snooze"), ("compose", "compose"), ("reply", "reply"), ("replyAll", "reply all"),
        ("forward", "forward"), ("spam", "mark spam"), ("nextUnread", "next unread"),
    ]
    static let defaultKeymap: [String: String] = [
        "next": "j", "prev": "k", "open": "l", "back": "h", "select": "x", "archive": "e", "star": "s",
        "read": "u", "snooze": "z", "compose": "c", "reply": "r", "replyAll": "a", "forward": "f", "spam": "!",
        "nextUnread": "n",
    ]
    @Published var keymap: [String: String] = Config.defaultKeymap
    func actionForKey(_ key: String) -> String? { key.isEmpty ? nil : keymap.first { $0.value == key }?.key }

    var rowPad: CGFloat { compact ? 7 : 11 }
    static var signaturePath: URL { Config.path.deletingLastPathComponent().appendingPathComponent("signature.txt") }
    static var signaturesPath: URL { Config.path.deletingLastPathComponent().appendingPathComponent("signatures.json") }
    static var aiKeyPath: URL { Config.path.deletingLastPathComponent().appendingPathComponent("ai-key.txt") }
    static var notifyPath: URL { Config.path.deletingLastPathComponent().appendingPathComponent("notify.json") }

    private var fileWatch: DispatchSourceFileSystemObject?
    private var dirWatch: DispatchSourceFileSystemObject?
    private var fileFD: Int32 = -1
    private var dirFD: Int32 = -1

    static var path: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/boxtty/config.toml")
    }

    init() { load(); startWatching() }

    func save() {
        let toml = """
        # boxtty config — written by the in-app settings sheet. Edit freely;
        # changes are watched and applied live (no relaunch).

        [theme]
        mode = "\(mode.rawValue)"
        accent = "\(Config.hex(accent))"
        radius = \(Int(radius))
        font_size = \(Int(fontSize))
        font = "\(fontDesign)"

        [layout]
        density = "\(compact ? "compact" : "comfortable")"
        sidebar_width = \(Int(sidebarWidth))
        divider_width = \(Int(dividerWidth))

        [mail]
        mark_read_on_open = \(markReadOnOpen)
        notify_on_arrival = \(notifyOnArrival)
        dark_email = \(darkEmail)
        block_remote_images = \(blockRemoteImages)

        [compose]
        undo_send_seconds = \(undoSendSeconds)
        markdown = \(markdownCompose)
        snippets = "\(composeSnippets.joined(separator: " | "))"

        [sync]
        idle = \(syncIdle)
        cache_all = \(cacheAllOnConnect)
        poll_seconds = \(pollSeconds)

        [ai]
        provider = "\(aiProvider)"
        base_url = "\(aiBaseUrl)"
        model = "\(aiModel)"
        auto_label = \(aiAutoLabel)
        labels = "\(aiLabels.joined(separator: ", "))"

        [keys]
        \(Config.keyActions.map { "\($0.0) = \"\(keymap[$0.0] ?? "")\"" }.joined(separator: "\n        "))
        """
        try? FileManager.default.createDirectory(at: Config.path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? toml.write(to: Config.path, atomically: true, encoding: .utf8)
        try? signature.write(to: Config.signaturePath, atomically: true, encoding: .utf8)
        let sigs = signatures.filter { !$0.value.isEmpty }
        try? JSONEncoder().encode(sigs).write(to: Config.signaturesPath)
        try? aiKey.write(to: Config.aiKeyPath, atomically: true, encoding: .utf8)
        try? JSONEncoder().encode(notifyCategories).write(to: Config.notifyPath)
    }

    static func hex(_ c: Color) -> String {
        let n = NSColor(c).usingColorSpace(.sRGB) ?? .black
        return String(format: "#%02X%02X%02X",
                      Int((n.redComponent * 255).rounded()),
                      Int((n.greenComponent * 255).rounded()),
                      Int((n.blueComponent * 255).rounded()))
    }

    func load() {
        guard let text = try? String(contentsOf: Config.path, encoding: .utf8) else { return }
        let kv = Config.parseTOML(text)
        if let m = kv["theme.mode"], let parsed = Mode(rawValue: m) { mode = parsed }
        if let a = kv["theme.accent"], let c = Config.color(a) { accent = c }
        if let r = kv["theme.radius"], let v = Double(r) { radius = CGFloat(v) }
        if let s = kv["layout.sidebar_width"], let v = Double(s) { sidebarWidth = max(180, min(420, CGFloat(v))) }
        if let d = kv["layout.divider_width"], let v = Double(d) { dividerWidth = CGFloat(v) }
        if let f = kv["theme.font_size"], let v = Double(f) { fontSize = CGFloat(v) }
        if let fd = kv["theme.font"] { fontDesign = fd }   // didSet pushes it into Theme
        if let den = kv["layout.density"] { compact = den == "compact" }
        if let b = kv["mail.mark_read_on_open"] { markReadOnOpen = (b == "true") }
        if let b = kv["mail.notify_on_arrival"] { notifyOnArrival = (b == "true") }
        if let b = kv["mail.dark_email"] { darkEmail = (b == "true") }
        if let b = kv["mail.block_remote_images"] { blockRemoteImages = (b == "true") }
        if let u = kv["compose.undo_send_seconds"], let v = Int(u) { undoSendSeconds = max(0, min(30, v)) }
        if let b = kv["compose.markdown"] { markdownCompose = (b == "true") }
        if let sn = kv["compose.snippets"] { let parts = sn.components(separatedBy: " | ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }; if !parts.isEmpty { composeSnippets = parts } }
        if let b = kv["sync.idle"] { syncIdle = (b == "true") }
        if let b = kv["sync.cache_all"] { cacheAllOnConnect = (b == "true") }
        if let p = kv["sync.poll_seconds"], let v = Int(p) { pollSeconds = max(5, min(300, v)) }
        signature = (try? String(contentsOf: Config.signaturePath, encoding: .utf8)) ?? signature
        if let d = try? Data(contentsOf: Config.signaturesPath), let m = try? JSONDecoder().decode([String: String].self, from: d) { signatures = m }
        if let d = try? Data(contentsOf: Config.notifyPath), let m = try? JSONDecoder().decode([String: [String]].self, from: d) { notifyCategories = m }
        aiKey = (try? String(contentsOf: Config.aiKeyPath, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? aiKey
        if let pv = kv["ai.provider"], !pv.isEmpty { aiProvider = pv }
        if let bu = kv["ai.base_url"] { aiBaseUrl = bu }
        if let m = kv["ai.model"] { aiModel = m }
        if let b = kv["ai.auto_label"] { aiAutoLabel = (b == "true") }
        if let l = kv["ai.labels"] { aiLabels = l.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        for (action, _) in Config.keyActions { if let k = kv["keys.\(action)"], !k.isEmpty { keymap[action] = k } }
    }

    private func startWatching() {
        let dir = Config.path.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        dirFD = open(dir.path, O_EVTONLY)
        if dirFD >= 0 {
            let d = DispatchSource.makeFileSystemObjectSource(fileDescriptor: dirFD, eventMask: [.write], queue: .main)
            d.setEventHandler { [weak self] in self?.load(); self?.armFileWatch() }
            d.resume()
            dirWatch = d
        }
        armFileWatch()
    }

    private func armFileWatch() {
        guard fileWatch == nil, FileManager.default.fileExists(atPath: Config.path.path) else { return }
        fileFD = open(Config.path.path, O_EVTONLY)
        guard fileFD >= 0 else { return }
        let f = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fileFD, eventMask: [.write, .delete, .rename, .extend], queue: .main)
        f.setEventHandler { [weak self] in
            guard let self else { return }
            self.load()
            if f.data.contains(.delete) || f.data.contains(.rename) {
                f.cancel(); if self.fileFD >= 0 { close(self.fileFD) }
                self.fileFD = -1; self.fileWatch = nil
            }
        }
        f.resume()
        fileWatch = f
    }

    nonisolated static func parseTOML(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        var section = ""
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("[") && line.hasSuffix("]") {
                section = line.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
                continue
            }
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            let rawVal = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            let val: String
            if rawVal.hasPrefix("\""), let close = rawVal.dropFirst().firstIndex(of: "\"") {
                val = String(rawVal[rawVal.index(after: rawVal.startIndex)..<close])   // quoted ⇒ content between quotes, ignore any trailing # comment
            } else if let hash = rawVal.firstIndex(of: "#") {
                val = rawVal[..<hash].trimmingCharacters(in: .whitespaces)               // unquoted ⇒ strip inline comment
            } else {
                val = rawVal
            }
            out[(section.isEmpty ? key : "\(section).\(key)")] = val
        }
        return out
    }

    static func color(_ s: String) -> Color? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("#"), let v = UInt32(t.dropFirst(), radix: 16) {
            return t.count == 7 ? Color(hex: v) : nil
        }
        if t.lowercased().hasPrefix("oklch(") {
            let inner = t.dropFirst(6).dropLast()
            let parts = inner.replacingOccurrences(of: "/", with: " ")
                .split(whereSeparator: { $0 == " " || $0 == "," })
                .compactMap { Double($0) }
            guard parts.count >= 3 else { return nil }
            let (r, g, b) = oklchToSRGB(parts[0], parts[1], parts[2])
            let a = parts.count >= 4 ? parts[3] : 1
            return Color(.sRGB, red: r, green: g, blue: b, opacity: a)
        }
        return nil
    }

    static func oklchToSRGB(_ L: Double, _ C: Double, _ h: Double) -> (Double, Double, Double) {
        let hr = h * .pi / 180
        let a = C * cos(hr), b = C * sin(hr)
        let l_ = L + 0.3963377774 * a + 0.2158037573 * b
        let m_ = L - 0.1055613458 * a - 0.0638541728 * b
        let s_ = L - 0.0894841775 * a - 1.2914855480 * b
        let l = l_ * l_ * l_, m = m_ * m_ * m_, s = s_ * s_ * s_
        let lr =  4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let lg = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let lb = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        func g(_ x: Double) -> Double {
            let c = max(0, min(1, x))
            return c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
        }
        return (g(lr), g(lg), g(lb))
    }
}
