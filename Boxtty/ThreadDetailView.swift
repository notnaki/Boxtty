import SwiftUI
import AppKit

struct ThreadDetailView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var config: Config
    var threadId: Int? = nil
    @State private var expandTick = 0
    @State private var expandTarget = true

    private var resolved: MailThread? {
        if let id = threadId { return state.threads.first { $0.id == id } }
        return state.selectedThread
    }

    var body: some View {
        if let thread = resolved {
            VStack(spacing: 0) {
                header(thread)
                Divider().overlay(Theme.line)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(thread.subject).font(Theme.mono(19, .semibold)).foregroundStyle(Theme.text)
                            .padding(.horizontal, 28).padding(.top, 22).padding(.bottom, 6)
                        if state.accounts.count > 1, let email = state.accountEmail(thread.accountId) {
                            HStack(spacing: 6) {
                                Circle().fill(Theme.accountTint(thread.accountId)).frame(width: 7, height: 7)
                                Text(email).font(Theme.mono(10.5)).foregroundStyle(Theme.faint)
                            }.padding(.horizontal, 28).padding(.bottom, 14)
                        } else {
                            Color.clear.frame(height: 10)
                        }
                        let msgs = state.bodies[thread.id] ?? []
                        ForEach(Array(msgs.enumerated()), id: \.element.id) { i, msg in
                            MessageBlock(message: msg, startExpanded: i == 0, expandTick: expandTick, expandTarget: expandTarget)
                            Divider().overlay(Theme.line)
                        }
                        if msgs.isEmpty {
                            Text("loading…").font(Theme.mono(11)).foregroundStyle(Theme.faint)
                                .padding(.horizontal, 28).padding(.vertical, 18)
                        }
                    }
                    .frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(Theme.canvas)
            .onAppear { state.loadBodies(thread) }
        } else {
            Color.clear
        }
    }

    private func header(_ thread: MailThread) -> some View {
        HStack(spacing: 2) {
            iconButton("chevron.left", help: "Close pane (⌘[)") {
                if let id = threadId { state.closePaneByThread(id) } else { state.back() }
            }
            iconButton(expandTarget ? "rectangle.compress.vertical" : "rectangle.expand.vertical",
                       help: expandTarget ? "Collapse all" : "Expand all") { expandTarget.toggle(); expandTick += 1 }
            Spacer()
            Menu {
                ForEach(AIKind.allCases) { k in
                    Button { state.runAI(k, thread) } label: { Label(k.title, systemImage: k.icon) }
                }
            } label: {
                Image(systemName: "sparkles").font(.system(size: 14)).foregroundStyle(Theme.muted)
                    .frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("AI assist")
            if !state.labels(for: thread.accountId).isEmpty {
                Menu {
                    ForEach(state.labels(for: thread.accountId).sorted { $0.value.lowercased() < $1.value.lowercased() }, id: \.key) { id, name in
                        Button { state.toggleLabel(thread, id: id, name: name) } label: {
                            if thread.labels.contains(id) { Label(name, systemImage: "checkmark") } else { Text(name) }
                        }
                    }
                    Divider()
                    Button { state.newLabelThread = thread.id; state.newLabelOpen = true } label: { Label("new label…", systemImage: "plus") }
                } label: {
                    Image(systemName: "tag").font(.system(size: 14)).foregroundStyle(Theme.muted)
                        .frame(width: 30, height: 30).contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Apply label")
            }
            iconButton(thread.starred ? "star.fill" : "star", help: "Star (s)", active: thread.starred) { state.toggleStar(thread.id) }
            iconButton(thread.unread ? "envelope.badge" : "envelope.open", help: "Toggle read (u)") { state.toggleRead(thread.id) }
            if thread.lastMessageId?.nilIfEmpty != nil {
                iconButton("safari", help: "Open in Gmail") { openInGmail(thread) }
            }
            if thread.snoozedUntil != nil {
                iconButton("tray.and.arrow.down", help: "Back to inbox") { state.unsnooze(thread.id) }
            } else if !thread.trashed {
                Menu {
                    ForEach(SnoozePreset.allCases) { p in
                        Button { state.snooze(thread.id, until: p.date()) } label: { Label(p.label, systemImage: p.icon) }
                    }
                    Divider()
                    Button { state.snoozePickerFor = thread.id; state.snoozePickerOpen = true } label: { Label("pick date & time…", systemImage: "calendar") }
                } label: {
                    Image(systemName: "moon.zzz").font(.system(size: 14)).foregroundStyle(Theme.muted)
                        .frame(width: 30, height: 30).contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Snooze (z = tomorrow)")
            }
            if thread.trashed {
                iconButton("tray.and.arrow.up", help: "Restore to inbox") { state.untrash(thread.id) }
                iconButton("trash.slash", help: "Delete forever", danger: true) { state.deleteForever(thread.id) }
            } else {
                iconButton("archivebox", help: "Archive (e)") { state.archive(thread.id) }
                iconButton("exclamationmark.octagon", help: "Mark spam (!)") { state.markSpam(thread.id) }
                iconButton("trash", help: "Trash (⌫)") { state.trash(thread.id) }
            }
            Divider().frame(height: 16).overlay(Theme.line).padding(.horizontal, 4)
            iconButton("wand.and.stars", help: "AI reply — draft a reply with AI") { state.runAI(.smartReply, thread) }
            iconButton("arrowshape.turn.up.left", help: "Reply (r)") { state.reply(thread) }
            iconButton("arrowshape.turn.up.left.2", help: "Reply all (a)") { state.replyAll(thread) }
            iconButton("arrowshape.turn.up.right", help: "Forward (f)") { state.forward(thread) }
            if let sender = senderEmail(thread) {
                iconButton("square.and.pencil", help: "Email this sender") {
                    state.composeNew(to: sender, subject: "", body: "")
                }
            }
        }
        .padding(.leading, 14).padding(.trailing, 10).frame(height: 48)
    }

    /// Sender address for a fresh compose: latest message's from, else the thread's reply target, else display sender.
    private func senderEmail(_ thread: MailThread) -> String? {
        let candidate = state.bodies[thread.id]?.last?.fromEmail
            ?? thread.fromEmail
            ?? thread.sender
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        // thread.sender is a display name; only offer the action for a real address.
        return ContactBook.isEmail(trimmed) ? trimmed : nil
    }

    private func openInGmail(_ thread: MailThread) {
        guard let mid = thread.lastMessageId,
              let url = Self.gmailWebURL(messageId: mid, email: state.accountEmail(thread.accountId) ?? "") else { return }
        NSWorkspace.shared.open(url)
    }
    /// Deep-link to the conversation in Gmail web via an rfc822msgid: search (robust across id formats).
    static func gmailWebURL(messageId: String, email: String) -> URL? {
        let clean = messageId.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
        guard !clean.isEmpty else { return nil }
        // /u/<email> picks the right signed-in account; 0 = first. Encode defensively (normal emails are unchanged).
        let user = email.isEmpty ? "0" : (email.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? email)
        let q = "rfc822msgid:\(clean)".addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? clean
        return URL(string: "https://mail.google.com/mail/u/\(user)/#search/\(q)")
    }
    private func iconButton(_ name: String, help: String, active: Bool = false, danger: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 14))
                .foregroundStyle(active ? config.accent : (danger ? Color(hex: 0xE0533B) : Theme.muted))
                .frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help)
    }
}

