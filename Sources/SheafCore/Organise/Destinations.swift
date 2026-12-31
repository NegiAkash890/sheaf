import Foundation

/// Where a file can be sent: the closest places first, and the ones that fit what is typed.
extension Store {
    /// The collections whose files are most like these, the most alike first. Files count for a collection only when they are not
    /// among the ones being moved.
    public func closestCollections(to files: [Int64], among books: [Cluster], limit: Int = 3) -> [Int64] {
        guard limit > 0, let table = try? groupingTable() else { return [] }
        let mine = files.prefix(60).compactMap { table.row[$0] }.map(table.vector)
        guard !mine.isEmpty else { return [] }
        let near = table.similarities(to: VectorMath.mean(mine)), moving = Set(files)
        let scored = books.compactMap { c -> (id: Int64, score: Float)? in
            let best = c.memberIDs.compactMap { moving.contains($0) ? nil : table.row[$0] }.map { near[$0] }.sorted(by: >).prefix(3)
            return best.isEmpty ? nil : (c.id, best.reduce(0, +) / Float(best.count))
        }
        return scored.sorted { ($0.score, $1.id) > ($1.score, $0.id) }.prefix(limit).map(\.id)
    }

    /// Where a proposed move went before it was sent somewhere else.
    public struct EarlierPlace: Sendable, Equatable { public let opID: Int64, dst: String, approved: Bool, inPlan: Bool }

    /// Sends several proposed moves to one folder of the plan, or to a new one. The files also join the collection that folder
    /// stands for, and are ticked: whoever sends a file somewhere wants it moved. Returns where they were going before.
    @discardableResult
    public func retarget(opIDs: [Int64], toFolder folder: String) throws -> [EarlierPlace] {
        var before: [EarlierPlace] = [], files: [Int64] = [], plan: Int64?, folders: [Int64: Set<String>] = [:]
        for id in opIDs {
            guard let r = try db.query("SELECT plan_id, file_id, dst, approved FROM plan_ops WHERE id=? AND status='proposed'", [.int(id)]).first,
                  let planID = r["plan_id"].int, let dst = r["dst"].string, (dst as NSString).deletingLastPathComponent != folder else { continue }
            let fresh = try freeDestination(planID: planID, folder: folder, name: (dst as NSString).lastPathComponent, ignoringOp: id)
            func placesOf(_ p: Int64) throws -> Set<String> {
                if let f = folders[p] { return f }
                let f = Set(try planFolders(p).map(\.folder)); folders[p] = f; return f
            }
            try db.run("UPDATE plan_ops SET dst=?, approved=1 WHERE id=?", [.text(fresh), .int(id)])
            before.append(EarlierPlace(opID: id, dst: dst, approved: (r["approved"].int ?? 0) != 0,
                                       inPlan: try placesOf(planID).contains((dst as NSString).deletingLastPathComponent)))
            if let f = r["file_id"].int { files.append(f) }
            plan = planID
        }
        guard let plan, !files.isEmpty else { return before }
        let chapter = chapterPlace(folder)
        if let label = try chapter?.label ?? planFolders(plan).first(where: { $0.folder == folder })?.groupLabel, !label.isEmpty,
           let cid = try db.query("SELECT id FROM clusters WHERE label=?", [.text(label)]).first?["id"].int {
            try move(fileIDs: files, toCluster: cid)
            var book = arrangedBook(label, files: try allMemberIDs(cluster: cid).compactMap { try self.file($0) })
            for f in files {
                if let chapter { book.placed[f] = chapter.path }
                else if !book.isEmpty { book.placed[f] = [] }           // right in the folder of the collection
            }
            saveChapterBook(book, for: label)
        }
        return before
    }

    /// Undoes `retarget`, and takes the collections back to `snapshot`. Refused when the plan was carried out since, or a folder the
    /// files came from has another name now: they would go to a folder nobody has any more.
    public func putBack(_ places: [EarlierPlace], snapshot: Int64? = nil) throws {
        var folders: [Int64: Set<String>] = [:], plans: [Int64: Int64] = [:]
        for p in places {
            guard let plan = try db.query("SELECT plan_id FROM plan_ops WHERE id=? AND status='proposed'", [.int(p.opID)]).first?["plan_id"].int else {
                throw OpRejected(reason: "The plan was carried out since then, so this can’t be undone here. History can put the files back.")
            }
            plans[p.opID] = plan
            if folders[plan] == nil { folders[plan] = Set(try planFolders(plan).map(\.folder)) }
            guard !p.inPlan || folders[plan]!.contains((p.dst as NSString).deletingLastPathComponent) else {
                throw OpRejected(reason: "Its folder has another name since then, so this can’t be undone. Move the file there instead.")
            }
        }
        if let snapshot { try restoreGroupSnapshot(snapshot) }
        for p in places {
            guard let plan = plans[p.opID] else { continue }
            let dst = p.dst as NSString
            let free = try freeDestination(planID: plan, folder: dst.deletingLastPathComponent, name: dst.lastPathComponent, ignoringOp: p.opID)
            try db.run("UPDATE plan_ops SET dst=?, approved=? WHERE id=?", [.text(free), .int(p.approved ? 1 : 0), .int(p.opID)])
        }
    }
}

public enum PlaceFinder {
    /// The names that fit what is typed, by their position: those that start with it, then those with a word that does,
    /// then those that only contain it. Every word typed has to fit. Nothing typed gives them all, in their own order.
    public static func matches(_ typed: String, in names: [String]) -> [Int] {
        func plain(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let words = plain(typed).split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first else { return Array(names.indices) }
        let ranked = names.enumerated().compactMap { i, n -> (rank: Int, i: Int)? in
            let name = plain(n)
            guard words.allSatisfy({ name.contains($0) }) else { return nil }
            if name.hasPrefix(first) { return (0, i) }
            return (name.split { !$0.isLetter && !$0.isNumber }.contains { $0.hasPrefix(first) } ? 1 : 2, i)
        }
        return ranked.sorted { ($0.rank, $0.i) < ($1.rank, $1.i) }.map(\.i)
    }
}
