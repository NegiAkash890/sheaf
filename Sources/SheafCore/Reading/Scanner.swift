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
    /// When true, code and configuration files (.js, .py, .json, .xml and similar) are left out of the library
    /// altogether: not read, not grouped, never moved. They stay where they are.
    public var skipCodeFiles = false
    public init(lookInsideProjects: Bool = false, skipCodeFiles: Bool = false) {
        self.lookInsideProjects = lookInsideProjects
        self.skipCodeFiles = skipCodeFiles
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
        // An offline root can yield a non-nil, empty enumerator. Only a successful
        // walk can tell us that previously indexed files have disappeared.
        var walkError: Error?
        guard FileManager.default.isReadableFile(atPath: root.path),
              let en = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: options,
                errorHandler: { _, error in walkError = error; return false }) else {
            throw NSError(domain: "Sheaf", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot read \(root.path)"])
        }
        // Folders inside this one that were added on their own are scanned as themselves.
        let inner = Set(try store.roots().filter { $0.id != root.id && $0.path.hasPrefix(root.path + "/") }.map { $0.path })
        try store.db.transaction {
            for case let f as URL in en {
                // Launch Services can fail to supply a type even for a readable file.
                // Keep the file in the index when only that optional metadata is unavailable.
                guard let v = (try? f.resourceValues(forKeys: Set(keys))) ?? (try? f.resourceValues(forKeys: requiredKeys)),
                      v.isSymbolicLink != true else { continue }
                if v.isDirectory == true {
                    if inner.contains(f.standardizedFileURL.path) { en.skipDescendants(); continue }
                    if ScanPolicy.dependencyFolders.contains(f.lastPathComponent)
                        || (!policy.lookInsideProjects && ScanPolicy.isProject(f)) {
                        en.skipDescendants()
                        skipped.append(f.standardizedFileURL.path)
                    }
                    continue
                }
                guard v.isRegularFile == true, (v.fileSize ?? 0) > 0 else { continue }   // empty files carry nothing to understand
                if policy.skipCodeFiles, DocKind.codeExtensions.contains(f.pathExtension.lowercased()) { continue }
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
            if let walkError { throw walkError }
        }
        summary.removed = try store.markMissing(rootID: root.id, seen: seen)
        summary.skippedFolders = skipped.count
        store.setSkippedFolders(rootID: root.id, skipped)
        return summary
    }
}
