import Foundation

/// The core for a window that is not written in Swift: one line of JSON in, one line out. The window starts `sheaf-cli serve` and talks
/// to it through its own pipes, so no port is open and nothing else on the computer can ask.
///
///     {"id": 7, "do": "search", "text": "rent"}   →   {"id": 7, "ok": {"files": [...]}}   or   {"id": 7, "error": "in plain words"}
///
/// While files are read, lines without an id say how far it is: {"event": "reading", "done": 12, "total": 80, "file": "notes.txt"}.
/// Files are named by their number, never by a path from the window: a file that is not in the library cannot be asked for.
public final class LocalService: @unchecked Sendable {
    let store: Store
    let client: () async -> OllamaClient
    private let say: (String) -> Void
    private let lock = NSLock()
    private var busy = false
    private var stopNow = false
    private var watched = Set<String>(), lastNews = Date.distantPast, newsWaits = false
    private var questions: [String: CollectionDoubt?] = [:]
    /// A writing model on its way here.
    var getting: Task<Void, Error>?
    /// The folder the window shows, or nil for all of them.
    var scope: Int64?
    private var sureNames: [NameChecker.Candidate]?

    public init(store: Store, client: (() async -> OllamaClient)? = nil, say: @escaping (String) -> Void) {
        self.store = store; self.say = say
        self.client = client ?? { await AIConfig.makeClient(store: store) }
    }

    struct Refused: Error { let why: String }

