import Foundation
#if !PORTABLE
import UniformTypeIdentifiers
#endif

/// Decides which folders a scan stays out of. This is about safety and wasted work,
/// not about how files are organised: dependency trees are machine-generated, and a
/// software project only works if its files stay where they are.
public struct ScanPolicy {
    /// Folders that only ever hold downloaded or generated dependencies.
    public static let dependencyFolders: Set<String> = [
        "node_modules", "bower_components", "Pods", "Carthage", "DerivedData", "__pycache__",
        "site-packages", "venv", "virtualenv", "xcuserdata",
    ]
    /// A folder containing one of these is a software project and is treated as one unit.
    public static let projectMarkers: Set<String> = [
        "package.json", "Package.swift", "pyproject.toml", "setup.py", "requirements.txt", "Cargo.toml", "go.mod",
        "pom.xml", "build.gradle", "build.gradle.kts", "CMakeLists.txt", "Makefile", "composer.json", "Gemfile",
        "pubspec.yaml", ".git",
    ]
    static let projectSuffixes = [".xcodeproj", ".xcworkspace", ".sln"]
    /// Files a browser is still downloading. They get another name when they are finished.
    static let unfinished: Set<String> = ["crdownload", "part", "partial", "download", "opdownload"]
    /// Folders that macOS shows as one thing: apps, photo and music libraries, bundles.
    static let packageSuffixes: Set<String> = [
        "app", "photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle", "aplibrary", "photolibrary", "bundle",
        "framework", "plugin", "kext", "pkg", "mpkg", "rtfd", "pages", "numbers", "key", "band", "logicx", "sparsebundle", "download",
        "xcodeproj", "xcworkspace", "playground", "lproj", "epub",
    ]

    /// An app, a photo library or another folder that macOS opens as one file. Nothing may be moved into one.
    public static func isPackage(_ dir: URL) -> Bool {
        if packageSuffixes.contains(dir.pathExtension.lowercased()) { return true }
        #if os(Windows)
        return false        // there are none there, and Swift's library takes every folder with a dot in its name for one
        #else
        return (try? dir.resourceValues(forKeys: [.isPackageKey]))?.isPackage ?? false
        #endif
    }

    /// When false (the default) Sheaf does not look inside software projects at all.
    public var lookInsideProjects = false
    /// When true, code and configuration files (.js, .py, .json, .xml and similar) and the files programs keep for
    /// themselves (databases, logs, build output) are left out of the library
    /// altogether: not read, not grouped, never moved. They stay where they are.
    public var skipCodeFiles = false
    public init(lookInsideProjects: Bool = false, skipCodeFiles: Bool = false) {
        self.lookInsideProjects = lookInsideProjects
        self.skipCodeFiles = skipCodeFiles
    }

    /// A file ending as people type it (".DMG", "*.dmg", "tar.gz") in the form files are compared by. Nil when it is not one.
    public static func fileType(_ typed: String) -> String? {
        let last = typed.trimmingCharacters(in: .whitespaces).lowercased().split(separator: ".").last.map(String.init) ?? ""
        return !last.isEmpty && last.count <= 24 && last.allSatisfy({ $0.isLetter || $0.isNumber || "-_+~".contains($0) }) ? last : nil
    }

    public static func isProject(_ dir: URL) -> Bool {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return false }
        return names.contains { projectMarkers.contains($0) || projectSuffixes.contains(where: $0.hasSuffix) }
    }
}

/// Read-only filesystem scan. Never modifies the files it visits.
public struct Scanner {
    public let store: Store
    public var policy: ScanPolicy
    public init(store: Store, policy: ScanPolicy? = nil) {
        self.store = store
        self.policy = policy ?? ScanPolicy(lookInsideProjects: store.setting("lookInsideProjects") == "1",
                                           skipCodeFiles: store.setting("skipCodeFiles") != "0")
    }

