import Foundation
import SheafCore

struct CLI {
    let store: Store

    func run(_ cmd: String, _ a: [String]) async throws {
        switch cmd {
        case "add-root":
            guard let p = a.first else { fail("add-root <path>") }
            let id = try store.addRoot(path: p)
            print("root \(id): \(p)")
        case "scan":
            for r in try store.roots() {
                guard let s = try? Scanner(store: store).scan(root: r, topLevelOnly: a.contains("--top-level")) else {
                    print("could not read \(r.path), its files are left as they were"); continue
                }
                print("scanned \(r.path): +\(s.added) ~\(s.changed) =\(s.unchanged) -\(s.removed), stayed out of \(s.skippedFolders) project/dependency folders")
            }
        case "files":
            for f in try store.files() {
                print("\(f.id)\t\(f.status.rawValue)\t\(f.size)\t\(f.path)")
            }
        case "status":
            let c = try store.counts()
            print("files \(c.total) indexed \(c.indexed) pending \(c.pending) failed \(c.failed)")
        case "models":
            let ai = await AIConfig.makeClient(store: store)
            print("ollama running: \(await ai.isRunning())")
            print("installed: \((try? await ai.installedModels()) ?? [])")
            print("embedding: \(ai.embedModel)  reasoning: \(ai.chatModel)")
        case "rescan-all":
            // Queues every file to be read again (nothing on disk is touched); run `index` afterwards.
            print("queued \(try store.markAllPending()) files")
        case "index":
            #if PORTABLE
            openEyes()
            FullSpeed.on()
            #endif
            let ai = await AIConfig.makeClient(store: store)
            if ProcessInfo.processInfo.environment["SHEAF_EMBED_MODEL"] == nil {
                let n = await AIConfig.reconcileVectors(store: store, client: ai)
                if n > 0 { print("another reader: the vectors of \(n) files were made again"); try RelationshipEngine(store: store).rebuildAll() }
            }
            store.setSetting("summariseEverything", a.contains("--thorough") ? "1" : "0")
            let t0 = Date()
            let s = await Indexer(store: store, ai: ai).indexPending(progress: { p in
                if !p.current.isEmpty { print("[\(p.done + 1)/\(p.total)] \(p.current)") }
            })
            Stage.report.forEach { print($0) }
            print(String(format: "looking at pictures %.0fs, reading %.0fs, embedding %.0fs", s.lookSeconds, s.readSeconds, s.embedSeconds))
            for x in s.slowest.sorted(by: { $0.seconds > $1.seconds }).prefix(6) { print(String(format: "  slow: %.1fs  %@", x.seconds, x.name)) }
            print("of which identical copies reused: \(s.reusedCopies), known by name only: \(s.nameOnly)")
            print("indexed \(s.indexed), failed \(s.failed) in \(String(format: "%.1f", Date().timeIntervalSince(t0)))s\(s.firstError.map { " first error: \($0)" } ?? "")")
            let t1 = Date()
            try await afterIndex(touched: s.touched, ai: ai)
            print("relationships + groups in \(Int(Date().timeIntervalSince(t1)))s; files with a model summary: \(try store.deepCount())")
            let t2 = Date(), seen = await Indexer(store: store, ai: ai).readPictures()
            if seen > 0 { print(String(format: "photos looked at: %d in %.1fs", seen, Date().timeIntervalSince(t2))) }
            let engine = ClusterEngine(store: store, ai: ai)
            if engine.photosNeedSorting { let t3 = Date(), n = try await engine.groupPhotos(); print(String(format: "photos sorted into collections: %d in %.1fs", n, Date().timeIntervalSince(t3))) }
        case "show":
            for f in try store.files() where a.isEmpty || a.contains(String(f.id)) {
                print("#\(f.id) \(f.name) [\(f.status.rawValue), \(f.extractMethod ?? "-")]")
                print("   type: \(f.docType ?? "-")")
                print("   summary: \(f.summary ?? "-")")
                print("   topics: \(f.topics.joined(separator: "; "))")
                print("   entities: \(try store.entities(fileID: f.id).map { "\($0.name) (\($0.type))" }.joined(separator: ", "))")
                print("   suggested name: \(f.suggestedName ?? "-")")
                if let e = f.error { print("   error: \(e)") }
            }
        case "search":
            let ai = await AIConfig.makeClient(store: store)
            let q = a.joined(separator: " ")
            print("query: \(q)")
            let engine = SemanticSearch(store: store, ai: ai)
            let hits = try await engine.search(q, limit: 5)
            for h in hits {
                print(String(format: "  %.3f  %@  — %@  [z %.1f%@%@]", h.score, h.file.name, String(h.passage.prefix(90)).replacingOccurrences(of: "\n", with: " "),
                             h.z ?? -9, h.nameMatch ? " name" : "", (h.why.contains("contains") ? " words" : "") + (h.weak ? " HELD BACK" : "")))
            }
            let things = try engine.things(for: q, hits: hits)
            if !things.isEmpty { print("  related: " + things.map { "\($0.name) [\($0.detail), \($0.fileCount)]" }.joined(separator: " · ")) }
        case "search-eval":
            // search-eval <queries.json>: runs every query once and prints the top five file names
            // for each as one JSON line, so a script can score ranking quality without a model
            // reload per query.
            guard let path = a.first, let data = FileManager.default.contents(atPath: path),
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let queries = obj["queries"] as? [Any] else { fail("search-eval <queries.json>") }
            let ai = await AIConfig.makeClient(store: store)
            let engine = SemanticSearch(store: store, ai: ai)
            for item in queries {
                guard let q = (item as? [String: Any])?["q"] as? String ?? (item as? [Any])?.first as? String else { continue }
                let t0 = Date()
                let hits = try await engine.search(q, limit: 5)
                let line: [String: Any] = ["q": q, "top": hits.map { $0.file.name }, "scores": hits.map { ($0.score * 1000).rounded() / 1000 }, "z": hits.map { (($0.z ?? -9) * 10).rounded() / 10 },
                                           "lexical": hits.map { $0.exact || $0.nameMatch || $0.why.contains("contains") },
                                           "ms": Int(Date().timeIntervalSince(t0) * 1000)]
                if let j = try? JSONSerialization.data(withJSONObject: line), let t = String(data: j, encoding: .utf8) { print(t) }
            }
        case "thing":
            let ai = await AIConfig.makeClient(store: store)
            let engine = SemanticSearch(store: store, ai: ai)
            let q = a.joined(separator: " ")
            guard let t = try engine.things(for: q, hits: []).first else { print("nothing called \(q)"); return }
            print("\(t.name) [\(t.detail)] — \(t.fileCount) files")
            for h in try engine.files(for: t) { print("  \(h.file.name) — \(h.why)") }
        case "similar":
            guard let id = a.first.flatMap({ Int64($0) }), let f = try store.file(id) else { fail("similar <file id>") }
            print("similar to \(f.name):")
            for h in try SemanticSearch(store: store, ai: OllamaClient()).similar(to: id, limit: 6) { print("  \(h.file.name) — \(h.why)") }
        default:
            try await more(cmd, a)
        }
    }

