import Foundation

/// What Sheaf has picked up from what you do. Everything here comes from your own corrections, stays in the library on this
/// Mac, can be read in Settings in plain words, and can be forgotten one line at a time.
///
/// - Filing: two or more papers of one kind that you put in the same collection send the next one there too.
/// - Naming: the pattern you showed for a kind of paper (see NameLearning).
/// - Search: the file you keep opening for the same words comes first for them.
public struct Lesson: Identifiable, Equatable {
    public enum Kind: Equatable {
        case filing(kind: String, label: String)
        case naming(kind: String)
        case search(words: String, fileID: Int64)
    }
    public let kind: Kind
    /// "Payslips go to Career".
    public let text: String
    public var id: String {
        switch kind {
        case .filing(let k, let l): return "f|\(k)|\(l)"
        case .naming(let k): return "n|\(k)"
        case .search(let w, let f): return "s|\(w)|\(f)"
        }
    }
}

public enum Learning {
    /// These say little about where a paper belongs: a receipt or a ticket goes with its trip or its flat, not with other receipts.
    static let goAnywhere: Set<String> = Set(PaperCatalogue.papers.filter { $0.shelf != .own }.map(\.kind)).union(["photo"])
    static let small: Set<String> = ["the", "a", "an", "and", "for", "with", "from", "of", "in", "on", "to", "my", "is", "are", "was", "does", "do", "did", "when", "what", "where", "who", "how", "file", "files", "find", "show"]

    /// A search as the set of words that matter, so "my rent agreement" and "agreement rent" are the same search.
    static func key(_ query: String) -> String {
        let f = QueryFilters.parse(query)
        let words = Set(CollectionMention.words(f.isEmpty ? query : f.rest)).subtracting(small)
        return words.sorted().joined(separator: " ")
    }

    /// Which collection each kind of paper goes to: at least two put there by hand, and three in four of those placed by hand.
    static func filing(pins: [Int64: String], kinds: [Int64: String], forgotten: Set<String>) -> [String: String] {
        var count: [String: [String: Int]] = [:]
        for (f, label) in pins where !label.isEmpty { if let k = kinds[f], !goAnywhere.contains(k) { count[k, default: [:]][label, default: 0] += 1 } }
        var out: [String: String] = [:]
        for (k, labels) in count {
            let all = labels.values.reduce(0, +)
            guard let top = labels.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), top.value >= 2,
                  Double(top.value) >= 0.75 * Double(all), !forgotten.contains("\(k)|\(top.key)") else { continue }
            out[k] = top.key
        }
        return out
    }
}

extension Store {
    // MARK: Filing

    private var forgottenFiling: Set<String> { Set((setting("forgottenFiling") ?? "").split(separator: "\n").map(String.init)) }

    /// The files you placed, and, by what they teach, the ones like them that you have not touched.
    func placements(kinds: [Int64: String], contexts: [Int64: FilingContext] = [:]) throws -> [Int64: String] {
        var placed = try pins()
        let byHand = try pinsByHand(), no = dismissedSuggestions()
        // A paper of the same job, course or home as papers that were organised into a folder joins them. That folder teaches
        // nothing else: payslips in the folder of one job say nothing about those of another.
        var same: [[String]: [String: Int]] = [:]
        for (id, label) in placed where byHand[id] == nil && !label.isEmpty { if let c = contexts[id] { same[c.key, default: [:]][label, default: 0] += 1 } }
        for (id, c) in contexts where placed[id] == nil {
            guard let there = same[c.key], there.count == 1, let one = there.first, one.value >= 2, !no.contains("\(id)|\(one.key)") else { continue }
            placed[id] = one.key
        }
        let rules = Learning.filing(pins: byHand, kinds: kinds, forgotten: forgottenFiling)
        guard !rules.isEmpty else { return placed }
        // Learning from two files for one employer or degree must not silently
        // assign a different employer or degree to the same collection. A user
        // who explicitly combines different contexts teaches a broader rule.
        var examples: [String: Set<[String]>] = [:]
        for (id, label) in byHand {
            guard let kind = kinds[id], rules[kind] == label, let context = contexts[id] else { continue }
            examples[kind, default: []].insert(context.key)
        }
        for (f, k) in kinds where placed[f] == nil {
            guard let label = rules[k], !no.contains("\(f)|\(label)") else { continue }
            if let evidence = examples[k], evidence.count == 1 {
                guard let key = contexts[f]?.key, evidence.contains(key) else { continue }
            }
            placed[f] = label
        }
        return placed
    }

    /// Kind of paper → collection, from the files placed by hand.
    public func filingRules() -> [String: String] {
        guard let pins = try? pinsByHand(), !pins.isEmpty else { return [:] }
        var kinds: [Int64: String] = [:]
        for f in pins.keys { if let r = try? file(f), let k = DocKind.guess(name: r.name, text: (try? excerpt(fileID: f, maxChars: 1500)) ?? "").map(DocKind.shelf) { kinds[f] = k } }
        return Learning.filing(pins: pins, kinds: kinds, forgotten: forgottenFiling)
    }

