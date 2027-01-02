import Foundation
import Testing
@testable import SheafCore

// One test for each flaw found in the review of 23 December 2026.

// MARK: Canvas

private func day(_ y: Int, _ m: Int, _ d: Int) -> Date { DateComponents(calendar: Calendar(identifier: .gregorian), year: y, month: m, day: d).date! }

@Test func anAgreementThatStartsLaterDoesNotStopCanvas() {
    let lease = PassageChecks.FileInfo(id: 1, name: "new lease.pdf", pages: [(1, "RENTAL AGREEMENT\nTerm: 11 months from 1 February 2027\nMonthly rent: Rs. 30,000 payable by the 5th")], hash: nil)
    let receipt = PassageChecks.FileInfo(id: 2, name: "receipt.pdf", pages: [(1, "RENT RECEIPT\nReceived from Riya Kapoor\nRs. 28,500 for November 2026")], hash: nil)
    let checks = PassageChecks.run([lease, receipt], today: day(2026, 12, 23))
    #expect(!checks.contains { $0.verdict == .missing && $0.id == "series:rent" })
}

@Test func aHugeNumberIsStillWrittenOut() {
    #expect(PassageChecks.rupees(342_000) == "₹3,42,000")
    #expect(PassageChecks.rupees(1e22).hasPrefix("₹1"))
}

// MARK: Collections

@Test func filesThatCouldNotBeReadKeepTheirCollection() async throws {
    let sb = try Sandbox(["one.txt", "two.txt", "three.txt"])
    try group(sb, ["Old": ["one.txt", "two.txt", "three.txt"]])
    let ids = Set(try sb.store.files().map(\.id))
    try sb.store.createGroup(label: "Goa Trip", fileIDs: Array(ids))
    let engine = ClusterEngine(store: sb.store, ai: OllamaClient())

    // One fails while being read again: it stays, beside the others.
    try sb.store.setFailed(fileID: try sb.id("two.txt"), error: "out of memory")
    _ = try await engine.recluster(isCancelled: { true })
    #expect(Set(try sb.store.clusters().first { $0.label == "Goa Trip" }?.memberIDs ?? []) == ids)

    // All of them fail: the collection is still there, whole.
    for id in ids { try sb.store.setFailed(fileID: id, error: "out of memory") }
    _ = try await engine.recluster(isCancelled: { true })
    #expect(Set(try sb.store.clusters().first { $0.label == "Goa Trip" }?.memberIDs ?? []) == ids)

    #expect(try sb.store.requeueFailed() == 3)
    #expect(try sb.store.counts().pending == 3)
}

@Test func aFileDroppedIntoACollectionStillBeingNamedStaysThere() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt", "loner.txt"])
    let a = try sb.id("a.txt"), b = try sb.id("b.txt"), c = try sb.id("c.txt"), loner = try sb.id("loner.txt")
    try sb.store.replaceClusters([(label: "", description: "", rationale: "", members: [(a, 1), (b, 1)])])
    let id = try #require(try sb.store.clusters().first?.id)
    try sb.store.removeFromGroups(fileIDs: [loner])          // "keep on its own"
    try sb.store.move(fileIDs: [c], toCluster: id)
    #expect(try sb.store.pins()[c] == nil)                    // nothing to pin it to yet
    try sb.store.nameCluster(id, label: "Goa Trip", description: "", rationale: "")
    #expect(try sb.store.pins()[c] == "Goa Trip")
    #expect(try sb.store.pins()[loner] == "")
}

@Test func namingACollectionByHandDoesNotGatherFilesKeptOnTheirOwn() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "loner.txt"])
    let loner = try sb.id("loner.txt")
    try sb.store.replaceClusters([(label: "", description: "", rationale: "", members: [(try sb.id("a.txt"), 1), (try sb.id("b.txt"), 1)])])
    try sb.store.removeFromGroups(fileIDs: [loner])
    try sb.store.renameCluster(try #require(try sb.store.clusters().first?.id), to: "Goa Trip")
    #expect(try sb.store.pins()[loner] == "")
}

@Test func undoStillWorksWhenAFileHasSinceBeenForgotten() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt"])
    let ids = try ["a.txt", "b.txt", "c.txt"].map { try sb.id($0) }
    _ = try sb.store.createGroup(label: "Trip", fileIDs: ids)
    let snap = try sb.store.takeGroupSnapshot()
    try sb.store.removeFromGroups(fileIDs: [ids[0]])
    try sb.store.db.run("DELETE FROM files WHERE id=?", [.int(ids[2])])
    try sb.store.restoreGroupSnapshot(snap)
    #expect(Set(try sb.store.clusters().first { $0.label == "Trip" }?.memberIDs ?? []) == Set(ids.prefix(2)))
}

