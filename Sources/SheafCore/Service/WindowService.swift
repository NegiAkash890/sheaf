import Foundation

/// The rest of what a window can ask: everything the Mac app does with collections, files and folders. See LocalService for how it is asked.
extension LocalService {
    /// What came with a question.
    struct Ask {
        let a: [String: Any]
        func number(_ k: String) throws -> Int64 {
            guard let n = (a[k] as? NSNumber)?.int64Value else { throw Refused(why: "“\(k)” is missing.") }
            return n
        }
        func maybe(_ k: String) -> Int64? { (a[k] as? NSNumber)?.int64Value }
        func text(_ k: String) throws -> String {
            guard let t = (a[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { throw Refused(why: "“\(k)” is missing.") }
            return t
        }
        func words(_ k: String) -> [String] { a[k] as? [String] ?? [] }
        func numbers(_ k: String) -> [Int64] { (a[k] as? [NSNumber] ?? []).map { $0.int64Value } }
        func flag(_ k: String) -> Bool { (a[k] as? NSNumber)?.boolValue ?? false }
    }

    private func comparing(_ w: Writer) async -> OllamaClient {
        let c = await client()
        c.chatModel = w.model
        return c
    }

    func more(_ what: String, _ a: Ask) async throws -> [String: Any]? {
        if let r = try await aboutFolders(what, a) { return r }
        if let r = try await aboutCollections(what, a) { return r }
        if let r = try await aboutChapters(what, a) { return r }
        if let r = try await aboutFiles(what, a) { return r }
        if let r = try await aboutPlans(what, a) { return r }
        if let r = try await aboutScreens(what, a) { return r }
        return try await aboutTheRest(what, a)
    }

    private func book(_ id: Int64) throws -> Cluster {
        guard let c = try store.clusters().first(where: { $0.id == id }) else { throw Refused(why: "That collection is not there any more.") }
        return c
    }
    private func there(_ ids: [Int64]) throws -> [FileRecord] {
        let all = try store.files(ids: ids)
        return ids.compactMap { all[$0] }.filter { !$0.missing }
    }
    /// A change to the collections, with the number that takes it back.
    private func edit(_ work: () throws -> Void) async throws -> [String: Any] {
        try await alone {
            let before = try store.takeGroupSnapshot()
            try work()
            var r = try state()
            r["before"] = before
            return r
        }
    }

    // MARK: Folders

    private func aboutFolders(_ what: String, _ a: Ask) async throws -> [String: Any]? {
        switch what {
        case "library":
            // What is in a folder, as it stands on the disk. Without a folder: all files.
            let root = try a.maybe("folder").flatMap { try store.root($0) }
            let inside = a.words("in")
            let files = try store.files(rootID: root?.id).filter { !$0.missing }
            guard let root, !a.flag("all") else { return ["folders": [Any](), "files": files.sorted { $0.mtime > $1.mtime }.prefix(3000).map(short), "total": files.count] }
            var base = PathSafety.inside(root.path)
            for n in inside { base += n + "/" }
            var here: [FileRecord] = [], folders: [String: Int] = [:]
            for f in files where f.path.hasPrefix(base) {
                let rest = f.path.dropFirst(base.count)
                if let cut = rest.firstIndex(of: "/") { folders[String(rest[..<cut]), default: 0] += 1 } else { here.append(f) }
            }
            let names = folders.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            return ["folders": names.map { ["name": $0, "files": folders[$0] ?? 0] as [String: Any] },
                    "files": here.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map(short), "total": here.count]
        case "place":
            // Where a folder of the library is, for the window to open it. Never one outside.
            guard let root = try store.root(try a.number("folder")) else { throw Refused(why: "That folder is not there any more.") }
            let inside = a.words("in")
            guard inside.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("/") && !$0.contains("\\") }) else { throw Refused(why: "That folder is not there any more.") }
            let path = PathSafety.inside(root.path) + inside.joined(separator: "/")
            guard FileManager.default.fileExists(atPath: path) else { throw Refused(why: "That folder is not there any more.") }
            return ["path": path]
        case "leaveOut":
            return try await alone {
                store.leftOutFolders = a.words("folders")
                store.leftOutTypes = a.words("types").compactMap { ScanPolicy.fileType($0) }
                return settings()
            }
        case "watch":
            watch()
            return [:]
        default: return nil
        }
    }

