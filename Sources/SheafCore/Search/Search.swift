import Foundation
import NaturalLanguage
import Accelerate

/// How a file was found. One file can be found in more than one way.
public enum FoundBy: String, CaseIterable, Hashable, Sendable {
    /// Words that were typed are in the file or in its name.
    case text
    /// The file is about what was typed, whatever words it uses.
    case meaning
    /// The picture shows what was typed.
    case photo
}

public struct SearchHit: Identifiable, Hashable {
    public var id: Int64 { file.id }
    public var file: FileRecord
    public var score: Double
    public var passage: String
    public var why: String
    /// Further down the ranking and not a literal match: shown only when the person asks for more.
    public var weak = false
    /// The PDF page the match is on (1 = first page), when known.
    public var page: Int? = nil
    /// Contains every quoted phrase and identifier typed (an invoice number, an error code).
    public var exact = false
    /// Found by words alone because the embedding model was not available (still downloading, or not running).
    public var wordsOnly = false
    /// How far this file's meaning score stands above all files for this search (z-score). Meaning-only
    /// results need to stand out; most files land near 0 for any query.
    public var z: Double? = nil
    /// Every word typed is in the file's name.
    public var nameMatch = false
    /// Nothing of the kind asked for ("videos") fitted the other words, so every kind of file was searched.
    public var beyondKind = false
    /// Empty for lists that are not a search by words: everything in a collection, or "pdfs from last week".
    public var foundBy: Set<FoundBy> = []
}

/// What a query asks for literally, besides its meaning.
public struct QueryParts: Equatable {
    /// "Quoted phrases", which must appear as typed.
    public var phrases: [String] = []
    /// Invoice numbers, error codes, versions, emails, code names: tokens that only make sense exactly.
    public var identifiers: [String] = []
    /// People's names, and names of two words or more (places, organisations): found exactly, like IDs.
    public var names: [String] = []
    /// Content words: names, nouns, adjectives, numbers.
    public var words: [String] = []
    /// Terms a file has to contain to be an exact match.
    public var must: [String] { phrases + identifiers + names }
    public var all: [String] { phrases + identifiers + names + words }

    /// Names in the query, by Apple's on-device name recogniser. A single place or organisation word
    /// ("Japan") stays an ordinary word, so "photos from the Japan trip" still finds Kyoto photos.
    static func names(in text: String) -> [String] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var out: [String] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitPunctuation, .omitWhitespace, .joinNames]) { tag, range in
            let name = String(text[range])
            let words = name.split(separator: " ").count
            if tag == .personalName || ((tag == .placeName || tag == .organizationName) && words >= 2) { out.append(name) }
            return true
        }
        // The recogniser needs a sentence around a name; a query that is only a name ("Dev Malhotra")
        // often gets no tag. Two or three capitalised words and nothing else are taken as a name.
        let tokens = text.split(separator: " ")
        if out.isEmpty, (2...3).contains(tokens.count),
           tokens.allSatisfy({ $0.first?.isUppercase == true && $0.allSatisfy(\.isLetter) && $0.count >= 2 }) {
            out.append(tokens.joined(separator: " "))
        }
        return out
    }

    public static func parse(_ query: String) -> QueryParts {
        var p = QueryParts()
        let full = NSRange(query.startIndex..., in: query)
        let quote = Patterns.get("[\"“”]([^\"“”]{2,}?)[\"“”]")!
        for m in quote.matches(in: query, range: full) {
            if let r = Range(m.range(at: 1), in: query) {
                let t = query[r].trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { p.phrases.append(t) }
            }
        }
        let rest = quote.stringByReplacingMatches(in: query, range: full, withTemplate: " ")
        var plain: [String] = []
        for raw in rest.split(whereSeparator: { $0.isWhitespace }) {
            let t = raw.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?()[]{}'\"“”‘’₹$€£¥#"))
            if isIdentifier(t) { p.identifiers.append(t) } else { plain.append(t) }
        }
        p.names = names(in: plain.joined(separator: " "))
        p.words = SemanticSearch.words(plain.joined(separator: " ")).filter { w in !p.must.contains { $0.lowercased().contains(w) } }
        p.phrases = unique(p.phrases); p.identifiers = unique(p.identifiers); p.names = unique(p.names); p.words = unique(p.words)
        return p
    }

    /// INV-2043, E1023, 0x80070005, v2.3.1, 104238, arjun@mail.com, parse_query, useEffect.
    /// A plain year (2024) or a short number is an ordinary word, not something to insist on.
    static func isIdentifier(_ t: String) -> Bool {
        guard t.count >= 3 else { return false }
        let letters = t.contains { $0.isLetter }, digits = t.filter(\.isNumber).count
        if letters && digits > 0 { return true }
        // Long numbers, as typed or grouped: 104238, 28,500, 1.25.000, 98-7654.
        if !letters && digits >= 5 && t.allSatisfy({ $0.isNumber || "-./,".contains($0) }) { return true }
        if t.contains("_") || t.contains("@") { return t.contains { $0.isLetter || $0.isNumber } }
        // camelCase: a lowercase letter followed by an uppercase one inside the word.
        let chars = Array(t)
        return zip(chars, chars.dropFirst()).contains { $0.isLowercase && $1.isUppercase }
    }

    static func unique(_ xs: [String]) -> [String] {
        var seen = Set<String>(); return xs.filter { seen.insert($0.lowercased()).inserted }
    }
}

