import Foundation
import Testing
@testable import SheafCore

/// Everything that was made quicker must give what the slower way gave.

private struct Dice {
    var x: UInt64
    init(_ seed: UInt64) { x = seed }
    mutating func next() -> UInt64 { x = x &* 6364136223846793005 &+ 1442695040888963407; return x >> 33 }
    mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
    mutating func number() -> Float { Float(below(20_001)) / 10_000 - 1 }
    mutating func vector(_ d: Int) -> [Float] { VectorMath.normalize((0..<d).map { _ in number() }) }
}

@Test func packedVectorsKeepTheirMeaning() {
    var dice = Dice(7)
    for d in [8, 256, 768] {
        let a = dice.vector(d), b = dice.vector(d)
        let p = VectorMath.pack(a)
        #expect(p.count == d + 6)
        let back = VectorMath.decode(p)
        #expect(back.count == d && VectorMath.dot(back, a) > 0.999)
        #expect(abs(VectorMath.dot(back, VectorMath.decode(VectorMath.pack(b))) - VectorMath.dot(a, b)) < 0.012)
        // One written by an earlier version reads as it was.
        #expect(VectorMath.decode(VectorMath.encode(a)) == a)
    }
    #expect(VectorMath.decode(VectorMath.pack([0, 0, 0, 0])) == [0, 0, 0, 0])
    #expect(VectorMath.decode(VectorMath.pack([1, 0])) == [1, 0])
    #expect(VectorMath.decode(Data()).isEmpty)
}

@Test func oldVectorsAreMadeSmallerOnce() throws {
    let s = makeStore()
    let root = try s.addRoot(path: "/virtual")
    var dice = Dice(3)
    let v = dice.vector(256)
    let id = try addIndexed(s, root: root, name: "a", vector: v)
    // As 0.1.9 and earlier wrote them.
    try s.db.run("UPDATE chunks SET vector=?", [.blob(VectorMath.encode(v))])
    try s.db.run("UPDATE files SET vector=?", [.blob(VectorMath.encode(v))])
    #expect(s.packOldVectors() == 2)
    #expect(try s.db.query("SELECT length(vector) n FROM chunks").first?["n"].int == 262)
    #expect(VectorMath.dot(try s.fileVectors().first { $0.id == id }!.vector, v) > 0.999)
    #expect(s.packOldVectors() == 0)
    #expect(s.giveBackSpace() && !s.giveBackSpace())
    #expect(try s.files().count == 1)
    // The words of a passage are still found after its vector changed.
    #expect(s.fileIDs(textContaining: "real document") == [id])
}

@Test func theLibraryAsItWasIsKeptForAMonth() throws {
    let path = tempDir().appendingPathComponent("library.sqlite").path, copy = path + Store.copyEnding
    let s = try Store(path: path), root = try s.addRoot(path: "/virtual")
    var dice = Dice(3)
    let v = dice.vector(256)
    _ = try addIndexed(s, root: root, name: "a", vector: v)
    // Nothing old in it: no copy.
    #expect(s.packOldVectors() == 0 && !FileManager.default.fileExists(atPath: copy))
    s.forgetSetting("vectorsPacked")
    try s.db.run("UPDATE chunks SET vector=?", [.blob(VectorMath.encode(v))])
    #expect(s.packOldVectors() == 1)
    // Closed again after this, as Windows does not remove a file that is open.
    do {
        let old = try Store(path: copy)
        #expect(try old.db.query("SELECT length(vector) n FROM chunks").first?["n"].int == 1024)
    }
    s.forgetOldCopy()
    #expect(FileManager.default.fileExists(atPath: copy))
    s.forgetOldCopy(now: Date().addingTimeInterval(31 * 86_400))
    #expect(!FileManager.default.fileExists(atPath: copy))
}

