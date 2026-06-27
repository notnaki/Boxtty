import SwiftUI

struct ThreadDetailView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var config: Config
    var threadId: Int? = nil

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
                            .padding(.horizontal, 28).padding(.top, 22).padding(.bottom, 16)
                        let msgs = state.bodies[thread.id] ?? []
                        ForEach(Array(msgs.enumerated()), id: \.element.id) { i, msg in
                            MessageBlock(message: msg, startExpanded: i == 0)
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
            Spacer()
            iconButton(thread.starred ? "star.fill" : "star", help: "Star (s)", active: thread.starred) { state.toggleStar(thread.id) }
            iconButton(thread.unread ? "envelope.badge" : "envelope.open", help: "Toggle read (u)") { state.toggleRead(thread.id) }
            if thread.snoozedUntil != nil {
                iconButton("tray.and.arrow.down", help: "Back to inbox") { state.unsnooze(thread.id) }
            } else if !thread.trashed {
                Menu {
                    ForEach(SnoozePreset.allCases) { p in
                        Button { state.snooze(thread.id, until: p.date()) } label: { Label(p.label, systemImage: p.icon) }
                    }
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
            iconButton("arrowshape.turn.up.left", help: "Reply (r)") { state.reply(thread) }
            iconButton("arrowshape.turn.up.left.2", help: "Reply all (a)") { state.replyAll(thread) }
            iconButton("arrowshape.turn.up.right", help: "Forward (f)") { state.forward(thread) }
        }
        .padding(.leading, 14).padding(.trailing, 10).frame(height: 48)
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

private struct MessageBlock: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var config: Config
    let message: Message
    @State private var expanded: Bool
    @State private var webHeight: CGFloat = 120   // closer to a typical message ⇒ less load-time height jump
    init(message: Message, startExpanded: Bool = true) { self.message = message; _expanded = State(initialValue: startExpanded) }
    private var preview: String { message.bodyText.split(separator: "\n").first.map(String.init) ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: expanded ? 10 : 0) {
            Button { withAnimation(.easeOut(duration: 0.16)) { expanded.toggle() } } label: {
                HStack(alignment: .center, spacing: 9) {
                    Avatar(name: message.from, size: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 8) {
                            Text(message.from).font(Theme.mono(12.5, .semibold)).foregroundStyle(Theme.text)
                            if expanded { Text(message.fromEmail).font(Theme.mono(11)).foregroundStyle(Theme.faint) }
                        }
                        if expanded {
                            Text("to \(message.to.joined(separator: ", "))").font(Theme.mono(11)).foregroundStyle(Theme.faint)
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
                    MailWebView(html: html, height: $webHeight, darkEmail: config.darkEmail)
                        .frame(height: webHeight)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(message.bodyText).font(Theme.mono(12.5)).foregroundStyle(Theme.body).lineSpacing(5)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                if !message.attachments.isEmpty { attachmentRow }
            }
        }
        .padding(.horizontal, 28).padding(.vertical, expanded ? 18 : 11)
    }

    private var attachmentRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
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