/// Natural-language search. The query is embedded locally and compared with every
/// stored passage; a file ranks by its best passage. Rare query words that literally
/// appear in a passage add a small boost, so exact terms are not lost in the vector.
public final class SemanticSearch: @unchecked Sendable {
    let store: Store
    let ai: OllamaClient
    public init(store: Store, ai: OllamaClient) { self.store = store; self.ai = ai }

    /// Content words of the query (nouns, adjectives, names, numbers), found with the
    /// on-device part-of-speech tagger, so filler words do not count as exact matches.
    static let helperVerbs: Set<String> = [
        "are", "was", "were", "been", "being", "have", "has", "had", "does", "did", "doing", "get", "got", "gets", "find",
        "found", "show", "shows", "want", "wanted", "need", "needs", "needed", "make", "made", "look", "looking", "see", "saw",
        "give", "gave", "take", "took", "put", "use", "used", "know", "knew", "think", "say", "said", "can", "could", "should",
        "would", "will", "shall", "may", "might", "must", "let", "keep", "kept", "went", "come", "came", "open", "tell", "told",
        "mention", "mentions", "mentioned", "talk", "talks", "talked", "about", "remember", "send", "sent", "check",
    ]
    static func words(_ s: String) -> [String] {
        let tagger = NLTagger(tagSchemes: [.nameTypeOrLexicalClass])
        tagger.string = s
        var out: [String] = []
        let keep: Set<NLTag> = [.noun, .adjective, .number, .personalName, .placeName, .organizationName, .otherWord]
        tagger.enumerateTags(in: s.startIndex..<s.endIndex, unit: .word, scheme: .nameTypeOrLexicalClass,
                             options: [.omitPunctuation, .omitWhitespace]) { tag, range in
            let w = s[range].lowercased()
            // Verbs count too ("meeting", "training", "billing" are often tagged as verbs), except the
            // everyday ones that only carry the sentence ("find", "need", "show").
            let wordy = tag == .verb && !SemanticSearch.helperVerbs.contains(w)
            if let tag, keep.contains(tag) || wordy, w.count >= 3 { out.append(w) }
            return true
        }
        return out
    }

    /// The vectors of all passages, held in memory between searches as one block, one byte a number. A search is a few products of a
    /// matrix and a vector. The words of a passage stay in the library and are fetched only for the results that are shown.
    final class PassageIndex {
        let key: String
        let dim: Int
        let chunkIDs: [Int64], fileIDs: [Int64]
        /// Which file each passage belongs to, as a number from 0, so that a search counts in lists instead of dictionaries.
        let slot: [Int32]
        let files: [Int64]
        /// A passage of a few words, and one that holds nothing but Apple's picture labels.
        let tiny: [Bool], onlyLabels: [Bool]
        private let numbers: [Int8]
        private let scale: [Float]
        /// Passages are saved in the order of their ids, so a place is found by halving.
        func row(_ chunk: Int64) -> Int? {
            var lo = 0, hi = chunkIDs.count - 1
            while lo <= hi {
                let mid = (lo + hi) / 2, v = chunkIDs[mid]
                if v == chunk { return mid }
                if v < chunk { lo = mid + 1 } else { hi = mid - 1 }
            }
            return nil
        }