/// The rule links are made by, written out the slow way, one file at a time.
private func slowLinks(_ vs: [(id: Int64, vector: [Float])], threshold: Float, k: Int = 8, most: Int = 12) -> [Pair: Double] {
    var out: [Pair: Double] = [:]
    func kth(_ id: Int64, _ v: [Float]) -> Float { RelationshipEngine.kthSimilarity(of: id, v, among: vs, k: k) }
    let ks = Dictionary(uniqueKeysWithValues: vs.map { ($0.id, kth($0.id, $0.vector)) })
    for a in vs {
        for p in out.keys where p.a == a.id || p.b == a.id { out[p] = nil }
        let sims = vs.filter { $0.id != a.id }.map { ($0.id, VectorMath.dot(a.vector, $0.vector)) }.filter { $0.1 >= threshold }
        for (o, s) in sims.sorted(by: { $0.1 > $1.1 }).prefix(most) {
            out[Pair(a.id, o)] = Double(s + 0.00001 >= ks[o]! && s + 0.00001 >= ks[a.id]! ? s : s - 0.06)
        }
    }
    return out
}

@Test func linksAreTheSameAsOneFileAtATime() throws {
    let s = makeStore()
    let root = try s.addRoot(path: "/virtual")
    var dice = Dice(11)
    let subjects = (0..<6).map { _ in dice.vector(32) }
    var ids: [Int64] = []
    for i in 0..<90 {
        let near = subjects[i % 6].map { $0 + 0.12 * dice.number() }
        ids.append(try addIndexed(s, root: root, name: "file \(i)", vector: VectorMath.normalize(near)))
    }
    let engine = RelationshipEngine(store: s)
    try engine.update(fileIDs: ids)
    let line = try #require(s.setting("similarityThreshold").flatMap(Float.init))
    func links() throws -> [Pair: Double] {
        Dictionary(uniqueKeysWithValues: try s.allRelationships().filter { $0.kind == "semantic" }.map { (Pair($0.a, $0.b), $0.weight) })
    }
    let quick = try links(), slow = slowLinks(try s.fileVectors(), threshold: line)
    #expect(Set(quick.keys) == Set(slow.keys))
    #expect(quick.allSatisfy { abs($0.value - (slow[$0.key] ?? 9)) < 0.0001 })
    // One file on its own again leaves the others' links alone.
    try engine.update(fileIDs: [ids[4]])
    let after = try links()
    #expect(after.filter { $0.key.a != ids[4] && $0.key.b != ids[4] } == quick.filter { $0.key.a != ids[4] && $0.key.b != ids[4] })
}

@Test func theSearchIndexScoresLikePlainVectors() throws {
    let s = makeStore()
    let root = try s.addRoot(path: "/virtual")
    var dice = Dice(5)
    for i in 0..<300 { _ = try addIndexed(s, root: root, name: "file \(i)", vector: dice.vector(64)) }
    let index = try s.passageIndex(key: "k"), q = dice.vector(64), scores = index.scores(q)
    #expect(index.chunkIDs.count == 300 && index.files.count == 300)
    for (i, row) in try s.passageRows().enumerated() {
        #expect(index.row(row.chunkID) == i && index.fileIDs[i] == row.fileID)
        #expect(abs(scores[i] - VectorMath.dot(VectorMath.decode(row.vector), q)) < 0.0001)
    }
    #expect(index.row(-5) == nil && index.row(99_999) == nil)
}

@Test func wordsAloneFindWithoutAModel() async throws {
    let s = makeStore()
    let root = try s.addRoot(path: "/virtual")
    let id = try addIndexed(s, root: root, name: "Pottery class receipt", vector: unit([0: 1]))
    try s.savePages(fileID: id, pages: ["Receipt for the pottery class with Riya Kapoor, paid in March."], method: "text", mtime: 1)
    let search = SemanticSearch(store: s, ai: OllamaClient(embedModel: "sheaf-no-such-model-test"))
    let hits = try await search.search("pottery receipt", pictures: false, meaning: false)
    #expect(hits.map(\.file.id) == [id])
}