// MARK: Files moved in Finder

@Test func aFileMovedOrRenamedInFinderKeepsItsPlace() throws {
    let sb = try Sandbox(["ticket.txt", "hotel booking.txt", "x.txt"])
    let ticket = try sb.id("ticket.txt"), hotel = try sb.id("hotel booking.txt")
    try group(sb, ["Goa Trip": ["ticket.txt", "hotel booking.txt"]])
    let old = try #require(try sb.store.file(hotel))
    try sb.store.db.run("UPDATE files SET content_hash=? WHERE id=?", [.opt(Indexer.contentHash(path: old.path, size: old.size)), .int(hotel)])

    let fm = FileManager.default
    try fm.createDirectory(atPath: sb.dir.path + "/Trips", withIntermediateDirectories: true)
    try fm.moveItem(atPath: sb.dir.path + "/ticket.txt", toPath: sb.dir.path + "/Trips/ticket.txt")       // moved
    try fm.moveItem(atPath: sb.dir.path + "/hotel booking.txt", toPath: sb.dir.path + "/Goa hotel.txt")   // renamed
    let s = try Scanner(store: sb.store).scan(root: sb.root)
    #expect(s.followed == 2 && s.added == 0 && s.removed == 0)
    #expect(try sb.store.file(ticket)?.path == sb.dir.path + "/Trips/ticket.txt")
    #expect(try sb.store.file(hotel)?.name == "Goa hotel.txt")
    #expect(try sb.store.file(hotel)?.status == .indexed)                 // not read again
    #expect(Set(try sb.store.clusters().first?.memberIDs ?? []) == [ticket, hotel])
}

@Test func aNewFileThatOnlyLooksLikeAMissingOneIsNew() throws {
    let sb = try Sandbox(["ticket.txt", "x.txt"])
    let id = try sb.id("ticket.txt")
    try group(sb, ["Goa Trip": ["ticket.txt", "x.txt"]])
    let f = try #require(try sb.store.file(id))
    try sb.store.db.run("UPDATE files SET content_hash='something else' WHERE id=?", [.int(id)])
    // Same size, same date, other content.
    try FileManager.default.removeItem(atPath: f.path)
    let other = sb.dir.appendingPathComponent("other.txt")
    write(String(repeating: "z", count: Int(f.size)), other)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: f.mtime)], ofItemAtPath: other.path)
    let s = try Scanner(store: sb.store).scan(root: sb.root)
    #expect(s.followed == 0 && s.added == 1 && s.removed == 1)
}

@Test func halfFinishedDownloadsAreLeftAlone() throws {
    let sb = try Sandbox(["notes.txt", "film.mp4.crdownload", "paper.pdf.part"])
    #expect(try sb.store.files().map(\.name) == ["notes.txt"])
}

// MARK: What is kept about files that are gone

@Test func textOfAFileGoneForAMonthIsForgotten() throws {
    let sb = try Sandbox(["a.txt", "b.txt"])
    try group(sb, ["Trip": ["a.txt", "b.txt"]])
    let a = try sb.id("a.txt")
    try sb.store.savePages(fileID: a, pages: ["a private sentence about Lisbon"], method: "text", mtime: 1)
    try FileManager.default.removeItem(atPath: sb.dir.path + "/a.txt")
    _ = try Scanner(store: sb.store).scan(root: sb.root)
    let now = Date().timeIntervalSince1970
    #expect(try sb.store.forgetTextOfMissing(now: now + 29 * 86_400) == 0)
    #expect(try sb.store.forgetTextOfMissing(now: now + 31 * 86_400) == 1)
    #expect(try sb.store.db.query("SELECT 1 FROM pages WHERE file_id=?", [.int(a)]).isEmpty)
    #expect(try sb.store.db.query("SELECT 1 FROM chunks WHERE file_id=?", [.int(a)]).isEmpty)
    #expect(try sb.store.db.query("SELECT rowid FROM pages_fts WHERE pages_fts MATCH 'lisbon'").isEmpty)
    #expect(try sb.store.db.query("SELECT 1 FROM cluster_members WHERE file_id=?", [.int(a)]).count == 1)
    #expect(try sb.store.forgetTextOfMissing(now: now + 60 * 86_400) == 0)          // once is enough
    // It comes back: read afresh, in the same collection.
    write("content of a.txt", sb.dir.appendingPathComponent("a.txt"))
    _ = try Scanner(store: sb.store).scan(root: sb.root)
    #expect(try sb.store.file(a)?.status == .pending)
}