struct MessageBlock: View {   // internal (not private) so SelfCheck can reach the static unsubURL parser
    @EnvironmentObject var state: AppState
    @EnvironmentObject var config: Config
    let message: Message
    @State private var expanded: Bool
    @State private var webHeight: CGFloat = 120   // closer to a typical message ⇒ less load-time height jump
    @State private var showImages = false
    @State private var showQuoted = false
    var expandTick: Int = 0
    var expandTarget: Bool = true
    init(message: Message, startExpanded: Bool = true, expandTick: Int = 0, expandTarget: Bool = true) {
        self.message = message; self.expandTick = expandTick; self.expandTarget = expandTarget
        _expanded = State(initialValue: startExpanded)
    }
    private var preview: String { message.bodyText.split(separator: "\n").first.map(String.init) ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: expanded ? 10 : 0) {
            Button { withAnimation(.easeOut(duration: 0.16)) { expanded.toggle() } } label: {
                HStack(alignment: .center, spacing: 9) {
                    Avatar(name: message.from, size: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 8) {
                            Text(message.from).font(Theme.mono(12.5, .semibold)).foregroundStyle(Theme.text)
                            if expanded {
                                Text(message.fromEmail).font(Theme.mono(11)).foregroundStyle(Theme.faint)
                                Button { state.search = "from:\(message.fromEmail)" } label: {
                                    Image(systemName: "magnifyingglass").font(.system(size: 8)).foregroundStyle(Theme.faint)
                                }.buttonStyle(.plain).help("see all from \(message.fromEmail)")
                            }
                        }
                        if expanded {
                            Text("to \(message.to.joined(separator: ", "))").font(Theme.mono(11)).foregroundStyle(Theme.faint).lineLimit(2)
                            if !message.cc.isEmpty {
                                Text("cc \(message.cc.joined(separator: ", "))").font(Theme.mono(11)).foregroundStyle(Theme.faint).lineLimit(2)
                            }
                        } else {
                            Text(preview).font(Theme.mono(11)).foregroundStyle(Theme.faint).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    Text(shortTime(message.date)).font(Theme.mono(11)).foregroundStyle(Theme.faint)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded {
                if let html = message.html, !html.isEmpty {
                    let block = config.blockRemoteImages && !showImages && !state.imagesAllowed(message.fromEmail) && MailWebView.hasRemoteImages(html)
                    if block { imageBar }
                    MailWebView(html: block ? MailWebView.blockRemoteImages(html) : html, height: $webHeight, darkEmail: config.darkEmail)
                        .frame(height: webHeight)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    let (main, quoted) = Self.splitQuote(message.bodyText)
                    Text(main).font(Theme.mono(12.5)).foregroundStyle(Theme.body).lineSpacing(5)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    if let quoted, !quoted.isEmpty {
                        Button { withAnimation(.easeOut(duration: 0.15)) { showQuoted.toggle() } } label: {
                            Text("···").font(Theme.mono(12, .semibold)).foregroundStyle(Theme.muted)
                                .padding(.horizontal, 9).padding(.vertical, 1)
                                .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 6))
                        }.buttonStyle(.plain).padding(.vertical, 2)
                        if showQuoted {
                            Text(quoted).font(Theme.mono(12)).foregroundStyle(Theme.faint).lineSpacing(4)
                                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                if let lu = message.listUnsubscribe, let url = Self.unsubURL(lu) {
                    Button {
                        if message.listUnsubscribeOneClick, url.scheme?.hasPrefix("http") == true {
                            state.oneClickUnsubscribe(url)   // RFC 8058 one-click, no browser
                        } else if url.scheme == "mailto" {
                            let addr = url.absoluteString.replacingOccurrences(of: "mailto:", with: "").components(separatedBy: "?").first ?? ""
                            state.composeNew(to: addr, subject: "Unsubscribe", body: "Please unsubscribe me from this list.")
                        } else { NSWorkspace.shared.open(url) }
                    } label: {
                        HStack(spacing: 5) { Image(systemName: "nosign").font(.system(size: 9)); Text("unsubscribe").font(Theme.mono(10.5)) }
                            .foregroundStyle(Theme.muted).padding(.horizontal, 8).padding(.vertical, 3)
                            .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
                    }.buttonStyle(.plain).padding(.top, 4).help("unsubscribe from this sender")
                }
                if !message.attachments.isEmpty { attachmentRow }
            }
        }
        .padding(.horizontal, 28).padding(.vertical, expanded ? 18 : 11)
        .onChange(of: expandTick) { if expandTick > 0 { withAnimation(.easeOut(duration: 0.15)) { expanded = expandTarget } } }
    }

    private var imageBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "photo").font(.system(size: 11)).foregroundStyle(Theme.faint)
            Text("Remote images hidden for privacy").font(Theme.mono(11)).foregroundStyle(Theme.muted)
            Spacer()
            Button { state.allowImages(from: message.fromEmail); showImages = true } label: {
                Text("always").font(Theme.mono(11)).foregroundStyle(Theme.muted)
            }.buttonStyle(.plain).help("always show images from \(message.fromEmail)")
            Button { showImages = true } label: {
                Text("show images").font(Theme.mono(11, .medium)).foregroundStyle(config.accent)
            }.buttonStyle(.plain)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Theme.surface2.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Split a plain-text body at the quote boundary (ported from Caelis mime::split_quoted).
    static func unsubURL(_ header: String) -> URL? {
        let parts = header.components(separatedBy: ",")
        func clean(_ p: String) -> String { p.trimmingCharacters(in: CharacterSet(charactersIn: " <>\t")) }
        if let https = parts.map(clean).first(where: { $0.hasPrefix("http") }) { return URL(string: https) }
        if let mail = parts.map(clean).first(where: { $0.hasPrefix("mailto:") }) { return URL(string: mail) }
        return nil
    }
        static func splitQuote(_ text: String) -> (String, String?) {
        let lines = text.components(separatedBy: "\n")
        for (i, raw) in lines.enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let isAttr = line.hasPrefix("On ") && line.hasSuffix("wrote:")
            if isAttr || line.hasPrefix("-----Original") || line.hasPrefix(">") {
                let body = lines[..<i].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                let quote = lines[i...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                return quote.isEmpty ? (body, nil) : (body, quote)
            }
        }
        return (text, nil)
    }

    private var attachmentRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if message.attachments.count > 1 {
                    Button { for a in message.attachments { state.saveAttachment(a, from: message) } } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down.circle").font(.system(size: 11))
                            Text("save all (\(message.attachments.count))").font(Theme.mono(11))
                        }
                        .foregroundStyle(config.accent)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Theme.elevated, in: Capsule())
                        .overlay(Capsule().stroke(config.accent.opacity(0.4), lineWidth: 1))
                    }.buttonStyle(.plain).help("Download all attachments")
                }
                ForEach(message.attachments, id: \.self) { att in
                    Button { state.saveAttachment(att, from: message) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: Self.icon(att.mime)).font(.system(size: 11))
                            Text(att.name).font(Theme.mono(11)).lineLimit(1)
                            Text(att.humanSize).font(Theme.mono(10)).foregroundStyle(Theme.faint)
                        }
                        .foregroundStyle(Theme.body)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Theme.elevated, in: Capsule())
                        .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
                    }
                    .buttonStyle(.plain).help("Download \(att.name)")
                }
            }
            .padding(.top, 4)
        }
    }
    private static func icon(_ mime: String) -> String {
        let m = mime.lowercased()
        if m.hasPrefix("image/") { return "photo" }
        if m.hasPrefix("video/") { return "film" }
        if m.hasPrefix("audio/") { return "waveform" }
        if m.contains("pdf") { return "doc.richtext" }
        if m.contains("zip") || m.contains("compressed") || m.contains("tar") { return "doc.zipper" }
        return "paperclip"
    }
}
