import Foundation

public struct ExtractedText {
    public var text: String
    public var method: String   // "text" | "pdf" | "document" | "ocr" | "metadata"
    /// The whole readable text for exact-word search: one entry per PDF page, one entry for other files.
    /// `text` (what is embedded) is only the opening part of this.
    public var pages: [String]
    public init(text: String, method: String, pages: [String] = []) { self.text = text; self.method = method; self.pages = pages }
}

/// How a file is read.
enum FileForm { case pdf, word, slides, sheets, rich, html, text, image, other }

/// Reads file content for understanding. Read-only: files are opened, never written.
/// The reader is chosen by what the file *is* (its uniform type), which only decides
/// how to read it; it plays no part in how files are organised.
public enum TextExtractor {
    public static let maxChars = 24_000
    public static let maxBytes: Int64 = 40 * 1024 * 1024
    /// How much text is kept for finding exact words (whole documents, not only the opening).
    public static let maxFullChars = 1_000_000
    static let maxPages = 300

    public static func extract(path: String, uti: String?, size: Int64) -> ExtractedText {
        let url = URL(fileURLWithPath: path)
        var text: String?
        var pages: [String]?
        var method = "metadata"
        if size <= maxBytes {
            switch FileForm.of(path: path, uti: uti) {
            case .pdf: pages = Stage.time("pdf") { pdf(url) }; text = pages?.joined(separator: "\n"); method = "pdf"
            case .word: text = Stage.time("word") { OfficeReader.word(url) }; method = "document"
            case .slides: pages = Stage.time("slides") { OfficeReader.slides(url) }; text = pages?.joined(separator: "\n"); method = "document"
            case .sheets: text = Stage.time("sheets") { OfficeReader.sheets(url) }; method = "document"
            case .rich: text = Stage.time("rtf and old Word") { attributed(url) }; method = "document"
            case .html: text = Stage.time("html") { plain(url, limit: maxFullChars).map(stripTags) }; method = "text"
            case .text: text = plain(url, limit: maxFullChars); method = "text"
            case .image: text = Stage.time("words in a picture") { ocr(url) }; method = "ocr"
            // Unknown type that is nevertheless valid UTF-8 text.
            case .other: if let t = plain(url, strictUTF8: true, limit: maxFullChars) { text = t; method = "text" }
            }
        }
        let cleaned = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.count < 20 {
            return ExtractedText(text: "", method: "metadata")
        }
        let whole = pages?.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? [String(cleaned.prefix(maxFullChars))]
        return ExtractedText(text: String(cleaned.prefix(maxChars)), method: method, pages: whole)
    }

