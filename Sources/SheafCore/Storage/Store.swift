import Foundation

/// Persistence layer. Semantic data (summaries, vectors, relationships, clusters)
/// lives here and is independent of where files physically sit on disk.
public final class Store: @unchecked Sendable {
    public let db: Database
    private let vectorsLock = NSLock()
    private var vectorsKept: (key: String, table: VectorTable)?
    private var groupingKept: (from: VectorTable, table: VectorTable)?

    /// Where the library is.
    let path: String
    /// `correctNames` looks at every name found in files once more. The app does that itself, after its first screen is up.
    public init(path: String, correctNames: Bool = true) throws {
        self.path = path
        db = try Database(path: path)
        try Schema.migrate(db)
        if correctNames { correctEntityTypes() }
    }

    /// Checks the names found in files against the rules, when there are other names or other rules than the last time.
    @discardableResult
    public func correctEntityTypesIfNeeded() -> Int {
        let r = try? db.query("SELECT (SELECT count(*) FROM entities) n, (SELECT ifnull(max(id), 0) FROM entities) m, (SELECT count(*) FROM file_entities) l").first
        let key = "2-\(r?["n"].int ?? 0)-\(r?["m"].int ?? 0)-\(r?["l"].int ?? 0)"        // raise the 2 when the rules change
        let was = setting("namesCorrected")
        if was == key { return 0 }
        // Only names in files that were read since the last time, unless the rules themselves have changed.
        let from = was?.hasPrefix("2-") == true ? setting("namesCorrectedAt").flatMap(Double.init) : nil
        let now = Store.now
        let changed = correctEntityTypes(readSince: from.map { $0 - 1 })
        setSetting("namesCorrected", key)
        setSetting("namesCorrectedAt", String(now))
        return changed
    }

    public static func defaultPath() -> String {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Sheaf", isDirectory: true)
        // Before 0.1.1 the app used a different folder name. If that library exists and no Sheaf one does,
        // copy it across once. The old folder is left untouched.
        let old = base.appendingPathComponent("Nexus", isDirectory: true)
        if !fm.fileExists(atPath: dir.path), fm.fileExists(atPath: old.path) {
            try? fm.copyItem(at: old, to: dir)
            for ext in ["sqlite", "sqlite-wal", "sqlite-shm"] {
                let from = dir.appendingPathComponent("nexus." + ext)
                if fm.fileExists(atPath: from.path) {
                    try? fm.moveItem(at: from, to: dir.appendingPathComponent("sheaf." + ext))
                }
            }
        }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("sheaf.sqlite").path
    }

    static var now: Double { Date().timeIntervalSince1970 }

    // MARK: Settings

    public func setting(_ key: String) -> String? {
        (try? db.query("SELECT value FROM settings WHERE key=?", [.text(key)]))?.first?["value"].string
    }
    public func setSetting(_ key: String, _ value: String) {
        _ = try? db.run("INSERT INTO settings(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                        [.text(key), .text(value)])
    }
    func forgetSetting(_ key: String) { _ = try? db.run("DELETE FROM settings WHERE key=?", [.text(key)]) }

    // MARK: Roots

    @discardableResult
    public func addRoot(path: String) throws -> Int64 {
        #if os(Windows)
        let p = WindowsRules.path(URL(fileURLWithPath: path).standardizedFileURL.path)
        #else
        let p = URL(fileURLWithPath: path).standardizedFileURL.path
        #endif
        if let r = try db.query("SELECT id FROM roots WHERE path=?", [.text(p)]).first { return r["id"].int! }
        return try db.run("INSERT INTO roots(path, added_at) VALUES(?,?)", [.text(p), .double(Store.now)])
    }
    public func roots() throws -> [RootFolder] {
        try db.query("SELECT id, path FROM roots ORDER BY id").map { RootFolder(id: $0["id"].int!, path: $0["path"].string!) }
    }
    public func root(_ id: Int64) throws -> RootFolder? { try roots().first { $0.id == id } }
    public func removeRoot(_ id: Int64) throws {
        // Files of a folder that sits inside another added folder go back to that folder
        // instead of being forgotten.
        let all = try roots()
        if let gone = all.first(where: { $0.id == id }),
           let outer = all.filter({ $0.id != id && gone.path.hasPrefix(PathSafety.inside($0.path)) }).max(by: { $0.path.count < $1.path.count }) {
            try db.run("UPDATE files SET root_id=? WHERE root_id=?", [.int(outer.id), .int(id)])
        }
        try db.run("DELETE FROM roots WHERE id=?", [.int(id)])
        try pruneOrphans()
    }

    // MARK: Files

    public enum ScanChange { case added, changed, unchanged }

    public func upsertScanned(rootID: Int64, path: String, name: String, ext: String, size: Int64,
                              mtime: Double, ctime: Double, uti: String?) throws -> ScanChange {
        if let r = try db.query("SELECT id, size, mtime, missing, root_id FROM files WHERE path=?", [.text(path)]).first {
            // A file belongs to the innermost added folder that contains it. When a folder
            // inside an already-added folder is added, its files move over to it as they are.
            if r["root_id"].int != rootID { try db.run("UPDATE files SET root_id=? WHERE id=?", [.int(rootID), r["id"]]) }
            let same = r["size"].int == size && abs((r["mtime"].double ?? 0) - mtime) < 0.001
            if same {
                if (r["missing"].int ?? 0) != 0 {
                    try db.run("UPDATE files SET missing=0, missing_at=NULL WHERE id=?", [r["id"]])
                    if let id = r["id"].int { try returnToPlace(id) }
                }
                return .unchanged
            }
            try db.run("UPDATE files SET size=?, mtime=?, ctime=?, uti=?, status='pending', missing=0, missing_at=NULL, error=NULL WHERE id=?",
                       [.int(size), .double(mtime), .double(ctime), .opt(uti), r["id"]])
            // Back from a backup or fetched again: another date, the same file, the same collection.
            if (r["missing"].int ?? 0) != 0, let id = r["id"].int { try returnToPlace(id) }
            return .changed
        }
        try db.run("INSERT INTO files(root_id,path,name,ext,size,mtime,ctime,uti) VALUES(?,?,?,?,?,?,?,?)",
                   [.int(rootID), .text(path), .text(name), .text(ext), .int(size), .double(mtime), .double(ctime), .opt(uti)])
        return .added
    }

    /// Records where a file was downloaded from; only writes when it differs from what is stored.
    public func setSource(path: String, source: String?) {
        try? db.run("UPDATE files SET source=? WHERE path=? AND ifnull(source,'')<>ifnull(?,'')", [.opt(source), .text(path), .opt(source)])
    }

    /// Marks files under a root that were not seen in the latest scan. Returns count.
    /// Files at or under a path in `keeping` were out of sight, not gone, so they stay.
    public func markMissing(rootID: Int64, seen: Set<String>, keeping: [String] = []) throws -> Int {
        var n = 0
        try db.transaction {
            for r in try db.query("SELECT id, path FROM files WHERE root_id=? AND missing=0", [.int(rootID)]) {
                let path = r["path"].string!
                if !seen.contains(path), !keeping.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
                    try db.run("UPDATE files SET missing=1, missing_at=? WHERE id=?", [.double(Store.now), r["id"]])
                    try db.run("DELETE FROM relationships WHERE a=? OR b=?", [r["id"], r["id"]])
                    n += 1
                }
            }
        }
        return n
    }

    /// What the library already holds, by path, so a scan only writes what changed.
    struct Known { let rootID: Int64, size: Int64, mtime: Double, missing: Bool, source: String? }
    func knownFiles() throws -> [String: Known] {
        var out: [String: Known] = [:]
        try db.each("SELECT root_id, path, size, mtime, missing, source FROM files") { r in
            out[r.text(1)] = Known(rootID: r.int(0), size: r.isNull(2) ? -1 : r.int(2), mtime: r.double(3), missing: r.int(4) != 0, source: r.textOrNil(5))
        }
        return out
    }

    /// The same for a few paths.
    func knownFiles(_ paths: [String]) throws -> [String: Known] {
        var out: [String: Known] = [:]
        for p in paths {
            try db.each("SELECT root_id, path, size, mtime, missing, source FROM files WHERE path=?", [.text(p)]) { r in
                out[r.text(1)] = Known(rootID: r.int(0), size: r.isNull(2) ? -1 : r.int(2), mtime: r.double(3), missing: r.int(4) != 0, source: r.textOrNil(5))
            }
        }
        return out
    }
    /// The files known to be in a folder and the folders in it. A range over the paths, which are indexed: "0" is what comes after "/".
    func paths(under folder: String) throws -> [String] {
        var out: [String] = []
        try db.each("SELECT path FROM files WHERE path>? AND path<? AND missing=0", [.text(folder + "/"), .text(folder + "0")]) { out.append($0.text(0)) }
        return out
    }
    /// Marks files that are gone from the disk, and everything in a folder that is gone. Returns how many.
    func markGone(_ paths: [String]) throws -> Int {
        guard !paths.isEmpty else { return 0 }
        var n = 0
        try db.transaction {
            for p in paths {
                for r in try db.query("SELECT id FROM files WHERE (path=? OR (path>? AND path<?)) AND missing=0", [.text(p), .text(p + "/"), .text(p + "0")]) {
                    try db.run("UPDATE files SET missing=1, missing_at=? WHERE id=?", [.double(Store.now), r["id"]])
                    try db.run("DELETE FROM relationships WHERE a=? OR b=?", [r["id"], r["id"]])
                    n += 1
                }
            }
        }
        return n
    }

    /// Files that were moved or renamed outside Sheaf: one that is new here and one that is gone, of the same size, date and
    /// kind, with the same bytes. The old record follows the file, so its collection, name and reading are kept.
    /// Returns what was followed, and whether each had already been marked as gone.
    func followMoves(newPaths: [String]) throws -> [(id: Int64, wasMissing: Bool)] {
        guard !newPaths.isEmpty else { return [] }
        let read = try db.query("SELECT id, path, size, mtime, ext, missing, content_hash FROM files WHERE analyzed_at IS NOT NULL")
        guard !read.isEmpty else { return [] }
        let bySize = Dictionary(grouping: read, by: { $0["size"].int ?? -1 })
        let folders = try roots()
        var followed: [(id: Int64, wasMissing: Bool)] = [], taken = Set<Int64>()
        for path in newPaths {
            guard let new = try db.query("SELECT size, mtime, ext FROM files WHERE path=? AND analyzed_at IS NULL", [.text(path)]).first,
                  let size = new["size"].int, let mtime = new["mtime"].double, let alike = bySize[size] else { continue }
            let old = alike.filter { r in
                guard let id = r["id"].int, let was = r["path"].string, !taken.contains(id), abs((r["mtime"].double ?? 0) - mtime) < 0.001,
                      (r["ext"].string ?? "") == (new["ext"].string ?? "") else { return false }
                // Only the letter case changed: the old name still opens the same file.
                return was.lowercased() == path.lowercased() || !FileManager.default.fileExists(atPath: was)
            }
            // Two that fit equally well say nothing about which one this is.
            guard old.count == 1, let id = old[0]["id"].int, let was = old[0]["path"].string else { continue }
            // A drive that is not connected has not lost its files.
            guard let home = folders.filter({ was.hasPrefix(PathSafety.inside($0.path)) }).max(by: { $0.path.count < $1.path.count }),
                  FileManager.default.isReadableFile(atPath: home.path) else { continue }
            if let hash = old[0]["content_hash"].string {
                guard Indexer.contentHash(path: path, size: size) == hash else { continue }
            } else if (was as NSString).lastPathComponent != (path as NSString).lastPathComponent { continue }
            try db.transaction {
                try updatePath(fileID: id, newPath: path)
                try db.run("UPDATE files SET missing=0, missing_at=NULL WHERE id=?", [.int(id)])
                if (old[0]["missing"].int ?? 0) != 0 { try returnToPlace(id) }
            }
            taken.insert(id)
            followed.append((id, (old[0]["missing"].int ?? 0) != 0))
        }
        return followed
    }

    /// How long the text of a file that is gone is kept, in case it comes back.
    static let keepTextOfMissing: Double = 30 * 86_400