    /// Reads one line, does it and answers. Lines may be handed over before earlier ones are done: a search does not wait for the reading.
    public func handle(_ line: String) async {
        guard let ask = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any], let id = ask["id"] as? Int else {
            return tell(["event": "unread", "error": "Not a line this version knows."])
        }
        do { tell(["id": id, "ok": try await answer(ask["do"] as? String ?? "", ask)]) }
        catch let e as Refused { tell(["id": id, "error": e.why]) }
        catch let e as OpRejected { tell(["id": id, "error": e.reason]) }
        catch { tell(["id": id, "error": "\((error as? AIError)?.description ?? error.localizedDescription)"]) }
    }

    func tell(_ o: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
        lock.lock(); defer { lock.unlock() }
        say(String(decoding: d, as: UTF8.self))
    }

    /// What changes the library or the disk happens one at a time.
    func alone<T>(_ work: () async throws -> T) async throws -> T {
        guard take() else { throw Refused(why: "Sheaf is still at work. Try again in a moment.") }
        defer { give() }
        return try await work()
    }
    private func take() -> Bool { lock.lock(); defer { lock.unlock() }; if busy { return false }; busy = true; return true }
    private func give() { lock.lock(); busy = false; stopNow = false; sureNames = nil; lock.unlock() }
    /// The names People shows, worked out once until something changes.
    var keptNames: [NameChecker.Candidate]? { get { lock.lock(); defer { lock.unlock() }; return sureNames } set { lock.lock(); sureNames = newValue; lock.unlock() } }
    /// Whether the person said to stop what is being done. It holds until that is over.
    var stopped: Bool { lock.lock(); defer { lock.unlock() }; return stopNow }
    func stop() { lock.lock(); stopNow = busy; lock.unlock() }

    /// True the first time a folder is asked about.
    func startsWatching(_ path: String) -> Bool { lock.lock(); defer { lock.unlock() }; return watched.insert(path).inserted }
    /// Many changes come at once when a folder is copied: the window hears of them together, when it has been quiet for two seconds.
    func somethingChanged() {
        lock.lock(); lastNews = Date(); let waits = newsWaits; newsWaits = true; lock.unlock()
        if !waits { hearLater() }
    }
    private func hearLater() {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let quiet = Date().timeIntervalSince(self.lastNews) >= 1.9 && !self.busy
            if quiet { self.newsWaits = false }
            self.lock.unlock()
            if quiet { self.tell(["event": "changed"]) } else { self.hearLater() }
        }
    }

    /// What Sheaf would ask about a collection, worked out once for the files and the name it has.
    func kept(question key: String, _ work: () -> CollectionDoubt?) -> CollectionDoubt? {
        lock.lock(); let known = questions[key]; lock.unlock()
        if let known { return known }
        let d = work()
        lock.lock(); questions[key] = .some(d); lock.unlock()
        return d
    }
    func forgetQuestions() { lock.lock(); questions = [:]; lock.unlock() }

    private func answer(_ what: String, _ a: [String: Any]) async throws -> [String: Any] {
        func number(_ k: String) throws -> Int64 {
            guard let n = (a[k] as? NSNumber)?.int64Value else { throw Refused(why: "“\(k)” is missing.") }
            return n
        }
        func text(_ k: String) throws -> String {
            guard let t = (a[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { throw Refused(why: "“\(k)” is missing.") }
            return t
        }
        switch what {
        case "state": return try state()
        case "add": return try await alone {
            var path = try text("path")
            var isDir: ObjCBool = false
            // A file that was dropped on the window stands for the folder it is in.
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue { path = URL(fileURLWithPath: path).deletingLastPathComponent().path }
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { throw Refused(why: "That folder is not there.") }
            return ["folder": try store.addRoot(path: path)]
        }
        case "remove": return try await alone { try store.removeRoot(try number("folder")); return try state() }
        case "losing": return ["collections": try store.ownCollections(with: try number("folder"))]
        case "check": return try await alone { try await check() }
        case "collection":
            let id = try number("collection")
            guard let c = try store.clusters().first(where: { $0.id == id }) else { throw Refused(why: "That collection is not there any more.") }
            let files = try store.files(ids: c.memberIDs)
            return ["id": c.id, "name": c.label, "about": c.description, "why": c.rationale,
                    "files": c.memberIDs.compactMap { files[$0] }.filter { !$0.missing && (scope == nil || $0.rootID == scope) }.map { f in short(f).merging(["loose": c.weakIDs.contains(f.id)]) { a, _ in a } }]
        case "file":
            guard let f = try store.file(try number("file")) else { throw Refused(why: "That file is not there any more.") }
            var o = short(f)
            o["path"] = f.path; o["text"] = try store.excerpt(fileID: f.id, maxChars: 4000)
            o["names"] = try store.entities(fileID: f.id).map { ["name": $0.name, "type": $0.type] }
            o["collection"] = try store.cluster(forFile: f.id)?.label
            return o
        case "search":
            let hits = try await SemanticSearch(store: store, ai: await client()).search(try text("text"), limit: 60)
            return ["files": hits.map { h in short(h.file).merging(["passage": String(h.passage.prefix(240)), "why": h.why, "weak": h.weak, "found": h.foundBy.map { $0.rawValue }.sorted(), "page": h.page ?? 0]) { a, _ in a } }]
        case "people":
            return ["people": try store.topEntities(limit: 400).filter { $0.entity.type == "person" }.prefix(80).map { ["id": $0.entity.id, "name": $0.entity.name, "files": $0.fileCount] as [String: Any] }]
        case "person":
            let files = try store.files(ids: try store.fileIDs(entityID: try number("person")))
            return ["files": files.values.filter { !$0.missing }.sorted { $0.mtime > $1.mtime }.map(short)]
        case "dates":
            return ["dates": try store.radar().compactMap { r in
                try store.file(r.fileID).map { ["file": r.fileID, "name": $0.name, "title": r.title, "line": r.headline, "at": Int(r.date.timeIntervalSince1970), "days": r.daysLeft()] as [String: Any] }
            }]
        case "rename": return try await alone { try store.renameCluster(try number("collection"), to: try text("name")); return try state() }
        case "plan": return try await alone {
            guard let root = try store.root(try number("folder")) else { throw Refused(why: "That folder is not there any more.") }
            return try plan(try Organizer(store: store).propose(rootID: root.id, rename: (a["rename"] as? NSNumber)?.boolValue ?? false))
        }
        case "keep": return try await alone {
            let on = a["on"] as? Bool ?? true
            try store.setApproved(opIDs: (a["moves"] as? [NSNumber] ?? []).map(\.int64Value), on)
            return try plan(try number("plan"))
        }
        case "move": return try await alone {
            let r = try FileOperator(store: store).apply(planID: try number("plan"))
            _ = try? store.followKeptFolders()
            return ["change": r.txID, "moved": r.moved, "skipped": r.skipped.map { ["name": ($0.op.src as NSString).lastPathComponent, "why": $0.reason] },
                    "putBack": r.rolledBack, "stuck": r.stuck].merging(r.error.map { ["problem": $0] } ?? [:]) { a, _ in a }
        }
        case "changes":
            return ["changes": try store.transactions().map { ["id": $0.id, "at": Int($0.createdAt), "state": $0.state, "moved": $0.moveCount, "trashed": $0.trashCount] as [String: Any] }]
        case "undo": return try await alone {
            let r = try FileOperator(store: store).rollback(txID: try number("change"))
            _ = try? store.followKeptFolders()
            return ["restored": r.restored, "problems": r.problems]
        }
        case "dispatch":
            let r = DispatchRequest.read(try text("text"), collections: try store.clusters().map { ($0.id, $0.label) })
            let found = await DispatchFinder(store: store, ai: await client()).find(r)
            return ["name": r.name, "usual": r.isUsual, "needs": found.map { d in
                ["title": d.need.title, "most": d.need.most, "files": d.files.prefix(12).map { f in short(f).merging(["picked": d.picked.contains(f.id)]) { a, _ in a } }] as [String: Any]
            }]
        case "makeDispatch": return try await alone {
            let items = try (a["files"] as? [[String: Any]] ?? []).map { i -> DispatchFolder.Item in
                guard let n = (i["file"] as? NSNumber)?.int64Value, let f = try store.file(n), !f.missing else { throw Refused(why: "One of the files is not there any more.") }
                return .init(path: f.path, name: i["name"] as? String)
            }
            let made = try DispatchFolder.make(items, name: try text("name"), in: URL(fileURLWithPath: try text("in"), isDirectory: true)) { store.leftOutFolders.append($0) }
            return ["path": made.path, "files": items.count]
        }
        default:
            if let r = try await more(what, Ask(a: a)) { return r }
            throw Refused(why: "This version of Sheaf does not know “\(what)”.")
        }
    }

    func short(_ f: FileRecord) -> [String: Any] {
        ["file": f.id, "name": f.name, "in": ((f.path as NSString).deletingLastPathComponent as NSString).lastPathComponent, "size": f.size, "at": Int(f.mtime), "kind": f.shownType ?? "", "read": f.status == .indexed]
    }

    func state() throws -> [String: Any] {
        let n = try store.counts(), files = try store.files(rootID: scope)
        let there = Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0) })
        var each: [Int64: Int] = [:]
        for f in scope == nil ? files : try store.files() { each[f.rootID, default: 0] += 1 }
        // One file is no collection, unless the person made it one.
        let known = try store.clusters(), mine = Set(store.madeByHand(known).map { $0.id })
        let books = known.map { c in (c, c.memberIDs.filter { there[$0] != nil }) }.filter { $0.1.count > (mine.contains($0.0.id) ? 0 : 1) && !$0.0.label.isEmpty }.sorted { $0.1.count > $1.1.count }
        let every = books.map { $0.0 }, cloths = store.cloths(for: every.map { $0.label }, outOf: 12), stamps = store.stamps()
        let taken = Set(books.flatMap { $0.1 })
        func look(_ i: Int, _ c: Cluster) -> [String: Any] {
            var o: [String: Any] = ["cloth": cloths[c.label.lowercased()] ?? i % 12, "mine": mine.contains(c.id), "about": c.description]
            // A name that suggests nothing gets no logo, so a shelf is not covered in the same mark.
            let guess = BookStamp.forName(c.label)
            if let s = stamps[c.label.lowercased()] ?? (guess == .wheat ? nil : guess) { o["stamp"] = s.rawValue }
            return o
        }
        return ["files": scope == nil ? n.total : files.count, "read": n.indexed, "waiting": n.pending, "failed": n.failed, "scope": scope.map { $0 as Any } ?? NSNull(), "loose": files.filter { $0.status == .indexed && !$0.missing && !taken.contains($0.id) }.count,
                "folders": try store.roots().map { ["id": $0.id, "name": $0.name, "path": $0.path, "files": each[$0.id] ?? 0] as [String: Any] },
                "collections": books.enumerated().map { i, b in look(i, b.0).merging(["id": b.0.id, "name": b.0.label, "files": b.1.count]) { _, x in x } }]
    }

    func plan(_ id: Int64) throws -> [String: Any] {
        let ops = try store.planOps(id), about = Dictionary(try store.planFolders(id).map { ($0.folder, $0) }, uniquingKeysWith: { a, _ in a })
        var order: [String] = [], inside: [String: [PlanOp]] = [:]
        for o in ops { let d = (o.dst as NSString).deletingLastPathComponent; if inside[d] == nil { order.append(d) }; inside[d, default: []].append(o) }
        let clashes = store.planClashes(ops), byPlace = clashes.isEmpty ? [:] : Dictionary(try store.files().filter { !$0.missing }.map { ($0.path.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        // Who has the name already: another file of this plan, or one that is in the folder. The window puts the two side by side.
        func holder(_ o: PlanOp) -> [String: Any]? {
            guard let c = clashes[o.id] else { return nil }
            let path: String, move: Int64?
            switch c.takenBy { case .plan(let p): path = p; move = ops.first { $0.src == p }?.id; case .folder(let p): path = p; move = nil }
            guard let f = byPlace[path.lowercased()], let mine = byPlace[o.src.lowercased()] else { return nil }
            return short(f).merging(["move": move ?? 0, "same": c.identical, "mine": short(mine)]) { x, _ in x }
        }
        return ["plan": id, "folders": order.map { d in
            ["path": d, "name": (d as NSString).lastPathComponent, "existing": about[d]?.existing ?? false, "why": about[d]?.note ?? "",
             "moves": inside[d]!.map { ["id": $0.id, "file": $0.fileID, "from": $0.src, "name": ($0.dst as NSString).lastPathComponent, "why": $0.brief, "on": $0.approved, "clash": clashes[$0.id]?.explanation ?? "", "other": holder($0) ?? [:]] as [String: Any] }] as [String: Any]
        }]
    }

    /// Looks for new and changed files, reads them and sorts them into collections.
    private func check() async throws -> [String: Any] {
        var added = 0, changed = 0, gone = 0, unread: [String] = []
        for r in try store.roots() {
            tell(["event": "looking", "folder": r.name])
            // A folder that cannot be read keeps everything it had.
            guard let s = try? Scanner(store: store).scan(root: r) else { unread.append(r.name); continue }
            added += s.added; changed += s.changed; gone += s.removed
        }
        let ai = await client(), indexer = Indexer(store: store, ai: ai)
        if await AIConfig.reconcileVectors(store: store, client: ai) > 0 { try RelationshipEngine(store: store).rebuildAll() }
        var last = Date.distantPast
        _ = try? store.followKeptFolders()
        let s = await indexer.indexPending(progress: { [self] p in
            // Ten times a second is all that an eye can follow.
            guard p.done == p.total || Date().timeIntervalSince(last) > 0.1 else { return }
            last = Date(); tell(["event": "reading", "done": p.done, "total": p.total, "file": p.current])
        }, isCancelled: { [weak self] in self?.stopped ?? true })
        if !s.touched.isEmpty || gone > 0 {
            tell(["event": "sorting"])
            await indexer.fillClusterVectors()
            try RelationshipEngine(store: store).update(fileIDs: s.touched)
            let engine = ClusterEngine(store: store, ai: ai)
            _ = try await engine.recluster()
            _ = await indexer.readPictures()
            if engine.photosNeedSorting { _ = try await engine.groupPhotos() }
        }
        return ["new": added, "changed": changed, "gone": gone, "unread": unread, "failed": s.failed]
    }
}
