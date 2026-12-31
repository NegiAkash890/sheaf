import Foundation

/// Discovers relationships between files. Relationships are semantic facts stored
/// in the database; they never depend on, or change, where files live on disk.
public final class RelationshipEngine: @unchecked Sendable {
    public struct Config {
        /// Fixed similarity threshold. When nil (the default) the threshold is calibrated
        /// from the library itself: pairs must stand out from the typical pair.
        public var minSimilarity: Float? = nil
        public var maxPerFile = 12
        /// Entities found in more than this share of files say little about any pair
        /// (applied to libraries of 20+ files; smaller ones use one half).
        public var commonEntityShare = 0.35
        /// "Each other's closest": both files must be in the other's top k.
        public var mutualK = Int(ProcessInfo.processInfo.environment["SHEAF_MUTUAL_K"] ?? "") ?? 8
        public init() {}
    }

    let store: Store
    public var config = Config()
    public init(store: Store) { self.store = store }

    /// Median + 1.3 robust standard deviations (from the median absolute deviation) of
    /// pairwise similarity, taken from a deterministic sample. Robust statistics matter:
    /// in a small library with a few tight topics, a plain mean and standard deviation
    /// would be dragged up by the very pairs that should count as related.
    public static func calibrate(_ vectors: [[Float]]) -> Float {
        let n = vectors.count
        guard n >= 4 else { return 0.7 }
        var sims: [Float] = []
        let totalPairs = n * (n - 1) / 2
        let stride = max(1, totalPairs / 60_000)
        // Every stride-th pair, stepping straight to it instead of counting through the pairs in between.
        var skip = 0
        for i in 0..<(n - 1) {
            var j = i + 1 + skip
            while j < n { sims.append(VectorMath.dot(vectors[i], vectors[j])); j += stride }
            skip = j - n
        }
        return line(sims)
    }
    private static func line(_ all: [Float]) -> Float {
        let sims = all.sorted()
        let median = sims[sims.count / 2]
        let deviations = sims.map { abs($0 - median) }.sorted()
        let mad = deviations[deviations.count / 2]
        // The floor is low enough for EmbeddingGemma, whose similarities run lower than Nomic's.
        return min(0.9, max(Float(ProcessInfo.processInfo.environment["SHEAF_SIM_FLOOR"].flatMap(Double.init) ?? 0.42), median + 1.3 * 1.4826 * mad))
    }

    /// The same, for vectors in one block.
    static func calibrate(_ t: VectorTable) -> Float {
        let n = t.count
        guard n >= 4 else { return 0.7 }
        let pairs = n * (n - 1) / 2, stride = max(1, pairs / 60_000)
        var sims: [Float] = []
        sims.reserveCapacity(min(pairs, 60_000) + n)
        var skip = 0
        for i in 0..<(n - 1) {
            var j = i + 1 + skip
            while j < n { sims.append(t.dot(i, j)); j += stride }
            skip = j - n
        }
        return line(sims)
    }

    /// A file's similarity to its k-th closest file, or -1 when there are fewer than k others.
    static func kthSimilarity(of id: Int64, _ v: [Float], among vectors: [(id: Int64, vector: [Float])], k: Int) -> Float {
        var top: [Float] = []
        for b in vectors where b.id != id {
            let s = VectorMath.dot(v, b.vector)
            if top.count < k { top.append(s); if top.count == k { top.sort() } }
            else if s > top[0] { top[0] = s; top.sort() }
        }
        return top.count < k ? -1 : top[0]
    }

