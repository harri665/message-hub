import SwiftUI
import UIKit

/// One message: the day separator above it, the sender's name in groups, what it replies to, photos and files, a
/// link card, the text bubble (or big emoji), reactions, and the delivery status under my last message. Press and
/// hold for reactions, Reply, Copy and the attachments, as the desktop app's right-click menu has.
struct MessageRowView: View {
    @Environment(AppModel.self) private var app
    let item: MessageItem
    let chat: ChatModel
    var highlighted = false
    var onReply: (MessageItem) -> Void
    var onPhoto: (Attachment) -> Void
    var onFile: (Attachment) -> Void

    private var bubbleColor: Color { Theme.bubble(fromMe: item.fromMe, service: item.service) }
    private var textColor: Color { item.fromMe ? .white : .primary }

    var body: some View {
        VStack(alignment: item.fromMe ? .trailing : .leading, spacing: 2) {
            if let sep = item.separator {
                Text(sep).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(.top, 14).padding(.bottom, 4)
            }
            if item.kind == "system" {
                Text(item.body).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(.vertical, 4)
            } else {
                content
            }
        }
        .frame(maxWidth: .infinity, alignment: item.fromMe ? .trailing : .leading)
        .padding(.bottom, item.tail ? 6 : 0)
        .background(highlighted ? Color.yellow.opacity(0.18) : .clear)
        .animation(.easeInOut, value: highlighted)
    }

    @ViewBuilder private var content: some View {
        if item.showName && !item.senderName.isEmpty {
            Text(item.senderName).font(.caption2).foregroundStyle(.secondary).padding(.leading, 12).padding(.top, 4)
        }
        if !item.replyBody.isEmpty || !item.replyName.isEmpty {
            ReplyQuote(name: item.replyName, text: item.replyBody, fromMe: item.fromMe)
        }
        VStack(alignment: item.fromMe ? .trailing : .leading, spacing: 3) {
            ForEach(item.attachments) { a in
                AttachmentView(attachment: a, fromMe: item.fromMe, tint: bubbleColor, onPhoto: onPhoto, onFile: onFile)
            }
            textPart
        }
        .overlay(alignment: item.fromMe ? .topLeading : .topTrailing) { reactions }
        .contextMenu { menu }
        if !item.statusText.isEmpty {
            HStack(spacing: 4) {
                if item.failed {
                    Button {
                        if let k = item.localKey { chat.retry(k) }
                    } label: {
                        Label(item.localKey != nil ? "Not Delivered - Try Again" : "Not Delivered", systemImage: "exclamationmark.circle.fill")
                    }
                    .foregroundStyle(.red)
                    .disabled(item.localKey == nil)
                } else {
                    Text(item.statusText).foregroundStyle(.secondary)
                }
            }
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
        }
    }

    @ViewBuilder private var textPart: some View {
        let preview = item.hasLink ? linkPreview : nil
        if item.unsent {
            Text("This message was unsent").italic().font(.subheadline).foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .overlay(Capsule().strokeBorder(Color.secondary.opacity(0.4)))
        } else if let preview {
            LinkCardView(preview: preview, messageId: item.id, fromMe: item.fromMe, tint: bubbleColor)
            let rest = preview.rest?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !rest.isEmpty { bubble(rest) }
        } else if !item.body.isEmpty {
            if item.jumbo {
                Text(item.body).font(.system(size: 48)).padding(.horizontal, 4)
            } else {
                bubble(item.body)
            }
        }
        if item.edited {
            Text("Edited").font(.caption2).foregroundStyle(.secondary).padding(.horizontal, 8)
        }
    }

    private var linkPreview: LinkPreview? {
        _ = app.linkPreviewVersion
        guard item.id > 0, let p = app.linkPreview(item.id), p.isReady else { return nil }
        return p
    }

    private func bubble(_ text: String) -> some View {
        Text(Fmt.linked(text))
            .foregroundStyle(textColor)
            .tint(item.fromMe ? .white : .accentColor)
            .textSelection(.enabled)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(BubbleShape(fromMe: item.fromMe, tail: item.tail).fill(bubbleColor))
            .opacity(item.pending && !item.failed ? 0.75 : 1)
            .frame(maxWidth: 300, alignment: item.fromMe ? .trailing : .leading)
    }

