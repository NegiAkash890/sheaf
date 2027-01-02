import Foundation
#if !PORTABLE
import Compression
#endif

/// Reads the words in Word, PowerPoint and Excel files. These are zip files with XML inside, so nothing of macOS is needed and several
/// can be read at once, where its own document reader works on one at a time and knows Word only.
enum OfficeReader {
    /// The words of a Word file, one line for each paragraph. Nil when it is not one, or is locked with a password.
    static func word(_ url: URL) -> String? {
        guard let zip = Zip(url: url), let xml = zip.read("word/document.xml") else { return nil }
        return text(in: xml, run: "w:t", breaks: ["/w:p", "w:br", "w:cr"])
    }

    /// The words of an OpenDocument text (LibreOffice).
    static func openText(_ url: URL) -> String? {
        guard let zip = Zip(url: url), let xml = zip.read("content.xml") else { return nil }
        return TextExtractor.stripTags(String(decoding: xml, as: UTF8.self).replacingOccurrences(of: "</text:p>", with: "\n").replacingOccurrences(of: "</text:h>", with: "\n"))
    }

    /// The words on each slide, in the order of the files, which is the order they were made in and nearly always the order shown.
    static func slides(_ url: URL) -> [String]? {
        guard let zip = Zip(url: url) else { return nil }
        let names = zip.names.compactMap { n -> (Int, String)? in
            guard n.hasPrefix("ppt/slides/slide"), n.hasSuffix(".xml"), let i = Int(n.dropFirst(16).dropLast(4)) else { return nil }
            return (i, n)
        }.sorted { $0.0 < $1.0 }
        guard !names.isEmpty else { return nil }
        var total = 0
        return names.prefix(TextExtractor.maxPages).map { _, n in
            guard total < TextExtractor.maxFullChars, let xml = zip.read(n) else { return "" }
            let s = text(in: xml, run: "a:t", breaks: ["/a:p", "a:br"])
            total += s.utf8.count
            return s
        }
    }

    /// The names of the sheets and every piece of text in the cells. Numbers alone say little about what a table is.
    static func sheets(_ url: URL) -> String? {
        guard let zip = Zip(url: url), let book = zip.read("xl/workbook.xml") else { return nil }
        var lines = attributes(in: book, tag: "sheet", name: "name")
        if let shared = zip.read("xl/sharedStrings.xml") { lines.append(text(in: shared, run: "t", breaks: ["/si"], skip: "rPh")) }
        else if let first = zip.read("xl/worksheets/sheet1.xml") { lines.append(text(in: first, run: "t", breaks: ["/is"])) }
        return lines.joined(separator: "\n")
    }

    // MARK: XML

