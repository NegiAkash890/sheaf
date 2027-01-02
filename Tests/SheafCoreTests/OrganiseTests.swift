import Foundation
import Testing
@testable import SheafCore

/// Builds a store with real files on disk and a hand-written plan (no AI involved:
/// these tests cover the filesystem safety layer on its own).
struct Sandbox {
    let dir: URL
    let store: Store
    let root: RootFolder

    init(_ names: [String]) throws {
        dir = tempDir()
        for n in names { write("content of \(n)", dir.appendingPathComponent(n)) }
        store = makeStore()
        root = try store.root(try store.addRoot(path: dir.path))!
        _ = try Scanner(store: store).scan(root: root)
    }
    func id(_ name: String) throws -> Int64 { try store.files().first { $0.path == dir.path + "/" + name }!.id }
    func plan(_ moves: [(String, String)]) throws -> Int64 {
        try store.createPlan(rootID: root.id, ops: try moves.map { (try id($0.0), dir.path + "/" + $0.0, $0.1.hasPrefix("/") ? $0.1 : dir.path + "/" + $0.1, "test") })
    }
    func tree() -> [String] {
        let en = FileManager.default.enumerator(atPath: dir.path)!
        return (en.allObjects as! [String]).map { $0.replacingOccurrences(of: "\\", with: "/") }.filter { !$0.hasSuffix(".DS_Store") }.sorted()
    }
}

@Test func applyThenRollbackRestoresExactLayout() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "deep/c.txt"])
    let before = sb.tree()
    let pid = try sb.plan([("a.txt", "Trip/a.txt"), ("b.txt", "Trip/Tickets/b renamed.txt"), ("deep/c.txt", "Work/c.txt")])
    let op = FileOperator(store: sb.store)
    let r = try op.apply(planID: pid)
    #expect(r.moved == 3 && r.skipped.isEmpty)
    #expect(sb.tree() == ["Trip", "Trip/Tickets", "Trip/Tickets/b renamed.txt", "Trip/a.txt", "Work", "Work/c.txt", "deep"])
    #expect(try sb.store.files().map { $0.path }.sorted() == ["Trip/Tickets/b renamed.txt", "Trip/a.txt", "Work/c.txt"].map { sb.dir.path + "/" + $0 })
    // A rescan after organising must see nothing new: the database followed the moves.
    #expect(try Scanner(store: sb.store).scan(root: sb.root) == ScanSummary(added: 0, changed: 0, unchanged: 3, removed: 0))

    let rb = try op.rollback(txID: r.txID)
    #expect(rb.restored == 3 && rb.problems.isEmpty)
    #expect(sb.tree() == before)
    #expect(try sb.store.transaction(r.txID)?.state == "rolled_back")
    #expect(throws: OpRejected.self) { try op.rollback(txID: r.txID) }
}

@Test func unsafeMovesAreSkippedNotExecuted() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt", "d.txt", "e.txt"])
    let outside = tempDir()
    try FileManager.default.createSymbolicLink(atPath: sb.dir.path + "/link", withDestinationPath: outside.path)
    write("already here", sb.dir.appendingPathComponent("Taken/b.txt"))
    try "edited after analysis, now longer".write(toFile: sb.dir.path + "/d.txt", atomically: true, encoding: .utf8)
    let before = sb.tree()
    let pid = try sb.plan([
        ("a.txt", outside.path + "/a.txt"),          // outside the folder
        ("b.txt", "Taken/b.txt"),                    // would overwrite
        ("c.txt", "link/c.txt"),                     // symlink escape
        ("d.txt", "X/d.txt"),                        // changed since analysis
        ("e.txt", "X/../../e.txt"),                  // traversal
    ])
    let r = try FileOperator(store: sb.store).apply(planID: pid)
    #expect(r.moved == 0)
    #expect(r.skipped.count == 5)
    #expect(sb.tree() == before)
    #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
    #expect(try String(contentsOfFile: sb.dir.path + "/Taken/b.txt") == "already here")
}

