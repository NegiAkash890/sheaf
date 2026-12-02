import SwiftUI
import AppKit
import QuickLookThumbnailing
import SheafCore

// The three small pieces the Overview (and later other screens) build on:
//   FileThumbnail   a real Quick Look preview of a file, with its Finder icon until it is ready
//   CircleIcon      a soft green circle holding one symbol
//   CollectionCard  a collection's name, description, size and a few of its files

/// Quick Look previews of real files, made off the main thread and kept in memory.
@MainActor
final class QuickLookThumbs {
    static let shared = QuickLookThumbs()
    private let cache = NSCache<NSString, NSImage>()
    private var failed = Set<String>()
    private var inflight: [String: Task<NSImage?, Never>] = [:]

    private func key(_ path: String, _ size: CGSize) -> String { "\(path)|\(Int(size.width))x\(Int(size.height))" }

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
            return NSImage(cgImage: rep.cgImage, size: size)
        }
        inflight[k] = t
        let img = await t.value
        inflight[k] = nil
        if let img { cache.setObject(img, forKey: k as NSString) } else { failed.insert(k) }
        return img
    }
}

/// A file's Quick Look preview, or its Finder icon when the system has no preview for it.
struct FileThumbnail: View {
    let path: String
    var size: CGSize
    @State private var image: NSImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        ZStack {
            Color.white
            if let image = image ?? QuickLookThumbs.shared.cached(path, size) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: size.width, height: size.height, alignment: .top)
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

/// A soft sage circle holding one symbol in the Sheaf green.
struct CircleIcon: View {
    let symbol: String
    var size: CGFloat = 44
    var tint: Color = Theme.accent
    var fill: Color = Theme.sage.opacity(0.75)
    var body: some View {
        ZStack {
            Circle().fill(fill)
            SIcon(symbol).font(.system(size: size * 0.42, weight: .regular)).foregroundStyle(tint)
        }
        .frame(width: size, height: size)
    }
}

enum CollectionSymbol {
    /// A fitting symbol for a collection, chosen from the words in its name and description.
    static func symbol(for c: Cluster) -> String {
        let text = (c.label + " " + c.description).lowercased()
        let table: [(String, [String])] = [
            ("airplane", ["travel", "trip", "flight", "itinerary", "holiday", "vacation", "booking", "hotel", "hostel", "visa"]),
            ("creditcard", ["finance", "invoice", "receipt", "bill", "tax", "bank", "statement", "payment", "expense", "budget"]),
            ("briefcase", ["career", "resume", "job", "interview", "application", "recruit", "employment", "work"]),
            ("house", ["rent", "lease", "housing", "home", "apartment", "flat", "property", "tenant"]),
            ("graduationcap", ["school", "study", "course", "lecture", "university", "education", "assignment", "class"]),
            ("photo", ["photo", "image", "picture", "birthday", "celebration", "outdoor", "scenery", "wildlife", "media"]),
            ("fork.knife", ["recipe", "meal", "food", "cooking", "dinner", "diet"]),
            ("cross.case", ["health", "medical", "doctor", "insurance", "prescription"]),
            ("chevron.left.forwardslash.chevron.right", ["code", "software", "developer", "script", "programming", "spec"]),
            ("archivebox", ["archive", "backup", "installer"]),
            ("doc.text", ["document", "notes", "writing", "report", "letter"]),
        ]
        for (symbol, words) in table where words.contains(where: { text.contains($0) }) { return symbol }
        return "square.stack.3d.up"
    }
}

/// A collection on the Overview: what it is, how big it is, and a few real files from it.
struct CollectionCard: View {
    let cluster: Cluster
    let files: [FileRecord]
    let open: () -> Void
    @State private var hover = false

    private var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }

    /// Up to three files that show what is inside: different kinds first, photos and documents before the rest.
    private var shown: [FileRecord] {
        var seen = Set<String>(), out: [FileRecord] = []
        let ordered = files.sorted { ($0.status == .indexed ? 0 : 1, $0.id) < ($1.status == .indexed ? 0 : 1, $1.id) }
        for f in ordered where !seen.contains(f.ext.lowercased()) { seen.insert(f.ext.lowercased()); out.append(f); if out.count == 3 { return out } }
        for f in ordered where !out.contains(where: { $0.id == f.id }) { out.append(f); if out.count == 3 { break } }
        return out
    }

