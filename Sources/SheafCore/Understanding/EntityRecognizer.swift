import Foundation
import NaturalLanguage

/// Named-entity recognition with Apple's on-device NaturalLanguage model.
public enum EntityRecognizer {
    public static func recognize(_ text: String, limit: Int = 12) -> [(name: String, type: String)] {
        let sample = String(text.prefix(6000))
        guard !sample.isEmpty else { return [] }
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = sample
        var counts: [String: (name: String, type: String, n: Int)] = [:]
        // What a name is does not change within a text, and a name is often there many times.
        var known: [String: (key: String, type: String)] = [:]
        let words = WordFinder(sample)
        let opts: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .joinNames]
        tagger.enumerateTags(in: sample.startIndex..<sample.endIndex, unit: .word, scheme: .nameType, options: opts) { tag, range in
            let type: String
            switch tag {
            case .personalName?: type = "person"
            case .placeName?: type = "place"
            case .organizationName?: type = "organisation"
            default: return true
            }
            let name = String(sample[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard name.count >= 3, name.count <= 60 else { return true }
            if let k = known[type + name] {
                if k.type != "none" { counts[k.key] = (name, k.type, (counts[k.key]?.n ?? 0) + 1) }
                return true
            }
            // The tagger guesses the kind from capitals and nearby words; fix the usual mistakes.
            let lower = name.lowercased()
            let seenLower = lower != name && words.has(lower)
            var fixed = EntityRules.correct(name: name, type: type, lowercaseSeen: seenLower)
            if fixed == "person", !name.contains(" "), words.afterPlaceWord(name) { fixed = "place" }
            let key = Store.normalizeEntity(name)
            known[type + name] = (key, fixed)
            if fixed == "none" { return true }
            counts[key] = (name, fixed, (counts[key]?.n ?? 0) + 1)
            return true
        }
        return counts.values.sorted { ($0.n, $1.name) > ($1.n, $0.name) }.prefix(limit).map { ($0.name, $0.type) }
    }
}

/// Finds whole words in one text, many times over. A regular expression for every name on a page took longer than finding the names.
struct WordFinder {
    private let text: String
    private let bytes: [UInt8], small: [UInt8]
    /// Where each word begins, by its first two letters.
    private let starts: [UInt16: [Int]]

    init(_ text: String) {
        self.text = text
        bytes = Array(text.utf8)
        small = bytes.map { $0 >= 65 && $0 <= 90 ? $0 + 32 : $0 }
        var s: [UInt16: [Int]] = [:]
        for i in 0..<max(0, small.count - 1) where WordFinder.inWord(small[i]) && (i == 0 || !WordFinder.inWord(small[i - 1])) {
            s[UInt16(small[i]) << 8 | UInt16(small[i + 1]), default: []].append(i)
        }
        starts = s
    }
    private static func inWord(_ b: UInt8) -> Bool { (b >= 97 && b <= 122) || (b >= 65 && b <= 90) || (b >= 48 && b <= 57) || b == 95 || b >= 128 }

    /// Every place where these letters are, as words of their own. `exact`: capitals count.
    private func places(_ w: [UInt8], exact: Bool) -> [Int] {
        guard w.count >= 2 else { return [] }
        let low = w.map { $0 >= 65 && $0 <= 90 ? $0 + 32 : $0 }, hay = exact ? bytes : small, needle = exact ? w : low
        return (starts[UInt16(low[0]) << 8 | UInt16(low[1])] ?? []).filter { i in
            guard i + needle.count <= hay.count, i + needle.count == hay.count || !WordFinder.inWord(hay[i + needle.count]) else { return false }
            for k in 0..<needle.count where hay[i + k] != needle[k] { return false }
            return true
        }
    }
    /// Plain letters at both ends; anything else is left to a regular expression.
    private static func isPlain(_ w: [UInt8]) -> Bool { w.count >= 2 && w.allSatisfy { $0 < 128 } && inWord(w[0]) && inWord(w[w.count - 1]) }

    /// The text has this word, written just so.
    func has(_ word: String) -> Bool {
        let w = Array(word.utf8)
        guard WordFinder.isPlain(w) else { return text.range(of: "\\b\(NSRegularExpression.escapedPattern(for: word))\\b", options: .regularExpression) != nil }
        return !places(w, exact: true).isEmpty
    }

    private static let before = EntityRules.placePrefixes.map { Array($0.utf8) }
    /// The text has it right after "Fort", "Lake" and the like, so it is a place.
    func afterPlaceWord(_ name: String) -> Bool {
        let w = Array(name.utf8)
        guard WordFinder.isPlain(w) else { return EntityRules.followsPlaceWord(name, in: text) }
        return places(w, exact: false).contains { at in
            var end = at
            while end > 0, [0x20, 0x09, 0x0A, 0x0D].contains(small[end - 1]) { end -= 1 }
            guard end < at else { return false }
            var from = end
            while from > 0, WordFinder.inWord(small[from - 1]) { from -= 1 }
            return WordFinder.before.contains { $0.elementsEqual(small[from..<end]) }
        }
    }
}
