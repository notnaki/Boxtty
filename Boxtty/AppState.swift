import SwiftUI
import AppKit
import UserNotifications

@MainActor
final class AppState: ObservableObject {
    @Published var accounts: [Account] = Mock.accounts
    @Published var threads: [MailThread] = Mock.threads { didSet { onThreadsChanged() } }

    @Published var scope: MailboxScope = .allInboxes {
        // No unified/all-inboxes view: any attempt to select it snaps to an account. (The initial
        // .allInboxes is bounced once accounts load — didSet doesn't fire on the declared value.)
        didSet { if case .allInboxes = scope, let first = accounts.first { scope = .account(first.id) } }
    }
    @Published var folder: Folder = .inbox
    @Published var inboxCategory: InboxCategory = .all
    @Published var unreadOnly = false
    @Published var imageAllowlist: Set<String> = Set((UserDefaults.standard.array(forKey: "imageAllowlist") as? [String]) ?? [])
    func imagesAllowed(_ email: String) -> Bool { imageAllowlist.contains(email.lowercased()) }
    func allowImages(from email: String) {
        let e = email.lowercased(); guard !e.isEmpty else { return }
        imageAllowlist.insert(e); UserDefaults.standard.set(Array(imageAllowlist), forKey: "imageAllowlist")
    }
    @Published var labelNames: [Int: [String: String]] = [:]   // accountId -> (labelId -> name)
    func labels(for accountId: Int) -> [String: String] { labelNames[accountId] ?? [:] }
    var hasLabels: Bool { labelNames.values.contains { !$0.isEmpty } }
    var allLabelNames: [String] { Array(Set(labelNames.values.flatMap { $0.values })).sorted { $0.lowercased() < $1.lowercased() } }
    @Published var editing = false   // a text field (search) has focus ⇒ suspend single-key shortcuts
    @Published var panes: [Int] = []
    @Published var focusedPane = 0
    @Published var cursorId: Int?
    @Published var search: String = "" { didSet { if search != oldValue { onSearchChanged() } } }
    @Published var serverSearchResults: [MailThread]?
    private var searchTask: Task<Void, Never>?

    var selectedThreadId: Int? { panes.indices.contains(focusedPane) ? panes[focusedPane] : nil }

    @Published var scheduled: [ScheduledItem] = ScheduledItem.load()
    @Published var scheduledOpen = false
    @Published var snoozePickerOpen = false
    @Published var snoozePickerFor: Int?
    @Published var newLabelOpen = false
    @Published var newLabelThread: Int?
    @Published var focusSearchTick = 0
    @Published var helpOpen = false
    @Published var recentSearches: [String] = (UserDefaults.standard.array(forKey: "recentSearches") as? [String]) ?? []
    func rememberSearch(_ q: String) {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        recentSearches = Array(([t] + recentSearches.filter { $0 != t }).prefix(8))
        UserDefaults.standard.set(recentSearches, forKey: "recentSearches")
    }
    // pinned searches: user-saved queries surfaced in the sidebar for one-click recall
    @Published var savedSearches: [String] = (UserDefaults.standard.array(forKey: "savedSearches") as? [String]) ?? []
    func isSearchSaved(_ q: String) -> Bool { savedSearches.contains(q.trimmingCharacters(in: .whitespaces)) }
    func toggleSavedSearch(_ q: String) {
        let t = q.trimmingCharacters(in: .whitespaces); guard !t.isEmpty else { return }
        if let i = savedSearches.firstIndex(of: t) { savedSearches.remove(at: i) } else { savedSearches.append(t) }
        if persistenceEnabled { UserDefaults.standard.set(savedSearches, forKey: "savedSearches") }
    }
    @Published var rules: [MailRule] = MailRule.load()
    @Published var filtersOpen = false
    @Published var aiOpen = false
    @Published var aiLoading = false
    @Published var aiResult: String?
    @Published var aiKind: AIKind = .summarize
    @Published var aiThreadId: Int?
    private var scheduleTimer: Timer?
    private var sendingScheduled = Set<UUID>()
    @Published var composeOpen = false
    @Published var paletteOpen = false
    @Published var connectOpen = false
    @Published var settingsOpen = false
    // any modal sheet up ⇒ the list's single-key shortcuts must not fire behind it
    var anyModalOpen: Bool {
        composeOpen || paletteOpen || connectOpen || settingsOpen || scheduledOpen
            || snoozePickerOpen || newLabelOpen || helpOpen || filtersOpen || aiOpen
    }
    @Published var sidebarCollapsed = UserDefaults.standard.bool(forKey: "sidebarCollapsed") {
        didSet { UserDefaults.standard.set(sidebarCollapsed, forKey: "sidebarCollapsed") }
    }
    @Published var sidebarWidth: CGFloat = {
        let v = UserDefaults.standard.double(forKey: "sidebarWidth")
        return v >= 180 && v <= 420 ? CGFloat(v) : 240
    }()

    @Published var toast: Toast?
    private var undoSnapshot: [MailThread]?
    private var pendingSend: Task<Void, Never>?
    private var pendingSendThreadId: Int?
    private var notifiedBaseline = false
    private let notifDelegate = NotificationDelegate()
    private var composeGen = 0   // bumps on every compose/reply/forward; guards async attachment fills
    struct Toast: Equatable { let text: String; let undoable: Bool }

