import Foundation
import UniformTypeIdentifiers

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
        return (try? dir.resourceValues(forKeys: [.isPackageKey]))?.isPackage ?? false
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
        #else
        return false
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

    /// `topLevelOnly` limits the scan to files directly inside the folder (subfolders are left alone).
    public func scan(root: RootFolder, topLevelOnly: Bool = false) throws -> ScanSummary {
        var summary = ScanSummary()
        var seen = Set<String>()
        var skipped: [String] = []
        let url = URL(fileURLWithPath: root.path, isDirectory: true)
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey,
                                      .contentModificationDateKey, .creationDateKey, .contentTypeKey]
        let requiredKeys = Set(keys).subtracting([.contentTypeKey])
        let options: FileManager.DirectoryEnumerationOptions = topLevelOnly
            ? [.skipsHiddenFiles, .skipsPackageDescendants, .skipsSubdirectoryDescendants]
            : [.skipsHiddenFiles, .skipsPackageDescendants]
        // An offline root can yield a non-nil, empty enumerator, which says nothing about its files.
        let offline = NSError(domain: "Sheaf", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot read \(root.path)"])
        // What could not be opened. The walk goes on past it, and the files in it are not taken for deleted.
        var unreadable: [String] = []
        guard FileManager.default.isReadableFile(atPath: root.path),
              let en = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: options,
                errorHandler: { at, _ in unreadable.append(at.standardizedFileURL.path); return true }) else { throw offline }
        // Folders inside this one that were added on their own are scanned as themselves.
        let inner = Set(try store.roots().filter { $0.id != root.id && $0.path.hasPrefix(root.path + "/") }.map { $0.path })
        let leftOut = Set(store.leftOutFolders), leftOutTypes = Set(store.leftOutTypes)
        // The walk comes first and touches nothing in the library, so a large folder never holds up the app.
        var found: [Found] = []
        for case let f as URL in en {
            // Launch Services can fail to supply a type even for a readable file.
            // Keep the file in the index when only that optional metadata is unavailable.
            guard let v = (try? f.resourceValues(forKeys: Set(keys))) ?? (try? f.resourceValues(forKeys: requiredKeys)) else {
                unreadable.append(f.standardizedFileURL.path); continue
            }
            guard v.isSymbolicLink != true else { continue }
            if v.isDirectory == true {
                if inner.contains(f.standardizedFileURL.path) || leftOut.contains(f.standardizedFileURL.path) { en.skipDescendants(); continue }
                if ScanPolicy.dependencyFolders.contains(f.lastPathComponent)
                    || (!policy.lookInsideProjects && ScanPolicy.isProject(f)) {
                    en.skipDescendants()
                    skipped.append(f.standardizedFileURL.path)
                }
                continue
            }
            guard v.isRegularFile == true, (v.fileSize ?? 0) > 0 else { continue }   // empty files carry nothing to understand
            let ext = f.pathExtension.lowercased()
            if ScanPolicy.unfinished.contains(ext) { continue }
            if leftOutTypes.contains(ext) { continue }
            if policy.skipCodeFiles, DocKind.codeExtensions.contains(ext) || DocKind.machineExtensions.contains(ext) { continue }
            let path = f.standardizedFileURL.path
            seen.insert(path)
            // Reading a file that is only in the cloud would download it. One that is already known stays as it is.
            if Scanner.isOnlyInCloud(path) { summary.onlyInCloud += 1; continue }
            found.append(Found(path: path, name: f.lastPathComponent, ext: ext, size: Int64(v.fileSize ?? 0),
                               mtime: v.contentModificationDate?.timeIntervalSince1970 ?? 0,
                               ctime: v.creationDate?.timeIntervalSince1970 ?? 0,
                               uti: v.contentType?.identifier, source: SourceTag.read(path)))
        }
        // Disconnected halfway through: nothing learned in this walk is kept.
        guard FileManager.default.isReadableFile(atPath: root.path), !unreadable.contains(url.standardizedFileURL.path) else { throw offline }

        // Only what differs is written, a few hundred files at a time, so the app can read in between.
        let known = try store.knownFiles()
        var changes: [Found] = [], added: [String] = []
        for f in found {
            if let k = known[f.path], k.rootID == root.id, !k.missing, k.size == f.size, abs(k.mtime - f.mtime) < 0.001, k.source == f.source {
                summary.unchanged += 1
            } else { changes.append(f) }
        }
        for start in stride(from: 0, to: changes.count, by: 300) {
            try store.db.transaction {
                for f in changes[start..<min(start + 300, changes.count)] {
                    let change = try store.upsertScanned(rootID: root.id, path: f.path, name: f.name, ext: f.ext, size: f.size,
                                                         mtime: f.mtime, ctime: f.ctime, uti: f.uti)
                    store.setSource(path: f.path, source: f.source)
                    switch change {
                    case .added: summary.added += 1; added.append(f.path)
                    case .changed: summary.changed += 1
                    case .unchanged: summary.unchanged += 1
                    }
                }
            }
        }
        // A file moved or renamed in Finder keeps its record, and with it its collection.
        let followed = try store.followMoves(newPaths: added)
        summary.added -= followed.count
        summary.followed = followed.count
        summary.removed = try store.markMissing(rootID: root.id, seen: seen, keeping: unreadable)
        // One that had already been marked as gone lost its ties to other files then.
        let back = followed.filter { $0.wasMissing }.map { $0.id }
        if !back.isEmpty { try? RelationshipEngine(store: store).update(fileIDs: back) }
        summary.unreadableFolders = Set(unreadable).count
        summary.skippedFolders = skipped.count
        store.setSkippedFolders(rootID: root.id, skipped)
        return summary
    }
}
