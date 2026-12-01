import Foundation
import ImageIO
import SwiftUI
import UIKit

/// Where a picture or file comes from on the hub.
enum MediaSource: Hashable {
    /// An attachment; width nil is the original, otherwise the hub's resized copy (320, 640 or 1280 px wide).
    case attachment(id: Int64, width: Int?)
    /// A thread's profile photo; the version is part of the URL, so a changed photo is a new file.
    case avatar(tid: String, version: String)
    /// A link card's picture or icon, by the hub's path.
    case link(path: String)

    var cacheName: String {
        switch self {
        case .attachment(let id, let w): return "att/\(id)" + (w.map { "w\($0)" } ?? "")
        case .avatar(let tid, let v): return "av/\(tid)-\(v.replacingOccurrences(of: "/", with: "_"))"
        case .link(let p): return "lk/" + p.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression)
        }
    }

    func path(retry: Bool = false) -> String {
        switch self {
        case .attachment(let id, let w):
            var q: [String] = []
            if let w { q.append("w=\(w)") }
            if retry { q.append("retry=1") }
            return "/api/attachments/\(id)" + (q.isEmpty ? "" : "?" + q.joined(separator: "&"))
        case .avatar(let tid, let v): return "/api/avatars/\(tid)?w=128&v=\(v.queryEscaped)"
        case .link(let p): return p
        }
    }
}

/// Downloads into the on-disk cache once (concurrent asks share one download) and decodes pictures at the size they
/// are shown, never at full resolution, on a background thread.
@MainActor
final class Media {
    static let shared = Media()
    weak var app: AppModel?

    private var inflight: [String: Task<URL, Error>] = [:]
    private let memory = NSCache<NSString, UIImage>()
    /// The real size of pictures the hub had no size for, so rows keep their height when scrolled back to.
    private(set) var knownSizes: [Int64: CGSize] = [:]

    init() { memory.totalCostLimit = 80 * 1024 * 1024 }

    /// The local file for a source, downloading it if needed.
    func file(_ source: MediaSource, retry: Bool = false) async throws -> URL {
        guard let app else { throw HubError(status: 0, message: "Not signed in") }
        let dest = app.store.url(source.cacheName)
        if !retry, FileManager.default.fileExists(atPath: dest.path) { return dest }
        if let t = inflight[source.cacheName] { return try await t.value }
        let client = app.client
        let task = Task<URL, Error> {
            let tmp = try await client.download(source.path(retry: retry))
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: tmp, to: dest)
            return dest
        }
        inflight[source.cacheName] = task
        defer { inflight[source.cacheName] = nil }
        return try await task.value
    }

    /// The picture, decoded no larger than maxPixel on its long side.
    func image(_ source: MediaSource, maxPixel: CGFloat, retry: Bool = false) async throws -> UIImage {
        let key = "\(source.cacheName)@\(Int(maxPixel))" as NSString
        if !retry, let img = memory.object(forKey: key) { return img }
        let url = try await file(source, retry: retry)
        let img = try await Task.detached(priority: .userInitiated) { () throws -> UIImage in
            guard let img = Media.decode(url, maxPixel: maxPixel) else { throw HubError(status: 0, message: "Can't show this picture") }
            return img
        }.value
        if case .attachment(let id, _) = source, img.size.width > 0 { knownSizes[id] = img.size }
        memory.setObject(img, forKey: key, cost: Int(img.size.width * img.size.height * img.scale * img.scale * 4))
        return img
    }

    nonisolated static func decode(_ url: URL, maxPixel: CGFloat) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixel),
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// How many frames a file has (an animated GIF has several).
    nonisolated static func frameCount(_ url: URL) -> Int {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return 0 }
        return CGImageSourceGetCount(src)
    }

    func noteSize(_ id: Int64, _ size: CGSize) { if size.width > 0 && size.height > 0 { knownSizes[id] = size } }

    func clearMemory() { memory.removeAllObjects() }
}

/// A picture from the hub, decoded at the size it is drawn, with a placeholder while it loads and a tap-to-retry
/// message when the hub couldn't get it (an iCloud photo that didn't download, for example).
struct RemoteImage<Placeholder: View>: View {
    let source: MediaSource
    var maxPixel: CGFloat = 600
    var contentMode: ContentMode = .fill
    @ViewBuilder var placeholder: () -> Placeholder

    @State private var image: UIImage?
    @State private var failed: String?
    @State private var attempt = 0

    init(source: MediaSource, maxPixel: CGFloat = 600, contentMode: ContentMode = .fill, @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.source = source
        self.maxPixel = maxPixel
        self.contentMode = contentMode
        self.placeholder = placeholder
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
            } else if let failed {
                Button { self.failed = nil; attempt += 1 } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle")
                        Text(failed).font(.caption2).multilineTextAlignment(.center).lineLimit(3)
                        Text("Try Again").font(.caption.bold())
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            } else {
                placeholder()
            }
        }
        .task(id: "\(source.cacheName)#\(attempt)") {
            do { image = try await Media.shared.image(source, maxPixel: maxPixel, retry: attempt > 0) }
            catch { failed = error.localizedDescription }
        }
    }
}
