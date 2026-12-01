import Foundation
import Observation
import SwiftUI
import UserNotifications

/// Everything that talks to the hub and the state the views show: sign-in, the inbox, search, the open chat, the
/// live feed, notifications, send approvals and the connection status. The iOS counterpart of the desktop app's Hub
/// class (apps/desktop/src/hub.cpp + approvals.cpp + compose.cpp); its behaviour follows that file closely so the apps
/// stay feature for feature alike (FEATURES.md).
@MainActor
@Observable
final class AppModel {
    enum InboxFilter: String, CaseIterable, Identifiable {
        case all, unread, apple, whatsapp
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all: return "All"
            case .unread: return "Unread"
            case .apple: return "iMessage"
            case .whatsapp: return "WhatsApp"
            }
        }
    }

    struct Typist: Hashable { var who: String; var name: String; var audio: Bool; var until: Date }

    struct ApprovalRow: Identifiable, Hashable {
        var id: Int64
        var title: String
        var service: String
        var when: String
        var requestedBy: String
        var text: String
        var replyText: String
        var error: String
        var busy: Bool
        var failed: Bool
    }

    struct AIUsage: Hashable { var owner: String; var hubUsed: Int; var remaining: Int; var limit: Int; var accountKnown: Bool }

    // MARK: state

    private(set) var server: String = Prefs.server
    private(set) var signedIn = false
    private(set) var online = false
    private(set) var busy = false
    var error: String?
    /// Bumps every minute so "Yesterday" and weekday labels stay right.
    private(set) var now = Date()

    private(set) var threads: [ThreadRow] = []
    private(set) var archivedThreads: [ThreadRow] = []
    private(set) var showArchived = false
    private(set) var archivedCount = 0
    private(set) var archivedUnread = 0
    var inboxFilter: InboxFilter = .all
    /// The search box. Two or more characters also search messages.
    var filter: String = "" { didSet { if filter != oldValue { filterChanged() } } }
    private(set) var results: [SearchHit] = []

    private(set) var typing: [String: [Typist]] = [:]
    private(set) var drafts: [String: String] = [:]
    private(set) var reactionSets = ReactionSets(apple: nil, whatsapp: nil)
    private(set) var hubTimeZone: String?

    private(set) var approvalRows: [ApprovalRow] = []
    var approvalsOpen = false
    var approvalCount: Int { pendingApprovals.count }
    private(set) var statusText = ""
    private(set) var statusWarn = false
    private(set) var aiUsage: AIUsage?

    /// The open chat, if any.
    private(set) var chat: ChatModel?
    /// The app is in front (the scene is active): the open chat is being read.
    private(set) var active = false
    /// A chat the views should navigate to (a notification was tapped, a new conversation started).
    var navigateTo: String?
    /// Push notifications reach this device through the hub, so the live feed doesn't post local ones too.
    private(set) var pushActive = false

    @ObservationIgnored private(set) var client: HubClient
    @ObservationIgnored let live = LiveSocket()
    @ObservationIgnored private(set) var store: LocalStore
    @ObservationIgnored private var threadsTask: Task<Void, Never>?
    @ObservationIgnored private var threadsLoading = false
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var timers: [Timer] = []
    @ObservationIgnored private var draftsSave: Task<Void, Never>?
    @ObservationIgnored private var linkPreviews: [Int64: LinkPreview] = [:]
    @ObservationIgnored private var linksAsked: Set<Int64> = []
    @ObservationIgnored private var pendingApprovals: [SendRequest] = []
    @ObservationIgnored private var failedApprovals: [SendRequest] = []
    @ObservationIgnored private var approvalErrors: [Int64: String] = [:]
    @ObservationIgnored private var approvalsBusy: Set<Int64> = []
    @ObservationIgnored private var approvalsInflight: [Int64: SendRequest] = [:]
    @ObservationIgnored let demo: Bool
    /// Bumps when link previews arrive so rows re-read them.
    private(set) var linkPreviewVersion = 0

    init(demo: Bool = false) {
        self.demo = demo
        let server = demo ? DemoHub.server : Prefs.server
        let token = demo ? "demo" : (server.isEmpty ? nil : Keychain.read(account: server))
        self.server = server
        client = HubClient(server: server, token: token, protocolClasses: demo ? [DemoHub.self] : [])
        store = LocalStore(server: server)
        signedIn = token != nil && !server.isEmpty
        wireClient()
        live.onEvent = { [weak self] ev in self?.onLive(ev) }
        live.onState = { [weak self] up in self?.liveStateChanged(up) }
        live.onUnauthorized = { [weak self] in self?.signedOut() }
        startTimers()
        if signedIn { startSession(cached: true) }
    }

    private func wireClient() {
        client.onUnauthorized = { [weak self] in Task { @MainActor in self?.signedOut() } }
    }

    private func startTimers() {
        timers.forEach { $0.invalidate() }
        func every(_ s: TimeInterval, _ f: @escaping @MainActor (AppModel) -> Void) {
            timers.append(Timer.scheduledTimer(withTimeInterval: s, repeats: true) { [weak self] _ in
                Task { @MainActor in if let self { f(self) } }
            })
        }
        every(60) { m in m.now = Date(); m.chat?.tick() }
        every(2) { m in m.sweepTyping() }
        every(30) { m in m.refreshStatus(); m.reportActivity() }
        every(60) { m in m.refreshApprovals() }
    }

    // MARK: sign in

    func login(server input: String, password: String) async {
        guard let server = HubClient.normalize(input) else { error = "Enter the address of your message hub"; return }
        error = nil
        busy = true
        defer { busy = false }
        let c = HubClient(server: server, token: nil)
        do {
            let token = try await c.login(password: password)
            Prefs.server = server
            Keychain.write(token, account: server)
            self.server = server
            client = HubClient(server: server, token: token)
            wireClient()
            store = LocalStore(server: server)
            signedIn = true
            startSession(cached: false)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func logout() {
        let c = client
        if let token = Prefs.pushToken, signedIn {
            Task { try? await c.send("DELETE", "/api/push/devices/\(token)") }
        }
        if signedIn { Task { try? await c.send("POST", "/api/auth/logout") } }
        signedOut()
    }

    private func startSession(cached: Bool) {
        if cached {
            drafts = store.load("drafts.json", as: [String: String].self) ?? [:]
            if let t = store.load("threads.json", as: [ThreadRow].self) { applyThreads(t, save: false) }
        }
        reloadThreads()
        if !demo { live.start(client: client) }
        refreshApprovals()
        refreshStatus()
        Task { await loadReactions() }
        Notifications.shared.registerIfAllowed(demo: demo)
        if let token = Prefs.pushToken { registerPush(token: token) }
    }

    func signedOut() {
        guard signedIn || !threads.isEmpty else { return }
        live.stop()
        closeChat()
        Keychain.write(nil, account: server)
        client.token = nil
        threads = []
        archivedThreads = []
        showArchived = false
        archivedCount = 0
        archivedUnread = 0
        results = []
        linkPreviews = [:]
        linksAsked = []
        drafts = [:]
        typing = [:]
        pendingApprovals = []
        failedApprovals = []
        approvalErrors = [:]
        approvalsInflight = [:]
        approvalsBusy = []
        rebuildApprovalRows()
        statusText = ""
        statusWarn = false
        aiUsage = nil
        pushActive = false
        store.wipe()
        signedIn = false
        online = false
        Notifications.shared.setBadge(0)
    }

    // MARK: scene

    func setActive(_ a: Bool) {
        guard a != active else { return }
        active = a
        if a {
            if signedIn {
                if !demo { live.start(client: client) }
                scheduleThreads(0)
                chat?.refresh()
                refreshApprovals()
                refreshStatus()
            }
            if let tid = chat?.tid {
                markRead(tid)
                Notifications.shared.withdraw(tid: tid)
            }
        }
        reportActivity()
    }

    func refresh() {
        scheduleThreads(0)
        chat?.refresh()
        if !online && signedIn && !demo { live.start(client: client) }
        refreshApprovals()
        refreshStatus()
    }

    // MARK: inbox

    func scheduleThreads(_ seconds: Double) {
        threadsTask?.cancel()
        threadsTask = Task { [weak self] in
            if seconds > 0 { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
            guard !Task.isCancelled else { return }
            await self?.loadThreads()
        }
    }

    func reloadThreads() {
        Task { await loadThreads() }
    }

    func loadThreads() async {
        guard signedIn else { return }
        if threadsLoading { scheduleThreads(1); return }  // one at a time: the hub's inbox query is its slowest
        threadsLoading = true
        defer { threadsLoading = false }
        do {
            let rows = try await client.get("/api/threads?limit=300", as: [ThreadRow].self)
            applyThreads(rows, save: true)
        } catch {}
        await loadArchived()
    }

    private func loadArchived() async {
        if let s = try? await client.get("/api/threads/archived-summary", as: ArchivedSummary.self) {
            archivedCount = s.archivedCount ?? 0
            archivedUnread = s.archivedUnread ?? 0
            if showArchived && archivedCount == 0 { setShowArchived(false) }
        }
        guard showArchived else { return }
        if let rows = try? await client.get("/api/threads?limit=300&archived=1", as: [ThreadRow].self) {
            archivedThreads = rows
        }
    }

    func setShowArchived(_ show: Bool) {
        guard show != showArchived else { return }
        showArchived = show
        archivedThreads = []
        if show { Task { await loadArchived() } }
    }

    private func applyThreads(_ rows: [ThreadRow], save: Bool) {
        var rows = rows
        // The open chat is being read right now.
        if let tid = chat?.tid, active, let i = rows.firstIndex(where: { $0.tid == tid }) { rows[i].unread = 0 }
        threads = rows
        if save { store.save(rows, "threads.json") }
        updateBadge()
    }

    var unreadTotal: Int { threads.filter { !$0.isMuted }.reduce(0) { $0 + $1.unreadCount } }

    private func updateBadge() { Notifications.shared.setBadge(unreadTotal) }

    /// The list the inbox shows: the inbox or the archived chats, through the filter chips and the search words.
    var visibleThreads: [ThreadRow] {
        var rows = showArchived ? archivedThreads : threads
        switch inboxFilter {
        case .all: break
        case .unread: rows = rows.filter { $0.unreadCount > 0 }
        case .apple, .whatsapp: rows = rows.filter { ($0.networks ?? []).contains(inboxFilter.rawValue) }
        }
        let f = filter.trimmingCharacters(in: .whitespaces)
        guard !f.isEmpty else { return rows }
        // "from: mom pizza" narrows the people list by "pizza" only, and by nothing but the words when there are none.
        let (free, hadFilters) = SearchAssist.freeText(f)
        if hadFilters && free.isEmpty { return [] }
        return rows.filter { $0.displayTitle.localizedCaseInsensitiveContains(free) }
    }

    /// The tid of the last pinned chat in a list, which gets a line under it.
    func lastPinnedTid(in rows: [ThreadRow]) -> String? {
        guard let i = rows.lastIndex(where: { $0.pinned }), i + 1 < rows.count else { return nil }
        return rows[i].tid
    }

    /// The inbox preview: "This message was unsent", "Attachment", "Ana: hi" in groups.
    func preview(_ t: ThreadRow) -> String {
        var p: String
        if t.lastUnsent ?? false { p = "This message was unsent" }
        else {
            p = Fmt.oneLine((t.lastBody ?? "").replacingOccurrences(of: "\u{FFFC}", with: ""))
            if p.isEmpty && (t.lastHasAttachment ?? false) { p = "Attachment" }
        }
        if t.group && !p.isEmpty {
            let who = (t.lastFromMe ?? false) ? "You" : String((t.lastSenderName ?? "").split(separator: " ").first ?? "")
            if !who.isEmpty { p = who + ": " + p }
        }
        return p
    }

    func draftPreview(_ tid: String) -> String? {
        guard tid != chat?.tid, let d = drafts[tid], !d.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return Fmt.oneLine(d, max: 80)
    }

    var people: [SearchAssist.Person] { threads.map { .init(title: $0.displayTitle, isGroup: $0.group) } }

    private func filterChanged() {
        searchTask?.cancel()
        let q = filter.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { results = []; return }
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let self else { return }
            guard let hits = try? await self.client.get("/api/search?q=" + q.queryEscaped, as: [SearchHit].self) else { return }
            if self.filter.trimmingCharacters(in: .whitespaces) == q { self.results = hits }
        }
    }

    /// Pinned chats first, in the order they were pinned; then the rest, newest first.
    private func sortThreads() {
        threads.sort { a, b in
            if a.pinned != b.pinned { return a.pinned }
            if a.pinned { return (Fmt.parse(a.pinnedAt) ?? .distantPast) < (Fmt.parse(b.pinnedAt) ?? .distantPast) }
            return (Fmt.parse(a.lastAt) ?? .distantPast) > (Fmt.parse(b.lastAt) ?? .distantPast)
        }
    }

    /// Move a chat to the top of the inbox with what I just sent, before the hub confirms it.
    func moveToTop(_ tid: String, text: String) {
        guard let i = threads.firstIndex(where: { $0.tid == tid }) else { return }
        var t = threads.remove(at: i)
        t.lastBody = text
        t.lastFromMe = true
        t.lastAt = Fmt.iso()
        t.lastUnsent = false
        t.lastHasAttachment = false
        t.unread = 0
        threads.insert(t, at: 0)
        sortThreads()
        updateBadge()
    }

    func pin(_ tid: String, _ pin: Bool) {
        if let i = threads.firstIndex(where: { $0.tid == tid }) {
            if threads[i].pinned == pin { return }
            threads[i].pinnedAt = pin ? Fmt.iso() : nil
        }
        sortThreads()
        act("/api/threads/\(tid)/\(pin ? "pin" : "unpin")")
    }

    /// Mute a chat (hours nil: until unmuted) or unmute it. WhatsApp chats are muted on the phone too.
    func mute(_ tid: String, _ mute: Bool, hours: Int?) {
        if let i = threads.firstIndex(where: { $0.tid == tid }) { threads[i].muted = mute }
        updateBadge()
        var body: [String: Any] = ["muted": mute]
        if mute, let h = hours, h > 0 { body["hours"] = h } else { body["hours"] = NSNull() }
        let c = client
        Task {
            do { try await c.send("POST", "/api/threads/\(tid)/mute", body); if tid == chat?.tid { chat?.refreshDetail() } }
            catch { self.error = error.localizedDescription }
            scheduleThreads(0)
        }
    }

    /// Archive or unarchive a whole chat (the hub applies it to every chat of the person, and to WhatsApp).
    func archive(_ tid: String, _ archive: Bool) {
        if showArchived { archivedThreads.removeAll { $0.tid == tid } } else { threads.removeAll { $0.tid == tid } }
        archivedCount = max(0, archivedCount + (archive ? 1 : -1))
        updateBadge()
        act("/api/threads/\(tid)/\(archive ? "archive" : "unarchive")")
    }

    private func act(_ path: String) {
        let c = client
        Task {
            do { try await c.send("POST", path) } catch { self.error = error.localizedDescription }
            scheduleThreads(0)
        }
    }

    func markRead(_ tid: String) {
        if let i = threads.firstIndex(where: { $0.tid == tid }), threads[i].unreadCount > 0 {
            threads[i].unread = 0
            updateBadge()
        }
        // WhatsApp read receipts go out even with no unread count (the hub decides), so always tell it.
        let c = client
        Task { try? await c.send("POST", "/api/threads/\(tid)/read") }
    }

    func thread(_ tid: String) -> ThreadRow? { threads.first { $0.tid == tid } ?? archivedThreads.first { $0.tid == tid } }

    // MARK: open chat

    @discardableResult
    func openChat(_ tid: String) -> ChatModel {
        if let chat, chat.tid == tid { markRead(tid); return chat }
        chat?.close()
        let c = ChatModel(tid: tid, app: self, cachedFrom: thread(tid))
        chat = c
        c.open()
        markRead(tid)
        Notifications.shared.withdraw(tid: tid)
        reportActivity()
        return c
    }

    func closeChat(_ tid: String? = nil) {
        guard let chat, tid == nil || chat.tid == tid else { return }
        chat.close()
        self.chat = nil
        reportActivity()
    }

    // MARK: drafts

    func draft(_ tid: String) -> String { drafts[tid] ?? "" }

    func setDraft(_ tid: String, _ text: String) {
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if empty ? drafts[tid] == nil : drafts[tid] == text { return }
        if empty { drafts[tid] = nil } else { drafts[tid] = text }
        draftsSave?.cancel()
        let d = drafts, s = store
        draftsSave = Task { try? await Task.sleep(nanoseconds: 500_000_000); if !Task.isCancelled { s.save(d, "drafts.json") } }
    }

    // MARK: reactions, typing, activity

    private func loadReactions() async {
        if let r = try? await client.get("/api/reactions", as: ReactionSets.self) { reactionSets = r }
    }

    /// The reactions a message's service can send: iMessage's tapbacks or a row of WhatsApp emoji.
    func reactionChoices(service: String?) -> [String] {
        (service == "whatsapp" ? reactionSets.whatsapp : reactionSets.apple) ?? []
    }

    func sendTyping(tid: String, conversationId: Int64?, typing: Bool, audio: Bool = false) {
        guard let conversationId, conversationId > 0, signedIn else { return }
        let c = client
        Task { try? await c.send("POST", "/api/threads/\(tid)/typing", ["conversationId": conversationId, "typing": typing, "audio": audio]) }
    }

    func isTyping(_ tid: String) -> Bool { !(typing[tid] ?? []).isEmpty }

    func typingLabel(_ tid: String, group: Bool) -> String? {
        let list = typing[tid] ?? []
        guard !list.isEmpty else { return nil }
        return Fmt.typingLabel(names: list.map(\.name), group: group, audio: list.contains { $0.audio })
    }

    private func sweepTyping() {
        let now = Date()
        var changed = false
        for (tid, list) in typing {
            let kept = list.filter { $0.until > now }
            if kept.count != list.count { changed = true; typing[tid] = kept.isEmpty ? nil : kept }
        }
        _ = changed
    }

    private func dropTyping(_ tid: String, who: String? = nil) {
        guard var list = typing[tid] else { return }
        if let who { list.removeAll { $0.who == who } } else { list = [] }
        typing[tid] = list.isEmpty ? nil : list
    }

    /// While the app is in front, the hub shows this device online on WhatsApp (and asks WhatsApp for typing in the open chat).
    func reportActivity() {
        var o: [String: Any] = ["type": "activity", "active": active && signedIn]
        o["tid"] = chat?.tid ?? NSNull()
        live.send(o)
    }

    // MARK: live feed

    private func liveStateChanged(_ up: Bool) {
        online = up
        if up {
            // Catch up on anything missed while disconnected.
            scheduleThreads(0)
            reportActivity()
            chat?.refresh()
            refreshApprovals()
            refreshStatus()
        }
    }

    func onLive(_ ev: [String: Any]) {
        let type = ev["type"] as? String ?? ""
        let convId = (ev["conversationId"] as? NSNumber)?.int64Value ?? 0
        let tid = ev["tid"] as? String ?? ""
        let inCurrent = chat.map { c in c.tid == tid || c.conversationIds.contains(convId) } ?? false
        switch type {
        case "message":
            let preview = ev["preview"] as? [String: Any] ?? [:]
            let fromMe = (ev["fromMe"] as? Bool) ?? (preview["from_me"] as? Bool) ?? false
            if inCurrent { chat?.scheduleRefresh() }
            if !fromMe && !tid.isEmpty { dropTyping(tid) }  // their message is here, so they stopped typing
            var patched = false
            if !tid.isEmpty, !preview.isEmpty, let i = threads.firstIndex(where: { $0.tid == tid }) {
                var t = threads.remove(at: i)
                t.lastBody = preview["body"] as? String
                t.lastFromMe = fromMe
                t.lastService = preview["service"] as? String
                t.lastSenderName = preview["sender_name"] as? String
                t.lastHasAttachment = preview["has_attachment"] as? Bool
                t.lastUnsent = false
                t.lastAt = Fmt.iso()
                let reading = tid == chat?.tid && active
                if !fromMe && !reading { t.unread = t.unreadCount + 1 }
                threads.insert(t, at: 0)
                sortThreads()
                updateBadge()
                patched = true
                if reading && !fromMe { markRead(tid) }
            }
            // The local patch shows it at once; the hub's own list follows a little later.
            scheduleThreads(patched ? 5 : 0.3)
            // Chats muted on the phone and archived chats stay quiet: no notification.
            let muted = preview["muted"] as? Bool ?? false, archived = preview["archived"] as? Bool ?? false
            if !fromMe, !preview.isEmpty, !muted, !archived, !pushActive { notify(tid: tid, preview: preview) }
        case "message-updated":
            if inCurrent { chat?.scheduleRefresh(); chat?.refreshDetail() }
            scheduleThreads(3)
        case "typing":
            guard !tid.isEmpty else { return }
            let who = (ev["sender"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? String(convId)
            if !(ev["typing"] as? Bool ?? false) { dropTyping(tid, who: who); return }
            // iMessage repeats nothing while someone types, so it gets longer before it expires than WhatsApp.
            let until = Date().addingTimeInterval((ev["network"] as? String) == "whatsapp" ? 25 : 60)
            var list = typing[tid] ?? []
            list.removeAll { $0.who == who }
            list.append(Typist(who: who, name: ev["name"] as? String ?? "", audio: ev["audio"] as? Bool ?? false, until: until))
            typing[tid] = list
        case "conversation-updated":
            scheduleThreads(1.5)
            if inCurrent { chat?.refreshDetail() }
        case "scheduled":
            if tid == chat?.tid { chat?.refreshScheduled(); chat?.scheduleRefresh() }
        case "refresh", "send-request":
            if type == "send-request" { refreshApprovals() }
            scheduleThreads(1.5)
            chat?.scheduleRefresh()
        default:
            break
        }
    }

    private func notify(tid: String, preview: [String: Any]) {
        if active && tid == chat?.tid { return }
        let who = (preview["sender_name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Someone"
        let isGroup = preview["is_group"] as? Bool ?? false
        let groupTitle = preview["title"] as? String ?? ""
        let title = isGroup && !groupTitle.isEmpty ? who + " in " + groupTitle : who
        var body = Fmt.oneLine((preview["body"] as? String ?? "").replacingOccurrences(of: "\u{FFFC}", with: ""), max: 300)
        if body.isEmpty && (preview["has_attachment"] as? Bool ?? false) { body = "Sent an attachment" }
        Notifications.shared.post(tid: tid, title: title, body: body)
    }

    /// Send to any chat, open or not (a reply from a notification).
    func sendTo(_ tid: String, text: String) async -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, signedIn else { return false }
        if let chat, chat.tid == tid { chat.send(text, conversationId: nil, replyTo: nil); return true }
        moveToTop(tid, text: text)
        markRead(tid)
        do {
            try await client.send("POST", "/api/threads/\(tid)/send", ["text": text])
            scheduleThreads(1.5)
            return true
        } catch {
            self.error = error.localizedDescription
            scheduleThreads(0)
            return false
        }
    }

    // MARK: push

    func registerPush(token: String) {
        Prefs.pushToken = token
        guard signedIn, !demo else { return }
        #if DEBUG
        let env = "sandbox"
        #else
        let env = "production"
        #endif
        let c = client
        Task {
            struct Reply: Decodable { var ok: Bool?; var enabled: Bool? }
            let r = try? await c.send("POST", "/api/push/devices", ["token": token, "platform": "ios", "environment": env,
                                                                     "bundleId": Bundle.main.bundleIdentifier ?? ""], as: Reply.self)
            self.pushActive = r?.enabled ?? false
        }
    }

    // MARK: link previews

    /// The hub's card for a message's link: nil until it arrives (linkPreviewVersion bumps then).
    func linkPreview(_ messageId: Int64) -> LinkPreview? {
        if let p = linkPreviews[messageId] { return p }
        guard messageId > 0, signedIn, !linksAsked.contains(messageId) else { return nil }
        linksAsked.insert(messageId)
        let c = client
        Task {
            if let p = try? await c.get("/api/messages/\(messageId)/link-preview", as: LinkPreview.self) {
                linkPreviews[messageId] = p
                linkPreviewVersion += 1
            } else {
                linksAsked.remove(messageId)  // try again the next time it is shown
            }
        }
        return nil
    }

    // MARK: approvals

    func refreshApprovals() {
        guard signedIn else { return }
        let c = client
        Task {
            guard let list = try? await c.get("/api/send-requests?status=pending", as: [SendRequest].self) else { return }
            pendingApprovals = list
            let ids = Set(list.map(\.id))
            approvalErrors = approvalErrors.filter { ids.contains($0.key) || approvalsInflight[$0.key] != nil }
            approvalsInflight = approvalsInflight.filter { approvalsBusy.contains($0.key) || approvalErrors[$0.key] != nil }
            rebuildApprovalRows()
        }
    }

    private func rebuildApprovalRows() {
        var rows: [ApprovalRow] = []
        func add(_ r: SendRequest, failed: Bool, gone: Bool = false) {
            var failed = failed
            var reply = ""
            if let rid = r.replyToMessageId, rid > 0 {
                reply = (r.replyToFromMe ?? false) ? "Replying to your message" : "Replying to their message"
                let b = Fmt.oneLine(r.replyToBody, max: 160)
                if !b.isEmpty { reply += ": \u{201C}" + b + "\u{201D}" }
            }
            var error = approvalErrors[r.id] ?? ""
            if gone { failed = !approvalsBusy.contains(r.id) }
            else if failed {
                let e = (r.error ?? "").isEmpty ? "unknown error" : r.error!
                error = e.lowercased().hasPrefix("not sent") ? e : "Not sent: " + e
            }
            rows.append(ApprovalRow(id: r.id, title: (r.threadTitle ?? "").isEmpty ? "Unknown" : r.threadTitle!,
                                    service: Fmt.serviceLabel(r.service), when: Fmt.requestTime(r.createdAt),
                                    requestedBy: r.requestedBy ?? "", text: r.text ?? "", replyText: reply, error: error,
                                    busy: approvalsBusy.contains(r.id), failed: failed))
        }
        failedApprovals.forEach { add($0, failed: true) }
        pendingApprovals.forEach { add($0, failed: false) }
        for (id, r) in approvalsInflight where !pendingApprovals.contains(where: { $0.id == id }) { add(r, failed: false, gone: true) }
        approvalRows = rows
        if rows.isEmpty { approvalsOpen = false }
    }

    func approve(_ id: Int64) { decide(id, approve: true) }
    func reject(_ id: Int64) { decide(id, approve: false) }

    private func decide(_ id: Int64, approve: Bool) {
        guard signedIn, !approvalsBusy.contains(id) else { return }
        let listed = pendingApprovals.contains { $0.id == id }
        if !listed && approvalsInflight[id] != nil {  // a request the hub dropped, kept to show why: Dismiss
            approvalsInflight[id] = nil
            approvalErrors[id] = nil
            rebuildApprovalRows()
            return
        }
        if let i = failedApprovals.firstIndex(where: { $0.id == id }) {  // already decided: only dismissed
            failedApprovals.remove(at: i)
            rebuildApprovalRows()
            return
        }
        approvalsBusy.insert(id)
        if let r = pendingApprovals.first(where: { $0.id == id }) { approvalsInflight[id] = r }
        approvalErrors[id] = nil
        rebuildApprovalRows()
        let c = client
        Task {
            do {
                let res = try await c.send("POST", "/api/send-requests/\(id)/\(approve ? "approve" : "reject")", [:], as: SendDecision.self)
                approvalsBusy.remove(id)
                if res.status == "failed", var f = approvalsInflight[id] {
                    f.error = res.error
                    failedApprovals.append(f)
                }
                approvalsInflight[id] = nil
                pendingApprovals.removeAll { $0.id == id }
                rebuildApprovalRows()
                refreshApprovals()
                scheduleThreads(1.5)
            } catch {
                approvalsBusy.remove(id)
                approvalErrors[id] = error.localizedDescription  // the row stays listed so the reason is not lost
                rebuildApprovalRows()
                refreshApprovals()
            }
        }
    }

    // MARK: status and AI usage

    func refreshStatus() {
        guard signedIn else { return }
        let c = client
        Task {
            if let s = try? await c.get("/api/status", as: HubStatus.self) {
                hubTimeZone = s.timeZone
                let bb = s.bluebubbles, wa = s.whatsapp
                var text = "", warn = false
                if bb?.importing ?? false { text = "Importing your iMessage history\u{2026}" }
                else {
                    var problems: [String] = []
                    if !(bb?.configured ?? false) { problems.append("iMessage is not connected") }
                    else if !(bb?.connected ?? false) { problems.append("iMessage is offline") }
                    if (wa?.configured ?? false) && !(wa?.loggedIn ?? false) { problems.append("WhatsApp is not linked") }
                    else if (wa?.configured ?? false) && !(wa?.connected ?? false) { problems.append("WhatsApp is offline") }
                    if !problems.isEmpty { text = problems.joined(separator: ". ") + "."; warn = true }
                }
                statusText = text
                statusWarn = warn
            }
            // An older hub without /api/ai/status keeps what it had.
            if let a = try? await c.get("/api/ai/status", as: AIStatus.self) {
                aiUsage = (a.enabled ?? false)
                    ? AIUsage(owner: a.owner ?? "", hubUsed: a.hubUsedToday ?? 0, remaining: a.remaining ?? 0, limit: a.limit ?? 0,
                              accountKnown: a.account?.usedToday != nil)
                    : nil
            }
        }
    }

    // MARK: AI features (search by meaning, Ask AI, reply suggestions); on when the hub has Cloudflare Workers AI set up

    var aiEnabled: Bool { aiUsage != nil }

    /// Messages that match by meaning (the hub indexes them in the background).
    func aiSearch(_ q: String) async throws -> [MeaningHit] {
        try await client.get("/api/ai/search?q=" + q.queryEscaped, as: [MeaningHit].self)
    }

    /// An answer from your messages, with the messages it used.
    func aiAsk(_ q: String) async throws -> AIAnswer {
        try await client.send("POST", "/api/ai/ask", ["q": q], as: AIAnswer.self)
    }

    /// Replies the AI suggests for a chat. They only fill the message box; nothing is sent.
    func suggestReplies(_ tid: String) async throws -> [String] {
        try await client.send("POST", "/api/threads/\(tid)/suggest-replies", [:], as: ReplySuggestions.self).suggestions
    }

    /// The hub's web settings (BlueBubbles, WhatsApp linking, Claude tokens), in Safari.
    var hubSettingsURL: URL? { URL(string: server + "/#/settings") }

    // MARK: new conversations

    func searchContacts(_ q: String) async -> [ContactMatch] {
        (try? await client.get("/api/contacts?q=" + q.queryEscaped, as: [ContactMatch].self)) ?? []
    }

    /// Which services reach one address; nil when it couldn't be checked. Throws the hub's reason for a bad address.
    func checkAddress(_ address: String) async throws -> AddressCheck {
        try await client.get("/api/compose/check?address=" + address.queryEscaped, as: AddressCheck.self)
    }

    /// The first message of a new conversation; on success the chat opens.
    func compose(addresses: [String], service: String, text: String) async throws -> String {
        let r = try await client.send("POST", "/api/compose", ["addresses": addresses, "service": service, "text": text], as: ComposeResult.self)
        let tid = r.tid ?? ""
        refresh()
        if !tid.isEmpty { navigateTo = tid }
        return tid
    }
}