@Test func unapprovedMovesAreNotApplied() throws {
    let sb = try Sandbox(["a.txt", "b.txt"])
    let pid = try sb.plan([("a.txt", "G/a.txt"), ("b.txt", "G/b.txt")])
    let ops = try sb.store.planOps(pid)
    try sb.store.setApproved(opID: ops.first { $0.src.hasSuffix("b.txt") }!.id, false)
    let r = try FileOperator(store: sb.store).apply(planID: pid)
    #expect(r.moved == 1)
    #expect(sb.tree() == ["G", "G/a.txt", "b.txt"])
}

@Test func failureMidwayRollsEverythingBack() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt"])
    let before = sb.tree()
    let pid = try sb.plan([("a.txt", "G/a.txt"), ("b.txt", "G/b.txt"), ("c.txt", "H/c.txt")])
    let op = FileOperator(store: sb.store)
    op.failAfterMoves = 2
    let r = try op.apply(planID: pid)
    #expect(r.rolledBack && r.moved == 0)
    #expect(sb.tree() == before)
    #expect(try sb.store.files().map { $0.name }.sorted() == ["a.txt", "b.txt", "c.txt"])
    #expect(try sb.store.transaction(r.txID)?.state == "failed_rolled_back")
}

@Test func crashMidwayIsRecoveredAndUndoable() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt"])
    let before = sb.tree()
    let pid = try sb.plan([("a.txt", "G/a.txt"), ("b.txt", "G/b.txt"), ("c.txt", "H/c.txt")])
    let crashed = FileOperator(store: sb.store)
    crashed.crashAfterMoves = 1
    let r = try crashed.apply(planID: pid)
    #expect(try sb.store.transaction(r.txID)?.state == "applying")
    #expect(sb.tree() != before)

    let fresh = FileOperator(store: sb.store)       // "next launch"
    #expect(try fresh.recoverInterrupted() == [r.txID])
    #expect(try sb.store.transaction(r.txID)?.state == "interrupted")
    let rb = try fresh.rollback(txID: r.txID)
    #expect(rb.restored == 1 && rb.problems.isEmpty)
    #expect(sb.tree() == before)
}

@Test func rollbackReportsFilesTheUserMovedAway() throws {
    let sb = try Sandbox(["a.txt", "b.txt"])
    let pid = try sb.plan([("a.txt", "G/a.txt"), ("b.txt", "G/b.txt")])
    let op = FileOperator(store: sb.store)
    let r = try op.apply(planID: pid)
    try FileManager.default.moveItem(atPath: sb.dir.path + "/G/a.txt", toPath: sb.dir.path + "/elsewhere.txt")
    let rb = try op.rollback(txID: r.txID)
    #expect(rb.restored == 1 && rb.problems.count == 1)
    #expect(sb.tree() == ["G", "b.txt", "elsewhere.txt"] || sb.tree() == ["b.txt", "elsewhere.txt"])
    #expect(try sb.store.transaction(r.txID)?.state == "rolled_back_partial")
}

@Test func pathSanitising() {
    #expect(PathSafety.sanitizeComponent("../etc/passwd") == "etc passwd")
    #expect(PathSafety.sanitizeComponent("  Trip: Japan?  ") == "Trip Japan")
    #expect(PathSafety.sanitizeComponent("...") == "")
    #expect(PathSafety.sanitizeComponent(String(repeating: "x", count: 300)).count == 80)
}

/// Marks every scanned file as read with a given vector and puts them in named groups.
func group(_ sb: Sandbox, _ groups: [String: [String]]) throws {
    var items: [(label: String, description: String, rationale: String, members: [(Int64, Double)])] = []
    for (label, names) in groups.sorted(by: { $0.key < $1.key }) {
        var members: [(Int64, Double)] = []
        for n in names {
            let id = try sb.id(n)
            try sb.store.saveIndexed(fileID: id, analysis: .init(summary: "", docType: "", topics: [], suggestedName: nil, entities: []),
                                     extractMethod: "text", chunks: [(n, unit([0: 1]))], fileVector: unit([0: 1]))
            members.append((id, 1))
        }
        items.append((label, "", "They belong together.", members))
    }
    try sb.store.replaceClusters(items)
}