    /// Forgets what files said once they have been gone for 30 days: their text, summary, names found and search data. The
    /// record itself stays, so a file that does come back finds its collection again and is simply read afresh.
    @discardableResult
    public func forgetTextOfMissing(now: Double = Date().timeIntervalSince1970) throws -> Int {
        let gone = "SELECT id FROM files WHERE missing=1 AND ifnull(missing_at, 0) < ? AND (analyzed_at IS NOT NULL OR read_mtime IS NOT NULL)"
        let before = DBValue.double(now - Store.keepTextOfMissing)
        let n = try db.query(gone, [before]).count
        guard n > 0 else { return 0 }
        // Overwrites what is deleted instead of leaving it in the file until the space is used again.
        try db.exec("PRAGMA secure_delete=ON")
        defer { try? db.exec("PRAGMA secure_delete=OFF") }
        try db.transaction {
            for t in ["pages", "chunks", "file_entities", "cluster_vectors", "picture_vectors"] { try db.run("DELETE FROM \(t) WHERE file_id IN (\(gone))", [before]) }
            try db.run("""
                UPDATE files SET status='pending', summary=NULL, doc_type=NULL, topics=NULL, suggested_name=NULL, name_source=NULL,
                  name_values=NULL, extract_method=NULL, error=NULL, vector=NULL, content_hash=NULL, deep=0, read_mtime=NULL,
                  read_method=NULL, analyzed_at=NULL
                WHERE id IN (\(gone))
                """, [before])
            try db.run("DELETE FROM entities WHERE id NOT IN (SELECT entity_id FROM file_entities)")
        }
        return n
    }

    /// Every column of a file but its vector, which is large and only used by grouping and search.
    private static let fileColumns = "id, root_id, path, name, ext, size, mtime, ctime, uti, status, summary, doc_type, topics, suggested_name, extract_method, error, analyzed_at, missing, deep, source"

    public func files(rootID: Int64? = nil, includeMissing: Bool = false) throws -> [FileRecord] {
        var sql = "SELECT \(Store.fileColumns) FROM files WHERE 1=1"
        var p: [DBValue] = []
        if let r = rootID { sql += " AND root_id=?"; p.append(.int(r)) }
        if !includeMissing { sql += " AND missing=0" }
        sql += " ORDER BY path COLLATE NOCASE"
        return try records(sql, p)
    }
    private func records(_ sql: String, _ p: [DBValue] = []) throws -> [FileRecord] {
        var out: [FileRecord] = []
        try db.each(sql, p) { out.append(FileRecord(cursor: $0)) }
        return out
    }
    public func file(_ id: Int64) throws -> FileRecord? {
        try records("SELECT \(Store.fileColumns) FROM files WHERE id=?", [.int(id)]).first
    }
    /// Many files at once, by id. In no particular order.
    public func files(ids: [Int64]) throws -> [Int64: FileRecord] {
        var out: [Int64: FileRecord] = [:]
        for start in stride(from: 0, to: ids.count, by: 500) {
            let list = ids[start..<min(start + 500, ids.count)].map(String.init).joined(separator: ",")
            for f in try records("SELECT \(Store.fileColumns) FROM files WHERE id IN (\(list))") { out[f.id] = f }
        }
        return out
    }
    public func pendingFiles() throws -> [FileRecord] {
        try records("SELECT \(Store.fileColumns) FROM files WHERE status='pending' AND missing=0 ORDER BY id")
    }
    /// Added folders that cannot be read now, such as one on a drive that is not connected.
    public func offlineRoots() -> Set<Int64> {
        Set(((try? roots()) ?? []).filter { !FileManager.default.isReadableFile(atPath: $0.path) }.map(\.id))
    }

    /// The files that can be read now. One that was read before and cannot be opened at the moment waits: reading it anyway
    /// would replace what is known about it with nothing but its name.
    public func readable(_ files: [FileRecord]) -> [FileRecord] {
        guard !files.isEmpty else { return [] }
        let offline = offlineRoots()
        return files.filter { f in
            if offline.contains(f.rootID) || Scanner.isOnlyInCloud(f.path) { return false }
            return f.analyzedAt == nil || FileManager.default.isReadableFile(atPath: f.path)
        }
    }

    /// Files in a collection that wait to be read again: those that can be read now, and those that are away with their folder.
    /// A file that could not be read this time (the AI ran out of memory, say) counts as away: it keeps its place.
    public func waitingInCollections() throws -> (ready: Set<Int64>, away: Set<Int64>) {
        let pending = try pendingFiles()
        let failed = try db.query("SELECT id FROM files WHERE status='failed' AND missing=0").compactMap { $0["id"].int }
        guard !pending.isEmpty || !failed.isEmpty else { return ([], []) }
        let placed = Set(try clusters().flatMap(\.memberIDs))
        let waiting = pending.filter { placed.contains($0.id) }
        let ready = Set(readable(waiting).map(\.id))
        return (ready, Set(waiting.map(\.id)).subtracting(ready).union(failed.filter(placed.contains)))
    }

    /// Queues the files that could not be read before, to be tried once more. Returns how many.
    @discardableResult
    public func requeueFailed() throws -> Int {
        try db.run("UPDATE files SET status='pending', error=NULL WHERE status='failed' AND missing=0")
        return db.changes
    }

    /// How many files the library knows, those that are gone included.
    public func fileCount() -> Int { Int((try? db.query("SELECT count(*) n FROM files").first?["n"].int ?? 0) ?? 0) }

    public func counts() throws -> (total: Int, indexed: Int, pending: Int, failed: Int) {
        var t = 0, i = 0, p = 0, f = 0
        for r in try db.query("SELECT status, COUNT(*) c FROM files WHERE missing=0 GROUP BY status") {
            let c = Int(r["c"].int ?? 0); t += c
            switch r["status"].string { case "indexed": i = c; case "pending": p = c; case "failed": f = c; default: break }
        }
        return (t, i, p, f)
    }

    /// The record that stands for a path now. Numbers are given out again once a folder was taken out of Sheaf, so an old number alone
    /// may mean another file.
    func fileID(at path: String) throws -> Int64? { try db.query("SELECT id FROM files WHERE path=?", [.text(path)]).first?["id"].int }

    public func updatePath(fileID: Int64, newPath: String) throws {
        let name = (newPath as NSString).lastPathComponent
        // A stale "missing" record may already hold this path; drop it.
        try db.run("DELETE FROM files WHERE path=? AND id<>?", [.text(newPath), .int(fileID)])
        try db.run("UPDATE files SET path=?, name=?, ext=? WHERE id=?",
                   [.text(newPath), .text(name), .text((name as NSString).pathExtension.lowercased()), .int(fileID)])
        // A file gathered from another added folder now belongs to the folder it landed in.
        if let home = try roots().filter({ newPath.hasPrefix(PathSafety.inside($0.path)) }).max(by: { $0.path.count < $1.path.count }) {
            try db.run("UPDATE files SET root_id=? WHERE id=?", [.int(home.id), .int(fileID)])
        }
    }

    public func refreshStat(fileID: Int64, mtime: Double, ctime: Double) throws {
        try db.run("UPDATE files SET mtime=?, ctime=? WHERE id=?", [.double(mtime), .double(ctime), .int(fileID)])
    }

    public struct Analysis {
        public var summary: String
        public var docType: String
        public var topics: [String]
        public var suggestedName: String?
        public var entities: [(name: String, type: String)]
        public init(summary: String, docType: String, topics: [String], suggestedName: String?, entities: [(name: String, type: String)]) {
            self.summary = summary; self.docType = docType; self.topics = topics
            self.suggestedName = suggestedName; self.entities = entities
        }
    }

    public func saveIndexed(fileID: Int64, analysis: Analysis, extractMethod: String,
                            chunks: [(text: String, vector: [Float])], fileVector: [Float], contentHash: String? = nil) throws {
        try db.transaction {
            let topics = String(data: try JSONSerialization.data(withJSONObject: analysis.topics), encoding: .utf8) ?? "[]"
            try db.run("""
                UPDATE files SET status='indexed', summary=?, doc_type=?, topics=?, suggested_name=?,
                  extract_method=?, error=NULL, analyzed_at=?, vector=?, content_hash=?, deep=? WHERE id=?
                """, [.text(analysis.summary), .text(analysis.docType), .text(topics), .opt(analysis.suggestedName),
                      .text(extractMethod), .double(Store.now), .blob(VectorMath.pack(fileVector)), .opt(contentHash),
                      .int(analysis.summary.isEmpty ? 0 : 1), .int(fileID)])
            try db.run("DELETE FROM chunks WHERE file_id=?", [.int(fileID)])
            try db.run("DELETE FROM cluster_vectors WHERE file_id=?", [.int(fileID)])   // made again for the new content
            // A photo that has not changed keeps its picture vector when it is read again.
            try db.run("DELETE FROM picture_vectors WHERE file_id=? AND content_hash<>?", [.int(fileID), .text(contentHash ?? "")])
            for (i, c) in chunks.enumerated() {
                try db.run("INSERT INTO chunks(file_id, idx, text, vector) VALUES(?,?,?,?)",
                           [.int(fileID), .int(Int64(i)), .text(c.text), .blob(VectorMath.pack(c.vector))])
            }
            try db.run("DELETE FROM file_entities WHERE file_id=?", [.int(fileID)])
            for e in analysis.entities {
                let norm = Store.normalizeEntity(e.name)
                guard norm.count >= 2 else { continue }
                let eid: Int64
                if let r = try db.query("SELECT id FROM entities WHERE norm=?", [.text(norm)]).first { eid = r["id"].int! }
                else { eid = try db.run("INSERT INTO entities(name, norm, type) VALUES(?,?,?)", [.text(e.name), .text(norm), .text(e.type)]) }
                try db.run("INSERT OR IGNORE INTO file_entities(file_id, entity_id) VALUES(?,?)", [.int(fileID), .int(eid)])
            }
        }
    }

    /// An already-understood file with identical content, if any.
    public func indexedTwin(hash: String, excluding id: Int64) throws -> Int64? {
        try db.query("SELECT id FROM files WHERE content_hash=? AND status='indexed' AND id<>? LIMIT 1", [.text(hash), .int(id)]).first?["id"].int
    }

    /// Reuses everything known about `source` for `target` (an identical copy), with no model calls.
    public func copyIndexed(from source: Int64, to target: Int64) throws {
        try db.transaction {
            try db.run("""
                UPDATE files SET (status, summary, doc_type, topics, suggested_name, extract_method, error, analyzed_at, vector, content_hash, deep)
                  = (SELECT 'indexed', summary, doc_type, topics, suggested_name, extract_method, NULL, ?, vector, content_hash, deep FROM files WHERE id=?)
                WHERE id=?
                """, [.double(Store.now), .int(source), .int(target)])
            try db.run("DELETE FROM chunks WHERE file_id=?", [.int(target)])
            try db.run("INSERT INTO chunks(file_id, idx, text, vector) SELECT ?, idx, text, vector FROM chunks WHERE file_id=?", [.int(target), .int(source)])
            if try db.query("SELECT 1 FROM pages WHERE file_id=? LIMIT 1", [.int(source)]).first != nil {
                try db.run("DELETE FROM pages WHERE file_id=?", [.int(target)])
                try db.run("INSERT INTO pages(file_id, page, text) SELECT ?, page, text FROM pages WHERE file_id=?", [.int(target), .int(source)])
                try db.run("UPDATE files SET read_mtime=mtime, read_method=(SELECT read_method FROM files WHERE id=?) WHERE id=?", [.int(source), .int(target)])
            }
            try db.run("DELETE FROM picture_vectors WHERE file_id=?", [.int(target)])
            try db.run("INSERT INTO picture_vectors(file_id, tag, content_hash, vector, made_at) SELECT ?, tag, content_hash, vector, ? FROM picture_vectors WHERE file_id=?",
                       [.int(target), .double(Store.now), .int(source)])
            try db.run("DELETE FROM file_entities WHERE file_id=?", [.int(target)])
            try db.run("INSERT OR IGNORE INTO file_entities(file_id, entity_id) SELECT ?, entity_id FROM file_entities WHERE file_id=?", [.int(target), .int(source)])
        }
    }

    /// Stores what the reasoning model wrote about a file. Vectors, passages and
    /// relationships are untouched, so summarising a file never reshuffles groups.
    public func saveDeep(fileID: Int64, summary: String, docType: String, topics: [String], suggestedName: String?) throws {
        let t = String(data: try JSONSerialization.data(withJSONObject: topics), encoding: .utf8) ?? "[]"
        try db.run("UPDATE files SET summary=?, doc_type=?, topics=?, suggested_name=COALESCE(?, suggested_name), deep=1 WHERE id=?",
                   [.text(summary), .text(docType), .text(t), .opt(suggestedName), .int(fileID)])
    }
    /// `source` says how the name was made ("recipe" or "model"), so names from a recipe can be made again
    /// when the recipe changes.
    public func saveSuggestedName(fileID: Int64, _ name: String, source: String? = nil, values: String? = nil) throws {
        try db.run("UPDATE files SET suggested_name=?, name_source=?, name_values=? WHERE id=?", [.text(name), .opt(source), .opt(values), .int(fileID)])
    }
    public func nameValues(fileID: Int64) -> String? {
        (try? db.query("SELECT name_values v FROM files WHERE id=?", [.int(fileID)]))?.first?["v"].string
    }

