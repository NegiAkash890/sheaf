import Foundation

/// A way to divide the files of one collection. In the order they are offered: what a person would name first comes first.
public enum Facet: String, CaseIterable, Codable, Sendable {
    case level, programme, school, stage, term, company, kind, year, saved, type

    /// "By term"
    public var title: String {
        switch self {
        case .level: return "By level"
        case .programme: return "By course"
        case .school: return "By school or college"
        case .stage: return "By class or year of study"
        case .term: return "By semester or term"
        case .company: return "By company"
        case .kind: return "By kind of paper"
        case .year: return "By year"
        case .saved: return "By year saved"
        case .type: return "By file type"
        }
    }

    // MARK: What one file says

    /// Read from the file's name first, then from labelled lines on its first page. What is not said plainly is left out: a file
    /// that is not sorted yet is better than one in the wrong place.
    static func facts(of f: FileRecord, page: String) -> [Facet: String] {
        let name = " " + (f.name as NSString).deletingPathExtension.lowercased().replacingOccurrences(of: "[^\\p{L}0-9]+", with: " ", options: .regularExpression) + " "
        let fields = PaperFields(page)
        var out: [Facet: String] = [:]
        if let l = StudyLevel.of(name: f.name, text: page) { out[.level] = l == .college ? "Undergraduate" : l == .postgraduate ? "Postgraduate" : l.rawValue }
        out[.programme] = fields.programme
        out[.school] = fields.school
        out[.stage] = stage(in: name) ?? stage(in: String(page.prefix(500)).lowercased())
        out[.term] = term(in: name) ?? fields.term.flatMap { term(in: " " + $0.lowercased() + " ") ?? $0 }
        out[.company] = Employer.name(in: page)
        if let k = DocKind.guess(name: f.name, text: page) { out[.kind] = ClusterEngine.kindNames[DocKind.shelf(k)] ?? ClusterEngine.kindNames[k] }
        out[.year] = year(in: name) ?? fields.academicYear.flatMap { year(in: $0) } ?? fields.issued.flatMap { year(in: $0) }
        if f.mtime > 946_684_800 { out[.saved] = String(Calendar.current.component(.year, from: Date(timeIntervalSince1970: f.mtime))) }
        if !f.ext.isEmpty { out[.type] = type(f.ext.lowercased()) }
        return out
    }

    private static func groups(_ pattern: String, _ s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
    }
    /// 3, III and iii are the same number.
    static func number(_ s: String) -> Int? {
        if let n = Int(s) { return n }
        let one: [Character: Int] = ["i": 1, "v": 5, "x": 10]
        var total = 0, last = 0
        for c in s.lowercased().reversed() {
            guard let v = one[c] else { return nil }
            total += v < last ? -v : v
            last = max(last, v)
        }
        return total > 0 ? total : nil
    }
    static func term(in s: String) -> String? {
        let words = "(semester|sem|trimester|trim|term|quarter)"
        var word = "", digits = ""
        if let g = groups("\\b\(words) ?-? ?([1-9]|1[0-2]|[ivx]{1,4})\\b", s) { word = g[0]; digits = g[1] }
        else if let g = groups("\\b([1-9]|1[0-2])(?:st|nd|rd|th) \(words)\\b", s) { word = g[1]; digits = g[0] }
        guard let n = number(digits), n <= 12 else { return nil }
        let full = word.lowercased().hasPrefix("sem") ? "Semester" : word.lowercased().hasPrefix("tri") ? "Trimester" : word.capitalized
        return "\(full) \(n)"
    }
    static func stage(in s: String) -> String? {
        if let g = groups("\\b(?:class|grade|std) ?-? ?([1-9]|1[0-2]|[ivx]{1,4})(?:th)?\\b", s), let n = number(g[0]), n <= 12 { return "Class \(n)" }
        if let g = groups("\\b(10|12|x|xii)th\\b", s), let n = number(g[0]) { return "Class \(n)" }
        if let g = groups("\\byear ([1-6]|i{1,3}|iv|v)\\b", s), let n = number(g[0]) { return "Year \(n)" }
        if let g = groups("\\b([1-6])(?:st|nd|rd|th) year\\b", s), let n = number(g[0]) { return "Year \(n)" }
        return nil
    }
    /// "2023", or "2022-23" when a school or tax year is written out. Two different years say nothing.
    static func year(in s: String) -> String? {
        if let g = groups("(?<!\\d)((?:19|20)\\d\\d) ?[-–/ ] ?(\\d\\d(?:\\d\\d)?)(?!\\d)", s), let a = Int(g[0]), let b = Int(g[1].suffix(2)), (a + 1) % 100 == b { return "\(a)-" + g[1].suffix(2) }
        guard let re = try? NSRegularExpression(pattern: "(?<!\\d)(?:19|20)\\d\\d(?!\\d)") else { return nil }
        let all = Set(re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range, in: s).map { String(s[$0]) } })
        return all.count == 1 ? all.first : nil
    }
    private static func type(_ ext: String) -> String {
        switch ext {
        case "jpg", "jpeg", "png", "heic", "gif", "webp", "tiff", "bmp": return "Pictures"
        case "doc", "docx", "pages", "rtf", "txt", "md": return "Text documents"
        case "xls", "xlsx", "csv", "numbers": return "Spreadsheets"
        case "ppt", "pptx", "key": return "Slides"
        case "mp4", "mov", "m4v", "avi", "mkv": return "Videos"
        case "mp3", "m4a", "wav", "aac": return "Audio"
        default: return ext.uppercased()
        }
    }
}