    // ── persistence ───────────────────────────────────────────────────────
    private let persistenceEnabled: Bool
    private var hydrated = false
    static var stateURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/boxtty/threads.json")
    }
    init(persisted: Bool = true) {
        persistenceEnabled = persisted
        if persisted, let saved = Self.loadThreads() { threads = saved }
        let now = Date()
        for i in threads.indices { if let s = threads[i].snoozedUntil, s <= now { threads[i].snoozedUntil = nil } }
        hydrated = true
        cursorId = visibleThreads.first?.id
        updateDockBadge()
        if persisted { startScheduler() }
    }
    func scheduleSend(to: String, subject: String, body: String, cc: String = "", bcc: String = "",
                      inReplyTo: String? = nil, references: String? = nil, threadGmailId: String? = nil, at sendAt: Date) {
        scheduled.append(ScheduledItem(to: to.trimmingCharacters(in: .whitespaces), cc: cc, bcc: bcc, subject: subject, body: body,
                                       inReplyTo: inReplyTo, references: references, threadId: threadGmailId, sendAt: sendAt))
        ScheduledItem.save(scheduled)
        toast = Toast(text: "scheduled for \(shortTime(sendAt))", undoable: false)
    }
    func cancelScheduled(_ id: UUID) { scheduled.removeAll { $0.id == id }; ScheduledItem.save(scheduled) }
    @Published var aiTestResult: String?
    func testAI() {
        let provider = AIProvider(rawValue: configRef?.aiProvider ?? "apple") ?? .apple
        let key = configRef?.aiKey ?? ""
        let base = configRef?.aiBaseUrl ?? ""
        let model = (configRef?.aiModel).flatMap { $0.isEmpty ? nil : $0 } ?? provider.defaultModel
        aiTestResult = "testing…"
        Task { [weak self] in
            do { _ = try await AIService.complete(kind: .summarize, content: "Reply with the single word OK.", provider: provider, key: key, baseURL: base, model: model); self?.aiTestResult = "✓ working" }
            catch { self?.aiTestResult = "✕ " + error.localizedDescription }
        }
    }
    func runAI(_ kind: AIKind, _ thread: MailThread) {
        let provider = AIProvider(rawValue: configRef?.aiProvider ?? "apple") ?? .apple
        let key = configRef?.aiKey ?? ""
        if provider.needsKey, key.isEmpty { toast = Toast(text: "add a \(provider.title) API key in settings", undoable: false); return }
        let msgs = bodies[thread.id] ?? []
        let convo = msgs.map { "From: \($0.from) <\($0.fromEmail)>\n\($0.bodyText)" }.joined(separator: "\n\n---\n\n")
        let content = "Subject: \(thread.subject)\n\n" + (convo.isEmpty ? thread.snippet : convo)
        aiKind = kind; aiThreadId = thread.id; aiResult = nil; aiLoading = true; aiOpen = true
        let base = configRef?.aiBaseUrl ?? ""
        let model = (configRef?.aiModel).flatMap { $0.isEmpty ? nil : $0 } ?? provider.defaultModel
        Task {
            defer { aiLoading = false }
            do { aiResult = try await AIService.complete(kind: kind, content: content, provider: provider, key: key, baseURL: base, model: model) }
            catch { aiResult = "error: \(error.localizedDescription)" }
        }
    }
    /// Run the user's Lua hook (if any) for each newly-arrived thread.
    private func fireHooks(_ arrived: [MailThread]) {
        guard notifiedBaseline, LuaHooks.enabled else { return }   // skip the initial bulk load
        for t in arrived.prefix(20) {   // ponytail: cap the burst; raise if real inboxes need more per sync
            LuaHooks.fire(event: "message_received", thread: t, account: accountEmail(t.accountId))
        }
    }
    private var autoLabeled = Set<String>()   // gmailIds already classified, so we don't re-spend on reloads
    /// Classify newly-arrived inbox threads with the AI provider and apply the chosen label in Gmail.
    private func autoLabelArrivals(_ arrived: [MailThread]) {
        guard isConnected, notifiedBaseline,                      // skip the initial bulk load
              configRef?.aiAutoLabel == true, let cfg = configRef, !cfg.aiLabels.isEmpty else { return }
        let provider = AIProvider(rawValue: cfg.aiProvider) ?? .apple
        let key = cfg.aiKey
        if provider.needsKey, key.isEmpty { return }
        let base = cfg.aiBaseUrl
        let model = cfg.aiModel.isEmpty ? provider.defaultModel : cfg.aiModel
        let labels = cfg.aiLabels
        let todo = arrived.filter { t in
            guard let g = t.gmailId, !autoLabeled.contains(g) else { return false }
            return Folder.inbox.contains(t) && t.unread     // only fresh, unread inbox mail
        }
        guard !todo.isEmpty else { return }
        for t in todo { if let g = t.gmailId { autoLabeled.insert(g) } }
        Task { [weak self] in
            for t in todo {
                guard let g = t.gmailId else { continue }
                let content = "Subject: \(t.subject)\nFrom: \(t.sender)\n\n\(t.snippet)"
                guard let label = try? await AIService.classify(content: content, labels: labels,
                          provider: provider, key: key, baseURL: base, model: model), !label.isEmpty else { continue }
                try? await self?.source.applyLabel(g, name: label)
            }
        }
    }
    func useAIReply() {
        guard let r = aiResult, let tid = aiThreadId, let t = threads.first(where: { $0.id == tid }) else { return }
        aiOpen = false
        reply(t)
        composeSeed.body = "\n\n" + r + composeSeed.body   // prepend the drafted reply above the quote
    }
    private func startScheduler() {
        scheduleTimer?.invalidate()
        scheduleTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.fireDueScheduled() }
        }
        fireDueScheduled()
    }
    private func fireDueScheduled() {
        guard isConnected else { return }   // never fire through the mock source or while disconnected (would drop the message)
        let now = Date()
        let due = scheduled.filter { $0.sendAt <= now && !sendingScheduled.contains($0.id) }
        guard !due.isEmpty else { return }
        for item in due { dispatchScheduled(item) }
    }
    /// Send one scheduled item now (manual "send now" or a due tick). Removes it only on success.
    private func dispatchScheduled(_ item: ScheduledItem) {
        guard !sendingScheduled.contains(item.id) else { return }   // in-flight guard ⇒ no double-fire
        sendingScheduled.insert(item.id)
        let from = accounts.first?.email ?? ""
        let msg = Outgoing(to: item.to, cc: item.cc, bcc: item.bcc, subject: item.subject, body: item.body,
                           htmlBody: composeHTML(item.body), from: from,
                           inReplyTo: item.inReplyTo, references: item.references, threadId: item.threadId)
        Task { [weak self] in
            do {
                try await self?.source.send(msg)
                guard let self else { return }
                self.scheduled.removeAll { $0.id == item.id }
                self.sendingScheduled.remove(item.id)
                ScheduledItem.save(self.scheduled)
                self.reload()
            } catch {
                self?.sendingScheduled.remove(item.id)
                self?.toast = Toast(text: "scheduled send failed — will retry", undoable: false)
            }
        }
    }
    func sendScheduledNow(_ id: UUID) {
        guard isConnected, let item = scheduled.first(where: { $0.id == id }) else { return }
        dispatchScheduled(item)
    }
    private func onThreadsChanged() {
        guard hydrated else { return }
        persist(); updateDockBadge()
    }
    private static func loadThreads() -> [MailThread]? {
        guard let data = try? Data(contentsOf: stateURL) else { return nil }
        return try? JSONDecoder().decode([MailThread].self, from: data)
    }
    private func persist() {
        guard persistenceEnabled, hydrated else { return }
        guard let data = try? JSONEncoder().encode(threads) else { return }
        try? FileManager.default.createDirectory(at: Self.stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.stateURL)
    }
    func refreshBadge() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.updateDockBadge() } }
    private func updateDockBadge() {
        guard persistenceEnabled else { return }
        let n = inboxUnread
        let tile = NSApp.dockTile
        tile.badgeLabel = n > 0 ? String(n) : nil
        tile.display()
    }

    // ── data source ───────────────────────────────────────────────────────
    @Published var source: MailSource = MockMailSource()
    @Published var loading = false
    @Published var bodies: [Int: [Message]] = [:]

    private var lastHistoryId: String?
    private var pendingGids = Set<String>()   // gmailIds with an in-flight optimistic mutation
    private var reloading = false
    private var reloadPending = false
    @Published var loadingMore = false
    @Published var caching = false   // background full-inbox cache in progress
    @Published var serverInboxUnread: Int? { didSet { updateDockBadge() } }   // authoritative inbox unread from Gmail label stats; refresh dock immediately
    private var exhausted = Set<String>()     // gmail queries (folder ± category) with no more older pages on the server
    private var pageCursor = [String: Date]()  // per-query contiguous frontier: how far back we've paged WITHOUT gaps
    private var pagedGids = Set<String>()     // threads paged-in beyond the fetched windows (archive / older) — preserve across reloads
    /// Inbox unread: server label stats when connected, else a count of loaded threads.
    var inboxUnread: Int {
        if isConnected, let s = serverInboxUnread { return s }
        return threads.filter { Folder.inbox.contains($0) && $0.unread }.count
    }
    /// Locally-known unread inbox count for one account (drives the switcher dot badges).
    func accountUnread(_ id: Int) -> Int {
        threads.filter { $0.accountId == id && Folder.inbox.contains($0) && $0.unread }.count
    }
    private func adjustInboxUnread(_ delta: Int) {
        if let u = serverInboxUnread { serverInboxUnread = max(0, u + delta) }
    }
    func useSource(_ s: MailSource) { source = s; bodies.removeAll(); lastHistoryId = nil; exhausted.removeAll(); pageCursor.removeAll(); serverInboxUnread = nil; pagedGids.removeAll(); notifiedBaseline = false; reload() }
    private func clearExpiredSnoozes() {
        let now = Date()
        for i in threads.indices { if let s = threads[i].snoozedUntil, s <= now { threads[i].snoozedUntil = nil } }
    }
    func reload() {
        if reloading { reloadPending = true; return }   // coalesce concurrent IDLE / poll / manual reloads
        reloading = true
        loading = true
        Task {
            defer { loading = false; reloading = false; if reloadPending { reloadPending = false; reload() } }
            // cheap path: ask Gmail whether anything changed before refetching everything
            if isConnected, let h = lastHistoryId, let res = try? await source.changesSince(h) {
                if !res.changed {
                    if let nh = res.newHistoryId { lastHistoryId = nh }
                    clearExpiredSnoozes()   // the cheap path must still drop snoozes that have come due
                    return
                }
            }
            guard let fresh = try? await source.loadThreads() else { return }
            let now = Date()
            let snoozed = threads.reduce(into: [String: Date]()) { d, t in
                if let g = t.gmailId, let s = t.snoozedUntil, s > now { d[g] = s }   // expired snoozes drop back to inbox
            }
            let oldById = Dictionary(threads.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let localByGid = Dictionary(threads.compactMap { t in t.gmailId.map { ($0, t) } }, uniquingKeysWith: { a, _ in a })
            var merged = fresh
            // a thread we optimistically deleted but the server hasn't dropped yet — keep it gone
            merged.removeAll { m in m.gmailId.map { pendingGids.contains($0) && localByGid[$0] == nil } ?? false }
            for i in merged.indices {
                if let g = merged[i].gmailId, let s = snoozed[g] { merged[i].snoozedUntil = s }
                // an in-flight optimistic change hasn't landed on the server yet ⇒ keep the local flags so a
                // mid-flight reload doesn't visually revert it (thread popping back into inbox, star flipping back)
                if let g = merged[i].gmailId, pendingGids.contains(g), let local = localByGid[g] {
                    merged[i].unread = local.unread
                    merged[i].starred = local.starred
                    merged[i].archived = local.archived
                    merged[i].trashed = local.trashed
                    merged[i].snoozedUntil = local.snoozedUntil
                }
            }
            // keep paged-in / archive threads that fall outside the fetched windows (else reload wipes pagination)
            let mergedGids = Set(merged.compactMap(\.gmailId))
            merged.append(contentsOf: threads.filter { t in t.gmailId.map { pagedGids.contains($0) && !mergedGids.contains($0) } ?? false })
            // drop cached bodies whose thread changed (new reply, etc.) or vanished — else reopening shows stale messages
            for t in merged where bodies[t.id] != nil {
                if let old = oldById[t.id], old.messageCount == t.messageCount, old.date == t.date { continue }
                bodies[t.id] = nil
            }
            let liveIds = Set(merged.map(\.id))
            bodies = bodies.filter { liveIds.contains($0.key) }
            // auto-apply filter rules to newly-arrived threads
            let oldGids = Set(threads.compactMap(\.gmailId))
            let arrived = merged.filter { $0.gmailId.map { !oldGids.contains($0) } ?? false }
            let activeRules = rules.filter { $0.enabled && !$0.value.isEmpty }
            if !activeRules.isEmpty {
                for i in merged.indices where merged[i].gmailId.map { !oldGids.contains($0) } ?? false {
                    for r in activeRules { applyRule(r, &merged[i]) }
                }
            }
            notifyArrivals(merged)
            autoLabelArrivals(arrived)
            fireHooks(arrived)
            for t in merged { if let e = t.fromEmail { ContactBook.shared.remember(name: t.sender, email: e) } }
            ContactBook.shared.save()
            threads = merged
            exhausted.removeAll()   // fresh full load — a previously-exhausted view may retry
            // NOTE: keep pageCursor across reloads so a deep scroll survives new mail arriving (it loads at the top).
            if isConnected {
                lastHistoryId = (try? await source.currentHistoryId()) ?? lastHistoryId
                serverInboxUnread = (try? await source.inboxUnreadCount()) ?? serverInboxUnread
                if labelNames.isEmpty, let names = try? await source.accountLabelNames() { labelNames = names }
                if configRef?.cacheAllOnConnect == true, !didAutoCache { didAutoCache = true; cacheAllMail() }
            }
        }
    }
    private var didAutoCache = false
    func saveAttachment(_ att: MailAttachment, from message: Message) {
        guard let mid = message.gmailMessageId else { return }
        Task {
            do {
                let data = try await source.attachmentData(messageId: mid, attachmentId: att.attachmentId)
                let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                    ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
                let base = (att.name as NSString).lastPathComponent   // strip any path components ⇒ no traversal out of ~/Downloads
                let safe = (base.isEmpty || base == "/") ? "attachment" : base
                let url = dir.appendingPathComponent(safe)
                try data.write(to: url)
                toast = Toast(text: "saved \(att.name)", undoable: false)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                toast = Toast(text: "download failed: \(error)", undoable: false)
            }
        }
    }
    func oneClickUnsubscribe(_ url: URL) {   // RFC 8058: POST List-Unsubscribe=One-Click, no browser round-trip
        Task { @MainActor [weak self] in
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.httpBody = "List-Unsubscribe=One-Click".data(using: .utf8)
            do {
                let (_, resp) = try await URLSession.shared.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                self?.toast = Toast(text: (200..<300).contains(code) ? "unsubscribed" : "unsubscribe failed (\(code))", undoable: false)
            } catch {
                self?.toast = Toast(text: "unsubscribe failed", undoable: false)
            }
        }
    }
    private func notifyArrivals(_ merged: [MailThread]) {
        defer { if isConnected { notifiedBaseline = true } }
        guard isConnected, notifiedBaseline else { return }
        let oldGids = Set(threads.compactMap(\.gmailId))
        let arrived = merged.filter { t in t.unread && Folder.inbox.contains(t) && (t.gmailId.map { !oldGids.contains($0) } ?? false) }
        guard !arrived.isEmpty else { return }
        if NSApp.isActive {
            if !(toast?.undoable ?? false) {
                toast = Toast(text: arrived.count == 1 ? "new · \(arrived[0].sender)" : "\(arrived.count) new messages", undoable: false)
            }
        } else if configRef?.notifyOnArrival ?? true {
            for t in arrived.prefix(5) where configRef?.notifyAllowed(accountEmail(t.accountId), t.triage) ?? true {
                let c = UNMutableNotificationContent()
                c.title = t.sender; c.subtitle = t.subject; c.body = t.snippet; c.sound = .default
                c.userInfo = ["threadId": t.id]
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: t.gmailId ?? UUID().uuidString, content: c, trigger: nil))
            }
        }
    }
    func loadBodies(_ thread: MailThread) {
        if bodies[thread.id] != nil { return }
        Task { if let msgs = try? await source.messages(for: thread) { bodies[thread.id] = msgs } }
    }
    func loadMore() {
        guard search.isEmpty else { return }   // don't page the inbox underneath an active search
        guard isConnected, !loadingMore, let base = folder.gmailQuery else { return }
        // page the active inbox tab (Primary/Social/…) so its older mail loads, not just All
        let q = (folder == .inbox && inboxCategory != .all) ? "\(base) \(inboxCategory.gmailQuery)" : base
        guard !exhausted.contains(q) else { return }
        loadingMore = true
        Task {
            defer { loadingMore = false }
            // Loop until the viewport is filled. The bottom sentinel's onAppear fires only ONCE while the
            // list is too short to scroll, so a single page would leave it stuck looking empty.
            let startVisible = visibleThreads.count
            // Seed the cursor from NOW (not the oldest loaded thread): the initial grab-bag (top-N inbox +
            // category seeds + stray paged mail) is non-contiguous, so paging from its oldest would skip a
            // gap and lose mail. Paging from now walks straight back with no holes; dedup makes the one
            // already-loaded recent window free.
            var cursor = pageCursor[q] ?? Date()
            for _ in 0..<8 {
                let older = (try? await source.loadOlder(query: q, beforeEpoch: Int(cursor.timeIntervalSince1970), max: 50)) ?? []
                if older.isEmpty { exhausted.insert(q); break }
                let known = Set(threads.compactMap(\.gmailId))
                let fresh = older.filter { t in t.gmailId.map { !known.contains($0) } ?? true }
                if !fresh.isEmpty {
                    fresh.compactMap(\.gmailId).forEach { pagedGids.insert($0) }
                    threads.append(contentsOf: fresh)
                }
                // advance the cursor strictly backward; if it can't (server returned nothing older), stop rather
                // than spin the loop re-fetching the same window. Mirrors cacheAllMail's guard.
                let oldest = older.map(\.date).min() ?? cursor
                if oldest >= cursor { exhausted.insert(q); break }
                cursor = oldest.addingTimeInterval(-1)
                pageCursor[q] = cursor
                if visibleThreads.count - startVisible >= 30 { break }   // enough to make the list scrollable
            }
        }
    }

    /// Page the entire inbox into the local cache (categories included) so search/browsing aren't
    /// limited to the recent window. One batch request per ~100 threads; capped + cancellable-by-flag.
    func cacheAllMail() {
        guard isConnected, !caching else { return }
        caching = true
        toast = Toast(text: "caching all mail…", undoable: false)
        Task { [weak self] in
            guard let self else { return }
            defer { self.caching = false }
            var cursor = self.threads.filter { Folder.inbox.contains($0) }.map(\.date).min() ?? Date()
            let cap = 8000
            while self.threads.count < cap {
                let batch = (try? await self.source.loadOlder(query: "in:inbox",
                              beforeEpoch: Int(cursor.timeIntervalSince1970), max: 100)) ?? []
                if batch.isEmpty { break }
                let known = Set(self.threads.compactMap(\.gmailId))
                let fresh = batch.filter { t in t.gmailId.map { !known.contains($0) } ?? false }
                fresh.compactMap(\.gmailId).forEach { self.pagedGids.insert($0) }
                self.threads.append(contentsOf: fresh)
                // advance the cursor past the oldest in the batch (—1s) so we always make progress, even
                // when a whole batch was already cached.
                let oldest = batch.map(\.date).min() ?? cursor
                if oldest >= cursor { break }              // no older mail ⇒ done
                cursor = oldest.addingTimeInterval(-1)
                self.toast = Toast(text: "cached \(self.threads.count) threads…", undoable: false)
            }
            self.toast = Toast(text: "cached \(self.threads.count) threads", undoable: false)
        }
    }
    private func remote(_ id: Int, _ op: @escaping (String) async throws -> Void) {
        guard let gid = threads.first(where: { $0.id == id })?.gmailId else { return }
        remoteGid(gid, op)
    }
    private func remoteGid(_ gid: String, _ op: @escaping (String) async throws -> Void) {
        pendingGids.insert(gid)
        Task { defer { pendingGids.remove(gid) }; try? await op(gid) }
    }
    func saveRules() { MailRule.save(rules) }
    /// Apply enabled rules to a thread in `merged` (during reload) or by index. Returns true if it changed.
    @discardableResult private func applyRule(_ r: MailRule, _ t: inout MailThread) -> Bool {
        guard let g = t.gmailId, r.matches(t) else { return false }
        switch r.action {
        case "archive": guard !t.archived else { return false }; t.archived = true; remoteGid(g) { try await self.source.archive($0) }
        case "trash":   guard !t.trashed else { return false };  t.trashed = true;  remoteGid(g) { try await self.source.trash($0) }
        case "read":    guard t.unread else { return false };    t.unread = false;  remoteGid(g) { try await self.source.setRead($0, true) }
        case "star":    guard !t.starred else { return false };  t.starred = true;  remoteGid(g) { try await self.source.setStarred($0, true) }
        case "label":
            guard !r.labelName.isEmpty else { return false }
            let already = t.labels.contains { labelNames[t.accountId]?[$0]?.lowercased() == r.labelName.lowercased() }
            guard !already else { return false }
            remoteGid(g) { try await self.source.applyLabel($0, name: r.labelName) }
        default: return false
        }
        return true
    }
    func applyRulesNow() {
        let active = rules.filter { $0.enabled && !$0.value.isEmpty }
        guard !active.isEmpty else { return }
        var changed = 0
        for i in threads.indices { for r in active { if applyRule(r, &threads[i]) { changed += 1 } } }
        toast = Toast(text: "rules applied to \(changed)", undoable: false)
    }

    private var pollTimer: Timer?
    private func startPolling() {
        pollTimer?.invalidate()
        let interval = TimeInterval(configRef?.pollSeconds ?? 20)
        pollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in if self?.isConnected == true { self?.reload() } }
        }
    }
    private func stopPolling() { pollTimer?.invalidate(); pollTimer = nil }

    // ── control socket ────────────────────────────────────────────────────
    private let control = ControlServer()
    private var controlStarted = false
    weak var configRef: Config?

    func startControl() {
        guard !controlStarted, persistenceEnabled else { return }
        controlStarted = true
        control.handler = { [weak self] verb, args in await self?.handleControl(verb, args) ?? ["ok": false, "error": "gone"] }
        control.start()
    }

    @discardableResult
    func handleControl(_ verb: String, _ args: [String: String]) -> [String: Any] {
        func id() -> Int? { args["id"].flatMap(Int.init) }
        func err(_ m: String) -> [String: Any] { ["ok": false, "error": m] }
        switch verb {
        case "ping": return ["ok": true]
        case "unread": return ["ok": true, "count": threads.filter { Folder.inbox.contains($0) && $0.unread }.count]
        case "list":
            let items: [[String: Any]] = visibleThreads.prefix(50).map {
                ["id": $0.id, "from": $0.sender, "subject": $0.subject, "unread": $0.unread, "starred": $0.starred, "snippet": $0.snippet]
            }
            return ["ok": true, "folder": folder.rawValue, "threads": items]
        case "folders": return ["ok": true, "folders": Folder.allCases.map(\.rawValue)]
        case "select":
            guard let f = args["folder"].flatMap(Folder.init(rawValue:)) else { return err("bad folder") }
            go(f); return ["ok": true, "folder": f.rawValue]
        case "open":     guard let i = id() else { return err("need id") }; open(i); return ["ok": true]
        case "archive":  guard let i = id() else { return err("need id") }; archive(i); return ["ok": true]
        case "trash":    guard let i = id() else { return err("need id") }; trash(i); return ["ok": true]
        case "star":     guard let i = id() else { return err("need id") }; toggleStar(i); return ["ok": true]
        case "read":     guard let i = id() else { return err("need id") }; toggleRead(i); return ["ok": true]
        case "snooze":   guard let i = id() else { return err("need id") }; snooze(i); return ["ok": true]
        case "unsnooze": guard let i = id() else { return err("need id") }; unsnooze(i); return ["ok": true]
        case "reply":    guard let i = id(), let t = threads.first(where: { $0.id == i }) else { return err("need id") }; reply(t); return ["ok": true]
        case "forward":  guard let i = id(), let t = threads.first(where: { $0.id == i }) else { return err("need id") }; forward(t); return ["ok": true]
        case "replyall": guard let i = id(), let t = threads.first(where: { $0.id == i }) else { return err("need id") }; replyAll(t); return ["ok": true]
        case "spam":     guard let i = id() else { return err("need id") }; markSpam(i); return ["ok": true]
        case "markallread": markAllRead(); return ["ok": true]
        case "search":   search = args["q"] ?? ""; return ["ok": true, "count": visibleThreads.count]
        case "selected":
            guard let t = selectedThread else { return ["ok": true] }
            return ["ok": true, "thread": ["id": t.id, "from": t.sender, "subject": t.subject, "unread": t.unread, "starred": t.starred]]
        case "count": return ["ok": true, "count": visibleThreads.count, "folder": folder.rawValue]
        case "send":
            guard let to = args["to"] else { return err("need to") }
            send(to: to, subject: args["subject"] ?? "", body: args["body"] ?? "",
                 cc: args["cc"] ?? "", bcc: args["bcc"] ?? ""); return ["ok": true]
        case "compose":
            composeSeed = ComposeSeed(to: args["to"] ?? "", subject: args["subject"] ?? "", body: args["body"] ?? "")
            composeOpen = true; return ["ok": true]
        case "reload": reload(); return ["ok": true]
        case "split": if let i = id() { split(i) } else { split() }; return ["ok": true, "panes": panes, "focused": focusedPane]
        case "panes": return ["ok": true, "panes": panes, "focused": focusedPane]
        case "focus-pane": if let n = (args["n"] ?? args["id"]).flatMap(Int.init) { focusPane(n) }; return ["ok": true, "focused": focusedPane]
        case "close-pane": closePane(); return ["ok": true, "panes": panes]
        case "notify": toast = Toast(text: args["msg"] ?? args["message"] ?? "", undoable: false); return ["ok": true]
        case "theme":
            if let a = args["accent"], let c = Config.color(a) { configRef?.accent = c }
            if let m = args["mode"], let mode = Config.Mode(rawValue: m) { configRef?.mode = mode }
            configRef?.save(); return ["ok": true]
        default: return err("unknown verb: \(verb)")
        }
    }

    // ── Gmail ─────────────────────────────────────────────────────────────
    @Published var connecting = false
    private var idleManagers: [GmailIdle] = []
    func autoConnect() { Task { await GmailAuth.migrateLegacyIfNeeded(); if GmailAuth.isConnected { await activate() } } }
    func connectGmail() {
        connecting = true
        Task {
            defer { connecting = false }
            do { _ = try await GmailAuth.connect(); await activate(); connectOpen = false }
            catch { toast = Toast(text: "connect failed: \(error)", undoable: false) }
        }
    }
    /// Build the aggregate source over every connected account and start sync (poll + per-account IDLE).
    private func activate() async {
        let emails = GmailAuth.accounts
        guard !emails.isEmpty else { return }
        accounts = emails.enumerated().map { Account(id: $0.offset + 1, email: $0.element, provider: .gmail) }
        let srcs: [(Int, GmailSource)] = accounts.map { ($0.id, GmailSource(accountEmail: $0.email, accountId: $0.id)) }
        useSource(AggregateSource(srcs))
        startPolling()
        idleManagers.forEach { $0.stop() }; idleManagers = []
        if configRef?.syncIdle ?? true {
            for acc in accounts {
                let mgr = GmailIdle(email: acc.email) { [weak self] in
                    Task { @MainActor in if self?.isConnected == true { self?.reload() } }
                }
                idleManagers.append(mgr); mgr.start()
            }
        }
let nc = UNUserNotificationCenter.current()
        nc.delegate = notifDelegate
        notifDelegate.onOpen = { [weak self] id in self?.open(id) }
        nc.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        toast = Toast(text: "connected \(accounts.count == 1 ? accounts[0].email : "\(accounts.count) accounts")", undoable: false)
    }
    func disconnectAccount(_ email: String) {
        GmailAuth.disconnect(email)
        if GmailAuth.accounts.isEmpty { disconnect() } else { Task { await activate() } }
    }
    func disconnect() {
        stopPolling(); idleManagers.forEach { $0.stop() }; idleManagers = []
        GmailAuth.disconnectAll()
        accounts = Mock.accounts; bodies.removeAll()
        source = MockMailSource(); threads = Mock.threads
        toast = Toast(text: "disconnected", undoable: false)
    }
    var isConnected: Bool { source.label == "gmail" }

    // ── derived ───────────────────────────────────────────────────────────
    // Newest first, with id as a stable tie-breaker so equal-timestamp threads don't reshuffle across reloads.
    static func byRecency(_ a: MailThread, _ b: MailThread) -> Bool { a.date != b.date ? a.date > b.date : a.id > b.id }
    var visibleThreads: [MailThread] {
        if !search.isEmpty {
            // searching is global (across all mail); prefer server results, local filter as instant feedback
            if isConnected, let sr = serverSearchResults { return sr.sorted(by: Self.byRecency) }
            let q = Self.parseSearch(search)
            // pure server query (to:/has:/before:…) has nothing to match locally — wait for the server
            // instead of dumping the entire inbox.
            if isConnected && !q.hasLocalCriteria { return [] }
            return threads.filter { q.matches($0) }.sorted(by: Self.byRecency)
        }
        var list = threads.filter { folder.contains($0) }
        if folder == .inbox, inboxCategory != .all { list = list.filter { inboxCategory.matches($0.triage) } }
        if unreadOnly { list = list.filter { $0.unread } }
        if case .account(let id) = scope { list = list.filter { $0.accountId == id } }
        return list.sorted(by: Self.byRecency)
    }
    private func onSearchChanged() {
        serverSearchResults = nil
        searchTask?.cancel()
        let q = search
        guard isConnected, !q.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)   // debounce
            if Task.isCancelled { return }
            guard let self else { return }
            let results = (try? await self.source.searchThreads(q)) ?? []
            if Task.isCancelled || self.search != q { return }
            // merge so results are openable (they may be beyond the loaded window); not added to pagedGids ⇒ self-heal on reload
            let known = Set(self.threads.compactMap(\.gmailId))
            self.threads.append(contentsOf: results.filter { $0.gmailId.map { !known.contains($0) } ?? false })
            self.serverSearchResults = results
        }
    }

    struct Query {
        var text = ""; var from: String?; var subject: String?; var unread: Bool?; var starred: Bool?
        // server-only dimensions: Gmail handles to:/has:attachment natively; we just recognise them so
        // they don't leak into the local free-text match and blank the instant-feedback list.
        var serverOnly = false
        var isEmpty: Bool { text.isEmpty && from == nil && subject == nil && unread == nil && starred == nil && !serverOnly }
        var hasLocalCriteria: Bool { !text.isEmpty || from != nil || subject != nil || unread != nil || starred != nil }
        func matches(_ t: MailThread) -> Bool {
            if let f = from, !t.sender.lowercased().contains(f) { return false }
            if let s = subject, !t.subject.lowercased().contains(s) { return false }
            if let u = unread, t.unread != u { return false }
            if let s = starred, t.starred != s { return false }
            if !text.isEmpty {
                let hay = "\(t.sender) \(t.subject) \(t.snippet)".lowercased()
                if !text.split(separator: " ").allSatisfy({ hay.contains($0) }) { return false }
            }
            return true
        }
    }
    static func parseSearch(_ raw: String) -> Query {
        var q = Query(); var words: [String] = []
        for tok in raw.lowercased().split(separator: " ") {
            if tok.hasPrefix("from:") { q.from = String(tok.dropFirst(5)) }
            else if tok.hasPrefix("subject:") { q.subject = String(tok.dropFirst(8)) }
            else if tok == "is:unread" { q.unread = true }
            else if tok == "is:read" { q.unread = false }
            else if tok == "is:starred" { q.starred = true }
            else if tok.hasPrefix("to:") || tok.hasPrefix("cc:") || tok == "has:attachment"
                 || tok.hasPrefix("label:") || tok.hasPrefix("before:") || tok.hasPrefix("after:") { q.serverOnly = true }
            else { words.append(String(tok)) }
        }
        q.text = words.joined(separator: " ")
        return q
    }

    var selectedThread: MailThread? { threads.first { $0.id == selectedThreadId } }
    var unreadCount: Int { visibleThreads.filter { $0.unread }.count }
    private func index(_ id: Int) -> Int? { threads.firstIndex { $0.id == id } }

    // ── navigation ────────────────────────────────────────────────────────
    func go(_ f: Folder) { folder = f; back(); cursorId = visibleThreads.first?.id; if f == .archive { loadMore() } }
    func go(scope s: MailboxScope) { scope = s; back(); cursorId = visibleThreads.first?.id }

    private func markReadAndLoad(_ id: Int) {
        guard let i = index(id) else { return }
        if threads[i].unread, configRef?.markReadOnOpen ?? true {
            threads[i].unread = false
            if Folder.inbox.contains(threads[i]) { adjustInboxUnread(-1) }
            remote(id) { try await self.source.setRead($0, true) }
        }
        loadBodies(threads[i])
    }
    func open(_ id: Int) {
        cursorId = id
        if panes.isEmpty { panes = [id]; focusedPane = 0 }
        else if let existing = panes.firstIndex(of: id) { focusedPane = existing }
        else { panes[min(focusedPane, panes.count - 1)] = id }
        markReadAndLoad(id)
    }
    func openCursor() { if let c = cursorId { open(c) } else if let f = visibleThreads.first?.id { open(f) } }
    func back() { panes = []; focusedPane = 0 }

    let maxPanes = 3
    func split(_ id: Int? = nil) {
        guard let tid = id ?? cursorId ?? selectedThreadId else { return }
        if panes.isEmpty { open(tid); return }
        guard panes.count < maxPanes, !panes.contains(tid) else {
            if let i = panes.firstIndex(of: tid) { focusedPane = i }; return
        }
        panes.append(tid); focusedPane = panes.count - 1
        markReadAndLoad(tid)
    }
    func closePane(_ index: Int? = nil) {
        let i = index ?? focusedPane
        guard panes.indices.contains(i) else { return }
        panes.remove(at: i); focusedPane = min(focusedPane, max(0, panes.count - 1))
    }
    func focusPane(_ n: Int) { if panes.indices.contains(n) { focusedPane = n } }
    func focusNextPane() { if !panes.isEmpty { focusedPane = (focusedPane + 1) % panes.count } }
    func closePaneByThread(_ id: Int) { if let i = panes.firstIndex(of: id) { closePane(i) } }

    func move(by delta: Int) {
        let list = visibleThreads
        guard !list.isEmpty else { return }
        if selectedThreadId == nil { open(cursorId ?? list[0].id); return }
        let cur = list.firstIndex { $0.id == selectedThreadId } ?? 0
        let next = max(0, min(list.count - 1, cur + delta))
        open(list[next].id)
    }
    var actionTargetId: Int? { selectedThreadId ?? cursorId }

    // ── actions ───────────────────────────────────────────────────────────
    private func snapshot() { undoSnapshot = threads }
    func toggleStar(_ id: Int) {
        guard let i = index(id) else { return }
        threads[i].starred.toggle(); let now = threads[i].starred
        remote(id) { try await self.source.setStarred($0, now) }
    }
    func toggleRead(_ id: Int) {
        guard let i = index(id) else { return }
        threads[i].unread.toggle(); let read = !threads[i].unread
        if Folder.inbox.contains(threads[i]) { adjustInboxUnread(read ? -1 : +1) }
        remote(id) { try await self.source.setRead($0, read) }
    }
    func archiveByGmailId(_ gid: String) {   // send-and-archive: archive the thread being replied to
        if let id = threads.first(where: { $0.gmailId == gid })?.id { archive(id) }
    }
    func archive(_ id: Int) {
        guard let i = index(id) else { return }
        snapshot(); advanceSelectionAwayFrom(id)
        let wasInboxUnread = Folder.inbox.contains(threads[i]) && threads[i].unread
        threads[i].archived = true
        if wasInboxUnread { adjustInboxUnread(-1) }   // left the inbox ⇒ drop from unread count + dock
        remote(id) { try await self.source.archive($0) }
        toast = Toast(text: "archived", undoable: true)
    }
    func trash(_ id: Int) {
        guard let i = index(id) else { return }
        snapshot(); advanceSelectionAwayFrom(id)
        let wasInboxUnread = Folder.inbox.contains(threads[i]) && threads[i].unread
        threads[i].trashed = true
        if wasInboxUnread { adjustInboxUnread(-1) }   // left the inbox ⇒ drop from unread count + dock
        remote(id) { try await self.source.trash($0) }
        toast = Toast(text: "moved to trash", undoable: true)
    }
    func untrash(_ id: Int) {
        guard let i = index(id) else { return }
        snapshot(); advanceSelectionAwayFrom(id)
        threads[i].trashed = false; threads[i].archived = false
        remote(id) { try await self.source.untrash($0) }
        toast = Toast(text: "restored to inbox", undoable: true)
    }
    func deleteForever(_ id: Int) {
        guard let t = threads.first(where: { $0.id == id }) else { return }
        snapshot(); advanceSelectionAwayFrom(id)
        threads.removeAll { $0.id == id }
        toast = Toast(text: "deleted", undoable: false)   // Gmail threads.delete is permanent — can't undo
        if let gid = t.gmailId {
            pendingGids.insert(gid)
            Task { @MainActor [weak self] in
                defer { self?.pendingGids.remove(gid) }
                do { try await self?.source.deleteThread(gid) }
                catch {   // permanent delete failed — the thread still exists server-side, so put it back
                    self?.threads.append(t)
                    self?.toast = Toast(text: "delete failed — thread restored", undoable: false)
                }
            }
        }
    }

    func applyNewLabel(_ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, let tid = newLabelThread, let t = threads.first(where: { $0.id == tid }), let g = t.gmailId else { return }
        toast = Toast(text: "labeled \(n)", undoable: false)
        Task { [weak self] in try? await self?.source.applyLabel(g, name: n); self?.reload() }
    }
    func labelSelected(name: String) {
        let gids = threads.filter { selectedIds.contains($0.id) }.compactMap(\.gmailId)
        guard !gids.isEmpty else { return }
        toast = Toast(text: "labeled \(gids.count)", undoable: false)
        Task { [weak self] in for g in gids { try? await self?.source.applyLabel(g, name: name) }; self?.reload() }
        clearSelection()
    }
    func toggleLabel(_ t: MailThread, id: String, name: String) {
        guard let g = t.gmailId else { return }
        let applied = t.labels.contains(id)
        toast = Toast(text: (applied ? "removed " : "labeled ") + name, undoable: false)
        Task { [weak self] in
            if applied { try? await self?.source.removeLabel(g, labelId: id) }
            else { try? await self?.source.applyLabel(g, name: name) }
            self?.reload()
        }
    }

    func emptyTrash() {
        var ts = threads.filter { $0.trashed }
        if case .account(let id) = scope { ts = ts.filter { $0.accountId == id } }   // only the scoped account's trash
        let victims = Set(ts.map(\.id))
        let gids = ts.compactMap(\.gmailId)
        threads.removeAll { victims.contains($0.id) }
        Task { for g in gids { try? await source.deleteThread(g) } }
        toast = Toast(text: "trash emptied (\(gids.count))", undoable: false)
    }

    func markSpam(_ id: Int) {
        guard let i = index(id) else { return }
        snapshot(); advanceSelectionAwayFrom(id)
        threads[i].archived = true   // leaves the inbox locally (no spam folder in the UI)
        remote(id) { try await self.source.markSpam($0) }
        toast = Toast(text: "marked as spam", undoable: true)
    }
    func markAllRead() {
        for i in threads.indices where Folder.inbox.contains(threads[i]) && threads[i].unread { threads[i].unread = false }
        serverInboxUnread = 0
        let real = isConnected
        Task { if real { try? await source.markAllInboxRead(); reload() } }
        toast = Toast(text: "marked all read", undoable: false)
    }

    // ── multi-select ──────────────────────────────────────────────────────
    @Published var selectedIds: Set<Int> = []
    var hasSelection: Bool { !selectedIds.isEmpty }
    func toggleSelect(_ id: Int) { if selectedIds.contains(id) { selectedIds.remove(id) } else { selectedIds.insert(id) } }
    func selectAllVisible() { selectedIds = Set(visibleThreads.map(\.id)) }
    func nextUnread() {
        let list = visibleThreads
        guard !list.isEmpty else { return }
        let cur = list.firstIndex { $0.id == (selectedThreadId ?? cursorId) } ?? -1
        for off in 1...list.count {
            let i = (cur + off) % list.count
            if list[i].unread { cursorId = list[i].id; open(list[i].id); return }
        }
        toast = Toast(text: "no unread here", undoable: false)
    }
    func markVisibleRead() {
        let targets = visibleThreads.filter { $0.unread }
        for t in targets where index(t.id) != nil {
            let i = index(t.id)!
            threads[i].unread = false
            if Folder.inbox.contains(threads[i]) { adjustInboxUnread(-1) }
        }
        let gids = targets.compactMap(\.gmailId)
        if !gids.isEmpty { Task { for g in gids { try? await source.setRead(g, true) } } }
        if !targets.isEmpty { toast = Toast(text: "marked \(targets.count) read", undoable: false) }
    }
    func clearSelection() { selectedIds.removeAll() }
    private func bulk(_ op: (inout MailThread) -> Void, remote remoteOp: ((String) async throws -> Void)? = nil, _ label: String) {
        guard hasSelection else { return }
        snapshot()
        let ids = selectedIds
        func inboxUnreadAmong() -> Int { ids.compactMap(index).filter { Folder.inbox.contains(threads[$0]) && threads[$0].unread }.count }
        let before = inboxUnreadAmong()
        for id in ids { if let i = index(id) { op(&threads[i]) } }
        adjustInboxUnread(inboxUnreadAmong() - before)   // read/archive/trash all drop these out of inbox-unread
        if let remoteOp {
            let gids = ids.compactMap { id in threads.first { $0.id == id }?.gmailId }
            gids.forEach { pendingGids.insert($0) }
            Task { for g in gids { defer { pendingGids.remove(g) }; try? await remoteOp(g) } }
        }
        clearSelection()
        toast = Toast(text: "\(label) \(ids.count)", undoable: true)
    }
    func archiveSelected() { bulk({ $0.archived = true }, remote: { try await self.source.archive($0) },        "archived") }
    func trashSelected()   { bulk({ $0.trashed = true },  remote: { try await self.source.trash($0) },          "trashed") }
    func starSelected()    { bulk({ $0.starred = true },  remote: { try await self.source.setStarred($0, true) }, "starred") }
    func readSelected()    { bulk({ $0.unread = false },  remote: { try await self.source.setRead($0, true) },    "marked read") }

    // ── snooze ────────────────────────────────────────────────────────────
    private var tomorrow: Date { Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date() }
    func snooze(_ id: Int) { snooze(id, until: tomorrow, toast: "snoozed until tomorrow") }
    func snooze(_ id: Int, until: Date) { snooze(id, until: until, toast: "snoozed") }
    private func snooze(_ id: Int, until: Date, toast text: String) {
        guard let i = index(id) else { return }
        snapshot(); advanceSelectionAwayFrom(id)
        let wasInboxUnread = Folder.inbox.contains(threads[i]) && threads[i].unread
        threads[i].snoozedUntil = until
        if wasInboxUnread { adjustInboxUnread(-1) }   // left the inbox ⇒ drop from unread count + dock
        toast = Toast(text: text, undoable: true)
    }
    func unsnooze(_ id: Int) {
        guard let i = index(id) else { return }
        threads[i].snoozedUntil = nil
        if Folder.inbox.contains(threads[i]) && threads[i].unread { adjustInboxUnread(+1) }   // back in inbox
        toast = Toast(text: "back in inbox", undoable: false)
    }
    func snoozeSelected() { bulk({ $0.snoozedUntil = self.tomorrow }, "snoozed") }

    func undo() {
        if let ps = pendingSend, toast?.text == "sending — undo?" {
            ps.cancel(); pendingSend = nil
            if let tid = pendingSendThreadId { threads.removeAll { $0.id == tid } }
            pendingSendThreadId = nil; toast = nil
            return
        }
        guard let snap = undoSnapshot else { toast = nil; return }
        let curById = Dictionary(threads.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func inboxUnreadCount(_ ts: [MailThread]) -> Int { ts.filter { Folder.inbox.contains($0) && $0.unread }.count }
        let curUnread = inboxUnreadCount(threads)
        threads = snap
        adjustInboxUnread(inboxUnreadCount(threads) - curUnread)   // restore the count the undone op had changed
        undoSnapshot = nil
        if isConnected {
            // ponytail: re-sync the reverted threads to the server by diffing snapshot vs current.
            // Small race if the original op is still in flight; add a per-thread op queue if it bites.
            Task {
                for t in snap {
                    guard let gid = t.gmailId, let cur = curById[t.id], cur != t else { continue }
                    if cur.archived != t.archived { try? await (t.archived ? source.archive(gid) : source.unarchive(gid)) }
                    if cur.trashed  != t.trashed  { try? await (t.trashed  ? source.trash(gid)   : source.untrash(gid)) }
                    if cur.starred  != t.starred  { try? await source.setStarred(gid, t.starred) }
                    if cur.unread   != t.unread   { try? await source.setRead(gid, !t.unread) }
                }
            }
        }
        toast = nil
    }
    func dismissToast() { toast = nil }

    // ── compose seam ──────────────────────────────────────────────────────
    struct ComposeSeed: Equatable {
        var to = ""; var cc = ""; var bcc = ""; var subject = ""; var body = ""
        var inReplyTo: String? = nil; var references: String? = nil; var threadGmailId: String? = nil
        var fromEmail: String? = nil   // reply/forward send from the thread's own account, not the first account
        var attachments: [OutgoingAttachment] = []
    }
    @Published var composeSeed = ComposeSeed()
    func accountEmail(_ id: Int) -> String? { accounts.first { $0.id == id }?.email }
    private func composePrefix(for email: String? = nil) -> String {
        let s = configRef?.signature(for: email ?? accountEmail(scopeAccountId)) ?? ""
        return s.isEmpty ? "\n\n" : "\n\n-- \n\(s)\n\n"
    }
    private func composeHTML(_ body: String) -> String {
        GmailSource.bodyHTML(body, markdown: configRef?.markdownCompose ?? true)
    }
    func compose() { composeGen += 1; composeSeed = ComposeSeed(body: composePrefix(), fromEmail: accountEmail(scopeAccountId)); composeOpen = true }  // default From = the mailbox you're viewing
    func composeNew(to: String, subject: String, body: String) {  // bumps gen so a prior forward's async attachment fill can't leak in
        composeGen += 1; composeSeed = ComposeSeed(to: to, subject: subject, body: body); composeOpen = true
    }
    func reply(_ t: MailThread) {
        composeGen += 1
        let latest = bodies[t.id]?.last
        let toAddr = latest?.replyTo ?? latest?.fromEmail ?? t.fromEmail ?? t.sender
        let parentId = latest?.rfcMessageId ?? t.lastMessageId
        let refs = [latest?.references ?? t.references, parentId].compactMap { $0?.nilIfEmpty }.joined(separator: " ")
        composeSeed = ComposeSeed(to: toAddr, subject: prefixed(t.subject, "re:"), body: composePrefix(for: accountEmail(t.accountId)) + quote(t),
                                  inReplyTo: parentId, references: refs.isEmpty ? nil : refs, threadGmailId: t.gmailId,
                                  fromEmail: accountEmail(t.accountId))  // sig+quote, send from the thread's account
        composeOpen = true
    }
    func replyAll(_ t: MailThread) {
        composeGen += 1
        let latest = bodies[t.id]?.last
        let me = (accountEmail(t.accountId) ?? accounts.first?.email ?? "").lowercased()   // this thread's account, so reply-all drops the right "self"
        let toAddr = latest?.replyTo ?? latest?.fromEmail ?? t.fromEmail ?? t.sender
        let parentId = latest?.rfcMessageId ?? t.lastMessageId
        let refs = [latest?.references ?? t.references, parentId].compactMap { $0?.nilIfEmpty }.joined(separator: " ")
        let others = (latest?.allRecipients ?? []).map(GmailSource.email)
            .filter { !$0.isEmpty && $0.lowercased() != me && $0.lowercased() != toAddr.lowercased() }
        let cc = Array(Set(others)).sorted().joined(separator: ", ")
        composeSeed = ComposeSeed(to: toAddr, cc: cc, subject: prefixed(t.subject, "re:"), body: composePrefix(for: accountEmail(t.accountId)) + quote(t),
                                  inReplyTo: parentId, references: refs.isEmpty ? nil : refs, threadGmailId: t.gmailId,
                                  fromEmail: accountEmail(t.accountId))
        composeOpen = true
    }
    func forward(_ t: MailThread) {
        composeGen += 1; let gen = composeGen
        let latest = bodies[t.id]?.last
        composeSeed = ComposeSeed(to: "", subject: prefixed(t.subject, "fwd:"), body: composePrefix(for: accountEmail(t.accountId)) + quote(t),
                                  fromEmail: accountEmail(t.accountId))
        composeOpen = true
        if let m = latest, let mid = m.gmailMessageId, !m.attachments.isEmpty {
            Task { [weak self] in
                guard let self else { return }
                var atts: [OutgoingAttachment] = []
                for a in m.attachments {
                    if let d = try? await self.source.attachmentData(messageId: mid, attachmentId: a.attachmentId) {
                        atts.append(OutgoingAttachment(filename: a.name, mimeType: a.mime, data: d))
                    }
                }
                guard self.composeGen == gen, !atts.isEmpty else { return }   // the forward composer is still on screen
                self.composeSeed.attachments = atts
            }
        }
    }
    private func prefixed(_ s: String, _ p: String) -> String { s.lowercased().hasPrefix(p) ? s : "\(p) \(s)" }
    private func quote(_ t: MailThread) -> String {
        let latest = bodies[t.id]?.last ?? bodies[t.id]?.first
        let body = latest?.bodyText ?? t.snippet
        let who = (latest?.fromEmail ?? t.fromEmail).map { "\(t.sender) <\($0)>" } ?? t.sender
        let header = "On \(AppState.quoteDate.string(from: t.date)), \(who) wrote:"
        let quoted = body.split(separator: "\n", omittingEmptySubsequences: false).map { "> \($0)" }.joined(separator: "\n")
        return header + "\n" + quoted
    }
    // "On Mon, Jun 30, 2026 at 6:56 PM" — Gmail-style attribution line
    private static let quoteDate: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = "EEE, MMM d, yyyy 'at' h:mm a"; return f
    }()
    func send(to: String, subject: String, body: String, cc: String = "", bcc: String = "",
              inReplyTo: String? = nil, references: String? = nil, threadGmailId: String? = nil, from: String? = nil, attachments: [OutgoingAttachment] = [],
              reloadAfter: Bool = true) {
        let recipient = to.trimmingCharacters(in: .whitespaces)
        for raw in "\(to),\(cc),\(bcc)".split(separator: ",") { ContactBook.shared.rememberRaw(String(raw)) }
        ContactBook.shared.save()
        let msg = Outgoing(to: recipient, cc: cc, bcc: bcc, subject: subject, body: body,
                           htmlBody: composeHTML(body),
                           from: from ?? accounts.first?.email ?? "",
                           inReplyTo: inReplyTo, references: references, threadId: threadGmailId, attachments: attachments)
        let isReply = threadGmailId != nil
        let isReal = isConnected
        var optimisticId: Int?
        if !isReply {
            // fresh compose: show an optimistic outbound thread immediately
            let id = (threads.map(\.id).max() ?? 100) + 1
            optimisticId = id
            let t = MailThread(id: id, accountId: scopeAccountId,
                sender: recipient.isEmpty ? "(no recipient)" : recipient,
                subject: subject.isEmpty ? "(no subject)" : subject,
                snippet: body.isEmpty ? "—" : String(body.prefix(90)),
                date: Date(), unread: false, starred: false, messageCount: 1, outbound: true)
            threads.insert(t, at: 0)
        }
        let deliver: @MainActor () async -> Void = { [weak self] in
            guard let self else { return }
            self.pendingSend = nil; self.pendingSendThreadId = nil
            do {
                try await self.source.send(msg)
                if isReal { self.toast = Toast(text: "sent to \(recipient)", undoable: false); if isReply && reloadAfter { self.reload() } }
                else { self.toast = Toast(text: "message sent", undoable: false) }
            } catch {
                // Send failed: preserve the user's message by saving it as a draft so it's recoverable.
                do {
                    try await self.source.saveDraft(msg)
                    // draft is safely saved — only now drop the optimistic outbound thread
                    if let oid = optimisticId, let i = self.threads.firstIndex(where: { $0.id == oid }) { self.threads.remove(at: i) }
                    self.toast = Toast(text: "send failed — saved to drafts", undoable: false)
                    if isReal { self.reload() }
                } catch {
                    // couldn't even save a draft — KEEP the optimistic thread so the message isn't lost
                    self.toast = Toast(text: "send failed — couldn't save draft: \(error)", undoable: false)
                }
            }
        }
        let delay = isReal ? (configRef?.undoSendSeconds ?? 0) : 0
        if delay > 0 {
            pendingSendThreadId = optimisticId
            toast = Toast(text: "sending — undo?", undoable: true)
            pendingSend = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
                if Task.isCancelled { return }
                await deliver()
            }
        } else {
            Task { await deliver() }
        }
    }
    func saveDraft(to: String, subject: String, body: String, cc: String = "", bcc: String = "",
                   inReplyTo: String? = nil, references: String? = nil, threadGmailId: String? = nil, from: String? = nil, attachments: [OutgoingAttachment] = []) {
        let msg = Outgoing(to: to.trimmingCharacters(in: .whitespaces), cc: cc, bcc: bcc, subject: subject, body: body,
                           htmlBody: composeHTML(body), from: from ?? accounts.first?.email ?? "",
                           inReplyTo: inReplyTo, references: references, threadId: threadGmailId, attachments: attachments)
        let connected = isConnected
        Task {
            do {
                try await source.saveDraft(msg)
                toast = Toast(text: "draft saved", undoable: false)
                if connected { reload() }
            } catch { toast = Toast(text: "draft failed: \(error)", undoable: false) }
        }
    }
    private var scopeAccountId: Int {
        if case .account(let id) = scope { return id }
        return accounts.first?.id ?? 1
    }

    // ── Arc-style account switching ───────────────────────────────────────
    /// All switchable scopes in order: all-inboxes first, then each account.
    var orderedScopes: [MailboxScope] { accounts.map { .account($0.id) } }   // accounts only — no unified view
    /// Switch to the next/previous account scope (wraps). `dir`: +1 next, -1 prev.
    func cycleScope(_ dir: Int) {
        // With a single account, "all inboxes" and that account show the same mail — cycling between them
        // just flips the header label and looks like a bug. Only cycle when there are 2+ real accounts.
        guard accounts.count > 1 else { return }
        let all = orderedScopes
        guard all.count > 1, let i = all.firstIndex(of: scope) else { return }
        let n = ((i + dir) % all.count + all.count) % all.count
        go(scope: all[n])
    }

    /// Switch the inbox category tab. Social/Promotions/Updates are sparse in the recent window, so
    /// pull them from the server (Gmail `category:`) and keep them across reloads.
    func selectCategory(_ c: InboxCategory) {
        inboxCategory = c
        cursorId = visibleThreads.first?.id
        guard isConnected, c != .all, c != .primary else { return }
        Task { [weak self] in
            guard let self else { return }
            guard let results = try? await self.source.searchThreads("in:inbox category:\(c.rawValue)"), !results.isEmpty else { return }
            let known = Set(self.threads.compactMap(\.gmailId))
            let fresh = results.filter { $0.gmailId.map { !known.contains($0) } ?? false }
            guard !fresh.isEmpty else { return }
            for g in fresh.compactMap(\.gmailId) { self.pagedGids.insert(g) }   // survive reloads like paged-in mail
            self.threads.append(contentsOf: fresh)
            if self.cursorId == nil { self.cursorId = self.visibleThreads.first?.id }
        }
    }

    private func advanceSelectionAwayFrom(_ id: Int) {
        let list = visibleThreads
        if let cur = list.firstIndex(where: { $0.id == id }) {
            let neighbour = list.indices.contains(cur + 1) ? list[cur + 1] : (cur > 0 ? list[cur - 1] : nil)
            cursorId = neighbour?.id
            if let pi = panes.firstIndex(of: id) {
                if let n = neighbour?.id, !panes.contains(n) { panes[pi] = n; markReadAndLoad(n) }  // archive-and-next: load + mark the now-open thread read, like open()
                else { panes.remove(at: pi); focusedPane = min(focusedPane, max(0, panes.count - 1)) }
            }
        } else if let pi = panes.firstIndex(of: id) {
            panes.remove(at: pi); focusedPane = min(focusedPane, max(0, panes.count - 1))
        }
    }
}
