import Foundation

/// The kinds of thread the Canvas draws between files.
public enum LinkKind: String, CaseIterable, Sendable {
    case amount, name, date, topic
    /// Threads drawn for checks: two files agree, disagree, or one points at something not there.
    case agrees, differs, missing
    /// The kinds a person can show as extra layers.
    public static let layers: [LinkKind] = [.amount, .name, .date, .topic]
    public var title: String {
        switch self {
        case .agrees: return "Agrees"
        case .differs: return "Differs"
        case .missing: return "Not found"
        case .amount: return "Same amount"
        case .name: return "Same name"
        case .date: return "Same date"
        case .topic: return "Similar passage"
        }
    }
}

/// Where in a file a link starts: one line of text, with the matched words marked.
public struct Passage: Hashable, Sendable {
    public var fileID: Int64
    /// The page number, or 0 when the file has no pages.
    public var page: Int
    public var line: String
    /// The matched words inside `line`, as UTF-16 offsets (empty when nothing in particular is marked).
    public var start: Int
    public var length: Int
    public var key: String { "\(fileID)|\(page)|\(line)" }
    public init(fileID: Int64, page: Int, line: String, start: Int, length: Int) {
        self.fileID = fileID; self.page = page; self.line = line; self.start = start; self.length = length
    }
}

/// A thread between two passages in two different files.
public struct PassageLink: Identifiable, Hashable, Sendable {
    public var kind: LinkKind
    /// The value both passages share, normalised ("INR:42000", "2023-03", "priya nair").
    public var key: String
    /// The value as it reads in the first file.
    public var label: String
    public var a: Passage
    public var b: Passage
    /// True when the same value is written in both; false for passages that only mean the same thing.
    public var exact: Bool
    /// How many of the files on the canvas contain this value.
    public var fileCount: Int
    public var id: String { "\(kind.rawValue):\(key):\(min(a.fileID, b.fileID))-\(max(a.fileID, b.fileID))" }

    /// A plain sentence on why the two files are joined.
    public var why: String {
        switch kind {
        case .amount: return "Both files state the same figure, \(label). Sheaf matched the exact value, not just similar words."
        case .name: return "Both files mention \(label)."
        case .date: return exact ? "Both files refer to the same date, \(label)." : "Both files refer to the same month, \(label)."
        case .topic: return "These two passages are about the same thing, though they are worded differently."
        case .agrees: return "Both files give the same figure, \(label)."
        case .differs: return "These two passages give different figures for the same thing."
        case .missing: return "One file implies a record that this collection doesn't have."
        }
    }
}

/// Finds the places where files on the canvas refer to the same thing. Reads only text already saved
/// by indexing: nothing is sent anywhere and nothing on disk changes.
public enum PassageLinker {
    /// One readable line of a file, with its page.
    struct Line { var page: Int; var text: String }

    /// One value found in a line.
    public struct Mention: Equatable, Sendable {
        public var key: String
        /// Finer key: two mentions with the same `exactKey` are an exact match ("2023-03-04" vs "2023-03").
        public var exactKey: String
        public var label: String
        public var range: NSRange
    }

    // MARK: Values

    static let currencyCodes: [String: String] = [
        "₹": "INR", "rs": "INR", "rs.": "INR", "inr": "INR", "rupees": "INR",
        "$": "USD", "usd": "USD", "us$": "USD", "dollars": "USD",
        "€": "EUR", "eur": "EUR", "euros": "EUR",
        "£": "GBP", "gbp": "GBP", "pounds": "GBP",
    ]
    static let before = try! NSRegularExpression(
        pattern: #"(₹|Rs\.?|INR|US\$|\$|USD|€|EUR|£|GBP)\s?(\d{1,3}(?:[,  ]\d{2,3})+|\d+)(?:\.(\d{1,2}))?(?!\d)"#,
        options: [.caseInsensitive])
    static let after = try! NSRegularExpression(
        pattern: #"(?<![\d.,])(\d{1,3}(?:,\d{2,3})+|\d+)(?:\.(\d{1,2}))?\s?(INR|USD|EUR|GBP|rupees|dollars|euros|pounds)\b"#,
        options: [.caseInsensitive])

