import Foundation

/// A move whose name was changed ("invoice 2.pdf") because the name it wanted was already taken.
/// The plan builder adds the number so nothing is ever overwritten; this explains it before you approve.
public struct PlanClash: Hashable {
    public var opID: Int64
    /// The name the file would have kept, e.g. "invoice.pdf".
    public var wanted: String
    /// What holds that name: another file in this plan, or a file already in the folder.
    public var takenBy: Taker
    /// True when both files have identical contents, so keeping one copy loses nothing.
    public var identical: Bool

    public enum Taker: Hashable {
        case plan(String)        // the other file's current path
        case folder(String)      // a file already at the destination (its path)
    }

    public var explanation: String {
        let what: String
        switch takenBy {
        case .plan(let p): what = "Another file in this plan, \((p as NSString).lastPathComponent), also wants the name \u{201C}\(wanted)\u{201D} here."
        case .folder:      what = "A file called \u{201C}\(wanted)\u{201D} is already in this folder."
        }
        let same = identical ? " The two files are exact copies, so you can untick this one and keep a single copy." : ""
        return what + " To avoid overwriting it, this one is numbered." + same
    }
}

public enum PlanClashes {
    /// Finds the proposed moves that were numbered to avoid a name already in use.
    /// - hashes: content hashes by file id, for the exact-copy check.
    /// - hashAtPath: content hash of a known file at a path (lower-cased), for files already in the folder.
    /// - exists: whether a path exists on disk.
    public static func find(ops: [PlanOp], hashes: [Int64: String], hashAtPath: (String) -> String?,
                            exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [Int64: PlanClash] {
        var byDst: [String: PlanOp] = [:]
        for o in ops { byDst[o.dst.lowercased()] = o }
        var out: [Int64: PlanClash] = [:]
        for o in ops {
            let dstName = (o.dst as NSString).lastPathComponent
            if dstName == (o.src as NSString).lastPathComponent { continue }          // not renamed at all
            let ext = (dstName as NSString).pathExtension
            let stem = (dstName as NSString).deletingPathExtension
            // "invoice 2" -> "invoice": the plan builder adds a space and a number, 2 or more.
            guard let sp = stem.lastIndex(of: " "), let n = Int(stem[stem.index(after: sp)...]), n >= 2 else { continue }
            let base = String(stem[..<sp])
            let wanted = ext.isEmpty ? base : base + "." + ext
            let wantedPath = ((o.dst as NSString).deletingLastPathComponent as NSString).appendingPathComponent(wanted)
            if let other = byDst[wantedPath.lowercased()], other.id != o.id {
                let same = hashes[o.fileID].flatMap { h in hashes[other.fileID].map { $0 == h } } ?? false
                out[o.id] = PlanClash(opID: o.id, wanted: wanted, takenBy: .plan(other.src), identical: same)
            } else if exists(wantedPath) {
                let same = hashes[o.fileID].flatMap { h in hashAtPath(wantedPath.lowercased()).map { $0 == h } } ?? false
                out[o.id] = PlanClash(opID: o.id, wanted: wanted, takenBy: .folder(wantedPath), identical: same)
            }
        }
        return out
    }
}

extension Store {
    /// For the Organise screen: clashes in a plan, with exact-copy checks against the library.
    public func planClashes(_ ops: [PlanOp]) -> [Int64: PlanClash] {
        // Most plans have no clash: find that out before reading any hashes or the whole library.
        guard !PlanClashes.find(ops: ops, hashes: [:], hashAtPath: { _ in nil }).isEmpty else { return [:] }
        let hashes = contentHashes(fileIDs: ops.map(\.fileID))
        let known = (try? files(rootID: nil, includeMissing: false)) ?? []
        let byPath = Dictionary(known.map { ($0.path.lowercased(), $0.id) }, uniquingKeysWith: { a, _ in a })
        let pathHashes = contentHashes(fileIDs: Array(byPath.values))
        return PlanClashes.find(ops: ops, hashes: hashes, hashAtPath: { p in byPath[p].flatMap { pathHashes[$0] } })
    }
}