/// The rule by which files gather in piles, as it was written before.
private func slowPiles(nodes: [Int64], edges: [Pair: Double]) -> [[Int64]] {
    var adj: [Int64: [(Int64, Double)]] = [:], degree: [Int64: Double] = [:], m2 = 0.0
    for (p, w) in edges where w > 0 {
        adj[p.a, default: []].append((p.b, w)); adj[p.b, default: []].append((p.a, w))
        degree[p.a, default: 0] += w; degree[p.b, default: 0] += w; m2 += 2 * w
    }
    guard m2 > 0 else { return [] }
    let ordered = nodes.sorted()
    var comm = Dictionary(uniqueKeysWithValues: ordered.map { ($0, $0) }), tot = degree, moved = true, rounds = 0
    while moved && rounds < 30 {
        moved = false; rounds += 1
        for n in ordered {
            guard let nb = adj[n], let k = degree[n] else { continue }
            let cur = comm[n]!
            var to: [Int64: Double] = [:]
            for (o, w) in nb where o != n { to[comm[o]!, default: 0] += w }
            tot[cur, default: 0] -= k
            var best = cur, gain = (to[cur] ?? 0) - (tot[cur] ?? 0) * k / m2
            for c in to.keys.sorted() {
                let g = to[c]! - (tot[c] ?? 0) * k / m2
                if g > gain + 1e-12 { best = c; gain = g }
            }
            tot[best, default: 0] += k
            if best != cur { comm[n] = best; moved = true }
        }
    }
    var groups: [Int64: [Int64]] = [:]
    for n in ordered where adj[n] != nil { groups[comm[n]!, default: []].append(n) }
    return groups.values.filter { $0.count >= 2 }.map { $0.sorted() }.sorted { $0[0] < $1[0] }
}

@Test func pilesAreTheSameAsBefore() {
    var dice = Dice(23)
    for round in 0..<20 {
        let n = 40 + 13 * round
        var edges: [Pair: Double] = [:]
        for _ in 0..<(n * 4) {
            let a = dice.below(n), b = dice.below(4) == 0 ? dice.below(n) : (a / 7) * 7 + dice.below(7)
            if a != b { edges[Pair(Int64(a * 3 + 1), Int64(b * 3 + 1))] = 0.05 + Double(dice.below(1000)) / 1000 }
        }
        let nodes = Set(edges.keys.flatMap { [$0.a, $0.b] }).union([9_999])
        #expect(ClusterEngine.communities(nodes: Array(nodes), edges: edges) == slowPiles(nodes: Array(nodes), edges: edges))
    }
}

// MARK: Looking only at what changed

private func state(_ s: Store) throws -> [String] {
    try s.files(includeMissing: true).filter { !$0.missing }.map { "\($0.path)|\($0.size)|\($0.status.rawValue)" }.sorted()
}

