import Foundation

/// A way to divide the files of one collection. In the order they are offered: what a person would name first comes first.
public enum Facet: String, CaseIterable, Codable, Sendable {
    case level, programme, school, stage, term, company, kind, year, saved, type

    /// "By Term"
    public var title: String {
        switch self {
        case .level: return "By Level"
        case .programme: return "By Course"
        case .school: return "By School or College"
        case .stage: return "By Class or Year of Study"
        case .term: return "By Semester or Term"
        case .company: return "By Company"
        case .kind: return "By Kind of Paper"
        case .year: return "By Year"
        case .saved: return "By Year Saved"
        case .type: return "By File Type"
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
        guard let re = Patterns.get(pattern, .caseInsensitive),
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
        guard let re = Patterns.get("(?<!\\d)(?:19|20)\\d\\d(?!\\d)") else { return nil }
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
    /// Two collections became one: nothing either was given by hand is lost. This one's own arrangement comes first.
    func joined(with other: ChapterBook) -> ChapterBook {
        var b = self
        if b.plan.by == nil && b.plan.inside.isEmpty { b.plan = other.plan }
        b.placed.merge(other.placed) { mine, _ in mine }
        b.titles.merge(other.titles) { mine, _ in mine }
        b.own += other.own.filter { !b.own.contains($0) }
        return b
    }
    /// Divides one part anew. Files put by hand into chapters that came from the old way, or beside them, are sorted again; those in
    /// chapters the person made stay.
    public mutating func divide(_ path: [String], by facet: Facet?) {
        plan.change(path) { $0.by = facet; $0.inside = [:]; $0.settled = facet == nil }
        placed = placed.filter { _, p in
            !p.starts(with: path) || own.contains { p.starts(with: $0) }
        }
    }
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
    /// Ways this chapter could be divided. When it is divided already, the other ways.
    public let choices: [ChapterChoice]
    /// There are chapters inside it, whoever made them.
    public let divided: Bool
    /// Worth a question: large enough, dividable, and not answered yet.
    public let asks: Bool
    public var depth: Int { path.count + (leftOver ? 1 : 0) }
}

public enum Chapters {
    /// A question interrupts, so it is only asked where the answer matters: many files, and papers that name their own level, course
    /// or term. Anything else can be divided too, from the menu beside its name.
    public static let worthAsking = 15
    static let asked: Set<Facet> = [.level, .programme, .school, .stage, .term]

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

    /// The way that suits these files without asking anyone: nearly all of them say where they go, into a few parts that are chapters
    /// and not single files. What a person would name first comes first; the kind of file only when the papers say nothing better.
    static func best(_ files: [Int64], facts: [Int64: [Facet: String]], used: Set<Facet>) -> Facet? {
        guard files.count >= 8 else { return nil }
        return choices(files, facts: facts, used: used, most: Facet.allCases.count).first { c in
            let sorted = files.count - c.unsorted, largest = c.parts.map(\.count).max() ?? 0
            if [.saved, .type].contains(c.facet), files.count < 15 { return false }
            return sorted * 10 >= files.count * 7 && c.parts.count <= 12 && largest * 10 <= sorted * 9 && c.parts.filter { $0.count >= 2 }.count * 2 >= c.parts.count
        }?.facet
    }

    /// The book as it is shown: where the person has said nothing, each part is divided in the way that suits it, two levels deep.
    /// What they divided, put together or arranged by hand is as they left it.
    public static func arranged(_ files: [Int64], facts: [Int64: [Facet: String]], book: ChapterBook) -> ChapterBook {
        var b = book
        func go(_ path: [String], _ files: [Int64], _ used: Set<Facet>) {
            let here = b.plan.at(path)
            func inside(_ p: [String]) -> Bool { p.count > path.count && p.starts(with: path) }
            if here.by == nil {
                guard path.count < 2, !here.settled, !b.own.contains(where: inside), !b.placed.values.contains(where: inside),
                      let by = best(files, facts: facts, used: used) else { return }
                b.plan.change(path) { $0.by = by }
            }
            guard let by = b.plan.at(path).by else { return }
            for (part, list) in Dictionary(grouping: files.filter { facts[$0]?[by] != nil }, by: { facts[$0]![by]! }) { go(path + [part], list, used.union([by])) }
        }
        go([], files.filter { b.placed[$0] == nil }, [])
        return b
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
    public static func contents(_ files: [Int64], facts: [Int64: [Facet: String]], book: ChapterBook, worthAsking: Int = Chapters.worthAsking) -> [ChapterLine] {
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
            let open = choices(divided ? under(p) : direct, facts: facts, used: plan.by.map { used.union([$0]) } ?? used, most: divided ? 6 : 4)
            let rest = divided && !direct.isEmpty
            out.append(ChapterLine(path: p, title: book.title(p), files: rest ? [] : direct, total: total, leftOver: false, by: plan.by, choices: open, divided: divided,
                                   asks: !divided && !plan.settled && direct.count >= worthAsking && open.contains { asked.contains($0.facet) }))
            for c in inner { add(c, used: plan.by.map { used.union([$0]) } ?? used) }
            if rest { out.append(ChapterLine(path: p, title: "Not sorted yet", files: direct, total: direct.count, leftOver: true, by: nil, choices: [], divided: false, asks: false)) }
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
        guard let b = all[old.lowercased()] else { return }
        all[old.lowercased()] = nil
        all[new.lowercased()] = b
        saveChapterBooks(all)
    }
    /// Someone who arranges a book means it to stay: its files are theirs from now on. Not the ones that fit only loosely, though:
    /// dividing a book says nothing about those. A file put into a chapter by hand is sure, whatever Sheaf thought of it.
    public func keepArranged(_ c: Cluster, before: ChapterBook, now: ChapterBook) throws {
        let placed = now.placed.filter { before.placed[$0.key] != $0.value }.map(\.key)
        let first = before.isEmpty && !now.isEmpty
        let sure = Set(placed).union(first ? c.memberIDs.filter { !c.weakIDs.contains($0) } : [])
        if !sure.isEmpty { try move(fileIDs: sure.sorted(), toCluster: c.id) }
        if first { keepName(c.label) }
    }
    /// What each file says about itself, for dividing a collection.
    public func facts(of files: [FileRecord]) -> [Int64: [Facet: String]] {
        var out: [Int64: [Facet: String]] = [:]
        // For a whole library the pages are read in one go.
        let pages = files.count > 300 ? excerpts(maxChars: 1500) : nil
        func read(_ f: FileRecord) -> [Facet: String] {
            let page = pages.map { $0[f.id] ?? "" } ?? ((try? excerpt(fileID: f.id, maxChars: 1500)) ?? "")
            return Store.factsSeen.get("\(f.name)|\(f.mtime)", page) { Facet.facts(of: f, page: page) }
        }
        guard files.count > 8 else { for f in files { out[f.id] = read(f) }; return out }
        // A few thousandths of a second each, and a plan asks about every file of a folder.
        var all = [[Facet: String]](repeating: [:], count: files.count)
        all.withUnsafeMutableBufferPointer { p in
            let place = UncheckedBox(p.baseAddress!)
            DispatchQueue.concurrentPerform(iterations: files.count) { place.value[$0] = read(files[$0]) }
        }
        for (f, a) in zip(files, all) { out[f.id] = a }
        return out
    }
    private static let factsSeen = Memo<[Facet: String]>()
    /// The inside of a collection as it is shown: what the person arranged, and the way that suits the files for the rest.
    public func arrangedBook(_ label: String, files: [FileRecord]) -> ChapterBook {
        Chapters.arranged(files.map(\.id), facts: facts(of: files), book: chapterBook(label))
    }
    /// The folders a file's chapters stand for, inside the folder of its collection.
    func chapterFolders(of files: [FileRecord], label: String) -> (folders: [Int64: [String]], paths: [Int64: [String]]) {
        let book = arrangedBook(label, files: files)
        guard !book.isEmpty else { return ([:], [:]) }
        let facts = facts(of: files)
        var out: [Int64: [String]] = [:], paths: [Int64: [String]] = [:]
        for f in files {
            let p = Chapters.path(of: f.id, facts: facts[f.id] ?? [:], in: book)
            paths[f.id] = p
            out[f.id] = (0..<p.count).map { Store.folderName(book.title(Array(p.prefix($0 + 1)))) }.filter { !$0.isEmpty }
        }
        return (out, paths)
    }
    /// A chapter's title as a folder. "node_modules" or "Notes.app" would be passed over by the next scan, with the files in it.
    static func folderName(_ title: String) -> String {
        var s = PathSafety.sanitizeComponent(title)
        while s.utf8.count > 200 { s.removeLast() }
        guard !s.isEmpty else { return "" }
        return ScanPolicy.dependencyFolders.contains(s) || ScanPolicy.isPackage(URL(fileURLWithPath: "/" + s)) ? s + " Files" : s
    }

    /// A folder Sheaf made, or proposed, for a chapter.
    struct ChapterPlace { let folder: String, home: String, label: String, path: [String] }
    func chapterPlaces() -> [ChapterPlace] {
        ((try? db.query("SELECT folder, home, label, path FROM chapter_places")) ?? []).map {
            ChapterPlace(folder: $0["folder"].string ?? "", home: $0["home"].string ?? "", label: $0["label"].string ?? "",
                         path: ($0["path"].string ?? "").components(separatedBy: "\u{1F}"))
        }
    }
    func chapterPlace(_ folder: String) -> ChapterPlace? { chapterPlaces().first { $0.folder == folder } }
    func rememberChapterPlace(_ folder: String, home: String, label: String, path: [String]) {
        _ = try? db.run("INSERT OR REPLACE INTO chapter_places(folder, home, label, path) VALUES(?,?,?,?)",
                        [.text(folder), .text(home), .text(label), .text(ChapterBook.key(path))])
    }
}