    /// True for a file that is only in iCloud, Google Drive or a similar service: its name is here, its content is not, and
    /// opening it would download it.
    static func isOnlyInCloud(_ path: String) -> Bool {
        #if canImport(Darwin)
        var info = stat()
        return lstat(path, &info) == 0 && info.st_flags & 0x4000_0000 != 0     // SF_DATALESS
        #elseif os(Windows)
        return WindowsRules.isOnlyInCloud(path)
        #else
        return false
        #endif
    }

    private static func isHidden(_ f: URL) -> Bool {
        #if os(Windows)
        return WindowsRules.isHidden(f.path)
        #else
        return (try? f.resourceValues(forKeys: [.isHiddenKey]))?.isHidden == true
        #endif
    }

    /// One file met on the walk.
    private struct Found {
        let path: String, name: String, ext: String, size: Int64, mtime: Double, ctime: Double, uti: String?, source: String?
    }

    /// Scans every added folder. One that is not connected is noted and left as it was; the others are scanned all the same.
    public static func scanAll(store: Store, topLevelOnly: Bool = false) -> ScanSummary {
        var total = ScanSummary()
        for root in (try? store.roots()) ?? [] {
            do {
                let s = try Scanner(store: store).scan(root: root, topLevelOnly: topLevelOnly)
                total.added += s.added; total.changed += s.changed; total.unchanged += s.unchanged; total.removed += s.removed
                total.skippedFolders += s.skippedFolders
                total.unreadableFolders += s.unreadableFolders
                total.followed += s.followed; total.onlyInCloud += s.onlyInCloud
            } catch { total.offlineRoots.append(root.id) }
        }
        _ = try? store.forgetTextOfMissing()
        return total
    }

