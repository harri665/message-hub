import Foundation
import Observation
import UniformTypeIdentifiers

/// One row of the conversation, ready to draw (the desktop app's message model row, from Hub::applyMessages).
struct MessageItem: Identifiable, Hashable {
    var key: String
    var id: Int64           // 0 for a message still being sent
    var fromMe: Bool
    var kind: String        // "text" or "system"
    var body: String
    var jumbo: Bool
    var time: String
    var date: Date?
    var service: String
    var senderName: String
    var showName: Bool
    var separator: String?
    var tail: Bool
    var statusText: String
    var failed: Bool
    var pending: Bool
    var attachments: [Attachment]
    var reactions: [Reaction]
    var replyName: String
    var replyBody: String
    var unsent: Bool
    var edited: Bool
    var network: String     // "apple" or "whatsapp"
    var hasLink: Bool
    var localKey: String?
}

/// A message on its way out, shown until the hub has the real one.
struct PendingMessage: Hashable {
    var localKey: String
    var body: String
    var sentAt: String
    var state: String        // "sending", "sent", "failed"
    var service: String
    var created: Date
    var conversationId: Int64?
    var replyToId: Int64?
    var afterId: Int64
    var file: StagedFile?
    var caption: String?
}

/// A file waiting in the message box, or being sent.
struct StagedFile: Hashable, Identifiable {
    var id = UUID()
    var url: URL
    var filename: String
    var mime: String
    var voice = false
    var isImage: Bool { mime.hasPrefix("image/") }
    var isVideo: Bool { mime.hasPrefix("video/") }

    static func from(_ url: URL, voice: Bool = false) -> StagedFile {
        let type = UTType(filenameExtension: url.pathExtension)
        return StagedFile(url: url, filename: url.lastPathComponent, mime: type?.preferredMIMEType ?? "application/octet-stream", voice: voice)
    }
}

/// The open conversation: its messages (newest first, as the hub returns them), messages being sent, scheduled ones,
/// paging back through older ones, and everything sent from it.
@MainActor
@Observable
final class ChatModel {
    static let page = 60

    let tid: String
    private(set) var detail: ThreadDetail
    private(set) var messages: [Message] = []
    private(set) var pending: [PendingMessage] = []
    private(set) var items: [MessageItem] = []
    private(set) var scheduled: [ScheduledMessage] = []
    private(set) var hasOlder = false
    private(set) var loadingOlder = false
    /// A message to scroll to once it's loaded (from search); the view clears it after scrolling.
    var revealId: Int64?
    /// Set when a message to reveal is in `items`: the view scrolls to it.
    private(set) var revealReady: Int64?

    @ObservationIgnored unowned let app: AppModel
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var closed = false
    @ObservationIgnored private static var counter = 0

    init(tid: String, app: AppModel, cachedFrom row: ThreadRow?) {
        self.tid = tid
        self.app = app
        detail = ThreadDetail(tid: tid, isGroup: row?.isGroup, avatar: row?.avatar, archived: row?.archived, pinned: row?.pinned,
                              muted: row?.muted, title: row?.title, conversations: [], members: [])
    }

    struct Cached: Codable { var detail: ThreadDetail?; var messages: [Message] }

    var title: String { (detail.title ?? "").isEmpty ? (app.thread(tid)?.displayTitle ?? "") : detail.title! }
    var isGroup: Bool { detail.isGroup ?? false }
    var conversations: [Conversation] { detail.conversations ?? [] }
    var conversationIds: [Int64] { conversations.map(\.id) }
    var client: HubClient { app.client }

    func open() {
        if let c = app.store.load("t/\(tid).json", as: Cached.self) {
            if let d = c.detail { detail = d }
            messages = c.messages
            hasOlder = messages.count >= Self.page
        }
        rebuild()
        refreshDetail()
        refresh()
        refreshScheduled()
    }

    func close() {
        closed = true
        refreshTask?.cancel()
    }

    func tick() { rebuild(); refreshScheduledLabels() }

    private func saveCache() {
        guard !closed else { return }
        app.store.save(Cached(detail: detail, messages: Array(messages.prefix(Self.page))), "t/\(tid).json")
    }

    // MARK: loading

    func refreshDetail() {
        Task {
            guard let d = try? await client.get("/api/threads/\(tid)", as: ThreadDetail.self), !closed else { return }
            detail = d
            saveCache()
        }
    }

