import Foundation

/// Questions the Graph answers that a list of groups cannot, worked out from the relationships
/// Sheaf already stores. No model calls; cheap enough to recompute on every change.
///   - What else relates to this file, and why?           `neighbours(of:)`, `secondRing(of:)`
///   - Which files look like they are in the wrong group?  `misplaced`
///   - Which files relate to nothing else?                 `unconnected`
///   - How do the groups relate to each other, and why?    `groupLinks`, `whyLinked(_:_:)`
public struct GraphInsights {
    public struct Neighbour: Hashable, Identifiable {
        public let fileID: Int64
        public let strength: Double
        /// One line per kind of connection: "82% similar in meaning", "Both mention Meera Pillai".
        public let reasons: [String]
        public var id: Int64 { fileID }
    }
    public struct GroupLink: Hashable {
        public let a: Int64, b: Int64
        public let strength: Double
        public let links: Int
    }
    public struct Misplaced: Hashable, Identifiable {
        public let fileID: Int64
        /// nil when the file is in no group.
        public let from: Int64?
        public let to: Int64
        public let ownStrength: Double
        public let otherStrength: Double
        public var id: Int64 { fileID }
    }

    public let scope: Set<Int64>
    public let groupOf: [Int64: Int64]
    public let groupSize: [Int64: Int]
    public let edges: [Pair: Double]
    public let reasons: [Pair: [String]]
    public let adjacency: [Int64: [(Int64, Double)]]
    public let groupLinks: [GroupLink]
    public let misplaced: [Misplaced]
    public let unconnected: [Int64]
    /// For each pair of groups: the names their files share (most shared first) and how many
    /// file pairs across them are similar in meaning.
    public let groupNames: [Pair: [(name: String, count: Int)]]
    public let groupSimilarPairs: [Pair: Int]

    /// A file counts as misplaced when its links to another group are at least this many times
    /// stronger than its links to its own group, and stronger than `minimumPull` in absolute terms.
    public static let pullRatio = 1.5
    public static let minimumPull = 0.35

    /// - Parameters:
    ///   - scope: the files to consider (the folder on screen, read files only).
    ///   - pinned: files the user put in a group by hand; never second-guessed.
    ///   - dismissed: "fileID|group label" pairs the user said no to.
    public init(relationships: [Relationship], clusters: [Cluster], scope: Set<Int64>,
                pinned: Set<Int64> = [], dismissed: Set<String> = []) {
        self.scope = scope
        var g: [Int64: Int64] = [:]
        var size: [Int64: Int] = [:]
        for c in clusters { for id in c.memberIDs where scope.contains(id) { g[id] = c.id; size[c.id, default: 0] += 1 } }
        groupOf = g; groupSize = size
        let label = Dictionary(clusters.map { ($0.id, $0.label) }, uniquingKeysWith: { a, _ in a })

        let inScope = relationships.filter { scope.contains($0.a) && scope.contains($0.b) && $0.a != $0.b }
        let e = RelationshipEngine.combinedEdges(inScope).filter { $0.value > 0 }
        edges = e
        var why: [Pair: [String]] = [:]
        var shared: [Pair: [String: Int]] = [:]
        var similar: [Pair: Int] = [:]
        for r in inScope {
            var text = r.explanation.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasSuffix(".") { text.removeLast() }
            text = text.replacingOccurrences(of: "Their content is ", with: "")
            if !text.isEmpty { why[Pair(r.a, r.b), default: []].append(text) }
            // Across two groups: remember what connects them.
            guard let ga = g[r.a], let gb = g[r.b], ga != gb else { continue }
            let gp = Pair(ga, gb)
            if r.kind == "entity" {
                for n in GraphInsights.names(inExplanation: text) { shared[gp, default: [:]][n, default: 0] += 1 }
            } else if r.weight >= 0.5 {
                similar[gp, default: 0] += 1
            }
        }
        reasons = why
        groupNames = shared.mapValues { m in m.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { (name: $0.key, count: $0.value) } }
        groupSimilarPairs = similar
        var adj: [Int64: [(Int64, Double)]] = [:]
        for (p, w) in e { adj[p.a, default: []].append((p.b, w)); adj[p.b, default: []].append((p.a, w)) }
        adjacency = adj

        // Group to group.
        var between: [Pair: (Double, Int)] = [:]
        for (p, w) in e {
            guard let ga = g[p.a], let gb = g[p.b], ga != gb else { continue }
            let cur = between[Pair(ga, gb)] ?? (0, 0)
            between[Pair(ga, gb)] = (cur.0 + w, cur.1 + 1)
        }
        groupLinks = between.map { GroupLink(a: $0.key.a, b: $0.key.b, strength: $0.value.0, links: $0.value.1) }
            .sorted { ($0.strength, $1.a, $1.b) > ($1.strength, $0.a, $0.b) }

        // Files pulled harder by another group than by their own.
        var wrong: [Misplaced] = []
        for id in scope where !pinned.contains(id) {
            var pull: [Int64: Double] = [:]
            for (o, w) in adj[id] ?? [] { if let og = g[o] { pull[og, default: 0] += w } }
            let own = g[id].map { pull[$0] ?? 0 } ?? 0
            guard let best = pull.filter({ $0.key != g[id] }).max(by: { ($0.value, $1.key) < ($1.value, $0.key) }),
                  best.value >= GraphInsights.minimumPull, best.value >= own * GraphInsights.pullRatio,
                  !dismissed.contains("\(id)|\(label[best.key] ?? "")") else { continue }
            // A file alone in its group is only flagged when the pull elsewhere is clear.
            if let mine = g[id], (size[mine] ?? 0) <= 1, best.value < 2 * GraphInsights.minimumPull { continue }
            wrong.append(Misplaced(fileID: id, from: g[id], to: best.key, ownStrength: own, otherStrength: best.value))
        }
        misplaced = wrong.sorted { ($0.otherStrength - $0.ownStrength, $1.fileID) > ($1.otherStrength - $1.ownStrength, $0.fileID) }
        unconnected = scope.filter { (adj[$0] ?? []).isEmpty }.sorted()
    }