        /// `read` hands over each passage: its id, its file, its vector as stored, whether it is tiny, and whether it is only labels.
        init(key: String, room: Int, read: (_ add: (Int64, Int64, UnsafeRawBufferPointer, Bool, Bool) -> Void) throws -> Void) rethrows {
            var ids: [Int64] = [], of: [Int64] = [], small: [Bool] = [], labels: [Bool] = []
            var all: [Int8] = [], sizes: [Float] = [], d = 0
            try read { chunk, file, bytes, isTiny, isLabels in
                let n = VectorMath.dimension(bytes)
                if d == 0 { d = n; all.reserveCapacity(n * room) }
                guard n == d, n > 0 else { return }
                if VectorMath.isPacked(bytes) {
                    sizes.append(VectorMath.packedScale(bytes))
                    all.append(contentsOf: VectorMath.packedNumbers(bytes))
                } else {
                    // Stored by an earlier version, one number in four bytes.
                    var v = [Float](repeating: 0, count: n)
                    v.withUnsafeMutableBufferPointer { VectorMath.unpack(bytes, into: $0.baseAddress!) }
                    let (ints, s) = VectorMath.shrink(v)
                    sizes.append(s); all.append(contentsOf: ints)
                }
                ids.append(chunk); of.append(file); small.append(isTiny); labels.append(isLabels)
            }
            var place: [Int64: Int32] = [:], names: [Int64] = [], slots: [Int32] = []
            slots.reserveCapacity(of.count)
            for f in of {
                if let p = place[f] { slots.append(p); continue }
                let p = Int32(names.count)
                place[f] = p; names.append(f); slots.append(p)
            }
            self.key = key; dim = d; chunkIDs = ids; fileIDs = of; slot = slots; files = names
            tiny = small; onlyLabels = labels; numbers = all; scale = sizes
        }

        /// Similarity of the query to every passage (vectors are normalised, so this is the cosine).
        func scores(_ q: [Float]) -> [Float] {
            let n = chunkIDs.count, d = dim
            var out = [Float](repeating: 0, count: n)
            guard q.count == d, n > 0 else { return out }
            let step = 256
            var wide = [Float](repeating: 0, count: min(step, n) * d)
            numbers.withUnsafeBufferPointer { all in
                var from = 0
                while from < n {
                    let m = min(step, n - from)
                    vDSP_vflt8(all.baseAddress! + from * d, 1, &wide, 1, vDSP_Length(m * d))
                    out.withUnsafeMutableBufferPointer { o in
                        vDSP_mmul(wide, 1, q, 1, o.baseAddress! + from, 1, vDSP_Length(m), 1, vDSP_Length(d))
                    }
                    from += m
                }
            }
            vDSP_vmul(out, 1, scale, 1, &out, 1, vDSP_Length(n))
            return out
        }
    }

    /// One in-memory index per database, rebuilt only when passages are added, changed or removed.
    final class PassageCache: @unchecked Sendable {
        static let shared = PassageCache()
        private let lock = NSLock()
        private var map: [ObjectIdentifier: PassageIndex] = [:]
        private var pictures: [ObjectIdentifier: PassageIndex] = [:]
        func index(for store: Store) throws -> PassageIndex {
            let key = store.passageKey()
            lock.lock(); defer { lock.unlock() }
            if let c = map[ObjectIdentifier(store)], c.key == key { return c }
            let built = try store.passageIndex(key: key)
            map[ObjectIdentifier(store)] = built
            return built
        }
        /// The same for photos: one vector each.
        func pictures(for store: Store, tag: String) throws -> PassageIndex {
            let key = store.pictureKey(tag: tag)
            lock.lock(); defer { lock.unlock() }
            if let c = pictures[ObjectIdentifier(store)], c.key == key { return c }
            let built = try store.pictureIndex(tag: tag, key: key)
            pictures[ObjectIdentifier(store)] = built
            return built
        }
        func forget(_ store: Store) { lock.lock(); map[ObjectIdentifier(store)] = nil; pictures[ObjectIdentifier(store)] = nil; lock.unlock() }
    }

    /// Lets go of what is only kept to make the next search quick. It is made again when a search field gets the cursor.
    public static func rest(_ store: Store) { PassageCache.shared.forget(store) }