    /// Coalesces refreshes from live events (150 ms).
    func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task {
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            await load()
        }
    }

    func refresh() { Task { await load() } }

    private func load() async {
        guard !closed, app.signedIn else { return }
        guard var page = try? await client.get("/api/threads/\(tid)/messages?limit=\(Self.page)", as: [Message].self), !closed else { return }
        page.reverse()  // newest first
        let first = messages.isEmpty || messages.count < Self.page
        // Keep older messages that were loaded by scrolling up.
        let ids = Set(page.map(\.id))
        if let oldest = Fmt.parse(page.last?.sentAt) {
            page += messages.filter { !ids.contains($0.id) && (Fmt.parse($0.sentAt) ?? .distantFuture) < oldest }
        }
        messages = page
        if first { hasOlder = messages.count >= Self.page }
        // Drop sent placeholders once the real message is back: a message from me, newer than anything that was
        // shown when it was sent, with the same text (or any attachment, for a file). IDs, not clocks, so a Mac
        // whose clock is off doesn't leave duplicates.
        var claimed = Set<Int64>()
        for i in pending.indices.reversed() {
            let p = pending[i]
            guard p.state == "sent" else { continue }
            var landed = Date().timeIntervalSince(p.created) > 120
            for m in messages.prefix(40) where !landed {
                guard m.mine, m.id > p.afterId, !claimed.contains(m.id) else { continue }
                landed = p.file != nil ? !(m.attachments ?? []).isEmpty
                    : Fmt.cleanBody(m.body) == p.body.trimmingCharacters(in: .whitespacesAndNewlines)
                if landed { claimed.insert(m.id) }
            }
            if landed { pending.remove(at: i) }
        }
        rebuild()
        saveCache()
    }

    func loadOlder() {
        guard hasOlder, !loadingOlder, let last = messages.last?.sentAt else { return }
        loadingOlder = true
        Task {
            defer { loadingOlder = false }
            guard var older = try? await client.get("/api/threads/\(tid)/messages?limit=\(Self.page)&before=\(last.queryEscaped)", as: [Message].self),
                  !closed else { return }
            older.reverse()
            messages += older
            hasOlder = older.count >= Self.page
            rebuild()
        }
    }

    /// Bring a message into view, paging back through older messages until it is loaded.
    func reveal(_ id: Int64) {
        revealId = id
        tryReveal()
    }

    private func tryReveal() {
        guard let id = revealId else { return }
        if items.contains(where: { $0.id == id && !$0.pending }) {
            revealId = nil
            revealReady = id
            return
        }
        if hasOlder && !loadingOlder { loadOlder() }
        else if !hasOlder && !loadingOlder { revealId = nil }  // not in this conversation any more
    }

    func revealDone() { revealReady = nil }

    // MARK: rows

    private func rebuild() {
        let group = isGroup
        struct Entry { var m: Message?; var p: PendingMessage? }
        let all: [Entry] = pending.map { Entry(m: nil, p: $0) } + messages.map { Entry(m: $0, p: nil) }
        let times: [Date?] = all.map { Fmt.parse($0.m?.sentAt ?? $0.p?.sentAt) }
        func fromMe(_ e: Entry) -> Bool { e.p != nil || (e.m?.mine ?? false) }
        func kind(_ e: Entry) -> String { e.m?.kind ?? "text" }
        func sameSender(_ a: Int, _ b: Int) -> Bool {
            let x = all[a], y = all[b]
            return kind(x) != "system" && kind(y) != "system" && fromMe(x) == fromMe(y) && (fromMe(x) || x.m?.senderName == y.m?.senderName)
        }
        // all[i + 1] is the older neighbour (the list runs newest first).
        func separatorBefore(_ i: Int) -> Bool {
            if i + 1 >= all.count { return !hasOlder }
            guard let a = times[i], let b = times[i + 1] else { return false }
            return !Calendar.current.isDate(a, inSameDayAs: b) || a.timeIntervalSince(b) > 3600
        }
        var rows: [MessageItem] = []
        rows.reserveCapacity(all.count)
        var statusShown = false
        for (i, e) in all.enumerated() {
            let pendingRow = e.p != nil
            let mine = fromMe(e)
            let sep = separatorBefore(i)
            let joinsOlder = !sep && i + 1 < all.count && sameSender(i, i + 1)
            let joinsNewer = i > 0 && !separatorBefore(i - 1) && sameSender(i, i - 1)
            let body = Fmt.cleanBody(e.m?.body ?? e.p?.body)
            var status = ""
            var failed = false
            if mine && !statusShown {
                let st = e.p?.state ?? e.m?.status ?? ""
                if st == "failed" { status = "Not Delivered"; failed = true }
                else if st == "sending" { status = "Sending\u{2026}" }
                else if let r = Fmt.parse(e.m?.readAt) { status = "Read " + Fmt.clock(r) }
                else if !(e.m?.deliveredAt ?? "").isEmpty { status = "Delivered" }
                else if pendingRow || i == 0 { status = "Sent" }
                statusShown = true
            } else if pendingRow && e.p?.state == "failed" {
                status = "Not Delivered"
                failed = true
            }
            if !mine && i == 0 { statusShown = true }  // status only under the last message, as in Messages
            let atts = e.m?.attachments ?? []
            let service = (e.m?.service ?? e.p?.service ?? "").isEmpty ? "imessage" : (e.m?.service ?? e.p?.service ?? "imessage")
            rows.append(MessageItem(
                key: e.p?.localKey ?? "m\(e.m!.id)",
                id: e.m?.id ?? 0,
                fromMe: mine,
                kind: kind(e),
                body: body,
                jumbo: Fmt.isJumboEmoji(body) && atts.isEmpty && e.m?.replyToBody == nil,
                time: times[i].map { Fmt.clock($0) } ?? "",
                date: times[i],
                service: service,
                senderName: e.m?.senderName ?? "",
                showName: group && !mine && !joinsOlder,
                separator: sep ? times[i].map { Fmt.separator($0) } : nil,
                tail: !joinsNewer,
                statusText: status,
                failed: failed,
                pending: pendingRow,
                attachments: atts,
                reactions: e.m?.reactions ?? [],
                replyName: (e.m?.replyToFromMe ?? false) ? "You" : (e.m?.replyToName ?? ""),
                replyBody: Fmt.oneLine(e.m?.replyToBody, max: 120),
                unsent: e.m?.unsent ?? false,
                edited: !(e.m?.editedAt ?? "").isEmpty,
                network: service == "whatsapp" ? "whatsapp" : "apple",
                hasLink: !pendingRow && Fmt.hasLink(body),
                localKey: e.p?.localKey))
        }
        items = rows
        if revealId != nil { tryReveal() }
    }

    /// Every photo in the loaded chat, oldest first (the photo viewer steps through them).
    var photos: [Attachment] {
        messages.reversed().flatMap { ($0.attachments ?? []).filter { $0.isImage } }
    }

    // MARK: sending

    func serviceFor(_ conversationId: Int64?) -> String {
        for c in conversations where conversationId == nil || conversationId == 0 || c.id == conversationId {
            return c.lastService ?? "imessage"
        }
        return "imessage"
    }

    private var newestId: Int64 { messages.prefix(40).map(\.id).max() ?? 0 }

    private func nextKey(_ prefix: String) -> String {
        Self.counter += 1
        return prefix + String(Self.counter)
    }

    private func mark(_ key: String, _ state: String) {
        guard let i = pending.firstIndex(where: { $0.localKey == key }) else { return }
        pending[i].state = state
        pending[i].created = Date()
        rebuild()
    }

    func send(_ textIn: String, conversationId: Int64?, replyTo: Int64?) {
        let text = textIn.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let key = nextKey("p")
        pending.insert(PendingMessage(localKey: key, body: text, sentAt: Fmt.iso(), state: "sending", service: serviceFor(conversationId),
                                      created: Date(), conversationId: conversationId, replyToId: replyTo, afterId: newestId), at: 0)
        rebuild()
        app.moveToTop(tid, text: text)
        var body: [String: Any] = ["text": text]
        if let conversationId, conversationId > 0 { body["conversationId"] = conversationId }
        if let replyTo, replyTo > 0 { body["replyToId"] = replyTo }
        Task {
            do {
                try await client.send("POST", "/api/threads/\(tid)/send", body)
                mark(key, "sent")
                scheduleRefresh()
            } catch {
                mark(key, "failed")
                app.error = error.localizedDescription
            }
        }
    }

    func retry(_ localKey: String) {
        guard let i = pending.firstIndex(where: { $0.localKey == localKey && $0.state == "failed" }) else { return }
        let p = pending.remove(at: i)
        if let f = p.file { upload(f, conversationId: p.conversationId, caption: p.caption) }
        else { send(p.body, conversationId: p.conversationId, replyTo: p.replyToId) }
    }

    /// Sends files one after another; the caption goes with the last one.
    func sendFiles(_ files: [StagedFile], conversationId: Int64?, caption: String) {
        let caption = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        if files.isEmpty {
            if !caption.isEmpty { send(caption, conversationId: conversationId, replyTo: nil) }
            return
        }
        for (i, f) in files.enumerated() {
            upload(f, conversationId: conversationId, caption: i + 1 == files.count ? caption : nil)
        }
        app.moveToTop(tid, text: caption.isEmpty ? (files.last?.voice == true ? "Voice message" : "Attachment") : caption)
    }

    func upload(_ f: StagedFile, conversationId: Int64?, caption: String?) {
        let key = nextKey("f")
        let label = f.voice ? "\u{1F3A4} Voice message" : "\u{1F4CE} " + f.filename
        let body = (caption ?? "").isEmpty ? label : label + "\n" + caption!
        pending.insert(PendingMessage(localKey: key, body: body, sentAt: Fmt.iso(), state: "sending", service: serviceFor(conversationId),
                                      created: Date(), conversationId: conversationId, replyToId: nil, afterId: newestId,
                                      file: f, caption: caption), at: 0)
        rebuild()
        Task {
            do {
                try await client.upload(tid: tid, file: f.url, filename: f.filename, mime: f.mime, conversationId: conversationId,
                                        caption: caption, voice: f.voice)
                mark(key, "sent")
                scheduleRefresh()
                app.scheduleThreads(1.5)
            } catch {
                mark(key, "failed")
                app.error = error.localizedDescription
            }
        }
    }

    // MARK: reactions

    /// Shows it at once; the hub's answer settles it (an error puts the real reactions back). Empty emoji removes mine.
    func react(_ id: Int64, emoji: String?) {
        if let i = messages.firstIndex(where: { $0.id == id }) {
            var list = (messages[i].reactions ?? []).filter { !($0.fromMe ?? false) }
            if let emoji, !emoji.isEmpty { list.append(Reaction(emoji: emoji, fromMe: true, name: nil)) }
            messages[i].reactions = list
            rebuild()
        }
        Task {
            do {
                let value: Any = (emoji?.isEmpty ?? true) ? NSNull() : emoji!
                try await client.send("POST", "/api/messages/\(id)/react", ["emoji": value])
                scheduleRefresh()
            } catch {
                app.error = error.localizedDescription
                refresh()
            }
        }
    }

    /// My current reaction on a message, if any.
    func myReaction(_ item: MessageItem) -> String? { item.reactions.first { $0.fromMe ?? false }?.emoji }

    // MARK: scheduled messages

    func refreshScheduled() {
        Task {
            guard let list = try? await client.get("/api/threads/\(tid)/scheduled", as: [ScheduledMessage].self), !closed else { return }
            scheduled = list
        }
    }

    private func refreshScheduledLabels() { scheduled = scheduled }

    /// The hub sends it at `when`, so the app can be closed. Throws the hub's reason when it refuses.
    func schedule(_ textIn: String, conversationId: Int64?, replyTo: Int64?, when: Date) async throws {
        let text = textIn.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        var body: [String: Any] = ["text": text, "sendAt": Fmt.isoSeconds(when)]
        if let conversationId, conversationId > 0 { body["conversationId"] = conversationId }
        if let replyTo, replyTo > 0 { body["replyTo"] = replyTo }
        try await client.send("POST", "/api/threads/\(tid)/scheduled", body)
        refreshScheduled()
    }

    func editScheduled(_ id: Int64, text: String?, when: Date?) async throws {
        var body: [String: Any] = [:]
        if let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { body["text"] = t }
        if let when { body["sendAt"] = Fmt.isoSeconds(when) }
        try await client.send("PATCH", "/api/scheduled/\(id)", body)
        refreshScheduled()
    }

    /// Also the retry for a failed one.
    func sendScheduledNow(_ id: Int64) {
        Task {
            do { try await client.send("POST", "/api/scheduled/\(id)/send-now"); scheduleRefresh() }
            catch { app.error = error.localizedDescription }
            refreshScheduled()
        }
    }

    /// Also dismisses a failed one.
    func cancelScheduled(_ id: Int64) {
        Task {
            do { try await client.send("DELETE", "/api/scheduled/\(id)") } catch { app.error = error.localizedDescription }
            refreshScheduled()
        }
    }
}
