import Foundation

/// Sorting a library again when nothing in it has changed gives the same collections, and takes a second for every few thousand files.
/// What it was sorted from is written down in one number, so that "Check for changes" with nothing new ends there.
extension Store {
    /// Everything the collections are made from: the files and when they were read, what was placed by hand, and the choices in Settings.
    public func sortingKey() -> String {
        var h: UInt64 = 0xcbf29ce484222325
        func add(_ s: String) { for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }; h = (h ^ 0xFF) &* 0x100000001b3 }
        func add(_ n: Int64) { h = (h ^ UInt64(bitPattern: n)) &* 0x100000001b3; h ^= h >> 29 }
        do {
            try db.each("SELECT id, path, status, missing, analyzed_at FROM files ORDER BY id", []) { r in
                add(r.int(0)); add(r.text(1)); add(r.text(2)); add(r.int(3)); add(Int64(bitPattern: r.double(4).bitPattern))
            }
            try db.each("SELECT file_id, label FROM pins ORDER BY file_id", []) { r in add(r.int(0)); add(r.text(1)) }
            try db.each("SELECT id, path FROM roots ORDER BY id", []) { r in add(r.int(0)); add(r.text(1)) }
            // The collections as they were left: another sorting in between makes others.
            try db.each("SELECT count(*), total(cluster_id), total(file_id), total(cluster_id * file_id % 1000003) FROM cluster_members", []) { r in
                add(r.int(0)); add(r.int(1)); add(r.int(2)); add(r.int(3))
            }
        } catch { return "" }
        for k in ["userLabels", "collectionDetail", "keptTogether", "namingVersion", "vectorsModel", "similarityThreshold", "lessons"] { add(setting(k) ?? "-") }
        return ClusterEngine.version + "-" + String(h, radix: 16)
    }
    /// Whether the collections were made from exactly what the library holds now.
    public var isSorted: Bool { let k = sortingKey(); return !k.isEmpty && setting("sortedAs") == k }
    public func rememberSorted() { let k = sortingKey(); if !k.isEmpty { setSetting("sortedAs", k) } }
}

extension ClusterEngine {
    /// Goes up when files would be sorted another way than before, so that everyone's are sorted anew once.
    static let version = "1"
}