    /// What a search meant, by the model that said so and the words, so that going back to a search does not ask the model again.
    final class Meanings: @unchecked Sendable {
        static let shared = Meanings()
        private let lock = NSLock()
        private var kept: [String: [Float]] = [:]
        private var order: [String] = []
        func get(_ k: String) -> [Float]? { lock.lock(); defer { lock.unlock() }; return kept[k] }
        func keep(_ k: String, _ v: [Float]) {
            lock.lock(); defer { lock.unlock() }
            if kept.updateValue(v, forKey: k) == nil { order.append(k) }
            if order.count > 60 { kept[order.removeFirst()] = nil }
        }
    }

    /// Gets everything a first search needs, so it is as quick as the next: the model in memory, the passages, and Apple's word tagger.
    /// Called when a search field gets the cursor.
    public func warmUp() async {
        _ = QueryParts.parse("rent agreement")
        _ = QueryFilters.parse("rent agreement")
        _ = try? PassageCache.shared.index(for: store)
        _ = try? await vector("rent agreement", patience: nil)
    }

    /// Hybrid search. Meaning (the query embedded and compared with every passage) is combined with
    /// exact words found in the whole text of each file and in file names. Files that contain every
    /// quoted phrase and identifier typed come first. Without the embedding model (still downloading,
    /// or not running), words alone still find files.
    /// Meaning-only results below this z-score are held back as noise.
    public static var noiseZ: Double { Double(ProcessInfo.processInfo.environment["SHEAF_NOISE_Z"] ?? "") ?? 2.2 }

    /// How much the words themselves count beside the meaning. As much, with either reader; with the table of words alone it was three times.
    static func trustInWords(_ ai: OllamaClient) -> Double {
        ProcessInfo.processInfo.environment["SHEAF_WORDS_COUNT"].flatMap(Double.init) ?? 1
    }

    /// How close a photo must be to the words typed to count as showing them. Measured on 100 real photos: the right
    /// ones scored 0.71 or more, the best wrong ones 0.67 or less when nothing fitting was there.
    public static var pictureLine: Double { Double(ProcessInfo.processInfo.environment["SHEAF_PICTURE_LINE"] ?? "") ?? 0.69 }

    /// Words always sit closer to words than to a picture. A photo that clearly shows what was typed gets this much back, so it is not
    /// lost behind documents that only share a word. Not for screenshots: their text already speaks for them.
    static let pictureLift = 0.03

    /// A photo's stored text when it holds nothing but Apple's picture labels (see Indexer.look).
    static func onlyLabels(_ text: String) -> Bool { text.hasPrefix("Shows: ") && !text.contains("\n") }

    /// The words that are really in a photo, without the description and labels stored in front of them (see Indexer.look).
    static func ownWords(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        let after = lines.firstIndex { $0.hasPrefix("Shows: ") } ?? 0
        return lines.dropFirst(after + 1).joined(separator: "\n")
    }