    func afterIndex(touched: [Int64], ai: OllamaClient) async throws {
        guard !touched.isEmpty else { return }
        await Indexer(store: store, ai: ai).fillClusterVectors()
        let t0 = Date()
        try RelationshipEngine(store: store).update(fileIDs: touched)
        let engine = ClusterEngine(store: store, ai: ai)
        if ProcessInfo.processInfo.environment["SHEAF_TIMES"] == "1" {
            var last = Date()
            print("SORT | links made | \(Int(last.timeIntervalSince(t0) * 1000)) ms")
            engine.stage = { print("SORT | \($0) | \(Int(Date().timeIntervalSince(last) * 1000)) ms"); last = Date() }
        }
        let cs = try await engine.recluster()
        engine.stage?("the rest")
        print("relationships: \(try store.allRelationships().count), groups: \(cs.count)")
    }

    func more(_ cmd: String, _ a: [String]) async throws {
        switch cmd {
        case "sims":
            let v = try store.fileVectors()
            var all: [Float] = []
            for i in 0..<v.count { for j in (i + 1)..<max(v.count, i + 1) where j < v.count { all.append(VectorMath.dot(v[i].vector, v[j].vector)) } }
            all.sort()
            guard !all.isEmpty else { return }
            let q = { (p: Double) in all[min(all.count - 1, Int(Double(all.count) * p))] }
            print(String(format: "pairs %d  min %.2f  p25 %.2f  p50 %.2f  p75 %.2f  p90 %.2f  p95 %.2f  max %.2f", all.count, all[0], q(0.25), q(0.5), q(0.75), q(0.9), q(0.95), all[all.count - 1]))
        case "remove-root":
            guard let id = rest.first.flatMap({ Int64($0) }) else { fail("usage: remove-root <root id>") }
            try store.removeRoot(id)
            print("removed root \(id); files left: \(try store.files().count)")
        case "relink":
            // Recomputes every relationship with the current rules, then regroups. Group names are kept where groups survive.
            let ai = await AIConfig.makeClient(store: store)
            try RelationshipEngine(store: store).rebuildAll()
            let cs = try await ClusterEngine(store: store, ai: ai).recluster()
            print("relationships: \(try store.allRelationships().count), groups: \(cs.count)")
        case "describe-photos":
            let ids = try store.undescribedImages()
            for id in ids { try store.requeue(fileID: id) }
            print("queued \(ids.count) photos")
        case "regroup":
            let ai = await AIConfig.makeClient(store: store)
            let cs = try await ClusterEngine(store: store, ai: ai).recluster()
            print("groups: \(cs.count)")
        case "kind":
            // What the writing model in use takes each name for: `kind "Riya Kapoor" Pune`.
            let v = EntityVerifier(store: store, ai: await AIConfig.makeClient(store: store))
            for n in a { print("\(n)\t\(await v.ask(n) ?? "-")") }
        case "serve":
            // The core for a window of its own: a line of JSON in, a line of JSON out. See LocalService.
            #if PORTABLE
            openEyes()
            FullSpeed.on()
            #endif
            let service = LocalService(store: store) { print($0); fflush(stdout) }
            _ = try? FileOperator(store: store).recoverInterrupted()
            await withTaskGroup(of: Void.self) { g in while let line = readLine() { if !line.isEmpty { g.addTask { await service.handle(line) } } } }
        case "names-in":
            // The people, places and organisations found in each text of a folder, one line of JSON a file.
            guard let dir = a.first else { fail("names-in <folder>") }
            for n in try FileManager.default.contentsOfDirectory(atPath: dir).sorted() {
                let t = TextExtractor.extract(path: dir + "/" + n, uti: nil, size: 1).text
                let found = EntityRecognizer.recognize(t, limit: 60).map { [$0.type, $0.name] }.sorted { $0.joined() < $1.joined() }
                let line: [String: Any] = ["file": n, "names": found, "words": SemanticSearch.words(String(t.prefix(1500)))]
                print(String(decoding: try JSONSerialization.data(withJSONObject: line, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self))
            }
        #if PORTABLE
        case "reader-pace":
            // For the benchmarks: how many texts of a folder the small model reads a second, each way it can, and how alike the answers are.
            guard let dir = a.first, let m = WordReader.shared?.model else { fail("reader-pace <folder>") }
            let texts = try FileManager.default.contentsOfDirectory(atPath: dir).sorted().compactMap { try? String(contentsOfFile: dir + "/" + $0, encoding: .utf8) }.filter { !$0.isEmpty }.prefix(200).map { $0 }
            guard !texts.isEmpty else { fail("no texts there") }
            var first: [[Float]] = []
            print("\(texts.count) texts, \(ProcessInfo.processInfo.activeProcessorCount) threads")
            for (most, workers) in [(0, 3), (1, 6), (3, 1), (3, 6)] {
                m.way = most; m.workers = workers
                m.rest(); _ = m.read(Array(texts.prefix(4)))
                var best = Double.infinity, got: [[Float]] = []
                for _ in 0..<2 { let t = DispatchTime.now().uptimeNanoseconds; got = m.read(texts); best = min(best, Double(DispatchTime.now().uptimeNanoseconds - t) / 1e9) }
                if first.isEmpty { first = got }
                let alike = zip(first, got).map { VectorMath.dot($0, $1) }
                print(String(format: "way %d, %d workers: %.2f s, %.0f texts a second, alike %.5f at least, %.5f on average", most, workers, best, Double(texts.count) / best, alike.min() ?? 0, alike.reduce(0, +) / Float(alike.count)))
            }
        #endif
        case "make-room":
            // What the app does by itself after an update: vectors packed, a copy of the library as it was, the file written anew.
            let n = store.packOldVectors()
            print("vectors packed: \(n), file written anew: \(store.giveBackSpace())")
        case "dispatch":
            // What a dispatch folder would hold. Nothing is copied.
            let r = DispatchRequest.read(a.joined(separator: " "), collections: try store.clusters().map { ($0.id, $0.label) })
            print("\(r.name)\(r.isUsual ? " (the usual papers)" : "")")
            for d in await DispatchFinder(store: store, ai: await AIConfig.makeClient(store: store)).find(r) {
                print("\(d.need.title), up to \(d.need.most): \(d.picked.count) of \(d.files.count)")
                for f in d.files.prefix(12) { print("  \(d.picked.contains(f.id) ? "x" : "-") \(f.name)") }
            }
        case "name-again":
            // As "Name the collections again" in Settings: new names from the writing model in use. Names typed by hand stay.
            let ai = await AIConfig.makeClient(store: store), engine = ClusterEngine(store: store, ai: ai), t0 = Date()
            let n = try engine.dropGivenNames()
            _ = try await engine.nameUnnamed()
            print("\(n) collections named by \(ai.chatModel) in \(Int(Date().timeIntervalSince(t0))) s")
        case "rebuild":
            let ai = await AIConfig.makeClient(store: store)
            try RelationshipEngine(store: store).rebuildAll()
            try store.db.run("DELETE FROM clusters")
            let cs = try await ClusterEngine(store: store, ai: ai).recluster()
            print("relationships: \(try store.allRelationships().count), groups: \(cs.count)")
        case "time-grouping":
            // Developer aid for scale tests: how long connections and grouping take (no naming) on this library.
            let t0 = Date()
            try RelationshipEngine(store: store).rebuildAll()
            let t1 = Date()
            let files = Dictionary(uniqueKeysWithValues: try store.files().filter { $0.status == .indexed }.map { ($0.id, $0) })
            let plain = RelationshipEngine.combinedEdges(try store.allRelationships().filter { files[$0.a] != nil && files[$0.b] != nil })
            let raw = ClusterEngine.communities(nodes: Array(files.keys), edges: plain, fineness: ClusterEngine.fineness)
            let g = ClusterEngine.refine(raw, edges: plain, splitAbove: 40)
            let t2 = Date()
            print(String(format: "files %d, pairs %d, connections %.1fs, grouping %.1fs, groups %d", files.count, plain.count, t1.timeIntervalSince(t0), t2.timeIntervalSince(t1), g.groups.count))
        case "group-preview":
            // Dry run of grouping with confidence on the current library: writes nothing.
            let files = Dictionary(uniqueKeysWithValues: try store.files().filter { $0.status == .indexed }.map { ($0.id, $0) })
            var kinds: [Int64: String] = [:]
            for f in files.values { if let k = DocKind.guess(name: f.name, text: (try? store.excerpt(fileID: f.id, maxChars: 1500)) ?? "") { kinds[f.id] = k } }
            let plain = RelationshipEngine.combinedEdges(try store.allRelationships().filter { files[$0.a] != nil && files[$0.b] != nil })
            let edges = ProcessInfo.processInfo.environment["SHEAF_KINDS"] == "0" ? plain : DocKind.adjust(plain, kinds: kinds)
            let raw = ClusterEngine.communities(nodes: Array(files.keys), edges: edges, fineness: ClusterEngine.fineness)
            let split = ProcessInfo.processInfo.environment["SHEAF_DETAIL"] == "detailed" ? 16 : 40
            let g = ClusterEngine.refine(raw, edges: edges, splitAbove: split)
            print("kinds found: \(kinds.count) files; " + Dictionary(grouping: kinds.values, by: { $0 }).map { "\($0.key) \($0.value.count)" }.sorted().joined(separator: ", "))
            let old = try store.clusters()
            let mark = ["", " (weak)", " (VERY WEAK, hidden)"]
            print("before: \(raw.count) groups, largest \(raw.map(\.count).max() ?? 0); after: \(g.groups.count) groups, largest \(g.groups.map(\.count).max() ?? 0)")
            var counts = [0, 0, 0]
            for t in g.tier.values { counts[t.rawValue] += 1 }
            print("members: strong \(counts[0]), weak \(counts[1]), very weak \(counts[2])")
            for grp in g.groups.sorted(by: { $0.count > $1.count }) {
                let set = Set(grp)
                let was = old.max { Set($0.memberIDs).intersection(set).count < Set($1.memberIDs).intersection(set).count }?.label ?? "?"
                print("■ \(grp.count) files, mostly from \"\(was)\"")
                let ks = Dictionary(grouping: grp.compactMap { kinds[$0] }, by: { $0 }).mapValues(\.count)
                if !ks.isEmpty { print("    kinds: \(ks.map { "\($0.key) \($0.value)" }.sorted().joined(separator: ", "))") }
                for id in grp.sorted(by: { (g.tier[$0]?.rawValue ?? 0, files[$0]?.name ?? "") < (g.tier[$1]?.rawValue ?? 0, files[$1]?.name ?? "") }) {
                    print("    \(files[id]?.name ?? "?")\(mark[g.tier[id]?.rawValue ?? 0]) \(String(format: "%.2f", g.margin[id] ?? 0))")
                }
            }
        case "clusters":
            var grouped = Set<Int64>()
            for c in try store.clusters() {
                print("■ \(c.label.isEmpty ? "(not named yet)" : c.label) (\(c.memberIDs.count)) — \(c.description)")
                print("  why: \(c.rationale)")
                for id in c.memberIDs { grouped.insert(id); print("    \(try store.file(id)?.name ?? "?")") }
            }
            let loose = try store.files().filter { !grouped.contains($0.id) }.map { $0.name }
            print("ungrouped: \(loose.joined(separator: ", "))")
        case "related":
            guard let id = a.first.flatMap({ Int64($0) }), let f = try store.file(id) else { fail("related <file id>") }
            print("related to \(f.name):")
            for r in try store.relationships(fileID: id) {
                print(String(format: "  %.2f %@  %@ — %@", r.weight, r.kind, try store.file(r.other(id))?.name ?? "?", r.explanation))
            }
            if let c = try store.cluster(forFile: id) {
                print("in group “\(c.label)”: \(try ClusterEngine.explainMembership(fileID: id, cluster: c, store: store))")
            }
        case "plan":
            guard let root = try store.roots().first else { fail("no folder added") }
            if a.contains("--rename") {
                let t0 = Date()
                await Organizer(store: store).prepareNames(rootID: root.id, ai: await AIConfig.makeClient(store: store))
                print("names prepared in \(Int(Date().timeIntervalSince(t0)))s")
            }
            let pid = try Organizer(store: store).propose(rootID: root.id, rename: a.contains("--rename"))
            let ops = try store.planOps(pid)
            print("plan \(pid): \(ops.count) proposed moves in \(root.path)")
            for o in ops {
                print("  \(o.src.dropFirst(root.path.count + 1))  →  \(o.dst.dropFirst(root.path.count + 1))")
                if a.contains("--why") { print("      \(o.reason)") }
            }
        case "apply":
            guard let pid = a.first.flatMap({ Int64($0) }) else { fail("apply <plan id>") }
            let r = try FileOperator(store: store).apply(planID: pid)
            print("transaction \(r.txID): moved \(r.moved), skipped \(r.skipped.count)\(r.rolledBack ? ", ROLLED BACK: \(r.error ?? "")" : "")")
            for s in r.skipped { print("  skipped \((s.op.src as NSString).lastPathComponent): \(s.reason)") }
        case "rollback":
            guard let tid = a.first.flatMap({ Int64($0) }) else { fail("rollback <transaction id>") }
            let r = try FileOperator(store: store).rollback(txID: tid)
            print("restored \(r.restored) files\(r.problems.isEmpty ? "" : "; problems: \(r.problems)")")
        case "name-lab":
            // Names for a fixed sample of the library (or the given ids) with the model in use, one JSON line each. Saves nothing.
            let ai = await AIConfig.makeClient(store: store)
            let engine = ClusterEngine(store: store, ai: ai), indexer = Indexer(store: store, ai: ai)
            indexer.owners = engine.ownerNames
            indexer.ownerPeople = engine.ownerPeople
            indexer.issuerBook = engine.issuerBook()
            var seen = Set<String>()
            let able = try store.files().filter { f in
                guard !f.missing, f.status == .indexed, f.extractMethod != "metadata", DocKind.guess(name: f.name, text: "") != "software" else { return false }
                let text = (try? store.excerpt(fileID: f.id, maxChars: 900)) ?? ""
                // Copies count once, and a picture with nothing to read needs no model.
                return text.count >= 60 && !(text.hasPrefix("Shows:") && !text.contains("\n")) && seen.insert(String(text.prefix(300))).inserted
            }.sorted { $0.id < $1.id }
            let want = a.first.flatMap(Int.init) ?? 40
            let step = max(1, Double(able.count) / Double(max(1, want)))
            for i in 0..<min(want, able.count) {
                let f = able[min(able.count - 1, Int(Double(i) * step))], t0 = Date()
                var row: [String: Any] = ["id": f.id, "file": f.name, "text": String(((try? store.excerpt(fileID: f.id, maxChars: 260)) ?? ""))]
                do { if let n = try await indexer.proposeName(f) { row["name"] = n.name; row["by"] = n.source } } catch { row["error"] = "\(error)" }
                row["seconds"] = Date().timeIntervalSince(t0)
                print(String(decoding: try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]), as: UTF8.self))
            }
        case "name-compare":
            // Read-only for the real library (run it on a copy): for every file whose kind has a name recipe, prints
            // the saved name, the recipe name and the free-form name, with how long each took and how many model
            // calls the recipe needed. Issuers it learns along the way are written to the database it runs on.
            let ai = await AIConfig.makeClient(store: store)
            let engine = ClusterEngine(store: store, ai: ai)
            let indexer = Indexer(store: store, ai: ai)
            indexer.owners = engine.ownerNames
            indexer.ownerPeople = engine.ownerPeople
            indexer.issuerBook = ProcessInfo.processInfo.environment["SHEAF_NO_BOOK"] == nil ? engine.issuerBook() : [:]
            print("# issuer book: \(indexer.issuerBook)")
            let limit = a.first.flatMap(Int.init) ?? 60
            let only = Set(a.dropFirst().compactMap { Int64($0) })
            print("id\tfile\tkind\tconfirmed\tsaved name\trecipe name\tseconds\tcalls\tfree-form name\tfree-form seconds")
            var done = 0
            for f in try store.files() where !f.missing && f.status == .indexed && f.extractMethod != "metadata" {
                guard done < limit else { break }
                if !only.isEmpty, !only.contains(f.id) { continue }
                let page = (try? store.excerpt(fileID: f.id, maxChars: 3000)) ?? ""
                guard !page.isEmpty, let kind = DocKind.guess(name: f.name, text: page), NameTemplate.hasRecipe(kind) else { continue }
                done += 1
                let t0 = Date()
                let r = await indexer.recipeName(fileName: f.name, page: page)
                let t1 = Date()
                let free = (try? await indexer.freeFormName(text: (try? store.excerpt(fileID: f.id, maxChars: 900)) ?? "")) ?? nil
                let t2 = Date()
                print("\(f.id)\t\(f.name)\t\(kind)\t\(DocKind.fromText(page) == kind)\t\(f.suggestedName ?? "-")\t\(r?.name ?? "(free-form)")\t\(String(format: "%.1f", t1.timeIntervalSince(t0)))\t\(r?.modelCalls.description ?? "-")\t\(free ?? "-")\t\(String(format: "%.1f", t2.timeIntervalSince(t1)))")
            }
        case "deep":
            let ai = await AIConfig.makeClient(store: store)
            for id in a.compactMap({ Int64($0) }) {
                let t0 = Date()
                let did = try await Indexer(store: store, ai: ai).deepen(fileID: id)
                print("#\(id) \(did ? "summarised" : "nothing to do") in \(String(format: "%.1f", Date().timeIntervalSince(t0)))s: \(try store.file(id)?.summary ?? "-")")
            }
        case "explain":
            guard a.count == 2, let x = Int64(a[0]), let y = Int64(a[1]) else { fail("explain <file id> <file id>") }
            let ai = await AIConfig.makeClient(store: store)
            print(try await Explainer(store: store, ai: ai).explainPair(x, y))
        case "history":
            for t in try store.transactions() { print("tx \(t.id) plan \(t.planID) \(t.state) moves \(t.moveCount)") }
        default:
            fail("unknown command \(cmd)")
        }
    }
}
