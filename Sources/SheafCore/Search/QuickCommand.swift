import Foundation

/// "> people akash" taken apart: what to do, and who or what to do it with.
public struct QuickCommand: Equatable {
    public var verb: String
    /// Nil until a space follows the first word, so "> peo" is still being typed. Empty right after the space.
    public var argument: String?
    /// Everything after ">", for actions whose name has several words ("add a folder").
    public var whole: String

    public static func parse(_ query: String) -> QuickCommand? {
        let q = query.drop(while: \.isWhitespace)
        guard q.first == ">" else { return nil }
        let text = q.dropFirst().drop(while: \.isWhitespace).lowercased()
        guard let gap = text.firstIndex(where: \.isWhitespace) else { return QuickCommand(verb: text, argument: nil, whole: text) }
        return QuickCommand(verb: String(text[..<gap]), argument: text[gap...].trimmingCharacters(in: .whitespaces), whole: text.trimmingCharacters(in: .whitespaces))
    }

    /// Every word typed starts a word of the name, in any order: "kap ri" fits Riya Kapoor.
    public static func fits(_ typed: String, _ name: String) -> Bool {
        let have = CollectionMention.words(name)
        return CollectionMention.words(typed).allSatisfy { w in have.contains { $0.hasPrefix(w) } }
    }
}
