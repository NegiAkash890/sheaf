import Foundation

/// What the Overview shows about a library, all counted from the database on this Mac.
public struct LibraryMetrics {
    public var total = 0, searchable = 0, newThisWeek = 0, undoableChanges = 0
    public var freedBytes: Int64 = 0
    /// Names found in files, by type ("person", "place", "organisation"): how many, and the top few.
    public var nameCounts: [String: Int] = [:]
    public var topNames: [String: [(entity: Entity, files: Int)]] = [:]
    public init() {}
}

extension Store {
    public func metrics(now: Date = Date()) -> LibraryMetrics {
        var m = LibraryMetrics()
        func count(_ sql: String, _ p: [DBValue] = []) -> Int64 { (try? db.query(sql, p).first?["n"].int) ?? 0 }
        m.total = Int(count("SELECT count(*) n FROM files WHERE missing=0"))
        m.searchable = Int(count("SELECT count(*) n FROM files WHERE missing=0 AND (status='indexed' OR id IN (SELECT file_id FROM pages))"))
        // New to the folder this week (by the file's own date), not re-read this week: switching models
        // re-reads everything, and that is not new.
        m.newThisWeek = Int(count("SELECT count(*) n FROM files WHERE missing=0 AND max(ifnull(ctime,0), ifnull(mtime,0)) >= ?", [.double(now.timeIntervalSince1970 - 7 * 86_400)]))
        // Space freed: files moved to the Trash by changes that were not undone.
        m.freedBytes = count("""
            SELECT ifnull(sum(f.size), 0) n FROM journal j JOIN transactions t ON t.id=j.tx_id JOIN files f ON f.id=j.file_id
            WHERE j.op='trash' AND t.state='applied'
            """)
        m.undoableChanges = Int(count("SELECT count(*) n FROM journal j JOIN transactions t ON t.id=j.tx_id WHERE t.state='applied'"))
        if let index = try? entityIndex(), let types = try? entityTypes(), let names = try? entityNames() {
            // Names in a large share of all files (the owner, their city) are counted but not shown as examples.
            let common = max(5, m.total / 5)
            for (id, fs) in index {
                let n = Set(fs).count, type = types[id] ?? ""
                m.nameCounts[type, default: 0] += 1
                // Shown as examples only when they read like names: no digits mixed in ("EZI8hndy6IX"),
                // not a short all-caps word ("API").
                let name = names[id] ?? ""
                let looksLikeName = !name.contains(where: \.isNumber) && !(name.count <= 4 && name == name.uppercased())
                if n < common, looksLikeName { m.topNames[type, default: []].append((Entity(id: id, name: names[id] ?? "", type: type), n)) }
            }
            // "Ramesh" next to "Ramesh Singh Rao" is the same person: show the full name only.
            for k in m.topNames.keys {
                let all = m.topNames[k]!
                let longWords = Set(all.filter { $0.entity.name.contains(" ") }.flatMap { Store.normalizeEntity($0.entity.name).split(separator: " ").map(String.init) })
                m.topNames[k] = all.filter { $0.entity.name.contains(" ") || !longWords.contains(Store.normalizeEntity($0.entity.name)) }
            }
            for k in m.topNames.keys { m.topNames[k] = Array(m.topNames[k]!.sorted { ($0.files, $1.entity.name) > ($1.files, $0.entity.name) }.prefix(3)) }
        }
        return m
    }
}

extension QueryFilters {
    /// The kinds of file people can pick to highlight: label and extensions.
    public static var fileKinds: [(label: String, exts: Set<String>)] {
        kinds.filter { $0.label != "Screenshots" }.map { ($0.label, $0.exts) }
    }
}
