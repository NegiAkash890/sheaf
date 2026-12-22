import Foundation
import Testing
@testable import SheafCore

@Test func twoCorrectionsMakeAFilingRuleAndOneDoesNot() {
    let kinds: [Int64: String] = [1: "payslip", 2: "payslip", 3: "payslip", 4: "receipt", 5: "receipt", 6: "marksheet"]
    func rules(_ pins: [Int64: String], _ no: Set<String> = []) -> [String: String] { Learning.filing(pins: pins, kinds: kinds, forgotten: no) }
    #expect(rules([1: "Career"]).isEmpty)
    #expect(rules([1: "Career", 2: "Career"]) == ["payslip": "Career"])
    // Split evidence teaches nothing, and neither do files taken out of every collection.
    #expect(rules([1: "Career", 2: "Career", 3: "Money"]).isEmpty)
    #expect(rules([1: "", 2: ""]).isEmpty)
    // Receipts go with what they are for.
    #expect(rules([4: "Goa", 5: "Goa"]).isEmpty)
    #expect(rules([1: "Career", 2: "Career"], ["payslip|Career"]).isEmpty)
}

@Test func theFileOpenedForASearchIsRememberedAndTheHabitCanChange() throws {
    let s = try Store(path: ":memory:")
    let root = try s.addRoot(path: "/virtual")
    for n in ["a.pdf", "b.pdf"] {
        _ = try s.upsertScanned(rootID: root, path: "/virtual/\(n)", name: n, ext: "pdf", size: 1, mtime: 1, ctime: 1, uti: nil)
    }
    let a = try s.files().first { $0.name == "a.pdf" }!.id, b = try s.files().first { $0.name == "b.pdf" }!.id
    try s.recordPick(query: "my rent agreement", fileID: a)
    #expect(s.picks(for: "agreement rent")[a]?.usual == false)
    #expect(s.lessons().isEmpty)
    try s.recordPick(query: "rent agreement", fileID: a)
    #expect(s.picks(for: "the rent agreement")[a]?.usual == true)
    #expect(s.picks(for: "rent").isEmpty)
    #expect(s.lessons().map(\.text) == ["“agreement rent” brings up a.pdf first"])
    for _ in 0..<2 { try s.recordPick(query: "rent agreement", fileID: b) }
    #expect(s.picks(for: "rent agreement")[a] == nil)
    #expect(s.picks(for: "rent agreement")[b]?.usual == true)
    try s.forget(s.lessons()[0])
    #expect(s.lessons().isEmpty)
}

@Test func correctionsAreCountedByMonth() throws {
    let s = try Store(path: ":memory:")
    try s.recordCorrection(files: 3)
    let c = s.corrections()
    #expect(c.recent == 3 && c.before == 0)
    #expect(s.corrections(now: Store.now + 40 * 86_400).before == 3)
}

@Test func theShelfHoldsOnlyCollectionsYouMadeOrNamed() throws {
    let s = try Store(path: ":memory:")
    let root = try s.addRoot(path: "/virtual")
    var ids: [Int64] = []
    for n in ["a.pdf", "b.pdf", "c.pdf"] {
        _ = try s.upsertScanned(rootID: root, path: "/virtual/\(n)", name: n, ext: "pdf", size: 1, mtime: 1, ctime: 1, uti: nil)
        ids.append(try s.files().first { $0.name == n }!.id)
    }
    try s.replaceClusters([(label: "Suggested", description: "", rationale: "Sheaf's idea", members: [(ids[1], 1.0), (ids[2], 1.0)])], tiers: [:])
    // Two files: a suggested collection of one is not shown at all.
    try s.createGroup(label: "Mine", fileIDs: [ids[0]])
    #expect(try s.madeByHand(s.clusters()).map(\.label) == ["Mine"])
    let c = try s.clusters().first { $0.label == "Suggested" }!
    try s.renameCluster(c.id, to: "Now mine")
    #expect(Set(try s.madeByHand(s.clusters()).map(\.label)) == ["Mine", "Now mine"])
}