// MARK: Organise

@Test func organiseNeverPicksAnAppALibraryOrAProject() throws {
    let sb = try Sandbox(["a.txt", "b.txt"])
    for d in ["Zoom.app", "Photos Library.photoslibrary", "Photos", "Goa Trip"] {
        try FileManager.default.createDirectory(atPath: sb.dir.path + "/" + d, withIntermediateDirectories: true)
    }
    write("{}", sb.dir.appendingPathComponent("Kitebase Code/package.json"))
    let members = try sb.store.files(), organizer = Organizer(store: sb.store)
    func home(_ label: String) -> String { (organizer.home(for: members, root: sb.root, label: label).folder as NSString).lastPathComponent }
    #expect(home("Zoom") == "Zoom")
    #expect(home("Photos Library") == "Photos Library")
    #expect(home("Kitebase Code") == "Kitebase Code Files")    // beside the project, not in it
    #expect(home("Photo") == "Photos")                         // the same name, but for the plural
    #expect(home("Goa Trip Photos") == "Goa Trip")             // not "Photos"
    #expect(home("Acorn Photos") == "Acorn Photos")
}

@Test func nothingIsMovedIntoAnApp() throws {
    let sb = try Sandbox(["a.txt"])
    try FileManager.default.createDirectory(atPath: sb.dir.path + "/Zoom.app", withIntermediateDirectories: true)
    let r = try FileOperator(store: sb.store).apply(planID: try sb.plan([("a.txt", "Zoom.app/a.txt")]))
    #expect(r.moved == 0 && r.skipped.count == 1)
}

@Test func filesWithLongOrOddNamesCanBeOrganised() throws {
    let long = String(repeating: "statement ", count: 11) + "2026.txt"
    #if os(Windows)
    let mark = ""        // no file there can have a question mark in its name
    #else
    let mark = "?"
    #endif
    let odd = "is this it\(mark)  yes.txt"
    let sb = try Sandbox([long, odd])
    let r = try FileOperator(store: sb.store).apply(planID: try sb.plan([(long, "Bank/" + long), (odd, "Bank/is this it\(mark)  yes 2.txt")]))
    #expect(r.moved == 2 && r.skipped.isEmpty)
    // A name Sheaf makes up still has to be a clean one.
    let again = try Sandbox(["a.txt"])
    #expect(try FileOperator(store: again.store).apply(planID: try again.plan([("a.txt", "Bank/what?.txt")])).skipped.count == 1)
    #expect(PathSafety.keepsName("report 2.pdf", of: "report.pdf") && !PathSafety.keepsName("report final.pdf", of: "report.pdf"))
}

@Test func aChangeThatCannotBeFullyUndoneSaysSoAndStaysUndoable() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt"])
    let pid = try sb.plan([("a.txt", "G/a.txt"), ("b.txt", "G/b.txt"), ("c.txt", "H/c.txt")])
    let op = FileOperator(store: sb.store)
    op.failAfterMoves = 2
    // Something else takes one file's old place in the meantime.
    op.beforeUndo = { write("in the way", sb.dir.appendingPathComponent("a.txt")) }
    let r = try op.apply(planID: pid)
    #expect(!r.rolledBack && r.moved == 1 && r.stuck.count == 1)
    #expect(try sb.store.transaction(r.txID)?.state == "interrupted")
    #expect(FileManager.default.fileExists(atPath: sb.dir.path + "/b.txt"))              // the other one is back
    // Out of the way again: undo finishes the job.
    try FileManager.default.removeItem(atPath: sb.dir.path + "/a.txt")
    #expect(try op.rollback(txID: r.txID).problems.isEmpty)
    #expect(sb.tree() == ["a.txt", "b.txt", "c.txt"])
}

@Test func aPlanThatWasPutBackCanBeTriedAgain() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt"])
    let pid = try sb.plan([("a.txt", "G/a.txt"), ("b.txt", "G/b.txt"), ("c.txt", "H/c.txt")])
    let op = FileOperator(store: sb.store)
    op.failAfterMoves = 2
    #expect(try op.apply(planID: pid).rolledBack)
    op.failAfterMoves = nil
    #expect(try op.apply(planID: pid).moved == 3)
}