    /// The names listed in a "Both mention A, B." explanation.
    static func names(inExplanation text: String) -> [String] {
        guard let r = text.range(of: "Both mention ") else { return [] }
        return text[r.upperBound...].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Why two groups are connected, in at most two short lines.
    public func whyLinked(_ a: Int64, _ b: Int64) -> [String] {
        var out: [String] = []
        if let names = groupNames[Pair(a, b)], !names.isEmpty {
            out.append("Both mention " + names.prefix(3).map(\.name).joined(separator: ", "))
        }
        if let n = groupSimilarPairs[Pair(a, b)], n > 0 {
            out.append(n == 1 ? "1 pair of files similar in meaning" : "\(n) pairs of files similar in meaning")
        }
        return out
    }

    /// Files of one group (or, with `nil`, files in no group), most connected first.
    public func members(of group: Int64?) -> [Int64] {
        scope.filter { groupOf[$0] == group }
            .sorted { ((adjacency[$0] ?? []).count, $1) > ((adjacency[$1] ?? []).count, $0) }
    }

    /// The files most strongly connected to one file, each with the reasons. Links much weaker than
    /// the strongest one are left out (the three strongest always stay): a 63% match next to an 84%
    /// one is mostly noise.
    public func neighbours(of id: Int64, limit: Int = 14) -> [Neighbour] {
        let ranked = (adjacency[id] ?? []).sorted { ($0.1, $1.0) > ($1.1, $0.0) }
        let bar = (ranked.first?.1 ?? 0) * 0.4
        return ranked.enumerated().filter { $0.offset < 3 || $0.element.1 >= bar }.map(\.element).prefix(limit).map {
            Neighbour(fileID: $0.0, strength: $0.1, reasons: reasons[Pair(id, $0.0)] ?? [])
        }
    }

    /// One step further out: files connected to the neighbours but not to the file itself,
    /// each with the neighbour it is reached through.
    public func secondRing(of id: Int64, firstRing: [Int64], perNeighbour: Int = 2, limit: Int = 18) -> [(fileID: Int64, via: Int64)] {
        var seen = Set(firstRing); seen.insert(id)
        var out: [(Int64, Int64)] = []
        for n in firstRing {
            var taken = 0
            for (o, _) in (adjacency[n] ?? []).sorted(by: { ($0.1, $1.0) > ($1.1, $0.0) }) where !seen.contains(o) {
                seen.insert(o); out.append((o, n)); taken += 1
                if taken >= perNeighbour { break }
            }
            if out.count >= limit { break }
        }
        return out.map { (fileID: $0.0, via: $0.1) }
    }
}
