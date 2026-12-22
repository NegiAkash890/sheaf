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
        sims.sort()
        let median = sims[sims.count / 2]
        let deviations = sims.map { abs($0 - median) }.sorted()
        let mad = deviations[deviations.count / 2]
        // The floor is low enough for EmbeddingGemma, whose similarities run lower than Nomic's.
        return min(0.9, max(Float(ProcessInfo.processInfo.environment["SHEAF_SIM_FLOOR"].flatMap(Double.init) ?? 0.42), median + 1.3 * 1.4826 * mad))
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
        let vectors = try groupingVectors()
        var fileIDs = requested
        let threshold: Float
        if let fixed = config.minSimilarity { threshold = fixed } else {
            let fresh = RelationshipEngine.calibrate(vectors.map { $0.vector })
            if let old = store.setting("similarityThreshold").flatMap(Float.init), abs(old - fresh) <= 0.02 {
                threshold = old
            } else {
                threshold = fresh
                store.setSetting("similarityThreshold", String(fresh))
                fileIDs = vectors.map { $0.id }
            }
        }
        let byID = Dictionary(uniqueKeysWithValues: vectors.map { ($0.id, $0.vector) })
        // Each file's similarity to its k-th closest file, for the "each other's closest" test. Worked out only
        // for the files being updated and the few they link to: one new file compares about 13 files with the
        // library, not every file with every other.
        var known: [Int64: Float] = [:]
        func kth(_ id: Int64) -> Float {
            if let s = known[id] { return s }
            guard let v = byID[id] else { return 0 }
            let s = RelationshipEngine.kthSimilarity(of: id, v, among: vectors, k: config.mutualK)
            known[id] = s
            return s
        }
        let entityIndex = try store.entityIndex()
        let names = try store.entityNames()
        let n = max(vectors.count, 1)
        var entitiesOf: [Int64: [Int64]] = [:]
        for (e, fs) in entityIndex { for f in fs { entitiesOf[f, default: []].append(e) } }

        try store.db.transaction {
            for id in fileIDs {
                try store.deleteRelationships(fileID: id)
                guard let v = byID[id] else { continue }

                var sims: [(Int64, Float)] = []
                for o in vectors where o.id != id {
                    let s = VectorMath.dot(v, o.vector)
                    if s >= threshold { sims.append((o.id, s)) }
                }
                for (o, s) in sims.sorted(by: { $0.1 > $1.1 }).prefix(config.maxPerFile) {
                    // Only a pair that are among each other's closest files counts fully. A generic file
                    // ("notes.txt") is close to many files without any of them being close to it, and
                    // would otherwise tie unrelated groups together.
                    let mutual = s >= kth(o) && s >= kth(id)
                    let w = mutual ? s : s - 0.06
                    try store.upsertRelationship(id, o, kind: "semantic", weight: Double(w),
                                                 explanation: "Their content is \(Int((s * 100).rounded()))% similar in meaning.")
                }

                var shared: [Int64: [(name: String, idf: Double)]] = [:]
                for e in entitiesOf[id] ?? [] {
                    let fs = entityIndex[e] ?? []
                    // A name found in many files links everything to everything and says nothing
                    // about any one pair, so only reasonably rare names create relationships.
                    let limit = n >= 20 ? max(6, Int(config.commonEntityShare * Double(n) / 7)) : max(2, n / 2)
                    guard fs.count >= 2, fs.count <= limit || n < 6 else { continue }
                    let idf = log(1 + Double(n) / Double(fs.count))
                    for o in fs where o != id { shared[o, default: []].append((names[e] ?? "?", idf)) }
                }
                let norm = 2 * log(1 + Double(n))
                let strongest = shared.sorted { a, b in a.value.reduce(0) { $0 + $1.idf } > b.value.reduce(0) { $0 + $1.idf } }
                for (o, list) in strongest.prefix(config.maxPerFile) {
                    let w = min(1, list.reduce(0) { $0 + $1.idf } / norm)
                    let top = list.sorted { $0.idf > $1.idf }.prefix(4).map { $0.name }
                    try store.upsertRelationship(id, o, kind: "entity", weight: w,
                                                 explanation: "Both mention \(top.joined(separator: ", ")).")
                }
            }
        }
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
        try update(fileIDs: try store.fileVectors().map { $0.id })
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
