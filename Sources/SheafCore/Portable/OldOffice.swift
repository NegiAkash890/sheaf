#if PORTABLE
import Foundation

/// The words in Word, Excel and PowerPoint files as they were before 2007 (.doc, .xls, .ppt). Such a file is a small disk of its own, with
/// streams for files. Every number in it is looked at before it is used: a damaged file gives nothing, or less, and never stops Sheaf.
enum OldOffice {
    static func read(_ url: URL, limit: Int = TextExtractor.maxFullChars) -> String? {
        guard let d = try? Data(contentsOf: url), let box = Box([UInt8](d)) else { return nil }
        let t = box.stream("WordDocument").map { word($0, box, limit) } ?? (box.stream("Workbook") ?? box.stream("Book")).map { sheets($0, limit) }
            ?? box.stream("PowerPoint Document").map { slides($0, limit) }
        return t.flatMap { $0 }.flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func two(_ b: [UInt8], _ i: Int) -> Int { i >= 0 && i + 1 < b.count ? Int(b[i]) | Int(b[i + 1]) << 8 : 0 }
    private static func four(_ b: [UInt8], _ i: Int) -> Int { i >= 0 && i + 3 < b.count ? two(b, i) | two(b, i + 2) << 16 : 0 }
    private static func real(_ b: [UInt8], _ i: Int) -> Double { Double(bitPattern: UInt64(four(b, i)) | UInt64(four(b, i + 4)) << 32) }
    /// Letters from one place up to another, two bytes each or one.
    private static func text(_ b: [UInt8], _ from: Int, _ to: Int, wide: Bool) -> String {
        let a = max(0, min(from, b.count)), z = max(a, min(to, b.count))
        if wide { return String(decoding: stride(from: a, to: z - 1, by: 2).map { UInt16(b[$0]) | UInt16(b[$0 + 1]) << 8 }, as: UTF16.self) }
        var s = String.UnicodeScalarView()
        for c in b[a..<z] { if let u = Unicode.Scalar(RichText.western(UInt32(c))) { s.append(u) } }
        return String(s)
    }

    /// The small disk: sectors, the chains they form, and the streams by name.
    private struct Box {
        private let b: [UInt8], size: Int, little: Int, cut: Int
        private var next: [Int] = [], nextLittle: [Int] = [], root: [UInt8] = []
        private var streams: [String: (start: Int, size: Int)] = [:]
        init?(_ b: [UInt8]) {
            guard b.count > 512, Array(b[0..<8]) == [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1] else { return nil }
            let big = two(b, 30), small = two(b, 32)
            guard big == 9 || big == 12, small == 6 else { return nil }
            self.b = b; size = 1 << big; little = 1 << small; cut = four(b, 56)
            var tables = (0..<109).map { four(b, 76 + 4 * $0) }, more = four(b, 68), seen = 0
            while more < 0xFFFF_FFFA, (more + 1) * size < b.count, seen < 4096 {
                let at = (more + 1) * size, n = size / 4 - 1
                tables += (0..<n).map { four(b, at + 4 * $0) }
                more = four(b, at + 4 * n); seen += 1
            }
            for t in tables where t < 0xFFFF_FFFA && (t + 1) * size < b.count { next += (0..<(size / 4)).map { four(b, (t + 1) * size + 4 * $0) } }
            let list = chain(four(b, 48)), short = chain(four(b, 60))
            nextLittle = (0..<(short.count / 4)).map { four(short, 4 * $0) }
            for i in 0..<(list.count / 128) {
                let at = i * 128, letters = max(0, min(64, two(list, at + 64)) - 2)
                switch list[at + 66] {
                case 5: root = chain(four(list, at + 116))
                case 2:
                    let n = OldOffice.text(list, at, at + letters, wide: true)
                    if streams[n] == nil { streams[n] = (four(list, at + 116), four(list, at + 120)) }
                default: break
                }
            }
        }
        private func chain(_ start: Int) -> [UInt8] {
            var out: [UInt8] = [], x = start, n = 0
            while x < next.count, n <= next.count, (x + 1) * size < b.count { out += b[((x + 1) * size)..<min(b.count, (x + 2) * size)]; x = next[x]; n += 1 }
            return out
        }
        func stream(_ name: String) -> [UInt8]? {
            guard let s = streams[name] else { return nil }
            if s.size >= cut { return Array(chain(s.start).prefix(s.size)) }
            var out: [UInt8] = [], x = s.start, n = 0
            while x < nextLittle.count, n <= nextLittle.count, x * little < root.count { out += root[(x * little)..<min(root.count, (x + 1) * little)]; x = nextLittle[x]; n += 1 }
            return Array(out.prefix(s.size))
        }
    }

    /// The main text of a letter. It lies in pieces, and a table says where each one is.
    private static func word(_ w: [UInt8], _ box: Box, _ limit: Int) -> String? {
        // Nothing from before Word 97, and nothing with a password.
        guard two(w, 0) == 0xA5EC, two(w, 2) >= 0xC1, two(w, 10) & 0x100 == 0, let t = box.stream(two(w, 10) & 0x200 != 0 ? "1Table" : "0Table") else { return nil }
        let from = four(w, 0x1A2), size = four(w, 0x1A6)
        guard size > 5, from + size <= t.count else { return nil }
        let c = Array(t[from..<(from + size)])
        var i = 0
        while i < c.count, c[i] == 1 { i += 3 + two(c, i + 1) }
        guard i + 5 < c.count, c[i] == 2 else { return nil }
        let n = (four(c, i + 1) - 4) / 12, p = i + 5
        guard n > 0, p + 4 * (n + 1) + 8 * n <= c.count else { return nil }
        var all = "", left = min(four(w, 0x4C), limit)
        for k in 0..<n where left > 0 {
            let many = min(four(c, p + 4 * k + 4) - four(c, p + 4 * k), left), at = four(c, p + 4 * (n + 1) + 8 * k + 2)
            guard many > 0 else { continue }
            left -= many
            if at >> 30 & 1 == 1 { let a = (at & 0x3FFF_FFFF) / 2; all += text(w, a, a + many, wide: false) } else { all += text(w, at, at + 2 * many, wide: true) }
        }
        // Between marks 19 and 20 stands what a field is made of ("HYPERLINK …"), and from there to 21 what it shows.
        var out = String.UnicodeScalarView(), fields: [Bool] = []
        for u in all.unicodeScalars {
            switch u.value {
            case 0x13: fields.append(true)
            case 0x14: if !fields.isEmpty { fields[fields.count - 1] = false }
            case 0x15: _ = fields.popLast()
            case _ where fields.contains(true): break
            case 11, 12, 13: out.append("\n")
            case 7, 9: out.append("\t")
            case 32...: out.append(u)
            default: break
            }
        }
        return String(out)
    }

    /// What is written on the slides, each text once. Patterns for slides ("Click to add a title") are left out.
    private static func slides(_ b: [UInt8], _ limit: Int) -> String? {
        var out: [String] = [], seen = Set<String>(), total = 0
        func walk(_ from: Int, _ to: Int, _ inside: Bool, _ depth: Int) {
            var a = from
            while a + 8 <= to, depth < 20, total < limit {
                let v = two(b, a), kind = two(b, a + 2), end = min(to, a + 8 + four(b, a + 4))
                if inside, kind == 4000 || kind == 4008 {
                    let s = text(b, a + 8, end, wide: kind == 4000).replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\u{0B}", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if s.contains(where: { $0.isLetter || $0.isNumber }), seen.insert(s).inserted { out.append(s); total += s.count }
                }
                if v & 15 == 15 { walk(a + 8, end, inside || kind == 1006 || kind == 1008 || (kind == 4080 && v >> 4 == 0), depth + 1) }
                a = max(end, a + 8)
            }
        }
        walk(0, b.count, false, 0)
        return out.joined(separator: "\n")
    }

    /// The rows of every sheet, cell by cell, under the name of the sheet.
    private static func sheets(_ b: [UInt8], _ limit: Int) -> String? {
        var records: [(kind: Int, from: Int, size: Int)] = [], i = 0
        while i + 4 <= b.count { let n = min(two(b, i + 2), b.count - i - 4); records.append((two(b, i), i + 4, n)); i += 4 + n }
        guard !records.contains(where: { $0.kind == 0x2F }) else { return nil }         // a password
        var words: [String] = [], names: [String] = []
        for (k, r) in records.enumerated() {
            if r.kind == 0x85, r.size > 8 { let n = Int(b[r.from + 6]), wide = b[r.from + 7] & 1 == 1; names.append(text(b, r.from + 8, min(r.from + r.size, r.from + 8 + (wide ? 2 * n : n)), wide: wide)) }
            if r.kind == 0xFC, words.isEmpty { words = shared(b, records[k...].prefix { $0.from == r.from || $0.kind == 0x3C }.map { ($0.from, $0.from + $0.size) }) }
        }
        var out = "", line: [String] = [], row = -1, sheet = -1
        func end() { if !line.isEmpty { out += line.joined(separator: "\t") + "\n"; line = [] } }
        func put(_ r: Int, _ s: String) { if r != row { end(); row = r }; line.append(s) }
        func number(_ x: Double) -> String { x.isFinite ? (x == x.rounded() && abs(x) < 1e15 ? String(Int64(x)) : String((x * 1e6).rounded() / 1e6)) : "" }
        func packed(_ v: Int) -> Double {
            let x = v & 2 != 0 ? Double(Int32(truncatingIfNeeded: v) >> 2) : Double(bitPattern: UInt64(v & 0xFFFF_FFFC) << 32)
            return v & 1 != 0 ? x / 100 : x
        }
        for r in records where out.utf8.count < limit {
            let d = r.from
            switch r.kind {
            case 0x809 where two(b, d + 2) == 0x10: end(); row = -1; sheet += 1; if sheet < names.count { out += names[sheet] + "\n" }
            case 0xFD where r.size >= 10: let s = four(b, d + 6); if s < words.count { put(two(b, d), words[s]) }
            case 0x204 where r.size > 9: let n = two(b, d + 6), wide = b[d + 8] & 1 == 1; put(two(b, d), text(b, d + 9, min(d + r.size, d + 9 + (wide ? 2 * n : n)), wide: wide))
            case 0x203 where r.size >= 14: put(two(b, d), number(real(b, d + 6)))
            case 0x27E where r.size >= 10: put(two(b, d), number(packed(four(b, d + 6))))
            case 0xBD where r.size >= 12: for k in 0..<((r.size - 6) / 6) { put(two(b, d), number(packed(four(b, d + 6 + 6 * k)))) }
            default: break
            }
        }
        end()
        return out
    }
    /// The words all cells share. They run on from one record into the next, and a word that is cut there says anew how wide its letters are.
    private static func shared(_ b: [UInt8], _ parts: [(from: Int, to: Int)]) -> [String] {
        guard let first = parts.first, first.to - first.from >= 8 else { return [] }
        let count = min(four(b, first.from + 4), 2_000_000)
        var out: [String] = [], k = 0, at = first.from + 8
        func here() -> Bool {
            while k < parts.count, at >= parts[k].to { let over = at - parts[k].to; k += 1; if k < parts.count { at = parts[k].from + over } }
            return k < parts.count
        }
        while out.count < count, here(), at + 3 <= parts[k].to {
            var left = two(b, at), rich = 0, extra = 0, s = ""
            let marks = b[at + 2]; var wide = marks & 1 == 1
            at += 3
            if marks & 8 != 0 { rich = two(b, at); at += 2 }
            if marks & 4 != 0 { extra = four(b, at); at += 4 }
            while left > 0, k < parts.count {
                if at >= parts[k].to {
                    k += 1
                    guard k < parts.count, parts[k].from < parts[k].to else { break }
                    wide = b[parts[k].from] & 1 == 1; at = parts[k].from + 1
                }
                let n = min(left, (parts[k].to - at) / (wide ? 2 : 1))
                guard n > 0 else { at = parts[k].to; continue }
                s += text(b, at, at + n * (wide ? 2 : 1), wide: wide)
                at += n * (wide ? 2 : 1); left -= n
            }
            out.append(s); at += rich * 4 + extra
        }
        return out
    }
}
#endif