    /// Tells the window when something changes in the added folders, so that it can look again. Folders added later are watched too.
    private func watch() {
        #if os(Windows)
        for r in (try? store.roots()) ?? [] where startsWatching(r.path) {
            WindowsRules.watch(r.path) { [weak self] in self?.somethingChanged() }
        }
        #endif
    }

    // MARK: Collections

    private func aboutCollections(_ what: String, _ a: Ask) async throws -> [String: Any]? {
        switch what {
        case "moveTo":
            let ids = a.numbers("files"), to = a.maybe("collection")
            guard !ids.isEmpty else { throw Refused(why: "No file was chosen.") }
            return try await edit {
                if let to { try store.move(fileIDs: ids, toCluster: try book(to).id) } else { try store.removeFromGroups(fileIDs: ids) }
                try store.recordCorrection(files: ids.count)
            }
        case "newCollection":
            let ids = a.numbers("files"), name = try a.text("name")
            guard !ids.isEmpty else { throw Refused(why: "No file was chosen.") }
            return try await edit { _ = try store.createGroup(label: name, fileIDs: ids) }
        case "merge":
            let from = try book(try a.number("collection")), into = try book(try a.number("into"))
            guard from.id != into.id else { throw Refused(why: "That is the same collection.") }
            return try await edit { try store.mergeCluster(from.id, into: into.id, name: into.label) }
        case "takeBack":
            return try await alone { try store.restoreGroupSnapshot(try a.number("before")); return try state() }
        case "questions":
            let list = try store.clusters().filter { !$0.label.isEmpty && $0.memberIDs.count > 1 }
            let engine = ClusterEngine(store: store, ai: await client()), used = Set(list.map { $0.label.lowercased() })
            var out: [[String: Any]] = []
            for c in list {
                let key = "\(c.label)|\(c.memberIDs.sorted().map(String.init).joined(separator: ","))"
                let d = kept(question: key) { engine.doubt(about: c, used: used) }
                switch d {
                case .together?: out.append(["collection": c.id, "asks": "together", "ideas": [String]()])
                case .name(let ideas)?: out.append(["collection": c.id, "asks": "name", "ideas": ideas])
                case nil: break
                }
            }
            return ["questions": out]
        case "settle":
            let c = try book(try a.number("collection"))
            return try await alone {
                if a.a["asks"] as? String == "together" { store.keepTogether(c.label) } else { store.keepName(c.label) }
                forgetQuestions()
                return try state()
            }
        case "copies":
            let c = try book(try a.number("collection")), sets = store.copies(among: try there(c.memberIDs))
            return ["sets": sets.map { s in ["exact": s.exact, "files": s.files.map { f in short(f).merging(["spare": s.spare.contains(f.id)]) { x, _ in x } }] as [String: Any] }]
        case "keepCopies":
            let c = try book(try a.number("collection")), mine = Set(a.numbers("files"))
            return try await alone {
                store.keepCopies(store.copies(among: try there(c.memberIDs)).filter { Set($0.files.map { $0.id }) == mine })
                return [:]
            }
        case "canvas":
            let c = try book(try a.number("collection")), files = Array(try there(c.memberIDs).prefix(24))
            let links = PassageLinker.load(store: store, fileIDs: files.map { $0.id })
            func end(_ p: Passage) -> [String: Any] { ["file": p.fileID, "page": p.page, "line": p.line, "from": p.start, "length": p.length] }
            return ["name": c.label, "files": files.map(short), "of": c.memberIDs.count,
                    "links": links.prefix(160).map { l in ["kind": l.kind.rawValue, "title": l.kind.title, "label": l.label, "why": l.why, "a": end(l.a), "b": end(l.b)] as [String: Any] }]
        case "graph": return try graph()
        default: return nil
        }
    }

