import SwiftUI

struct ThreadListView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var config: Config
    @State private var searchOpen = false
    @FocusState private var searchFocused: Bool
    @State private var confirmEmptyTrash = false
    @State private var confirmMarkAllRead = false

    var body: some View {
        let threads = state.visibleThreads
        VStack(spacing: 0) {
            header(count: threads.count).zIndex(5)
            if state.folder == .inbox && state.search.isEmpty { categoryBar }
            if state.hasSelection { BulkBar() }
            Divider().overlay(Theme.line)
            ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if threads.isEmpty {
                        EmptyListState().frame(maxWidth: .infinity, minHeight: 360)
                    } else {
                        ForEach(dateSections(threads), id: \.0) { section in
                            Text(section.0.uppercased()).font(Theme.label()).tracking(1.0).foregroundStyle(Theme.faint)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
                            ForEach(section.1, id: \.id) { thread in
                                ThreadRow(thread: thread)
                                Divider().overlay(Theme.lineSoft).padding(.leading, 30)
                            }
                        }
                        // scrolled to the bottom ⇒ page in older mail
                        Color.clear.frame(height: 1).onAppear { state.loadMore() }
                        if state.loadingMore {
                            ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 10)
                        }
                    }
                }
                .padding(.top, 4)
            }
            .onChange(of: state.cursorId) { if let c = state.cursorId { withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(c, anchor: .center) } } }
            }
            // unread: authoritative inbox count (server label stats) when in the inbox — the loaded window is
            // only ~30 of thousands, so counting visible rows showed a stale near-zero number.
            StatusBar(count: threads.count,
                      unread: state.folder == .inbox ? state.inboxUnread : threads.reduce(0) { $0 + ($1.unread ? 1 : 0) })
        }
    }

    private var categoryBar: some View {
        HStack(spacing: 4) {
            ForEach(InboxCategory.allCases) { c in
                Button { state.selectCategory(c) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: c.icon).font(.system(size: 9))
                        Text(c.rawValue).font(Theme.mono(11, state.inboxCategory == c ? .semibold : .regular))
                    }
                    .foregroundStyle(state.inboxCategory == c ? Theme.text : Theme.muted)
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(state.inboxCategory == c ? config.accent.opacity(0.14) : .clear, in: Capsule())
                }.buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 12).padding(.bottom, 6).background(Theme.canvas)
    }

    private var title: String {
        switch state.scope {
        case .allInboxes: return state.folder == .inbox ? "all inboxes" : state.folder.title
        case .account(let id):
            let acc = state.accounts.first(where: { $0.id == id })?.email ?? "account"
            return state.folder == .inbox ? acc : "\(acc) · \(state.folder.title)"
        }
    }

    private func header(count: Int) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(title).font(Theme.mono(13, .semibold)).foregroundStyle(Theme.text)
                    if state.loading || state.caching { ProgressView().controlSize(.small).scaleEffect(0.7) }
                }
                Text("\(count) CONVERSATIONS").font(Theme.label()).tracking(0.8).foregroundStyle(Theme.faint)
            }
            Spacer()
            Button { state.unreadOnly.toggle(); state.cursorId = state.visibleThreads.first?.id } label: {
                Text("unread").font(Theme.mono(11, state.unreadOnly ? .semibold : .regular))
                    .foregroundStyle(state.unreadOnly ? Theme.text : Theme.muted)
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(state.unreadOnly ? config.accent.opacity(0.14) : .clear, in: Capsule())
            }.buttonStyle(.plain).help("show only unread")
            if state.folder == .inbox && state.inboxUnread > 0 {
                Button { confirmMarkAllRead = true } label: {
                    Text("mark all read").font(Theme.mono(11, .medium)).foregroundStyle(Theme.muted)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.line, lineWidth: 1))
                }.buttonStyle(.plain)
                .confirmationDialog("Mark the entire inbox as read?", isPresented: $confirmMarkAllRead, titleVisibility: .visible) {
                    Button("Mark all read") { state.markAllRead() }
                    Button("Cancel", role: .cancel) {}
                }
            }
            if state.folder == .trash && count > 0 {
                Button { confirmEmptyTrash = true } label: {
                    Text("empty trash").font(Theme.mono(11, .medium)).foregroundStyle(Theme.muted)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.line, lineWidth: 1))
                }.buttonStyle(.plain)
                .confirmationDialog("Permanently delete all trashed mail?", isPresented: $confirmEmptyTrash, titleVisibility: .visible) {
                    Button("Empty trash", role: .destructive) { state.emptyTrash() }
                    Button("Cancel", role: .cancel) {}
                }
            }
            searchControl
        }
        .padding(.leading, 16).padding(.trailing, 14).frame(height: 50)
        .background(Theme.canvas)
    }

    /// Group already-date-sorted threads into contiguous buckets for section headers.
    private func dateSections(_ ts: [MailThread]) -> [(String, [MailThread])] {
        let cal = Calendar.current; let now = Date()
        func bucket(_ d: Date) -> String {
            if cal.isDateInToday(d) { return "Today" }
            if cal.isDateInYesterday(d) { return "Yesterday" }
            if cal.isDate(d, equalTo: now, toGranularity: .weekOfYear) { return "This week" }
            if cal.isDate(d, equalTo: now, toGranularity: .month) { return "This month" }
            if cal.isDate(d, equalTo: now, toGranularity: .year) { return "Earlier this year" }
            return "Older"
        }
        var out: [(String, [MailThread])] = []
        for t in ts {
            let b = bucket(t.date)
            if out.last?.0 == b { out[out.count - 1].1.append(t) } else { out.append((b, [t])) }
        }
        return out
    }
    private var searchControl: some View {
        let open = searchOpen || !state.search.isEmpty
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(open ? Theme.muted : Theme.faint)
            if open {
                TextField("search", text: $state.search)
                    .textFieldStyle(.plain).font(Theme.mono(12)).frame(width: 150)
                    .focused($searchFocused)
                    .onExitCommand { state.search = ""; searchOpen = false; searchFocused = false }
                if !state.search.isEmpty {
                    let saved = state.isSearchSaved(state.search)
                    Button { state.toggleSavedSearch(state.search) } label: {
                        Image(systemName: saved ? "pin.fill" : "pin").font(.system(size: 10))
                            .foregroundStyle(saved ? config.accent : Theme.faint)
                    }.buttonStyle(.plain).help(saved ? "Unpin this search" : "Pin this search to the sidebar")
                    Button { state.search = ""; searchFocused = true } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(Theme.faint)
                    }.buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, open ? 9 : 7).frame(height: 26)
        .background(open ? Theme.surface2 : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay { if open { RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Theme.lineSoft, lineWidth: 1) } }
        .contentShape(Rectangle())
        .onTapGesture { if !open { searchOpen = true; searchFocused = true } }
        .onChange(of: searchFocused) { state.editing = searchFocused; if !searchFocused { if state.search.isEmpty { searchOpen = false } else { state.rememberSearch(state.search) } } }
        .onChange(of: state.focusSearchTick) { searchOpen = true; searchFocused = true }
        .animation(.easeOut(duration: 0.16), value: open)
        .help("search (⌘K for the full palette)")
        .overlay(alignment: .topTrailing) {
            if searchFocused && state.search.isEmpty && !state.recentSearches.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("RECENT").font(Theme.label()).tracking(1.0).foregroundStyle(Theme.faint).padding(.horizontal, 10).padding(.top, 7).padding(.bottom, 3)
                    ForEach(state.recentSearches, id: \.self) { q in
                        Button { state.search = q } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "clock.arrow.circlepath").font(.system(size: 9)).foregroundStyle(Theme.faint)
                                Text(q).font(Theme.mono(11.5)).foregroundStyle(Theme.body).lineLimit(1)
                                Spacer(minLength: 0)
                            }.padding(.horizontal, 10).padding(.vertical, 4).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                .frame(width: 220, alignment: .leading)
                .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.lineSoft, lineWidth: 1))
                .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
                .offset(y: 32)
            }
        }
    }
}

