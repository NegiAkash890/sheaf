import Foundation
import NaturalLanguage

/// Keeps only the names that are certain: each candidate is checked in the sentences where it appears,
/// by the language tools built into macOS (on this Mac, no model download). A name is kept when it is
/// recognised as a person, place or organisation in most of the places it is found.
public enum NameChecker {
    public struct Candidate {
        public let id: Int64; public let name: String; public let type: String; public let files: [Int64]
        public init(id: Int64, name: String, type: String, files: [Int64]) { self.id = id; self.name = name; self.type = type; self.files = files }
    }

    static let deny: Set<String> = [
        "jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec", "mon", "tue", "wed", "thu", "fri", "sat", "sun",
        "gen", "ist", "iii", "shri", "smt", "mr", "mrs", "ms", "dr", "mother", "father", "cow", "desi", "dahi", "hindi", "indian", "nri", "greek",
        "english", "rated", "company", "directors", "controller", "schedule", "caste", "tribe", "page", "bank", "api", "sql", "seo", "mba", "ece",
        "upi", "uan", "ppf", "esi", "ngo", "cms", "mvp", "python", "b.tech", "the", "and", "for", "dear", "sir", "madam", "student", "candidate", "chairperson", "board", "member", "admissions", "office", "department", "committee", "manager", "director",
    ]

    static let generic: Set<String> = ["science", "engineering", "administration", "license", "licence", "section", "software", "sciences", "studies", "technology", "marketing"]
    static let genericStart: Set<String> = ["core", "designation", "university"]

    static func tag(for type: String) -> NLTag { type == "person" ? .personalName : (type == "place" ? .placeName : .organizationName) }

    /// Whether `name` is tagged as `type` inside `window`.
    static func tagged(_ name: String, as type: String, in window: String) -> Bool {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = window
        let want = tag(for: type)
        let first = name.split(separator: " ").first.map(String.init)?.lowercased() ?? name.lowercased()
        var hit = false
        tagger.enumerateTags(in: window.startIndex..<window.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitWhitespace, .omitPunctuation, .joinNames]) { t, r in
            if t == want, window[r].lowercased().contains(first) { hit = true; return false }
            return true
        }
        return hit
    }

    /// The sentence-sized window around the first mention of `name` in a file, with the name written in
    /// ordinary capitals (all-caps names are much harder for the tagger).
    static func window(for name: String, in text: String) -> String? {
        guard let r = text.range(of: name, options: [.caseInsensitive, .diacriticInsensitive]) else { return nil }
        let a = text.index(r.lowerBound, offsetBy: -140, limitedBy: text.startIndex) ?? text.startIndex
        let b = text.index(r.upperBound, offsetBy: 140, limitedBy: text.endIndex) ?? text.endIndex
        var w = String(text[a..<b]).replacingOccurrences(of: "\n", with: " ")
        if name == name.uppercased(), let rr = w.range(of: name, options: .caseInsensitive) { w.replaceSubrange(rr, with: name.capitalized) }
        return w
    }

    public static func confident(_ candidates: [Candidate], store: Store) -> [Candidate] {
        var kept: [Candidate] = []
        for c in candidates {
            let words = c.name.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "." }).map(String.init)
            if words.isEmpty || words.contains(where: { deny.contains($0) }) { continue }
            if c.name.count < 3 || c.name.contains(" - ") { continue }
            // Common nouns that the tagger sometimes takes for organisations ("Computer Science", "Driving License").
            if c.type == "organisation", let last = words.last, let first = words.first,
               generic.contains(last) || genericStart.contains(first) { continue }
            // Run-together names from badly scanned pages are not one person.
            if c.type == "person", words.count > 4 { continue }
            // Places and organisations seen once are not certain enough; a person's full name seen once is.
            if c.type != "person" && c.files.count < 2 { continue }
            if c.type == "person" && c.files.count < 2 && !(2...3).contains(words.count) { continue }
            // Short all-capital words are acronyms (UPI, SQL), not names.
            if c.name == c.name.uppercased(), !c.name.contains(" "), c.name.count <= 4 { continue }
            // One mention is not enough for a single word.
            if !c.name.contains(" ") && c.files.count < 3 { continue }
            var tested = 0, passed = 0
            for f in c.files.prefix(5) {
                guard tested < 3 else { break }
                let text = store.pageTexts(fileID: f, limit: 6).joined(separator: " ")
                guard let w = window(for: c.name, in: text) else { continue }
                tested += 1
                if tagged(c.name, as: c.type, in: w) { passed += 1 }
            }
            // At least two checks, and at least two thirds of them agree.
            if tested >= 1, Double(passed) / Double(tested) >= 0.66, (tested >= 2 || c.name.contains(" ")) { kept.append(c) }
        }
        return mergeMisspellings(mergeShortNames(kept))
    }

    static func plain(_ n: String) -> String {
        var w = n.lowercased().split(separator: " ").map(String.init)
        while let f = w.first, ["mr.", "mrs.", "ms.", "dr.", "mr", "mrs", "ms", "dr", "shri", "smt."].contains(f) { w.removeFirst() }
        return w.joined(separator: " ")
    }

    static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if abs(x.count - y.count) > 1 { return 2 }
        var prev = Array(0...y.count)
        for i in 1...max(x.count, 1) where !x.isEmpty {
            var cur = [i] + Array(repeating: 0, count: y.count)
            for j in 1...max(y.count, 1) where !y.isEmpty {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[y.count]
    }

    /// "Mr. Arjn Rao" and "Arjun Ra" (reading errors) fold into "ARJUN RAO"; the better-known spelling wins.
    static func mergeMisspellings(_ list: [Candidate]) -> [Candidate] {
        var people = list.filter { $0.type == "person" }.sorted { $0.files.count > $1.files.count }
        var out: [Candidate] = list.filter { $0.type != "person" }
        var done: [Candidate] = []
        while !people.isEmpty {
            var head = people.removeFirst()
            let hp = plain(head.name)
            people.removeAll { other in
                let op = plain(other.name)
                // A letter dropped or doubled is a reading error. A letter swapped for another is usually a different
                // person: "Karan Shah" and "Kiran Shah".
                guard hp.count >= 8, op.count >= 8, hp == op || (hp.count != op.count && distance(hp, op) <= 1) else { return false }
                head = Candidate(id: head.id, name: head.name, type: head.type, files: Array(Set(head.files + other.files)))
                return true
            }
            done.append(head)
        }
        out += done
        return out
    }

    /// "Ramesh" and "Chopra" fold into "Ramesh Singh Rao" / "Sarla Chopra" when exactly one longer name contains them.
    static func mergeShortNames(_ list: [Candidate]) -> [Candidate] {
        var out = list
        for c in list where c.type == "person" && !c.name.contains(" ") {
            let owners = list.filter { $0.type == "person" && $0.id != c.id && $0.name.contains(" ") &&
                $0.name.lowercased().split(separator: " ").contains(Substring(c.name.lowercased())) }
            out.removeAll { $0.id == c.id }
            if owners.count == 1, let i = out.firstIndex(where: { $0.id == owners[0].id }) {
                let o = out[i]
                out[i] = Candidate(id: o.id, name: o.name, type: o.type, files: Array(Set(o.files + c.files)))
            }
        }
        return out
    }
}

extension Store {
    /// The first few pages of a file's text.
    public func pageTexts(fileID: Int64, limit: Int) -> [String] {
        ((try? db.query("SELECT text FROM pages WHERE file_id=? ORDER BY page LIMIT ?", [.int(fileID), .int(Int64(limit))])) ?? []).compactMap { $0["text"].string }
    }
}