    private func graph() throws -> [String: Any] {
        let books = try store.clusters().filter { !$0.label.isEmpty && $0.memberIDs.count > 1 }
        let scope = Set(try store.files().filter { $0.status == .indexed && !$0.missing }.map { $0.id })
        let pinned = Set(try store.pins().keys)
        let g = GraphInsights(relationships: try store.allRelationships(), clusters: books, scope: scope, pinned: pinned,
                              dismissed: store.dismissedSuggestions().union(store.leftOutOfCollections()))
        let links = g.groupLinks.sorted { $0.strength > $1.strength }.prefix(120)
        var names: [Int64: String] = [:]
        for c in books { names[c.id] = c.label }
        return ["collections": books.map { ["id": $0.id, "name": $0.label, "files": g.groupSize[$0.id] ?? $0.memberIDs.count] as [String: Any] },
                "links": links.map { l -> [String: Any] in
                    let shared = (g.groupNames[Pair(l.a, l.b)] ?? []).prefix(4).map { $0.name }
                    return ["a": l.a, "b": l.b, "strength": l.strength, "ties": l.links, "names": Array(shared)]
                },
                "misplaced": try g.misplaced.prefix(12).compactMap { m -> [String: Any]? in
                    guard let f = try store.file(m.fileID), let to = names[m.to] else { return nil }
                    return short(f).merging(["to": m.to, "toName": to]) { x, _ in x }
                },
                "alone": try store.files(ids: Array(g.unconnected.prefix(60))).values.sorted { $0.name < $1.name }.map(short), "aloneCount": g.unconnected.count,
                "loose": scope.filter { g.groupOf[$0] == nil }.count]
    }

    // MARK: Chapters

    private func aboutChapters(_ what: String, _ a: Ask) async throws -> [String: Any]? {
        guard ["contents", "divide", "leaveWhole", "putIn", "newChapter", "renameChapter", "removeChapter"].contains(what) else { return nil }
        let c = try book(try a.number("collection")), path = a.words("path")
        switch what {
        case "contents":
            let files = try there(c.memberIDs).filter { scope == nil || $0.rootID == scope }
            let lines = Chapters.contents(files.map { $0.id }, facts: store.facts(of: files), book: store.arrangedBook(c.label, files: files))
            let own = store.chapterBook(c.label).own
            return ["chapters": lines.map { l -> [String: Any] in
                let ways = l.choices.map { w -> [String: Any] in
                    ["by": w.facet.rawValue, "title": w.facet.title, "unsorted": w.unsorted, "parts": w.parts.prefix(8).map { ["name": $0.name, "files": $0.count] as [String: Any] }]
                }
                return ["path": l.path, "title": l.title, "files": l.files, "total": l.total, "rest": l.leftOver, "by": l.by?.rawValue ?? "", "ways": ways, "divided": l.divided, "asks": l.asks, "own": own.contains(l.path)]
            }]
        case "divide":
            let by = (a.a["by"] as? String).flatMap { Facet(rawValue: $0) }
            return try await chapters(c) { $0.divide(path, by: by) }
        case "leaveWhole":
            return try await alone {
                var b = store.chapterBook(c.label)
                b.plan.change(path) { $0.settled = true }
                store.saveChapterBook(b, for: c.label)
                return try state()
            }
        case "putIn":
            let ids = a.numbers("files"), mine = Set(c.memberIDs)
            return try await chapters(c, joining: ids.filter { !mine.contains($0) }) { b in for id in ids { b.placed[id] = path } }
        case "newChapter":
            let name = PathSafety.sanitizeComponent(try a.text("name")), ids = a.numbers("files")
            guard !name.isEmpty else { throw Refused(why: "A chapter cannot have that name.") }
            return try await chapters(c) { b in
                let new = path + [name]
                if !b.own.contains(new) { b.own.append(new) }
                for id in ids { b.placed[id] = new }
            }
        case "renameChapter":
            let name = PathSafety.sanitizeComponent(try a.text("name"))
            guard !name.isEmpty, !path.isEmpty else { throw Refused(why: "A chapter cannot have that name.") }
            return try await chapters(c) { b in b.titles[ChapterBook.key(path)] = name == path.last ? nil : name }
        default:
            return try await chapters(c) { b in
                b.own.removeAll { $0.starts(with: path) }
                b.placed = b.placed.filter { !$0.value.starts(with: path) }
            }
        }
    }
    /// Every change to the inside of a collection, as the Mac app makes it: to what is on the screen, with one way back.
    private func chapters(_ c: Cluster, joining: [Int64] = [], _ change: (inout ChapterBook) -> Void) async throws -> [String: Any] {
        try await edit {
            let before = store.chapterBook(c.label)
            var b = store.arrangedBook(c.label, files: try there(c.memberIDs))
            change(&b)
            if !joining.isEmpty { try store.move(fileIDs: joining, toCluster: c.id) }
            store.saveChapterBook(b, for: c.label)
            try store.keepArranged(c, before: before, now: b)
        }
    }