private struct ThreadRow: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var config: Config
    let thread: MailThread
    @State private var hovering = false
    private var isCursor: Bool { state.cursorId == thread.id }
    private var isSelected: Bool { state.selectedIds.contains(thread.id) }

    /// Render `s` highlighting case-insensitive matches of the active free-text search.
    /// Falls back to a plain `Text` when there is no locally-filterable search term, so
    /// non-search rows behave exactly as before (only a background tint is added on matches —
    /// font/foreground/layout are untouched and inherited from the call site's modifiers).
    private func searchText(_ s: String) -> Text {
        let term = AppState.parseSearch(state.search).text
        guard !term.isEmpty else { return Text(s) }
        var attr = AttributedString(s)
        for word in term.split(separator: " ") where !word.isEmpty {
            var start = attr.startIndex
            while let r = attr[start...].range(of: word, options: [.caseInsensitive]) {
                attr[r].backgroundColor = config.accent.opacity(0.30)
                start = r.upperBound
            }
        }
        return Text(attr)
    }

    var body: some View {
        Button { state.open(thread.id) } label: {
            HStack(alignment: .top, spacing: 10) {
                if case .allInboxes = state.scope {
                    RoundedRectangle(cornerRadius: 1).fill(Theme.accountTint(thread.accountId)).frame(width: 2).padding(.vertical, 3)
                }
                Rectangle().fill(isCursor ? config.accent : .clear).frame(width: 2).padding(.vertical, 2)
                Group {
                    if hovering || isSelected || state.hasSelection {
                        Button { state.toggleSelect(thread.id) } label: {
                            Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                                .font(.system(size: 12)).foregroundStyle(isSelected ? config.accent : Theme.faint)
                        }.buttonStyle(.plain).padding(.top, 2)
                    } else {
                        Circle().fill(thread.unread ? config.accent : Color.clear).frame(width: 6, height: 6).padding(.top, 6)
                    }
                }
                .frame(width: 14, alignment: .leading)
                Avatar(name: thread.sender, size: 20).padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        searchText(thread.sender).font(Theme.mono(12.5, thread.unread ? .semibold : .regular))
                            .foregroundStyle(thread.unread ? Theme.text : Theme.body).lineLimit(1)
                        Spacer(minLength: 6)
                        if thread.starred { Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(config.accent) }
                        if state.folder == .snoozed, let until = thread.snoozedUntil {
                            HStack(spacing: 3) {
                                Image(systemName: "moon.zzz").font(.system(size: 8))
                                Text(shortTime(until))
                            }.font(Theme.mono(10)).foregroundStyle(config.accent)
                        } else {
                            Text(shortTime(thread.date)).font(Theme.mono(10.5)).foregroundStyle(Theme.faint)
                        }
                    }
                    HStack(spacing: 6) {
                        searchText(thread.subject).font(Theme.mono(12.5))
                            .foregroundStyle(thread.unread ? Theme.text : Theme.muted).lineLimit(1)
                        ForEach(thread.labels.compactMap { state.labels(for: thread.accountId)[$0] }.prefix(2), id: \.self) { name in
                            Text(name).font(Theme.mono(9)).foregroundStyle(config.accent).lineLimit(1)
                                .padding(.horizontal, 5).padding(.vertical, 0.5)
                                .background(config.accent.opacity(0.12), in: Capsule())
                        }
                        if thread.messageCount > 1 {
                            Text("\(thread.messageCount)").font(Theme.mono(9.5)).foregroundStyle(Theme.faint)
                                .padding(.horizontal, 4).padding(.vertical, 0.5)
                                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Theme.lineSoft, lineWidth: 1))
                        }
                    }
                    searchText(thread.snippet).font(Theme.mono(11.5)).foregroundStyle(Theme.faint).lineLimit(1)
                }
            }
            .overlay(alignment: .trailing) {
                if hovering && !state.hasSelection {
                    HStack(spacing: 5) {
                        rowAction("archivebox", "archive") { state.archive(thread.id) }
                        if state.folder == .snoozed {
                            rowAction("tray.and.arrow.down", "wake now") { state.unsnooze(thread.id) }
                        } else {
                            rowAction("clock", "snooze") { state.snooze(thread.id) }
                        }
                        rowAction(thread.starred ? "star.slash" : "star", thread.starred ? "unstar" : "star") { state.toggleStar(thread.id) }
                        rowAction("trash", "trash") { state.trash(thread.id) }
                    }
                    .padding(.leading, 20).padding(.trailing, 12)
                    .background(LinearGradient(colors: [Theme.elevated.opacity(0), Theme.elevated, Theme.elevated],
                                               startPoint: .leading, endPoint: .trailing))
                }
            }
            .padding(.trailing, 14).padding(.vertical, config.rowPad)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? config.accent.opacity(0.16)
                        : (isCursor ? config.accent.opacity(0.10)
                        : (hovering ? Theme.surface2.opacity(0.5) : Color.clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Open") { state.open(thread.id) }
            Button(thread.unread ? "Mark read" : "Mark unread") { state.toggleRead(thread.id) }
            Button(thread.starred ? "Unstar" : "Star") { state.toggleStar(thread.id) }
            Divider()
            Button("Archive") { state.archive(thread.id) }
            if state.folder == .snoozed { Button("Wake now") { state.unsnooze(thread.id) } }
            else {
                Menu("Snooze") {
                    ForEach(SnoozePreset.allCases) { p in
                        Button { state.snooze(thread.id, until: p.date()) } label: { Label(p.label, systemImage: p.icon) }
                    }
                    Divider()
                    Button { state.snoozePickerFor = thread.id; state.snoozePickerOpen = true } label: { Label("pick date & time…", systemImage: "calendar") }
                }
            }
            Button("Mark as spam") { state.markSpam(thread.id) }
            Divider()
            Button("Move to trash", role: .destructive) { state.trash(thread.id) }
        }
    }
    private func rowAction(_ icon: String, _ help: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: icon).font(.system(size: 11.5)).foregroundStyle(Theme.muted)
                .frame(width: 24, height: 24)
                .background(Theme.surface3, in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.lineSoft, lineWidth: 1))
        }.buttonStyle(.plain).help(help)
    }
}

