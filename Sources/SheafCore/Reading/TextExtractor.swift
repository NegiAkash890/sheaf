import Foundation
import PDFKit
import AppKit
import Vision
import CoreML
import UniformTypeIdentifiers

public struct ExtractedText {
    public var text: String
    public var method: String   // "text" | "pdf" | "document" | "ocr" | "metadata"
    /// The whole readable text for exact-word search: one entry per PDF page, one entry for other files.
    /// `text` (what is embedded) is only the opening part of this.
    public var pages: [String]
    public init(text: String, method: String, pages: [String] = []) { self.text = text; self.method = method; self.pages = pages }
}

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
        let type = uti.flatMap { UTType($0) } ?? UTType(filenameExtension: url.pathExtension) ?? .data
        var text: String?
        var pages: [String]?
        var method = "metadata"
        if size <= maxBytes {
            // Without Launch Services a PDF can have only a dynamic type. PDFKit
            // still validates the document before reading its pages.
            if type.conforms(to: .pdf) || ((type.isDynamic || type == .data) && url.pathExtension.lowercased() == "pdf") {
                pages = Stage.time("pdf") { pdf(url) }; text = pages?.joined(separator: "\n"); method = "pdf"
            } else if type.identifier == "org.openxmlformats.wordprocessingml.document" {
                text = Stage.time("word") { OfficeReader.word(url) }; method = "document"
            } else if type.identifier == "org.openxmlformats.presentationml.presentation" {
                pages = Stage.time("slides") { OfficeReader.slides(url) }; text = pages?.joined(separator: "\n"); method = "document"
            } else if type.identifier == "org.openxmlformats.spreadsheetml.sheet" {
                text = Stage.time("sheets") { OfficeReader.sheets(url) }; method = "document"
            } else if type.conforms(to: .rtf) || type.conforms(to: .rtfd)
                        || type.identifier == "com.microsoft.word.doc"
                        || type.identifier == "org.oasis-open.opendocument.text" {
                text = Stage.time("rtf and old Word") { attributed(url) }; method = "document"
            } else if type.conforms(to: .html) {
                text = Stage.time("html") { plain(url, limit: maxFullChars).map(stripTags) }; method = "text"
            } else if type.conforms(to: .text) || type.conforms(to: .json) || type.conforms(to: .xml)
                        || type.conforms(to: .yaml) || type.conforms(to: .propertyList) {
                text = plain(url, limit: maxFullChars); method = "text"
            } else if type.conforms(to: .image) {
                text = Stage.time("words in a picture") { ocr(url) }; method = "ocr"
            } else if let t = plain(url, strictUTF8: true, limit: maxFullChars) {
                // Unknown type that is nevertheless valid UTF-8 text.
                text = t; method = "text"
            }
        }
        let cleaned = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.count < 20 {
            return ExtractedText(text: "", method: "metadata")
        }
        let whole = pages?.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? [String(cleaned.prefix(maxFullChars))]
        return ExtractedText(text: String(cleaned.prefix(maxChars)), method: method, pages: whole)
    }

    /// Text of each page, in order (page 1 first). Pages without text stay as empty entries so numbering holds.
    static func pdf(_ url: URL) -> [String]? {
        guard let doc = PDFDocument(url: url) else { return nil }
        var out: [String] = []
        var total = 0
        for i in 0..<min(doc.pageCount, maxPages) {
            let s = doc.page(at: i)?.string ?? ""
            out.append(s); total += s.count
            if total > maxFullChars { break }
        }
        // Little or no text layer: a scan or a photo saved as PDF, perhaps with a stamp or a page number typed on it.
        // Render the first pages and read them.
        guard mostlyScanned(out) else { return out }
        var scanned: [String] = []
        for i in 0..<min(doc.pageCount, 4) {
            let typed = i < out.count ? out[i] : ""
            guard typed.count < 150, let page = doc.page(at: i) else { scanned.append(typed); continue }
            let box = page.bounds(for: .mediaBox)
            let scale = 1700 / max(box.width, box.height, 1)
            let image = page.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale), for: .mediaBox)
            if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil), let t = recognise(cg), t.count > typed.count { scanned.append(t) } else { scanned.append(typed) }
        }
        return scanned.joined().isEmpty ? out : scanned + out.dropFirst(scanned.count)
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
        if data.contains(0) { return nil }   // binary
        if let s = String(data: data, encoding: .utf8) { return s }
        if strictUTF8 { return nil }
        // A multi-byte character may have been cut at the read boundary.
        for drop in 1...3 where data.count > drop {
            if let s = String(data: data.dropLast(drop), encoding: .utf8) { return s }
        }
        return String(data: data, encoding: .isoLatin1)
    }

    /// One at a time: macOS does not promise that its document readers can work side by side.
    private static let documents = NSLock()
    static func attributed(_ url: URL) -> String? {
        documents.lock(); defer { documents.unlock() }
        return (try? NSAttributedString(url: url, options: [:], documentAttributes: nil))?.string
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

    /// True for anything macOS considers an image.
    public static func isImage(path: String, uti: String?) -> Bool {
        (uti.flatMap { UTType($0) } ?? UTType(filenameExtension: (path as NSString).pathExtension) ?? .data).conforms(to: .image)
    }

    /// A small JPEG copy of an image, held in memory only, for the vision model to look at.
    public static func smallJPEG(path: String, maxSide: Int = 448) -> Data? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxSide,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return NSBitmapImageRep(cgImage: img).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
    }

    /// What a photo shows, as Apple's on-device image classifier names it ("beach", "cake", "dog").
    /// Takes a fraction of a second and needs no model download.
    public static func imageLabels(path: String, max: Int = 8) -> String {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return "" }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 512,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return "" }
        let req = VNClassifyImageRequest()
        // Runs on the CPU (about 0.1 s a photo). The default GPU / Neural Engine path failed to load
        // its model on the development Mac (macOS 26, "Building espresso plan"), returning nothing.
        if let stages = try? req.supportedComputeStageDevices {
            for (stage, devices) in stages {
                if let cpu = devices.first(where: { if case .cpu = $0 { return true } else { return false } }) { req.setComputeDevice(cpu, for: stage) }
            }
        }
        do { try VNImageRequestHandler(cgImage: img, options: [:]).perform([req]) } catch { return "" }
        return (req.results ?? []).filter { $0.confidence >= 0.15 }.sorted { $0.confidence > $1.confidence }.prefix(max)
            .map { $0.identifier.replacingOccurrences(of: "_", with: " ") }.joined(separator: ", ")
    }

    static func ocr(_ url: URL) -> String? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 1800,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return recognise(img)
    }

    /// On-device text recognition for one image.
    static func recognise(_ img: CGImage) -> String? {
        // The fast recogniser takes well under a second per image. The "accurate" one was
        // measured failing after a 30-second stall on the development Mac (macOS 26.4), which
        // made every image cost half a minute and yield nothing, so it is not used.
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .fast
        req.usesLanguageCorrection = false
        do { try VNImageRequestHandler(cgImage: img, options: [:]).perform([req]) } catch { return nil }
        return (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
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
