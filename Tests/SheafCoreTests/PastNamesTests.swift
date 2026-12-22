import Foundation
import Testing
@testable import SheafCore

/// Searches by words only: no model is installed under this name.
private func wordSearch(_ s: Store, _ q: String) async throws -> [SearchHit] {
    try await SemanticSearch(store: s, ai: OllamaClient(embedModel: "sheaf-no-such-model-test")).search(q)
}

@Test func aRenamedFileIsStillFoundByItsOldName() async throws {
    let sb = try Sandbox(["IMG_2231.txt", "other.txt"])
    let id = try sb.id("IMG_2231.txt")
    let op = FileOperator(store: sb.store)
    let r = try op.apply(planID: try sb.plan([("IMG_2231.txt", "Salary/Acme Payslip Mar 2025.txt")]))
    #expect(sb.store.pastNames(fileID: id) == ["IMG_2231.txt"])
    #expect(sb.store.fileIDs(nameContaining: "img-2231") == [id])                  // _ and - are the same
    #expect(sb.store.fileIDs(nameContaining: "img 2231", past: false).isEmpty)

    _ = await Indexer(store: sb.store, ai: OllamaClient(embedModel: "sheaf-no-such-model-test")).readAhead()
    let hit = try await wordSearch(sb.store, "IMG_2231").first
    #expect(hit?.id == id && hit?.formerName == "IMG_2231.txt")
    #expect(hit?.why.contains("was “IMG_2231.txt”") == true)
    // Its new name works as usual and does not mention the old one.
    let now = try await wordSearch(sb.store, "payslip").first
    #expect(now?.id == id && now?.formerName == nil)

    // Undone: the old name is the name again, and the one that was taken back is forgotten.
    _ = try op.rollback(txID: r.txID)
    #expect(sb.store.pastNames(fileID: id).isEmpty)
    #expect(sb.store.fileIDs(nameContaining: "payslip").isEmpty)
}

@Test func everyPastNameIsKeptAndPlainMovesAddNone() throws {
    let sb = try Sandbox(["a.txt", "b.txt"])
    let a = try sb.id("a.txt"), b = try sb.id("b.txt")
    try sb.store.updatePath(fileID: a, newPath: sb.dir.path + "/second.txt")
    try sb.store.updatePath(fileID: a, newPath: sb.dir.path + "/third.txt")
    try sb.store.updatePath(fileID: b, newPath: sb.dir.path + "/Folder/b.txt")
    #expect(Set(sb.store.pastNames(fileID: a)) == ["a.txt", "second.txt"])
    #expect(sb.store.pastNames(fileID: b).isEmpty)
    // Back to an earlier name: that one is current, not past.
    try sb.store.updatePath(fileID: a, newPath: sb.dir.path + "/a.txt")
    #expect(Set(sb.store.pastNames(fileID: a)) == ["second.txt", "third.txt"])
}

/// Libraries from before this table existed get their old names from the undo journal.
@Test func oldNamesAreRecoveredFromTheJournal() throws {
    let sb = try Sandbox(["scan 1.txt", "kept.txt"])
    let id = try sb.id("scan 1.txt"), kept = try sb.id("kept.txt")
    _ = try FileOperator(store: sb.store).apply(planID: try sb.plan([("scan 1.txt", "Bills/Power Bill.txt"), ("kept.txt", "Bills/kept.txt")]))
    try sb.store.db.exec("DROP TABLE past_names")
    try sb.store.db.exec(Schema.migrations.first { $0.contains("CREATE TABLE past_names") }!)
    #expect(sb.store.pastNames(fileID: id) == ["scan 1.txt"])
    #expect(sb.store.pastNames(fileID: kept).isEmpty)
}