    /// Why a file is in `label` when a lesson put it there, or nil.
    public func taughtReason(fileID: Int64, label: String) -> String? {
        guard let r = try? file(fileID), let k = DocKind.guess(name: r.name, text: (try? excerpt(fileID: fileID, maxChars: 1500)) ?? "").map(DocKind.shelf),
              filingRules()[k]?.caseInsensitiveCompare(label) == .orderedSame else { return nil }
        return "You put other \(NameLearning.plural(k)) here, so this one went here too."
    }

    // MARK: Search

    /// A file was opened for a search. The files opened before for the same words count for a little less, so a habit can change.
    public func recordPick(query: String, fileID: Int64) throws {
        let key = Learning.key(query)
        guard !key.isEmpty else { return }
        try db.transaction {
            try db.run("UPDATE search_picks SET seen=seen-1 WHERE words=? AND file_id<>?", [.text(key), .int(fileID)])
            try db.run("DELETE FROM search_picks WHERE seen<=0")
            try db.run("INSERT INTO search_picks(words, file_id, seen, at) VALUES(?,?,1,?) ON CONFLICT(words, file_id) DO UPDATE SET seen=min(9, seen+1), at=excluded.at",
                       [.text(key), .int(fileID), .double(Store.now)])
        }
    }

    /// Files opened before for these words. `usual` once it has happened at least twice for exactly this search.
    func picks(for query: String) -> [Int64: (nudge: Double, usual: Bool)] {
        let key = Learning.key(query)
        guard !key.isEmpty else { return [:] }
        var out: [Int64: (nudge: Double, usual: Bool)] = [:]
        for r in (try? db.query("SELECT file_id, seen FROM search_picks WHERE words=?", [.text(key)])) ?? [] {
            guard let f = r["file_id"].int, let n = r["seen"].int else { continue }
            out[f] = (0.02 * Double(min(n, 3)), n >= 2)
        }
        return out
    }

    // MARK: Corrections, counted so it can be seen whether Sheaf gets better

    public func recordCorrection(files: Int) throws {
        try db.run("INSERT INTO corrections(at, files) VALUES(?,?)", [.double(Store.now), .int(Int64(files))])
    }
    /// Files moved by hand in the last 30 days, and in the 30 days before that.
    public func corrections() -> (recent: Int, before: Int) { corrections(now: Store.now) }
    func corrections(now: Double) -> (recent: Int, before: Int) {
        func sum(_ a: Double, _ b: Double) -> Int {
            Int((try? db.query("SELECT ifnull(sum(files),0) n FROM corrections WHERE at>=? AND at<?", [.double(a), .double(b)]))?.first?["n"].int ?? 0)
        }
        let month = 30.0 * 86_400
        return (sum(now - month, now + 1), sum(now - 2 * month, now - month))
    }

    // MARK: Reading and forgetting

    public func lessons() -> [Lesson] {
        var out: [Lesson] = []
        func cap(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
        for (k, label) in filingRules().sorted(by: { $0.key < $1.key }) {
            out.append(Lesson(kind: .filing(kind: k, label: label), text: "\(cap(NameLearning.plural(k))) go to \(label)"))
        }
        for r in (try? db.query("SELECT kind, pattern FROM name_styles ORDER BY kind")) ?? [] {
            guard let k = r["kind"].string, let p = r["pattern"].string else { continue }
            let shown = p.replacingOccurrences(of: "{mm}", with: "month").replacingOccurrences(of: "[{}]", with: "", options: .regularExpression)
            out.append(Lesson(kind: .naming(kind: k), text: "\(cap(NameLearning.plural(k))) are named like “\(shown)”"))
        }
        for r in (try? db.query("""
            SELECT p.words w, p.file_id f, x.name n FROM search_picks p JOIN files x ON x.id=p.file_id
            WHERE p.seen>=2 AND x.missing=0 ORDER BY p.at DESC LIMIT 30
            """)) ?? [] {
            guard let w = r["w"].string, let f = r["f"].int, let n = r["n"].string else { continue }
            out.append(Lesson(kind: .search(words: w, fileID: f), text: "“\(w)” brings up \(n) first"))
        }
        return out
    }

    public func forget(_ l: Lesson) throws {
        switch l.kind {
        case .filing(let k, let label): setSetting("forgottenFiling", forgottenFiling.union(["\(k)|\(label)"]).sorted().joined(separator: "\n"))
        case .naming(let k): try db.run("DELETE FROM name_styles WHERE kind=?", [.text(k)])
        case .search(let w, let f): try db.run("DELETE FROM search_picks WHERE words=? AND file_id=?", [.text(w), .int(f)])
        }
    }
    public func forgetEverythingLearned() throws {
        for l in lessons() { try forget(l) }
        try db.run("DELETE FROM search_picks")
        try db.run("DELETE FROM name_examples")
        try db.run("DELETE FROM corrections")
    }
}
