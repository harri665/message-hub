import SwiftUI

/// The inbox: search (people and messages, with the hub's filters), the All / Unread / iMessage / WhatsApp chips,
/// Claude's send requests, the connection status, pinned chats, the Archived list, and each chat's actions.
struct InboxView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @Binding var selection: String?
    @State private var showNew = false
    @State private var showSettings = false

    init(selection: Binding<String?>) { _selection = selection }

    private var searching: Bool { !app.filter.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        @Bindable var app = app
        let rows = app.visibleThreads
        let pinned = rows.filter(\.pinned)
        let rest = rows.filter { !$0.pinned }
        List(selection: $selection) {
            if !searching {
                headerRows
            }
            if !pinned.isEmpty {
                Section { ForEach(pinned) { row($0) } }
            }
            Section {
                ForEach(rest) { row($0) }
            } footer: {
                if rows.isEmpty && !searching {
                    Text(app.showArchived ? "No archived conversations"
                         : app.inboxFilter == .unread ? "You're all caught up." : "No conversations")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 24)
                }
            }
            if searching { resultsSection }
            let q = app.filter.trimmingCharacters(in: .whitespaces)
            if searching && app.aiEnabled && q.count >= 3 {
                AISearchSection(query: q) { tid, messageId in open(tid: tid, messageId: messageId) }
            }
        }
        .listStyle(.plain)
        .navigationTitle(app.showArchived ? "Archived" : "Messages")
        .searchable(text: $app.filter, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
        .searchSuggestions { suggestions }
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .refreshable { app.refresh() }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if app.showArchived {
                    Button { app.setShowArchived(false) } label: { Label("Inbox", systemImage: "chevron.backward") }
                } else {
                    Button { showSettings = true } label: { Label("Settings", systemImage: "gearshape") }
                        .accessibilityIdentifier("settings")
                }
            }
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(app.showArchived ? "Archived" : "Messages").font(.headline)
                    if !app.online && !app.demo {
                        Text("Connecting\u{2026}").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showNew = true } label: { Label("New Message", systemImage: "square.and.pencil") }
                    .keyboardShortcut("n", modifiers: .command)
                    .accessibilityIdentifier("newMessage")
            }
        }
        .sheet(isPresented: $showNew) { NewMessageView { tid in selection = tid } }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $app.approvalsOpen) { ApprovalsView() }
    }

    // MARK: rows above the chats

    @ViewBuilder private var headerRows: some View {
        @Bindable var app = app
        Section {
            if !app.approvalRows.isEmpty {
                Button { app.approvalsOpen = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles").foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.accentColor))
                        Text(approvalsText).font(.subheadline.weight(.semibold))
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("approvalsBar")
            }
            if !app.statusText.isEmpty {
                Button {
                    if let u = app.hubSettingsURL { openURL(u) }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: app.statusWarn ? "exclamationmark.triangle.fill" : "arrow.down.circle")
                            .foregroundStyle(app.statusWarn ? Color.orange : Color.secondary)
                        Text(app.statusText).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            Picker("Show", selection: $app.inboxFilter) {
                ForEach(AppModel.InboxFilter.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .listRowSeparator(.hidden)
            if !app.showArchived && app.archivedCount > 0 {
                Button { app.setShowArchived(true) } label: {
                    HStack {
                        Image(systemName: "archivebox").foregroundStyle(.tint)
                        Text("Archived")
                        Spacer()
                        if app.archivedUnread > 0 {
                            Text("\(app.archivedUnread) unread").font(.footnote).foregroundStyle(.tint)
                        }
                        Text("\(app.archivedCount)").foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("archivedRow")
            }
        }
    }

    private var approvalsText: String {
        let n = app.approvalCount
        if n == 0 { return "Claude's send requests" }
        return n == 1 ? "Claude wants to send a message" : "Claude wants to send \(n) messages"
    }

    // MARK: chats

    private func row(_ t: ThreadRow) -> some View {
        ThreadRowView(thread: t)
            .tag(t.tid)
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                if !app.showArchived {
                    Button { app.pin(t.tid, !t.pinned) } label: {
                        Label(t.pinned ? "Unpin" : "Pin", systemImage: t.pinned ? "pin.slash" : "pin")
                    }
                    .tint(.orange)
                }
                if t.unreadCount > 0 {
                    Button { app.markRead(t.tid) } label: { Label("Read", systemImage: "message") }.tint(.blue)
                }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button { app.archive(t.tid, !app.showArchived) } label: {
                    Label(app.showArchived ? "Unarchive" : "Archive", systemImage: app.showArchived ? "tray.and.arrow.up" : "archivebox")
                }
                .tint(.indigo)
                if t.isMuted {
                    Button { app.mute(t.tid, false, hours: nil) } label: { Label("Unmute", systemImage: "bell") }.tint(.gray)
                } else {
                    Button { app.mute(t.tid, true, hours: nil) } label: { Label("Mute", systemImage: "bell.slash") }.tint(.gray)
                }
            }
            .contextMenu { ThreadActions(thread: t) }
    }

    // MARK: search

    @ViewBuilder private var resultsSection: some View {
        if app.filter.trimmingCharacters(in: .whitespaces).count >= 2 {
            Section("Messages") {
                if app.results.isEmpty {
                    Text("No messages found").foregroundStyle(.secondary)
                }
                ForEach(app.results) { hit in
                    Button { open(hit) } label: { SearchHitRow(hit: hit) }
                        .buttonStyle(.plain)
                }
            }
        }
    }

    private func open(_ hit: SearchHit) {
        guard let tid = hit.tid else { return }
        open(tid: tid, messageId: hit.id)
    }

    private func open(tid: String, messageId: Int64?) {
        let chat = app.openChat(tid)
        if let messageId, messageId > 0 { chat.reveal(messageId) }
        selection = tid
    }

    @ViewBuilder private var suggestions: some View {
        let text = app.filter
        if text.isEmpty {
            ForEach(SearchAssist.allOperators().items) { item in
                SuggestionRow(item: item).searchCompletion(item.insert)
            }
        } else if let s = SearchAssist.complete(text, caret: text.count, people: app.people) {
            ForEach(s.items) { item in
                if item.info {
                    Text(item.label).font(.footnote).foregroundStyle(.secondary)
                } else {
                    SuggestionRow(item: item).searchCompletion(SearchAssist.apply(item, to: text, start: s.start, end: s.end).0)
                }
            }
        }
    }
}

private struct SuggestionRow: View {
    let item: SearchAssist.Item
    var body: some View {
        HStack {
            Text(item.label).font(.body.monospaced())
            if !item.hint.isEmpty { Text(item.hint).font(.footnote).foregroundStyle(.secondary) }
        }
    }
}

/// Pin, mute (8 hours, a week, always) or unmute, and archive: the same actions as the desktop app's chat menu.
struct ThreadActions: View {
    @Environment(AppModel.self) private var app
    let thread: ThreadRow

    var body: some View {
        let archived = app.showArchived || (thread.archived ?? false)
        if !archived {
            Button { app.pin(thread.tid, !thread.pinned) } label: {
                Label(thread.pinned ? "Unpin" : "Pin", systemImage: thread.pinned ? "pin.slash" : "pin")
            }
        }
        if thread.isMuted {
            Button { app.mute(thread.tid, false, hours: nil) } label: { Label("Unmute", systemImage: "bell") }
        } else {
            Menu {
                Button("For 8 Hours") { app.mute(thread.tid, true, hours: 8) }
                Button("For 1 Week") { app.mute(thread.tid, true, hours: 24 * 7) }
                Button("Always") { app.mute(thread.tid, true, hours: nil) }
            } label: { Label("Mute", systemImage: "bell.slash") }
        }
        if thread.unreadCount > 0 {
            Button { app.markRead(thread.tid) } label: { Label("Mark as Read", systemImage: "message") }
        }
        Button { app.archive(thread.tid, !archived) } label: {
            Label(archived ? "Unarchive" : "Archive", systemImage: archived ? "tray.and.arrow.up" : "archivebox")
        }
    }
}

struct ThreadRowView: View {
    @Environment(AppModel.self) private var app
    let thread: ThreadRow

    var body: some View {
        let typing = app.isTyping(thread.tid)
        let draft = app.draftPreview(thread.tid)
        HStack(alignment: .center, spacing: 10) {
            Circle()
                .fill(thread.unreadCount > 0 ? (thread.isMuted ? Color.secondary : Color.accentColor) : .clear)
                .frame(width: 9, height: 9)
            AvatarView(tid: thread.tid, version: thread.avatar, title: thread.displayTitle, isGroup: thread.group, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(thread.displayTitle)
                        .font(.body.weight(thread.unreadCount > 0 ? .bold : .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if thread.pinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary) }
                    if thread.isMuted { Image(systemName: "bell.slash.fill").font(.caption2).foregroundStyle(.secondary) }
                    Text(Fmt.listTime(Fmt.parse(thread.lastAt), now: app.now))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    ServiceDot(service: thread.service)
                }
                // Typing beats a draft, and a draft beats the last message, as in Messages and WhatsApp.
                Group {
                    if typing {
                        Text("typing\u{2026}").italic().foregroundStyle(.tint)
                    } else if let draft {
                        Text("Draft: ").foregroundColor(.red) + Text(draft).foregroundColor(.secondary)
                    } else {
                        Text(app.preview(thread)).foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline)
                .lineLimit(2)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("thread-\(thread.tid)")
    }
}

/// A small dot in the service's colour: iMessage blue, SMS green, WhatsApp green-teal.
struct ServiceDot: View {
    let service: String
    var body: some View {
        Circle().fill(Theme.serviceColor(service)).frame(width: 6, height: 6)
            .accessibilityLabel(Fmt.serviceLabel(service))
    }
}

struct SearchHitRow: View {
    @Environment(AppModel.self) private var app
    let hit: SearchHit
    var body: some View {
        let who = (hit.fromMe ?? false) ? "You" : (hit.senderName ?? "")
        let title = (hit.threadTitle ?? "").isEmpty ? who : hit.threadTitle!
        let first = who.split(separator: " ").first.map(String.init) ?? ""
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer()
                Text(Fmt.listTime(Fmt.parse(hit.sentAt), now: app.now)).font(.footnote).foregroundStyle(.secondary)
            }
            Text((first.isEmpty ? "" : first + ": ") + Fmt.oneLine(hit.body))
                .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
        }
        .contentShape(Rectangle())
    }
}

/// A profile photo from the hub, or initials (a person) or a group glyph, in a circle.
struct AvatarView: View {
    let tid: String
    let version: String?
    let title: String
    let isGroup: Bool
    var size: CGFloat = 40

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [Color(white: 0.66), Color(white: 0.52)], startPoint: .top, endPoint: .bottom))
            if isGroup {
                Image(systemName: "person.2.fill").font(.system(size: size * 0.36)).foregroundStyle(.white)
            } else {
                let ini = Fmt.initials(title)
                if ini == "#" {
                    Image(systemName: "person.fill").font(.system(size: size * 0.45)).foregroundStyle(.white)
                } else {
                    Text(ini).font(.system(size: size * 0.4, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                }
            }
            if let version, !version.isEmpty {
                RemoteImage(source: .avatar(tid: tid, version: version), maxPixel: size * 3) { Color.clear }
                    .clipShape(Circle())
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

enum Theme {
    static let whatsapp = Color(red: 0.15, green: 0.68, blue: 0.38)
    static let sms = Color(red: 0.2, green: 0.78, blue: 0.35)

    static func serviceColor(_ s: String) -> Color {
        switch s {
        case "whatsapp": return whatsapp
        case "sms", "rcs": return sms
        default: return .accentColor
        }
    }

    /// Bubble colours: my iMessages blue, my SMS green, my WhatsApp messages WhatsApp green; theirs grey.
    static func bubble(fromMe: Bool, service: String) -> Color {
        guard fromMe else { return Color(uiColor: .secondarySystemFill).opacity(0.9) }
        switch service {
        case "whatsapp": return Color(red: 0.0, green: 0.6, blue: 0.45)
        case "sms", "rcs": return sms
        default: return Color(red: 0.0, green: 0.48, blue: 1.0)
        }
    }
}