/// How the person wants one part of a collection divided, and each part inside it, as deep as they like.
public struct Arrangement: Codable, Equatable, Sendable {
    public var by: Facet?
    /// Asked and answered: this part stays as it is.
    public var settled = false
    public var inside: [String: Arrangement] = [:]
    public init() {}

    public func at(_ path: [String]) -> Arrangement { path.reduce(self) { $0.inside[$1] ?? Arrangement() } }
    public mutating func change(_ path: [String], _ edit: (inout Arrangement) -> Void) {
        guard let first = path.first else { edit(&self); return }
        inside[first, default: Arrangement()].change(Array(path.dropFirst()), edit)
    }
}

/// Everything the person decided about the inside of one collection. New files follow the arrangement by themselves.
public struct ChapterBook: Codable, Equatable, Sendable {
    public var plan = Arrangement()
    /// Files put into a chapter by hand.
    public var placed: [Int64: [String]] = [:]
    /// Chapters the person made.
    public var own: [[String]] = []
    /// Other titles, by path.
    public var titles: [String: String] = [:]
    public init() {}
    public static func key(_ path: [String]) -> String { path.joined(separator: "\u{1F}") }
    public func title(_ path: [String]) -> String { titles[Self.key(path)] ?? path.last ?? "" }
    public var isEmpty: Bool { plan.by == nil && plan.inside.isEmpty && placed.isEmpty && own.isEmpty }
}

/// One way to divide a chapter, with what it would give.
public struct ChapterChoice: Identifiable, Equatable, Sendable {
    public var id: String { facet.rawValue }
    public let facet: Facet
    public let parts: [(name: String, count: Int)]
    public let unsorted: Int
    public static func == (a: ChapterChoice, b: ChapterChoice) -> Bool {
        a.facet == b.facet && a.unsorted == b.unsorted && a.parts.map(\.name) == b.parts.map(\.name) && a.parts.map(\.count) == b.parts.map(\.count)
    }
}

/// A line of the contents page: a chapter and the files that stand right under it.
public struct ChapterLine: Identifiable, Equatable, Sendable {
    public var id: String { ChapterBook.key(path) + (leftOver ? "\u{1E}" : "") }
    public let path: [String]
    public let title: String
    /// Files directly here, not in a chapter inside it.
    public let files: [Int64]
    /// Files here and in everything inside it.
    public let total: Int
    /// Files of a divided chapter that do not say where they go.
    public let leftOver: Bool
    public let by: Facet?
    /// Ways this chapter could be divided.
    public let choices: [ChapterChoice]
    /// Worth a question: large enough, dividable, and not answered yet.
    public let asks: Bool
    public var depth: Int { path.count + (leftOver ? 1 : 0) }
}

public enum Chapters {
    /// Ways to divide these files that say something: at least two parts, most files in one of them, and parts of more than one file.
    static func choices(_ files: [Int64], facts: [Int64: [Facet: String]], used: Set<Facet>, most: Int = 4) -> [ChapterChoice] {
        guard files.count >= 4 else { return [] }
        var out: [ChapterChoice] = []
        for facet in Facet.allCases where !used.contains(facet) {
            // The year on the paper and the year it was saved are one idea: the better one is enough.
            if facet == .saved, used.contains(.year) || out.contains(where: { $0.facet == .year }) { continue }
            var count: [String: Int] = [:]
            for f in files { if let v = facts[f]?[facet] { count[v, default: 0] += 1 } }
            let covered = count.values.reduce(0, +)
            guard count.count >= 2, count.count <= 24, covered * 2 >= files.count, covered * 2 >= count.count * 3 else { continue }
            let parts = count.keys.sorted { inOrder($0, $1, facet) }.map { (name: $0, count: count[$0]!) }
            out.append(ChapterChoice(facet: facet, parts: parts, unsorted: files.count - covered))
        }
        return Array(out.prefix(most))
    }

