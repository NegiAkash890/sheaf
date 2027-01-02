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
    /// Test hook: runs just before a failed change is undone.
    var beforeUndo: () -> Void = {}

    /// Moves one file to the Trash and returns where it went. Tests replace it so they never touch the real Trash.
    public var trashItem: (URL) throws -> URL = { url in
        #if canImport(Darwin)
        var out: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &out)
        return (out as URL?) ?? url
        #elseif os(Windows)
        return URL(fileURLWithPath: try WindowsRules.recycle(url.path))
        #else
        throw AIError("Sheaf cannot use the Recycle Bin yet, so the file stays where it is.")
        #endif
    }

    public init(store: Store) { self.store = store }

    /// Does something with files while no other copy of Sheaf does.
    private func alone<T>(_ work: () throws -> T) throws -> T {
        guard let lock = MoveLock(library: store.path, wait: 10) else { throw OpRejected(reason: "Another copy of Sheaf is moving files. Try again when it is done.") }
        defer { lock.release() }
        return try work()
    }

    /// Whether the folder a file is in really is inside one of the added folders. One replaced by a link leads somewhere else.
    private func reallyInside(_ path: String, _ roots: [String]) -> Bool {
        let real = URL(fileURLWithPath: path).deletingLastPathComponent().resolvingSymlinksInPath().path
        return roots.contains { r in
            let home = URL(fileURLWithPath: r).resolvingSymlinksInPath().path
            return real == home || FileOperator.isInside(real, home)
        }
    }
    /// Whether what is at a path is the file on record: the same size and date.
    private func isSame(_ id: Int64?, at path: String) -> Bool {
        guard let id, let rec = (try? store.file(id)) ?? nil else { return false }
        return isSame(rec, at: path)
    }
    private func isSame(_ rec: FileRecord, at path: String) -> Bool {
        guard let m = FileMark.at(path) else { return false }
        return m.size == rec.size && abs(m.changed - rec.mtime) < 1
    }
    /// Whether the file Sheaf moved is at a path, and not another one that has its name now. Changes made before 0.2.0 did not write
    /// down which file it was: for those anything there counts, as it did.
    private func isTheOne(_ e: JournalEntry, at path: String) -> Bool {
        guard let m = e.mark.flatMap(FileMark.init(text:)) else { return fm.fileExists(atPath: path) }
        return m.matches(at: path) > 0
    }
    /// "notes.txt" and "Notes.txt" are one place on most disks. Then the name is not taken: it is the file itself.
    private func onlyLetterCase(_ a: String, _ b: String) -> Bool {
        a != b && a.lowercased() == b.lowercased() && FileMark.at(a).map { $0.matches(at: b) == 2 } ?? false
    }
    /// Whether the file is back where it was, as written down then or, for older changes, as the library knows it.
    private func isBack(_ e: JournalEntry) -> Bool {
        guard let m = e.mark.flatMap(FileMark.init(text:)) else { return isSame(e.fileID, at: e.src) }
        return m.matches(at: e.src) > 0
    }
    /// Whether putting something at a path leaves it in the folders added to Sheaf. A folder that has been replaced by a link since
    /// leads somewhere else.
    private func staysInside(_ path: String) -> Bool {
        var there = URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL
        while there.path != "/", !fm.fileExists(atPath: there.path) {
            let up = there.deletingLastPathComponent().standardizedFileURL
            guard up.path.count < there.path.count else { return false }        // the drive itself is gone
            there = up
        }
        let real = there.resolvingSymlinksInPath().path
        let homes = ((try? store.roots()) ?? []).map(\.path).filter { FileOperator.isInside(path, $0) }
        // Its folder was taken out of Sheaf since: then no link at all may be on the way.
        guard !homes.isEmpty else { return real == there.path }
        return homes.contains { r in
            let home = URL(fileURLWithPath: r).resolvingSymlinksInPath().path
            // Or the added folder itself is gone, and is made again.
            return real == home || FileOperator.isInside(real, home) || (FileOperator.isInside(r, there.path) && !fm.fileExists(atPath: r))
        }
    }

    public struct TrashResult {
        public var txID: Int64 = 0
        public var trashed = 0
        public var problems: [String] = []
    }

    /// Moves files to the Trash: never a permanent delete. Only files inside a folder added to Sheaf,
    /// one at a time and each journaled, so the whole step can be undone from History, and the files
    /// can also be put back from the Trash in Finder. `seen` are the files as they were when the person said yes: one that is
    /// another file by now, or was changed since, stays.
    public func trash(fileIDs: [Int64], seen: [FileRecord] = []) throws -> TrashResult {
        try alone { try trashNow(fileIDs, Dictionary(seen.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })) }
    }
    private func trashNow(_ fileIDs: [Int64], _ seen: [Int64: FileRecord]) throws -> TrashResult {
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
            guard roots.contains(where: { FileOperator.isInside(f.path, $0) }), reallyInside(f.path, roots) else {
                r.problems.append("\(f.name) is outside the folders added to Sheaf, so it was left alone."); continue
            }
            guard isSame(f, at: f.path), seen[id].map({ $0.path == f.path && isSame($0, at: f.path) }) ?? true else {
                r.problems.append("\(f.name) has changed since Sheaf read it, so it was left alone. Look at it again first."); continue
            }
            seq += 1
            let j = try store.appendJournal(txID: tx, seq: seq, op: "trash", fileID: id, src: f.path, dst: "", mark: FileMark.at(f.path)?.text)
            let out: URL
            do { out = try trashItem(URL(fileURLWithPath: f.path)) } catch {
                try store.setJournalState(j, "failed")
                r.problems.append("\(f.name): \((error as? AIError)?.description ?? error.localizedDescription)")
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
        /// Something failed and everything was put back.
        public var rolledBack = false
        /// Something failed and not everything could be put back: what is still out of place, in words. Undo stays available.
        public var stuck: [String] = []
        public var error: String?
    }
    public struct RollbackResult {
        public var restored = 0
        public var problems: [String] = []
    }
    struct SimulatedCrash: Error {}

    /// Only an empty one: the system itself refuses to remove a folder with something in it.
    static func removeEmptyFolder(_ path: String) -> Bool {
        #if os(Windows)
        return WindowsRules.removeEmptyFolder(path)
        #else
        return rmdir(path) == 0
        #endif
    }

    /// The one place where a file changes its place. Never over another file.
    private func move(_ from: String, _ to: String) throws {
        #if os(Windows)
        try WindowsRules.move(from, to)
        #else
        try fm.moveItem(atPath: from, toPath: to)
        #endif
    }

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
        #if os(Windows)
        guard !WindowsRules.tooLong(dst), !WindowsRules.tooLong((dst as NSString).deletingLastPathComponent, folder: true) else { throw OpRejected(reason: "The new path would be too long for Windows") }
        guard !WindowsRules.isBusy(src) else { throw OpRejected(reason: "It is open in another program") }
        #endif
        guard reallyInside(src, known) else { throw OpRejected(reason: "Its folder is now a link to somewhere else") }
        let rel = String(dst.dropFirst(PathSafety.inside(rootStd).count)).components(separatedBy: "/")
        var here = rootStd
        for (i, c) in rel.enumerated() {
            here = PathSafety.inside(here) + c
            let last = i == rel.count - 1
            guard !c.isEmpty, c != ".", c != "..", !c.hasPrefix("."), c.utf8.count <= 255 else { throw OpRejected(reason: "Unsafe name “\(c)”") }
            // Names already on disk are kept as they are; only new ones have to follow Sheaf's own rules.
            let already = last ? PathSafety.keepsName(c, of: (src as NSString).lastPathComponent) : fm.fileExists(atPath: here)
            guard already || PathSafety.sanitizeComponent(c) == c else { throw OpRejected(reason: "Unsafe name “\(c)”") }
            if !last, ScanPolicy.isPackage(URL(fileURLWithPath: here)) {
                throw OpRejected(reason: "“\(c)” is an app or a library, not a folder for files")
            }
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
        #if os(Windows)
        let volume = { (p: String) in WindowsRules.disk(p).map { $0 as NSString } }
        #else
        let volume = { (p: String) in (try? URL(fileURLWithPath: p).resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject }
        #endif
        var existing = URL(fileURLWithPath: dst).deletingLastPathComponent()
        while !fm.fileExists(atPath: existing.path) { existing = existing.deletingLastPathComponent() }
        if let a = volume(src), let b = volume(existing.path), !a.isEqual(b) {
            throw OpRejected(reason: "The file is on a different disk from the destination")
        }
        guard !fm.fileExists(atPath: dst) || onlyLetterCase(src, dst), !claimed.contains(dst.lowercased()) else {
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

    public func apply(planID: Int64) throws -> ApplyResult { try alone { try applyNow(planID) } }
    private func applyNow(_ planID: Int64) throws -> ApplyResult {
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
                let j = try store.appendJournal(txID: tx, seq: seq, op: "move", fileID: op.fileID, src: op.src, dst: op.dst, mark: FileMark.at(op.src)?.text)
                try move(op.src, op.dst)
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
            result.error = "\(error)"
            result.moved = 0
            // Whatever goes wrong from here on, the change stays open: History can undo it, now or at the next launch.
            try? store.setTransactionState(tx, "interrupted")
            beforeUndo()
            var problems: [String] = []
            do { problems = try rollbackEntries(txID: tx).problems } catch { problems = ["\(error)"] }
            let left = Set(((try? store.journal(txID: tx)) ?? []).filter { $0.op == "move" && $0.state == "done" }.compactMap(\.fileID))
            // Moves that were put back are proposed again, so the same plan can be tried once more.
            for op in (try? store.planOps(planID)) ?? [] where op.status == "applied" && !left.contains(op.fileID) {
                try? store.setOpStatus(opID: op.id, status: "proposed")
            }
            if problems.isEmpty && left.isEmpty {
                try store.setTransactionState(tx, "failed_rolled_back")
                result.rolledBack = true
            } else {
                result.moved = left.count
                result.stuck = problems.isEmpty ? ["\(left.count) moved files could not be put back."] : problems
            }
            return result
        }
        try store.setTransactionState(tx, "applied")
        try store.setPlanStatus(planID, "applied")
        return result
    }

    /// A step that was started but never marked as finished: the disk says whether it happened. When the disk does not say, the step
    /// stays open, and Undo tells the person instead of counting it as undone.
    private func settlePending(txID: Int64) throws {
        for e in try store.journal(txID: txID) where e.state == "pending" {
            let mark = e.mark.flatMap(FileMark.init(text:))
            func sure(_ path: String) -> Int { mark?.matches(at: path) ?? (fm.fileExists(atPath: path) ? 1 : 0) }
            switch e.op {
            case "move":
                let there = sure(e.dst), here = sure(e.src)
                if there > here {
                    try store.setJournalState(e.id, "done")
                    if let f = e.fileID, try store.fileID(at: e.src) == f { try store.updatePath(fileID: f, newPath: e.dst) }
                } else if here > there { try store.setJournalState(e.id, "failed") }      // it never moved
            case "mkdir":
                try store.setJournalState(e.id, fm.fileExists(atPath: e.dst) ? "done" : "failed")
            case "trash":
                if sure(e.src) > 0 { try store.setJournalState(e.id, "failed"); continue }
                // It went to the Trash, but where in it was never written down. Look for it there.
                guard let f = e.fileID, let rec = try store.file(f), rec.path == e.src else { continue }
                if let at = inTrash(rec, mark) {
                    try store.db.run("UPDATE journal SET dst=? WHERE id=?", [.text(at), .int(e.id)])
                    try store.setJournalState(e.id, "done")
                }
                try store.setTrashed(fileID: f, true)
            default: break
            }
        }
    }

    /// The Trash to look in. Tests point it elsewhere; otherwise it is the one of the disk the file was on.
    public var trashFolder: URL?

    /// Where a file is in the Trash. The very file when it was written down which one it was; for older changes the only one there with
    /// its name, kind, size and date.
    private func inTrash(_ f: FileRecord, _ mark: FileMark?) -> String? {
        let disk = URL(fileURLWithPath: f.path).deletingLastPathComponent()
        #if os(Windows)
        let bin = WindowsRules.bin(for: disk.path).map { URL(fileURLWithPath: $0) }
        #else
        let bin = try? fm.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: disk, create: false)
        #endif
        guard let folder = (trashFolder ?? bin)?.path,
              let names = try? fm.contentsOfDirectory(atPath: folder) else { return nil }
        let all = names.map { folder + "/" + $0 }
        if let mark { return all.first { mark.matches(at: $0) == 2 } }
        let stem = (f.name as NSString).deletingPathExtension
        let same = all.filter { p in (p as NSString).pathExtension.lowercased() == f.ext && (p as NSString).lastPathComponent.hasPrefix(stem) && isSame(f, at: p) }
        return same.count == 1 ? same[0] : nil
    }

    /// Moves a file back to where it was: only the one that was moved, only to a free place, and only inside the added folders.
    /// Nil when it is back, or else why it stays, in words.
    private func bringBack(_ e: JournalEntry) -> String? {
        let name = (e.src as NSString).lastPathComponent
        guard !e.dst.isEmpty, isTheOne(e, at: e.dst), !fm.fileExists(atPath: e.src) || onlyLetterCase(e.src, e.dst) else {
            return e.op == "trash" ? "Could not put back \(name): it is no longer in the Trash, or something else now has its name."
                : "Could not restore \(name): it was moved or replaced after Sheaf organised it."
        }
        guard staysInside(e.src) else { return "Could not put back \(name): its old folder now leads somewhere else." }
        do {
            let parent = (e.src as NSString).deletingLastPathComponent
            if !fm.fileExists(atPath: parent) { try fm.createDirectory(atPath: parent, withIntermediateDirectories: true) }
            try move(e.dst, e.src)
            #if os(Windows)
            if e.op == "trash" { WindowsRules.forgetInBin(e.dst) }
            #endif
            return nil
        } catch { return "Could not put back \(name): \((error as? AIError)?.description ?? error.localizedDescription)" }
    }
    /// Writes down that a file is back. The library's record is the one that stands for its path, whatever number it has by now.
    private func noteBack(_ e: JournalEntry) throws {
        try store.db.transaction {
            try store.setJournalState(e.id, "undone")
            if e.op == "trash" { if let f = try store.fileID(at: e.src) { try store.setTrashed(fileID: f, false) } }
            else if let f = try store.fileID(at: e.dst) { try store.updatePath(fileID: f, newPath: e.src) }
        }
    }

    private func rollbackEntries(txID: Int64) throws -> RollbackResult {
        try settlePending(txID: txID)
        var res = RollbackResult()
        for e in try store.journal(txID: txID).reversed() where e.state == "done" {
            switch e.op {
            case "move", "trash":
                // It went back already, and Sheaf was stopped before it could write that down.
                let already = !fm.fileExists(atPath: e.dst) && isBack(e)
                // One file that will not move must not keep the others from being put back.
                if !already, let why = bringBack(e) { res.problems.append(why); continue }
                try noteBack(e)
                res.restored += 1
            case "mkdir":
                // Only Finder's own note about an empty folder may be in the way, and only when it is a file.
                let note = e.dst + "/.DS_Store"
                if (try? fm.contentsOfDirectory(atPath: e.dst)) == [".DS_Store"], FileMark.at(note) != nil { try? fm.removeItem(atPath: note) }
                if FileOperator.removeEmptyFolder(e.dst) { try store.setJournalState(e.id, "undone") }
            default: break
            }
        }
        // What nobody can tell is not undone.
        for e in try store.journal(txID: txID) where e.state == "pending" && ["move", "trash"].contains(e.op) {
            res.problems.append("\((e.src as NSString).lastPathComponent) was being moved when Sheaf was stopped, and it is not clear where it is. Look in "
                + "“\(((e.src as NSString).deletingLastPathComponent as NSString).lastPathComponent)” and in \(e.op == "trash" ? "the Trash" : "“\(((e.dst as NSString).deletingLastPathComponent as NSString).lastPathComponent)”").")
        }
        return res
    }

    /// Whether one logged move can still be undone: the file is still where Sheaf put it
    /// (for the Trash: still in the Trash) and nothing else has taken its old place.
    public func canPutBack(_ e: JournalEntry) -> Bool {
        e.state == "done" && ["move", "trash"].contains(e.op) && !e.dst.isEmpty && isTheOne(e, at: e.dst) && (!fm.fileExists(atPath: e.src) || onlyLetterCase(e.src, e.dst)) && staysInside(e.src)
    }

    /// Puts one file back. Returns false (and changes nothing) when it can no longer be put back,
    /// for example after the Trash was emptied. When it was the last one, the whole change counts as undone.
    @discardableResult
    public func putBack(txID: Int64, entryID: Int64) throws -> Bool { try alone { try putBackNow(txID, entryID) } }
    private func putBackNow(_ txID: Int64, _ entryID: Int64) throws -> Bool {
        guard let e = try store.journal(txID: txID).first(where: { $0.id == entryID }), canPutBack(e) else { return false }
        if let why = bringBack(e) { throw OpRejected(reason: why) }
        try noteBack(e)
        let left = try store.journal(txID: txID).contains { ["move", "trash"].contains($0.op) && $0.state == "done" }
        if !left, let tx = try store.transaction(txID), ["applied", "interrupted", "rolled_back_partial"].contains(tx.state) { _ = try rollbackNow(txID) }
        return true
    }

    /// Undoes a transaction: every file goes back to its original path and folders
    /// Sheaf created are removed if they are empty.
    public func rollback(txID: Int64) throws -> RollbackResult { try alone { try rollbackNow(txID) } }
    private func rollbackNow(_ txID: Int64) throws -> RollbackResult {
        // One that was undone only in part can be tried again: the drive may be back, or the folder open to Sheaf once more. And one
        // that says it is still being made was cut short: whoever makes one holds the lock.
        guard let tx = try store.transaction(txID), ["applied", "interrupted", "rolled_back_partial", "applying"].contains(tx.state) else {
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
        // Another copy of Sheaf is at it right now, so nothing was cut short.
        guard let lock = MoveLock(library: store.path, wait: 0) else { return [] }
        defer { lock.release() }
        var found: [Int64] = []
        for tx in try store.transactions() where tx.state == "applying" {
            try settlePending(txID: tx.id)
            try store.setTransactionState(tx.id, "interrupted")
            found.append(tx.id)
        }
        return found
    }
}
