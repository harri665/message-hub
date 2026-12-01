import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The message box: text with :emoji: shortcodes, photos and files waiting with previews until Send, voice messages
/// (the microphone with the box empty), replies, the service to send on when a person has more than one chat, and
/// Send Later. Unsent text stays as the chat's draft.
struct ComposerView: View {
    @Environment(AppModel.self) private var app
    let chat: ChatModel
    @Binding var replyTo: MessageItem?

    @State private var text = ""
    @State private var files: [StagedFile] = []
    @State private var picked = 0          // index into the chat's conversations; the newest comes first
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var showSchedule = false
    @State private var recorder = VoiceRecorder()
    @State private var lastTyping = Date.distantPast
    @State private var loadingFiles = false
    // Reply suggestions from the AI: they only fill the box, nothing is sent until Send is pressed.
    @State private var suggestions: [String]?
    @State private var suggesting = false
    @State private var notice: String?
    @FocusState private var focused: Bool

    init(chat: ChatModel, replyTo: Binding<MessageItem?>) {
        self.chat = chat
        _replyTo = replyTo
    }

    private var conversation: Conversation? {
        let c = chat.conversations
        return c.isEmpty ? nil : c[min(picked, c.count - 1)]
    }
    private var conversationId: Int64? { conversation?.id }
    private var service: String { conversation?.lastService ?? chat.serviceFor(nil) }
    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !files.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            if let r = replyTo { replyBar(r) }
            if let trig = SearchAssist.emojiTrigger(text, caret: text.count) { emojiList(trig) }
            if let notice { noticeRow(notice) }
            if let suggestions { suggestionRow(suggestions) }
            if !files.isEmpty { stagedRow }
            if recorder.recording { recordingBar } else { inputRow }
        }
        .background(.bar)
        .onAppear { text = app.draft(chat.tid) }
        .onChange(of: text) { old, new in textChanged(old, new) }
        .onChange(of: photoItems) { _, items in loadPhotos(items) }
        .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 10, matching: .any(of: [.images, .videos]))
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { files += urls.compactMap(Self.copyIn) }
        }
        .sheet(isPresented: $showSchedule) {
            SchedulePickerView(chat: chat, text: text, conversationId: conversationId, replyTo: replyTo?.id, editing: nil) {
                text = ""
                replyTo = nil
            }
        }
    }

    // MARK: rows

    private func replyBar(_ r: MessageItem) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrowshape.turn.up.left.fill").foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text("Replying to " + (r.fromMe ? "yourself" : (r.senderName.isEmpty ? chat.title : r.senderName)))
                    .font(.caption.weight(.semibold))
                Text(r.body.isEmpty ? (r.attachments.isEmpty ? "Message" : "Attachment") : Fmt.oneLine(r.body, max: 80))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button { replyTo = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                .accessibilityLabel("Cancel reply")
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private func emojiList(_ trig: (start: Int, query: String)) -> some View {
        let matches = SearchAssist.emojiSearch(trig.query)
        return Group {
            if !matches.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(matches) { m in
                            Button { insertEmoji(m.emoji, start: trig.start) } label: {
                                HStack(spacing: 4) {
                                    Text(m.emoji).font(.title3)
                                    Text(":" + m.name + ":").font(.caption).foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Capsule().fill(Color(uiColor: .secondarySystemFill)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .padding(.top, 8)
            }
        }
    }

    private var stagedRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(files) { f in
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if f.isImage, let img = Media.decode(f.url, maxPixel: 200) {
                                Image(uiImage: img).resizable().scaledToFill()
                            } else {
                                VStack(spacing: 4) {
                                    Image(systemName: f.isVideo ? "play.rectangle.fill" : "doc.fill").font(.title2)
                                    Text(f.filename).font(.caption2).lineLimit(2).multilineTextAlignment(.center)
                                }
                                .padding(6)
                            }
                        }
                        .frame(width: 72, height: 72)
                        .background(Color(uiColor: .secondarySystemFill))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        Button { files.removeAll { $0.id == f.id } } label: {
                            Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .black.opacity(0.6))
                        }
                        .offset(x: 6, y: -6)
                        .accessibilityLabel("Remove \(f.filename)")
                    }
                }
                if loadingFiles { ProgressView().frame(width: 72, height: 72) }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
        }
    }

    private var inputRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Menu {
                Button { showPhotos = true } label: { Label("Photos", systemImage: "photo.on.rectangle") }
                Button { showFiles = true } label: { Label("Files", systemImage: "folder") }
                if UIPasteboard.general.hasImages {
                    Button { pasteImage() } label: { Label("Paste Picture", systemImage: "doc.on.clipboard") }
                }
                Button { showSchedule = true } label: { Label("Send Later\u{2026}", systemImage: "clock") }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !files.isEmpty)
            } label: {
                Image(systemName: "plus").font(.system(size: 18, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color(uiColor: .secondarySystemFill)))
            }
            .accessibilityIdentifier("composerPlus")

            if app.aiEnabled {
                Button(action: suggest) {
                    Group {
                        if suggesting { ProgressView().controlSize(.small) } else { Image(systemName: "sparkles").font(.system(size: 17, weight: .semibold)) }
                    }
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color(uiColor: .secondarySystemFill)))
                }
                .disabled(suggesting)
                .accessibilityLabel("Suggest replies")
                .accessibilityIdentifier("suggestReplies")
            }

            VStack(alignment: .leading, spacing: 2) {
                if chat.conversations.count > 1 { servicePicker }
                TextField(Fmt.serviceLabel(service), text: $text, axis: .vertical)
                    .lineLimit(1...6)
                    .focused($focused)
                    .accessibilityIdentifier("composerField")
                    .onKeyPress(.return, phases: .down) { press in
                        // A hardware keyboard: Return sends, Shift+Return is a new line.
                        if press.modifiers.contains(.shift) { return .ignored }
                        send()
                        return .handled
                    }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 18).strokeBorder(Color(uiColor: .separator)))

            if canSend {
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 32))
                        .foregroundStyle(Theme.bubble(fromMe: true, service: service))
                }
                .contextMenu {
                    Button { showSchedule = true } label: { Label("Send Later\u{2026}", systemImage: "clock") }
                        .disabled(!files.isEmpty)
                }
                .accessibilityIdentifier("send")
            } else {
                Button { startRecording() } label: {
                    Image(systemName: "mic.fill").font(.system(size: 20)).frame(width: 34, height: 34)
                }
                .accessibilityLabel("Record a voice message")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private var servicePicker: some View {
        Menu {
            ForEach(Array(chat.conversations.enumerated()), id: \.offset) { i, c in
                Button { picked = i } label: {
                    if i == picked { Label(Fmt.serviceLabel(c.lastService), systemImage: "checkmark") }
                    else { Text(Fmt.serviceLabel(c.lastService)) }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text("via " + Fmt.serviceLabel(service))
                Image(systemName: "chevron.up.chevron.down")
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Theme.serviceColor(service))
        }
        .accessibilityLabel("Send with \(Fmt.serviceLabel(service))")
    }

    private var recordingBar: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
            let secs = Int(ctx.date.timeIntervalSince(recorder.started ?? ctx.date))
            HStack(spacing: 12) {
                Button("Cancel", role: .destructive) { stopRecording(send: false) }
                Spacer()
                Circle().fill(.red).frame(width: 10, height: 10)
                Text(String(format: "%d:%02d", secs / 60, secs % 60)).monospacedDigit()
                Spacer()
                Button { stopRecording(send: true) } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 32))
                }
                .accessibilityLabel("Send voice message")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    // MARK: behaviour

    private func textChanged(_ old: String, _ new: String) {
        // A just-finished ":smile:" turns into the emoji straight away.
        if new.count > old.count, let done = SearchAssist.emojiComplete(new, caret: new.count) {
            text = String(new.prefix(done.start)) + done.emoji
            return
        }
        app.setDraft(chat.tid, new)
        // My typing indicator: repeated every few seconds while I type, stopped when the box empties.
        let empty = new.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if empty {
            if lastTyping != .distantPast { app.sendTyping(tid: chat.tid, conversationId: conversationId, typing: false) }
            lastTyping = .distantPast
        } else if Date().timeIntervalSince(lastTyping) > 4 {
            lastTyping = Date()
            app.sendTyping(tid: chat.tid, conversationId: conversationId, typing: true)
        }
    }

    private func insertEmoji(_ e: String, start: Int) {
        text = String(text.prefix(start)) + e + " "
    }

    private func noticeRow(_ text: String) -> some View {
        HStack {
            Text(text).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button { notice = nil } label: { Image(systemName: "xmark").font(.caption) }.foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private func suggestionRow(_ list: [String]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").foregroundStyle(.tint).font(.caption)
                ForEach(list, id: \.self) { s in
                    Button {
                        text = s
                        suggestions = nil
                        focused = true
                    } label: {
                        Text(s).font(.subheadline).lineLimit(2).multilineTextAlignment(.leading)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .frame(maxWidth: 260, alignment: .leading)
                            .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Puts this in the message box")
                }
                Button("Hide") { suggestions = nil }.font(.caption)
            }
            .padding(.horizontal, 12)
        }
        .padding(.top, 8)
        .accessibilityIdentifier("suggestions")
    }

    private func suggest() {
        let tid = chat.tid
        suggesting = true
        notice = nil
        Task {
            defer { suggesting = false }
            do {
                let list = try await app.suggestReplies(tid)
                guard chat.tid == tid else { return }
                suggestions = list
                if list.isEmpty { notice = "No suggestions for this chat." }
            } catch {
                notice = error.localizedDescription
            }
        }
    }

    private func send() {
        guard canSend else { return }
        let body = text
        if !files.isEmpty {
            chat.sendFiles(files, conversationId: conversationId, caption: body)
            files = []
        } else {
            chat.send(body, conversationId: conversationId, replyTo: replyTo?.id)
        }
        text = ""
        replyTo = nil
        suggestions = nil
        notice = nil
        app.setDraft(chat.tid, "")
        if lastTyping != .distantPast { app.sendTyping(tid: chat.tid, conversationId: conversationId, typing: false) }
        lastTyping = .distantPast
    }

    private func startRecording() {
        Task {
            if let err = await recorder.start() { app.error = err; return }
            app.sendTyping(tid: chat.tid, conversationId: conversationId, typing: true, audio: true)
        }
    }

    private func stopRecording(send: Bool) {
        let file = recorder.stop(send: send)
        app.sendTyping(tid: chat.tid, conversationId: conversationId, typing: false, audio: true)
        if let file { chat.sendFiles([file], conversationId: conversationId, caption: "") }
    }

    private func pasteImage() {
        guard let img = UIPasteboard.general.image, let data = img.pngData() else { return }
        let url = Self.tempDir().appendingPathComponent("Pasted image.png")
        if (try? data.write(to: url)) != nil { files.append(StagedFile(url: url, filename: "image.png", mime: "image/png")) }
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        photoItems = []
        loadingFiles = true
        Task {
            for item in items {
                if let f = try? await item.loadTransferable(type: PickedFile.self) { files.append(f.staged) }
            }
            loadingFiles = false
        }
    }

    nonisolated static func tempDir() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("outbox/\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// A picked file, copied into the app (the picker's URL is only lent for a moment).
    nonisolated static func copyIn(_ url: URL) -> StagedFile? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dest = tempDir().appendingPathComponent(url.lastPathComponent)
        guard (try? FileManager.default.copyItem(at: url, to: dest)) != nil else { return nil }
        return StagedFile.from(dest)
    }
}

/// A photo or video from the photo library. Photos (HEIC on iPhones) become JPEG, which every service takes;
/// GIFs and videos go as they are.
struct PickedFile: Transferable {
    let staged: StagedFile

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            try PickedFile(staged: .from(copy(received.file)))
        }
        FileRepresentation(importedContentType: .image) { received in
            let url = try copy(received.file)
            let type = UTType(filenameExtension: url.pathExtension)
            if type?.conforms(to: .gif) == true || type?.conforms(to: .jpeg) == true || type?.conforms(to: .png) == true {
                return PickedFile(staged: .from(url))
            }
            guard let img = UIImage(contentsOfFile: url.path), let jpeg = img.jpegData(compressionQuality: 0.9) else {
                return PickedFile(staged: .from(url))
            }
            let out = url.deletingPathExtension().appendingPathExtension("jpg")
            try jpeg.write(to: out)
            return PickedFile(staged: StagedFile(url: out, filename: out.lastPathComponent, mime: "image/jpeg"))
        }
    }

    private static func copy(_ url: URL) throws -> URL {
        let dest = ComposerView.tempDir().appendingPathComponent(url.lastPathComponent)
        try FileManager.default.copyItem(at: url, to: dest)
        return dest
    }
}
