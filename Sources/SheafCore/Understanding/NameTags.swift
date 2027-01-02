import Foundation
#if !PORTABLE
import NaturalLanguage
#endif

/// The names and the telling words of a text: by the language tools of macOS there, by Sheaf's own lists elsewhere.
enum NameTags {
    /// People, places and organisations in order, as often as they are there. Types: "person", "place", "organisation".
    static func names(_ text: String) -> [(name: String, type: String)] {
        #if PORTABLE
        return NameFinder.find(text)
        #else
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var out: [(name: String, type: String)] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: [.omitPunctuation, .omitWhitespace, .joinNames]) { tag, range in
            switch tag {
            case .personalName?: out.append((String(text[range]), "person"))
            case .placeName?: out.append((String(text[range]), "place"))
            case .organizationName?: out.append((String(text[range]), "organisation"))
            default: break
            }
            return true
        }
        return out
        #endif
    }

    /// Nouns, adjectives, numbers and names, in small letters.
    static func words(_ s: String) -> [String] {
        #if PORTABLE
        return NameFinder.words(s)
        #else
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
        #endif
    }

    #if PORTABLE
    static func isWord(_ w: String) -> Bool { NameFinder.lists.common.isEmpty || NameFinder.lists.common.contains(w) || NameFinder.lists.first.contains(w) || NameFinder.lists.places.contains(w) }
    #else
    private static let dictionary = NLEmbedding.wordEmbedding(for: .english)
    static func isWord(_ w: String) -> Bool { dictionary?.contains(w) ?? true }
    #endif
}