@Test func existingFolderIsReusedInsteadOfCreatingANewOne() throws {
    // Three resumes already live in "Resumes"; one more sits loose. A second group has no folder yet.
    let sb = try Sandbox(["Resumes/a.txt", "Resumes/b.txt", "Resumes/c.txt", "d.txt", "x.txt", "y.txt", "Trips/readme.txt", "z.txt"])
    try group(sb, ["Arjun Resume Files": ["Resumes/a.txt", "Resumes/b.txt", "Resumes/c.txt", "d.txt"], "Tax Notes": ["x.txt", "y.txt"],
                   "Trip": ["z.txt", "Trips/readme.txt"]])
    let pid = try Organizer(store: sb.store).propose(rootID: sb.root.id, rename: false)
    let ops = try sb.store.planOps(pid)
    let folders = try sb.store.planFolders(pid)
    // Only the loose resume moves, and it goes into the folder that already exists.
    #expect(ops.filter { $0.dst.contains("/Resumes/") }.map { ($0.src as NSString).lastPathComponent } == ["d.txt"])
    #expect(!ops.contains { $0.dst.contains("Arjun Resume Files") })
    #expect(folders.first { $0.name == "Resumes" }?.existing == true)
    // A folder whose name matches the group ("Trips" for "Trip") is reused as well.
    #expect(ops.contains { $0.dst == sb.dir.path + "/Trips/z.txt" })
    // A group with no home gets a new folder.
    #expect(folders.first { $0.name == "Tax Notes" }?.existing == false)
    #expect(ops.filter { $0.dst.contains("/Tax Notes/") }.count == 2)
}

@Test func planFoldersCanBeRenamedAndFilesRetargeted() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt", "d.txt"])
    try group(sb, ["Alpha": ["a.txt", "b.txt"], "Beta": ["c.txt", "d.txt"]])
    let pid = try Organizer(store: sb.store).propose(rootID: sb.root.id, rename: false)
    try sb.store.renamePlanFolder(planID: pid, folder: sb.dir.path + "/Alpha", to: "Renamed/../Alpha2")
    var ops = try sb.store.planOps(pid)
    #expect(ops.filter { $0.dst.hasPrefix(sb.dir.path + "/Alpha/") }.isEmpty)
    let renamed = try sb.store.planFolders(pid).first { $0.groupLabel != "Beta" }!
    #expect(!renamed.name.contains("/") && renamed.groupLabel == renamed.name)
    #expect(try sb.store.clusters().contains { $0.label == renamed.name })       // the group took the new name too

    // Drag c.txt from Beta's folder into the renamed folder: destination and group both change.
    let c = ops.first { $0.src.hasSuffix("/c.txt") }!
    try sb.store.retarget(opID: c.id, toFolder: renamed.folder)
    ops = try sb.store.planOps(pid)
    #expect(ops.first { $0.id == c.id }?.dst == renamed.folder + "/c.txt")
    #expect(try sb.store.cluster(forFile: c.fileID)?.label == renamed.name)

    let r = try FileOperator(store: sb.store).apply(planID: pid)
    #expect(r.moved == 4 && r.skipped.isEmpty)
    #expect(FileManager.default.fileExists(atPath: renamed.folder + "/c.txt"))
    #expect(try FileOperator(store: sb.store).rollback(txID: r.txID).restored == 4)
    #expect(sb.tree() == ["a.txt", "b.txt", "c.txt", "d.txt"])
}

