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
                       selected: state.scope == .allInboxes && state.folder == .inbox) {
                    state.scope = .allInboxes; state.go(.inbox)
                }
                SectionHeader("accounts")
                ForEach(state.accounts) { acc in
                    NavRow(icon: acc.provider == .gmail ? "envelope" : "envelope.badge",
                           label: acc.email, selected: state.scope == .account(acc.id)) {
                        state.go(scope: .account(acc.id))
                    }
                }
                SectionHeader("mailboxes")
                ForEach(Folder.allCases, id: \.self) { f in
                    NavRow(icon: f.icon, label: f.title, selected: state.folder == f, badge: count(f)) { state.go(f) }
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 6)
        }
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .safeAreaInset(edge: .bottom, spacing: 0) {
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

private struct NavRow: View {
    @EnvironmentObject var config: Config
    let icon: String
    let label: String
    var selected: Bool = false
    var badge: Int = 0
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                RoundedRectangle(cornerRadius: 1).fill(selected ? config.accent : .clear).frame(width: 2, height: 14)
                Image(systemName: icon).font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(selected ? Theme.text : Theme.muted).frame(width: 16)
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
