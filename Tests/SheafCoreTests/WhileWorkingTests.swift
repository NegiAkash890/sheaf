import Foundation
import Testing
@testable import SheafCore

private func books(_ list: [(Int64, String, [Int64])]) -> [Cluster] {
    list.map { Cluster(id: $0.0, label: $0.1, description: "", rationale: "", memberIDs: $0.2) }
}

@Test func aBookIsFoundAgainAfterSorting() {
    let old = books([(1, "Orbit Learning", [1, 2, 3, 4])])[0]
    // The same name wins, even when another collection took more of the files.
    #expect(Cluster.successor(of: old, in: books([(8, "Pottery", [1, 2, 3]), (9, "Orbit Learning", [4, 7])]))?.id == 9)
    // A new name: the one that holds at least half of the files.
    #expect(Cluster.successor(of: old, in: books([(8, "Courses", [1, 2, 9]), (9, "Pottery", [3])]))?.id == 8)
    // Scattered, or the same name in another folder with none of its files: gone.
    #expect(Cluster.successor(of: old, in: books([(8, "A", [1]), (9, "B", [2]), (10, "C", [3])])) == nil)
    #expect(Cluster.successor(of: old, in: books([(8, "Orbit Learning", [20, 21])])) == nil)
}

private struct Fact { var name: String, size: Int64 = 1000, day: Double = 0 }

private func facts(_ list: [Fact], now: Double = 1_767_000_000) throws -> [String] {
    let s = makeStore()
    let root = try s.addRoot(path: "/virtual")
    for f in list {
        let t = now - f.day * 86_400
        _ = try s.upsertScanned(rootID: root, path: "/virtual/\(f.name)", name: f.name, ext: (f.name as NSString).pathExtension,
                                size: f.size, mtime: t, ctime: t, uti: nil)
    }
    var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
    return LibraryFacts.make(try s.files(), now: Date(timeIntervalSince1970: now), calendar: c)
}

@Test func factsAreTrueAndOnlyWhenTheySaySomething() throws {
    #expect(try facts([Fact(name: "a.txt"), Fact(name: "b.txt")]).isEmpty)
    #expect(try facts([Fact(name: "a.txt"), Fact(name: "b.txt"), Fact(name: "c.txt")]).isEmpty)

    let found = try facts([Fact(name: "pottery notes.pdf", day: 2000), Fact(name: "kiln film.mov", size: 3_000_000_000, day: 3),
                           Fact(name: "poster final.png"), Fact(name: "poster final 2.png"), Fact(name: "semifinals.txt"),
                           Fact(name: "map (1).png"), Fact(name: "map copy.png")])
    #expect(found.contains { $0.hasPrefix("Your oldest file here is from July 2020") && $0.contains("pottery notes.pdf") })
    #expect(found.contains { $0.contains("kiln film.mov") })
    #expect(found.contains("2 files here are called “final”."))
    #expect(found.contains("2 file names end in “(1)”, “(2)” or “copy”."))
    #expect(!found.contains { $0.contains("screenshots") })
}

@Test func aFolderCopiedInOneDayHasNoBusiestDay() throws {
    #expect(!(try facts((0..<20).map { Fact(name: "page \($0) x.txt", day: 1) })).contains { $0.contains("busiest") })
    let spread = (0..<6).map { Fact(name: "clay \($0) x.txt", day: 10) } + (0..<10).map { Fact(name: "glaze \($0) x.txt", day: 20 + Double($0)) }
    #expect(try facts(spread).contains { $0.contains("busiest") && $0.contains("6 files") })
}

/// A file sent to the Trash while the rest are being read is left as it was: not read from an empty place, and not a failure.
@Test func aFileTrashedWhileReadingIsLeftAlone() async throws {
    let sb = try Sandbox(["a.txt", "b.txt"])
    let ids = [try sb.id("a.txt"), try sb.id("b.txt")]
    for id in ids { try sb.store.requeue(fileID: id) }
    let fakeTrash = tempDir(), op = FileOperator(store: sb.store)
    op.trashItem = { url in
        let dst = fakeTrash.appendingPathComponent(url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: dst)
        return dst
    }
    var tx: Int64?
    _ = await Indexer(store: sb.store, ai: OllamaClient()).indexPending(progress: { p in
        // As the first file is reached, the second one is thrown away.
        if tx == nil, p.current == "a.txt" || p.current == "b.txt" {
            let other = p.current == "a.txt" ? ids[1] : ids[0]
            tx = try? op.trash(fileIDs: [other]).txID
        }
    })
    let after = try ids.compactMap { try sb.store.file($0) }
    let gone = try #require(after.first { $0.missing })
    #expect(gone.status == .pending && gone.error == nil)
    let done = try #require(tx)
    _ = try op.rollback(txID: done)
    let waiting = try sb.store.pendingFiles().map(\.id)
    #expect(waiting.contains(gone.id))
}

