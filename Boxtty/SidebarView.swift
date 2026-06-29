import SwiftUI

struct SidebarView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var config: Config

    private func count(_ f: Folder) -> Int {
        if f == .inbox { return state.inboxUnread }
        return state.threads.filter { f.contains($0) && $0.unread }.count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                NavRow(icon: "square.and.pencil", label: "compose") { state.compose() }
                NavRow(icon: "magnifyingglass", label: "search") { state.paletteOpen = true }
                NavRow(icon: "tray.2", label: "all inboxes",
                       selected: state.scope == .allInboxes && state.folder == .inbox,
                       badge: state.inboxUnread) {
                    state.scope = .allInboxes; state.go(.inbox)
                }
                SectionHeader("accounts")
                ForEach(state.accounts) { acc in
                    NavRow(icon: acc.provider == .gmail ? "envelope" : "envelope.badge",
                           label: acc.email, selected: state.scope == .account(acc.id),
                           badge: state.accountUnread(acc.id), tintDot: Theme.accountTint(acc.id)) {
                        state.go(scope: .account(acc.id))
                    }
                }
                SectionHeader("mailboxes")
                ForEach(Folder.allCases, id: \.self) { f in
                    NavRow(icon: f.icon, label: f.title, selected: state.folder == f, badge: count(f)) { state.go(f) }
                }
                if state.hasLabels {
                    SectionHeader("labels")
                    ForEach(state.allLabelNames, id: \.self) { name in
                        NavRow(icon: "tag", label: name) {
                            state.search = name.contains(" ") ? "label:\"\(name)\"" : "label:\(name)"
                        }
                    }
                }
                if !state.savedSearches.isEmpty {
                    SectionHeader("searches")
                    ForEach(state.savedSearches, id: \.self) { q in
                        NavRow(icon: "magnifyingglass", label: q) { state.search = q }
                            .contextMenu { Button("Remove") { state.toggleSavedSearch(q) } }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 6)
        }
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if state.isConnected && state.accounts.count > 1 {   // single account ⇒ rail is just two redundant dots
                    AccountDots().padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 2)
                }
                HStack {
                    Button { state.settingsOpen = true } label: {
                        Label("settings", systemImage: "gearshape").font(Theme.mono(11)).foregroundStyle(Theme.muted)
                    }.buttonStyle(.plain)
                    Spacer()
                    Button { state.connectOpen = true } label: {
                        Text("add account").font(Theme.mono(11, .medium))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.line, lineWidth: 1))
                    }.buttonStyle(.plain).foregroundStyle(Theme.text)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
            }
        }
    }
}

/// Arc-style account switcher rail: a strip of colored dots (an "all inboxes" dot first, then one
/// per account). Click a dot to switch scope; the active dot scales up with a ring.
private struct AccountDots: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        HStack(spacing: 10) {
            dot(.allInboxes, color: Theme.muted, all: true, help: "all inboxes", unread: state.inboxUnread)
            ForEach(state.accounts) { acc in
                dot(.account(acc.id), color: Theme.accountTint(acc.id), all: false, help: acc.email, unread: state.accountUnread(acc.id))
            }
            Spacer(minLength: 0)
        }
    }
    @ViewBuilder private func dot(_ scope: MailboxScope, color: Color, all: Bool, help: String, unread: Int) -> some View {
        let on = state.scope == scope
        Button { withAnimation(.easeOut(duration: 0.2)) { state.go(scope: scope) } } label: {
            HStack(spacing: 4) {
                ZStack {
                    Circle().fill(color).frame(width: 9, height: 9)
                    if all { Circle().fill(Theme.surface).frame(width: 3.5, height: 3.5) }
                }
                .opacity(on ? 1 : 0.4)
                .scaleEffect(on ? 1.18 : 1)
                .overlay(Circle().stroke(color.opacity(on ? 0.45 : 0), lineWidth: 2).frame(width: 15, height: 15))
                .frame(width: 16, height: 16)
                if unread > 0 {
                    Text(unread > 99 ? "99+" : "\(unread)")
                        .font(Theme.mono(9, on ? .semibold : .regular))
                        .foregroundStyle(on ? Theme.text : Theme.faint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help)
        .animation(.easeOut(duration: 0.18), value: on)
    }
}

private struct NavRow: View {
    @EnvironmentObject var config: Config
    let icon: String
    let label: String
    var selected: Bool = false
    var badge: Int = 0
    var tintDot: Color? = nil
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                RoundedRectangle(cornerRadius: 1).fill(selected ? config.accent : .clear).frame(width: 2, height: 14)
                if let d = tintDot {
                    Circle().fill(d).frame(width: 8, height: 8).frame(width: 16)
                } else {
                    Image(systemName: icon).font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(selected ? Theme.text : Theme.muted).frame(width: 16)
                }
                Text(label).font(Theme.mono(12, selected ? .medium : .regular))
                    .foregroundStyle(selected ? Theme.text : Theme.body).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                if badge > 0 {
                    Text("\(badge)").font(Theme.mono(9.5, .medium)).foregroundStyle(config.accent)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(config.accent.opacity(0.14), in: Capsule())
                }
            }
            .padding(.trailing, 8).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 6).fill(selected ? config.accent.opacity(0.12) : (hovering ? Color.white.opacity(0.035) : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct SectionHeader: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title.uppercased()).font(Theme.label()).tracking(1.2).foregroundStyle(Theme.faint)
            .padding(.horizontal, 12).padding(.top, 18).padding(.bottom, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