@Test func oneGroupCanBeGatheredFromSeveralFolders() throws {
    let sb = try Sandbox(["a.txt", "b.txt"])
    let other = tempDir()
    write("content of far", other.appendingPathComponent("far.txt"))
    let second = try sb.store.root(try sb.store.addRoot(path: other.path))!
    _ = try Scanner(store: sb.store).scan(root: second)
    let far = try sb.store.files().first { $0.name == "far.txt" }!
    try group(sb, ["Alpha": ["a.txt", "b.txt"]])
    try sb.store.saveIndexed(fileID: far.id, analysis: .init(summary: "", docType: "", topics: [], suggestedName: nil, entities: []),
                             extractMethod: "text", chunks: [("far", unit([0: 1]))], fileVector: unit([0: 1]))
    let alpha = try sb.store.clusters()[0].id
    try sb.store.move(fileIDs: [far.id], toCluster: alpha)

    let pid = try Organizer(store: sb.store).propose(rootID: sb.root.id, rename: false, onlyGroup: alpha)
    let r = try FileOperator(store: sb.store).apply(planID: pid)
    #expect(r.moved == 3 && r.skipped.isEmpty)
    #expect(sb.tree() == ["Alpha", "Alpha/a.txt", "Alpha/b.txt", "Alpha/far.txt"])
    #expect(try sb.store.file(far.id)?.rootID == sb.root.id)                    // it now belongs to the folder it landed in
    #expect(try FileOperator(store: sb.store).rollback(txID: r.txID).restored == 3)
    #expect(FileManager.default.fileExists(atPath: other.path + "/far.txt"))
    #expect(try sb.store.file(far.id)?.rootID == second.id)
}

@Test func suggestionsFollowWhatTheUserPlacedByHand() throws {
    let s = makeStore()
    let root = try s.addRoot(path: "/virtual")
    let a = try addIndexed(s, root: root, name: "a", vector: unit([0: 1, 1: 0.05]))
    let b = try addIndexed(s, root: root, name: "b", vector: unit([0: 1, 1: 0.10]))
    let near = try addIndexed(s, root: root, name: "near", vector: unit([0: 1, 1: 0.08]))
    let far = try addIndexed(s, root: root, name: "far", vector: unit([6: 1]))
    let g = try s.createGroup(label: "Mine", fileIDs: [a, b])
    var sug = try s.suggestions()
    #expect(sug.map { $0.fileID } == [near] && sug[0].clusterID == g)
    #expect(!sug.contains { $0.fileID == far })
    try s.dismissSuggestion(fileID: near, label: "Mine")
    sug = try s.suggestions()
    #expect(sug.isEmpty)
}

@Test func rescanAllQueuesEveryFileAndKeepsPhotoDescriptions() throws {
    let sb = try Sandbox(["a.txt", "b.txt"])
    let a = try sb.id("a.txt"), b = try sb.id("b.txt")
    let one: [Float] = [1, 0]
    let photo = Store.Analysis(summary: "two people cutting a birthday cake", docType: "Photo", topics: [], suggestedName: nil, entities: [])
    try sb.store.saveIndexed(fileID: a, analysis: photo, extractMethod: "vision", chunks: [("x", one)], fileVector: one, contentHash: "h1")
    let plain = Store.Analysis(summary: "", docType: "", topics: [], suggestedName: nil, entities: [])
    try sb.store.saveIndexed(fileID: b, analysis: plain, extractMethod: "text", chunks: [("y", one)], fileVector: one, contentHash: "h2")
    #expect(try sb.store.counts().indexed == 2)

    #expect(try sb.store.markAllPending() == 2)
    #expect(try sb.store.counts().pending == 2 && sb.store.counts().indexed == 0)
    // The description survives, but only for the same bytes.
    #expect(sb.store.storedPhotoDescription(fileID: a, hash: "h1") == "two people cutting a birthday cake")
    #expect(sb.store.storedPhotoDescription(fileID: a, hash: "changed") == nil)
    // A file that was not described by the vision model never reuses anything.
    #expect(sb.store.storedPhotoDescription(fileID: b, hash: "h2") == nil)
}

@Test func fullTextIndexFollowsPassages() throws {
    let sb = try Sandbox(["a.txt", "b.txt"])
    let a = try sb.id("a.txt"), b = try sb.id("b.txt")
    let one: [Float] = [1, 0]
    let none = Store.Analysis(summary: "", docType: "", topics: [], suggestedName: nil, entities: [])
    try sb.store.saveIndexed(fileID: a, analysis: none, extractMethod: "text", chunks: [("Invoices for March, GST 18 percent", one)], fileVector: one)
    try sb.store.saveIndexed(fileID: b, analysis: none, extractMethod: "text", chunks: [("Packing list for Japan", one)], fileVector: one)
    #expect(sb.store.chunkIDs(containing: "invoice").count == 1)        // stemming: invoices -> invoice
    #expect(sb.store.chunkIDs(containing: "voice").isEmpty)             // whole words, not substrings
    #expect(sb.store.chunkIDs(containing: "Japan").count == 1)
    // Re-reading a file replaces its passages in the index too.
    try sb.store.saveIndexed(fileID: b, analysis: none, extractMethod: "text", chunks: [("Rental agreement", one)], fileVector: one)
    #expect(sb.store.chunkIDs(containing: "Japan").isEmpty)
    #expect(sb.store.chunkIDs(containing: "rental").count == 1)
}