    // MARK: Files

    private func aboutFiles(_ what: String, _ a: Ask) async throws -> [String: Any]? {
        switch what {
        case "ideas":
            // Names for files, to take, change or leave. For a collection: those whose names say nothing, or else all of them.
            var files = try there(a.numbers("files")), label = ""
            if let id = a.maybe("collection") {
                let c = try book(id); label = c.label
                if files.isEmpty { files = try there(c.memberIDs); let w = ClearerNames.waiting(files); if !w.isEmpty { files = w } }
            }
            let ideas = await ClearerNames(store: store).ideas(for: Array(files.prefix(200)), label: label, ai: await writer())
            return ["names": ideas.map { ["file": $0.id, "old": $0.oldName, "name": $0.name, "told": $0.told] as [String: Any] }]
        case "renameFiles":
            let names = (a.a["names"] as? [[String: Any]] ?? []).compactMap { n -> (fileID: Int64, name: String)? in
                guard let f = (n["file"] as? NSNumber)?.int64Value, let s = n["name"] as? String else { return nil }
                return (fileID: f, name: s)
            }
            return try await alone {
                let all = try FileOperator(store: store).rename(names), good = all.filter { !$0.rolledBack && $0.moved > 0 }
                _ = try? store.followKeptFolders()
                return ["changes": good.map { $0.txID }, "renamed": good.reduce(0) { $0 + $1.moved }, "putBack": all.contains { $0.rolledBack },
                        "skipped": all.flatMap { $0.skipped }.map { ["name": ($0.op.src as NSString).lastPathComponent, "why": $0.reason] }]
            }
        case "trash":
            let files = try there(a.numbers("files"))
            guard !files.isEmpty else { throw Refused(why: "Those files are not there any more.") }
            return try await alone {
                let r = try FileOperator(store: store).trash(fileIDs: files.map { $0.id }, seen: files)
                return ["change": r.txID, "trashed": r.trashed, "problems": r.problems]
            }
        case "similar":
            let id = try a.number("file")
            let hits = try SemanticSearch(store: store, ai: await client()).similar(to: id, limit: 8)
            return ["files": hits.map { h in short(h.file).merging(["why": h.why]) { x, _ in x } }]
        case "about":
            // What is beside a file: why it is in its collection, who is in it, where it came from.
            guard let f = try store.file(try a.number("file")) else { throw Refused(why: "That file is not there any more.") }
            var o: [String: Any] = ["source": f.source ?? "", "suggested": f.suggestedName ?? "", "summary": f.summary ?? "", "how": f.extractMethod ?? "", "problem": f.error ?? ""]
            o["names"] = try store.entities(fileID: f.id).filter { $0.type != "none" }.prefix(24).map { ["id": $0.id, "name": $0.name, "type": $0.type] as [String: Any] }
            if let c = try store.cluster(forFile: f.id) {
                o["collection"] = ["id": c.id, "name": c.label]
                o["why"] = store.taughtReason(fileID: f.id, label: c.label) ?? ClusterEngine.briefReason(fileID: f.id, cluster: c, store: store)
                o["loose"] = c.weakIDs.contains(f.id)
            }
            return o
        case "picked": try? store.recordPick(query: try a.text("text"), fileID: try a.number("file")); return [:]
        case "readAgain":
            return try await alone {
                if let id = a.maybe("file") { try store.requeue(fileID: id) } else { _ = try store.markReadablePending() }
                return [:]
            }
        default: return nil
        }
    }

    // MARK: Plans and history

