import Foundation

public struct RootFolder: Identifiable, Hashable {
    public var id: Int64
    public var path: String
    /// "Downloads", and "D:" for a whole drive.
    public var name: String {
        let n = path.split(separator: "/").last.map(String.init) ?? path
        return n.isEmpty ? path : n
    }
}

public enum FileStatus: String {
    case pending, indexed, failed
}

public struct FileRecord: Identifiable, Hashable {
    public var id: Int64
    public var rootID: Int64
    public var path: String
    public var name: String
    public var ext: String
    public var size: Int64
    public var mtime: Double
    public var ctime: Double
    public var uti: String?
    public var status: FileStatus
    public var summary: String?
    public var docType: String?
    /// The kind of document as it is shown. The writing model puts it in its own words, sometimes with a small first letter.
    public var shownType: String? { docType.map { $0.prefix(1).uppercased() + $0.dropFirst() } }
    public var topics: [String]
    public var suggestedName: String?
    public var extractMethod: String?
    public var error: String?
    public var analyzedAt: Double?
    public var missing: Bool
    /// True once the reasoning model has written a summary for this file.
    public var deep: Bool
    /// Where it was downloaded from, when macOS recorded that.
    public var source: String?

    /// Straight from the columns of `Store.fileColumns`, in that order.
    init(cursor r: Cursor) {
        id = r.int(0); rootID = r.int(1); path = r.text(2); name = r.text(3); ext = r.text(4)
        size = r.int(5); mtime = r.double(6); ctime = r.double(7); uti = r.textOrNil(8)
        status = FileStatus(rawValue: r.text(9)) ?? .pending
        let said = r.text(10), kind = r.text(11), about = r.text(12)
        summary = said.isEmpty ? nil : said
        docType = kind.isEmpty ? nil : kind
        // Nearly every file has an empty list here, and taking JSON apart is slow.
        if about.isEmpty || about == "[]" { topics = [] }
        else { topics = ((try? JSONSerialization.jsonObject(with: Data(about.utf8))) as? [String]) ?? [] }
        suggestedName = r.textOrNil(13); extractMethod = r.textOrNil(14); error = r.textOrNil(15)
        analyzedAt = r.isNull(16) ? nil : r.double(16)
        missing = r.int(17) != 0; deep = r.int(18) != 0; source = r.textOrNil(19)
    }

    init(row: Row) {
        id = row["id"].int ?? 0
        rootID = row["root_id"].int ?? 0
        path = row["path"].string ?? ""
        name = row["name"].string ?? ""
        ext = row["ext"].string ?? ""
        size = row["size"].int ?? 0
        mtime = row["mtime"].double ?? 0
        ctime = row["ctime"].double ?? 0
        uti = row["uti"].string
        status = FileStatus(rawValue: row["status"].string ?? "pending") ?? .pending
        summary = row["summary"].string.flatMap { $0.isEmpty ? nil : $0 }
        docType = row["doc_type"].string.flatMap { $0.isEmpty ? nil : $0 }
        if let t = row["topics"].string, let d = t.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: d) as? [String] { topics = arr } else { topics = [] }
        suggestedName = row["suggested_name"].string
        extractMethod = row["extract_method"].string
        error = row["error"].string
        analyzedAt = row["analyzed_at"].double
        missing = (row["missing"].int ?? 0) != 0
        deep = (row["deep"].int ?? 0) != 0
        source = row["source"].string
    }
}

public struct Entity: Identifiable, Hashable {
    public var id: Int64
    public var name: String
    public var type: String
}

public struct Relationship: Identifiable, Hashable {
    public var id: Int64
    public var a: Int64
    public var b: Int64
    public var kind: String      // "semantic" | "entity"
    public var weight: Double
    public var explanation: String
    public func other(_ id: Int64) -> Int64 { a == id ? b : a }
}

public struct Cluster: Identifiable, Hashable {
    public var id: Int64
    public var label: String
    public var description: String
    public var rationale: String
    public var memberIDs: [Int64]
    /// Members that only loosely fit (shown, but marked).
    public var weakIDs: Set<Int64> = []