    /// Sums of money: "₹42,000", "Rs. 42000.00", "USD 1,250", "1,250 dollars". Bare numbers are left out:
    /// without a currency, a number could be anything. Very small sums say little and are left out too.
    public static func amounts(in text: String) -> [Mention] {
        let ns = text as NSString
        var out: [Mention] = []
        func add(_ cur: String, _ whole: String, _ cents: String?, _ r: NSRange) {
            guard let code = currencyCodes[cur.lowercased()] else { return }
            let digits = whole.filter(\.isNumber)
            guard let value = Int(digits), value >= 100 else { return }
            let c = cents.flatMap { Int($0) } ?? 0
            let key = c == 0 ? "\(code):\(value)" : "\(code):\(value).\(String(format: "%02d", c))"
            guard !out.contains(where: { NSIntersectionRange($0.range, r).length > 0 }) else { return }
            out.append(Mention(key: key, exactKey: key, label: ns.substring(with: r).trimmingCharacters(in: .whitespaces), range: r))
        }
        for m in before.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            add(ns.substring(with: m.range(at: 1)), ns.substring(with: m.range(at: 2)),
                m.range(at: 3).location == NSNotFound ? nil : ns.substring(with: m.range(at: 3)), m.range)
        }
        for m in after.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            add(ns.substring(with: m.range(at: 3)), ns.substring(with: m.range(at: 1)),
                m.range(at: 2).location == NSNotFound ? nil : ns.substring(with: m.range(at: 2)), m.range)
        }
        return out.sorted { $0.range.location < $1.range.location }
    }

    static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    static let monthPattern = #"(Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|June?|July?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)"#
    static let dayFirst = try! NSRegularExpression(
        pattern: #"\b(?:(\d{1,2})(?:st|nd|rd|th)?\s+)?"# + monthPattern + #"\.?,?\s+(\d{4})\b"#, options: [.caseInsensitive])
    static let monthFirst = try! NSRegularExpression(
        pattern: #"\b"# + monthPattern + #"\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+(\d{4})\b"#, options: [.caseInsensitive])
    static let iso = try! NSRegularExpression(pattern: #"\b(\d{4})-(\d{2})-(\d{2})\b"#)

    /// Dates with a month and a year: "4 March 2023", "March 4, 2023", "Mar 2023", "2023-03-04".
    /// Linked by month; the day, when both have one, decides whether the match is exact.
    /// Purely numeric dates ("04/03/2023") are left out, as the day and month order is unknown.
    public static func dates(in text: String) -> [Mention] {
        let ns = text as NSString
        let all = NSRange(location: 0, length: ns.length)
        var out: [Mention] = []
        func add(year: String, month: Int, day: Int?, _ r: NSRange) {
            guard let y = Int(year), (1950...2100).contains(y), (1...12).contains(month) else { return }
            if let d = day, !(1...31).contains(d) { return }
            guard !out.contains(where: { NSIntersectionRange($0.range, r).length > 0 }) else { return }
            let key = String(format: "%04d-%02d", y, month)
            let exact = day.map { key + String(format: "-%02d", $0) } ?? key
            out.append(Mention(key: key, exactKey: exact, label: ns.substring(with: r), range: r))
        }
        func month(_ s: String) -> Int { (months.firstIndex(of: String(s.lowercased().prefix(3))) ?? -1) + 1 }
        for m in monthFirst.matches(in: text, range: all) {
            add(year: ns.substring(with: m.range(at: 3)), month: month(ns.substring(with: m.range(at: 1))),
                day: Int(ns.substring(with: m.range(at: 2))), m.range)
        }
        for m in dayFirst.matches(in: text, range: all) {
            let day = m.range(at: 1).location == NSNotFound ? nil : Int(ns.substring(with: m.range(at: 1)))
            add(year: ns.substring(with: m.range(at: 3)), month: month(ns.substring(with: m.range(at: 2))), day: day, m.range)
        }
        for m in iso.matches(in: text, range: all) {
            add(year: ns.substring(with: m.range(at: 1)), month: Int(ns.substring(with: m.range(at: 2))) ?? 0,
                day: Int(ns.substring(with: m.range(at: 3))), m.range)
        }
        return out.sorted { $0.range.location < $1.range.location }
    }

    /// Whole-word, case-insensitive places a name appears in a line.
    public static func find(name: String, in text: String) -> NSRange? { wholeWord(name).flatMap { find($0, in: text) } }

    /// The pattern that finds a name. Made once when many lines are looked through for the same name.
    static func wholeWord(_ name: String) -> NSRegularExpression? {
        let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: name) + "(?![\\p{L}\\p{N}])"
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }
    static func find(_ re: NSRegularExpression, in text: String) -> NSRange? {
        re.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length))?.range
    }

    // MARK: Lines

    /// The sentences of a text one after the other, each with the space behind it.
    static func eachSentence(_ t: String, _ use: (String, inout Bool) -> Void) {
        #if PORTABLE
        for s in plainSentences(t) { var stop = false; use(s, &stop); if stop { return } }
        #else
        // It is over when this returns, which the call itself does not promise.
        withoutActuallyEscaping(use) { use in
            t.enumerateSubstrings(in: t.startIndex..., options: .bySentences) { s, _, _, stop in if let s { use(s, &stop) } }
        }
        #endif
    }
    /// The same by a few rules, where the system does not know sentences: one ends at . ! ? or … before a space, unless the word is a
    /// single letter or a usual short form, or goes on in small letters.
    static func plainSentences(_ t: String) -> [String] {
        let short: Set<String> = ["mr", "mrs", "ms", "dr", "st", "no", "rs", "vs", "etc", "prof", "inc", "ltd", "pvt", "co", "jr", "sr", "approx", "dept", "e.g", "i.e"]
        let c = Array(t)
        var out: [String] = [], from = 0, i = 0
        while i < c.count {
            guard ".!?…।。！？".contains(c[i]) else { i += 1; continue }
            let mark = i
            while i < c.count, ".!?…।。！？\"'”’)]".contains(c[i]) { i += 1 }
            let wide = "。！？".contains(c[mark])
            guard i < c.count, wide || c[i].isWhitespace else { continue }
            while i < c.count, c[i].isWhitespace { i += 1 }
            if !wide, c[mark] == "." {
                var w = mark
                while w > from, !c[w - 1].isWhitespace, c[w - 1] != "(" { w -= 1 }
                let word = String(c[w..<mark]).lowercased()
                if (word.count == 1 && c[w].isLetter) || short.contains(word) || (i < c.count && c[i].isLowercase) { continue }
            }
            out.append(String(c[from..<i])); from = i
        }
        if from < c.count { out.append(String(c[from...])) }
        return out
    }

    /// Splits pages into short readable lines: one per line of the file, long lines cut at sentences.
    static func lines(pages: [(page: Int, text: String)]) -> [Line] {
        var out: [Line] = []
        for (page, text) in pages {
            for raw in text.split(whereSeparator: \.isNewline) {
                let t = raw.trimmingCharacters(in: .whitespaces)
                guard t.count >= 3 else { continue }
                if t.count <= 180 { out.append(Line(page: page, text: t)); continue }
                var current = ""
                eachSentence(t) { s, _ in
                    if current.count + s.count > 180, !current.isEmpty { out.append(Line(page: page, text: current.trimmingCharacters(in: .whitespaces))); current = "" }
                    current += s
                }
                if !current.isEmpty { out.append(Line(page: page, text: String(current.trimmingCharacters(in: .whitespaces).prefix(240)))) }
            }
        }
        return out
    }

    // MARK: Linking

    /// One file as the canvas sees it.
    public struct Input: Sendable {
        public var id: Int64
        public var pages: [(page: Int, text: String)]
        /// People, places and organisations indexing found in the file.
        public var names: [String]
        public init(id: Int64, pages: [(page: Int, text: String)], names: [String]) { self.id = id; self.pages = pages; self.names = names }
    }

    /// Two passages with close meaning, from the search vectors.
    public struct SimilarPair: Sendable {
        public var a: (fileID: Int64, text: String)
        public var b: (fileID: Int64, text: String)
        public var page: (a: Int, b: Int)
        public init(a: (Int64, String), b: (Int64, String), page: (Int, Int)) {
            self.a = (a.0, a.1); self.b = (b.0, b.1); self.page = page
        }
    }

    /// Every link between the given files. A value found in many of them says little about any pair,
    /// so values shared by more than a few files are left out. Files sharing a value are joined in a
    /// chain, in the order given, rather than every file to every other, which would bury the canvas.
    public static func links(_ files: [Input], similar: [SimilarPair] = []) -> [PassageLink] {
        let n = files.count
        let limit = max(3, Int((Double(n) * 0.5).rounded(.up)))
        var found: [LinkKind: [String: [(fileID: Int64, passage: Passage, mention: Mention)]]] = [:]
        // A short one-word name ("Rao") is usually part of a longer one and joins files weakly.
        let longNames = Set(files.flatMap(\.names).map { $0.lowercased() }).filter { $0.contains(" ") }

        for f in files {
            let ls = lines(pages: f.pages)
            var seen = Set<String>()
            func record(_ kind: LinkKind, _ line: Line, _ m: Mention) {
                let tag = "\(kind.rawValue)|\(m.key)"
                guard !seen.contains(tag) else { return }
                seen.insert(tag)
                let p = Passage(fileID: f.id, page: line.page, line: line.text, start: m.range.location, length: m.range.length)
                found[kind, default: [:]][m.key, default: []].append((f.id, p, m))
            }
            for line in ls {
                for m in amounts(in: line.text) { record(.amount, line, m) }
                for m in dates(in: line.text) { record(.date, line, m) }
            }
            for name in Set(f.names.map { $0.trimmingCharacters(in: .whitespaces) }) where name.count >= 3 {
                if !name.contains(" "), name.count < 5 { continue }
                let key = name.lowercased()
                guard !seen.contains("name|\(key)"), let re = wholeWord(name) else { continue }
                if !name.contains(" "), longNames.contains(where: { find(re, in: $0) != nil }) { continue }
                for line in ls {
                    if let r = find(re, in: line.text) {
                        record(.name, line, Mention(key: key, exactKey: key, label: (line.text as NSString).substring(with: r), range: r))
                        break
                    }
                }
            }
        }

        var out: [PassageLink] = []
        var linkedPairs = Set<Pair>()
        for kind in [LinkKind.amount, .name, .date] {
            for (key, hits) in (found[kind] ?? [:]).sorted(by: { $0.key < $1.key }) {
                guard hits.count >= 2, hits.count <= limit || n < 4 else { continue }
                for i in 1..<hits.count {
                    let x = hits[i - 1], y = hits[i]
                    out.append(PassageLink(kind: kind, key: key, label: x.mention.label, a: x.passage, b: y.passage,
                                           exact: x.mention.exactKey == y.mention.exactKey, fileCount: hits.count))
                    linkedPairs.insert(Pair(x.fileID, y.fileID))
                }
            }
        }
        // Similar passages fill in only where nothing exact joins the two files already.
        for s in similar where s.a.fileID != s.b.fileID && !linkedPairs.contains(Pair(s.a.fileID, s.b.fileID)) {
            let la = firstSentence(s.a.text), lb = firstSentence(s.b.text)
            let shared = sharedWord(la, lb)
            let ra = shared.flatMap { find(name: $0, in: la) }, rb = shared.flatMap { find(name: $0, in: lb) }
            out.append(PassageLink(kind: .topic, key: "topic:\(min(s.a.fileID, s.b.fileID))-\(max(s.a.fileID, s.b.fileID))",
                                   label: shared ?? "Similar passage",
                                   a: Passage(fileID: s.a.fileID, page: s.page.a, line: la, start: ra?.location ?? 0, length: ra?.length ?? 0),
                                   b: Passage(fileID: s.b.fileID, page: s.page.b, line: lb, start: rb?.location ?? 0, length: rb?.length ?? 0),
                                   exact: false, fileCount: 2))
            linkedPairs.insert(Pair(s.a.fileID, s.b.fileID))
        }
        return out
    }

    static func firstSentence(_ text: String) -> String {
        let flat = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        var first = ""
        eachSentence(flat) { s, stop in
            if s.trimmingCharacters(in: .whitespaces).count >= 20 { first = s; stop = true }
        }
        let t = (first.isEmpty ? flat : first).trimmingCharacters(in: .whitespaces)
        return t.count > 180 ? String(t.prefix(177)) + "…" : t
    }

    static let stop: Set<String> = ["about", "above", "after", "again", "their", "there", "these", "those", "which", "where",
                                    "while", "would", "could", "should", "other", "being", "under", "until", "before",
                                    "within", "without", "between", "through", "during"]

    /// The longest word of five letters or more that both lines use, to mark in each.
    static func sharedWord(_ a: String, _ b: String) -> String? {
        func words(_ s: String) -> Set<String> {
            Set(s.lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count >= 5 && !stop.contains($0) })
        }
        return words(a).intersection(words(b)).max { ($0.count, $1) < ($1.count, $0) }
    }
}

