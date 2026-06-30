import SwiftUI

struct SidebarView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var config: Config

    // per-account mailbox list (Snoozed/Trash live elsewhere; Trash shows up as a Gmail label)
    private let accountFolders: [Folder] = [.inbox, .starred, .drafts, .sent, .archive]
    private var snoozedCount: Int { state.threads.filter { $0.snoozedUntil != nil && !$0.trashed }.count }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ComposeButton()
                SearchButton().padding(.top, 7).padding(.bottom, 4)

                // cross-account rows
                Row(icon: "circle.circle", label: "Unified Inbox",
                    selected: state.scope == .allInboxes && state.folder == .inbox,
                    badge: state.inboxUnread) { state.scope = .allInboxes; state.go(.inbox) }
                Row(icon: "alarm", label: "Snoozed",
                    selected: state.folder == .snoozed, badge: snoozedCount) {
                    state.scope = .allInboxes; state.go(.snoozed)
                }

                // one self-contained block per account
                ForEach(state.accounts) { acc in
                    AccountSection(acc: acc, folders: accountFolders)
                }

                if state.hasLabels {
                    LabelsHeader()
                    ForEach(state.allLabelNames, id: \.self) { name in
                        Row(icon: "number", label: name, indent: true) {
                            state.search = name.contains(" ") ? "label:\"\(name)\"" : "label:\(name)"
                        }
                    }
                }
                if !state.savedSearches.isEmpty {
                    SectionHeader("searches")
                    ForEach(state.savedSearches, id: \.self) { q in
                        Row(icon: "magnifyingglass", label: q, indent: true) { state.search = q }
                            .contextMenu { Button("Remove") { state.toggleSavedSearch(q) } }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)
        }
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Rectangle().fill(Theme.lineSoft).frame(height: 1)
                HStack(spacing: 8) {
                    AccountBlobs()
                    Spacer(minLength: 0)
                    Button { state.settingsOpen = true } label: {
                        Image(systemName: "gearshape").font(.system(size: 13)).foregroundStyle(Theme.muted)
                    }.buttonStyle(.plain).help("settings")
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
            }
        }
    }
}

// MARK: - Account block (avatar header + its mailboxes)

private struct AccountSection: View {
    @EnvironmentObject var state: AppState
    let acc: Account
    let folders: [Folder]

    var body: some View {
        AccountHeader(acc: acc) { state.scope = .account(acc.id); state.go(.inbox) }
            .padding(.top, 12)
        ForEach(folders, id: \.self) { f in
            Row(icon: AccountSection.icon(f), label: f.title.capitalized,
                selected: state.scope == .account(acc.id) && state.folder == f,
                indent: true) { state.scope = .account(acc.id); state.go(f) }
        }
    }
    // sidebar-specific glyphs, closer to the mockup than the generic Folder.icon
    static func icon(_ f: Folder) -> String {
        switch f {
        case .inbox:   return "arrow.down"
        case .starred: return "star"
        case .drafts:  return "pencil"
        case .sent:    return "arrow.up.right"
        case .archive: return "archivebox"
        default:       return f.icon
        }
    }
}

private struct AccountHeader: View {
    @EnvironmentObject var state: AppState
    let acc: Account
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Circle().fill(Theme.accountTint(acc.id)).frame(width: 26, height: 26)
                    .overlay(Text(acc.avatarInitials).font(Theme.mono(10, .bold)).foregroundStyle(.white))
                Text(acc.displayName).font(Theme.mono(13, .semibold)).foregroundStyle(Theme.text)
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                let u = state.accountUnread(acc.id)
                if u > 0 { CountPill(u) }
            }
            .padding(.horizontal, 8).frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(hover ? Theme.surface2 : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
}

// MARK: - Rows

private struct Row: View {
    @EnvironmentObject var config: Config
    let icon: String
    let label: String
    var selected = false
    var badge = 0
    var indent = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon).font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(selected ? Theme.text : Theme.muted).frame(width: 18)
                Text(label).font(Theme.mono(12.5, selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Theme.text : Theme.body).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                if badge > 0 { CountPill(badge) }
            }
            .padding(.leading, indent ? 18 : 0).padding(.horizontal, 8).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(selected ? Theme.surface3 : (hover ? Theme.surface2 : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
}

private struct CountPill: View {
    let n: Int
    init(_ n: Int) { self.n = n }
    var body: some View {
        Text(n > 99999 ? "99999+" : "\(n)")
            .font(Theme.mono(10, .medium)).foregroundStyle(Theme.muted)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Theme.surface3, in: Capsule())
    }
}

private struct LabelsHeader: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        HStack {
            Text("LABELS").font(Theme.label()).tracking(1.2).foregroundStyle(Theme.faint)
            Spacer()
            Button { state.newLabelOpen = true } label: {
                Image(systemName: "plus").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.muted)
                    .frame(width: 18, height: 18).background(Theme.surface2, in: Circle())
            }.buttonStyle(.plain).help("new label")
        }
        .padding(.horizontal, 8).padding(.top, 18).padding(.bottom, 5)
    }
}

private struct SectionHeader: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title.uppercased()).font(Theme.label()).tracking(1.2).foregroundStyle(Theme.faint)
            .padding(.horizontal, 8).padding(.top, 18).padding(.bottom, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Compose / Search buttons

private struct ComposeButton: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var config: Config
    @State private var hover = false
    var body: some View {
        Button { state.compose() } label: {
            HStack(spacing: 9) {
                Image(systemName: "square.and.pencil").font(.system(size: 13, weight: .semibold))
                Text("Compose").font(Theme.mono(13, .semibold))
                Spacer(minLength: 0)
                Text("c").font(Theme.mono(10, .medium))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 12).frame(height: 38).frame(maxWidth: .infinity)
            .background(config.accent.opacity(hover ? 0.9 : 1), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
}

private struct SearchButton: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        Button { state.paletteOpen = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.faint)
                Text("Search").font(Theme.mono(12)).foregroundStyle(Theme.faint)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(height: 32).frame(maxWidth: .infinity)
            .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.lineSoft, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Bottom account-switch pills ("blobs")

/// Elongated capsule per scope (all-inboxes first, then each account). The active one is
/// wider, fully saturated, and ringed; click to switch scope.
private struct AccountBlobs: View {
    @EnvironmentObject var state: AppState
    private var scopes: [MailboxScope] { [.allInboxes] + state.accounts.map { .account($0.id) } }
    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(scopes.enumerated()), id: \.offset) { _, sc in blob(sc) }
        }
    }
    @ViewBuilder private func blob(_ sc: MailboxScope) -> some View {
        let on = state.scope == sc
        let color: Color = { if case .account(let id) = sc { return Theme.accountTint(id) }; return Theme.muted }()
        Button { withAnimation(.easeOut(duration: 0.18)) { state.go(scope: sc) } } label: {
            Capsule().fill(color.opacity(on ? 1 : 0.3))
                .frame(width: on ? 26 : 18, height: 11)
                .overlay(Capsule().stroke(color.opacity(on ? 0.45 : 0), lineWidth: 1.5).padding(-2.5))
        }
        .buttonStyle(.plain)
        .help(helpText(sc))
        .animation(.easeOut(duration: 0.18), value: on)
    }
    private func helpText(_ sc: MailboxScope) -> String {
        if case .account(let id) = sc, let a = state.accounts.first(where: { $0.id == id }) { return a.email }
        return "all inboxes"
    }
}