    /// The meaning of the words, from the local model. With `patience`, gives up after that many seconds: while files are being read
    /// the model has a queue, and exact words now are worth more than meaning in half a minute.
    private func vector(_ words: String, patience: Double?) async throws -> [Float]? {
        let ai = self.ai, key = ai.embedModel + "|" + words
        if let known = Meanings.shared.get(key) { return known }
        guard let patience else {
            let v = try await ai.embed([words], kind: .query).first
            if let v { Meanings.shared.keep(key, v) }
            return v
        }
        return try await withThrowingTaskGroup(of: [Float]?.self) { group in
            group.addTask { try await ai.embed([words], kind: .query).first }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(patience * 1_000_000_000))
                throw AIError("The local AI is busy reading files")
            }
            defer { group.cancelAll() }
            return try await group.next() ?? nil
        }
    }

    /// A word for a kind of file narrows the search to that kind. When nothing of that kind fits the other words, the words are
    /// looked for in every file instead: "spreadsheet training certificate" may be a PDF.
    /// Without `meaning` only words count and no model is asked: the answer that is there at once, while the full one is on its way.
    public func search(_ query: String, limit: Int = 200, within: Set<Int64>? = nil, patience: Double? = nil,
                       pictures: Bool = true, meaning: Bool = true) async throws -> [SearchHit] {
        let hits = try await find(query, limit: limit, within: within, patience: patience, filtering: true, pictures: pictures, meaning: meaning)
        guard hits.allSatisfy({ $0.weak }) else { return hits }
        let filters = QueryFilters.parse(query)
        guard filters.onlyKinds, !filters.rest.trimmingCharacters(in: .whitespaces).isEmpty else { return hits }
        let wide = try await find(query, limit: limit, within: within, patience: patience, filtering: false, pictures: pictures, meaning: meaning)
        guard wide.contains(where: { !$0.weak }) else { return hits }
        return wide.map { h in var h = h; h.beyondKind = true; return h }
    }

    private func find(_ query: String, limit: Int, within: Set<Int64>?, patience: Double?, filtering: Bool,
                      pictures: Bool, meaning: Bool) async throws -> [SearchHit] {
        var q = QueryFilters.plain(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !q.isEmpty else { return [] }
        // Kind, age, size, folder and name ("pkg files", "pdfs from last week about rent") are filters,
        // one lookup on the files table. Only what is left is searched by meaning; with nothing left,
        // no model is called at all.
        let filters = filtering ? QueryFilters.parse(q) : QueryFilters()
        var allowed: Set<Int64>? = within
        if !filters.isEmpty {
            var ids = store.fileIDs(passing: filters)
            if let within { ids.formIntersection(within) }
            allowed = ids
            let rest = filters.rest.trimmingCharacters(in: .whitespaces)
            if rest.isEmpty { return try listing(ids, filters: filters, limit: limit) }
            q = rest
        }
        let parts = QueryParts.parse(q)
        var qv: [Float]?
        var embedError: Error?
        if meaning { do { qv = try await vector(q, patience: patience) } catch { embedError = error } }
        // A search that was dropped for a newer one stops here instead of finishing for nobody.
        try Task.checkCancellation()
        if qv == nil, parts.all.isEmpty { if let embedError { throw embedError }; return [] }

        // 1. Exact words in the whole text and in names. Rare words count for more than common ones.
        let index = try PassageCache.shared.index(for: store)
        let n = Double(max(1, store.searchableFileCount(), index.files.count))
        var holders: [String: Set<Int64>] = [:]
        var inName: [Int64: Bool] = [:]
        var idf: [String: Double] = [:]
        var namesWith: [String: Set<Int64>] = [:]
        func filesNamed(_ t: String) -> Set<Int64> {
            if let known = namesWith[t] { return known }
            let ids = store.fileIDs(nameContaining: t)
            namesWith[t] = ids
            return ids
        }
        for t in parts.all {
            let named = filesNamed(t)
            for f in named { inName[f] = true }
            let has = store.fileIDs(textContaining: t).union(named)
            holders[t] = has
            idf[t] = log(1 + n / Double(1 + has.count))
        }
        let idfTotal = max(idf.values.reduce(0, +), 1e-9)
        var lexical: [Int64: Double] = [:]
        for t in parts.all { for f in holders[t] ?? [] { lexical[f, default: 0] += (idf[t] ?? 0) / idfTotal } }

        let trust = SemanticSearch.trustInWords(ai)
        // 2. Meaning: the best passage of every embedded file. Words that sit in that same passage
        //    count for more than words found elsewhere in the file.
        var bestSim: [Int64: (sim: Double, row: Int)] = [:]
        var about: [Int64: Double] = [:]      // the same without the help of shared words: what the label "Meaning" goes by
        if let qv, !index.chunkIDs.isEmpty {
            let sims = index.scores(qv)
            var near = [Double](repeating: 0, count: sims.count)
            for t in parts.all {
                let share = (idf[t] ?? 0) / idfTotal * trust
                for c in store.chunkIDs(containing: t) { if let i = index.row(c) { near[i] += share } }
            }
            var top = [Double](repeating: -2, count: index.files.count), topRow = [Int](repeating: -1, count: index.files.count)
            var plain = [Double](repeating: -2, count: index.files.count)
            for i in 0..<sims.count {
                // A passage of a few words ("documentation.", a bare file name) sits close to every short
                // query; it counts for less.
                let own = Double(sims[i]) - (index.tiny[i] ? 0.06 : 0)
                let f = Int(index.slot[i]), v = own + 0.08 * near[i]
                if v > top[f] { top[f] = v; topRow[f] = i }
                if own > plain[f] { plain[f] = own }
            }
            bestSim.reserveCapacity(top.count); about.reserveCapacity(top.count)
            for (f, id) in index.files.enumerated() where topRow[f] >= 0 { bestSim[id] = (top[f], topRow[f]); about[id] = plain[f] }
        }

        // Photos that show what was typed. Compared on their own, against a fixed line, so the scores of
        // documents and what counts as noise among them do not change.
        // For a photo with no text of its own, only Apple's labels ("Shows: animal, fish, water"), what the
        // picture model saw decides its place. Those labels are broad, and text always sits closer to text than a picture does.
        var shows: [Int64: Double] = [:], seen: [Int64: Double] = [:]
        if pictures, let qv, let model = ai.pictureModel {
            let photos = try PassageCache.shared.pictures(for: store, tag: OllamaClient.pictureTag(model))
            let line = SemanticSearch.pictureLine   // once: reading the environment for every photo is slow
            for (i, s) in photos.scores(qv).enumerated() {
                let f = photos.fileIDs[i]
                if Double(s) >= line { shows[f] = Double(s) }
                if let b = bestSim[f], index.onlyLabels[b.row] { seen[f] = Double(s) + (Double(s) >= line ? SemanticSearch.pictureLift : 0) }
            }
        }

        // How unusual each file's meaning score is for this query. Short queries give every file a similar
        // score, so the raw number says little; standing out from the crowd says more.
        var mu = 0.0, sd = 1.0
        if !bestSim.isEmpty {
            let v = bestSim.values.map(\.sim)
            mu = v.reduce(0, +) / Double(v.count)
            sd = max(1e-6, (v.map { ($0 - mu) * ($0 - mu) }.reduce(0, +) / Double(v.count)).squareRoot())
        }
        var aboutLine = Double.infinity
        if !about.isEmpty {
            let v = Array(about.values), m = v.reduce(0, +) / Double(v.count)
            aboutLine = m + SemanticSearch.noiseZ * max(1e-6, (v.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(v.count)).squareRoot())
        }
        // Words typed that are in a file's name: all of them is a strong sign it is the file meant.
        let nameWords = parts.words.filter { $0.count >= 3 }
        var nameAll: Set<Int64> = []
        if !nameWords.isEmpty {
            nameAll = nameWords.dropFirst().reduce(filesNamed(nameWords[0])) { $0.intersection(filesNamed($1)) }
        }

        let must = parts.must
        func isExact(_ f: Int64) -> Bool { !must.isEmpty && must.allSatisfy { holders[$0]?.contains(f) ?? false } }
        let pages = store.bestPages(any: parts.all)

        // 3. One score per file.
        let candidates = Set(bestSim.keys).union(lexical.keys).union(shows.keys).filter { allowed?.contains($0) ?? true }
        // The file you usually open for these words comes first; one opened once is only nudged up.
        let picks = store.picks(for: q)
        var scored: [(fid: Int64, base: Double, exact: Bool)] = []
        for f in candidates {
            let lex = lexical[f] ?? 0, named = inName[f] ?? false
            let meaning = seen[f] ?? max(bestSim[f]?.sim ?? 0, shows[f] ?? 0)
            let base = qv != nil ? meaning + 0.05 * trust * lex + (named ? 0.03 : 0) : lex + (named ? 0.1 : 0)
            scored.append((f, base + (picks[f]?.nudge ?? 0), isExact(f)))
        }
        // Exact matches first, then files named with every word typed ("meeting" → "Notes for meeting.txt"),
        // then the rest by score.
        func tier(_ x: (fid: Int64, base: Double, exact: Bool)) -> Int { picks[x.fid]?.usual == true ? 3 : x.exact ? 2 : (nameAll.contains(x.fid) ? 1 : 0) }
        scored.sort { (tier($0), $0.base) > (tier($1), $1.base) }
        let top = scored.prefix(limit)
        guard !top.isEmpty else { return [] }
        let topLoose = top.first { !$0.exact }?.base ?? top.first!.base

        let records = try store.files(ids: top.map(\.fid))
        let texts = store.passageTexts(top.compactMap { bestSim[$0.fid].map { index.chunkIDs[$0.row] } })
        return try top.enumerated().compactMap { (rank, item) in
            guard let f = records[item.fid] else { return nil }
            let matched = parts.all.filter { holders[$0]?.contains(item.fid) ?? false }
            // The passage shown: the best passage by meaning, unless it does not contain the words that
            // matched; then the excerpt around those words, which also tells the page.
            var passage = "", page: Int?
            let chunk = bestSim[item.fid].flatMap { texts[index.chunkIDs[$0.row]] }
            let chunkHasWords = chunk.map { c in matched.contains { c.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil } } ?? false
            if let hit = pages[item.fid], !matched.isEmpty, chunk == nil || !chunkHasWords {
                passage = hit.snippet; page = hit.page > 0 ? hit.page : nil
            } else if let chunk {
                passage = chunk
                if rank < 40 { page = store.page(fileID: item.fid, containing: chunk) }
            } else {
                passage = (try? f.summary ?? store.excerpt(fileID: item.fid, maxChars: 160)) ?? ""
            }
            // Found by meaning alone and not standing out from the other files (z under 2.2, set on the
            // golden set: every right answer found that way scored 2.3 or more): noise, so held back.
            let z = bestSim[item.fid].map { ($0.sim - mu) / sd }
            let usual = picks[item.fid]?.usual == true
            let noise = !usual && shows[item.fid] == nil && !item.exact && matched.isEmpty && !nameAll.contains(item.fid) && (z.map { $0 < SemanticSearch.noiseZ } ?? false)
            let weak = noise || !(item.exact || rank < 5 || item.base >= topLoose - 0.12 || !matched.isEmpty)
            var why: String
            if usual { why = "You usually open this" }
            else if item.exact { why = "Exact match" }
            else if qv == nil { why = matched.isEmpty ? "Related" : "Word match" }
            else { why = item.base >= topLoose - 0.005 ? "Best match" : (item.base >= topLoose - 0.03 ? "Close match" : "Related") }
            if !item.exact, !usual, let s = shows[item.fid], seen[item.fid] != nil || s >= bestSim[item.fid]?.sim ?? 0 { why += " · by what the photo shows" }
            if !matched.isEmpty { why += " · contains “\(matched.joined(separator: "”, “"))”" }
            var hit = SearchHit(file: f, score: item.base + (item.exact ? 1 : 0), passage: passage, why: why, weak: weak)
            hit.page = page; hit.exact = item.exact; hit.wordsOnly = qv == nil
            hit.z = z
            hit.nameMatch = nameAll.contains(item.fid)
            // What a photo is said to show (Apple's labels, or a model's description) is not text in the file.
            let told = ["labels", "vision"].contains(f.extractMethod ?? "")
            let own = told ? SemanticSearch.ownWords((try? store.excerpt(fileID: item.fid, maxChars: 2000)) ?? "") : ""
            let inText = !told ? !matched.isEmpty || item.exact : matched.contains {
                own.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil || store.fileIDs(nameContaining: $0).contains(item.fid)
            }
            let near = about[item.fid].map { $0 >= aboutLine } ?? false
            if inText || hit.nameMatch { hit.foundBy.insert(.text) }
            if shows[item.fid] != nil || (told && (near || (!matched.isEmpty && !inText))) { hit.foundBy.insert(.photo) }
            if near && !told { hit.foundBy.insert(.meaning) }
            if hit.foundBy.isEmpty, qv != nil { hit.foundBy.insert(told ? .photo : .meaning) }
            return hit
        }
    }

    /// Files that pass the filters when nothing else was asked: newest first, with size and date.
    func listing(_ ids: Set<Int64>, filters: QueryFilters, limit: Int) throws -> [SearchHit] {
        let files = try store.files(ids: Array(ids)).values.sorted { $0.mtime > $1.mtime }.prefix(limit)
        let df = DateFormatter(); df.dateStyle = .medium; df.timeStyle = .none
        let label = filters.filters.map(\.label).joined(separator: " · ")
        return files.map { f in
            let size = ByteCountFormatter.string(fromByteCount: f.size, countStyle: .file)
            return SearchHit(file: f, score: f.mtime, passage: "\(size) · modified \(df.string(from: Date(timeIntervalSince1970: f.mtime)))", why: label)
        }
    }

    // MARK: Searching by related things

    /// Things connected to a search: names (people, places, organisations, products) and
    /// groups that match the query's words, plus names that several of the results share.
    /// Each one can be opened to see every file connected to it. No model call is needed.
    public func things(for query: String, hits: [SearchHit]) throws -> [Thing] {
        var out: [Thing] = []
        var seen = Set<String>()
        let words = SemanticSearch.words(query)
        // 1. Groups whose name matches the words typed.
        let clusters = try store.clusters()
        for c in clusters where !c.label.isEmpty {
            let label = c.label.lowercased()
            if words.contains(where: { label.contains($0) }) {
                out.append(Thing(kind: .group, refID: c.id, name: c.label, detail: "group", fileCount: c.memberIDs.count))
            }
        }
        // 1b. Collections the best results belong to: where the answer lives, even when its name
        //     does not contain the words typed.
        var inGroup: [Int64: Int] = [:]
        let top = hits.filter { !$0.weak }.prefix(8)
        for h in top { for c in clusters where c.memberIDs.contains(h.file.id) { inGroup[c.id, default: 0] += 1 } }
        for (cid, n) in inGroup.sorted(by: { ($0.value, $1.key) > ($1.value, $0.key) })
            where (n >= 2 || (top.first.map { h in clusters.first { $0.id == cid }?.memberIDs.contains(h.file.id) ?? false } ?? false))
                  && !out.contains(where: { $0.kind == .group && $0.refID == cid }) {
            guard let c = clusters.first(where: { $0.id == cid }), !c.label.isEmpty else { continue }
            out.append(Thing(kind: .group, refID: c.id, name: c.label, detail: "group", fileCount: c.memberIDs.count))
            if out.filter({ $0.kind == .group }).count >= 4 { break }
        }
        // 2. Names that match the words typed.
        for (e, n) in try store.entities(matching: words, limit: 8) where seen.insert("e\(e.id)").inserted {
            out.append(Thing(kind: .name, refID: e.id, name: e.name, detail: e.type, fileCount: n))
        }
        // 3. Names several of the results share. Names found in a large share of all files
        //    (the owner's own name, their country) are left out: they relate to everything.
        let total = max(1, try store.counts().indexed)
        let common = max(8, total / 10)
        var shared: [Int64: Int] = [:]
        for h in hits.prefix(8) { for e in try store.entities(fileID: h.file.id) { shared[e.id, default: 0] += 1 } }
        for (id, n) in shared.sorted(by: { ($0.value, $1.key) > ($1.value, $0.key) }) where n >= 2 && !seen.contains("e\(id)") {
            let count = try store.fileIDs(entityID: id).count
            guard count <= common, let e = try store.entity(id) else { continue }
            seen.insert("e\(id)")
            out.append(Thing(kind: .name, refID: id, name: e.name, detail: e.type, fileCount: count))
        }
        return Array(out.prefix(12))
    }

    /// Every file connected to a thing.
    public func files(for thing: Thing) throws -> [SearchHit] {
        let ids: [Int64]
        switch thing.kind {
        case .name: ids = try store.fileIDs(entityID: thing.refID)
        case .group: ids = try store.clusters().first { $0.id == thing.refID }?.memberIDs ?? []
        }
        let records = try store.files(ids: ids)
        return try ids.compactMap { id in
            guard let f = records[id] else { return nil }
            let why = thing.kind == .name ? "Mentions \(thing.name)" : "In the collection “\(thing.name)”"
            return SearchHit(file: f, score: 1, passage: try f.summary ?? store.excerpt(fileID: id, maxChars: 160), why: why)
        }
    }

    /// Files most like a given file, by the meaning of their content. No model call.
    public func similar(to fileID: Int64, limit: Int = 12) throws -> [SearchHit] {
        let table = try store.groupingTable()
        guard let r = table.row[fileID] else { return [] }
        let near = table.nearest([r], k: 0, line: -1, most: limit)[0]
        let ranked = near.best.map { (table.ids[$0.row], $0.s) }
        return try ranked.compactMap { (id, s) in
            guard s > 0.5, let f = try store.file(id) else { return nil }
            return SearchHit(file: f, score: Double(s), passage: try f.summary ?? store.excerpt(fileID: id, maxChars: 160),
                             why: "\(Int((s * 100).rounded()))% similar in meaning")
        }
    }
}

/// Something a search can pivot on: a name found in files, or a group.
public struct Thing: Identifiable, Hashable {
    public enum Kind: String { case name, group }
    public var kind: Kind
    public var refID: Int64
    public var name: String
    public var detail: String
    public var fileCount: Int
    public var id: String { "\(kind.rawValue)-\(refID)" }
    public init(kind: Kind, refID: Int64, name: String, detail: String, fileCount: Int) {
        self.kind = kind; self.refID = refID; self.name = name; self.detail = detail; self.fileCount = fileCount
    }
}