    private func aboutPlans(_ what: String, _ a: Ask) async throws -> [String: Any]? {
        switch what {
        case "gather":
            // One folder for everything in a collection, where most of its files are.
            let c = try book(try a.number("collection"))
            return try await alone {
                var count: [Int64: Int] = [:]
                for f in try there(c.memberIDs) { count[f.rootID, default: 0] += 1 }
                guard let root = count.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key else { throw Refused(why: "Those files are not there any more.") }
                return try plan(try Organizer(store: store).propose(rootID: root, rename: false, onlyGroup: c.id))
            }
        case "renameFolder":
            let p = try a.number("plan")
            return try await alone { try store.renamePlanFolder(planID: p, folder: try a.text("path"), to: try a.text("name")); return try plan(p) }
        case "renameMove":
            let p = try a.number("plan")
            return try await alone { try store.renamePlanOp(opID: try a.number("move"), to: try a.text("name")); return try plan(p) }
        case "sendTo":
            // Moves of a plan to another of its folders, or to a new one beside them.
            let p = try a.number("plan")
            guard let about = try store.plan(p), let root = try store.root(about.rootID) else { throw Refused(why: "That plan is not there any more.") }
            let to: String
            if let given = a.a["path"] as? String, try store.planFolders(p).contains(where: { $0.folder == given }) { to = given }
            else {
                let clean = PathSafety.sanitizeComponent(try a.text("name"))
                guard !clean.isEmpty else { throw Refused(why: "A folder cannot have that name.") }
                to = PathSafety.inside(root.path) + clean
            }
            return try await alone { _ = try store.retarget(opIDs: a.numbers("moves"), toFolder: to); return try plan(p) }
        case "change":
            let tx = try a.number("change"), op = FileOperator(store: store)
            return ["files": try store.journal(txID: tx).filter { $0.op == "move" || $0.op == "trash" }.map { e -> [String: Any] in
                ["entry": e.id, "name": (e.src as NSString).lastPathComponent, "now": (e.dst as NSString).lastPathComponent,
                 "from": ((e.src as NSString).deletingLastPathComponent as NSString).lastPathComponent,
                 "to": e.op == "trash" ? "Recycle Bin" : ((e.dst as NSString).deletingLastPathComponent as NSString).lastPathComponent,
                 "trash": e.op == "trash", "state": e.state, "can": op.canPutBack(e)]
            }]
        case "putBack":
            return try await alone {
                let ok = try FileOperator(store: store).putBack(txID: try a.number("change"), entryID: try a.number("entry"))
                _ = try? store.followKeptFolders()
                guard ok else { throw Refused(why: "That file cannot be put back any more.") }
                return [:]
            }
        default: return nil
        }
    }

    // MARK: Names, settings and models

    func settings() -> [String: Any] {
        ["leftOut": store.leftOutFolders, "types": store.leftOutTypes, "code": store.setting("skipCodeFiles") != "0", "projects": store.setting("lookInsideProjects") == "1",
         "detailed": store.setting("collectionDetail") == "detailed", "skipped": store.skippedFolders().count, "readsPDF": TextExtractor.readsPDF, "readsPictures": readsPictures,
         "lessons": store.lessons().map { ["id": $0.id, "text": $0.text] }]
    }
    private var readsPictures: Bool {
        #if PORTABLE
        return PlainPictures.reader != nil
        #else
        return true
        #endif
    }
    /// The writing model, when one is there.
    private func writer() async -> OllamaClient? {
        let c = await client()
        if c.chatModel == AppleModel.name { return c }          // the one that comes with the computer
        guard !c.chatModel.isEmpty, let all = try? await c.installedModels(), OllamaClient.has(c.chatModel, in: all) else { return nil }
        return c
    }

