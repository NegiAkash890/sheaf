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
            // The tagger guesses the kind from capitals and nearby words; fix the usual mistakes.
            let lower = name.lowercased()
            let seenLower = lower != name && sample.range(of: "\\b\(NSRegularExpression.escapedPattern(for: lower))\\b",
                                                         options: .regularExpression) != nil
            var fixed = EntityRules.correct(name: name, type: type, lowercaseSeen: seenLower)
            if fixed == "person", !name.contains(" "), EntityRules.followsPlaceWord(name, in: sample) { fixed = "place" }
            if fixed == "none" { return true }
            let key = Store.normalizeEntity(name)
            counts[key] = (name, fixed, (counts[key]?.n ?? 0) + 1)
            return true
        }
        return counts.values.sorted { ($0.n, $1.name) > ($1.n, $0.name) }.prefix(limit).map { ($0.name, $0.type) }
    }
}
