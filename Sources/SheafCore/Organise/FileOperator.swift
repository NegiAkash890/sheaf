import Foundation

public struct OpRejected: Error, CustomStringConvertible {
    public let reason: String
    public var description: String { reason }
}

/// The only component that changes the filesystem. It has no AI dependency: it
/// executes moves from an approved plan, each one validated and journaled so the
/// whole transaction can be undone, even after a crash.
public final class FileOperator: @unchecked Sendable {
    let store: Store
    let fm = FileManager.default
    /// Test hooks that simulate an I/O failure or a crash after N successful moves.
    public var failAfterMoves: Int?
    public var crashAfterMoves: Int?

    /// Moves one file to the Trash and returns where it went. Tests replace it so they never touch the real Trash.
    public var trashItem: (URL) throws -> URL = { url in
        var out: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &out)
        return (out as URL?) ?? url
    }

    public init(store: Store) { self.store = store }

    public struct TrashResult {
        public var txID: Int64 = 0
        public var trashed = 0
        public var problems: [String] = []
    }

    /// Moves files to the Trash: never a permanent delete. Only files inside a folder added to Sheaf,
    /// one at a time and each journaled, so the whole step can be undone from History, and the files
    /// can also be put back from the Trash in Finder.
    public func trash(fileIDs: [Int64]) throws -> TrashResult {
        let roots = try store.roots().map(\.path)
        let tx = try store.beginTransaction(planID: 0)
        var r = TrashResult(txID: tx)
        var seq = 0
        for id in fileIDs {
            guard let f = try store.file(id), !f.missing else { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: f.path, isDirectory: &isDir), !isDir.boolValue else {
                r.problems.append("\(f.name) is no longer there."); continue
            }
            guard roots.contains(where: { FileOperator.isInside(f.path, $0) }) else {
                r.problems.append("\(f.name) is outside the folders added to Sheaf, so it was left alone."); continue
            }
            seq += 1
            let j = try store.appendJournal(txID: tx, seq: seq, op: "trash", fileID: id, src: f.path, dst: "")
            let out: URL
            do { out = try trashItem(URL(fileURLWithPath: f.path)) } catch {
                try store.setJournalState(j, "failed")
                r.problems.append("\(f.name): \(error.localizedDescription)")
                continue
            }
            try store.db.transaction {
                try store.db.run("UPDATE journal SET dst=? WHERE id=?", [.text(out.path), .int(j)])
                try store.setJournalState(j, "done")
                try store.setTrashed(fileID: id, true)
            }
            r.trashed += 1
        }
        try store.setTransactionState(tx, r.trashed > 0 ? "applied" : "failed_rolled_back")
        return r
    }

    public struct ApplyResult {
        public var txID: Int64
        public var moved = 0
        public var skipped: [(op: PlanOp, reason: String)] = []
        public var rolledBack = false
        public var error: String?
    }
    public struct RollbackResult {
        public var restored = 0
        public var problems: [String] = []
    }
    struct SimulatedCrash: Error {}

    static func isInside(_ path: String, _ root: String) -> Bool { path.hasPrefix(root.hasSuffix("/") ? root : root + "/") }

    /// Every rule a move must pass before it is allowed to run.
    public func validate(op: PlanOp, root: String, claimed: Set<String>) throws {
        let rootStd = URL(fileURLWithPath: root).standardizedFileURL.path
        let src = URL(fileURLWithPath: op.src).standardizedFileURL.path
        let dst = URL(fileURLWithPath: op.dst).standardizedFileURL.path
        guard src == op.src, dst == op.dst else { throw OpRejected(reason: "Path is not in canonical form") }
        // The destination must be inside the plan's folder. The source may come from any
        // folder the user has added to Sheaf, never from anywhere else.
        let known = try store.roots().map { URL(fileURLWithPath: $0.path).standardizedFileURL.path }
        guard known.contains(where: { FileOperator.isInside(src, $0) }), FileOperator.isInside(dst, rootStd) else {
            throw OpRejected(reason: "Move would leave the folders you added to Sheaf")
        }
        let rel = String(dst.dropFirst(rootStd.count + 1)).components(separatedBy: "/")
        for c in rel {
            guard !c.isEmpty, c != ".", c != "..", !c.hasPrefix("."), c.utf8.count <= 255,
                  PathSafety.sanitizeComponent(c) == c else { throw OpRejected(reason: "Unsafe name “\(c)”") }
        }
        guard let rec = try store.file(op.fileID), rec.path == src else { throw OpRejected(reason: "File record no longer matches") }
        guard let attrs = try? fm.attributesOfItem(atPath: src), attrs[.type] as? FileAttributeType == .typeRegular else {
            throw OpRejected(reason: "Source is missing or is not a regular file")
        }
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? -1
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        guard size == rec.size, abs(mtime - rec.mtime) < 1 else { throw OpRejected(reason: "File changed since it was analysed") }
        // Moving between disks is a copy followed by a delete, which cannot be undone as
        // one safe step, so it is refused.
        let volume = { (p: String) in (try? URL(fileURLWithPath: p).resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject }
        var existing = URL(fileURLWithPath: dst).deletingLastPathComponent()
        while !fm.fileExists(atPath: existing.path) { existing = existing.deletingLastPathComponent() }
        if let a = volume(src), let b = volume(existing.path), !a.isEqual(b) {
            throw OpRejected(reason: "The file is on a different disk from the destination")
        }
        guard !fm.fileExists(atPath: dst), !claimed.contains(dst.lowercased()) else {
            throw OpRejected(reason: "Something already exists at the destination")
        }
        // The deepest existing ancestor of the destination must really be inside the root
        // (guards against a symlinked folder that points elsewhere).
        var anc = URL(fileURLWithPath: dst).deletingLastPathComponent()
        while !fm.fileExists(atPath: anc.path) { anc = anc.deletingLastPathComponent() }
        let realAnc = anc.resolvingSymlinksInPath().path
        let realRoot = URL(fileURLWithPath: rootStd).resolvingSymlinksInPath().path
        guard realAnc == realRoot || FileOperator.isInside(realAnc, realRoot) else {
            throw OpRejected(reason: "Destination resolves outside the selected folder")
        }
    }

    public func apply(planID: Int64) throws -> ApplyResult {
        guard let plan = try store.plan(planID), plan.status == "proposed", let root = try store.root(plan.rootID) else {
            throw OpRejected(reason: "Plan is not available to apply")
        }
        let tx = try store.beginTransaction(planID: planID)
        var result = ApplyResult(txID: tx)
        var seq = 0
        var claimed = Set<String>()
        do {
            for op in try store.planOps(planID) where op.approved && op.status == "proposed" {
                do { try validate(op: op, root: root.path, claimed: claimed) } catch let e as OpRejected {
                    try store.setOpStatus(opID: op.id, status: "skipped", note: e.reason)
                    result.skipped.append((op, e.reason))
                    continue
                }
                // Create missing folders one level at a time so each can be journaled and undone.
                var missing: [String] = []
                var dir = URL(fileURLWithPath: op.dst).deletingLastPathComponent()
                while !fm.fileExists(atPath: dir.path) { missing.append(dir.path); dir = dir.deletingLastPathComponent() }
                for d in missing.reversed() {
                    seq += 1
                    let j = try store.appendJournal(txID: tx, seq: seq, op: "mkdir", fileID: nil, src: "", dst: d)
                    try fm.createDirectory(atPath: d, withIntermediateDirectories: false)
                    try store.setJournalState(j, "done")
                }
                if let n = failAfterMoves, result.moved >= n { throw OpRejected(reason: "Simulated I/O failure") }
                if let n = crashAfterMoves, result.moved >= n { throw SimulatedCrash() }
                seq += 1
                let j = try store.appendJournal(txID: tx, seq: seq, op: "move", fileID: op.fileID, src: op.src, dst: op.dst)
                try fm.moveItem(atPath: op.src, toPath: op.dst)
                try store.db.transaction {
                    try store.setJournalState(j, "done")
                    try store.updatePath(fileID: op.fileID, newPath: op.dst)
                    try store.setOpStatus(opID: op.id, status: "applied")
                }
                claimed.insert(op.dst.lowercased())
                result.moved += 1
            }
        } catch is SimulatedCrash {
            return result                      // leaves the transaction in state "applying"
        } catch {
            // Any unexpected failure: undo everything this transaction did.
            _ = try? rollbackEntries(txID: tx)
            try store.setTransactionState(tx, "failed_rolled_back")
            result.rolledBack = true
            result.error = "\(error)"
            result.moved = 0
            return result
        }
        try store.setTransactionState(tx, "applied")
        try store.setPlanStatus(planID, "applied")
        return result
    }

    private func rollbackEntries(txID: Int64) throws -> RollbackResult {
        var res = RollbackResult()
        for e in try store.journal(txID: txID).reversed() where e.state == "done" {
            switch e.op {
            case "move":
                if fm.fileExists(atPath: e.dst) && !fm.fileExists(atPath: e.src) {
                    let parent = (e.src as NSString).deletingLastPathComponent
                    if !fm.fileExists(atPath: parent) { try fm.createDirectory(atPath: parent, withIntermediateDirectories: true) }
                    try fm.moveItem(atPath: e.dst, toPath: e.src)
                    try store.db.transaction {
                        try store.setJournalState(e.id, "undone")
                        if let f = e.fileID { try store.updatePath(fileID: f, newPath: e.src, remember: false) }
                    }
                    res.restored += 1
                } else {
                    res.problems.append("Could not restore \((e.src as NSString).lastPathComponent): it was moved or replaced after Sheaf organised it.")
                }
            case "trash":
                if !e.dst.isEmpty, fm.fileExists(atPath: e.dst), !fm.fileExists(atPath: e.src) {
                    let parent = (e.src as NSString).deletingLastPathComponent
                    if !fm.fileExists(atPath: parent) { try fm.createDirectory(atPath: parent, withIntermediateDirectories: true) }
                    try fm.moveItem(atPath: e.dst, toPath: e.src)
                    try store.db.transaction {
                        try store.setJournalState(e.id, "undone")
                        if let f = e.fileID { try store.setTrashed(fileID: f, false) }
                    }
                    res.restored += 1
                } else {
                    res.problems.append("Could not put back \((e.src as NSString).lastPathComponent): it is no longer in the Trash, or something else now has its name.")
                }
            case "mkdir":
                let contents = ((try? fm.contentsOfDirectory(atPath: e.dst)) ?? ["?"]).filter { $0 != ".DS_Store" }
                if contents.isEmpty {
                    try? fm.removeItem(atPath: e.dst + "/.DS_Store")
                    if rmdir(e.dst) == 0 { try store.setJournalState(e.id, "undone") }
                }
            default: break
            }
        }
        return res
    }

    /// Whether one logged move can still be undone: the file is still where Sheaf put it
    /// (for the Trash: still in the Trash) and nothing else has taken its old place.
    public func canPutBack(_ e: JournalEntry) -> Bool {
        e.state == "done" && ["move", "trash"].contains(e.op) && !e.dst.isEmpty && fm.fileExists(atPath: e.dst) && !fm.fileExists(atPath: e.src)
    }

    /// Puts one file back. Returns false (and changes nothing) when it can no longer be put back,
    /// for example after the Trash was emptied. When it was the last one, the whole change counts as undone.
    @discardableResult
    public func putBack(txID: Int64, entryID: Int64) throws -> Bool {
        guard let e = try store.journal(txID: txID).first(where: { $0.id == entryID }), canPutBack(e) else { return false }
        let parent = (e.src as NSString).deletingLastPathComponent
        if !fm.fileExists(atPath: parent) { try fm.createDirectory(atPath: parent, withIntermediateDirectories: true) }
        try fm.moveItem(atPath: e.dst, toPath: e.src)
        try store.db.transaction {
            try store.setJournalState(e.id, "undone")
            if let f = e.fileID { if e.op == "trash" { try store.setTrashed(fileID: f, false) } else { try store.updatePath(fileID: f, newPath: e.src, remember: false) } }
        }
        let left = try store.journal(txID: txID).contains { ["move", "trash"].contains($0.op) && $0.state == "done" }
        if !left, let tx = try store.transaction(txID), ["applied", "interrupted"].contains(tx.state) { _ = try rollback(txID: txID) }
        return true
    }

    /// Undoes a transaction: every file goes back to its original path and folders
    /// Sheaf created are removed if they are empty.
    public func rollback(txID: Int64) throws -> RollbackResult {
        guard let tx = try store.transaction(txID), ["applied", "interrupted"].contains(tx.state) else {
            throw OpRejected(reason: "This change cannot be undone (already undone or still running)")
        }
        let res = try rollbackEntries(txID: txID)
        try store.setTransactionState(txID, res.problems.isEmpty ? "rolled_back" : "rolled_back_partial")
        for op in try store.planOps(tx.planID) where op.status == "applied" { try store.setOpStatus(opID: op.id, status: "rolled_back") }
        try store.setPlanStatus(tx.planID, "rolled_back")
        return res
    }

    /// Call at launch. A transaction still marked "applying" means the app stopped
    /// mid-way. The journal is reconciled with what is actually on disk and the
    /// transaction becomes "interrupted", which can then be undone like any other.
    public func recoverInterrupted() throws -> [Int64] {
        var found: [Int64] = []
        for tx in try store.transactions() where tx.state == "applying" {
            for e in try store.journal(txID: tx.id) where e.state == "pending" {
                if e.op == "move", fm.fileExists(atPath: e.dst), !fm.fileExists(atPath: e.src) {
                    try store.setJournalState(e.id, "done")
                    if let f = e.fileID { try store.updatePath(fileID: f, newPath: e.dst) }
                } else if e.op == "mkdir", fm.fileExists(atPath: e.dst) {
                    try store.setJournalState(e.id, "done")
                }
            }
            try store.setTransactionState(tx.id, "interrupted")
            found.append(tx.id)
        }
        return found
    }
}