@Test func fileTitlesSkipNamesThatSayNothing() {
    #expect(Indexer.meaningfulName("IMG_4831") == nil)
    #expect(Indexer.meaningfulName("untitled") == nil)
    #expect(Indexer.meaningfulName("doc1") == nil)
    #expect(Indexer.meaningfulName("export (3)") == nil)
    #expect(Indexer.meaningfulName("rent_receipts-2024") == "rent receipts 2024")
    #expect(OllamaClient.embedPrompt("x", model: "embeddinggemma", kind: .document, title: "rent receipts") == "title: rent receipts | text: x")
    #expect(OllamaClient.embedPrompt("x", model: "nomic-embed-text", kind: .document, title: "t") == "search_document: t\nx")
}

@Test func trashIsJournaledAndCanBeUndone() throws {
    let sb = try Sandbox(["a.txt", "b.txt"])
    let fakeTrash = tempDir()
    let op = FileOperator(store: sb.store)
    op.trashItem = { url in
        let dst = fakeTrash.appendingPathComponent(url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: dst)
        return dst
    }
    let a = try sb.id("a.txt")
    let r = try op.trash(fileIDs: [a])
    #expect(r.trashed == 1 && r.problems.isEmpty)
    #expect(sb.tree() == ["b.txt"])
    #expect(try sb.store.file(a)?.missing == true)
    #expect(try sb.store.transaction(r.txID)?.trashCount == 1)
    // Undo puts it back where it was.
    let back = try op.rollback(txID: r.txID)
    #expect(back.restored == 1)
    #expect(sb.tree() == ["a.txt", "b.txt"])
    #expect(try sb.store.file(a)?.missing == false)
}

@Test func trashRefusesFilesOutsideAddedFolders() throws {
    let sb = try Sandbox(["a.txt"])
    let a = try sb.id("a.txt")
    // The record points at a real file that is outside every folder added to Sheaf.
    let outside = tempDir().appendingPathComponent("a.txt")
    write("outside", outside)
    try sb.store.db.run("UPDATE files SET path=? WHERE id=?", [.text(outside.path), .int(a)])
    let op = FileOperator(store: sb.store)
    op.trashItem = { _ in Issue.record("must not be called"); return URL(fileURLWithPath: "/") }
    let r = try op.trash(fileIDs: [a])
    #expect(r.trashed == 0)
    #expect(r.problems.first?.contains("outside") == true)
    #expect(FileManager.default.fileExists(atPath: outside.path))
}

@Test func mergingGroupsMovesEveryFileAndDropsTheEmptyGroup() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt"])
    let a = try sb.id("a.txt"), b = try sb.id("b.txt"), c = try sb.id("c.txt")
    let g1 = try sb.store.createGroup(label: "Trip", fileIDs: [a])
    let g2 = try sb.store.createGroup(label: "Tickets", fileIDs: [b, c])
    try sb.store.mergeCluster(g2, into: g1, name: "Japan trip")
    let groups = try sb.store.clusters()
    #expect(groups.count == 1)
    #expect(groups[0].label == "Japan trip" && Set(groups[0].memberIDs) == [a, b, c])
}

@Test func groupSnapshotsUndoHandEdits() throws {
    let sb = try Sandbox(["a.txt", "b.txt"])
    let a = try sb.id("a.txt"), b = try sb.id("b.txt")
    let g1 = try sb.store.createGroup(label: "Trip", fileIDs: [a])
    let g2 = try sb.store.createGroup(label: "Bills", fileIDs: [b])
    let snap = try sb.store.takeGroupSnapshot()
    try sb.store.mergeCluster(g2, into: g1, name: "Everything")
    try sb.store.renameCluster(g1, to: "Renamed")
    #expect(try sb.store.clusters().count == 1)
    try sb.store.restoreGroupSnapshot(snap)
    let groups = try sb.store.clusters().sorted { $0.label < $1.label }
    #expect(groups.map(\.label) == ["Bills", "Trip"])
    #expect(groups.map(\.memberIDs) == [[b], [a]])
}

