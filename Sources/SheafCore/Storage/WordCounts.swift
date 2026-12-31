import Foundation

/// In how many files a word is, for a great many words. Asking the library for the files themselves means going to every page the word
/// is on; here the word index gives the numbers of the pages, and which file a page belongs to is known beforehand. Made for one round
/// of naming and then forgotten: it does not see what is read in the meantime.
final class WordCounts {
    private let db: Database
    /// The file of each page and each passage, as a number from 0; -1 for one that is gone.
    private var ofPage: [Int32] = [], ofChunk: [Int32] = []
    private var files = 0
    private var number: [Int64: Int32] = [:]
    private var known: [String: Int] = [:], rough: [String: Int] = [:]
    private var seen: [Int32] = []
    private var round: Int32 = 0
    private let lock = NSLock()

    init(_ db: Database) {
        self.db = db
        try? db.each("SELECT id FROM files WHERE missing=0", []) { number[$0.int(0)] = Int32(number.count) }
        files = number.count
        seen = [Int32](repeating: 0, count: files)
        func owners(_ table: String) -> [Int32] {
            let last = ((try? db.query("SELECT max(id) m FROM \(table)"))?.first?["m"].int ?? 0) ?? 0
            var out = [Int32](repeating: -1, count: Int(min(max(last, 0), 50_000_000)) + 1)
            try? db.each("SELECT id, file_id FROM \(table)", []) { r in
                let id = Int(r.int(0))
                guard id >= 0, id < 50_000_000 else { return }
                if id >= out.count { out.append(contentsOf: repeatElement(-1, count: id + 1 - out.count)) }
                out[id] = number[r.int(1)] ?? -1
            }
            return out
        }
        ofPage = owners("pages"); ofChunk = owners("chunks")
    }

    /// The same number as `Store.fileIDs(textContaining:).count`.
    func files(with term: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        if let n = known[term] { return n }
        let n = look(for: term)
        known[term] = n
        return n
    }
    /// About the same number, for saying how rare a word is. A word on thousands of pages is counted on the first two thousand, and the
    /// rest is taken to be like them: in a library of 25,000 files every collection asks about dozens of such words.
    func about(_ term: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        if let n = known[term] ?? rough[term] { return n }
        let most = 2000, q = Store.ftsPhrase(term)
        var guess = 0
        for (index, owner) in [("pages_fts", ofPage), ("chunks_fts", ofChunk)] {
            round += 1
            var rows = 0, last = 0, n = 0
            try? db.each("SELECT rowid FROM \(index) WHERE \(index) MATCH ? ORDER BY rowid LIMIT \(most)", [.text(q)]) { r in
                let id = Int(r.int(0))
                rows += 1; last = id
                guard id < owner.count, owner[id] >= 0 else { return }
                let f = Int(owner[id])
                if seen[f] != round { seen[f] = round; n += 1 }
            }
            if rows == most, last > 0 { guess = max(guess, min(files, Int(Double(n) * Double(owner.count) / Double(last + 1)))) }
        }
        guard guess > 0 else { let n = look(for: term); known[term] = n; return n }
        rough[term] = guess
        return guess
    }
    /// The same, without counting these files.
    func files(with term: String, outside ids: Set<Int64>) -> Int {
        lock.lock(); defer { lock.unlock() }
        let n = look(for: term)
        known[term] = n
        return n - ids.reduce(0) { $0 + ((number[$1].map { seen[Int($0)] == round } ?? false) ? 1 : 0) }
    }

    /// Marks every file that has the word with the number of this round, and counts them.
    private func look(for term: String) -> Int {
        round += 1
        var n = 0
        let q = Store.ftsPhrase(term)
        for (index, owner) in [("pages_fts", ofPage), ("chunks_fts", ofChunk)] {
            try? db.each("SELECT rowid FROM \(index) WHERE \(index) MATCH ?", [.text(q)]) { r in
                let id = Int(r.int(0))
                guard id < owner.count, owner[id] >= 0 else { return }
                let f = Int(owner[id])
                if seen[f] != round { seen[f] = round; n += 1 }
            }
        }
        return n
    }
}