/// A file is thrown away, the collections are made again without it, and it comes back: into its own collection, and no other file moves.
@Test func aFilePutBackGoesToItsOwnCollection() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt", "d.txt", "e.txt"])
    let i = try ["a", "b", "c", "d", "e"].map { try sb.id($0 + ".txt") }
    let fakeTrash = tempDir(), op = FileOperator(store: sb.store)
    op.trashItem = { url in
        let dst = fakeTrash.appendingPathComponent(url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: dst)
        return dst
    }
    func with(_ id: Int64) throws -> Cluster? { try sb.store.clusters().first { $0.memberIDs.contains(id) } }
    try sb.store.replaceClusters([("Pottery", "", "", [(i[0], 1), (i[1], 1), (i[2], 1)]), ("Orchard", "", "", [(i[3], 1), (i[4], 1)])])

    // Nothing happened in between: exactly as before.
    let before = try sb.store.clusters()
    var tx = try op.trash(fileIDs: [i[0]]).txID
    _ = try op.rollback(txID: tx)
    #expect(try sb.store.clusters().map { Set($0.memberIDs) } == before.map { Set($0.memberIDs) })

    // Made again meanwhile, under the same name.
    tx = try op.trash(fileIDs: [i[0]]).txID
    try sb.store.replaceClusters([("Pottery", "", "", [(i[1], 1), (i[2], 1)]), ("Orchard", "", "", [(i[3], 1), (i[4], 1)])])
    _ = try op.rollback(txID: tx)
    #expect(try with(i[0])?.label == "Pottery")
    #expect(try with(i[3]).map { Set($0.memberIDs) } == [i[3], i[4]])

    // Made again under another name, twice: with the files it was with.
    tx = try op.trash(fileIDs: [i[0]]).txID
    for name in ["Kiln", "Clay"] { try sb.store.replaceClusters([(name, "", "", [(i[1], 1), (i[2], 1)]), ("Orchard", "", "", [(i[3], 1), (i[4], 1)])]) }
    _ = try op.rollback(txID: tx)
    #expect(try with(i[0])?.label == "Clay")

    // A whole collection goes, the rest is made again, and all of it comes back at once.
    tx = try op.trash(fileIDs: [i[3], i[4]]).txID
    try sb.store.replaceClusters([("Clay", "", "", [(i[0], 1), (i[1], 1), (i[2], 1)])])
    _ = try op.rollback(txID: tx)
    #expect(try with(i[3])?.label == "Orchard")
    #expect(try with(i[3]).map { Set($0.memberIDs) } == [i[3], i[4]])

    // Put back while Sheaf was still sorting without it.
    let known = Set(try sb.store.files().map(\.id)).subtracting([i[1]])
    try sb.store.replaceClusters([("Clay", "", "", [(i[0], 1), (i[2], 1)]), ("Orchard", "", "", [(i[3], 1), (i[4], 1)])], known: known)
    #expect(try with(i[1])?.label == "Clay")
    #expect(try Set(sb.store.pendingFiles().map(\.id)) == Set(i))      // nothing was marked to be read, or read, because of it
}

