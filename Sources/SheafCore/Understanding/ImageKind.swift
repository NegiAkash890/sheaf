import Foundation
#if !PORTABLE
import ImageIO
#endif

/// What kind of picture a file is, from evidence only: its name, its EXIF data and the text read from it.
/// Collections of pictures that nobody has described are named from this ("Screenshots", "Photos 2024")
/// rather than by a writing model guessing an occasion or a place from file names.
public enum ImageKind: String, CaseIterable {
    case screenshot, photo, illustration, portrait, image

    /// The plain collection name for a kind.
    public var plural: String {
        switch self {
        case .screenshot: return "Screenshots"
        case .photo: return "Photos"
        case .illustration: return "Illustrations"
        case .portrait: return "Portrait Photos"
        case .image: return "Images"
        }
    }

    /// What at least half of these photos show, by the labels Apple's on-device classifier gave them. Only things it is good at and
    /// a person would name an album after; its odder guesses ("easter egg") never reach a name.
    static func scene(_ texts: [String]) -> String? {
        guard texts.count >= 3 else { return nil }
        return sharedScene(texts)
    }

    static func sharedScene(_ texts: [String]) -> String? {
        let albums: [(name: String, labels: Set<String>)] = [
            ("Wedding", ["wedding", "bride", "groom", "wedding dress"]), ("Birthday", ["birthday", "birthday cake"]), ("Graduation", ["graduation"]),
            ("Concert", ["concert"]), ("Beach", ["beach"]), ("Mountain", ["mountain"]), ("Snow", ["snow"]), ("Food", ["food"]),
            ("Dog", ["dog"]), ("Cat", ["cat"]), ("Bird", ["bird"]), ("Flower", ["flower"]),
        ]
        guard !texts.isEmpty else { return nil }
        var seen: [Set<String>] = []
        for t in texts {
            guard let line = t.components(separatedBy: "\n").first(where: { $0.hasPrefix("Shows: ") }) else { continue }
            seen.append(Set(line.dropFirst(7).lowercased().components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }))
        }
        return albums.first { a in seen.filter { !$0.isDisjoint(with: a.labels) }.count * 2 >= texts.count }?.name
    }

    /// "Photos", "Photos 2026", "Screenshots": names that say only what kind of picture the files are.
    static func isPlainName(_ label: String) -> Bool {
        let bare = label.replacingOccurrences(of: " +[0-9]+$", with: "", options: .regularExpression).lowercased()
        return allCases.contains { $0.plural.lowercased() == bare }
    }

    /// What the picture's header says. Reads only the header, not the pixels.
    public struct Header { public var camera = false, alpha = false, year: Int? }

    public static func header(path: String) -> Header {
        #if PORTABLE
        return PictureHeader.read(path)
        #else
        var h = Header()
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return h }
        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        h.camera = tiff[kCGImagePropertyTIFFMake] != nil || tiff[kCGImagePropertyTIFFModel] != nil
            || exif[kCGImagePropertyExifFNumber] != nil || exif[kCGImagePropertyExifExposureTime] != nil
        h.alpha = (p[kCGImagePropertyHasAlpha] as? Bool) ?? false
        if let d = exif[kCGImagePropertyExifDateTimeOriginal] as? String, let y = Int(d.prefix(4)), (1990...2100).contains(y) { h.year = y }
        return h
        #endif
    }

    /// The kind of a picture from its name, extension, header and the text stored for it
    /// (recognised words, and the "Shows: …" labels of the on-device classifier). Nil for a picture of a
    /// page (a scanned marksheet, a photographed form): it is named by what its words say.
    public static func classify(name: String, ext: String, text: String, header: Header) -> ImageKind? {
        let n = name.lowercased(), e = ext.lowercased()
        func has(_ pattern: String, _ s: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }
        if has("screen ?shot|screen recording|simulator screen|^scr[_-]|^screencap|^capture|mock ?up|prototype|wireframe", n) { return .screenshot }
        if has("passport|headshot|profile (photo|pic)|selfie|pp size", n) { return .portrait }
        let words = text.replacingOccurrences(of: "(?m)^Shows: .*$", with: "", options: .regularExpression)
            .split(whereSeparator: { !$0.isLetter }).filter { $0.count >= 3 }
        let flat = ["png", "webp", "gif"].contains(e)
        if !flat, words.count >= 25 { return nil }
        if header.camera { return .photo }
        if has("^(dsc|img|pxl|dcim|mvimg|p\\d{6}|photo|wa\\d{4}|whatsapp image)[ _-]?\\d", n), ["jpg", "jpeg", "heic", "heif"].contains(e) { return .photo }
        let shows = text.components(separatedBy: "\n").first { $0.hasPrefix("Shows: ") }?.lowercased() ?? ""
        if has("screenshot", shows) { return .screenshot }
        // Lots of words on a flat image: a capture of a screen.
        if flat, words.count >= 25 { return .screenshot }
        if has("illustration|cartoon|drawing|clip ?art|sketch|painting|graphic", shows) || (header.alpha && flat) { return .illustration }
        if ["jpg", "jpeg", "heic", "heif"].contains(e) { return .photo }
        return .image
    }

    /// File-name words that say nothing about a picture.
    static let noise: Set<String> = ["screenshot", "screen", "shot", "img", "image", "images", "dsc", "pxl", "dcim", "photo", "photos",
        "pic", "pics", "picture", "copy", "final", "edited", "edit", "untitled", "png", "jpg", "jpeg", "heic", "webp", "scaled",
        "resized", "large", "small", "thumb", "thumbnail", "new", "file", "export", "exported", "version", "frame", "asset",
        "assets", "the", "and", "for", "with", "from", "at", "pm", "am", "jan", "feb", "mar", "apr", "may", "jun", "jul", "aug",
        "sep", "oct", "nov", "dec", "mvimg", "whatsapp", "portrait", "illustration", "headshot", "passport", "size", "selfie", "profile", "studio", "professional", "logo", "icon", "obs", "output", "raw"]

    /// A word most of the pictures' file names share ("robot" in robot_wave.png, robot_sit.png), or nil.
    public static func sharedNameWord(_ names: [String]) -> String? {
        guard names.count >= 2 else { return nil }
        var count: [String: Int] = [:]
        for n in names {
            let stem = (n as NSString).deletingPathExtension.lowercased()
            let words = Set(stem.split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count >= 3 && !noise.contains($0) })
            for w in words { count[w, default: 0] += 1 }
        }
        guard let top = count.max(by: { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }),
              Double(top.value) >= 0.6 * Double(names.count) else { return nil }
        return top.key
    }

    /// A plain name for pictures: the shared name word if there is one, the kind, and for photos the year
    /// most were taken. Nil when fewer than 7 in 10 files are pictures.
    public static func collectionName(kinds: [ImageKind], total: Int, names: [String], years: [Int]) -> (label: String, description: String)? {
        guard total > 0, kinds.count * 10 >= total * 7 else { return nil }
        let counts = Dictionary(grouping: kinds, by: { $0 }).mapValues(\.count)
        let top = counts.max { $0.value == $1.value ? $0.key.rawValue > $1.key.rawValue : $0.value < $1.value }!
        let kind = top.value * 2 > kinds.count ? top.key : .image
        var year: Int?
        if kind == .photo, let y = Dictionary(grouping: years, by: { $0 }).max(by: { $0.value.count < $1.value.count }),
           y.value.count * 10 >= kinds.count * 7 { year = y.key }
        let word = sharedNameWord(names)
        let label = [word?.capitalized, kind.plural, year.map(String.init)].compactMap { $0 }.joined(separator: " ")
        let what = kind.plural.lowercased()
        let desc = "\(total) \(total == 1 ? String(what.dropLast()) : what)" + (year.map { " taken in \($0)" } ?? "") + "."
        return (label, desc)
    }
}