@Test func aFileTrashedJustBeforeACrashCanStillBePutBack() throws {
    let sb = try Sandbox(["a.txt", "b.txt"])
    let bin = tempDir(), a = try sb.id("a.txt")
    let tx = try sb.store.beginTransaction(planID: 0)
    _ = try sb.store.appendJournal(txID: tx, seq: 1, op: "trash", fileID: a, src: sb.dir.path + "/a.txt", dst: "")
    try FileManager.default.moveItem(atPath: sb.dir.path + "/a.txt", toPath: bin.path + "/a.txt")
    // The app stopped here, before writing down where the file went.
    let op = FileOperator(store: sb.store)
    op.trashFolder = bin
    #expect(try op.recoverInterrupted() == [tx])
    #expect(try sb.store.file(a)?.missing == true)
    #expect(try op.rollback(txID: tx).restored == 1)
    #expect(sb.tree() == ["a.txt", "b.txt"])
    #expect(try sb.store.file(a)?.missing == false)
}

// MARK: Search

@Test func everydayWordsAreLookedForNotFilteredBy() {
    func labels(_ q: String) -> [String] { QueryFilters.parse(q).filters.map(\.label) }
    for q in ["movie ticket", "excel certificate", "presentation skills certificate", "font licence", "song lyrics", "music class receipt",
              "image rights agreement", "archive of tax papers", "scripts for the play", "photo id"] { #expect(labels(q).isEmpty, "\(q)") }
    #expect(labels("movies") == ["Videos"])
    #expect(labels("goa trip video") == ["Videos"])
    #expect(labels("photos of goa") == ["Images"])
    #expect(labels("excel files about budget") == ["Spreadsheets"])
    #expect(labels("archives from last week") == ["Archives", "Last week"])
    #expect(labels("scripts") == ["Code"])
    #expect(labels("photo?") == ["Images"])
}

@Test func aKindNothingFitsGivesWayToTheWords() async throws {
    let sb = try Sandbox(["course.txt"])
    try sb.store.savePages(fileID: try sb.id("course.txt"), pages: ["Training certificate for budget planning"], method: "text", mtime: 1)
    let engine = SemanticSearch(store: sb.store, ai: OllamaClient(embedModel: "sheaf-no-such-model-test"))
    let hits = try await engine.search("training certificate excel")
    #expect(hits.map(\.file.name) == ["course.txt"])
    #expect(hits.first?.beyondKind == true)
}

// MARK: Reading

@Test func aScanWithAStampOnItCountsAsAScan() {
    #expect(TextExtractor.mostlyScanned(["", ""]))
    #expect(TextExtractor.mostlyScanned(Array(repeating: "Scanned by CamScanner", count: 5)))
    #expect(!TextExtractor.mostlyScanned([String(repeating: "A page of a real letter. ", count: 20)]))
    #expect(!TextExtractor.mostlyScanned(["", String(repeating: "A page of a real letter. ", count: 20), "", "", ""]))
}

@Test func peopleOneLetterApartAreTwoPeople() {
    func merged(_ a: String, _ b: String) -> Int {
        NameChecker.mergeMisspellings([.init(id: 1, name: a, type: "person", files: [1, 2, 3]), .init(id: 2, name: b, type: "person", files: [4])]).count
    }
    #expect(merged("Karan Shah", "Kiran Shah") == 2)
    #expect(merged("Arjun Kapoor", "Arjn Kapoor") == 1)       // a letter lost in scanning
    #expect(merged("Mr. Arjun Kapoor", "arjun kapoor") == 1)
}

// MARK: Database

@Test func aKeptStatementFollowsChangesToItsTable() throws {
    let db = makeStore().db
    try db.exec("CREATE TABLE t(a INTEGER)")
    for i in 1...3 { try db.run("INSERT INTO t VALUES(?)", [.int(Int64(i))]) }
    #expect(try db.query("SELECT * FROM t").count == 3)
    try db.exec("ALTER TABLE t ADD COLUMN b TEXT DEFAULT 'x'")
    #expect(try db.query("SELECT * FROM t").allSatisfy { $0["b"].string == "x" })
    // A value left out of the next run must not linger from the one before.
    try db.run("INSERT INTO t(a, b) VALUES(?, ?)", [.int(9), .text("y")])
    try db.run("INSERT INTO t(a, b) VALUES(?, ?)", [.int(9)])
    #expect(try db.query("SELECT b FROM t WHERE a=9 ORDER BY rowid").map { $0["b"].string } == ["y", nil])
}
