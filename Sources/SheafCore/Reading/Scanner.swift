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

    /// Scans every added folder. One that is not connected is noted and left as it was; the others are scanned all the same.
    public static func scanAll(store: Store, topLevelOnly: Bool = false) -> ScanSummary {
        var total = ScanSummary()
        for root in (try? store.roots()) ?? [] {
            do {
                let s = try Scanner(store: store).scan(root: root, topLevelOnly: topLevelOnly)
                total.added += s.added; total.changed += s.changed; total.unchanged += s.unchanged; total.removed += s.removed
                total.skippedFolders += s.skippedFolders
                total.unreadableFolders += s.unreadableFolders
            } catch { total.offlineRoots.append(root.id) }
        }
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
        try store.db.transaction {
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
                if leftOutTypes.contains(ext) { continue }
                if policy.skipCodeFiles, DocKind.codeExtensions.contains(ext) || DocKind.machineExtensions.contains(ext) { continue }
                let path = f.standardizedFileURL.path
                seen.insert(path)
                let change = try store.upsertScanned(
                    rootID: root.id, path: path, name: f.lastPathComponent, ext: f.pathExtension.lowercased(),
                    size: Int64(v.fileSize ?? 0),
                    mtime: v.contentModificationDate?.timeIntervalSince1970 ?? 0,
                    ctime: v.creationDate?.timeIntervalSince1970 ?? 0,
                    uti: v.contentType?.identifier)
                store.setSource(path: path, source: SourceTag.read(path))
                switch change {
                case .added: summary.added += 1
                case .changed: summary.changed += 1
                case .unchanged: summary.unchanged += 1
                }
            }
            // Disconnected halfway through: nothing learned in this walk is kept.
            guard FileManager.default.isReadableFile(atPath: root.path), !unreadable.contains(url.standardizedFileURL.path) else { throw offline }
        }
        summary.removed = try store.markMissing(rootID: root.id, seen: seen, keeping: unreadable)
        summary.unreadableFolders = Set(unreadable).count
        summary.skippedFolders = skipped.count
        store.setSkippedFolders(rootID: root.id, skipped)
        return summary
    }
}
