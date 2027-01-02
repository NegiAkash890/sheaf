import Foundation

/// Turns discovered groups into a *proposal*: a list of moves (and optional renames)
/// inside one folder. Proposing touches nothing on disk.
public final class Organizer: @unchecked Sendable {
    let store: Store
    public init(store: Store) { self.store = store }

    /// Renaming needs a model-suggested name per file. Only grouped files that do not
    /// have one yet are sent to the reasoning model.
    public func prepareNames(rootID: Int64, ai: OllamaClient, progress: @escaping (Int, Int) -> Void = { _, _ in }) async {
        let ids = ((try? store.clusters()) ?? []).flatMap { $0.memberIDs }
        let todo = ids.compactMap { try? store.file($0) }
            .filter { $0.rootID == rootID && $0.suggestedName == nil && $0.extractMethod != "metadata" }
        let indexer = Indexer(store: store, ai: ai)
        let engine = ClusterEngine(store: store, ai: ai)
        indexer.owners = engine.ownerNames
        indexer.ownerPeople = engine.ownerPeople
        indexer.issuerBook = engine.issuerBook()
        // A few at a time: the writing model is mostly waiting between calls, so this is about 2x quicker; two is as fast as four.
        let width = max(1, ProcessInfo.processInfo.environment["SHEAF_RENAME_PARALLEL"].flatMap(Int.init) ?? 2)
        progress(0, todo.count)
        await withTaskGroup(of: Void.self) { group in
            var next = 0
            while next < min(width, todo.count) {
                let f = todo[next]; next += 1
                group.addTask { _ = try? await indexer.suggestName(fileID: f.id) }
            }
            var finished = 0
            while await group.next() != nil {
                finished += 1; progress(finished, todo.count)
                if next < todo.count {
                    let f = todo[next]; next += 1
                    group.addTask { _ = try? await indexer.suggestName(fileID: f.id) }
                }
            }
        }
    }