    @ViewBuilder private var reactions: some View {
        if !item.reactions.isEmpty {
            HStack(spacing: -4) {
                ForEach(Array(item.reactions.prefix(4).enumerated()), id: \.offset) { _, r in
                    Text(r.emoji).font(.system(size: 14))
                        .padding(4)
                        .background(Circle().fill((r.fromMe ?? false) ? Color.accentColor.opacity(0.9) : Color(uiColor: .systemGray5)))
                        .overlay(Circle().strokeBorder(Color(uiColor: .systemBackground), lineWidth: 1.5))
                }
                if item.reactions.count > 4 {
                    Text("+\(item.reactions.count - 4)").font(.caption2.bold()).padding(.leading, 6)
                }
            }
            .offset(x: item.fromMe ? -10 : 10, y: -12)
            .accessibilityLabel(item.reactions.map { "\($0.emoji) from \(($0.fromMe ?? false) ? "you" : ($0.name ?? "someone"))" }
                .joined(separator: ", "))
        }
    }

    @ViewBuilder private var menu: some View {
        if item.id > 0 && !item.unsent {
            let choices = app.reactionChoices(service: item.service)
            let mine = chat.myReaction(item)
            if !choices.isEmpty {
                // Choosing your current one again takes it away.
                ControlGroup {
                    ForEach(choices, id: \.self) { e in
                        Button { chat.react(item.id, emoji: e == mine ? nil : e) } label: {
                            Text(e == mine ? "\(e)\u{2713}" : e)
                        }
                    }
                }
                .controlGroupStyle(.compactMenu)
                if mine != nil {
                    Button { chat.react(item.id, emoji: nil) } label: { Label("Remove Reaction", systemImage: "xmark.circle") }
                }
            }
            Button { onReply(item) } label: { Label("Reply", systemImage: "arrowshape.turn.up.left") }
        }
        if !item.body.isEmpty {
            Button { UIPasteboard.general.string = item.body } label: { Label("Copy", systemImage: "doc.on.doc") }
        }
        if let link = Fmt.links(in: item.body).first {
            Button { UIPasteboard.general.url = link.1 } label: { Label("Copy Link", systemImage: "link") }
        }
        ForEach(item.attachments) { a in
            Button { a.isImage ? onPhoto(a) : onFile(a) } label: { Label("Open " + a.displayName, systemImage: "doc") }
        }
        if item.failed, let k = item.localKey {
            Button { chat.retry(k) } label: { Label("Try Again", systemImage: "arrow.clockwise") }
        }
    }
}

/// A message bubble with Messages' tail on the last message of a run.
struct BubbleShape: Shape {
    var fromMe: Bool
    var tail: Bool

    func path(in r: CGRect) -> Path {
        var p = Path(roundedRect: r, cornerRadius: 18, style: .continuous)
        guard tail else { return p }
        let x = fromMe ? r.maxX : r.minX
        let dir: CGFloat = fromMe ? 1 : -1
        var t = Path()
        t.move(to: CGPoint(x: x - dir * 10, y: r.maxY - 16))
        t.addQuadCurve(to: CGPoint(x: x + dir * 5, y: r.maxY), control: CGPoint(x: x - dir * 4, y: r.maxY - 2))
        t.addQuadCurve(to: CGPoint(x: x - dir * 14, y: r.maxY - 4), control: CGPoint(x: x - dir * 6, y: r.maxY + 1))
        t.closeSubpath()
        p.addPath(t)
        return p
    }
}