/// The same folder watched by two libraries: one looks at the paths that changed, the other at everything.
@Test func aLookAtTheChangesEqualsAFullScan() throws {
    let dir = tempDir()
    let fm = FileManager.default
    for n in ["a.txt", "Trips/b.txt", "Trips/Goa/c.md", "Papers/d.txt", "Papers/e.txt", "App/readme.txt", "App/package.json"] { write("words of \(n)", dir.appendingPathComponent(n)) }
    let quick = makeStore(), full = makeStore()
    for s in [quick, full] { _ = try s.addRoot(path: dir.path); _ = Scanner.scanAll(store: s) }
    #expect(try state(quick) == state(full))

    func check(_ paths: [String], _ line: Int = #line) throws {
        let s = Scanner.scanChanged(store: quick, paths: paths.map { dir.appendingPathComponent($0).path })
        // Files written a moment ago may be held back once.
        #expect(s != nil && s!.growing.isEmpty, "line \(line)")
        _ = Scanner.scanAll(store: full)
        #expect(try state(quick) == state(full), "line \(line)")
    }
    write("a new one", dir.appendingPathComponent("new.txt")); try check(["new.txt"])
    write("a, but longer than before", dir.appendingPathComponent("a.txt")); try check(["a.txt"])
    try fm.removeItem(at: dir.appendingPathComponent("Papers/d.txt")); try check(["Papers/d.txt"])
    write("hidden", dir.appendingPathComponent(".secret")); try check([".secret"])
    write("hidden", dir.appendingPathComponent(".cache/x.txt")); try check([".cache/x.txt", ".cache"])
    write("half", dir.appendingPathComponent("film.crdownload")); try check(["film.crdownload"])
    write("in a project", dir.appendingPathComponent("App/notes.txt")); try check(["App/notes.txt"])
    write("inside a package", dir.appendingPathComponent("Old.app/Contents/info.txt")); try check(["Old.app", "Old.app/Contents/info.txt"])
    write("", dir.appendingPathComponent("a.txt")); try check(["a.txt"])
    // A whole folder arrives, is renamed and goes: the system names only the folder.
    write("one", dir.appendingPathComponent("Box/1.txt")); write("two", dir.appendingPathComponent("Box/In/2.txt")); try check(["Box"])
    try fm.moveItem(at: dir.appendingPathComponent("Box"), to: dir.appendingPathComponent("Crate")); try check(["Box", "Crate"])
    try fm.removeItem(at: dir.appendingPathComponent("Trips")); try check(["Trips"])

    // What cannot be told from the paths alone is left to a full scan.
    #expect(Scanner.scanChanged(store: quick, paths: [dir.path]) == nil)
    #expect(Scanner.scanChanged(store: quick, paths: [dir.path + "/Papers/package.json"]) == nil)
    #expect(Scanner.scanChanged(store: quick, paths: [dir.path + "/new.txt", dir.path + "/New.txt"]) == nil)
    #expect(Scanner.scanChanged(store: quick, paths: ["/somewhere/else.txt"]) == nil)
    #expect(Scanner.scanChanged(store: quick, paths: []) == nil)
    #expect(Scanner.scanChanged(store: quick, paths: [dir.path + "/Papers/Caf\u{E9}.txt"]) == nil)
    // Taken away and put back as it was: nothing in it changed, but it is to be shown again.
    let away = tempDir().appendingPathComponent("e.txt")
    try fm.moveItem(at: dir.appendingPathComponent("Papers/e.txt"), to: away); try check(["Papers/e.txt"])
    try fm.moveItem(at: away, to: dir.appendingPathComponent("Papers/e.txt"))
    #expect(Scanner.scanChanged(store: quick, paths: [dir.path + "/Papers/e.txt"])?.returned == 1)
}

@Test func aFileMovedInFinderKeepsItsRecord() throws {
    let dir = tempDir()
    write("The lease for the flat, twelve pages of it.", dir.appendingPathComponent("lease.txt"))
    let s = makeStore()
    _ = try s.addRoot(path: dir.path)
    _ = Scanner.scanAll(store: s)
    let f = try #require(s.files().first)
    try s.saveIndexed(fileID: f.id, analysis: .init(summary: "", docType: "", topics: [], suggestedName: nil, entities: []), extractMethod: "text",
                      chunks: [("lease", [1])], fileVector: [1], contentHash: Indexer.contentHash(path: f.path, size: f.size))
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("Home"), withIntermediateDirectories: true)
    try FileManager.default.moveItem(at: dir.appendingPathComponent("lease.txt"), to: dir.appendingPathComponent("Home/Lease 2026.txt"))
    let sum = Scanner.scanChanged(store: s, paths: [dir.path + "/lease.txt", dir.path + "/Home", dir.path + "/Home/Lease 2026.txt"])
    #expect(sum?.followed == 1 && sum?.added == 0)
    #expect(try s.file(f.id)?.name == "Lease 2026.txt")
    #expect(try s.files().count == 1)
}