    /// Where a group's files should live inside `root`.
    /// 1. If most of the group already sits together in one subfolder, that folder is its
    ///    home: the rest joins it and nothing new is created.
    /// 2. Otherwise, if a folder directly inside `root` already carries the group's name
    ///    (ignoring case and plurals), that folder is used. A name that is only part of the other
    ///    counts when they share two words or more: "Goa Trip" and "Goa Trip Photos", but not "Photos".
    ///    Apps, photo libraries, software projects and generated folders are never used.
    /// 3. Otherwise a new folder named after the group is proposed.
    func home(for members: [FileRecord], root: RootFolder, label: String) -> (folder: String, existing: Bool, why: String) {
        let fm = FileManager.default
        var byDir: [String: Int] = [:]
        let inside = members.filter { $0.path.hasPrefix(PathSafety.inside(root.path)) }
        for f in inside {
            let dir = (f.path as NSString).deletingLastPathComponent
            if dir != root.path { byDir[dir, default: 0] += 1 }
        }
        if let (dir, n) = byDir.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), n >= 2, n * 2 >= max(inside.count, 1) {
            return (dir, true, "\(n) of these files are already together in “\((dir as NSString).lastPathComponent)”, so the rest join them there. No new folder is created.")
        }
        func words(_ s: String) -> Set<String> {
            Set(s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count >= 3 }
                .map { $0.hasSuffix("s") ? String($0.dropLast()) : $0 })
        }
        let want = words(label)
        // A folder with the same name comes before one that only shares words.
        var same: [String] = [], alike: [String] = []
        if !want.isEmpty {
            for name in ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).sorted() where !name.hasPrefix(".") {
                let have = words(name)
                if have == want { same.append(name) }
                else if have.count >= 2, want.count >= 2, have.isSubset(of: want) || want.isSubset(of: have) { alike.append(name) }
            }
        }
        for name in same + alike {
            var isDir: ObjCBool = false
            let path = PathSafety.inside(root.path) + name, url = URL(fileURLWithPath: path)
            guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue, !ScanPolicy.isPackage(url),
                  !ScanPolicy.dependencyFolders.contains(name), !ScanPolicy.isProject(url) else { continue }
            return (path, true, "A folder called “\(name)” already exists here, so these files go into it instead of a new folder.")
        }
        // A project of exactly this name is not a place for papers either, so the new folder gets a name beside it.
        let fresh = PathSafety.inside(root.path) + PathSafety.sanitizeComponent(label), there = URL(fileURLWithPath: fresh)
        let taken = fm.fileExists(atPath: fresh) && (ScanPolicy.isPackage(there) || ScanPolicy.isProject(there) || ScanPolicy.dependencyFolders.contains(there.lastPathComponent))
        return (taken ? fresh + " Files" : fresh, false, "")
    }

    /// Builds a proposal for one folder. With `onlyGroup`, the proposal covers just that
    /// group and gathers its files from every folder Sheaf knows about.
    /// A file that only loosely fits its collection is listed but not ticked, and so is every file of a collection in `unsure`: a
    /// file nobody is sure about stays where it is until the person says otherwise. Not with `onlyGroup`: whoever makes a folder of one
    /// collection has it open and sees what is in it, so all of it goes, and what fits loosely is marked in the plan.
    public func propose(rootID: Int64, rename: Bool, onlyGroup: Int64? = nil, unsure: Set<Int64> = []) throws -> Int64 {
        guard let root = try store.root(rootID) else { throw AIError("Folder not found") }
        let fm = FileManager.default
        var ops: [(fileID: Int64, src: String, dst: String, reason: String)] = []
        var briefs: [Int64: String] = [:]
        var folders: [PlanFolder] = []
        var claimed = Set<String>()
        var left = Set<Int64>()
        var places: [String: (home: String, label: String, path: [String])] = [:]
        let byHand = (try? store.placedByHand()) ?? []
        let made = Dictionary(store.chapterPlaces().map { ($0.folder, $0.home) }, uniquingKeysWith: { a, _ in a })
        // One spelling per word across all the new names ("Orbit Learning", not "Orbit Learning" in one and "Orbit Learning" in the next).
        let named = try store.files(rootID: onlyGroup == nil ? rootID : nil).compactMap { f in f.suggestedName.map { (f.id, $0) } }
        let spelled = Dictionary(uniqueKeysWithValues: zip(named.map(\.0), NameTemplate.sameSpelling(named.map(\.1))))
        // Names the model suggested in an earlier version, for files whose own name was already clear, are not used.
        let byModel = store.namedByModel(), people = store.personWords()
        for c in try store.clusters() where onlyGroup == nil || c.id == onlyGroup {
            let everyone = try c.memberIDs.compactMap { try store.file($0) }.filter { !$0.missing }
            let members = onlyGroup == nil ? everyone.filter { $0.rootID == rootID } : everyone
            guard members.count >= (onlyGroup == nil ? 2 : 1) else { continue }
            guard !PathSafety.sanitizeComponent(c.label).isEmpty else { continue }     // still waiting for its name
            // A collection divided into chapters becomes a folder with folders in it. A file that is in its chapter's folder already
            // counts as being in the folder of the collection.
            let (chapters, paths) = store.chapterFolders(of: members, label: c.label)
            let place = home(for: members.map { f in
                var f = f
                let dir = (f.path as NSString).deletingLastPathComponent
                // Also when that chapter has another name by now, or is gone.
                if let home = made[dir] { f.path = home + "/" + f.name; return f }
                let inner = "/" + (chapters[f.id] ?? []).joined(separator: "/")
                if inner.count > 1, dir.hasSuffix(inner) { f.path = String(dir.dropLast(inner.count)) + "/" + f.name }
                return f
            }, root: root, label: c.label)
            var moved = 0
            for f in members {
                let folder = ([place.folder] + (chapters[f.id] ?? [])).joined(separator: "/")
                var base = (f.name as NSString).deletingPathExtension
                var renamed = false
                if rename, let s = spelled[f.id] ?? f.suggestedName, !s.isEmpty, s.caseInsensitiveCompare(base) != .orderedSame,
                   !(byModel.contains(f.id) && ClearNames.isClear(f.name, people: people)),
                   case let clean = PathSafety.sanitizeComponent(s), !clean.isEmpty {
                    base = clean; renamed = true
                }
                let ext = (f.name as NSString).pathExtension
                func candidate(_ n: Int) -> String {
                    let stem = n == 1 ? base : "\(base) \(n)"
                    return "\(folder)/\(ext.isEmpty ? stem : stem + "." + ext)"
                }
                var n = 1
                var dst = candidate(n)
                if dst == f.path { continue }     // already where it belongs
                while claimed.contains(dst.lowercased()) || (fm.fileExists(atPath: dst) && dst.lowercased() != f.path.lowercased()) {
                    n += 1; dst = candidate(n)
                }
                claimed.insert(dst.lowercased())
                // The per-file reason is only the part specific to this file; what the whole
                // folder has in common is recorded once, on the folder.
                var reason = (try? ClusterEngine.explainMembership(fileID: f.id, cluster: c, store: store, includeRationale: false)) ?? ""
                if renamed, let s = f.summary, !s.isEmpty { reason += (reason.isEmpty ? "" : " ") + "New name reflects its content: \(s)" }
                ops.append((f.id, f.path, dst, reason))
                briefs[f.id] = ClusterEngine.briefReason(fileID: f.id, cluster: c, store: store)
                if onlyGroup == nil, c.weakIDs.contains(f.id) || unsure.contains(c.id), !byHand.contains(f.id) { left.insert(f.id) }
                if let inside = chapters[f.id], !inside.isEmpty {
                    let path = paths[f.id] ?? []
                    for n in 1...inside.count where n <= path.count {
                        places[([place.folder] + inside.prefix(n)).joined(separator: "/")] = (place.folder, c.label, Array(path.prefix(n)))
                    }
                }
                if folder != place.folder, !folders.contains(where: { $0.folder == folder }) {
                    folders.append(PlanFolder(folder: folder, note: "A chapter of \(c.label).", existing: fm.fileExists(atPath: folder), groupLabel: ""))
                }
                moved += 1
            }
            if moved > 0 {
                let about = [c.description.isEmpty ? c.rationale : c.description, place.why].filter { !$0.isEmpty }.joined(separator: " ")
                if let i = folders.firstIndex(where: { $0.folder == place.folder }) {
                    // Two groups share a home folder: keep both reasons, each under its group's name.
                    if !folders[i].note.hasPrefix(folders[i].groupLabel + ": ") { folders[i].note = folders[i].groupLabel + ": " + folders[i].note }
                    folders[i].note += "\n" + c.label + ": " + about
                } else {
                    folders.append(PlanFolder(folder: place.folder, note: about, existing: place.existing, groupLabel: c.label))
                }
            }
        }
        if !places.isEmpty {
            try store.db.transaction { for (folder, p) in places { store.rememberChapterPlace(folder, home: p.home, label: p.label, path: p.path) } }
        }
        let id = try store.createPlan(rootID: rootID, ops: ops)
        try store.setBriefs(planID: id, briefs)
        if !left.isEmpty { try store.setApproved(opIDs: store.planOps(id).filter { left.contains($0.fileID) }.map(\.id), false) }
        try store.setPlanFolders(id, folders)
        return id
    }
}
