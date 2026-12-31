import Foundation

/// Answers that depend on nothing but the words they were worked out from, kept by those words. The same pages are asked about
/// again every time the collections are made, and only new files have anything new to say.
final class Memo<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [Int: Value] = [:]
    private let limit: Int
    init(limit: Int = 60_000) { self.limit = limit }

    func get(_ name: String, _ text: String, _ make: () -> Value) -> Value {
        var h = Hasher()
        h.combine(name); h.combine(text)
        let key = h.finalize()
        lock.lock()
        let known = kept[key]
        lock.unlock()
        if let known { return known }
        let made = make()
        lock.lock()
        if kept.count >= limit { kept.removeAll() }
        kept[key] = made
        lock.unlock()
        return made
    }
}

/// Finds many words in a text in one pass over it. Each word belongs to a row of a table, and the first row wins.
struct Finder: Sendable {
    /// Words by their first two letters, in the order of the rows.
    private let byStart: [UInt16: [(row: Int, word: [UInt8])]]
    init(_ rows: [[[UInt8]]]) {
        var by: [UInt16: [(row: Int, word: [UInt8])]] = [:]
        for (i, words) in rows.enumerated() {
            for w in words {
                precondition(w.count >= 2, "a word to look for has at least two letters")
                by[UInt16(w[0]) << 8 | UInt16(w[1]), default: []].append((i, w))
            }
        }
        byStart = by
    }
    /// The first row with a word that is in the text.
    func firstRow(in text: [UInt8]) -> Int? {
        guard text.count >= 2 else { return nil }
        var best = Int.max
        text.withUnsafeBufferPointer { t in
            for i in 0..<(t.count - 1) {
                guard let words = byStart[UInt16(t[i]) << 8 | UInt16(t[i + 1])] else { continue }
                for (row, w) in words {
                    if row >= best { break }
                    guard i + w.count <= t.count else { continue }
                    let same = w.withUnsafeBufferPointer { memcmp($0.baseAddress!, t.baseAddress! + i, w.count) == 0 }
                    if same { best = row }
                }
            }
        }
        return best == .max ? nil : best
    }
}

/// Regular expressions, made once and kept by their text. Making one takes longer than most of the matching done with it.
enum Patterns {
    private static let lock = NSLock()
    private static var kept: [String: NSRegularExpression] = [:]

    static func get(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression? {
        let key = "\(options.rawValue)|" + pattern
        lock.lock()
        let known = kept[key]
        lock.unlock()
        if let known { return known }
        guard let made = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        lock.lock()
        // Patterns made from what someone typed would pile up.
        if kept.count > 600 { kept.removeAll() }
        kept[key] = made
        lock.unlock()
        return made
    }
}