    private func aboutTheRest(_ what: String, _ a: Ask) async throws -> [String: Any]? {
        switch what {
        case "numbers":
            let m = store.metrics(), d = store.duplicates(rootID: nil)
            return ["files": m.total, "searchable": m.searchable, "new": m.newThisWeek, "freed": m.freedBytes, "copies": d.extraCopies, "copiesSize": d.bytes, "names": m.nameCounts]
        case "usual": return ["occasions": DispatchRequest.occasions]
        case "settings": return settings()
        case "set":
            let key = try a.text("key"), on = a.flag("on")
            return try await alone {
                switch key {
                case "code": store.setSetting("skipCodeFiles", on ? "1" : "0")
                case "projects": store.setSetting("lookInsideProjects", on ? "1" : "0")
                case "detailed": store.setSetting("collectionDetail", on ? "detailed" : "broad")
                default: throw Refused(why: "This version of Sheaf does not know that setting.")
                }
                return settings()
            }
        case "sortAgain":
            return try await alone {
                let engine = ClusterEngine(store: store, ai: await client())
                tell(["event": "sorting"])
                _ = try await engine.recluster()
                return try state()
            }
        case "forget":
            return try await alone {
                if let id = a.a["lesson"] as? String { for l in store.lessons() where l.id == id { try store.forget(l) } } else { try store.forgetEverythingLearned() }
                return settings()
            }
        case "writers":
            let c = OllamaClient()
            let all = (try? await c.installedModels()) ?? [], running = await c.isRunning(), now = await client()
            return ["running": running, "own": AppleModel.name, "chosen": now.chatModel == AppleModel.name || OllamaClient.has(now.chatModel, in: all) ? now.chatModel : "",
                    "writers": ModelTier.allCases.map { ["model": $0.model, "title": $0.label, "size": $0.size, "note": $0.note, "here": OllamaClient.has($0.model, in: all)] as [String: Any] }]
        case "chooseWriter":
            let model = try a.text("model")
            guard model == AIConfig.nobody || model == AppleModel.name || ModelTier.allCases.contains(where: { $0.model == model }) else { throw Refused(why: "This version of Sheaf does not know that model.") }
            store.setSetting("chatModel", model)
            return [:]
        case "getWriter":
            let model = try a.text("model")
            guard ModelTier.allCases.contains(where: { $0.model == model }) else { throw Refused(why: "This version of Sheaf does not know that model.") }
            let work = Task { try await OllamaClient().pull(model) { [weak self] done, _ in self?.tell(["event": "getting", "done": done ?? 0]) } }
            getting = work
            defer { getting = nil }
            do { try await work.value } catch { throw Refused(why: work.isCancelled ? "Stopped. It goes on from here next time." : (error as? AIError)?.description ?? error.localizedDescription) }
            if !a.flag("only") { store.setSetting("chatModel", model) }
            return [:]
        case "compareWriters":
            // Two of them name a few files. Nothing is saved, and the window is told who wrote which, so that it can say so at the end.
            func who(_ k: String) throws -> Writer {
                let model = try a.text(k)
                guard let w = Writer.allCases.first(where: { $0.model == model }) else { throw Refused(why: "This version of Sheaf does not know that model.") }
                return w
            }
            let one = try who("one"), two = try who("two")
            return try await alone {
                let found = await NameComparison(store: store).run((one, await comparing(one)), (two, await comparing(two)),
                                                                   progress: { [weak self] p in self?.tell(["event": "comparing", "done": p]) }, isCancelled: { [weak self] in self?.stopped ?? true })
                if stopped { throw Refused(why: "Stopped.") }
                return ["choices": found.map { c in ["file": c.id, "name": c.fileName, "first": ["by": c.first.writer.model, "name": c.first.name], "second": ["by": c.second.writer.model, "name": c.second.name]] as [String: Any] }]
            }
        case "suggestName":
            // The name that was picked is the one Organise will suggest for this file.
            guard let f = try store.file(try a.number("file")) else { throw Refused(why: "That file is not there any more.") }
            try store.saveSuggestedName(fileID: f.id, try a.text("name"), source: "you")
            return [:]
        case "betterNames":
            guard let ai = await writer() else { throw Refused(why: "There is no writing model yet. Get one in Settings.") }
            return try await alone {
                let engine = ClusterEngine(store: store, ai: ai)
                _ = try engine.dropGivenNames()
                _ = try await engine.nameUnnamed(progress: { [weak self] done, total in self?.tell(["event": "naming", "done": done, "total": total]) }, isCancelled: { [weak self] in self?.stopped ?? true })
                return try state()
            }
        case "stop": stop(); getting?.cancel(); return [:]
        default: return nil
        }
    }
}
