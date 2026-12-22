import Foundation

/// "@goa rent": search for "rent" inside the collection Goa Trip Planning. The name can be cut short, and any word of it will do.
/// Without other words, "@goa" lists what is in the collection.
public struct CollectionMention: Equatable {
    public var id: Int64
    public var label: String
    /// What is left to search for, without the name.
    public var rest: String

    static func words(_ s: String) -> [String] {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    /// The last "@" that starts a word, so an email address is never taken for a collection.
    static func at(_ query: String) -> String.Index? {
        query.indices.last { query[$0] == "@" && ($0 == query.startIndex || query[query.index(before: $0)].isWhitespace) }
    }

    /// The collection a finished search is about.
    public static func parse(_ query: String, in clusters: [Cluster]) -> CollectionMention? {
        guard let i = at(query) else { return nil }
        let before = String(query[..<i]).trimmingCharacters(in: .whitespaces)
        let tokens = query[query.index(after: i)...].split(whereSeparator: \.isWhitespace).map(String.init)
        // The longest run of words that names a collection wins, so "@goa trip rent" is Goa Trip Planning and "rent".
        for k in stride(from: tokens.count, to: 0, by: -1) {
            let typed = words(tokens[0..<k].joined(separator: " "))
            guard !typed.isEmpty else { continue }
            var best: (rank: Int, size: Int, cluster: Cluster)?
            for c in clusters where !c.label.isEmpty {
                let name = words(c.label), rank: Int
                if name == typed { rank = 0 }
                else if name.starts(with: typed) { rank = 1 }
                else if typed.count == 1, name.first?.hasPrefix(typed[0]) == true { rank = 2 }
                else if typed.count == 1, name.contains(where: { $0.hasPrefix(typed[0]) }) { rank = 3 }
                else { continue }
                if best == nil || (rank, -c.memberIDs.count) < (best!.rank, -best!.size) { best = (rank, c.memberIDs.count, c) }
            }
            if let c = best?.cluster {
                let rest = ([before] + tokens[k...]).filter { !$0.isEmpty }.joined(separator: " ")
                return CollectionMention(id: c.id, label: c.label, rest: rest)
            }
        }
        return nil
    }

    /// Collections to offer while a name is being typed after "@". Empty once the name is complete, or when there is no "@".
    public static func suggestions(_ query: String, in clusters: [Cluster]) -> [Cluster] {
        guard let i = at(query) else { return [] }
        let tail = String(query[query.index(after: i)...]), typed = words(tail)
        let done = tail.last?.isWhitespace == true
        var found: [(start: Int, cluster: Cluster)] = []
        for c in clusters where !c.label.isEmpty {
            let name = words(c.label)
            if done && name == typed { return [] }
            guard let last = typed.last else { found.append((0, c)); continue }
            for s in name.indices where s + typed.count <= name.count {
                let run = Array(name[s..<(s + typed.count)])
                if Array(run.dropLast()) == Array(typed.dropLast()), done ? run.last == last : run.last!.hasPrefix(last) { found.append((s == 0 ? 0 : 1, c)); break }
            }
        }
        return found.sorted { ($0.start, -$0.cluster.memberIDs.count, $0.cluster.label) < ($1.start, -$1.cluster.memberIDs.count, $1.cluster.label) }.map(\.cluster)
    }

    /// The words typed so far after "@", and whether anything stands before it. Nil when there is no "@".
    public static func typed(_ query: String) -> (name: String, alone: Bool)? {
        guard let i = at(query) else { return nil }
        return (String(query[query.index(after: i)...]), query[..<i].allSatisfy(\.isWhitespace))
    }

    /// "? screenshots from today" is the search "screenshots from today".
    public static func withoutQuestionMark(_ query: String) -> String {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.hasPrefix("?") ? String(q.drop { $0 == "?" || $0.isWhitespace }) : q
    }

    /// The query with the full name put in, ready for the words to look for.
    public static func completing(_ query: String, with label: String) -> String {
        guard let i = at(query) else { return "@\(label) " }
        return String(query[..<i]) + "@\(label) "
    }
}
