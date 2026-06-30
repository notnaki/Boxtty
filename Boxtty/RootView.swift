import SwiftUI

struct RootView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var config: Config
    @FocusState private var keyFocus: Bool
    @State private var pendingG = false   // vim-style: g then a folder key

    private var windowRadius: CGFloat { config.radius }
    private var reading: Bool { !state.panes.isEmpty }   // a mail is open

    private func handleKey(_ p: KeyPress) -> KeyPress.Result {
        if state.editing || state.anyModalOpen { return .ignored }   // typing in search, or a sheet is up — don't fire list shortcuts behind it
        if pendingG {
            pendingG = false
            switch p.characters {
            case "i": state.go(.inbox);   return .handled
            case "s": state.go(.starred); return .handled
            case "e": state.go(.sent);    return .handled
            case "d": state.go(.drafts);  return .handled
            case "a": state.go(.archive); return .handled
            case "z": state.go(.snoozed); return .handled
            case "t": state.go(.trash);   return .handled
            case "g": if let f = state.visibleThreads.first?.id { state.cursorId = f }; return .handled  // gg ⇒ top
            default:  break
            }
        }
        if p.characters == "g", p.modifiers.isEmpty { pendingG = true; return .handled }
        if p.characters == "G" { if let l = state.visibleThreads.last?.id { state.cursorId = l }; return .handled }  // G ⇒ bottom
        if p.characters == "/", p.modifiers.isEmpty { state.focusSearchTick += 1; return .handled }
        if p.characters == "?" { state.helpOpen = true; return .handled }
        if p.modifiers.contains(.option) {     // ⌥←/⌥→ cycle accounts (companion to the swipe + dot rail)
            if p.key == .leftArrow  { state.cycleScope(-1); return .handled }
            if p.key == .rightArrow { state.cycleScope(1);  return .handled }
        }
        if p.key == .tab, state.panes.count > 1 {     // Tab / ⇧Tab cycle split reading panes
            let n = state.panes.count
            state.focusPane(p.modifiers.contains(.shift) ? (state.focusedPane - 1 + n) % n : (state.focusedPane + 1) % n)
            return .handled
        }
        if p.modifiers.contains(.command) {
            switch p.characters {
            case "a": state.selectAllVisible(); return .handled
            case "r": state.reload();           return .handled
            case "f": state.focusSearchTick += 1; return .handled
            default:
                if let n = Int(p.characters), n >= 0 {   // ⌘0 ⇒ all inboxes, ⌘1…⌘9 ⇒ account N
                    let scopes = state.orderedScopes
                    if n < scopes.count { state.go(scope: scopes[n]); return .handled }
                }
                return .ignored
            }
        }
        switch p.key {
        case .upArrow:   state.move(by: -1); return .handled
        case .downArrow: state.move(by: 1);  return .handled
        case .return:    state.openCursor(); return .handled
        case .escape:
            if state.hasSelection { state.clearSelection(); return .handled }
            if reading { state.back(); return .handled }
            return .ignored
        case .deleteForward, .delete:
            if state.hasSelection { state.trashSelected() } else if let id = state.actionTargetId { state.trash(id) }
            return .handled
        default: break
        }
        if let action = config.actionForKey(p.characters) { performKeyAction(action); return .handled }
        return .ignored
    }

    private func performKeyAction(_ a: String) {
        func target(_ run: (MailThread) -> Void) { if let id = state.actionTargetId, let t = state.threads.first(where: { $0.id == id }) { run(t) } }
        switch a {
        case "next": state.move(by: 1)
        case "prev": state.move(by: -1)
        case "open": state.openCursor()
        case "back": state.back()
        case "select": if let id = state.cursorId ?? state.actionTargetId { state.toggleSelect(id) }
        case "archive": if state.hasSelection { state.archiveSelected() } else if let id = state.actionTargetId { state.archive(id) }
        case "star": if state.hasSelection { state.starSelected() } else if let id = state.actionTargetId { state.toggleStar(id) }
        case "read": if state.hasSelection { state.readSelected() } else if let id = state.actionTargetId { state.toggleRead(id) }
        case "snooze": if state.hasSelection { state.snoozeSelected() } else if let id = state.actionTargetId { state.snooze(id) }
        case "compose": state.compose()
        case "reply": target { state.reply($0) }
        case "replyAll": target { state.replyAll($0) }
        case "forward": target { state.forward($0) }
        case "spam": if let id = state.actionTargetId { state.markSpam(id) }
        case "nextUnread": state.nextUnread()
        default: break
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Theme.backdrop.ignoresSafeArea()

            VStack(spacing: 0) {
                TitleBar(state: state, config: config)

                HStack(spacing: 0) {
                    if !state.sidebarCollapsed {
                        SidebarView()
                            .frame(width: state.sidebarWidth)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                        SidebarResizer(state: state)
                            .frame(width: config.dividerWidth)
                    }

                    // Content: the list. Full width until a mail is open; then the
                    // list shrinks to a resizable column with the reading pane(s).
                    HStack(spacing: 0) {
                        ThreadListView()
                            .frame(minWidth: reading ? 280 : nil, maxWidth: reading ? config.listWidth : .infinity)
                            .id(state.scope)
                            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                    removal: .opacity))
                            .animation(.easeOut(duration: 0.22), value: state.scope)

                        if reading {
                            PaneResizer(config: config)
                                .frame(width: 8)
                                .overlay(Rectangle().fill(Theme.line).frame(width: 1))

                            HStack(spacing: 0) {
                                ForEach(Array(state.panes.enumerated()), id: \.element) { i, tid in
                                    ThreadDetailView(threadId: tid)
                                        .frame(maxWidth: .infinity)
                                        .contentShape(Rectangle())
                                        .onTapGesture { state.focusPane(i) }
                                        .cornerTicks(state.panes.count > 1 && i == state.focusedPane,
                                                     color: config.accent.opacity(0.6), inset: 3)
                                    if i < state.panes.count - 1 {
                                        Rectangle().fill(Theme.line).frame(width: 1)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .cornerTicks(state.panes.count == 1, color: config.accent.opacity(0.55), inset: 4)
                        }
                    }
                    .background(Theme.canvas)
                    .background(SwipeCatcher { state.cycleScope($0) })
                    .clipShape(RoundedRectangle(cornerRadius: windowRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: windowRadius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
                    .padding(.bottom, 8)
                    .padding(.trailing, 8)
                }
            }
            .ignoresSafeArea()

            WindowConfigurator(state: state, config: config).frame(width: 0, height: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusable()
        .focusEffectDisabled()
        .focused($keyFocus)
        .onKeyPress { handleKey($0) }
        .onAppear { keyFocus = true; state.configRef = config; state.refreshBadge(); state.autoConnect(); state.startControl() }
        .onChange(of: state.paletteOpen) { if !state.paletteOpen { keyFocus = true } }
        .onChange(of: state.composeOpen) { keyFocus = !state.composeOpen }   // release root key focus so the compose overlay owns the keyboard
        .onChange(of: state.settingsOpen) { if !state.settingsOpen { keyFocus = !state.composeOpen } }   // ⌘, can open settings over compose; don't steal its focus on close
        .onChange(of: state.connectOpen) { if !state.connectOpen { keyFocus = !state.composeOpen } }
        .onChange(of: state.scheduledOpen) { if !state.scheduledOpen { keyFocus = true } }
        .onChange(of: state.aiOpen) { if !state.aiOpen { keyFocus = true } }
        .onChange(of: state.filtersOpen) { if !state.filtersOpen { keyFocus = true } }
        .onChange(of: state.snoozePickerOpen) { if !state.snoozePickerOpen { keyFocus = true } }
        .onChange(of: state.helpOpen) { if !state.helpOpen { keyFocus = true } }
        .onChange(of: state.newLabelOpen) { if !state.newLabelOpen { keyFocus = true } }
        .preferredColorScheme(config.colorScheme)
        .sheet(isPresented: $state.connectOpen) { ConnectAccountView() }
        .sheet(isPresented: $state.settingsOpen) { SettingsView() }
        .sheet(isPresented: $state.snoozePickerOpen) { SnoozePickerView() }
        .sheet(isPresented: $state.helpOpen) { HelpView() }
        .sheet(isPresented: $state.newLabelOpen) { NewLabelView() }
        .sheet(isPresented: $state.scheduledOpen) { ScheduledView() }
        .sheet(isPresented: $state.aiOpen) { AIResultView() }
        .sheet(isPresented: $state.filtersOpen) { FiltersView() }
        .overlay(alignment: .bottom) { ToastView(state: state, config: config) }
        .overlay { if state.paletteOpen { CommandPaletteView() } }
        .overlay { if state.composeOpen { ComposeView().transition(.opacity) } }
    }
}