    /// Whether a PDF's text layer is too thin to be the document itself: under 40 characters in all, or no page among the
    /// first four with more than a line or two while the whole averages less than that.
    static func mostlyScanned(_ pages: [String]) -> Bool {
        let counts = pages.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).count }
        let total = counts.reduce(0, +)
        if total < 40 { return true }
        return total < 80 * counts.count && (counts.prefix(4).max() ?? 0) < 150
    }

    static func plain(_ url: URL, strictUTF8: Bool = false, limit: Int = maxChars * 4) -> String? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        guard let data = try? fh.read(upToCount: limit) else { return nil }
        // "Unicode" in Notepad, and what PowerShell writes: two bytes a letter, with a mark in front that says in which order.
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]), data.count % 2 == 0 || data.count == limit {
            let t = String(data: data.dropFirst(2).prefix((data.count - 2) / 2 * 2), encoding: data.first == 0xFF ? .utf16LittleEndian : .utf16BigEndian)
            return t.flatMap { $0.contains("\0") ? nil : $0 }
        }
        if data.contains(0) { return nil }   // binary
        if let s = String(data: data, encoding: .utf8) { return s }
        if strictUTF8 { return nil }
        // A multi-byte character may have been cut at the read boundary.
        for drop in 1...3 where data.count > drop {
            if let s = String(data: data.dropLast(drop), encoding: .utf8) { return s }
        }
        return String(data: data, encoding: .isoLatin1)
    }

    /// The words of a page. Goes through it once: an expression that looks for the end of a tag looked again from every "<", and a page
    /// of nothing but those held up everything.
    static func stripTags(_ html: String) -> String {
        var out: [UInt8] = []
        var html = html
        html.withUTF8 { b in
            let n = b.count
            out.reserveCapacity(n / 2)
            var i = 0, lastClose = n - 1, endless = (script: false, style: false)
            while lastClose >= 0, b[lastClose] != 0x3E { lastClose -= 1 }          // after the last ">" no tag ends
            func small(_ c: UInt8) -> UInt8 { c >= 65 && c <= 90 ? c + 32 : c }
            func says(_ w: StaticString, _ at: Int) -> Bool {
                guard at + w.utf8CodeUnitCount <= n else { return false }
                for k in 0..<w.utf8CodeUnitCount where small(b[at + k]) != w.utf8Start[k] { return false }
                return true
            }
            func space() { if out.last != 0x20 { out.append(0x20) } }
            while i < n {
                let c = b[i]
                if c == 0x3C, i < lastClose, i + 1 < n, b[i + 1] != 0x3E {
                    let script = says("<script", i), style = says("<style", i)
                    var end = i + 1
                    while end < n, b[end] != 0x3E { end += 1 }
                    i = end + 1
                    if (script && !endless.script) || (style && !endless.style) {
                        // Up to its end tag; without one it is an ordinary tag.
                        var k = i
                        while k < n, !(b[k] == 0x3C && (script ? says("</script>", k) : says("</style>", k))) { k += 1 }
                        if k < n { i = k + (script ? 9 : 8) } else if script { endless.script = true } else { endless.style = true }
                    }
                    space()
                    continue
                }
                if c == 0x26, says("&nbsp;", i) { space(); i += 6; continue }
                if c == 0x26, says("&amp;", i) { out.append(0x26); i += 5; continue }
                if c == 0x20 || c == 0x09 { space() } else { out.append(c) }
                i += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    public static func isImage(path: String, uti: String?) -> Bool { FileForm.of(path: path, uti: uti) == .image }
}

public enum Chunker {
    /// Splits text into passages of roughly `target` characters on paragraph and
    /// sentence boundaries. When a document yields more than `maxChunks`, passages
    /// are sampled evenly so the whole document is represented.
    public static func chunk(_ text: String, target: Int = 500, maxChunks: Int = 16) -> [String] {
        var pieces: [String] = []
        var cur = ""
        func flush() { let t = cur.trimmingCharacters(in: .whitespacesAndNewlines); if !t.isEmpty { pieces.append(t) }; cur = "" }
        for para in text.components(separatedBy: "\n") {
            let p = para.trimmingCharacters(in: .whitespaces)
            if p.isEmpty { if cur.count > target / 2 { flush() }; continue }
            if p.count > target {
                flush()
                var rest = Substring(p)
                while rest.count > target {
                    let window = rest.prefix(target)
                    let cut = window.lastIndex(where: { ".!?;".contains($0) }).map { window.index(after: $0) }
                        ?? window.lastIndex(of: " ") ?? window.endIndex
                    let safeCut = cut == rest.startIndex ? window.endIndex : cut
                    pieces.append(String(rest[..<safeCut]).trimmingCharacters(in: .whitespaces))
                    rest = rest[safeCut...]
                }
                cur = String(rest)
                continue
            }
            if cur.count + p.count + 1 > target { flush() }
            cur += (cur.isEmpty ? "" : "\n") + p
        }
        flush()
        guard pieces.count > maxChunks else { return pieces }
        guard maxChunks > 1 else { return [pieces[0]] }
        return (0..<maxChunks).map { pieces[$0 * (pieces.count - 1) / (maxChunks - 1)] }
    }
}