    /// Recomputes relationships for the given files only (incremental update).
    /// If the library's overall similarity profile has shifted noticeably, every
    /// file is refreshed so all relationships use the same threshold.
    public func update(fileIDs requested: [Int64]) throws {
        let table = try groupingTable()
        var fileIDs = requested
        let threshold: Float
        if let fixed = config.minSimilarity { threshold = fixed } else {
            let fresh = RelationshipEngine.calibrate(table)
            if let old = store.setting("similarityThreshold").flatMap(Float.init), abs(old - fresh) <= 0.02 {
                threshold = old
            } else {
                threshold = fresh
                store.setSetting("similarityThreshold", String(fresh))
                fileIDs = table.ids
            }
        }
        // Each file's closest files, and its similarity to its k-th closest for the "each other's closest" test. Worked out only for
        // the files being updated and then for the few they link to, many at a time.
        let k = config.mutualK, most = config.maxPerFile
        var near: [Int: VectorTable.Near] = [:]
        let mine = fileIDs.compactMap { table.row[$0] }
        for (r, n) in zip(mine, table.nearest(mine, k: k, line: threshold, most: most)) { near[r] = n }
        var others = Set<Int>()
        for n in near.values { for b in n.best where near[b.row] == nil { others.insert(b.row) } }
        let rest = others.sorted()
        for (r, n) in zip(rest, table.nearest(rest, k: k, line: threshold, most: 0)) { near[r] = n }
        // The same pair can come out a hair apart, depending on which of the two was asked about.
        let hair: Float = 0.00001

        let entityIndex = try store.entityIndex()
        let names = try store.entityNames()
        let n = max(table.count, 1)
        // A name found in many files links everything to everything and says nothing about any one pair, so only reasonably rare
        // names create relationships.
        let limit = n >= 20 ? max(6, Int(config.commonEntityShare * Double(n) / 7)) : max(2, n / 2)
        var entitiesOf: [Int64: [Int64]] = [:]
        for (e, fs) in entityIndex where fs.count >= 2 && (fs.count <= limit || n < 6) { for f in fs { entitiesOf[f, default: []].append(e) } }
        // One file after another: what a file was tied to goes, and it picks its own ties. So of any two files, the one that comes later
        // decides whether they are tied. When all files are done, only its pick is written, instead of also the one that would go again.
        let everything = fileIDs.count >= table.count && Set(fileIDs).isSuperset(of: table.ids)
        var turn: [Int64: Int] = [:]
        if everything { for (i, id) in fileIDs.enumerated() { turn[id] = i } }

        try store.db.transaction {
            if everything { try store.db.run("DELETE FROM relationships") }
            for id in fileIDs {
                if !everything { try store.deleteRelationships(fileID: id) }
                guard let r = table.row[id], let own = near[r] else { continue }
                let now = turn[id] ?? 0
                func undoneLater(_ other: Int64) -> Bool { everything && (turn[other] ?? -1) > now }

                for b in own.best where !undoneLater(table.ids[b.row]) {
                    // Only a pair that are among each other's closest files counts fully. A generic file
                    // ("notes.txt") is close to many files without any of them being close to it, and
                    // would otherwise tie unrelated groups together.
                    let mutual = b.s + hair >= (near[b.row]?.kth ?? 0) && b.s + hair >= own.kth
                    let w = mutual ? b.s : b.s - 0.06
                    try store.upsertRelationship(id, table.ids[b.row], kind: "semantic", weight: Double(w),
                                                 explanation: "Their content is \(Int((b.s * 100).rounded()))% similar in meaning.")
                }

                var shared: [Int64: [(name: String, idf: Double)]] = [:]
                for e in entitiesOf[id] ?? [] {
                    let fs = entityIndex[e] ?? []
                    let idf = log(1 + Double(n) / Double(fs.count))
                    for o in fs where o != id { shared[o, default: []].append((names[e] ?? "?", idf)) }
                }
                guard !shared.isEmpty else { continue }
                let norm = 2 * log(1 + Double(n))
                let sums = shared.map { (o: $0.key, sum: $0.value.reduce(0) { $0 + $1.idf }, list: $0.value) }
                for item in sums.sorted(by: { ($0.sum, $1.o) > ($1.sum, $0.o) }).prefix(config.maxPerFile) where !undoneLater(item.o) {
                    let top = item.list.sorted { $0.idf > $1.idf }.prefix(4).map { $0.name }
                    try store.upsertRelationship(id, item.o, kind: "entity", weight: min(1, item.sum / norm),
                                                 explanation: "Both mention \(top.joined(separator: ", ")).")
                }
            }
        }
    }

    /// The vectors grouping uses, as one block.
    func groupingTable() throws -> VectorTable {
        guard ProcessInfo.processInfo.environment["SHEAF_CLUSTER_VEC"] == "1" else { return try store.groupingTable() }
        return VectorTable(try groupingVectors())
    }

    /// The vectors grouping uses: the grouping (clustering) vectors when nearly every file has one,
    /// otherwise the search vectors. The two are never mixed, as their similarities are not comparable.
    func groupingVectors() throws -> [(id: Int64, vector: [Float])] {
        let search = try store.fileVectors()
        guard ProcessInfo.processInfo.environment["SHEAF_CLUSTER_VEC"] == "1",
              let tag = try store.db.query("SELECT tag, count(*) n FROM cluster_vectors GROUP BY tag ORDER BY n DESC LIMIT 1").first?["tag"].string
        else { return search }
        let grouping = try store.clusterVectors(tag: tag)
        let covered = search.filter { grouping[$0.id] != nil }
        guard !search.isEmpty, Double(covered.count) >= 0.9 * Double(search.count) else { return search }
        return covered.map { ($0.id, grouping[$0.id]!) }
    }

    public func rebuildAll() throws {
        try store.db.run("DELETE FROM relationships")
        try store.db.run("DELETE FROM settings WHERE key='similarityThreshold'")
        try update(fileIDs: try store.vectorTable().ids)
    }

    /// Combined strength per file pair, used for clustering and the graph view.
    public static func combinedEdges(_ rels: [Relationship]) -> [Pair: Double] {
        var w: [Pair: Double] = [:]
        for r in rels {
            let scale = r.kind == "semantic" ? max(0, (r.weight - 0.5) * 2) : 0.6 * r.weight
            w[Pair(r.a, r.b), default: 0] += scale
        }
        return w
    }
}

public struct Pair: Hashable {
    public let a: Int64, b: Int64
    public init(_ x: Int64, _ y: Int64) { a = min(x, y); b = max(x, y) }
}