struct ReplyQuote: View {
    let name: String
    let text: String
    let fromMe: Bool
    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5).fill(Color.secondary.opacity(0.5)).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                if !name.isEmpty { Text(name).font(.caption2.weight(.semibold)).foregroundStyle(.secondary) }
                Text(text.isEmpty ? "Message" : text).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(uiColor: .tertiarySystemFill)))
        .frame(maxWidth: 260, alignment: fromMe ? .trailing : .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A photo drawn at its real shape (at most 260 x 340 points, never enlarged), a small frameless sticker, or a file
/// chip with its name, kind and size. Tapping a photo opens the photo viewer; anything else opens in QuickLook.
struct AttachmentView: View {
    let attachment: Attachment
    let fromMe: Bool
    let tint: Color
    var onPhoto: (Attachment) -> Void
    var onFile: (Attachment) -> Void

    var body: some View {
        if attachment.isImage {
            photo
        } else {
            chip
        }
    }

    private var pixelSize: CGSize? {
        if let w = attachment.width, let h = attachment.height, w > 0, h > 0 { return CGSize(width: w, height: h) }
        return Media.shared.knownSizes[attachment.id]
    }

    private var photo: some View {
        let sticker = attachment.isSticker(knownSize: pixelSize)
        let maxW: CGFloat = sticker ? 150 : 260, maxH: CGFloat = sticker ? 150 : 340
        let px = pixelSize ?? CGSize(width: 4, height: 3)
        // Points at 1x, never enlarged, then shrunk to fit the box keeping the aspect.
        let scale = min(1, maxW / max(1, px.width / 2), maxH / max(1, px.height / 2))
        let w = max(60, (px.width / 2) * scale), h = max(40, (px.height / 2) * scale)
        let fit = min(maxW / w, maxH / h, 1)
        return Button { onPhoto(attachment) } label: {
            RemoteImage(source: .attachment(id: attachment.id, width: sticker ? 320 : 640), maxPixel: max(w, h) * 3,
                        contentMode: sticker ? .fit : .fill) {
                RoundedRectangle(cornerRadius: 16).fill(Color(uiColor: .secondarySystemFill))
            }
            .frame(width: w * fit, height: h * fit)
            .clipShape(RoundedRectangle(cornerRadius: sticker ? 0 : 16, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                if attachment.isGIF {
                    Text("GIF").font(.caption2.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(.black.opacity(0.55))).padding(8)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(attachment.description.map { "Photo. AI description: " + $0 } ?? "Photo")
        .help(attachment.description.map { "AI description: " + $0 } ?? "")
    }

    private var chip: some View {
        let kind = attachment.isVideo ? "Video" : attachment.isAudio ? "Audio" : "File"
        let icon = attachment.isVideo ? "play.rectangle.fill" : attachment.isAudio ? "waveform" : "doc.fill"
        return Button { onFile(attachment) } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.title2)
                VStack(alignment: .leading, spacing: 1) {
                    Text(attachment.displayName).font(.subheadline).lineLimit(1).truncationMode(.middle)
                    Text([kind, Fmt.fileSize(attachment.size)].filter { !$0.isEmpty }.joined(separator: " \u{00B7} "))
                        .font(.caption).opacity(0.75)
                }
            }
            .foregroundStyle(fromMe ? Color.white : Color.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: 260, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(tint))
        }
        .buttonStyle(.plain)
    }
}

/// A link as iPhone Messages shows it: the page's picture on top and its title and site under it, or a compact row
/// when there is no picture. Everything comes from the hub; the app never visits the linked site until tapped.
struct LinkCardView: View {
    @Environment(\.openURL) private var openURL
    let preview: LinkPreview
    let messageId: Int64
    let fromMe: Bool
    let tint: Color

    var body: some View {
        Button {
            if let s = preview.url, let u = URL(string: s) { openURL(u) }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                if let img = preview.image {
                    let ratio = (img.width ?? 0) > 0 ? CGFloat(img.height ?? 0) / CGFloat(img.width!) : 0.52
                    RemoteImage(source: .link(path: img.src), maxPixel: 900) { Color(uiColor: .secondarySystemFill) }
                        .frame(width: 260, height: max(100, 260 * ratio))
                        .clipped()
                }
                HStack(spacing: 8) {
                    if preview.image == nil, let icon = preview.icon {
                        RemoteImage(source: .link(path: icon), maxPixel: 96) { Image(systemName: "link") }
                            .frame(width: 28, height: 28)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(preview.cardTitle).font(.subheadline.weight(.semibold)).lineLimit(2)
                        Text(preview.cardSite).font(.caption).opacity(0.7).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(fromMe ? Color.white : Color.primary)
                .padding(10)
            }
            .frame(width: 260)
            .background(tint)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
