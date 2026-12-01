import QuickLook
import SwiftUI

/// One conversation: messages newest at the bottom, older pages loaded on scrolling up, typing dots, scheduled
/// messages under the chat, and the message box.
struct ChatView: View {
    @Environment(AppModel.self) private var app
    let tid: String

    var body: some View {
        Group {
            if let chat = app.chat, chat.tid == tid {
                ChatContent(chat: chat)
            } else {
                ProgressView()
            }
        }
        .task(id: tid) { app.openChat(tid) }
    }
}

private struct PhotoTarget: Identifiable {
    var photos: [Attachment]
    var start: Int
    var id: Int64 { photos.isEmpty ? 0 : photos[start].id }
}

private struct ChatContent: View {
    @Environment(AppModel.self) private var app
    @Bindable var chat: ChatModel
    @State private var replyTo: MessageItem?
    @State private var photo: PhotoTarget?
    @State private var quickLook: URL?
    @State private var editing: ScheduledMessage?
    @State private var highlighted: Int64?
    @State private var showDetails = false
    /// The chat has been scrolled to its newest message once; until then paging back is held off, so opening a chat
    /// never starts loading older messages (which pushed the view up, away from the newest message).
    @State private var settled = false

    private let bottomID = "bottom"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    if chat.hasOlder {
                        ProgressView()
                            .padding()
                            .onAppear { if settled { chat.loadOlder() } }
                    }
                    ForEach(Array(chat.items.reversed())) { item in
                        MessageRowView(item: item, chat: chat, highlighted: highlighted == item.id && item.id != 0,
                                       onReply: { replyTo = $0 }, onPhoto: openPhoto, onFile: openFile)
                            .id(item.key)
                    }
                    ForEach(chat.scheduled) { s in
                        ScheduledRowView(item: s, chat: chat, onEdit: { editing = s })
                    }
                    if let label = app.typingLabel(chat.tid, group: chat.isGroup) {
                        TypingBubble(label: chat.isGroup ? label : nil)
                    }
                    Color.clear.frame(height: 4).id(bottomID)
                }
                .padding(.horizontal, 10)
                .padding(.top, 8)
            }
            .modifier(StayAtBottom())
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: chat.items.first?.key) { old, _ in
                guard chat.revealId == nil, highlighted == nil else { return }
                if settled && old != nil {
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(bottomID, anchor: .bottom) }
                } else {
                    proxy.scrollTo(bottomID, anchor: .bottom)
                }
            }
            .task(id: chat.tid) {
                // Land on the newest message, and stay there while the cached page is replaced by the hub's and
                // photos take their real size.
                for ms in [0, 120, 350, 800] {
                    try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
                    if chat.revealId != nil || chat.revealReady != nil || highlighted != nil { break }
                    proxy.scrollTo(bottomID, anchor: .bottom)
                }
                settled = true
            }
            .onChange(of: app.isTyping(chat.tid)) { _, typing in
                if typing { withAnimation { proxy.scrollTo(bottomID, anchor: .bottom) } }
            }
            .onChange(of: chat.revealReady) { _, id in
                guard let id, let item = chat.items.first(where: { $0.id == id }) else { return }
                withAnimation { proxy.scrollTo(item.key, anchor: .center) }
                highlighted = id
                chat.revealDone()
                Task { try? await Task.sleep(nanoseconds: 2_000_000_000); highlighted = nil }
            }
            .onAppear {
                if let id = chat.revealReady ?? chat.revealId, let item = chat.items.first(where: { $0.id == id }) {
                    proxy.scrollTo(item.key, anchor: .center)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ComposerView(chat: chat, replyTo: $replyTo)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Button { showDetails = true } label: {
                    VStack(spacing: 0) {
                        HStack(spacing: 6) {
                            AvatarView(tid: chat.tid, version: chat.detail.avatar ?? app.thread(chat.tid)?.avatar, title: chat.title,
                                       isGroup: chat.isGroup, size: 24)
                            Text(chat.title).font(.headline).lineLimit(1)
                            if chat.detail.muted ?? false { Image(systemName: "bell.slash.fill").font(.caption2).foregroundStyle(.secondary) }
                        }
                        if !subtitle.isEmpty {
                            Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("chatTitle")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let t = app.thread(chat.tid) { ThreadActions(thread: t) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .fullScreenCover(item: $photo) { p in ImageViewer(photos: p.photos, index: p.start) }
        .quickLookPreview($quickLook)
        .sheet(item: $editing) { s in
            SchedulePickerView(chat: chat, text: s.text ?? "", conversationId: s.conversationId, replyTo: nil, editing: s) {}
        }
        .sheet(isPresented: $showDetails) { ChatDetailsView(chat: chat) }
    }

    /// "iMessage · WhatsApp · 2 scheduled"
    private var subtitle: String {
        var seen: [String] = []
        for c in chat.conversations {
            let n = c.lastService == "sms" ? "Text Message" : Fmt.serviceLabel(c.lastService)
            if !n.isEmpty && !seen.contains(n) { seen.append(n) }
        }
        if !chat.scheduled.isEmpty { seen.append("\(chat.scheduled.count) scheduled") }
        return seen.joined(separator: " \u{00B7} ")
    }

    private func openPhoto(_ a: Attachment) {
        let photos = chat.photos
        photo = PhotoTarget(photos: photos.isEmpty ? [a] : photos, start: photos.firstIndex(of: a) ?? 0)
    }

    /// Videos, voice messages and other files open in the system's viewer (QuickLook), under their real name.
    private func openFile(_ a: Attachment) {
        Task {
            do {
                let src = try await Media.shared.file(.attachment(id: a.id, width: nil))
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("open/\(a.id)", isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let dest = dir.appendingPathComponent((a.filename ?? "").isEmpty ? "\(a.id)" : a.filename!)
                if !FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.copyItem(at: src, to: dest) }
                quickLook = dest
            } catch {
                app.error = error.localizedDescription
            }
        }
    }
}

/// Keeps a chat at its newest message: starts at the bottom, and (iOS 18+) stays anchored there when the content
/// grows, such as older messages loading above or photos taking their real size.
private struct StayAtBottom: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
        } else {
            content.defaultScrollAnchor(.bottom)
        }
    }
}

/// Three dots while someone types (with their name in groups, or "recording audio").
struct TypingBubble: View {
    let label: String?
    @State private var phase = 0.0

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            HStack(spacing: 4) {
                ForEach(0..<3) { i in
                    Circle().fill(Color.secondary).frame(width: 7, height: 7)
                        .opacity(0.35 + 0.65 * max(0, sin(phase + Double(i) * 0.9)))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Capsule().fill(Theme.bubble(fromMe: false, service: "")))
            if let label { Text(label).font(.caption).foregroundStyle(.secondary) }
            Spacer()
        }
        .padding(.top, 4)
        .onAppear { withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) { phase = .pi * 2 } }
        .accessibilityLabel(label ?? "typing")
    }
}