    // MARK: What Sheaf learns about naming

    /// Notes that `name` issued a paper of `kind`: "seen" when a recipe name used it, "you" when you typed it.
    public func recordIssuer(kind: String, name: String, source: String) throws {
        try db.run("INSERT INTO issuers(kind, name, source) VALUES(?,?,?) ON CONFLICT(kind, name, source) DO UPDATE SET seen=seen+1",
                   [.text(kind), .text(name), .text(source)])
    }
    /// Issuers to trust for a kind: any you typed, and any seen on at least two papers.
    public func knownIssuers(kind: String, onlyYours: Bool = false) throws -> [String] {
        let sql = onlyYours ? "SELECT name FROM issuers WHERE kind=? AND source='you'"
                            : "SELECT name FROM issuers WHERE kind=? GROUP BY lower(name) HAVING MAX(source='you')=1 OR SUM(seen)>=2"
        return try db.query(sql, [.text(kind)]).compactMap { $0["name"].string }
    }
    public func nameStyle(kind: String) -> String? {
        (try? db.query("SELECT pattern FROM name_styles WHERE kind=?", [.text(kind)]))?.first?["pattern"].string
    }
    public func setNameStyle(kind: String, _ pattern: String) throws {
        try db.run("INSERT OR REPLACE INTO name_styles(kind, pattern) VALUES(?,?)", [.text(kind), .text(pattern)])
    }
    /// Your renames of files that have no recipe, newest last. Only the latest few are kept.
    public func addNameExample(excerpt: String, name: String) throws {
        try db.run("INSERT INTO name_examples(excerpt, name) VALUES(?,?)", [.text(excerpt), .text(name)])
        try db.run("DELETE FROM name_examples WHERE id NOT IN (SELECT id FROM name_examples ORDER BY id DESC LIMIT 5)")
    }
    public func nameExamples(limit: Int = 3) -> [(excerpt: String, name: String)] {
        ((try? db.query("SELECT excerpt, name FROM (SELECT * FROM name_examples ORDER BY id DESC LIMIT ?) ORDER BY id", [.int(Int64(limit))])) ?? [])
            .compactMap { r in r["excerpt"].string.flatMap { e in r["name"].string.map { (e, $0) } } }
    }
    /// Files named by a recipe of `kind`, with the values they were built from.
    public func recipeNamed(kind: String) throws -> [(id: Int64, values: String)] {
        try db.query("SELECT id, name_values v FROM files WHERE name_source='recipe' AND name_values LIKE ?", [.text("%\"_kind\":\"\(kind)\"%")])
            .compactMap { r in r["id"].int.flatMap { id in r["v"].string.map { (id, $0) } } }
    }

    /// Gives one proposed move a new file name (same folder, same extension).
    public func renamePlanOp(opID: Int64, to raw: String) throws {
        let stem = PathSafety.sanitizeComponent(raw)
        guard !stem.isEmpty, !stem.hasPrefix("."), let r = try db.query("SELECT plan_id, dst FROM plan_ops WHERE id=?", [.int(opID)]).first,
              let planID = r["plan_id"].int, let dst = r["dst"].string else { return }
        let ext = (dst as NSString).pathExtension
        let fresh = try freeDestination(planID: planID, folder: (dst as NSString).deletingLastPathComponent,
                                        name: ext.isEmpty ? stem : stem + "." + ext, ignoringOp: opID)
        try db.run("UPDATE plan_ops SET dst=? WHERE id=?", [.text(fresh), .int(opID)])
    }
    /// Moves of `fileIDs` in a proposed plan that rename their file take the file's current suggested name.
    /// Moves that keep the old name are left alone (renaming was off for them).
    @discardableResult
    public func refreshPlanNames(planID: Int64, fileIDs: Set<Int64>) throws -> Int {
        var n = 0
        for r in try db.query("SELECT id, file_id, src, dst FROM plan_ops WHERE plan_id=? AND status='proposed'", [.int(planID)]) {
            guard let id = r["id"].int, let f = r["file_id"].int, fileIDs.contains(f), let src = r["src"].string, let dst = r["dst"].string,
                  let name = try file(f)?.suggestedName else { continue }
            let stem = { (p: String) in ((p as NSString).lastPathComponent as NSString).deletingPathExtension }
            guard stem(src) != stem(dst), stem(dst).range(of: "^" + NSRegularExpression.escapedPattern(for: name) + "( \\d+)?$", options: .regularExpression) == nil else { continue }
            try renamePlanOp(opID: id, to: name); n += 1
        }
        return n
    }
    /// Forgets the suggested names made one way, so they are made again. Returns how many.
    @discardableResult
    public func clearSuggestedNames(source: String) throws -> Int {
        let n = Int(try db.query("SELECT COUNT(*) c FROM files WHERE name_source=?", [.text(source)]).first?["c"].int ?? 0)
        try db.run("UPDATE files SET suggested_name=NULL, name_source=NULL WHERE name_source=?", [.text(source)])
        return n
    }
    /// The start of a file's stored text, for prompts and previews.
    public func excerpt(fileID: Int64, maxChars: Int) throws -> String {
        var out = ""
        for r in try db.query("SELECT text FROM chunks WHERE file_id=? ORDER BY idx", [.int(fileID)]) {
            out += (out.isEmpty ? "" : "\n") + (r["text"].string ?? "")
            if out.count >= maxChars { break }
        }
        return String(out.prefix(maxChars))
    }
    public func deepCount() throws -> Int {
        Int(try db.query("SELECT COUNT(*) c FROM files WHERE missing=0 AND deep=1").first?["c"].int ?? 0)
    }

    public func setSkippedFolders(rootID: Int64, _ paths: [String]) {
        let data = (try? JSONSerialization.data(withJSONObject: Array(paths.prefix(500)))) ?? Data("[]".utf8)
        setSetting("skipped.\(rootID)", String(data: data, encoding: .utf8) ?? "[]")
    }
    public func skippedFolders(rootID: Int64? = nil) -> [String] {
        let ids = rootID.map { [$0] } ?? ((try? roots().map { $0.id }) ?? [])
        return ids.flatMap { id -> [String] in
            guard let d = setting("skipped.\(id)")?.data(using: .utf8) else { return [] }
            return (try? JSONSerialization.jsonObject(with: d) as? [String]) ?? []
        }
    }

    /// Folders the user asked Sheaf to leave out. Nothing in them is read, grouped or moved.
    public var leftOutFolders: [String] {
        get { setting("leftOutFolders").flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? [] }
        set { setSetting("leftOutFolders", (try? JSONEncoder().encode(Array(Set(newValue)).sorted())).map { String(decoding: $0, as: UTF8.self) } ?? "[]") }
    }

    /// Kinds of file the user asked Sheaf to leave out, as endings without the dot.
    public var leftOutTypes: [String] {
        get { setting("leftOutTypes").flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? [] }
        set { setSetting("leftOutTypes", (try? JSONEncoder().encode(Array(Set(newValue)).sorted())).map { String(decoding: $0, as: UTF8.self) } ?? "[]") }
    }

    public func setFailed(fileID: Int64, error: String) throws {
        try db.run("UPDATE files SET status='failed', error=? WHERE id=?", [.text(error), .int(fileID)])
    }

    /// Pictures that were read before a vision model was available.
    public func undescribedImages() throws -> [Int64] {
        try files().filter { !$0.missing && $0.status == .indexed && $0.extractMethod != "vision" && TextExtractor.isImage(path: $0.path, uti: $0.uti) }
            .filter { (try? excerpt(fileID: $0.id, maxChars: 400))?.count ?? 0 < 200 || $0.extractMethod == "metadata" }.map { $0.id }
    }

    /// Queues every file that is still on disk to be read again. Nothing on disk is touched.
    @discardableResult
    public func markAllPending() throws -> Int {
        try db.run("UPDATE files SET status='pending', error=NULL WHERE missing=0")
        return db.changes
    }

    /// Queues every file that can be read now. Those on a drive that is not connected keep what is known about them.
    @discardableResult
    public func markReadablePending() throws -> Int {
        let known = try files().filter { $0.status == .indexed }
        let away = Set(known.map(\.id)).subtracting(readable(known).map(\.id))
        var queued = 0
        try db.transaction {
            queued = try markAllPending()
            for id in away { try db.run("UPDATE files SET status='indexed' WHERE id=?", [.int(id)]) }
        }
        return queued - away.count
    }

    /// The description the vision model wrote for a photo, if the file is byte-for-byte the one
    /// that was described. Lets a re-read reuse it instead of looking at the photo again.
    public func storedPhotoDescription(fileID: Int64, hash: String) -> String? {
        let s = (try? db.query("SELECT summary FROM files WHERE id=? AND extract_method='vision' AND doc_type='Photo' AND content_hash=?",
                               [.int(fileID), .text(hash)]).first?["summary"].string) ?? nil
        return (s?.isEmpty ?? true) ? nil : s
    }

    public func requeue(fileID: Int64) throws {
        try db.run("UPDATE files SET status='pending', error=NULL WHERE id=?", [.int(fileID)])
    }