    /// The text inside every `run` element, with a new line at each of `breaks`. Copies kept for old versions of Office are left out.
    static func text(in xml: Data, run: String, breaks: Set<String>, skip: String = "mc:Fallback") -> String {
        var out: [UInt8] = []
        out.reserveCapacity(xml.count / 8)
        let run = Array(run.utf8), ends = breaks.map { Array($0.utf8) }, tab = Array("\(String(decoding: run, as: UTF8.self))ab/".utf8), skip = Array(skip.utf8)
        xml.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
            let n = b.count
            var i = 0, inside = false, skipping = 0
            /// The name of the tag that begins at `at` is `name`.
            func named(_ name: [UInt8], _ at: Int) -> Bool {
                guard at + name.count < n else { return false }
                for k in 0..<name.count where b[at + k] != name[k] { return false }
                let c = b[at + name.count]
                return c == 0x3E || c == 0x20 || c == 0x2F || c == 0x0A || c == 0x0D || c == 0x09
            }
            while i < n {
                if b[i] != 0x3C {                                               // <
                    guard inside, skipping == 0 else { i += 1; continue }
                    if b[i] == 0x26 { i = entity(b, i, &out) } else { out.append(b[i]); i += 1 }
                    continue
                }
                var close = i + 1
                while close < n, b[close] != 0x3E { close += 1 }
                if close >= n { break }                                         // cut short in the middle of a tag
                let at = i + 1, closing = at < n && b[at] == 0x2F, empty = close > at && close < n && b[close - 1] == 0x2F
                if named(skip, closing ? at + 1 : at) { skipping = max(0, skipping + (closing ? -1 : empty ? 0 : 1)) }
                else if skipping == 0 {
                    if named(run, closing ? at + 1 : at) { inside = !closing && !empty }
                    else if ends.contains(where: { named($0, at) }) { out.append(0x0A) }
                    else if close - at == tab.count, tab.indices.allSatisfy({ b[at + $0] == tab[$0] }) { out.append(0x09) }      // <w:tab/>
                }
                i = close + 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// The value of one attribute of every element with this name.
    static func attributes(in xml: Data, tag: String, name: String) -> [String] {
        let s = String(decoding: xml.prefix(1 << 20), as: UTF8.self)
        guard let re = try? NSRegularExpression(pattern: "<\(tag)\\b[^>]*?\\b\(name)=\"([^\"]*)\"") else { return [] }
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { m in
            Range(m.range(at: 1), in: s).map { r in
                var out: [UInt8] = []
                Array(s[r].utf8).withUnsafeBytes { b in var i = 0; while i < b.count { if b[i] == 0x26 { i = entity(b, i, &out) } else { out.append(b[i]); i += 1 } } }
                return String(decoding: out, as: UTF8.self)
            }
        }
    }

    /// Adds the letter that "&amp;" or "&#8217;" stands for, and says where the text goes on.
    private static func entity(_ b: UnsafeRawBufferPointer, _ i: Int, _ out: inout [UInt8]) -> Int {
        var j = i + 1
        while j < b.count, j - i < 12, b[j] != 0x3B { j += 1 }
        guard j < b.count, b[j] == 0x3B else { out.append(0x26); return i + 1 }
        let name = String(decoding: b[(i + 1)..<j], as: UTF8.self)
        switch name {
        case "amp": out.append(0x26)
        case "lt": out.append(0x3C)
        case "gt": out.append(0x3E)
        case "quot": out.append(0x22)
        case "apos": out.append(0x27)
        default:
            let code = name.hasPrefix("#x") || name.hasPrefix("#X") ? UInt32(name.dropFirst(2), radix: 16) : name.hasPrefix("#") ? UInt32(name.dropFirst()) : nil
            guard let code, let u = Unicode.Scalar(code) else { out.append(0x26); return i + 1 }
            out.append(contentsOf: String(Character(u)).utf8)
        }
        return j + 1
    }
}

/// Just enough of a zip file to take single files out of it. Read-only, and never writes anything to the disk.
struct Zip {
    private struct Entry { let method: Int, packed: Int, size: Int, at: Int }
    private let data: Data
    private var entries: [String: Entry] = [:]
    var names: [String] { Array(entries.keys) }
    /// A file inside that unpacks to more than this is not text anyone wrote.
    static let maxSize = 80 * 1024 * 1024

    init?(url: URL) {
        guard let d = try? Data(contentsOf: url, options: .mappedIfSafe), d.count > 22 else { return nil }
        self.init(data: d)
    }

    init?(data d: Data) {
        data = d
        let ok = d.withUnsafeBytes { (b: UnsafeRawBufferPointer) -> Bool in
            func u16(_ i: Int) -> Int { Int(b.loadUnaligned(fromByteOffset: i, as: UInt16.self).littleEndian) }
            func u32(_ i: Int) -> Int { Int(b.loadUnaligned(fromByteOffset: i, as: UInt32.self).littleEndian) }
            // The list of what is inside is at the end, before a comment of any length.
            var end = b.count - 22
            let stop = max(0, end - 65_536)
            while end >= stop, u32(end) != 0x06054b50 { end -= 1 }
            guard end >= stop, u32(end) == 0x06054b50 else { return false }
            var at = u32(end + 16)
            for _ in 0..<u16(end + 10) {
                guard at + 46 <= b.count, u32(at) == 0x02014b50 else { break }
                let n = u16(at + 28)
                guard at + 46 + n <= b.count else { break }
                let name = String(decoding: b[(at + 46)..<(at + 46 + n)], as: UTF8.self)
                // One that is locked cannot be read.
                if u16(at + 8) & 1 == 0 { entries[name] = Entry(method: u16(at + 10), packed: u32(at + 20), size: u32(at + 24), at: u32(at + 42)) }
                at += 46 + n + u16(at + 30) + u16(at + 32)
            }
            return !entries.isEmpty
        }
        guard ok else { return nil }
    }

    func read(_ name: String) -> Data? {
        guard let e = entries[name], e.size > 0, e.size <= Zip.maxSize else { return nil }
        return data.withUnsafeBytes { (b: UnsafeRawBufferPointer) -> Data? in
            guard e.at + 30 <= b.count, b.loadUnaligned(fromByteOffset: e.at, as: UInt32.self).littleEndian == 0x04034b50 else { return nil }
            let from = e.at + 30 + Int(b.loadUnaligned(fromByteOffset: e.at + 26, as: UInt16.self).littleEndian) + Int(b.loadUnaligned(fromByteOffset: e.at + 28, as: UInt16.self).littleEndian)
            guard from + e.packed <= b.count, let p = b.baseAddress else { return nil }
            if e.method == 0 { return Data(bytes: p + from, count: min(e.packed, e.size)) }
            guard e.method == 8, e.packed > 0 else { return nil }
            #if PORTABLE
            return Inflate.raw((p + from).assumingMemoryBound(to: UInt8.self), e.packed, size: e.size)
            #else
            var out = Data(count: e.size)
            let got = out.withUnsafeMutableBytes { o in
                compression_decode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, e.size, (p + from).assumingMemoryBound(to: UInt8.self), e.packed, nil, COMPRESSION_ZLIB)
            }
            return got == e.size ? out : nil
            #endif
        }
    }
}