/// A message the hub will send later: a dimmed bubble with a clock and "Sends tomorrow at 9:00 AM"; tap for Edit,
/// Send Now and Cancel. A failed one shows its error with Try Again.
struct ScheduledRowView: View {
    @Environment(AppModel.self) private var app
    let item: ScheduledMessage
    let chat: ChatModel
    var onEdit: () -> Void

    var body: some View {
        let failed = item.status == "failed"
        VStack(alignment: .trailing, spacing: 3) {
            Menu {
                if !failed { Button { onEdit() } label: { Label("Edit", systemImage: "pencil") } }
                Button { chat.sendScheduledNow(item.id) } label: {
                    Label(failed ? "Try Again" : "Send Now", systemImage: "paperplane")
                }
                Button(role: .destructive) { chat.cancelScheduled(item.id) } label: {
                    Label(failed ? "Discard" : "Cancel Message", systemImage: "trash")
                }
            } label: {
                Text(item.text ?? "")
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 18).fill(Theme.bubble(fromMe: true, service: item.service ?? "imessage")))
                    .opacity(0.55)
                    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(.secondary))
            }
            .buttonStyle(.plain)
            HStack(spacing: 4) {
                Image(systemName: failed ? "exclamationmark.circle.fill" : "clock")
                if failed {
                    Text(item.error ?? "Not sent").foregroundStyle(.red)
                    Button("Try Again") { chat.sendScheduledNow(item.id) }.font(.caption2.bold())
                } else if let d = item.sendDate {
                    Text("Sends " + Fmt.sendsLabel(d, now: app.now) + (item.retrying ? " (retrying)" : ""))
                }
            }
            .font(.caption2)
            .foregroundStyle(failed ? Color.red : Color.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.top, 6)
        .accessibilityIdentifier("scheduled-\(item.id)")
    }
}

/// Who is in the chat and which services it runs on, with the chat's actions.
struct ChatDetailsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let chat: ChatModel

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 8) {
                        AvatarView(tid: chat.tid, version: chat.detail.avatar, title: chat.title, isGroup: chat.isGroup, size: 84)
                        Text(chat.title).font(.title3.bold()).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
                if !chat.conversations.isEmpty {
                    Section("Chats") {
                        ForEach(chat.conversations) { c in
                            HStack {
                                ServiceDot(service: c.lastService ?? "imessage")
                                Text(Fmt.serviceLabel(c.lastService))
                                Spacer()
                                if let d = Fmt.parse(c.lastMessageAt) {
                                    Text(Fmt.listTime(d, now: app.now)).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                let members = chat.detail.members ?? []
                if !members.isEmpty {
                    Section(chat.isGroup ? "\(members.count) People" : "Addresses") {
                        ForEach(Array(members.enumerated()), id: \.offset) { _, m in
                            VStack(alignment: .leading) {
                                Text(m.name ?? m.address ?? "")
                                if m.name != nil, let a = m.address { Text(a).font(.footnote).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
                if let t = app.thread(chat.tid) {
                    Section { ThreadActions(thread: t) }
                }
            }
            .navigationTitle("Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
