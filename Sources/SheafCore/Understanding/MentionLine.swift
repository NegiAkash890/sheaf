import Foundation

/// The line of a file that mentions someone: a few words before the name, the name as written, and a few after.
public struct MentionLine: Hashable, Sendable {
    public let before: String
    public let match: String
    public let after: String

    public init(before: String, match: String, after: String) {
        self.before = before; self.match = match; self.after = after
    }

    /// The first place `name` is written as whole words, whatever its capitals or the spaces between its words.
    /// Stops at the ends of the line it is on, and cuts long lines at a word.
    public static func find(_ name: String, in pages: [String], reach: Int = 48) -> MentionLine? {
        let words = name.split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }
        guard !words.isEmpty,
              let re = try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])" + words.joined(separator: "\\s+") + "(?![\\p{L}\\p{N}])", options: [.caseInsensitive])
        else { return nil }
        for page in pages {
            let ns = page as NSString
            guard let m = re.firstMatch(in: page, range: NSRange(location: 0, length: ns.length)) else { continue }
            let from = max(0, m.range.location - reach)
            let end = m.range.location + m.range.length
            let to = min(ns.length, end + reach + 24)
            // Whole characters only: a cut in the middle of an emoji would leave half of one.
            func text(_ a: Int, _ b: Int) -> String {
                b > a ? ns.substring(with: ns.rangeOfComposedCharacterSequences(for: NSRange(location: a, length: b - a))) : ""
            }
            let left = text(from, m.range.location), right = text(end, to)
            var b = left.components(separatedBy: .newlines).last ?? ""
            if from > 0, b.count == left.count, let gap = b.firstIndex(where: \.isWhitespace) { b = String(b[gap...]) }
            var a = right.components(separatedBy: .newlines).first ?? ""
            if to < ns.length, a.count == right.count, let gap = a.lastIndex(where: \.isWhitespace) { a = String(a[..<gap]) }
            func tidy(_ s: String) -> String { s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression) }
            let first = tidy(b), last = tidy(a)
            return MentionLine(before: String(first.drop(while: \.isWhitespace)), match: tidy(ns.substring(with: m.range)),
                               after: last.trimmingCharacters(in: .whitespaces).isEmpty ? "" : last)
        }
        return nil
    }
}

extension Store {
    /// For each file, the line that mentions `name`. Files where the name is not written out this way are left out.
    public func mentionLines(of name: String, in files: [Int64]) -> [Int64: MentionLine] {
        var out: [Int64: MentionLine] = [:]
        for id in files {
            if let line = MentionLine.find(name, in: pageTexts(fileID: id).map(\.text)) { out[id] = line }
        }
        return out
    }
}