extension PassageLinker {
    /// Everything the Canvas needs for these files, read from the index. Similar passages are looked for
    /// only between files that indexing already found related, at most two per file.
    public static func load(store: Store, fileIDs: [Int64]) -> [PassageLink] {
        let ids = Array(fileIDs.prefix(40))
        let scope = Set(ids)
        let inputs: [Input] = ids.map { id in
            Input(id: id, pages: store.pageTexts(fileID: id),
                  names: ((try? store.entities(fileID: id)) ?? []).map(\.name))
        }
        let rels = ((try? store.allRelationships()) ?? []).filter { $0.kind == "semantic" && scope.contains($0.a) && scope.contains($0.b) }
        var perFile: [Int64: Int] = [:]
        var pairs: [(Int64, Int64)] = []
        for r in rels.sorted(by: { $0.weight > $1.weight }) where (perFile[r.a] ?? 0) < 2 && (perFile[r.b] ?? 0) < 2 {
            pairs.append((r.a, r.b)); perFile[r.a, default: 0] += 1; perFile[r.b, default: 0] += 1
        }
        var similar: [SimilarPair] = []
        if !pairs.isEmpty {
            let chunks = (try? store.chunks(fileIDs: ids)) ?? []
            let byFile = Dictionary(grouping: chunks, by: \.fileID)
            for (x, y) in pairs {
                var best: (Float, String, String) = (-2, "", "")
                for c in byFile[x] ?? [] { for d in byFile[y] ?? [] {
                    let s = VectorMath.dot(c.vector, d.vector)
                    if s > best.0 { best = (s, c.text, d.text) }
                } }
                guard best.0 > -2 else { continue }
                similar.append(SimilarPair(a: (x, best.1), b: (y, best.2),
                                           page: (store.page(fileID: x, containing: best.1) ?? 0, store.page(fileID: y, containing: best.2) ?? 0)))
            }
        }
        return links(inputs, similar: similar)
    }
}

extension PassageLinker {
    /// The short lines the Canvas shows for a file, with their pages, in reading order.
    public static func readableLines(pages: [(page: Int, text: String)]) -> [(page: Int, text: String)] {
        lines(pages: pages).map { ($0.page, $0.text) }
    }
}