@Test func whatSheafMovesItselfIsNoNews() {
    let now = Date(), roots = ["/Users/riya/Downloads"]
    var own = OwnChanges()
    own.add(["/Users/riya/Downloads/Clay/kiln.pdf"], at: now)
    #expect(!own.newsIn(["/private/Users/riya/Downloads/Clay/kiln.pdf", "/Users/riya/Downloads/Clay/"], under: roots, at: now))
    #expect(!own.newsIn(["/Users/riya/Downloads/.DS_Store", "/Users/riya/Downloads/.git/index"], under: roots, at: now))
    // Something else that came at the same moment is still seen, and so is the same file later on.
    #expect(own.newsIn(["/Users/riya/Downloads/Clay/kiln.pdf", "/Users/riya/Downloads/new.pdf"], under: roots, at: now))
    #expect(own.newsIn(["/Users/riya/Downloads/Clay/kiln.pdf"], under: roots, at: now.addingTimeInterval(40)))
    // Trashed by Sheaf and put back in Finder a moment later: no longer as Sheaf left it, so it is news at once.
    own.add(["/Users/riya/Downloads/bowl.pdf"], done: true, at: now, there: { _ in false })
    #expect(!own.newsIn(["/Users/riya/Downloads/bowl.pdf"], under: roots, at: now, there: { _ in false }))
    #expect(own.newsIn(["/Users/riya/Downloads/bowl.pdf"], under: roots, at: now, there: { _ in true }))
    // A hidden folder that was itself added is not hidden from Sheaf.
    #expect(own.newsIn(["/Users/riya/.notes/a.txt"], under: ["/Users/riya/.notes"], at: now))
}

/// Deleted in Finder, the collections made again, and then restored from a backup with another date.
@Test func aFileRestoredWithAnotherDateFindsItsCollection() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt"]), s = sb.store
    let i = try ["a", "b", "c"].map { try sb.id($0 + ".txt") }, f = try #require(try s.file(i[0]))
    try s.replaceClusters([("Pottery", "", "", [(i[0], 1), (i[1], 1), (i[2], 1)])])
    _ = try s.markMissing(rootID: sb.root.id, seen: Set(try s.files().map(\.path)).subtracting([f.path]))
    try s.replaceClusters([("Pottery", "", "", [(i[1], 1), (i[2], 1)])])
    _ = try s.upsertScanned(rootID: sb.root.id, path: f.path, name: f.name, ext: f.ext, size: 9_999, mtime: f.mtime + 500, ctime: 0, uti: nil)
    #expect(try s.clusters().first?.memberIDs.sorted() == i.sorted())
}

/// A file that fits only loosely is in the plan, but it stays where it is unless the person ticks it. So does a doubtful collection.
@Test func whatNobodyIsSureOfIsNotTicked() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt", "d.txt", "e.txt"]), s = sb.store
    let i = try ["a", "b", "c", "d", "e"].map { try sb.id($0 + ".txt") }
    try s.replaceClusters([("Pottery", "", "", [(i[0], 1), (i[1], 1), (i[2], 0.2)]), ("Orchard", "", "", [(i[3], 1), (i[4], 1)])], tiers: [i[2]: 1])
    func ticked(_ plan: Int64) throws -> Set<Int64> { Set(try s.planOps(plan).filter(\.approved).map(\.fileID)) }
    let all = try s.clusters(), orchard = try #require(all.first { $0.label == "Orchard" }).id, pottery = try #require(all.first { $0.label == "Pottery" }).id
    let o = Organizer(store: s)
    #expect(try ticked(o.propose(rootID: sb.root.id, rename: false)) == [i[0], i[1], i[3], i[4]])
    #expect(try ticked(o.propose(rootID: sb.root.id, rename: false, unsure: [orchard])) == [i[0], i[1]])
    #expect(try s.planOps(o.propose(rootID: sb.root.id, rename: false, onlyGroup: pottery)).count == 3)
    // Dividing the book says nothing about the file that fits loosely.
    let book = try #require(try s.clusters().first { $0.id == pottery })
    var divided = ChapterBook(); divided.divide([], by: .type)
    try s.keepArranged(book, before: ChapterBook(), now: divided)
    #expect(try s.pins().keys.sorted() == [i[0], i[1]].sorted())
    #expect(try ticked(o.propose(rootID: sb.root.id, rename: false)) == [i[0], i[1], i[3], i[4]])
    // The person put it in a chapter: that is sure.
    var placed = divided; placed.placed[i[2]] = ["Mugs"]
    try s.keepArranged(book, before: divided, now: placed)
    #expect(try ticked(o.propose(rootID: sb.root.id, rename: false)) == Set(i))
}

@Test func aRouterIsNoPerson() {
    #expect(EntityRules.correct(name: "Archer C6", type: "person") == "organisation")
    #expect(EntityRules.strongFix(name: "Archer C6", type: "person") == "organisation")
    #expect(EntityRules.correct(name: "Riya Kapoor", type: "person") == "person")
}
