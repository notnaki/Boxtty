import SwiftUI

struct PaletteAction: Identifiable {
    let id = UUID()
    let label: String
    let hint: String?
    let run: () -> Void
}

struct CommandPaletteView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var config: Config
    @State private var query = ""
    @State private var active = 0
    @FocusState private var focused: Bool

    private var actions: [PaletteAction] {
        var base = [
            PaletteAction(label: "compose new message", hint: "⌘N") { state.compose() },
            PaletteAction(label: "go to all inboxes", hint: "⌘0") { state.scope = .allInboxes; state.back() },
            PaletteAction(label: "split reading pane", hint: "⌘D") { state.split() },
            PaletteAction(label: "toggle sidebar", hint: "⌘B") { state.sidebarCollapsed.toggle() },
            PaletteAction(label: "toggle density", hint: "⇧⌘D") { config.compact.toggle() },
            PaletteAction(label: "open settings", hint: "⌘,") { state.settingsOpen = true },
            PaletteAction(label: "filters / rules", hint: nil) { state.filtersOpen = true },
            PaletteAction(label: "connect an account", hint: nil) { state.connectOpen = true },
            PaletteAction(label: "mark all inbox read", hint: nil) { state.markAllRead() },
            PaletteAction(label: "mark visible as read", hint: nil) { state.markVisibleRead() },
            PaletteAction(label: "next unread message", hint: nil) { state.nextUnread() },
            PaletteAction(label: state.caching ? "caching all mail…" : "cache all mail", hint: nil) { state.cacheAllMail() },
            PaletteAction(label: "scheduled" + (state.scheduled.isEmpty ? "" : " (\(state.scheduled.count))"), hint: nil) { state.scheduledOpen = true },
            PaletteAction(label: "reply", hint: "r") { if let id = state.actionTargetId, let t = state.threads.first(where: { $0.id == id }) { state.reply(t) } },
            PaletteAction(label: "reply all", hint: "a") { if let id = state.actionTargetId, let t = state.threads.first(where: { $0.id == id }) { state.replyAll(t) } },
            PaletteAction(label: "forward", hint: "f") { if let id = state.actionTargetId, let t = state.threads.first(where: { $0.id == id }) { state.forward(t) } },
            PaletteAction(label: "mark as spam", hint: "!") { if let id = state.actionTargetId { state.markSpam(id) } },
            PaletteAction(label: "AI: summarize thread", hint: nil) { if let id = state.actionTargetId, let t = state.threads.first(where: { $0.id == id }) { state.runAI(.summarize, t) } },
            PaletteAction(label: "AI: smart reply", hint: nil) { if let id = state.actionTargetId, let t = state.threads.first(where: { $0.id == id }) { state.runAI(.smartReply, t) } },
            PaletteAction(label: "AI: action items", hint: nil) { if let id = state.actionTargetId, let t = state.threads.first(where: { $0.id == id }) { state.runAI(.actionItems, t) } },
        ]
        for acc in state.accounts {
            base.append(PaletteAction(label: "switch to \(acc.email)", hint: nil) { state.scope = .account(acc.id); state.back() })
        }
        return base
    }
    private var filtered: [PaletteAction] {
        query.isEmpty ? actions : actions.filter { $0.label.lowercased().contains(query.lowercased()) }
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.45).ignoresSafeArea().onTapGesture { close() }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Text("›").font(Theme.mono(15, .semibold)).foregroundStyle(config.accent)
                    TextField("type a command", text: $query)
                        .textFieldStyle(.plain).font(Theme.mono(14)).focused($focused)
                        .onKeyPress(.downArrow) { active = filtered.isEmpty ? 0 : min(active + 1, filtered.count - 1); return .handled }
                        .onKeyPress(.upArrow) { active = max(active - 1, 0); return .handled }
                        .onKeyPress(.return) { runActive(); return .handled }
                        .onKeyPress(.escape) { close(); return .handled }
                        .onChange(of: query) { active = 0 }
                }
                .padding(.horizontal, 16).padding(.vertical, 13)
                Divider().overlay(Theme.line)
                ScrollView {
                    VStack(spacing: 1) {
                        ForEach(Array(filtered.enumerated()), id: \.element.id) { i, action in
                            HStack(spacing: 8) {
                                Rectangle().fill(i == active ? config.accent : .clear).frame(width: 2, height: 14)
                                Text(action.label).font(Theme.mono(12.5))
                                Spacer()
                                if let h = action.hint { Text(h).kbdChip() }
                            }
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .background(i == active ? config.accent.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .foregroundStyle(i == active ? Theme.text : Theme.body)
                            .contentShape(Rectangle())
                            .onTapGesture { active = i; runActive() }
                            .onHover { if $0 { active = i } }
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 320)
            }
            .frame(width: 560)
            .background(Theme.elevated, in: RoundedRectangle(cornerRadius: config.radius + 2, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: config.radius + 2, style: .continuous).stroke(Theme.line, lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 36, y: 18)
            .padding(.top, 120)
        }
        .onAppear { focused = true }
    }

    private func runActive() {
        guard filtered.indices.contains(active) else { return }
        let action = filtered[active]; close(); action.run()
    }
    private func close() { state.paletteOpen = false }
}