    static func normalizeEntity(_ s: String) -> String {
        s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    func pruneOrphans() throws {
        try db.run("DELETE FROM entities WHERE id NOT IN (SELECT entity_id FROM file_entities)")
    }

    // MARK: Vectors

    public func fileVectors() throws -> [(id: Int64, vector: [Float])] {
        let t = try vectorTable()
        return t.ids.enumerated().map { i, id in (id, t.vector(i)) }
    }
    /// The vectors of all read files as one block. Kept in memory, and read again only when files were read, went or came back.
    public func vectorTable() throws -> VectorTable {
        let r = try db.query("""
            SELECT count(*) n, total(id) ids, total(analyzed_at) read, max(analyzed_at) last FROM files
            WHERE status='indexed' AND missing=0 AND vector IS NOT NULL
            """).first
        let key = "\(r?["n"].int ?? 0)-\(r?["ids"].double ?? 0)-\(r?["read"].double ?? 0)-\(r?["last"].double ?? 0)"
        vectorsLock.lock(); defer { vectorsLock.unlock() }
        if let kept = vectorsKept, kept.key == key { return kept.table }
        var ids: [Int64] = [], numbers: [Float] = [], dim = 0
        try db.each("SELECT id, vector FROM files WHERE status='indexed' AND missing=0 AND vector IS NOT NULL ORDER BY id") { row in
            let b = row.bytes(1), d = VectorMath.dimension(b)
            if dim == 0 { dim = d; numbers.reserveCapacity(d * Int(r?["n"].int ?? 0)) }
            guard d == dim, d > 0 else { return }
            let from = numbers.count
            numbers.append(contentsOf: repeatElement(0, count: d))
            numbers.withUnsafeMutableBufferPointer { VectorMath.unpack(b, into: $0.baseAddress! + from) }
            ids.append(row.int(0))
        }
        let table = VectorTable(ids: ids, dim: dim, numbers: numbers)
        vectorsKept = (key, table)
        return table
    }
    /// The vectors by which files are compared with each other: with Sheaf's own reader, without what all files of the library share
    /// (see VectorTable.together). A search compares words with a file, and uses the vectors as they are.
    public func groupingTable() throws -> VectorTable {
        let plain = try vectorTable()
        guard let how = VectorTable.how(madeBy: setting("vectorsModel")) else { return plain }
        vectorsLock.lock()
        if let kept = groupingKept, kept.from === plain { vectorsLock.unlock(); return kept.table }
        vectorsLock.unlock()
        let made = plain.together(k: how.k, lean: how.lean, common: how.common)
        vectorsLock.lock(); groupingKept = (plain, made); vectorsLock.unlock()
        return made
    }
    /// Lets the block of vectors go. It is made again when it is next needed.
    public func forgetVectors() { vectorsLock.lock(); vectorsKept = nil; groupingKept = nil; vectorsLock.unlock() }
    /// Grouping vectors made with the given model (and format). Files read since have none yet.
    public func clusterVectors(tag: String) throws -> [Int64: [Float]] {
        var m: [Int64: [Float]] = [:]
        for r in try db.query("""
            SELECT v.file_id, v.vector FROM cluster_vectors v JOIN files f ON f.id=v.file_id
            WHERE v.tag=? AND f.status='indexed' AND f.missing=0
            """, [.text(tag)]) {
            if let id = r["file_id"].int, let d = r["vector"].data { m[id] = VectorMath.decode(d) }
        }
        return m
    }
    public func filesWithoutClusterVector(tag: String) throws -> [FileRecord] {
        let have = Set(try db.query("SELECT file_id FROM cluster_vectors WHERE tag=?", [.text(tag)]).compactMap { $0["file_id"].int })
        return try files().filter { $0.status == .indexed && !$0.missing && !have.contains($0.id) }
    }
    public func saveClusterVector(fileID: Int64, tag: String, vector: [Float]) throws {
        try db.run("INSERT OR REPLACE INTO cluster_vectors(file_id, tag, vector) VALUES(?,?,?)",
                   [.int(fileID), .text(tag), .blob(VectorMath.pack(vector))])
    }
    // MARK: Pictures

    /// Every read picture. Screenshots are looked at too: their text finds what they say, and the look finds "a map with a blue route".
    public func photos() throws -> [FileRecord] {
        try files().filter { f in
            !f.missing && f.status == .indexed && f.size <= TextExtractor.maxBytes && TextExtractor.isImage(path: f.path, uti: f.uti)
        }
    }
    /// Photos the picture model has not looked at yet, with the fingerprint of their content.
    public func photosWithoutVector(tag: String) throws -> [(file: FileRecord, hash: String)] {
        var hash: [Int64: String] = [:]
        for r in try db.query("SELECT id, content_hash FROM files WHERE content_hash IS NOT NULL AND id NOT IN (SELECT file_id FROM picture_vectors WHERE tag=?)", [.text(tag)]) {
            if let id = r["id"].int { hash[id] = r["content_hash"].string }
        }
        return try photos().compactMap { f in hash[f.id].map { (f, $0) } }
    }
    /// The vector already made for a picture with exactly this content (a copy of the same photo).
    func pictureVector(hash: String, tag: String) -> [Float]? {
        ((try? db.query("SELECT vector FROM picture_vectors WHERE content_hash=? AND tag=? LIMIT 1", [.text(hash), .text(tag)]))?.first?["vector"].data).map(VectorMath.decode)
    }
    public func savePictureVector(fileID: Int64, tag: String, hash: String, vector: [Float]) throws {
        try db.run("INSERT OR REPLACE INTO picture_vectors(file_id, tag, content_hash, vector, made_at) VALUES(?,?,?,?,?)",
                   [.int(fileID), .text(tag), .text(hash), .blob(VectorMath.pack(vector)), .double(Store.now)])
    }
    /// Changes whenever the set of searchable photos changes, so an in-memory copy knows when to reload.
    func pictureKey(tag: String) -> String {
        let r = (try? db.query("""
            SELECT count(*) n, ifnull(sum(p.file_id), 0) s, ifnull(max(p.made_at), 0) m FROM picture_vectors p JOIN files f ON f.id=p.file_id
            WHERE p.tag=? AND f.status='indexed' AND f.missing=0
            """, [.text(tag)]))?.first
        return "\(tag)-\(r?["n"].int ?? 0)-\(r?["s"].int ?? 0)-\(r?["m"].double ?? 0)"
    }
    func pictureRows(tag: String) throws -> [(chunkID: Int64, fileID: Int64, text: String, vector: Data)] {
        try db.query("""
            SELECT p.file_id, p.vector FROM picture_vectors p JOIN files f ON f.id=p.file_id
            WHERE p.tag=? AND f.status='indexed' AND f.missing=0 AND length(p.vector)>0 ORDER BY p.file_id
            """, [.text(tag)]).compactMap { r in r["vector"].data.map { (r["file_id"].int!, r["file_id"].int!, "", $0) } }
    }

    public func chunkVectors() throws -> [(chunkID: Int64, fileID: Int64, vector: [Float])] {
        try db.query("""
            SELECT c.id, c.file_id, c.vector FROM chunks c JOIN files f ON f.id=c.file_id
            WHERE f.missing=0 AND f.status='indexed' ORDER BY c.id
            """).compactMap { r in r["vector"].data.map { (r["id"].int!, r["file_id"].int!, VectorMath.decode($0)) } }
    }
    public func chunks() throws -> [(chunkID: Int64, fileID: Int64, text: String, vector: [Float])] {
        try db.query("""
            SELECT c.id, c.file_id, c.text, c.vector FROM chunks c JOIN files f ON f.id=c.file_id
            WHERE f.missing=0 AND f.status='indexed' ORDER BY c.id
            """).compactMap { r in r["vector"].data.map { (r["id"].int!, r["file_id"].int!, r["text"].string ?? "", VectorMath.decode($0)) } }
    }
    /// Changes whenever the set of searchable passages changes, so an in-memory copy knows when to reload.
    /// Changes whenever the passages search uses change. Row ids are reused by SQLite, so counts and the highest
    /// id are not enough: a file read again with as many passages as before would look unchanged. The time each
    /// file was read, and which files are present, are part of the key too.
    public func passageKey() -> String {
        let r = try? db.query("""
            SELECT (SELECT count(*) FROM chunks) n, (SELECT ifnull(max(id), 0) FROM chunks) m,
                   count(*) f, total(id) ids, total(analyzed_at) read
            FROM files WHERE status='indexed' AND missing=0
            """).first
        return "\(r?["n"].int ?? 0)-\(r?["m"].int ?? 0)-\(r?["f"].int ?? 0)-\(r?["ids"].double ?? 0)-\(r?["read"].double ?? 0)"
    }
    /// Passages of indexed files with their vectors as stored, for building the in-memory search index.
    public func passageRows() throws -> [(chunkID: Int64, fileID: Int64, text: String, vector: Data)] {
        try db.query("""
            SELECT c.id, c.file_id, c.text, c.vector FROM chunks c JOIN files f ON f.id=c.file_id
            WHERE f.missing=0 AND f.status='indexed' ORDER BY c.id
            """).compactMap { r in r["vector"].data.map { (r["id"].int!, r["file_id"].int!, r["text"].string ?? "", $0) } }
    }
    func passageIndex(key: String) throws -> SemanticSearch.PassageIndex {
        let room = Int((try? db.query("SELECT count(*) n FROM chunks").first?["n"].int ?? 0) ?? 0)
        return try SemanticSearch.PassageIndex(key: key, room: room) { add in
            try db.each("""
                SELECT c.id, c.file_id, c.vector, length(c.text)<60, substr(c.text, 1, 7)='Shows: ' AND instr(c.text, char(10))=0
                FROM chunks c JOIN files f ON f.id=c.file_id WHERE f.missing=0 AND f.status='indexed' AND c.vector IS NOT NULL ORDER BY c.id
                """) { add($0.int(0), $0.int(1), $0.bytes(2), $0.int(3) != 0, $0.int(4) != 0) }
        }
    }
    func pictureIndex(tag: String, key: String) throws -> SemanticSearch.PassageIndex {
        try SemanticSearch.PassageIndex(key: key, room: 0) { add in
            try db.each("""
                SELECT p.file_id, p.vector FROM picture_vectors p JOIN files f ON f.id=p.file_id
                WHERE p.tag=? AND f.status='indexed' AND f.missing=0 AND length(p.vector)>0 ORDER BY p.file_id
                """, [.text(tag)]) { add($0.int(0), $0.int(0), $0.bytes(1), false, false) }
        }
    }
    /// The words of some passages, by their id.
    func passageTexts(_ ids: [Int64]) -> [Int64: String] {
        guard !ids.isEmpty else { return [:] }
        var out: [Int64: String] = [:]
        let list = ids.map(String.init).joined(separator: ",")
        try? db.each("SELECT id, text FROM chunks WHERE id IN (\(list))") { out[$0.int(0)] = $0.text(1) }
        return out
    }
    /// The first page of each file whose text was saved, whether or not it has been read with the AI since.
    func firstPages(maxChars: Int) -> [Int64: String] {
        var out: [Int64: String] = [:]
        try? db.each("SELECT file_id, substr(text, 1, \(maxChars)) FROM pages ORDER BY file_id, page") { r in
            let f = r.int(0)
            if out[f] == nil { out[f] = r.text(1) }
        }
        return out
    }
    /// The start of every file's text at once, up to `maxChars` each, as `excerpt` gives it for one.
    func excerpts(maxChars: Int) -> [Int64: String] {
        var out: [Int64: String] = [:], full = Set<Int64>()
        try? db.each("SELECT file_id, text FROM chunks ORDER BY file_id, idx") { r in
            let f = r.int(0)
            if full.contains(f) { return }
            var t = out[f] ?? ""
            t += (t.isEmpty ? "" : "\n") + r.text(1)
            if t.count >= maxChars { full.insert(f); t = String(t.prefix(maxChars)) }
            out[f] = t
        }
        return out
    }
    /// Passages that contain a word or phrase, from the full-text index. Matching is by whole words
    /// with English stemming ("invoices" finds "invoice"), not by substring.
    public func chunkIDs(containing term: String) -> Set<Int64> {
        let phrase = "\"" + term.replacingOccurrences(of: "\"", with: "") + "\""
        var out = Set<Int64>()
        try? db.each("SELECT rowid FROM chunks_fts WHERE chunks_fts MATCH ?", [.text(phrase)]) { out.insert($0.int(0)) }
        return out
    }
    // MARK: Full text (for exact words and pages)

    /// Saves the whole readable text of a file, page by page, as read now. Needs no model, so it can
    /// happen while models download; indexing later reuses it instead of reading (or OCR-ing) again.
    public func savePages(fileID: Int64, pages: [String], method: String, mtime: Double) throws {
        let numbered = method == "pdf" || pages.count > 1
        try db.transaction {
            try db.run("DELETE FROM pages WHERE file_id=?", [.int(fileID)])
            for (i, t) in pages.enumerated() where !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try db.run("INSERT INTO pages(file_id, page, text) VALUES(?,?,?)", [.int(fileID), .int(numbered ? Int64(i + 1) : 0), .text(t)])
            }
            try db.run("UPDATE files SET read_mtime=?, read_method=? WHERE id=?", [.double(mtime), .text(method), .int(fileID)])
        }
    }

    /// Each file's content fingerprint, for spotting exact copies.
    public func contentHashes(fileIDs: [Int64]) -> [Int64: String] {
        guard !fileIDs.isEmpty else { return [:] }
        let list = fileIDs.map(String.init).joined(separator: ",")
        let rows = (try? db.query("SELECT id, content_hash FROM files WHERE id IN (\(list))")) ?? []
        var out: [Int64: String] = [:]
        for r in rows { if let id = r["id"].int, let h = r["content_hash"].string { out[id] = h } }
        return out
    }
    /// A file's saved text, page by page (page 0 when the file has no pages), whatever its age.
    public func pageTexts(fileID: Int64) -> [(page: Int, text: String)] {
        ((try? db.query("SELECT page, text FROM pages WHERE file_id=? ORDER BY page", [.int(fileID)])) ?? [])
            .map { (Int($0["page"].int ?? 0), $0["text"].string ?? "") }
    }
    /// Passages of the given files with their vectors.
    public func chunks(fileIDs: [Int64]) throws -> [(chunkID: Int64, fileID: Int64, text: String, vector: [Float])] {
        guard !fileIDs.isEmpty else { return [] }
        let list = fileIDs.map(String.init).joined(separator: ",")
        return try db.query("SELECT id, file_id, text, vector FROM chunks WHERE file_id IN (\(list)) ORDER BY id")
            .compactMap { r in r["vector"].data.map { (r["id"].int!, r["file_id"].int!, r["text"].string ?? "", VectorMath.decode($0)) } }
    }

    /// The saved text of a file, if it was read since it last changed.
    public func readText(fileID: Int64, mtime: Double) -> ExtractedText? {
        guard let r = try? db.query("SELECT read_mtime, read_method FROM files WHERE id=?", [.int(fileID)]).first,
              let m = r["read_mtime"].double, m == mtime, let method = r["read_method"].string else { return nil }
        if method == "metadata" { return ExtractedText(text: "", method: method) }
        let rows = (try? db.query("SELECT page, text FROM pages WHERE file_id=? ORDER BY page", [.int(fileID)])) ?? []
        guard !rows.isEmpty else { return nil }
        var pages: [String]
        if rows.allSatisfy({ ($0["page"].int ?? 0) == 0 }) {
            pages = rows.compactMap { $0["text"].string }
        } else {
            let last = Int(rows.compactMap { $0["page"].int }.max() ?? 1)
            pages = Array(repeating: "", count: max(last, 1))
            for r in rows { if let n = r["page"].int, n >= 1 { pages[Int(n) - 1] = r["text"].string ?? "" } }
        }
        let text = pages.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return ExtractedText(text: String(text.prefix(TextExtractor.maxChars)), method: method, pages: pages)
    }