@Test func combiningUnderTheSourceNameKeepsEveryFilePinnedToIt() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt"])
    let a = try sb.id("a.txt"), b = try sb.id("b.txt"), c = try sb.id("c.txt")
    let trip = try sb.store.createGroup(label: "Trip", fileIDs: [a])
    let tickets = try sb.store.createGroup(label: "Tickets", fileIDs: [b, c])
    // Tickets dropped on Trip, keeping the name "Tickets": the emptied group must be gone first.
    try sb.store.mergeCluster(tickets, into: trip)
    try sb.store.renameCluster(trip, to: "Tickets")
    try sb.store.setClusterNote(trip, description: "Train tickets", rationale: "You combined “Trip” and “Tickets”.")
    let groups = try sb.store.clusters()
    #expect(groups.count == 1)
    #expect(groups[0].label == "Tickets" && Set(groups[0].memberIDs) == [a, b, c])
    #expect(groups[0].description == "Train tickets")
    #expect(Set(try sb.store.pins().filter { $0.value == "Tickets" }.keys) == [a, b, c])
}

@Test func movingFilesBothWaysBetweenTwoGroups() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt", "d.txt"])
    let a = try sb.id("a.txt"), b = try sb.id("b.txt"), c = try sb.id("c.txt"), d = try sb.id("d.txt")
    let one = try sb.store.createGroup(label: "One", fileIDs: [a, b])
    let two = try sb.store.createGroup(label: "Two", fileIDs: [c, d])
    try sb.store.move(fileIDs: [b], toCluster: two)
    try sb.store.move(fileIDs: [c], toCluster: one)
    let g = Dictionary(uniqueKeysWithValues: try sb.store.clusters().map { ($0.id, Set($0.memberIDs)) })
    #expect(g[one] == [a, c] && g[two] == [b, d])
}

@Test func renamingAPlanFolderIsRememberedAsYourName() throws {
    let sb = try Sandbox(["a.txt", "b.txt"])
    try sb.store.replaceClusters([(label: "Old Name", description: "", rationale: "", members: [(try sb.id("a.txt"), 1.0), (try sb.id("b.txt"), 1.0)])])
    let pid = try sb.plan([("a.txt", "Old Name/a.txt"), ("b.txt", "Old Name/b.txt")])
    try sb.store.setPlanFolders(pid, [PlanFolder(folder: sb.dir.path + "/Old Name", note: "", existing: false, groupLabel: "Old Name")])
    try sb.store.renamePlanFolder(planID: pid, folder: sb.dir.path + "/Old Name", to: "Tokyo Trip")
    #expect((sb.store.setting("userLabels") ?? "").contains("tokyo trip"))
}

@Test func sameNamedFilesInOneGroupAreNumberedNotOverwritten() throws {
    // Two different files called invoice.pdf in one group, plus an Invoice.pdf (different letter case)
    // already sitting in the group's existing folder.
    let sb = try Sandbox(["a/invoice.pdf", "b/invoice.pdf", "Bills/Invoice.pdf", "Bills/x.pdf", "Bills/y.pdf"])
    try group(sb, ["Bills": ["a/invoice.pdf", "b/invoice.pdf", "Bills/Invoice.pdf", "Bills/x.pdf", "Bills/y.pdf"]])
    let pid = try Organizer(store: sb.store).propose(rootID: sb.root.id, rename: false)
    let ops = try sb.store.planOps(pid)
    let moves = Dictionary(uniqueKeysWithValues: ops.map { ($0.src.replacingOccurrences(of: sb.dir.path + "/", with: ""), $0.dst.replacingOccurrences(of: sb.dir.path + "/", with: "")) })
    #expect(moves == ["a/invoice.pdf": "Bills/invoice 2.pdf", "b/invoice.pdf": "Bills/invoice 3.pdf"])
    // The preview explains both numbered files: one clashed with the file already in the folder.
    let clashes = sb.store.planClashes(ops)
    #expect(clashes.count == 2)
    #expect(clashes.values.allSatisfy { $0.wanted == "invoice.pdf" })
    #expect(clashes.values.contains { if case .folder = $0.takenBy { return true } else { return false } })
    #expect(clashes.values.allSatisfy { !$0.explanation.isEmpty })
    _ = try FileOperator(store: sb.store).apply(planID: pid)
    #expect(sb.tree().filter { $0.hasPrefix("Bills/") }.sorted() == ["Bills/Invoice.pdf", "Bills/invoice 2.pdf", "Bills/invoice 3.pdf", "Bills/x.pdf", "Bills/y.pdf"])
}