    /// The collection that took this one's place when files were sorted again: the same name with at least one of the same
    /// files, or else the one that holds at least half of its files. Nil when it is really gone.
    public static func successor(of old: Cluster, in now: [Cluster]) -> Cluster? {
        let had = Set(old.memberIDs)
        guard !had.isEmpty else { return nil }
        let shared = now.map { c in (c, c.memberIDs.reduce(0) { $0 + (had.contains($1) ? 1 : 0) }) }.filter { $0.1 > 0 }
        func most(_ list: [(Cluster, Int)]) -> (Cluster, Int)? { list.max { ($0.1, $1.0.id) < ($1.1, $0.0.id) } }
        if let same = most(shared.filter { $0.0.label == old.label }) { return same.0 }
        guard let best = most(shared), best.1 * 2 >= had.count else { return nil }
        return best.0
    }
}

public struct PlanOp: Identifiable, Hashable {
    public var id: Int64
    public var planID: Int64
    public var fileID: Int64
    public var src: String
    public var dst: String
    public var reason: String
    /// A few words on what this file shares with its group, shown on the row. Empty for older plans.
    public var brief: String = ""
    public var approved: Bool
    public var status: String    // proposed | applied | skipped | rolled_back
    public var note: String?
}

/// One destination folder of a plan, with the reason its files belong together.
public struct PlanFolder: Identifiable, Hashable {
    public var folder: String        // absolute path of the destination folder
    public var note: String
    public var existing: Bool        // the folder is already on disk; nothing new is created
    public var groupLabel: String
    public var id: String { folder }
    public var name: String { (folder as NSString).lastPathComponent }
}

/// A file Sheaf thinks belongs in a group the user has curated by hand.
public struct GroupSuggestion: Identifiable, Hashable {
    public var fileID: Int64
    public var clusterID: Int64
    public var label: String
    public var similarity: Double
    public var id: String { "\(fileID)-\(clusterID)" }
}

public struct Plan: Identifiable, Hashable {
    public var id: Int64
    public var rootID: Int64
    public var createdAt: Double
    public var status: String    // proposed | applied | rolled_back | discarded
}

public struct FileTransaction: Identifiable, Hashable {
    public var id: Int64
    public var planID: Int64
    public var createdAt: Double
    public var state: String     // applying | applied | interrupted | rolled_back | rolled_back_partial | failed_rolled_back
    public var moveCount: Int
    /// Files this change moved to the Trash.
    public var trashCount: Int = 0
}

public struct JournalEntry: Identifiable, Hashable {
    public var id: Int64
    public var txID: Int64
    public var seq: Int
    public var op: String        // mkdir | move | trash
    public var fileID: Int64?
    public var src: String
    public var dst: String
    public var state: String     // pending | done | undone | failed
    /// Which file it was, as text (see FileMark). Nil for changes made before 0.2.0.
    public var mark: String? = nil
}

public struct ScanSummary: Equatable {
    public var added = 0, changed = 0, unchanged = 0, removed = 0
    /// Software projects and dependency folders the scan deliberately stayed out of.
    public var skippedFolders = 0
    /// Folders inside that could not be opened. Their files are left as they were.
    public var unreadableFolders = 0
    /// Added folders that could not be read at all, such as one on a drive that is not connected.
    public var offlineRoots: [Int64] = []
    /// Files moved or renamed outside Sheaf that kept their record.
    public var followed = 0
    /// Files that were gone and are back, as they were.
    public var returned = 0
    /// Files whose content is only in the cloud, so they were not read.
    public var onlyInCloud = 0
    /// Files that were still being written when they were looked at.
    public var growing: [String] = []
    public init(added: Int = 0, changed: Int = 0, unchanged: Int = 0, removed: Int = 0) {
        self.added = added; self.changed = changed; self.unchanged = unchanged; self.removed = removed
    }
}
