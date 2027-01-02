#if PORTABLE
import Foundation

/// How a file is read, from its ending and, when that says nothing, from how it begins.
extension FileForm {
    private static let endings: [String: FileForm] = {
        var e: [String: FileForm] = ["pdf": .pdf, "docx": .word, "docm": .word, "pptx": .slides, "pptm": .slides, "xlsx": .sheets, "xlsm": .sheets, "rtf": .rich, "odt": .rich, "htm": .html, "html": .html, "xhtml": .html]
        // The first of these Sheaf reads itself (see OldOffice). For some of the others Windows has a reader.
        for x in "doc dot xls xlt ppt pps pot wps odp ods xps oxps msg vsd vsdx one".split(separator: " ") { e[String(x)] = .rich }
        for x in "txt text md markdown csv tsv json jsonl xml yaml yml plist log ini conf cfg toml tex bib srt vtt ics vcf eml sql sh bat ps1 py js ts jsx tsx css scss java kt swift c h cpp hpp cs go rs rb php r m lua pl ipynb svg".split(separator: " ") { e[String(x)] = .text }
        for x in "jpg jpeg png gif bmp tif tiff webp heic heif avif ico jfif jpe".split(separator: " ") { e[String(x)] = .image }
        return e
    }()
    static func of(path: String, uti: String?) -> FileForm { endings[(path as NSString).pathExtension.lowercased()] ?? .other }
}

/// Words in a picture, and pictures of pages. Windows does this itself; elsewhere there is nobody to ask.
enum PlainPictures {
    /// Set at the start by whoever can read pictures here.
    static var reader: ((_ path: String) -> String?)?
    /// The words in an old Word, Excel or PowerPoint file, by the reader Windows has for it.
    static var documentReader: ((_ path: String) -> String?)?
    /// The middle of a picture for Sight: 224 by 224 points, three bytes each.
    static var points: ((_ path: String) -> Data?)?
    static var shrinker: ((_ path: String, _ side: Int) -> Data?)?
    static var pageReader: ((_ pixels: UnsafeRawPointer, _ width: Int, _ height: Int, _ step: Int) -> String?)?
}

extension TextExtractor {
    /// PDFium is a file of its own beside the program.
    static var readsPDF: Bool { PDFium.isHere }
    static func pdf(_ url: URL) -> [String]? {
        guard let doc = PDFium.Document(url.path) else { return nil }
        var out: [String] = [], total = 0
        for i in 0..<min(doc.pages, maxPages) {
            let s = doc.text(i); out.append(s); total += s.count
            if total > maxFullChars { break }
        }
        guard mostlyScanned(out), let read = PlainPictures.pageReader else { return out }
        var scanned: [String] = []
        for i in 0..<min(doc.pages, 4) {
            let typed = i < out.count ? out[i] : ""
            guard typed.count < 150, let p = doc.draw(i, longest: 1700), let t = p.pixels.withUnsafeBytes({ read($0.baseAddress!, p.width, p.height, p.step) }), t.count > typed.count else { scanned.append(typed); continue }
            scanned.append(t)
        }
        return scanned.joined().isEmpty ? out : scanned + out.dropFirst(scanned.count)
    }
    static func ocr(_ url: URL) -> String? { PlainPictures.reader?(url.path) }
    static func attributed(_ url: URL) -> String? {
        if url.pathExtension.lowercased() == "odt" { return OfficeReader.openText(url) }
        // Some programs save an RTF file under the name .doc.
        if let d = try? Data(contentsOf: url), let t = RichText.plain(d) { return t }
        return OldOffice.read(url) ?? PlainPictures.documentReader?(url.path)
    }
    public static func smallJPEG(path: String, maxSide: Int = 448) -> Data? { PlainPictures.shrinker?(path, maxSide) }
    public static func imageLabels(path: String, max: Int = 8) -> String {
        guard let sight = Sight.shared, let points = PlainPictures.points?(path) else { return "" }
        return sight.words(for: points).prefix(max).joined(separator: ", ")
    }
}

