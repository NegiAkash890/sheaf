import Foundation
import Testing
@testable import SheafCore

/// Things that go wrong half way: Sheaf is stopped, a disk is full, a drive or a folder goes away. All on made-up files.

@Test func stoppedBetweenTheMoveAndTheNoteOfIt() throws {
    let sb = try Sandbox(["a.txt"]), a = sb.dir.path + "/a.txt", b = sb.dir.path + "/b.txt"
    let tx = try sb.store.beginTransaction(planID: 0)
    _ = try sb.store.appendJournal(txID: tx, seq: 1, op: "move", fileID: try sb.id("a.txt"), src: a, dst: b)
    try FileManager.default.moveItem(atPath: a, toPath: b)
    let op = FileOperator(store: sb.store)
    #expect(try op.recoverInterrupted() == [tx])
    #expect(try sb.store.files().first?.path == b)
    let r = try op.rollback(txID: tx)
    #expect(r.restored == 1 && r.problems.isEmpty && sb.tree() == ["a.txt"])
}

@Test func stoppedInTheMiddleOfAnUndo() throws {
    let sb = try Sandbox(["a.txt", "b.txt"]), id = try sb.id("a.txt"), a = sb.dir.path + "/a.txt"
    let op = FileOperator(store: sb.store)
    let r = try op.apply(planID: try sb.plan([("a.txt", "G/a.txt"), ("b.txt", "G/b.txt")]))
    // The file went back, and Sheaf was stopped before it could write that down.
    try FileManager.default.moveItem(atPath: sb.dir.path + "/G/a.txt", toPath: a)
    let back = try op.rollback(txID: r.txID)
    #expect(back.restored == 2 && back.problems.isEmpty)
    #expect(try sb.store.file(id)?.path == a)
    #expect(try sb.store.transaction(r.txID)?.state == "rolled_back")
    #expect(sb.tree() == ["a.txt", "b.txt"])
}

@Test func anotherFileInItsPlaceIsNotTakenForTheOneThatWentBack() throws {
    let sb = try Sandbox(["a.txt"]), op = FileOperator(store: sb.store)
    let r = try op.apply(planID: try sb.plan([("a.txt", "G/a.txt")]))
    try FileManager.default.removeItem(atPath: sb.dir.path + "/G/a.txt")
    untilTheOldFileIsForgotten()
    write("something else altogether, and longer", sb.dir.appendingPathComponent("a.txt"))
    let back = try op.rollback(txID: r.txID)
    #expect(back.restored == 0 && back.problems.count == 1)
}

@Test func aFileThatGoesAwayWhileItIsReadIsReadWhenItIsBack() async throws {
    let sb = try Sandbox(["a.txt"]), f = try #require(try sb.store.files().first)
    try FileManager.default.removeItem(atPath: f.path)
    await #expect(throws: Indexer.Vanished.self) { _ = try await Indexer(store: sb.store, ai: OllamaClient()).prepare(f) }
    #expect(try sb.store.file(f.id)?.status == .pending)
    #expect(sb.store.readText(fileID: f.id, mtime: f.mtime) == nil)          // nothing is remembered of an empty read
}

@Test func aFolderThatBecameALinkIsLeftAlone() throws {
    let sb = try Sandbox(["In/a.txt"]), outside = tempDir().path, fm = FileManager.default
    let pid = try sb.plan([("In/a.txt", "G/a.txt")])
    let id = try sb.id("In/a.txt")
    try fm.moveItem(atPath: sb.dir.path + "/In", toPath: outside + "/In")
    try fm.createSymbolicLink(atPath: sb.dir.path + "/In", withDestinationPath: outside + "/In")
    let op = FileOperator(store: sb.store)
    op.trashItem = { _ in Issue.record("nothing outside may be trashed"); return URL(fileURLWithPath: "/") }
    let r = try op.apply(planID: pid)
    #expect(r.moved == 0 && r.skipped.count == 1)
    #expect(try op.trash(fileIDs: [id]).trashed == 0)
    #expect(fm.fileExists(atPath: outside + "/In/a.txt"))
}