private struct BulkBar: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var config: Config
    var body: some View {
        HStack(spacing: 4) {
            Text("\(state.selectedIds.count) selected").font(Theme.mono(11, .medium)).foregroundStyle(config.accent)
            if state.selectedIds.count < state.visibleThreads.count {
                Button { state.selectAllVisible() } label: { Text("select all").font(Theme.mono(11)).foregroundStyle(config.accent.opacity(0.85)) }
                    .buttonStyle(.plain).help("select all in this view (⌘A)")
            }
            Spacer()
            act("archivebox", "archive") { state.archiveSelected() }
            act("trash", "trash") { state.trashSelected() }
            act("moon.zzz", "snooze") { state.snoozeSelected() }
            act("star", "star") { state.starSelected() }
            act("envelope.open", "read") { state.readSelected() }
            if state.hasLabels {
                Menu {
                    ForEach(state.allLabelNames, id: \.self) { name in
                        Button(name) { state.labelSelected(name: name) }
                    }
                } label: {
                    Image(systemName: "tag").font(.system(size: 12)).foregroundStyle(Theme.body).frame(width: 26, height: 24).contentShape(Rectangle())
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("label selected")
            }
            Button { state.clearSelection() } label: { Text("clear").font(Theme.mono(11)).foregroundStyle(Theme.muted) }
                .buttonStyle(.plain).padding(.leading, 6)
        }
        .padding(.horizontal, 14).frame(height: 32).background(config.accent.opacity(0.08))
    }
    private func act(_ icon: String, _ help: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(Theme.body).frame(width: 26, height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain).help(help)
    }
}