/// The words of an RTF file.
enum RichText {
    static func plain(_ d: Data) -> String? {
        guard d.starts(with: Data("{\\rtf".utf8)) else { return nil }
        let b = [UInt8](d)
        var out: [UInt8] = [], i = 0, skip = 0, depth = 0, after = 1, left = 0
        var afters: [Int] = []
        // Lists of fonts, colours and styles, and pictures, are not words of the text.
        let aside: Set<String> = ["fonttbl", "colortbl", "stylesheet", "info", "pict", "object", "header", "footer", "generator", "themedata", "colorschememapping", "listtable", "listoverridetable", "rsidtbl", "xmlnstbl", "datastore", "latentstyles", "fldinst"]
        func put(_ c: UInt8) { if skip == 0 { out.append(c) } }
        func letter(_ u: UInt32) { if skip == 0, let s = Unicode.Scalar(u) { out.append(contentsOf: String(Character(s)).utf8) } }
        while i < b.count {
            let c = b[i]
            if c == 0x7B { depth += 1; afters.append(after); if skip > 0 { skip += 1 }; i += 1; continue }
            if c == 0x7D { depth -= 1; after = afters.popLast() ?? 1; if skip > 0 { skip -= 1 }; i += 1; continue }
            if c == 0x0A || c == 0x0D { i += 1; continue }
            guard c == 0x5C, i + 1 < b.count else { if left > 0 { left -= 1 } else { put(c) }; i += 1; continue }
            let n = b[i + 1]
            if n == 0x27, i + 3 < b.count {                                     // \'e9
                if left > 0 { left -= 1 } else if let v = UInt32(String(decoding: b[(i + 2)...(i + 3)], as: UTF8.self), radix: 16) { letter(RichText.western(v)) }
                i += 4; continue
            }
            if n == 0x2A { if skip == 0 { skip = 1 }; i += 2; continue }       // \*: something old readers may leave out
            guard (n | 32) >= 97, (n | 32) <= 122 else { if n == 0x7E { put(0x20) } else if n == 0x5C || n == 0x7B || n == 0x7D { put(n) }; i += 2; continue }
            var j = i + 1
            while j < b.count, (b[j] | 32) >= 97, (b[j] | 32) <= 122 { j += 1 }
            let word = String(decoding: b[(i + 1)..<j], as: UTF8.self)
            var minus = false, number: Int?
            if j < b.count, b[j] == 0x2D { minus = true; j += 1 }
            while j < b.count, b[j] >= 48, b[j] <= 57 { number = min((number ?? 0) * 10 + Int(b[j] - 48), 1 << 30); j += 1 }
            if j < b.count, b[j] == 0x20 { j += 1 }
            i = j
            if minus { number = number.map { -$0 } }
            switch word {
            case "par", "line", "row", "sect", "page": put(0x0A)
            case "tab", "cell": put(0x09)
            case "uc": after = max(0, number ?? 1)
            case "u": letter(UInt32(truncatingIfNeeded: (number ?? 0) < 0 ? (number ?? 0) + 65536 : number ?? 0)); left = after
            case "emdash": letter(0x2014); case "endash": letter(0x2013); case "rquote": letter(0x2019); case "lquote": letter(0x2018); case "ldblquote": letter(0x201C); case "rdblquote": letter(0x201D); case "bullet": letter(0x2022)
            case "bin": i = min(b.count, i + max(0, number ?? 0))
            default: if skip == 0, aside.contains(word) { skip = 1 }
            }
        }
        return String(decoding: out, as: UTF8.self)
    }
    /// Letters 128 to 159 are not where Unicode has them.
    static func western(_ v: UInt32) -> UInt32 {
        let odd: [UInt32] = [0x20AC, 0x81, 0x201A, 0x192, 0x201E, 0x2026, 0x2020, 0x2021, 0x2C6, 0x2030, 0x160, 0x2039, 0x152, 0x8D, 0x17D, 0x8F, 0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x2DC, 0x2122, 0x161, 0x203A, 0x153, 0x9D, 0x17E, 0x178]
        return (128..<160).contains(v) ? odd[Int(v) - 128] : v
    }
}

/// What the header of a picture says, without the system's picture library.
enum PictureHeader {
    static func read(_ path: String) -> ImageKind.Header {
        var h = ImageKind.Header()
        guard let f = FileHandle(forReadingAtPath: path) else { return h }
        defer { try? f.close() }
        guard let d = try? f.read(upToCount: 256 << 10), d.count > 32 else { return h }
        let b = [UInt8](d)
        if b[0] == 0x89, b[1] == 0x50 { h.alpha = b[25] == 4 || b[25] == 6; return h }                                          // PNG
        if b[0...3].elementsEqual("RIFF".utf8), b[8...11].elementsEqual("WEBP".utf8) { h.alpha = b[12...15].elementsEqual("VP8X".utf8) && b[20] & 16 != 0; return h }
        guard b[0] == 0xFF, b[1] == 0xD8 else { return h }                                                                        // JPEG
        var i = 2
        while i + 10 < b.count, b[i] == 0xFF {
            let size = Int(b[i + 2]) << 8 | Int(b[i + 3])
            if b[i + 1] == 0xE1, b[(i + 4)...(i + 7)].elementsEqual("Exif".utf8) { exif(Array(b[min(b.count, i + 10)..<min(b.count, i + 2 + size)]), &h); break }
            if b[i + 1] == 0xDA || size < 2 { break }
            i += 2 + size
        }
        return h
    }
    private static func exif(_ t: [UInt8], _ h: inout ImageKind.Header) {
        guard t.count > 8 else { return }
        let little = t[0] == 0x49
        func two(_ i: Int) -> Int { guard i >= 0, i + 1 < t.count else { return 0 }; return little ? Int(t[i]) | Int(t[i + 1]) << 8 : Int(t[i]) << 8 | Int(t[i + 1]) }
        func four(_ i: Int) -> Int { little ? two(i) | two(i + 2) << 16 : two(i) << 16 | two(i + 2) }
        func look(_ at: Int, inside: Bool) {
            guard at > 0, at + 2 <= t.count else { return }
            for k in 0..<min(two(at), 200) {
                let e = at + 2 + k * 12, tag = two(e)
                if tag == 0x010F || tag == 0x0110 || tag == 0x829D || tag == 0x829A { h.camera = true }
                if tag == 0x8769, !inside { look(four(e + 8), inside: true) }
                if tag == 0x9003 { let p = four(e + 8); if p > 0, p + 4 <= t.count, let y = Int(String(decoding: t[p..<(p + 4)], as: UTF8.self)), (1990...2100).contains(y) { h.year = y } }
            }
        }
        look(four(4), inside: false)
    }
}
#endif