@Test func aLibraryThatCannotBeWrittenAfterAMoveCanStillUndoIt() throws {
    let sb = try Sandbox(["a.txt"]), op = FileOperator(store: sb.store), before = sb.tree()
    let pid = try sb.plan([("a.txt", "G/a.txt")])
    try sb.store.db.exec("CREATE TRIGGER t1 BEFORE UPDATE ON transactions BEGIN SELECT RAISE(ABORT,'disk full'); END")
    try sb.store.db.exec("CREATE TRIGGER t2 BEFORE UPDATE ON journal WHEN OLD.op='move' BEGIN SELECT RAISE(ABORT,'disk full'); END")
    let r = try op.apply(planID: pid)
    #expect(r.error != nil)
    try sb.store.db.exec("DROP TRIGGER t1"); try sb.store.db.exec("DROP TRIGGER t2")
    // Room again: undone without having to open Sheaf anew.
    let back = try op.rollback(txID: r.txID)
    #expect(back.restored == 1 && back.problems.isEmpty && sb.tree() == before)
}

@Test func anUndoThatCouldNotReachTheFilesCanBeTriedAgain() throws {
    let sb = try Sandbox(["a.txt", "b.txt"]), op = FileOperator(store: sb.store), fm = FileManager.default, before = sb.tree()
    let r = try op.apply(planID: try sb.plan([("a.txt", "G/a.txt"), ("b.txt", "G/b.txt")]))
    let away = tempDir().path + "/G"
    try fm.moveItem(atPath: sb.dir.path + "/G", toPath: away)
    #expect(try op.rollback(txID: r.txID).problems.count == 2)
    #expect(try sb.store.transaction(r.txID)?.state == "rolled_back_partial")
    try fm.moveItem(atPath: away, toPath: sb.dir.path + "/G")
    let again = try op.rollback(txID: r.txID)
    #expect(again.restored == 2 && again.problems.isEmpty && sb.tree() == before)
    #expect(try sb.store.transaction(r.txID)?.state == "rolled_back")
    #expect(throws: OpRejected.self) { try op.rollback(txID: r.txID) }
}

@Test func sendingAFileBackToAFolderThatWasRenamedIsRefused() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt", "e.txt", "d.txt", "x.txt", "y.txt"])
    try group(sb, ["Lease": ["a.txt", "b.txt", "c.txt", "e.txt"], "Pottery": ["d.txt", "x.txt", "y.txt"]])
    let pid = try Organizer(store: sb.store).propose(rootID: sb.root.id, rename: false)
    let op = try #require(try sb.store.planOps(pid).first { $0.dst.contains("/Lease/") })
    let was = try sb.store.retarget(opIDs: [op.id], toFolder: sb.root.path + "/Pottery")
    try sb.store.renamePlanFolder(planID: pid, folder: sb.root.path + "/Lease", to: "Lease 2026")
    #expect(throws: OpRejected.self) { try sb.store.putBack(was) }
    #expect(try !sb.store.planOps(pid).contains { $0.dst.contains("/Lease/") })
    // And once the plan was carried out.
    _ = try FileOperator(store: sb.store).apply(planID: pid)
    #expect(throws: OpRejected.self) { try sb.store.putBack(was) }
}

@Test func aFileThatIsNoLibraryIsSaidToBeOne() throws {
    let p = tempDir().appendingPathComponent("t.sqlite")
    try Data("this is not a library, whatever its name says".utf8).write(to: p)
    #expect(throws: (any Error).self) { try Store(path: p.path) }
}

#if !os(Windows)        // there the whole path counts, and Sheaf makes none that is too long
@Test func aNameAsLongAsTheDiskAllowsCanBeMoved() throws {
    let name = String(repeating: "x", count: 251) + ".txt"
    let sb = try Sandbox([name]), op = FileOperator(store: sb.store)
    let r = try op.apply(planID: try sb.plan([(name, "G/" + name)]))
    #expect(r.moved == 1 && r.skipped.isEmpty)
    #expect(try op.rollback(txID: r.txID).restored == 1)
    #expect(sb.tree() == [name])
}
#endif

@Test func aLibraryIsLookedOverOnceAWeek() throws {
    let s = makeStore()
    #expect(!s.isDamaged(every: 7, now: 1_000_000_000))
    #expect(s.setting("lookedOver") != nil)
}