    /// Files whose text has not been read since they last changed, files still waiting to be indexed first.
    public func unreadFiles() throws -> [FileRecord] {
        try records("""
            SELECT \(Store.fileColumns) FROM files WHERE missing=0 AND (read_mtime IS NULL OR read_mtime<>mtime)
              AND (status<>'indexed' OR extract_method IN ('pdf', 'document', 'text'))
            ORDER BY status='indexed', id
            """)
    }

    static func ftsPhrase(_ term: String) -> String { "\"" + term.replacingOccurrences(of: "\"", with: "") + "\"" }

    /// Files whose text contains a word or phrase (whole words, English stemming; "INV-2043" also finds "INV 2043").
    /// Covers saved full text and the passages of photos (their descriptions and labels).
    public func fileIDs(textContaining term: String) -> Set<Int64> {
        let q = Store.ftsPhrase(term)
        let a = (try? db.query("""
            SELECT DISTINCT p.file_id f FROM pages_fts JOIN pages p ON p.id=pages_fts.rowid
            JOIN files x ON x.id=p.file_id WHERE pages_fts MATCH ? AND x.missing=0
            """, [.text(q)])) ?? []
        let b = (try? db.query("""
            SELECT DISTINCT c.file_id f FROM chunks_fts JOIN chunks c ON c.id=chunks_fts.rowid
            JOIN files x ON x.id=c.file_id WHERE chunks_fts MATCH ? AND x.missing=0
            """, [.text(q)])) ?? []
        return Set((a + b).compactMap { $0["f"].int })
    }

    /// For each file matching any of the terms: its best-matching page (0 when the file has no pages)
    /// and a short excerpt around the words.
    public func bestPages(any terms: [String], limit: Int = 400) -> [Int64: (page: Int, snippet: String)] {
        guard !terms.isEmpty else { return [:] }
        let q = terms.map(Store.ftsPhrase).joined(separator: " OR ")
        let rows = (try? db.query("""
            SELECT p.file_id f, p.page pg, snippet(pages_fts, 0, '', '', '…', 20) s
            FROM pages_fts JOIN pages p ON p.id=pages_fts.rowid JOIN files x ON x.id=p.file_id
            WHERE pages_fts MATCH ? AND x.missing=0 ORDER BY bm25(pages_fts) LIMIT ?
            """, [.text(q), .int(Int64(limit))])) ?? []
        var out: [Int64: (page: Int, snippet: String)] = [:]
        for r in rows {
            guard let f = r["f"].int, out[f] == nil else { continue }
            out[f] = (Int(r["pg"].int ?? 0), (r["s"].string ?? "").replacingOccurrences(of: "\n", with: " "))
        }
        return out
    }

    /// Files whose name contains a term, ignoring case and treating _ - . as spaces.
    public func fileIDs(nameContaining term: String) -> Set<Int64> {
        let norm = term.lowercased().replacingOccurrences(of: "[_\\-.]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%")
        guard norm.trimmingCharacters(in: .whitespaces).count >= 2 else { return [] }
        let rows = (try? db.query("""
            SELECT id FROM files WHERE missing=0
              AND replace(replace(replace(lower(name), '_', ' '), '-', ' '), '.', ' ') LIKE ? ESCAPE '\\'
            """, [.text("%" + norm + "%")])) ?? []
        return Set(rows.compactMap { $0["id"].int })
    }

    /// The page of a file whose text contains a passage, so a match found by meaning can open at its page.
    public func page(fileID: Int64, containing passage: String) -> Int? {
        let line = passage.split(separator: "\n").first.map(String.init) ?? passage
        let probe = String(line.trimmingCharacters(in: .whitespaces).prefix(40))
        guard probe.count >= 12 else { return nil }
        return (try? db.query("SELECT page FROM pages WHERE file_id=? AND page>0 AND instr(text, ?)>0 ORDER BY page LIMIT 1",
                              [.int(fileID), .text(probe)]).first?["page"].int).map { Int($0) }
    }

    /// How many files have searchable text, to weigh how rare a word is.
    public func searchableFileCount() -> Int {
        Int((try? db.query("SELECT count(DISTINCT file_id) n FROM pages").first?["n"].int ?? 0) ?? 0)
    }

    public func chunkText(_ id: Int64) throws -> String {
        try db.query("SELECT text FROM chunks WHERE id=?", [.int(id)]).first?["text"].string ?? ""
    }

    // MARK: Entities

    public func entities(fileID: Int64) throws -> [Entity] {
        try db.query("""
            SELECT e.id, e.name, e.type FROM entities e JOIN file_entities fe ON fe.entity_id=e.id
            WHERE fe.file_id=? ORDER BY e.name COLLATE NOCASE
            """, [.int(fileID)]).map { Entity(id: $0["id"].int!, name: $0["name"].string!, type: $0["type"].string ?? "") }
    }
    /// entity id -> ids of live files mentioning it.
    public func entityIndex() throws -> [Int64: [Int64]] {
        var m: [Int64: [Int64]] = [:]
        try db.each("""
            SELECT fe.entity_id e, fe.file_id f FROM file_entities fe JOIN files x ON x.id=fe.file_id
            WHERE x.missing=0 AND x.status='indexed'
            """) { m[$0.int(0), default: []].append($0.int(1)) }
        return m
    }
    /// "fileID|label" for files Sheaf graded as not fitting a collection (kept on record, not shown), so the
    /// Graph does not suggest moving them straight back in.
    public func leftOutOfCollections() -> Set<String> {
        let rows = (try? db.query("SELECT cm.file_id f, c.label l FROM cluster_members cm JOIN clusters c ON c.id=cm.cluster_id WHERE cm.tier=2")) ?? []
        return Set(rows.compactMap { r in r["f"].int.map { "\($0)|\(r["l"].string ?? "")" } })
    }

    /// How much text Sheaf read from each file (all passages together), in characters.
    public func textLengths() throws -> [Int64: Int] {
        var m: [Int64: Int] = [:]
        for r in try db.query("SELECT file_id f, sum(length(text)) n FROM chunks GROUP BY file_id") { m[r["f"].int!] = Int(r["n"].int ?? 0) }
        return m
    }
    public func entityTypes() throws -> [Int64: String] {
        var m: [Int64: String] = [:]
        for r in try db.query("SELECT id, type FROM entities") { m[r["id"].int!] = r["type"].string ?? "" }
        return m
    }
    public func entityNames() throws -> [Int64: String] {
        var m: [Int64: String] = [:]
        for r in try db.query("SELECT id, name FROM entities") { m[r["id"].int!] = r["name"].string! }
        return m
    }
    /// Names whose text contains one of the given words, with how many live files mention each.
    public func entities(matching words: [String], limit: Int = 12) throws -> [(entity: Entity, fileCount: Int)] {
        let ws = words.map(Store.normalizeEntity).filter { $0.count >= 3 }
        guard !ws.isEmpty else { return [] }
        let clause = ws.map { _ in "e.norm LIKE ?" }.joined(separator: " OR ")
        return try db.query("""
            SELECT e.id, e.name, e.type, COUNT(*) c FROM entities e JOIN file_entities fe ON fe.entity_id=e.id
            JOIN files f ON f.id=fe.file_id WHERE f.missing=0 AND e.type IN ('person','place','organisation')
            AND (\(clause)) GROUP BY e.id ORDER BY c DESC, e.name LIMIT ?
            """, ws.map { .text("%\($0)%") } + [.int(Int64(limit))]).map {
            (Entity(id: $0["id"].int!, name: $0["name"].string!, type: $0["type"].string ?? ""), Int($0["c"].int!))
        }
    }
    public func fileIDs(entityID: Int64) throws -> [Int64] {
        try db.query("""
            SELECT fe.file_id f FROM file_entities fe JOIN files x ON x.id=fe.file_id
            WHERE fe.entity_id=? AND x.missing=0 ORDER BY x.name COLLATE NOCASE
            """, [.int(entityID)]).map { $0["f"].int! }
    }
    public func entity(_ id: Int64) throws -> Entity? {
        try db.query("SELECT id, name, type FROM entities WHERE id=?", [.int(id)]).first.map {
            Entity(id: $0["id"].int!, name: $0["name"].string!, type: $0["type"].string ?? "")
        }
    }
    public func topEntities(limit: Int = 50) throws -> [(entity: Entity, fileCount: Int)] {
        try db.query("""
            SELECT e.id, e.name, e.type, COUNT(*) c FROM entities e JOIN file_entities fe ON fe.entity_id=e.id
            JOIN files f ON f.id=fe.file_id WHERE f.missing=0 GROUP BY e.id ORDER BY c DESC, e.name LIMIT ?
            """, [.int(Int64(limit))]).map {
            (Entity(id: $0["id"].int!, name: $0["name"].string!, type: $0["type"].string ?? ""), Int($0["c"].int!))
        }
    }

    // MARK: Relationships

    public func deleteRelationships(fileID: Int64) throws {
        try db.run("DELETE FROM relationships WHERE a=? OR b=?", [.int(fileID), .int(fileID)])
    }
    public func upsertRelationship(_ x: Int64, _ y: Int64, kind: String, weight: Double, explanation: String) throws {
        let (a, b) = x < y ? (x, y) : (y, x)
        try db.run("""
            INSERT INTO relationships(a,b,kind,weight,explanation) VALUES(?,?,?,?,?)
            ON CONFLICT(a,b,kind) DO UPDATE SET weight=excluded.weight, explanation=excluded.explanation
            """, [.int(a), .int(b), .text(kind), .double(weight), .text(explanation)])
    }
    private func rel(_ r: Row) -> Relationship {
        Relationship(id: r["id"].int!, a: r["a"].int!, b: r["b"].int!, kind: r["kind"].string ?? "",
                     weight: r["weight"].double ?? 0, explanation: r["explanation"].string ?? "")
    }
    public func relationships(fileID: Int64) throws -> [Relationship] {
        try db.query("SELECT * FROM relationships WHERE a=? OR b=? ORDER BY weight DESC", [.int(fileID), .int(fileID)]).map(rel)
    }
    public func allRelationships() throws -> [Relationship] {
        var out: [Relationship] = []
        // The same few sentences are there tens of thousands of times ("Their content is 81% similar in meaning."). Each is kept once.
        var said = Set<String>()
        try db.each("SELECT id, a, b, kind, weight, explanation FROM relationships ORDER BY id") { r in
            out.append(Relationship(id: r.int(0), a: r.int(1), b: r.int(2), kind: r.text(3), weight: r.double(4), explanation: said.insert(r.text(5)).memberAfterInsert))
        }
        return out
    }
    public func setExplanation(relationshipID: Int64, _ text: String) throws {
        try db.run("UPDATE relationships SET explanation=? WHERE id=?", [.text(text), .int(relationshipID)])
    }

    // MARK: Clusters