    static func inOrder(_ a: String, _ b: String, _ facet: Facet?) -> Bool {
        if facet == .level {
            let order = ["School", "Diploma", "Foundation", "Associate", "Undergraduate", "Postgraduate", "Doctorate"]
            let x = order.firstIndex(of: a) ?? order.count, y = order.firstIndex(of: b) ?? order.count
            if x != y { return x < y }
        }
        return a.localizedStandardCompare(b) == .orderedAscending
    }

    /// Where each file stands.
    public static func path(of f: Int64, facts: [Facet: String], in book: ChapterBook) -> [String] {
        if let p = book.placed[f] { return p }
        var path: [String] = [], here = book.plan
        while let by = here.by, let v = facts[by], path.count < 6 { path.append(v); here = here.inside[v] ?? Arrangement() }
        return path
    }

    /// The contents page, from the top: every chapter before the ones inside it.
    public static func contents(_ files: [Int64], facts: [Int64: [Facet: String]], book: ChapterBook) -> [ChapterLine] {
        var here: [[String]: [Int64]] = [:], all = Set<[String]>([[]])
        func know(_ p: [String]) { for n in 0...p.count { all.insert(Array(p.prefix(n))) } }
        for f in files { let p = path(of: f, facts: facts[f] ?? [:], in: book); here[p, default: []].append(f); know(p) }
        for p in book.own { know(p) }
        var out: [ChapterLine] = []
        func under(_ p: [String]) -> [Int64] { here.filter { $0.key.starts(with: p) }.flatMap(\.value) }
        func add(_ p: [String], used: Set<Facet>) {
            let plan = book.plan.at(p), direct = here[p] ?? [], total = under(p).count
            let inner = all.filter { $0.count == p.count + 1 && $0.starts(with: p) }.sorted { inOrder($0.last ?? "", $1.last ?? "", plan.by) }
            let divided = !inner.isEmpty
            let open = divided ? [] : choices(direct, facts: facts, used: used)
            let rest = divided && !direct.isEmpty
            out.append(ChapterLine(path: p, title: book.title(p), files: rest ? [] : direct, total: total, leftOver: false, by: plan.by, choices: open,
                                   asks: !open.isEmpty && !plan.settled && direct.count >= (p.isEmpty ? 8 : 6)))
            for c in inner { add(c, used: plan.by.map { used.union([$0]) } ?? used) }
            if rest { out.append(ChapterLine(path: p, title: "Not sorted yet", files: direct, total: direct.count, leftOver: true, by: nil, choices: [], asks: false)) }
        }
        add([], used: [])
        return out
    }
}

extension Store {
    private func chapterBooks() -> [String: ChapterBook] {
        guard let d = setting("chapters")?.data(using: .utf8) else { return [:] }
        return (try? JSONDecoder().decode([String: ChapterBook].self, from: d)) ?? [:]
    }
    private func saveChapterBooks(_ all: [String: ChapterBook]) {
        guard let d = try? JSONEncoder().encode(all.filter { $0.value != ChapterBook() }) else { return }
        setSetting("chapters", String(decoding: d, as: UTF8.self))
    }
    /// The inside of a collection, by its name, like its logo and colour: sorting makes new rows for the same collections.
    public func chapterBook(_ label: String) -> ChapterBook { chapterBooks()[label.lowercased()] ?? ChapterBook() }
    public func saveChapterBook(_ book: ChapterBook, for label: String) {
        guard !label.isEmpty else { return }
        var all = chapterBooks()
        all[label.lowercased()] = book
        saveChapterBooks(all)
    }
    func carryChapters(from old: String, to new: String) {
        guard old.lowercased() != new.lowercased() else { return }
        var all = chapterBooks()
        guard let b = all.removeValue(forKey: old.lowercased()) else { return }
        all[new.lowercased()] = b
        saveChapterBooks(all)
    }
    /// What each file says about itself, for dividing a collection.
    public func facts(of files: [FileRecord]) -> [Int64: [Facet: String]] {
        var out: [Int64: [Facet: String]] = [:]
        for f in files { out[f.id] = Facet.facts(of: f, page: (try? excerpt(fileID: f.id, maxChars: 1500)) ?? "") }
        return out
    }
    /// The folders a file's chapters stand for, inside the folder of its collection.
    func chapterFolders(of files: [FileRecord], label: String) -> [Int64: [String]] {
        let book = chapterBook(label)
        guard !book.isEmpty else { return [:] }
        let facts = facts(of: files)
        var out: [Int64: [String]] = [:]
        for f in files {
            let p = Chapters.path(of: f.id, facts: facts[f.id] ?? [:], in: book)
            out[f.id] = (0..<p.count).map { PathSafety.sanitizeComponent(book.title(Array(p.prefix($0 + 1)))) }.filter { !$0.isEmpty }
        }
        return out
    }
}