private struct StatusBar: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var config: Config
    let count: Int
    let unread: Int
    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 5) { Rectangle().fill(config.accent).frame(width: 2, height: 11); Text("normal").foregroundStyle(Theme.muted) }
            sep
            Text("\(count) threads").foregroundStyle(Theme.faint)
            if unread > 0 { sep; Text("\(unread) unread").foregroundStyle(config.accent) }
            Spacer()
            Text(config.compact ? "compact" : "comfortable").foregroundStyle(Theme.faint)
            sep
            Text("boxtty 0.1.0").foregroundStyle(Theme.faint)
        }
        .font(Theme.label(10)).tracking(0.4).padding(.horizontal, 14).frame(height: 24)
        .background(Theme.backdrop).overlay(Divider().overlay(Theme.line), alignment: .top)
    }
    private var sep: some View { Text("·").foregroundStyle(Theme.faint).padding(.horizontal, 7) }
}

private struct EmptyListState: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var config: Config
    enum CTA { case none, connect, cache }
    private var copy: (String, String, CTA) {
        if !state.search.isEmpty { return ("no matches", "nothing here matches your search.", .none) }
        if !state.isConnected { return ("a calmer inbox.", "connect an account to start reading and writing mail.", .connect) }
        switch state.folder {
        case .inbox:
            if state.folder == .inbox && state.inboxCategory != .all && state.inboxCategory != .primary {
                return ("nothing in \(state.inboxCategory.rawValue) yet", "cache all mail to pull older messages in this category.", .cache)
            }
            return ("all caught up.", "no mail here right now — cache all mail to pull in older messages.", .cache)
        case .starred: return ("no starred mail", "press s on a message to keep it here.", .none)
        case .snoozed: return ("nothing snoozed", "press z to snooze mail until later.", .none)
        case .sent:    return ("nothing sent yet", "messages you send land here.", .none)
        case .drafts:  return ("no drafts", "messages you start but don't send live here.", .none)
        case .archive: return ("no archived mail", "mail you archive lands here — all mail outside inbox, sent and trash.", .none)
        case .trash:   return ("trash is empty", "archived and deleted mail can be recovered from here.", .none)
        }
    }
    var body: some View {
        let (head, sub, cta) = copy
        VStack(spacing: 12) {
            Image(systemName: state.folder.icon).font(.system(size: 26, weight: .light)).foregroundStyle(Theme.faint).padding(.bottom, 2)
            Text(head).font(Theme.mono(18, .semibold)).foregroundStyle(Theme.text)
            Text(sub).font(Theme.mono(12)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).frame(maxWidth: 300)
            switch cta {
            case .connect:
                Button("connect an account") { state.connectOpen = true }.buttonStyle(.borderedProminent).tint(config.accent)
            case .cache:
                Button(state.caching ? "caching…" : "cache all mail") { state.cacheAllMail() }
                    .buttonStyle(.borderedProminent).tint(config.accent).disabled(state.caching)
            case .none: EmptyView()
            }
        }
        .padding(40)
    }
}