@Test func newsNamesTheFilesOthersChanged() {
    var own = OwnChanges()
    own.add(["/x/mine.txt"], done: true, there: { _ in true })
    let news = own.news(["/x/mine.txt", "/x/theirs.txt", "/x/.DS_Store"], under: ["/x"], there: { _ in true })
    #expect(news == ["/x/theirs.txt"])
}

// MARK: Several at once

@Test func lanesLetOnlySoManyThrough() async {
    let lanes = Lanes(3)
    final class Count: @unchecked Sendable {
        let lock = NSLock(); var now = 0, most = 0, done = 0
        func step(_ d: Int) { lock.withLock { now += d; most = max(most, now); if d < 0 { done += 1 } } }
    }
    let c = Count()
    await withTaskGroup(of: Void.self) { g in
        for _ in 0..<40 { g.addTask { await lanes.enter(); c.step(1); try? await Task.sleep(for: .milliseconds(2)); c.step(-1); lanes.leave() } }
    }
    #expect(c.done == 40 && c.most <= 3)
}

@Test func readersSeeTheLibraryWhileItIsWritten() throws {
    let s = makeStore()
    // Without them the read below would wait for the write, and the write for the read.
    try #require(s.db.readsAside)
    try s.db.exec("CREATE TABLE t(a INTEGER)")
    try s.db.run("INSERT INTO t VALUES(1)")
    let inside = DispatchSemaphore(value: 0), go = DispatchSemaphore(value: 0)
    let t = Thread {
        try? s.db.transaction {
            _ = try? s.db.run("INSERT INTO t VALUES(2)")
            // The one who writes sees what it wrote.
            let n = try s.db.query("SELECT count(*) n FROM t").first?["n"].int
            #expect(n == 2)
            inside.signal(); go.wait()
        }
        inside.signal()
    }
    t.start()
    inside.wait()
    // Everyone else sees what was finished, at once.
    #expect(try s.db.query("SELECT count(*) n FROM t").first?["n"].int == 1)
    go.signal(); inside.wait()
    #expect(try s.db.query("SELECT count(*) n FROM t").first?["n"].int == 2)
}

@Test func papersMakeBooksBeforeThereIsAnAI() throws {
    let s = makeStore()
    let dir = tempDir(), root = try s.addRoot(path: dir.path)
    func paper(_ name: String, _ text: String) throws {
        write(text, dir.appendingPathComponent(name))
        _ = try s.upsertScanned(rootID: root, path: dir.path + "/" + name, name: name, ext: "txt", size: 1, mtime: 1, ctime: 1, uti: nil)
        let id = try s.files().first { $0.name == name }!.id
        try s.savePages(fileID: id, pages: [text], method: "text", mtime: 1)
    }
    for i in 1...4 { try paper("Payslip \(i).txt", "Payslip for the month\nEmployee: Riya Kapoor\nBasic pay, provident fund, net pay") }
    try paper("notes.txt", "Things to buy: clay, a sponge and a wire cutter.")
    #expect(EarlyBooks.fromPapers(store: s))
    let made = try s.clusters()
    #expect(made.count == 1 && made.first?.memberIDs.count == 4 && made.first?.label.isEmpty == false)
    // Still early: a file in it waits to be read, so nothing is cleared yet.
    let early = EarlyBooks(store: s, ai: OllamaClient(embedModel: "sheaf-no-such-model-test"))
    #expect(try early.clear() == false)
    // Renamed by hand: left alone from now on.
    try s.renameCluster(made[0].id, to: "My pay")
    #expect(!EarlyBooks.fromPapers(store: s))
    #expect(try s.clusters().map(\.label) == ["My pay"])
}

