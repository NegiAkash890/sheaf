import SwiftUI
import AppKit
import QuickLookThumbnailing
import SheafCore

// A real Quick Look preview of a file, with its Finder icon until it is ready: the photo on a book's cover.

/// Quick Look previews of real files, made off the main thread and kept in memory.
@MainActor
final class QuickLookThumbs {
    static let shared = QuickLookThumbs()
    private let cache = { let c = NSCache<NSString, NSImage>(); c.totalCostLimit = 48 << 20; return c }()
    private var failed = Set<String>()
    private var inflight: [String: Task<NSImage?, Never>] = [:]

    private func key(_ path: String, _ size: CGSize) -> String { "\(path)|\(Int(size.width))x\(Int(size.height))" }

    func rest() { cache.removeAllObjects() }
    func cached(_ path: String, _ size: CGSize) -> NSImage? { cache.object(forKey: key(path, size) as NSString) }

    func load(_ path: String, size: CGSize, scale: CGFloat) async -> NSImage? {
        let k = key(path, size)
        if let hit = cache.object(forKey: k as NSString) { return hit }
        if failed.contains(k) { return nil }
        if let t = inflight[k] { return await t.value }
        let t = Task<NSImage?, Never> {
            let req = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path), size: size, scale: scale,
                                                   representationTypes: [.thumbnail, .lowQualityThumbnail])
            guard let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: req) else { return nil }
            // The preview keeps the file's own shape; giving it the box's shape stretched it.
            return NSImage(cgImage: rep.cgImage, size: NSSize(width: CGFloat(rep.cgImage.width) / scale, height: CGFloat(rep.cgImage.height) / scale))
        }
        inflight[k] = t
        let img = await t.value
        inflight[k] = nil
        if let img { cache.setObject(img, forKey: k as NSString, cost: Int(img.size.width * scale * img.size.height * scale) * 4) } else { failed.insert(k) }
        return img
    }
}

/// A file's Quick Look preview, or its Finder icon when the system has no preview for it.
struct FileThumbnail: View {
    let path: String
    var size: CGSize
    /// Shows the whole picture with space around it, instead of filling the box and cutting the rest off.
    var whole = false
    @State private var image: NSImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        ZStack {
            Color.white
            if let image = image ?? QuickLookThumbs.shared.cached(path, size) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: whole ? .fit : .fill)
                    .frame(width: size.width, height: size.height, alignment: whole ? .center : .top)
            } else {
                Image(nsImage: IconCache.icon(path)).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .padding(size.height * 0.2)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .task(id: path) {
            guard image == nil, QuickLookThumbs.shared.cached(path, size) == nil else { return }
            image = await QuickLookThumbs.shared.load(path, size: size, scale: scale)
        }
    }
}