    public func clusters() throws -> [Cluster] {
        var members: [Int64: [Int64]] = [:], weak: [Int64: Set<Int64>] = [:]
        // Very weak members (tier 2) are kept on record but not shown.
        try db.each("""
            SELECT cm.cluster_id c, cm.file_id f, cm.tier t FROM cluster_members cm JOIN files x ON x.id=cm.file_id
            WHERE x.missing=0 AND cm.tier < 2 ORDER BY cm.tier, cm.score DESC
            """) { r in
            let c = r.int(0), f = r.int(1)
            members[c, default: []].append(f)
            if r.int(2) == 1 { weak[c, default: Set<Int64>()].insert(f) }
        }
        // A collection of one file is not a collection: it stays a loose file, unless the person made it by hand.
        var made = Set(((try? pins()) ?? [:]).values.map { $0.lowercased() }).union(((try? held()) ?? [:]).values.map { $0.lowercased() }); made.remove("")
        return try db.query("SELECT * FROM clusters ORDER BY label COLLATE NOCASE").map {
            var c = Cluster(id: $0["id"].int!, label: $0["label"].string ?? "", description: $0["description"].string ?? "",
                            rationale: $0["rationale"].string ?? "", memberIDs: members[$0["id"].int!] ?? [])
            c.weakIDs = weak[c.id] ?? []
            return c
        }.filter { !$0.memberIDs.isEmpty && ($0.memberIDs.count >= 2 || made.contains($0.label.lowercased())) }
    }
    /// Every file that has a place in a collection, also the ones that are not in the library just now.
    public func placedFiles() throws -> Set<Int64> {
        Set(try db.query("SELECT DISTINCT file_id f FROM cluster_members").compactMap { $0["f"].int })
    }
    /// Files that were in no collection when they were left out. Known until the collections are next made again, so that they can
    /// come back as loose files without sorting the whole library.
    public var looseWhenLeftOut: Set<Int64> {
        get {
            guard let raw = setting("looseLeftOut"), let saved = try? JSONDecoder().decode([String: [Int64]].self, from: Data(raw.utf8)) else { return [] }
            return Set(saved[collectionsMade] ?? [])
        }
        set { setSetting("looseLeftOut", (try? JSONEncoder().encode([collectionsMade: newValue.sorted()])).map { String(decoding: $0, as: UTF8.self) } ?? "") }
    }
    private var collectionsMade: String {
        String((try? db.query("SELECT ifnull(min(created_at),0) t FROM clusters").first?["t"].double ?? 0) ?? 0)
    }
    public func replaceClusters(_ items: [(label: String, description: String, rationale: String, members: [(Int64, Double)])],
                                tiers: [Int64: Int] = [:], known: Set<Int64>? = nil) throws {
        try db.transaction {
            let back = try rememberPlacesOfMissing(known: known)
            try db.run("DELETE FROM clusters")
            try db.run("DELETE FROM pins_waiting")        // the numbers they point at are about to be given out again
            for c in items {
                let id = try db.run("INSERT INTO clusters(label, description, rationale, created_at) VALUES(?,?,?,?)",
                                    [.text(c.label), .text(c.description), .text(c.rationale), .double(Store.now)])
                for (f, s) in c.members {
                    try db.run("INSERT OR REPLACE INTO cluster_members(cluster_id, file_id, score, tier) VALUES(?,?,?,?)",
                               [.int(id), .int(f), .double(s), .int(Int64(tiers[f] ?? 0))])
                }
            }
            for f in back { try returnToPlace(f) }
        }
    }
    // MARK: Manual grouping
    //
    // When the user moves a file, the choice is recorded as a "pin" (file -> group name,
    // or an empty name for "keep on its own"). Pins outlive regrouping: automatic grouping
    // never moves a pinned file.
    public func pins() throws -> [Int64: String] {
        var m: [Int64: String] = [:]
        for r in try db.query("SELECT file_id, label FROM pins WHERE folder<2") { m[r["file_id"].int!] = r["label"].string ?? "" }
        return m
    }
    /// The files of collections the person made or named, which stay together however often everything is sorted (folder 2 in `pins`).
    /// Nobody chose a place for each of them, so they teach nothing and may still be questioned.
    func held() throws -> [Int64: String] {
        var m: [Int64: String] = [:]
        for r in try db.query("SELECT file_id, label FROM pins WHERE folder=2 AND label<>''") { m[r["file_id"].int!] = r["label"].string ?? "" }
        return m
    }
    private func hold(_ cluster: Int64, _ label: String) throws {
        try db.run("INSERT OR IGNORE INTO pins(file_id, label, folder) SELECT file_id, ?, 2 FROM cluster_members WHERE cluster_id=? AND tier<2", [.text(label), .int(cluster)])
    }
    /// For names that were given before files were held: what is in such a collection now is what it holds.
    func holdNamedCollections() throws {
        let typed = Set((setting("userLabels") ?? "").split(separator: "\n").map(String.init))
        guard !typed.isEmpty else { return }
        let settled = Set(try db.query("SELECT DISTINCT label FROM pins WHERE folder>0").compactMap { $0["label"].string?.lowercased() })
        for c in try clusters() where typed.contains(c.label.lowercased()) && !settled.contains(c.label.lowercased()) && c.rationale != Store.madeByYou { try hold(c.id, c.label) }
    }
    static let madeByYou = "You created this group."
    /// The ones the person chose one by one, without those that are held by the folder they were organised into.
    func pinsByHand() throws -> [Int64: String] {
        var m: [Int64: String] = [:]
        for r in try db.query("SELECT file_id, label FROM pins WHERE folder=0") { m[r["file_id"].int!] = r["label"].string ?? "" }
        return m
    }
    /// Files whose place the user chose, also those in a collection that has no name yet.
    func placedByHand() throws -> Set<Int64> {
        Set(try pins().keys).union(try db.query("SELECT file_id f FROM pins_waiting").compactMap { $0["f"].int })
    }
    private func dropEmptyClusters() throws {
        try db.run("DELETE FROM clusters WHERE id NOT IN (SELECT cluster_id FROM cluster_members)")
    }
    static let groupTables = ["clusters", "cluster_members", "pins"]
    /// What is kept by a collection's name and changes with it: undoing a change to a collection brings these back too.
    static let groupSettings = ["chapters", "userLabels", "keptTogether", keptFoldersKey]
    private func snapSettings() -> [Int64: [String: String]] {
        guard let d = setting("snapSettings")?.data(using: .utf8) else { return [:] }
        return (try? JSONDecoder().decode([Int64: [String: String]].self, from: d)) ?? [:]
    }

    /// Saves the groups as they are now, so a change to them can be undone. Keeps the last 20.
    public func takeGroupSnapshot() throws -> Int64 {
        for t in Store.groupTables {
            try db.exec("CREATE TABLE IF NOT EXISTS snap_\(t) AS SELECT 0 AS snap, * FROM \(t) WHERE 0")
            // A table that gained columns since the snapshot table was made: start it again.
            let live = try db.query("PRAGMA table_info(\(t))").count
            let saved = try db.query("PRAGMA table_info(snap_\(t))").count
            if saved != live + 1 {
                try db.exec("DROP TABLE snap_\(t)")
                try db.exec("CREATE TABLE snap_\(t) AS SELECT 0 AS snap, * FROM \(t) WHERE 0")
            }
        }
        let n = (try db.query("SELECT ifnull(max(snap), 0) + 1 n FROM snap_clusters").first?["n"].int) ?? 1
        try db.transaction {
            for t in Store.groupTables {
                try db.run("INSERT INTO snap_\(t) SELECT ?, * FROM \(t)", [.int(n)])
                try db.run("DELETE FROM snap_\(t) WHERE snap <= ?", [.int(n - 20)])
            }
            var kept = snapSettings().filter { $0.key > n - 20 && $0.key < n }
            kept[n] = Dictionary(uniqueKeysWithValues: Store.groupSettings.map { ($0, setting($0) ?? "") })
            setSetting("snapSettings", (try? JSONEncoder().encode(kept)).map { String(decoding: $0, as: UTF8.self) } ?? "")
        }
        return n
    }

    /// Puts the groups back exactly as they were in a snapshot. Files on disk are not touched.
    public func restoreGroupSnapshot(_ n: Int64) throws {
        try db.transaction {
            try db.run("DELETE FROM cluster_members")
            try db.run("DELETE FROM clusters")
            try db.run("DELETE FROM pins")
            try db.run("DELETE FROM pins_waiting")
            for t in Store.groupTables {
                let cols = try db.query("PRAGMA table_info(\(t))").compactMap { $0["name"].string }.joined(separator: ", ")
                // A file whose record has gone since then cannot be put back, and must not stop the others.
                let still = t == "clusters" ? "" : " AND file_id IN (SELECT id FROM files)"
                try db.run("INSERT INTO \(t)(\(cols)) SELECT \(cols) FROM snap_\(t) WHERE snap=?\(still)", [.int(n)])
            }
            for (key, value) in snapSettings()[n] ?? [:] { setSetting(key, value) }
        }
    }

    /// Every file in a group, including any that are missing for now (in the Trash, on an unplugged drive).
    public func allMemberIDs(cluster id: Int64) throws -> [Int64] {
        try db.query("SELECT file_id FROM cluster_members WHERE cluster_id=?", [.int(id)]).compactMap { $0["file_id"].int }
    }

    /// Moves every file of one group into another, which can be renamed at the same time.
    /// The emptied group goes away; the files stay where they are on disk.
    public func mergeCluster(_ source: Int64, into target: Int64, name: String? = nil) throws {
        guard source != target else { return }
        func label(_ id: Int64) throws -> String { try db.query("SELECT label FROM clusters WHERE id=?", [.int(id)]).first?["label"].string ?? "" }
        let from = try label(source), book = chapterBook(try label(target)).joined(with: chapterBook(from))
        try move(fileIDs: try allMemberIDs(cluster: source), toCluster: target)
        if let name, !name.trimmingCharacters(in: .whitespaces).isEmpty { try renameCluster(target, to: name) }
        // The chapters of both go on in the one that is left.
        saveChapterBook(ChapterBook(), for: from)
        relabelKeptFolders(from: from, to: try label(target))
        let now = try label(target)
        saveChapterBook(book, for: now)
        // Put together by the person, so it is theirs, and stays together.
        if !now.isEmpty { rememberUserLabel(now); try hold(target, now) }
    }

    public func move(fileIDs: [Int64], toCluster id: Int64) throws {
        try db.transaction {
            guard let label = try db.query("SELECT label FROM clusters WHERE id=?", [.int(id)]).first?["label"].string else { return }
            for f in fileIDs {
                try db.run("DELETE FROM cluster_members WHERE file_id=?", [.int(f)])
                try db.run("INSERT INTO cluster_members(cluster_id, file_id, score) VALUES(?,?,0)", [.int(id), .int(f)])
                try db.run("DELETE FROM pins_waiting WHERE file_id=?", [.int(f)])
                if label.isEmpty {
                    // Still being named. An empty name would mean "keep on its own", so the choice waits for the name.
                    try db.run("DELETE FROM pins WHERE file_id=?", [.int(f)])
                    try db.run("INSERT INTO pins_waiting(file_id, cluster_id) VALUES(?,?)", [.int(f), .int(id)])
                } else {
                    try db.run("INSERT INTO pins(file_id, label) VALUES(?,?) ON CONFLICT(file_id) DO UPDATE SET label=excluded.label, folder=0", [.int(f), .text(label)])
                }
            }
            try dropEmptyClusters()
        }
    }
    /// The collection has its name now: files put into it by hand before that are kept in it by that name.
    private func settlePins(cluster id: Int64, label: String) throws {
        guard !label.isEmpty else { return }
        try db.run("INSERT OR REPLACE INTO pins(file_id, label) SELECT file_id, ? FROM pins_waiting WHERE cluster_id=?", [.text(label), .int(id)])
        try db.run("DELETE FROM pins_waiting WHERE cluster_id=?", [.int(id)])
    }
    public func removeFromGroups(fileIDs: [Int64]) throws {
        try db.transaction {
            for f in fileIDs {
                try db.run("DELETE FROM pins_waiting WHERE file_id=?", [.int(f)])
                try db.run("DELETE FROM cluster_members WHERE file_id=?", [.int(f)])
                try db.run("INSERT INTO pins(file_id, label) VALUES(?, '') ON CONFLICT(file_id) DO UPDATE SET label='', folder=0", [.int(f)])
            }
            try dropEmptyClusters()
        }
    }
    @discardableResult
    public func createGroup(label raw: String, fileIDs: [Int64]) throws -> Int64 {
        let base = PathSafety.sanitizeComponent(raw).isEmpty ? "New group" : PathSafety.sanitizeComponent(raw)
        let taken = Set(try db.query("SELECT label FROM clusters").compactMap { $0["label"].string?.lowercased() })
        var label = base, n = 2
        while taken.contains(label.lowercased()) { label = "\(base) \(n)"; n += 1 }
        let id = try db.run("INSERT INTO clusters(label, description, rationale, created_at) VALUES(?, '', ?, ?)",
                            [.text(label), .text(Store.madeByYou), .double(Store.now)])
        try move(fileIDs: fileIDs, toCluster: id)
        rememberUserLabel(label)
        return id
    }
    /// Replaces a group's one-line description and its reason, e.g. after the user merges groups.
    public func setClusterNote(_ id: Int64, description: String, rationale: String) throws {
        try db.run("UPDATE clusters SET description=?, rationale=? WHERE id=?", [.text(description), .text(rationale), .int(id)])
    }
    /// Collections the person made or named themselves, not ones Sheaf only suggested.
    public func madeByHand(_ clusters: [Cluster]) -> [Cluster] {
        let mine = Set((setting("userLabels") ?? "").split(separator: "\n").map(String.init))
        return clusters.filter { !$0.label.isEmpty && ($0.rationale == Store.madeByYou || mine.contains($0.label.lowercased())) }
    }

