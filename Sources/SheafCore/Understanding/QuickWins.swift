import Foundation
#if !PORTABLE
import CryptoKit
#endif

/// Things that can be found with no AI at all: exact duplicates and installers for apps already
/// installed. Read-only; acting on a result goes through the Trash, so it can always be put back.
public struct QuickWins {
    public struct DuplicateSet: Identifiable {
        public var id: Int64 { keep.id }
        public var keep: FileRecord
        public var extras: [FileRecord]
        public var bytesFree: Int64 { extras.reduce(0) { $0 + $1.size } }
    }
    public struct Installer: Identifiable {
        public var id: Int64 { file.id }
        public var file: FileRecord
        public var app: String
    }

    public var duplicates: [DuplicateSet] = []
    public var installers: [Installer] = []
    public var checked = 0

    public var duplicateBytes: Int64 { duplicates.reduce(0) { $0 + $1.bytesFree } }
    public var installerBytes: Int64 { installers.reduce(0) { $0 + $1.file.size } }
    public var reclaimableBytes: Int64 { duplicateBytes + installerBytes }
    public var isEmpty: Bool { duplicates.isEmpty && installers.isEmpty }
    /// Every file that would go to the Trash.
    public var trashIDs: [Int64] {
        var seen = Set<Int64>()
        return (duplicates.flatMap { $0.extras.map(\.id) } + installers.map(\.file.id)).filter { seen.insert($0).inserted }
    }

    static let hashLimit: Int64 = 2_000_000_000
    static let installerExts: Set<String> = ["dmg", "pkg", "iso"]

    /// Names of apps already installed, from the usual folders.
    public static func installedApps() -> [String] {
        let fm = FileManager.default
        let dirs = ["/Applications", "/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        return dirs.flatMap { (try? fm.contentsOfDirectory(atPath: $0)) ?? [] }
            .filter { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) }
    }

    /// Letters only, lowercased: "Visual Studio Code" and "VSCode-darwin-arm64" both reduce to something comparable.
    static func letters(_ s: String) -> String { String(s.lowercased().unicodeScalars.filter { CharacterSet.lowercaseLetters.contains($0) }) }

    static func matchApp(installer name: String, apps: [String]) -> String? {
        let base = letters((name as NSString).deletingPathExtension)
        guard base.count >= 4 else { return nil }
        for app in apps {
            let a = letters(app)
            if a.count >= 4 && (base.hasPrefix(a) || a.hasPrefix(base)) { return app }
        }
        return nil
    }

    static func streamHash(_ path: String) -> String? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        var h = SHA256()
        while let d = try? fh.read(upToCount: 1 << 20), !d.isEmpty { h.update(data: d) }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Which copy to keep: one that does not look like a download copy, then the oldest.
    static func keepOrder(_ a: FileRecord, _ b: FileRecord) -> Bool {
        func copyish(_ f: FileRecord) -> Bool {
            let n = (f.name as NSString).deletingPathExtension.lowercased()
            return n.hasSuffix(")") && n.contains(" (") || n.hasSuffix(" copy") || n.contains(" copy ")
        }
        if copyish(a) != copyish(b) { return !copyish(a) }
        if a.mtime != b.mtime { return a.mtime < b.mtime }
        return a.path.count < b.path.count
    }

    /// Looks at what the scan found. Hashes only files that share a size with another file.
    /// `progress` reports files compared so far out of the total that needed comparing.
    public static func analyse(files: [FileRecord], apps: [String] = QuickWins.installedApps(),
                               progress: (@Sendable (Int, Int) -> Void)? = nil) -> QuickWins {
        var out = QuickWins()
        let fm = FileManager.default
        let live = files.filter { !$0.missing && $0.size > 0 && fm.fileExists(atPath: $0.path) }
        let bySize = Dictionary(grouping: live.filter { $0.size <= hashLimit }, by: \.size).filter { $0.value.count > 1 }
        let total = bySize.values.reduce(0) { $0 + $1.count }
        var done = 0
        var dupFiles = Set<Int64>()
        for (_, group) in bySize.sorted(by: { $0.key > $1.key }) {
            if Task.isCancelled { break }
            var byHash: [String: [FileRecord]] = [:]
            for f in group {
                if let h = streamHash(f.path) { byHash[h, default: []].append(f) }
                done += 1; progress?(done, total)
            }
            for (_, same) in byHash where same.count > 1 {
                let sorted = same.sorted(by: keepOrder)
                out.duplicates.append(DuplicateSet(keep: sorted[0], extras: Array(sorted.dropFirst())))
                for f in sorted.dropFirst() { dupFiles.insert(f.id) }
            }
        }
        out.checked = live.count
        out.duplicates.sort { $0.bytesFree > $1.bytesFree }
        for f in live where installerExts.contains(f.ext.lowercased()) && !dupFiles.contains(f.id) {
            if let app = matchApp(installer: f.name, apps: apps) { out.installers.append(Installer(file: f, app: app)) }
        }
        out.installers.sort { $0.file.size > $1.file.size }
        return out
    }
}