@Test func earlyBooksGiveUpTheirNamesOnce() throws {
    let s = makeStore()
    let root = try s.addRoot(path: "/virtual")
    let ids = try (0..<4).map { try addIndexed(s, root: root, name: "f\($0)", vector: unit([0: 1, 5: 0.1])) }
    try s.replaceClusters([(label: "Papers", description: "", rationale: "", members: ids.map { ($0, 0.0) })])
    let early = EarlyBooks(store: s, ai: OllamaClient(embedModel: "sheaf-no-such-model-test"))
    #expect(try early.clear() == false)          // these are real ones
    #expect(try s.clusters().first?.label == "Papers")
    s.setSetting(EarlyBooks.mark, "1")
    #expect(try early.clear())
    #expect(try s.clusters().first?.label == "")
    #expect(try early.clear() == false)
}

@Test func theFirstBooksDoNotWaitForTheAI() async throws {
    let s = makeStore()
    let dir = tempDir()
    for i in 1...4 { write("Payslip for the month\nEmployee: Riya Kapoor\nBasic pay, provident fund, net pay", dir.appendingPathComponent("scan \(i).txt")) }
    for i in 1...3 { write("Clay, glaze and a kiln.", dir.appendingPathComponent("Marksheet \(i).txt")) }
    let root = try s.root(try s.addRoot(path: dir.path))!
    _ = try Scanner(store: s).scan(root: root)
    let early = EarlyBooks(store: s, ai: OllamaClient(embedModel: "sheaf-no-such-model-test"))
    var shown: [Int] = []
    await early.quickly(seconds: 60) { shown.append((try? s.clusters().count) ?? 0) }
    // The marksheets say so in their names, the payslips only on their pages.
    #expect(shown == [1, 2])
    // Seven files are in books, so fewer than fourteen read files do not replace them.
    let ids = try s.files().map(\.id)
    #expect(await early.make(from: ids + ids.dropLast()) == false)
    #expect(try s.clusters().count == 2)
}

@Test func oneLookFindsWhatManyLooksFind() {
    let rows = [["rent receipt"], ["pay slip", "payslip"], ["receipt", "bill "], ["aa"]].map { $0.map { Array($0.utf8) } }
    let finder = Finder(rows)
    #expect(finder.firstRow(in: Array("a receipt for a payslip".utf8)) == 1)
    #expect(finder.firstRow(in: Array("the rent receipt and a payslip".utf8)) == 0)
    #expect(finder.firstRow(in: Array("a bill".utf8)) == nil)
    #expect(finder.firstRow(in: Array("baaa".utf8)) == 3)
    #expect(finder.firstRow(in: Array("a".utf8)) == nil)
    #expect(finder.firstRow(in: []) == nil)
}

@Test func aTypedNameStaysWhenItsCollectionGrows() async throws {
    let s = makeStore()
    let root = try s.addRoot(path: "/virtual")
    let ids = try (0..<12).map { try addIndexed(s, root: root, name: "f\($0)", vector: unit([0: 1, 5: 0.01 * Float($0)])) }
    try s.replaceClusters([(label: "", description: "", rationale: "", members: ids.prefix(4).map { ($0, 0.0) })])
    s.setSetting("namingVersion", "5")
    try s.renameCluster(try #require(s.clusters().first?.id), to: "Clay things")
    try s.db.run("DELETE FROM pins")                // an early book had a name already, so its files are not held in place
    try RelationshipEngine(store: s).update(fileIDs: ids)
    let made = try await ClusterEngine(store: s, ai: OllamaClient(embedModel: "sheaf-no-such-model-test")).recluster(isCancelled: { true })
    let mine = made.first { $0.label.lowercased() == "clay things" }
    #expect((mine?.memberIDs.count ?? 0) > 4)
}

@Test func radarReadsWordsThatRunTogether() throws {
    let s = makeStore()
    let root = try s.addRoot(path: "/virtual")
    let id = try addIndexed(s, root: root, name: "card", vector: unit([0: 1]))
    let year = Calendar.current.component(.year, from: Date()) + 3
    try s.savePages(fileID: id, pages: ["DateofExpiry 12/03/\(year)"], method: "ocr", mtime: 1)
    #expect(s.radar().count == 1)
}