    /// The collections of the person's own that have files of this folder. They lose them when the folder is removed from Sheaf.
    public func ownCollections(with root: Int64) throws -> [String] {
        let files = Set(try self.files(rootID: root).map(\.id))
        return madeByHand(try clusters()).filter { c in c.memberIDs.contains { files.contains($0) } }.map(\.label)
    }

    /// Remembered so regrouping never replaces a name the user chose.
    func rememberUserLabel(_ label: String) {
        var mine = Set((setting("userLabels") ?? "").split(separator: "\n").map(String.init))
        mine.insert(label.lowercased())
        setSetting("userLabels", mine.sorted().joined(separator: "\n"))
    }

    /// The names of the other collections, in small letters.
    func labelsInUse(besides id: Int64) -> Set<String> {
        var out = Set<String>()
        try? db.each("SELECT label FROM clusters WHERE id<>? AND label<>''", [.int(id)]) { out.insert($0.text(0).lowercased()) }
        return out
    }

    public func renameCluster(_ id: Int64, to raw: String) throws {
        let label = PathSafety.sanitizeComponent(raw)
        guard !label.isEmpty, let old = try db.query("SELECT label FROM clusters WHERE id=?", [.int(id)]).first?["label"].string else { return }
        try db.transaction {
            try db.run("UPDATE clusters SET label=? WHERE id=?", [.text(label), .int(id)])
            // An empty name in pins means "keep on its own": naming a new collection must not gather those files.
            if !old.isEmpty { try db.run("UPDATE pins SET label=? WHERE label=?", [.text(label), .text(old)]) }
            try settlePins(cluster: id, label: label)
            try hold(id, label)
        }
        carryLook(from: old, to: label)
        rememberUserLabel(label)
    }
    // MARK: Logos

    /// The logos people chose for their collections, by lower-case name. Kept by name, like the names people type,
    /// because regrouping makes new rows for the same collections.
    public func stamps() -> [String: BookStamp] {
        guard let d = setting("stamps")?.data(using: .utf8), let m = try? JSONDecoder().decode([String: String].self, from: d) else { return [:] }
        return m.compactMapValues(BookStamp.init(rawValue:))
    }
    /// Nil hands the choice back to Sheaf. A chosen logo also keeps the collection's name through regrouping, so the two stay together.
    public func setStamp(_ stamp: BookStamp?, for label: String) {
        guard !label.isEmpty else { return }
        var m = stamps()
        m[label.lowercased()] = stamp
        saveStamps(m)
        guard stamp != nil else { return }
        rememberUserLabel(label)
        if let id = try? db.query("SELECT id FROM clusters WHERE label=? COLLATE NOCASE", [.text(label)]).first?["id"].int { try? hold(id, label) }
    }
    private func saveStamps(_ m: [String: BookStamp]) {
        guard let d = try? JSONEncoder().encode(m.mapValues(\.rawValue)) else { return }
        setSetting("stamps", String(decoding: d, as: UTF8.self))
    }
    /// A renamed collection keeps its cloth and its chosen logo. The old name keeps them too, so undoing the rename brings them back.
    func carryLook(from old: String, to new: String) {
        carryChapters(from: old, to: new)
        relabelKeptFolders(from: old, to: new)
        var c = savedCloths()
        if let cloth = c[old.lowercased()] { c[new.lowercased()] = cloth; saveCloths(c) }
        var m = stamps()
        guard let s = m[old.lowercased()] else { return }
        m[new.lowercased()] = s
        saveStamps(m)
    }

    /// The cloth each collection is bound in, by lower-case name. Handed out once and then kept, so a book does not
    /// change colour when another collection is added or renamed. A new collection takes the cloth used least.
    public func cloths(for labels: [String], outOf n: Int) -> [String: Int] {
        var kept = savedCloths()
        let names = labels.map { $0.lowercased() }
        let first = kept.isEmpty
        var used = [Int](repeating: 0, count: n)
        for l in Set(names) { if let c = kept[l] { used[c % n] += 1 } }
        var changed = false
        for (i, l) in names.enumerated() where !l.isEmpty && kept[l] == nil {
            let c = first ? i % n : (used.indices.min { used[$0] < used[$1] } ?? 0)
            kept[l] = c; used[c] += 1; changed = true
        }
        if changed { saveCloths(kept) }
        return kept
    }
    private func savedCloths() -> [String: Int] {
        guard let d = setting("cloths")?.data(using: .utf8) else { return [:] }
        return (try? JSONDecoder().decode([String: Int].self, from: d)) ?? [:]
    }
    private func saveCloths(_ m: [String: Int]) {
        if let d = try? JSONEncoder().encode(m) { setSetting("cloths", String(decoding: d, as: UTF8.self)) }
    }

    /// Hands files back to automatic grouping.
    public func unpin(fileIDs: [Int64]) throws {
        for f in fileIDs { try db.run("DELETE FROM pins WHERE file_id=?", [.int(f)]) }
    }

    public func nameCluster(_ id: Int64, label: String, description: String, rationale: String) throws {
        try db.run("UPDATE clusters SET label=?, description=?, rationale=? WHERE id=?",
                   [.text(label), .text(description), .text(rationale), .int(id)])
        try settlePins(cluster: id, label: label)
    }
    public func cluster(forFile id: Int64) throws -> Cluster? {
        try clusters().first { $0.memberIDs.contains(id) }
    }

    // MARK: Plans

    /// Saves the short on-row reason for each file of a plan, by file id.
    public func setBriefs(planID: Int64, _ briefs: [Int64: String]) throws {
        try db.transaction {
            for (file, text) in briefs where !text.isEmpty {
                try db.run("UPDATE plan_ops SET brief=? WHERE plan_id=? AND file_id=?", [.text(text), .int(planID), .int(file)])
            }
        }
    }

    public func createPlan(rootID: Int64, ops: [(fileID: Int64, src: String, dst: String, reason: String)]) throws -> Int64 {
        try db.transaction {
            try db.run("UPDATE plans SET status='discarded' WHERE root_id=? AND status='proposed'", [.int(rootID)])
            let pid = try db.run("INSERT INTO plans(root_id, created_at, status) VALUES(?,?, 'proposed')", [.int(rootID), .double(Store.now)])
            for o in ops {
                try db.run("INSERT INTO plan_ops(plan_id, file_id, src, dst, reason) VALUES(?,?,?,?,?)",
                           [.int(pid), .int(o.fileID), .text(o.src), .text(o.dst), .text(o.reason)])
            }
            return pid
        }
    }
    public func setPlanFolders(_ planID: Int64, _ folders: [PlanFolder]) throws {
        try db.run("DELETE FROM plan_folders WHERE plan_id=?", [.int(planID)])
        for f in folders {
            try db.run("INSERT OR REPLACE INTO plan_folders(plan_id, folder, note, existing, group_label) VALUES(?,?,?,?,?)",
                       [.int(planID), .text(f.folder), .text(f.note), .int(f.existing ? 1 : 0), .text(f.groupLabel)])
        }
    }
    public func planFolders(_ planID: Int64) throws -> [PlanFolder] {
        try db.query("SELECT * FROM plan_folders WHERE plan_id=? ORDER BY folder COLLATE NOCASE", [.int(planID)]).map {
            PlanFolder(folder: $0["folder"].string ?? "", note: $0["note"].string ?? "", existing: ($0["existing"].int ?? 0) != 0,
                       groupLabel: $0["group_label"].string ?? "")
        }
    }

    /// A free destination path in `folder` for a file called `name`, given what the plan already claims.
    func freeDestination(planID: Int64, folder: String, name: String, ignoringOp: Int64) throws -> String {
        let taken = Set(try db.query("SELECT dst FROM plan_ops WHERE plan_id=? AND id<>?", [.int(planID), .int(ignoringOp)])
            .compactMap { $0["dst"].string?.lowercased() })
        return Store.free(folder: folder, name: name) { taken.contains($0) }
    }
    private static func free(folder: String, name: String, taken: (String) -> Bool) -> String {
        let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var n = 1
        while true {
            let file = (n == 1 ? stem : "\(stem) \(n)") + (ext.isEmpty ? "" : "." + ext)
            let path = folder + "/" + file
            if !taken(path.lowercased()) && !FileManager.default.fileExists(atPath: path) { return path }
            n += 1
        }
    }

