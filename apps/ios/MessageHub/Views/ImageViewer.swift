import ImageIO
import SwiftUI
import UIKit

/// The photo viewer: the full-resolution photo (the chat's small copy shows meanwhile), swipe to the chat's other
/// photos, pinch or double-tap to zoom, drag to pan, and Share (which includes Save Image), Save to Photos and Copy.
/// GIFs play.
struct ImageViewer: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app
    let photos: [Attachment]
    @State var index: Int
    @State private var file: URL?
    @State private var saved = false

    init(photos: [Attachment], index: Int) {
        self.photos = photos
        _index = State(initialValue: index)
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $index) {
                ForEach(Array(photos.enumerated()), id: \.offset) { i, a in
                    ZoomablePhoto(attachment: a).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: photos.count > 1 ? .automatic : .never))
            .overlay(alignment: .bottom) {
                // What the hub's AI saw in the photo, when it has described it.
                if photos.indices.contains(index), let d = photos[index].description, !d.isEmpty {
                    Label(d, systemImage: "sparkles")
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 12).fill(.black.opacity(0.6)))
                        .padding(.horizontal, 16).padding(.bottom, 36)
                        .accessibilityLabel("AI description: " + d)
                }
            }
            .background(Color.black.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar, .bottomBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .principal) {
                    if photos.count > 1 { Text("\(index + 1) of \(photos.count)").font(.subheadline) }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    if let file {
                        ShareLink(item: file) { Image(systemName: "square.and.arrow.up") }
                    }
                    Spacer()
                    Button { saveToPhotos() } label: { Image(systemName: saved ? "checkmark" : "square.and.arrow.down") }
                        .accessibilityLabel("Save to Photos")
                    Spacer()
                    Button { copy() } label: { Image(systemName: "doc.on.doc") }
                        .accessibilityLabel("Copy Image")
                }
            }
            .task(id: index) {
                file = nil
                saved = false
                guard photos.indices.contains(index) else { return }
                let a = photos[index]
                if let src = try? await Media.shared.file(.attachment(id: a.id, width: nil)) {
                    // Shared under its real name, so the receiving app knows what it is.
                    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("share/\(a.id)", isDirectory: true)
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let dest = dir.appendingPathComponent((a.filename ?? "").isEmpty ? "photo-\(a.id).jpg" : a.filename!)
                    if !FileManager.default.fileExists(atPath: dest.path) { try? FileManager.default.copyItem(at: src, to: dest) }
                    file = dest
                }
            }
        }
    }

    private func currentImage() -> UIImage? {
        guard let file else { return nil }
        return UIImage(contentsOfFile: file.path)
    }

    private func saveToPhotos() {
        guard let img = currentImage() else { return }
        UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
        saved = true
    }

    private func copy() {
        if let file, let data = try? Data(contentsOf: file), photos[index].isGIF {
            UIPasteboard.general.setData(data, forPasteboardType: "com.compuserve.gif")
        } else if let img = currentImage() {
            UIPasteboard.general.image = img
        }
    }
}

private struct ZoomablePhoto: View {
    let attachment: Attachment
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var animated: UIImage?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let animated {
                    AnimatedImage(image: animated)
                } else {
                    // The chat's copy at once, then the original.
                    RemoteImage(source: .attachment(id: attachment.id, width: nil), maxPixel: 3000, contentMode: .fit) {
                        RemoteImage(source: .attachment(id: attachment.id, width: 640), maxPixel: 1200, contentMode: .fit) {
                            ProgressView().tint(.white)
                        }
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .scaleEffect(scale)
            .offset(offset)
            .gesture(
                MagnifyGesture()
                    .onChanged { v in scale = max(1, min(6, lastScale * v.magnification)) }
                    .onEnded { _ in lastScale = scale; if scale == 1 { offset = .zero; lastOffset = .zero } }
                    .simultaneously(with: DragGesture()
                        .onChanged { v in
                            guard scale > 1 else { return }
                            offset = CGSize(width: lastOffset.width + v.translation.width, height: lastOffset.height + v.translation.height)
                        }
                        .onEnded { _ in lastOffset = offset })
            )
            .onTapGesture(count: 2) {
                withAnimation(.spring) {
                    if scale > 1 { scale = 1; offset = .zero } else { scale = 2.5 }
                    lastScale = scale
                    lastOffset = offset
                }
            }
        }
        .task {
            guard attachment.isGIF, let url = try? await Media.shared.file(.attachment(id: attachment.id, width: nil)) else { return }
            animated = await Task.detached { AnimatedImage.load(url) }.value
        }
    }
}

/// Plays an animated GIF.
private struct AnimatedImage: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> UIImageView {
        let v = UIImageView()
        v.contentMode = .scaleAspectFit
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        v.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return v
    }

    func updateUIView(_ v: UIImageView, context: Context) { v.image = image }

    nonisolated static func load(_ url: URL) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let n = CGImageSourceGetCount(src)
        guard n > 1 else { return nil }
        var frames: [UIImage] = []
        var duration = 0.0
        for i in 0..<min(n, 300) {
            guard let cg = CGImageSourceCreateImageAtIndex(src, i, nil) else { continue }
            frames.append(UIImage(cgImage: cg))
            let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any]
            let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let d = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
            duration += d < 0.02 ? 0.1 : d
        }
        return UIImage.animatedImage(with: frames, duration: duration)
    }
}