    /// "PDF · DOCX · JPG +3": the kinds of file inside, most common first.
    private var kindLine: String {
        var counts: [String: Int] = [:]
        for f in files { counts[f.ext.isEmpty ? "FILE" : f.ext.uppercased(), default: 0] += 1 }
        let ranked = counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
        let top = ranked.prefix(3).joined(separator: " · ")
        return ranked.count > 3 ? top + " +\(ranked.count - 3)" : top
    }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    CircleIcon(symbol: CollectionSymbol.symbol(for: cluster))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(cluster.label.isEmpty ? "Naming" : cluster.label)
                            .font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                        Text(cluster.description.isEmpty ? " " : cluster.description)
                            .font(.callout).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 6) {
                            Text("\(files.count) \(files.count == 1 ? "file" : "files")").fontWeight(.medium)
                            Text("·").foregroundStyle(.secondary)
                            Text(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)).foregroundStyle(.secondary)
                            Text(kindLine).font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                        }
                        .font(.callout)
                    }
                    Spacer(minLength: 0)
                    SIcon("chevron.right").font(.callout.weight(.medium)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                // The files stand on the card's lower edge like pages in a tray: the left one tilted one way,
                // the middle one straight, the right one tilted the other way, overlapping a little and cut off by the edge.
                HStack(alignment: .top, spacing: 0) {
                    HStack(alignment: .top, spacing: -10) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { i, f in
                            Tile(file: f)
                                .rotationEffect(.degrees(Self.tilt(i, of: shown.count)), anchor: .bottom)
                                .zIndex(i == 1 ? 2 : 1)
                        }
                    }
                    if files.count > shown.count {
                        Text("+\(files.count - shown.count)").font(.callout.weight(.medium)).foregroundStyle(.secondary).fixedSize()
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Capsule().fill(Theme.page))
                            .overlay(Capsule().stroke(Color.primary.opacity(0.06)))
                            .padding(.leading, 14).padding(.top, 14)
                    }
                    Spacer(minLength: 0)
                }
                .frame(height: 50, alignment: .top)
            }
            .padding(.horizontal, 16).padding(.top, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .sheafCard()
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.accent.opacity(hover ? 0.4 : 0), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hover = $0 }
        .help("Open “\(cluster.label)”")
    }

    static func tilt(_ i: Int, of n: Int) -> Double {
        switch n { case 1: return 0; case 2: return i == 0 ? -3.5 : 3; default: return [-4.5, 0, 3.5][i] }
    }

    /// One file as a small page: its type badge and name on top, then a photo preview for images
    /// or a quiet blank page for documents.
    private struct Tile: View {
        let file: FileRecord
        private var ext: String { URL(fileURLWithPath: file.path).pathExtension.lowercased() }
        private var isImage: Bool { ["jpg", "jpeg", "png", "heic", "gif", "webp", "tiff", "bmp"].contains(ext) }
        var body: some View {
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    TypeBadge(ext: ext, size: 14)
                    Text(file.name).font(.system(size: 9.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                }
                .padding(.horizontal, 6).frame(width: 88, height: 24, alignment: .leading)
                .background(Theme.card)
                if isImage {
                    FileThumbnail(path: file.path, size: CGSize(width: 88, height: 44))
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach([0.9, 0.7, 0.8], id: \.self) { w in
                            Capsule().fill(Color.primary.opacity(0.06)).frame(width: 76 * w, height: 3)
                        }
                    }
                    .padding(.horizontal, 6).padding(.top, 6)
                    .frame(width: 88, height: 44, alignment: .topLeading)
                    .background(Theme.card)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Color.primary.opacity(0.1)))
            .shadow(color: .black.opacity(0.08), radius: 3, y: 1.5)
        }
    }
}

/// A small coloured badge for a file type: red PDF, blue Word, green sheet, orange slides, and so on.
struct TypeBadge: View {
    let ext: String
    var size: CGFloat = 16
    private var spec: (String, String?, Color) {
        switch ext {
        case "pdf": return ("doc.text.fill", nil, Color(red: 0.86, green: 0.22, blue: 0.20))
        case "doc", "docx", "pages", "rtf": return ("W", nil, Color(red: 0.16, green: 0.40, blue: 0.84))
        case "xls", "xlsx", "numbers": return ("tablecells.fill", nil, Color(red: 0.13, green: 0.55, blue: 0.33))
        case "csv": return ("tablecells", nil, Color(red: 0.13, green: 0.55, blue: 0.33))
        case "ppt", "pptx", "key": return ("P", nil, Color(red: 0.85, green: 0.38, blue: 0.14))
        case "md", "markdown": return ("M↓", nil, Color.primary.opacity(0.75))
        case "jpg", "jpeg", "png", "heic", "gif", "webp", "tiff", "bmp": return ("photo.fill", nil, Color(red: 0.20, green: 0.60, blue: 0.40))
        case "zip", "dmg", "gz": return ("archivebox.fill", nil, Color.secondary)
        default: return ("doc.text", nil, Color.secondary)
        }
    }
    var body: some View {
        let (sym, _, color) = spec
        Group {
            if sym == "M↓" {
                Text(sym).font(.system(size: size * 0.62, weight: .bold, design: .rounded)).foregroundStyle(color)
                    .lineLimit(1).fixedSize().frame(width: size, height: size)
            } else if sym.count <= 2 && !sym.contains(".") {
                Text(sym).font(.system(size: size * 0.62, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(RoundedRectangle(cornerRadius: size * 0.25, style: .continuous).fill(color))
            } else {
                // A ready-made image of a fixed size: cheaper than sizing an icon from the font, which matters
                // because every collection row shows several of these.
                SheafIcons.sized(sym, (size * 0.9).rounded()).foregroundStyle(color).frame(width: size, height: size)
            }
        }
    }
}

/// One collection as a plain row: its colour, name, a line about it, and how many files.
struct CollectionRow: View {
    let cluster: Cluster
    let count: Int
    let color: Color
    let open: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Circle().fill(color).frame(width: 9, height: 9).frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(cluster.label.isEmpty ? "Naming" : cluster.label).fontWeight(.medium).lineLimit(1)
                    if !cluster.description.isEmpty {
                        Text(cluster.description).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Text("\(count) \(count == 1 ? "file" : "files")").font(.callout).foregroundStyle(.secondary)
                SIcon("chevron.right").font(.caption.weight(.medium)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .background(hover ? Color.primary.opacity(0.03) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .onHover { hover = $0 }
    }
}

/// A small pill control for a few choices, in the Sheaf green.
struct PillPicker<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var selection: T
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, title in
                Button { withAnimation(.easeOut(duration: 0.15)) { selection = value } } label: {
                    Text(title).font(.callout.weight(selection == value ? .semibold : .regular))
                        .foregroundStyle(selection == value ? Color.white : Color.primary.opacity(0.75))
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(Capsule().fill(selection == value ? Theme.accent : Color.clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain).focusEffectDisabled()
            }
        }
        .padding(3)
        .background(Capsule().fill(Theme.card))
        .overlay(Capsule().stroke(Color.primary.opacity(0.07)))
    }
}