    /// Renames a destination folder of a proposed plan. If the folder stands for a group,
    /// the group takes the new name too, so plan and groups stay in step.
    public func renamePlanFolder(planID: Int64, folder: String, to raw: String) throws {
        let name = PathSafety.sanitizeComponent(raw)
        guard !name.isEmpty, !name.hasPrefix(".") else { return }
        let newFolder = (folder as NSString).deletingLastPathComponent + "/" + name
        guard newFolder != folder else { return }
        var renamedLabel: String?
        var renamedFrom = ""
        try db.transaction {
            // How many moves have each place, so a long plan is not read again for every file in it.
            var taken: [String: Int] = [:]
            for r in try db.query("SELECT dst FROM plan_ops WHERE plan_id=?", [.int(planID)]) { if let d = r["dst"].string { taken[d.lowercased(), default: 0] += 1 } }
            for r in try db.query("SELECT id, dst FROM plan_ops WHERE plan_id=? AND status='proposed'", [.int(planID)]) {
                // The files right in it, and those in the folders of its chapters.
                guard let dst = r["dst"].string, case let dir = (dst as NSString).deletingLastPathComponent, dir == folder || dir.hasPrefix(folder + "/") else { continue }
                taken[dst.lowercased(), default: 1] -= 1
                let fresh = Store.free(folder: newFolder + dir.dropFirst(folder.count), name: (dst as NSString).lastPathComponent) { (taken[$0] ?? 0) > 0 }
                taken[fresh.lowercased(), default: 0] += 1
                try db.run("UPDATE plan_ops SET dst=? WHERE id=?", [.text(fresh), r["id"]])
            }
            let old = try planFolders(planID).first { $0.folder == folder }
            try db.run("DELETE FROM plan_folders WHERE plan_id=? AND folder=?", [.int(planID), .text(folder)])
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: newFolder, isDirectory: &isDir) && isDir.boolValue
            var label = old?.groupLabel ?? ""
            if !label.isEmpty, let cid = try db.query("SELECT id FROM clusters WHERE label=?", [.text(label)]).first?["id"].int {
                try db.run("UPDATE clusters SET label=? WHERE id=?", [.text(name), .int(cid)])
                try db.run("UPDATE pins SET label=? WHERE label=?", [.text(name), .text(label)])
                renamedFrom = label
                label = name
                renamedLabel = name
            }
            try db.run("INSERT OR REPLACE INTO plan_folders(plan_id, folder, note, existing, group_label) VALUES(?,?,?,?,?)",
                       [.int(planID), .text(newFolder), .text(old?.note ?? ""), .int(exists ? 1 : 0), .text(label)])
            for inner in try planFolders(planID) where inner.folder.hasPrefix(folder + "/") {
                let path = newFolder + inner.folder.dropFirst(folder.count)
                try db.run("DELETE FROM plan_folders WHERE plan_id=? AND folder=?", [.int(planID), .text(inner.folder)])
                try db.run("INSERT OR REPLACE INTO plan_folders(plan_id, folder, note, existing, group_label) VALUES(?,?,?,?,?)",
                           [.int(planID), .text(path), .text(inner.note), .int(FileManager.default.fileExists(atPath: path) ? 1 : 0), .text(inner.groupLabel)])
            }
        }
        if let n = renamedLabel { carryLook(from: renamedFrom, to: n); rememberUserLabel(n) }
        // A folder that stands for a chapter: the chapter takes the name, or the next plan would bring the old one back.
        let chapter = chapterPlace(folder)
        for p in chapterPlaces() where p.folder == folder || p.folder.hasPrefix(folder + "/") {
            let home = p.home == folder || p.home.hasPrefix(folder + "/") ? newFolder + p.home.dropFirst(folder.count) : p.home
            rememberChapterPlace(newFolder + p.folder.dropFirst(folder.count), home: home, label: renamedLabel ?? p.label, path: p.path)
        }
        if let chapter, let last = chapter.path.last {
            var book = chapterBook(chapter.label)
            book.titles[ChapterBook.key(chapter.path)] = name == last ? nil : name
            saveChapterBook(book, for: chapter.label)
        }
    }

    /// Sends one proposed move to a different destination folder of the same plan. The file
    /// also joins that folder's group, and the choice is remembered like any manual move.
    public func retarget(opID: Int64, toFolder folder: String) throws { try retarget(opIDs: [opID], toFolder: folder) }

    // MARK: Learning from manual moves

    /// Byte-for-byte identical copies among files on disk: how many sets, how many extra copies,
    /// and the space the extra copies take.
    public func duplicates(rootID: Int64?) -> (sets: Int, extraCopies: Int, bytes: Int64) {
        var sql = "SELECT count(*) n, max(size) s FROM files WHERE missing=0 AND content_hash IS NOT NULL"
        var p: [DBValue] = []
        if let r = rootID { sql += " AND root_id=?"; p.append(.int(r)) }
        sql += " GROUP BY content_hash HAVING count(*) > 1"
        var sets = 0, extra = 0, bytes: Int64 = 0
        for r in (try? db.query(sql, p)) ?? [] {
            let n = Int(r["n"].int ?? 0)
            sets += 1; extra += n - 1; bytes += Int64(n - 1) * (r["s"].int ?? 0)
        }
        return (sets, extra, bytes)
    }

    /// Names mentioned in the most files (people, places, organisations), with their file counts.
    /// Names found in more than half of the files say nothing in particular and are left out.
    public func topNames(rootID: Int64?, limit: Int = 8) -> [(entity: Entity, files: Int)] {
        var scope = "f.missing=0 AND f.status='indexed'"
        var p: [DBValue] = []
        if let r = rootID { scope += " AND f.root_id=?"; p.append(.int(r)) }
        let total = Int((try? db.query("SELECT count(*) n FROM files f WHERE \(scope)", p).first?["n"].int) ?? 0)
        let rows = (try? db.query("""
            SELECT fe.entity_id id, count(*) n FROM file_entities fe JOIN files f ON f.id=fe.file_id
            WHERE \(scope) GROUP BY fe.entity_id HAVING n >= 2 ORDER BY n DESC LIMIT \(limit * 3)
            """, p)) ?? []
        var out: [(Entity, Int)] = []
        for r in rows {
            let n = Int(r["n"].int ?? 0)
            guard total < 6 || n * 2 <= total, let id = r["id"].int, let e = try? entity(id) else { continue }
            out.append((e, n))
            if out.count == limit { break }
        }
        return out.map { (entity: $0.0, files: $0.1) }
    }

    /// "fileID|group label" for every suggestion the user said no to.
    public func dismissedSuggestions() -> Set<String> {
        Set(((try? db.query("SELECT file_id, label FROM dismissed_suggestions")) ?? []).map { "\($0["file_id"].int ?? 0)|\($0["label"].string ?? "")" })
    }

    public func dismissSuggestion(fileID: Int64, label: String) throws {
        try db.run("INSERT OR IGNORE INTO dismissed_suggestions(file_id, label) VALUES(?,?)", [.int(fileID), .text(label)])
    }

    /// Files that resemble what the user has put into a group by hand. The files the user
    /// placed define what the group is about; anything close to them, and not already
    /// placed by the user, is offered. Nothing is moved without the user accepting.
    public func suggestions(limitPerGroup: Int = 5) throws -> [GroupSuggestion] {
        let pinned = try pins()
        guard !pinned.isEmpty else { return [] }
        let groups = try clusters().filter { g in !g.label.isEmpty && g.memberIDs.contains { pinned[$0] == g.label } }
        guard !groups.isEmpty else { return [] }
        let table = try groupingTable()
        let dismissed = Set(try db.query("SELECT file_id, label FROM dismissed_suggestions").map { "\($0["file_id"].int!)|\($0["label"].string ?? "")" })
        let bar = Float(setting("similarityThreshold").flatMap(Float.init) ?? 0.75) + 0.02
        var out: [GroupSuggestion] = []
        for g in groups {
            let examples = g.memberIDs.filter { pinned[$0] == g.label }.compactMap { table.row[$0] }.map(table.vector)
            guard !examples.isEmpty else { continue }
            let near = table.similarities(to: VectorMath.mean(examples))
            let members = Set(g.memberIDs)
            var found: [GroupSuggestion] = []
            for (i, s) in near.enumerated() where s >= bar {
                let id = table.ids[i]
                guard !members.contains(id), pinned[id] == nil, !dismissed.contains("\(id)|\(g.label)") else { continue }
                found.append(GroupSuggestion(fileID: id, clusterID: g.id, label: g.label, similarity: Double(s)))
            }
            out += found.sorted { ($0.similarity, $1.fileID) > ($1.similarity, $0.fileID) }.prefix(limitPerGroup)
        }
        return out
    }

    public func plan(_ id: Int64) throws -> Plan? {
        try db.query("SELECT * FROM plans WHERE id=?", [.int(id)]).first.map {
            Plan(id: $0["id"].int!, rootID: $0["root_id"].int ?? 0, createdAt: $0["created_at"].double ?? 0, status: $0["status"].string ?? "")
        }
    }
    public func latestProposedPlan(rootID: Int64) throws -> Plan? {
        try db.query("SELECT id FROM plans WHERE root_id=? AND status='proposed' ORDER BY id DESC LIMIT 1", [.int(rootID)])
            .first.flatMap { try plan($0["id"].int!) }
    }
    public func planOps(_ planID: Int64) throws -> [PlanOp] {
        try db.query("SELECT * FROM plan_ops WHERE plan_id=? ORDER BY dst COLLATE NOCASE", [.int(planID)]).map {
            PlanOp(id: $0["id"].int!, planID: planID, fileID: $0["file_id"].int ?? 0, src: $0["src"].string ?? "",
                   dst: $0["dst"].string ?? "", reason: $0["reason"].string ?? "", brief: $0["brief"].string ?? "", approved: ($0["approved"].int ?? 0) != 0,
                   status: $0["status"].string ?? "", note: $0["note"].string)
        }
    }
    public func setApproved(opID: Int64, _ on: Bool) throws {
        try db.run("UPDATE plan_ops SET approved=? WHERE id=?", [.int(on ? 1 : 0), .int(opID)])
    }
    /// Many at once, as one write.
    public func setApproved(opIDs: [Int64], _ on: Bool) throws {
        try db.transaction { for id in opIDs { try setApproved(opID: id, on) } }
    }
    public func setOpStatus(opID: Int64, status: String, note: String? = nil) throws {
        try db.run("UPDATE plan_ops SET status=?, note=? WHERE id=?", [.text(status), .opt(note), .int(opID)])
    }
    public func setPlanStatus(_ id: Int64, _ s: String) throws {
        try db.run("UPDATE plans SET status=? WHERE id=?", [.text(s), .int(id)])
    }

    // MARK: Transactions & journal

    public func beginTransaction(planID: Int64) throws -> Int64 {
        try db.run("INSERT INTO transactions(plan_id, created_at, state) VALUES(?,?, 'applying')", [.int(planID), .double(Store.now)])
    }
    public func setTransactionState(_ id: Int64, _ s: String) throws {
        try db.run("UPDATE transactions SET state=? WHERE id=?", [.text(s), .int(id)])
    }
    public func transactions() throws -> [FileTransaction] {
        try db.query("""
            SELECT t.*, (SELECT COUNT(*) FROM journal j WHERE j.tx_id=t.id AND j.op='move' AND j.state NOT IN ('pending','failed')) n,
                   (SELECT COUNT(*) FROM journal j WHERE j.tx_id=t.id AND j.op='trash' AND j.state IN ('done','undone')) tn
            FROM transactions t ORDER BY t.id DESC
            """).map {
            FileTransaction(id: $0["id"].int!, planID: $0["plan_id"].int ?? 0, createdAt: $0["created_at"].double ?? 0,
                            state: $0["state"].string ?? "", moveCount: Int($0["n"].int ?? 0), trashCount: Int($0["tn"].int ?? 0))
        }
    }
    public func transaction(_ id: Int64) throws -> FileTransaction? { try transactions().first { $0.id == id } }
    public func appendJournal(txID: Int64, seq: Int, op: String, fileID: Int64?, src: String, dst: String, mark: String? = nil) throws -> Int64 {
        try db.run("INSERT INTO journal(tx_id, seq, op, file_id, src, dst, state, ts, mark) VALUES(?,?,?,?,?,?, 'pending', ?, ?)",
                   [.int(txID), .int(Int64(seq)), .text(op), .opt(fileID), .text(src), .text(dst), .double(Store.now), .opt(mark)])
    }
    /// A file Sheaf moved to the Trash is kept, marked as missing, so it can come back with its groups.
    public func setTrashed(fileID: Int64, _ on: Bool) throws {
        try db.run("UPDATE files SET missing=?, missing_at=? WHERE id=?", [.int(on ? 1 : 0), on ? .double(Store.now) : .null, .int(fileID)])
        if on { try db.run("DELETE FROM relationships WHERE a=? OR b=?", [.int(fileID), .int(fileID)]) } else { try returnToPlace(fileID) }
    }

    /// Collections are about to be made again. Files that are gone are not in the new ones, so where they were is written down.
    /// `known` are the files the new ones were made from: one put back since then is not among them, and is returned here.
    @discardableResult
    func rememberPlacesOfMissing(known: Set<Int64>? = nil) throws -> [Int64] {
        let all = try db.query("""
            SELECT cm.file_id f, cm.cluster_id c, k.label l, x.missing m FROM cluster_members cm JOIN files x ON x.id=cm.file_id
            JOIN clusters k ON k.id=cm.cluster_id WHERE cm.tier<2
            """)
        var back: [Int64] = []
        for r in all {
            guard let f = r["f"].int, let c = r["c"].int else { continue }
            if (r["m"].int ?? 0) == 0 {
                guard let known, !known.contains(f) else { continue }
                back.append(f)
            }
            let with = try db.query("SELECT file_id f FROM cluster_members WHERE cluster_id=? AND file_id<>? LIMIT 200", [.int(c), .int(f)]).compactMap { $0["f"].int }
            try db.run("INSERT OR REPLACE INTO places_left(file_id, label, companions) VALUES(?,?,?)",
                       [.int(f), .text(r["l"].string ?? ""), .text(with.map(String.init).joined(separator: ","))])
        }
        return back
    }

    /// A file is back. When its collection was made again meanwhile, it goes into the one of the same name, or the one that now
    /// holds most of the files it was with, or its old one opened again when all of it was gone. No other file moves.
    func returnToPlace(_ id: Int64) throws {
        guard let was = try db.query("SELECT label, companions FROM places_left WHERE file_id=?", [.int(id)]).first else { return }
        try db.run("DELETE FROM places_left WHERE file_id=?", [.int(id)])
        guard try db.query("SELECT 1 one FROM cluster_members WHERE file_id=?", [.int(id)]).isEmpty else { return }
        let pin = try db.query("SELECT label FROM pins WHERE file_id=?", [.int(id)]).first?["label"].string
        if pin == "" { return }          // the person took it out of every collection
        let label = pin ?? was["label"].string ?? ""
        var place = label.isEmpty ? nil : try db.query("SELECT id FROM clusters WHERE label=? COLLATE NOCASE", [.text(label)]).first?["id"].int
        if place == nil {
            var count: [Int64: Int] = [:]
            for f in (was["companions"].string ?? "").split(separator: ",").compactMap({ Int64($0) }) {
                if let c = try db.query("SELECT cluster_id c FROM cluster_members WHERE file_id=? AND tier<2", [.int(f)]).first?["c"].int { count[c, default: 0] += 1 }
            }
            place = count.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
        }
        let to = try place ?? db.run("INSERT INTO clusters(label, description, rationale, created_at) VALUES(?,'','',?)", [.text(label), .double(Store.now)])
        try db.run("INSERT INTO cluster_members(cluster_id, file_id, score) VALUES(?,?,0)", [.int(to), .int(id)])
    }
    public func setJournalState(_ id: Int64, _ s: String) throws {
        try db.run("UPDATE journal SET state=?, ts=? WHERE id=?", [.text(s), .double(Store.now), .int(id)])
    }
    public func journal(txID: Int64) throws -> [JournalEntry] {
        try db.query("SELECT * FROM journal WHERE tx_id=? ORDER BY seq", [.int(txID)]).map {
            JournalEntry(id: $0["id"].int!, txID: txID, seq: Int($0["seq"].int ?? 0), op: $0["op"].string ?? "",
                         fileID: $0["file_id"].int, src: $0["src"].string ?? "", dst: $0["dst"].string ?? "",
                         state: $0["state"].string ?? "", mark: $0["mark"].string)
        }
    }
}
