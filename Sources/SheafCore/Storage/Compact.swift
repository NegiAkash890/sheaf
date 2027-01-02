import Foundation

/// Making a library written by an earlier version take less room on the disk. Nothing in it changes but its size.
extension Store {
    /// Saves the vectors an earlier version wrote, four bytes a number, with one byte a number. A few hundred at a time, with a breath
    /// in between, so nothing waits for it. Returns how many were made smaller.
    @discardableResult
    public func packOldVectors(isCancelled: () -> Bool = { false }) -> Int {
        guard setting("vectorsPacked") != "1" else { forgetOldCopy(); return 0 }
        var made = 0
        let old = (try? db.query("SELECT 1 AS x FROM chunks WHERE length(vector)>=64 AND length(vector)%4=0 LIMIT 1").isEmpty) == false
        if old { keepCopy() }
        for (table, id) in [("chunks", "id"), ("files", "id"), ("cluster_vectors", "file_id"), ("picture_vectors", "file_id")] {
            var last: Int64 = 0
            while true {
                if isCancelled() { return made }
                var part: [(Int64, Data)] = []
                // Packed ones are two bytes longer than a multiple of four, so they are never met twice.
                try? db.each("SELECT \(id), vector FROM \(table) WHERE \(id)>? AND length(vector)>=64 AND length(vector)%4=0 ORDER BY \(id) LIMIT 300", [.int(last)]) { r in
                    let b = r.bytes(1)
                    var v = [Float](repeating: 0, count: VectorMath.dimension(b))
                    v.withUnsafeMutableBufferPointer { VectorMath.unpack(b, into: $0.baseAddress!) }
                    part.append((r.int(0), VectorMath.pack(v)))
                }
                guard let end = part.last?.0 else { break }
                last = end
                do {
                    // A file that was read again in between has its new vector already, and a packed one, so it is left alone.
                    try db.transaction { for (i, d) in part { try db.run("UPDATE \(table) SET vector=? WHERE \(id)=? AND length(vector)%4=0", [.blob(d), .int(i)]) } }
                } catch { return made }
                made += part.count
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
        setSetting("vectorsPacked", "1")
        // Smaller rows leave their pages half empty, which SQLite does not count as spare. The file has to be written anew once.
        if made > 0 { setSetting("roomToGive", "1") }
        return made
    }

    /// Where the library lies on the disk. Empty for one that is only in memory.
    private var place: String { (try? db.query("PRAGMA database_list").first { $0["name"].string == "main" }?["file"].string) ?? "" }
    /// A library as an earlier version left it, for whoever wants to go back to that version. 0.1.9 cannot read packed vectors.
    static let copyEnding = ".before-packing"
    /// Leaves such a copy beside the library, when the disk has room to spare for it.
    func keepCopy() {
        let place = place
        guard !place.isEmpty, !FileManager.default.fileExists(atPath: place + Store.copyEnding) else { return }
        let size = ((try? FileManager.default.attributesOfItem(atPath: place))?[.size] as? NSNumber)?.int64Value ?? 0
        #if canImport(Darwin)
        let free = (try? URL(fileURLWithPath: place).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
        #else
        let free = ((try? FileManager.default.attributesOfFileSystem(forPath: (place as NSString).deletingLastPathComponent))?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
        #endif
        guard free > size * 5 + (1 << 30) else { return }
        do { try db.run("VACUUM INTO ?", [.text(place + Store.copyEnding)]) } catch { try? FileManager.default.removeItem(atPath: place + Store.copyEnding) }
    }
    /// After a month nobody goes back any more.
    func forgetOldCopy(now: Date = Date()) {
        let copy = place + Store.copyEnding
        guard copy != Store.copyEnding, let made = (try? FileManager.default.attributesOfItem(atPath: copy))?[.creationDate] as? Date, now.timeIntervalSince(made) > 30 * 86_400 else { return }
        try? FileManager.default.removeItem(atPath: copy)
    }

    /// Whether the library file is damaged, looked at when the last look was more than `days` ago.
    public func isDamaged(every days: Double, now: Double = Date().timeIntervalSince1970) -> Bool {
        guard now - (setting("lookedOver").flatMap(Double.init) ?? 0) > days * 86_400 else { return false }
        guard let r = try? db.query("PRAGMA quick_check(1)").first else { return false }        // busy, or no room: another time
        setSetting("lookedOver", String(now))
        return r["quick_check"].string != "ok"
    }

    /// Bytes in the library file that hold nothing any more.
    public var spareBytes: Int64 {
        let free = (try? db.query("PRAGMA freelist_count").first?["freelist_count"].int ?? 0) ?? 0
        let page = (try? db.query("PRAGMA page_size").first?["page_size"].int ?? 4096) ?? 4096
        return free * page
    }

    /// Gives the spare room in the library file back to the disk, when there is enough of it to be worth the second it takes.
    /// Writing waits meanwhile, so this is for when nobody is looking.
    @discardableResult
    public func giveBackSpace(atLeast least: Int64 = 8 << 20) -> Bool {
        guard setting("roomToGive") == "1" || spareBytes >= least else { return false }
        // The new file is put together on the disk, not in memory, which it could fill.
        try? db.exec("PRAGMA temp_store=FILE")
        defer { try? db.exec("PRAGMA temp_store=MEMORY") }
        do {
            try db.exec("VACUUM")
            try db.exec("PRAGMA wal_checkpoint(TRUNCATE)")
            forgetSetting("roomToGive")
            return true
        } catch { return false }
    }
}