    /// What is left out, read once per scan.
    private struct Rules {
        /// Folders inside this one that were added on their own are scanned as themselves.
        let inner: Set<String>
        let leftOut: Set<String>, leftOutTypes: Set<String>
        init(_ store: Store, _ root: RootFolder) throws {
            inner = Set(try store.roots().filter { $0.id != root.id && $0.path.hasPrefix(PathSafety.inside(root.path)) }.map { $0.path })
            leftOut = Set(store.leftOutFolders); leftOutTypes = Set(store.leftOutTypes)
        }
    }
    private enum Met { case folder, stayOut(isProject: Bool), nothing, cloud(String), unreadable(String), file(Found) }
    private static let requiredKeys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey]
    #if PORTABLE
    private static let keys = requiredKeys
    private static func kind(_ v: URLResourceValues) -> String? { nil }          // the ending of its name says it
    #else
    private static let keys = requiredKeys.union([.contentTypeKey])
    private static func kind(_ v: URLResourceValues) -> String? { v.contentType?.identifier }
    #endif

    /// What one thing met on the walk is to Sheaf. A full scan and a look at a few changes both go by this.
    #if os(Windows)
    private func meet(_ f: URL, _ rules: Rules) -> Met {
        let path = f.standardizedFileURL.path
        guard let v = WindowsRules.facts(f.path) else { return .unreadable(path) }
        return meet(path, f.lastPathComponent, v, rules)
    }
    /// Where a file came from is not asked yet: that means opening it, and only what is new or changed is worth that (see `write`).
    private func meet(_ path: String, _ name: String, _ v: WindowsRules.Facts, _ rules: Rules) -> Met {
        guard !v.isLink, !v.isJunction else { return .nothing }
        if v.isFolder {
            if WindowsRules.isOfWindows(path) { return .nothing }
            if rules.inner.contains(path) || rules.leftOut.contains(path) { return .stayOut(isProject: false) }
            if ScanPolicy.dependencyFolders.contains(name) || (!policy.lookInsideProjects && ScanPolicy.isProject(URL(fileURLWithPath: path, isDirectory: true))) { return .stayOut(isProject: true) }
            return .folder
        }
        guard v.size > 0 else { return .nothing }
        let ext = (name as NSString).pathExtension.lowercased()
        if ScanPolicy.unfinished.contains(ext) || rules.leftOutTypes.contains(ext) { return .nothing }
        if policy.skipCodeFiles, DocKind.codeExtensions.contains(ext) || DocKind.machineExtensions.contains(ext) { return .nothing }
        if v.isOnlyInCloud { return .cloud(path) }
        return .file(Found(path: path, name: name, ext: ext, size: v.size, mtime: v.changed, ctime: v.born, uti: nil, source: nil))
    }
    #else
    private func meet(_ f: URL, _ rules: Rules) -> Met {
        // Launch Services can fail to supply a type even for a readable file.
        // Keep the file in the index when only that optional metadata is unavailable.
        guard let v = (try? f.resourceValues(forKeys: Self.keys)) ?? (try? f.resourceValues(forKeys: Self.requiredKeys)) else {
            return .unreadable(f.standardizedFileURL.path)
        }
        let isLink = v.isSymbolicLink == true, isFolder = v.isDirectory == true, isFile = v.isRegularFile == true, size = Int64(v.fileSize ?? 0)
        let mtime = v.contentModificationDate?.timeIntervalSince1970 ?? 0, ctime = v.creationDate?.timeIntervalSince1970 ?? 0, kind = Self.kind(v)
        guard !isLink else { return .nothing }
        if isFolder {
            let path = f.standardizedFileURL.path
            if rules.inner.contains(path) || rules.leftOut.contains(path) { return .stayOut(isProject: false) }
            if ScanPolicy.dependencyFolders.contains(f.lastPathComponent)
                || (!policy.lookInsideProjects && ScanPolicy.isProject(f)) { return .stayOut(isProject: true) }
            return .folder
        }
        guard isFile, size > 0 else { return .nothing }   // empty files carry nothing to understand
        let ext = f.pathExtension.lowercased()
        if ScanPolicy.unfinished.contains(ext) || rules.leftOutTypes.contains(ext) { return .nothing }
        if policy.skipCodeFiles, DocKind.codeExtensions.contains(ext) || DocKind.machineExtensions.contains(ext) { return .nothing }
        let path = f.standardizedFileURL.path
        // Reading a file that is only in the cloud would download it. One that is already known stays as it is.
        if Scanner.isOnlyInCloud(path) { return .cloud(path) }
        return .file(Found(path: path, name: f.lastPathComponent, ext: ext, size: size, mtime: mtime, ctime: ctime, uti: kind, source: SourceTag.read(path)))
    }
    #endif

    /// What a walk through a folder came across.
    private struct Walk {
        var found: [Found] = [], seen = Set<String>(), skipped: [String] = [], unreadable: [String] = [], onlyInCloud = 0
    }

    #if os(Windows)
    /// The same walk made by hand, a folder at a time. The one in Swift's library on Windows leaves out every folder after the first one it is told to skip,
    /// says nothing of folders it cannot open, and takes those of OneDrive for links.
    private func walk(_ url: URL, _ rules: Rules, topLevelOnly: Bool = false) -> Walk? {
        var w = Walk(), next = [url.standardizedFileURL.path]
        while let dir = next.popLast() {
            guard let all = WindowsRules.folder(dir) else { w.unreadable.append(dir); continue }
            let base = PathSafety.inside(dir)
            for (name, facts) in all where !facts.isHidden && !name.hasPrefix(".") {
                let path = base + name
                switch meet(path, name, facts, rules) {
                case .nothing: break
                case .folder: if !topLevelOnly, !ScanPolicy.isPackage(URL(fileURLWithPath: path, isDirectory: true)) { next.append(path) }
                case .stayOut(let isProject): if isProject { w.skipped.append(path) }
                case .unreadable(let path): w.unreadable.append(path)
                case .cloud(let path): w.seen.insert(path); w.onlyInCloud += 1
                case .file(let one): w.seen.insert(one.path); w.found.append(one)
                }
            }
        }
        return w
    }
    #elseif PORTABLE
    private func walk(_ url: URL, _ rules: Rules, topLevelOnly: Bool = false) -> Walk? {
        var w = Walk(), next = [url]
        while let dir = next.popLast() {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { w.unreadable.append(dir.standardizedFileURL.path); continue }
            for n in names where !n.hasPrefix(".") {
                let f = dir.appendingPathComponent(n)
                guard !Scanner.isHidden(f) else { continue }
                switch meet(f, rules) {
                case .nothing: break
                case .folder: if !topLevelOnly, !ScanPolicy.isPackage(f) { next.append(f) }
                case .stayOut(let isProject): if isProject { w.skipped.append(f.standardizedFileURL.path) }
                case .unreadable(let path): w.unreadable.append(path)
                case .cloud(let path): w.seen.insert(path); w.onlyInCloud += 1
                case .file(let one): w.seen.insert(one.path); w.found.append(one)
                }
            }
        }
        return w
    }
    #else
    /// Walks through a folder and everything in it. Nil when it cannot be walked at all.
    private func walk(_ url: URL, _ rules: Rules, topLevelOnly: Bool = false) -> Walk? {
        var w = Walk()
        let options: FileManager.DirectoryEnumerationOptions = topLevelOnly
            ? [.skipsHiddenFiles, .skipsPackageDescendants, .skipsSubdirectoryDescendants]
            : [.skipsHiddenFiles, .skipsPackageDescendants]
        // What could not be opened. The walk goes on past it, and the files in it are not taken for deleted.
        var closed: [String] = []
        guard let en = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(Self.keys), options: options,
                                                      errorHandler: { at, _ in closed.append(at.standardizedFileURL.path); return true }) else { return nil }
        for case let f as URL in en {
            switch meet(f, rules) {
            case .folder, .nothing: break
            case .stayOut(let isProject):
                en.skipDescendants()
                if isProject { w.skipped.append(f.standardizedFileURL.path) }
            case .unreadable(let path): closed.append(path)
            case .cloud(let path): w.seen.insert(path); w.onlyInCloud += 1
            case .file(let one): w.seen.insert(one.path); w.found.append(one)
            }
        }
        w.unreadable = closed
        return w
    }
    #endif

    /// Writes what differs from what is known, a few hundred files at a time, so the app can read in between. Returns the new paths.
    private func write(_ found: [Found], root: RootFolder, known: [String: Store.Known], _ summary: inout ScanSummary) throws -> [String] {
        var changes: [Found] = [], added: [String] = []
        for f in found {
            #if os(Windows)
            if let k = known[f.path], k.rootID == root.id, !k.missing, k.size == f.size, abs(k.mtime - f.mtime) < 0.001 { summary.unchanged += 1; continue }
            // A folder may say of a file that is being written what it was before. The file itself knows better.
            let now = WindowsRules.facts(f.path)
            changes.append(Found(path: f.path, name: f.name, ext: f.ext, size: now?.size ?? f.size, mtime: now?.changed ?? f.mtime, ctime: now?.born ?? f.ctime, uti: nil, source: SourceTag.read(f.path)))
            #else
            if let k = known[f.path], k.rootID == root.id, !k.missing, k.size == f.size, abs(k.mtime - f.mtime) < 0.001, k.source == f.source {
                summary.unchanged += 1
            } else { changes.append(f) }
            #endif
        }
        var plus = 0, other = 0, same = 0, back = 0
        for start in stride(from: 0, to: changes.count, by: 300) {
            try store.db.transaction {
                for f in changes[start..<min(start + 300, changes.count)] {
                    let change = try store.upsertScanned(rootID: root.id, path: f.path, name: f.name, ext: f.ext, size: f.size,
                                                         mtime: f.mtime, ctime: f.ctime, uti: f.uti)
                    store.setSource(path: f.path, source: f.source)
                    switch change {
                    case .added: plus += 1; added.append(f.path)
                    case .changed: other += 1
                    case .unchanged:
                        same += 1
                        if known[f.path]?.missing == true { back += 1 }
                    }
                }
            }
        }
        summary.added += plus; summary.changed += other; summary.unchanged += same; summary.returned += back
        return added
    }

    /// `topLevelOnly` limits the scan to files directly inside the folder (subfolders are left alone).
    public func scan(root: RootFolder, topLevelOnly: Bool = false) throws -> ScanSummary {
        var summary = ScanSummary()
        let url = URL(fileURLWithPath: root.path, isDirectory: true)
        // An offline root can yield a non-nil, empty enumerator, which says nothing about its files.
        let offline = NSError(domain: "Sheaf", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot read \(root.path)"])
        let rules = try Rules(store, root)
        // The walk comes first and touches nothing in the library, so a large folder never holds up the app.
        guard FileManager.default.isReadableFile(atPath: root.path), let w = walk(url, rules, topLevelOnly: topLevelOnly) else { throw offline }
        // Disconnected halfway through: nothing learned in this walk is kept.
        guard FileManager.default.isReadableFile(atPath: root.path), !w.unreadable.contains(url.standardizedFileURL.path) else { throw offline }
        summary.onlyInCloud = w.onlyInCloud

        let added = try write(w.found, root: root, known: try store.knownFiles(), &summary)
        // A file moved or renamed in Finder keeps its record, and with it its collection.
        let followed = try store.followMoves(newPaths: added)
        summary.added -= followed.count
        summary.followed = followed.count
        summary.removed = try store.markMissing(rootID: root.id, seen: w.seen, keeping: w.unreadable)
        // One that had already been marked as gone lost its ties to other files then.
        let back = followed.filter { $0.wasMissing }.map { $0.id }
        if !back.isEmpty { try? RelationshipEngine(store: store).update(fileIDs: back) }
        summary.unreadableFolders = Set(w.unreadable).count
        summary.skippedFolders = w.skipped.count
        store.setSkippedFolders(rootID: root.id, w.skipped)
        return summary
    }

    // MARK: Only what changed

    /// Looks only at what the system says has changed, and leaves the library as a full scan would. Nil when that cannot be told
    /// from the paths alone: then the whole folder has to be looked at.
    public static func scanChanged(store: Store, paths: [String]) -> ScanSummary? {
        let list = Set(paths.map(OwnChanges.short))
        // One name in capitals and in small letters is one file on most Macs, and only a walk shows which of the two it is.
        guard !list.isEmpty, list.count <= 400, Set(list.map { $0.lowercased() }).count == list.count,
              let roots = try? store.roots() else { return nil }
        // The disk may write é in another way than the library does, and only a walk gives every name in the one way.
        guard list.allSatisfy({ $0.utf8.allSatisfy { $0 < 128 } }) else { return nil }
        var mine: [Int64: [String]] = [:]
        for p in list {
            // The added folder itself, or something outside: not one change but any.
            guard let root = roots.filter({ p.hasPrefix(OwnChanges.short($0.path) + "/") }).max(by: { $0.path.count < $1.path.count }) else { return nil }
            let short = OwnChanges.short(root.path), rest = p.dropFirst(short.count + 1).split(separator: "/").map(String.init)
            guard let name = rest.last else { return nil }
            // A folder becomes a software project, or stops being one, with a file like this.
            if ScanPolicy.projectMarkers.contains(name) || ScanPolicy.projectSuffixes.contains(where: name.hasSuffix) { return nil }
            if rest.contains(where: { $0.hasPrefix(".") }) { continue }
            mine[root.id, default: []].append(PathSafety.inside(root.path) + p.dropFirst(short.count + 1))
        }
        var total = ScanSummary()
        for root in roots {
            guard let some = mine[root.id] else { continue }
            guard let s = try? Scanner(store: store).look(at: some, in: root) else { return nil }
            total.added += s.added; total.changed += s.changed; total.unchanged += s.unchanged; total.removed += s.removed
            total.followed += s.followed; total.onlyInCloud += s.onlyInCloud; total.growing += s.growing; total.returned += s.returned
        }
        return total
    }

    private func look(at paths: [String], in root: RootFolder) throws -> ScanSummary? {
        let fm = FileManager.default
        guard fm.isReadableFile(atPath: root.path) else { return nil }
        let rules = try Rules(store, root)
        // Whether a folder on the way to a file keeps Sheaf out, asked once per folder.
        var open: [String: Bool] = [root.path: true]
        func isOpen(_ dir: String) -> Bool {
            if let known = open[dir] { return known }
            guard dir.count > root.path.count else { return false }
            var yes = isOpen((dir as NSString).deletingLastPathComponent)
            if yes {
                let url = URL(fileURLWithPath: dir, isDirectory: true)
                if case .folder = meet(url, rules) {
                    yes = !ScanPolicy.isPackage(url) && !Scanner.isHidden(url)
                } else { yes = false }
            }
            open[dir] = yes
            return yes
        }
        var summary = ScanSummary(), found: [String: Found] = [:], gone: [String] = [], skipped: [String] = []
        for path in paths {
            let url = URL(fileURLWithPath: path), parent = (path as NSString).deletingLastPathComponent
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDir) else {
                // Gone, unless the folder it was in cannot be read just now.
                var above = parent
                while above.count > root.path.count, !fm.fileExists(atPath: above) { above = (above as NSString).deletingLastPathComponent }
                guard fm.isReadableFile(atPath: above) else { return nil }
                gone.append(path)
                continue
            }
            guard isOpen(parent) else { continue }
            if isDir.boolValue {
                guard isOpen(path) else {
                    if case .stayOut(true) = meet(url, rules) { return nil }        // what was in it leaves the library
                    // It was a folder like any other before, and is a link, hidden or a package now.
                    if !(try store.paths(under: path)).isEmpty { return nil }
                    continue
                }
                guard let w = walk(url, rules) else { return nil }
                if !w.unreadable.isEmpty { return nil }
                for f in w.found { found[f.path] = f }
                skipped += w.skipped; summary.onlyInCloud += w.onlyInCloud
                // Something in it may have gone with it: a folder that was swapped for another of the same name.
                gone += try store.paths(under: url.standardizedFileURL.path).filter { !w.seen.contains($0) }
                continue
            }
            if Scanner.isHidden(url) { gone.append(path); continue }
            switch meet(url, rules) {
            case .file(let one): found[one.path] = one
            case .cloud: summary.onlyInCloud += 1
            case .nothing: gone.append(path)            // emptied, or a kind that is left out
            case .folder, .stayOut: break
            case .unreadable: return nil
            }
        }
        // A file that is being written right now is not ready to be read. It is looked at again in a moment.
        let now = Date().timeIntervalSince1970, young = found.values.filter { now - $0.mtime < 2 }
        if !young.isEmpty {
            Thread.sleep(forTimeInterval: 0.25)
            for f in young {
                guard let a = try? fm.attributesOfItem(atPath: f.path) else { found[f.path] = nil; summary.growing.append(f.path); continue }
                let size = (a[.size] as? NSNumber)?.int64Value ?? 0, at = (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                if size != f.size || abs(at - f.mtime) > 0.001 { found[f.path] = nil; summary.growing.append(f.path) }
            }
        }
        let list = found.values.sorted { $0.path < $1.path }
        let added = try write(list, root: root, known: try store.knownFiles(list.map(\.path)), &summary)
        let followed = try store.followMoves(newPaths: added)
        summary.added -= followed.count
        summary.followed = followed.count
        summary.removed = try store.markGone(gone.filter { found[$0] == nil })
        let back = followed.filter { $0.wasMissing }.map { $0.id }
        if !back.isEmpty { try? RelationshipEngine(store: store).update(fileIDs: back) }
        if !skipped.isEmpty { store.setSkippedFolders(rootID: root.id, Array(Set(store.skippedFolders(rootID: root.id) + skipped)).sorted()) }
        return summary
    }
}