@Test func clashFlagsSayWhenTwoFilesAreExactCopies() throws {
    // Both files have the same bytes, so the flag says keeping one copy loses nothing.
    let sb = try Sandbox(["a/report.pdf", "b/report.pdf", "Docs/x.pdf", "Docs/y.pdf"])
    try "same".write(toFile: sb.dir.path + "/a/report.pdf", atomically: true, encoding: .utf8)
    try "same".write(toFile: sb.dir.path + "/b/report.pdf", atomically: true, encoding: .utf8)
    _ = try Scanner(store: sb.store).scan(root: sb.root)
    try group(sb, ["Docs": ["a/report.pdf", "b/report.pdf", "Docs/x.pdf", "Docs/y.pdf"]])
    // Indexing records a content hash; the group() helper skips that, so record the same one for both copies.
    for n in ["a/report.pdf", "b/report.pdf"] {
        try sb.store.saveIndexed(fileID: try sb.id(n), analysis: .init(summary: "", docType: "", topics: [], suggestedName: nil, entities: []),
                                 extractMethod: "text", chunks: [(n, unit([0: 1]))], fileVector: unit([0: 1]), contentHash: "same-bytes")
    }
    let pid = try Organizer(store: sb.store).propose(rootID: sb.root.id, rename: false)
    let clashes = sb.store.planClashes(try sb.store.planOps(pid))
    #expect(clashes.count == 1)
    #expect(clashes.values.first?.identical == true)
    #expect(clashes.values.first?.explanation.contains("exact copies") == true)
}

@Test func planWithNoClashesReportsNone() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "Docs/c.txt", "Docs/d.txt"])
    try group(sb, ["Docs": ["a.txt", "b.txt", "Docs/c.txt", "Docs/d.txt"]])
    let pid = try Organizer(store: sb.store).propose(rootID: sb.root.id, rename: false)
    #expect(sb.store.planClashes(try sb.store.planOps(pid)).isEmpty)
}

@Test func everyPlannedMoveGetsAShortReasonAboutWhatItSharesWithItsGroup() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt", "d.txt", "Docs/x.txt", "Docs/y.txt"])
    try group(sb, ["Lease": ["a.txt", "b.txt", "c.txt", "d.txt", "Docs/x.txt", "Docs/y.txt"]])
    let a = try sb.id("a.txt"), b = try sb.id("b.txt"), c = try sb.id("c.txt"), d = try sb.id("d.txt")
    try sb.store.upsertRelationship(a, b, kind: "entity", weight: 0.9, explanation: "Both mention Suresh Rao, rent, deposit.")
    try sb.store.upsertRelationship(c, d, kind: "semantic", weight: 0.8, explanation: "Their content is 80% similar in meaning.")
    let pid = try Organizer(store: sb.store).propose(rootID: sb.root.id, rename: false)
    let ops = try sb.store.planOps(pid)
    func brief(_ n: String) -> String { ops.first { ($0.src as NSString).lastPathComponent == n }?.brief ?? "" }
    #expect(brief("a.txt") == "Mentions Suresh Rao, rent")                // a few words, two names at most
    #expect(brief("b.txt") == "Mentions Suresh Rao, rent")
    #expect(brief("c.txt") == "Similar to d")                             // nothing named: points at its closest relative
    #expect(brief("d.txt") == "Similar to c")
    #expect(ops.allSatisfy { $0.brief.count <= 60 })
}
