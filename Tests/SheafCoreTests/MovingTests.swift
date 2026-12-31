import Foundation
import Testing
@testable import SheafCore

/// Three collections about different things, a file that is in the wrong one.
private func shelf(named: Bool = true) throws -> (store: Store, ids: [String: Int64]) {
    let s = makeStore()
    let root = try s.addRoot(path: "/virtual")
    var ids: [String: Int64] = [:]
    func add(_ name: String, _ text: String, _ v: [Float]) throws {
        _ = try s.upsertScanned(rootID: root, path: "/virtual/\(name)", name: name, ext: "txt", size: 1, mtime: 1, ctime: 1, uti: nil)
        let id = try s.files().first { $0.name == name }!.id
        try s.saveIndexed(fileID: id, analysis: .init(summary: "", docType: "", topics: [], suggestedName: nil, entities: []),
                          extractMethod: "text", chunks: [(text, v)], fileVector: v)
        ids[name] = id
    }
    try add("pottery one.txt", "Pottery class. Bring clay and glaze for the kiln on Tuesday.", unit([0: 1, 1: 0.1]))
    try add("pottery two.txt", "Pottery kiln firing. The glaze needs a second coat of clay slip.", unit([0: 1, 1: 0.12]))
    try add("orchard one.txt", "Orchard pruning. Apple trees and pear trees need cutting in winter.", unit([5: 1, 6: 0.1]))
    try add("orchard two.txt", "Orchard harvest. Apple crates, pear crates and a ladder.", unit([5: 1, 6: 0.12]))
    try add("sailing one.txt", "Sailing knots and rigging for the regatta.", unit([7: 1, 4: 0.1]))
    try add("sailing two.txt", "Sailing regatta course and rigging notes.", unit([7: 1, 4: 0.12]))
    try add("glaze recipes.txt", "Glaze recipes for the pottery kiln.", unit([0: 1, 1: 0.2, 5: 0.3]))
    func g(_ label: String, _ names: [String]) -> (label: String, description: String, rationale: String, members: [(Int64, Double)]) {
        (named ? label : "", "", "", names.map { (ids[$0]!, 1) })
    }
    try s.replaceClusters([g("Pottery", ["pottery one.txt", "pottery two.txt"]), g("Orchard", ["orchard one.txt", "orchard two.txt", "glaze recipes.txt"]),
                           g("Sailing", ["sailing one.txt", "sailing two.txt"])])
    return (s, ids)
}

@Test func theCollectionsMostLikeAFileComeFirst() throws {
    let l = try shelf()
    let books = try l.store.clusters()
    let file = l.ids["glaze recipes.txt"]!
    let near = l.store.closestCollections(to: [file], among: books.filter { !$0.memberIDs.contains(file) })
    #expect(near.first == books.first { $0.label == "Pottery" }?.id)
    #expect(near.count == 2)
    #expect(l.store.closestCollections(to: [file], among: books, limit: 1).count == 1)
    #expect(l.store.closestCollections(to: [], among: books).isEmpty)
    #expect(l.store.closestCollections(to: [987_654], among: books).isEmpty)
}

@Test func placesAreFoundByTheStartOfAName() {
    let names = ["Home Rent", "Current Bills", "Rent Receipts", "Résumés", "College › First Half"]
    #expect(PlaceFinder.matches("rent", in: names) == [2, 0, 1])          // starts with it, then a word that does, then inside a word
    #expect(PlaceFinder.matches("  ", in: names) == [0, 1, 2, 3, 4])
    #expect(PlaceFinder.matches("resume", in: names) == [3])
    #expect(PlaceFinder.matches("first", in: names) == [4])
    #expect(PlaceFinder.matches("rent home", in: names) == [0])
    #expect(PlaceFinder.matches("boat", in: names).isEmpty)
}

@Test func severalMovesGoToOneFolderAndBack() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt", "e.txt", "d.txt", "x.txt", "y.txt"])
    try group(sb, ["Lease": ["a.txt", "b.txt", "c.txt", "e.txt"], "Pottery": ["d.txt", "x.txt", "y.txt"]])
    let pid = try Organizer(store: sb.store).propose(rootID: sb.root.id, rename: false)
    let before = try sb.store.planOps(pid)
    let two = before.filter { $0.dst.contains("/Lease/") }.prefix(2)
    try sb.store.setApproved(opID: two.first!.id, false)
    let was = try sb.store.planOps(pid), snap = try sb.store.takeGroupSnapshot()
    let pottery = sb.root.path + "/Pottery"
    let earlier = try sb.store.retarget(opIDs: two.map(\.id), toFolder: pottery)
    #expect(earlier.count == 2)
    let now = try sb.store.planOps(pid).filter { op in two.contains { $0.id == op.id } }
    #expect(now.allSatisfy { ($0.dst as NSString).deletingLastPathComponent == pottery && $0.approved })
    // They are in that collection too, and only there.
    let books = try sb.store.clusters()
    #expect(books.first { $0.label == "Pottery" }?.memberIDs.count == 5)
    #expect(books.first { $0.label == "Lease" }?.memberIDs.count == 2)
    // There already: nothing to do, and nothing to undo.
    #expect(try sb.store.retarget(opIDs: two.map(\.id), toFolder: pottery).isEmpty)
    try sb.store.putBack(earlier, snapshot: snap)
    #expect(try sb.store.planOps(pid) == was)
    #expect(try sb.store.clusters().first { $0.label == "Lease" }?.memberIDs.count == 4)
}

@Test func aMoveCanGoToAFolderThatIsNotThereYet() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt"])
    try group(sb, ["Lease": ["a.txt", "b.txt", "c.txt"]])
    let pid = try Organizer(store: sb.store).propose(rootID: sb.root.id, rename: false)
    let op = try #require(try sb.store.planOps(pid).first)
    try sb.store.retarget(opIDs: [op.id], toFolder: sb.root.path + "/Shed")
    try sb.store.renamePlanFolder(planID: pid, folder: sb.root.path + "/Shed", to: "Garden Shed")
    _ = try FileOperator(store: sb.store).apply(planID: pid)
    #expect(sb.tree().contains("Garden Shed/" + (op.dst as NSString).lastPathComponent))
}

@Test func noCollectionIsLeftWithoutAName() async throws {
    // The writing model that is set gives no answer: names from the files stand in, and the AI has another go later.
    let l = try shelf(named: false)
    let engine = ClusterEngine(store: l.store, ai: OllamaClient(chatModel: "no-such-model"))
    let named = try await engine.nameUnnamed()
    #expect(named.count == 3 && named.allSatisfy { !$0.label.isEmpty })
    #expect(Set(named.map { $0.label.lowercased() }).count == 3)
    #expect(engine.waitingForNames().count == 3)
}

@Test func stoppingWhileNamesAreWrittenLeavesNoneBlank() async throws {
    let l = try shelf(named: false)
    let engine = ClusterEngine(store: l.store, ai: OllamaClient(chatModel: "no-such-model"))
    let named = try await engine.nameUnnamed(isCancelled: { true })
    #expect(named.count == 3 && named.allSatisfy { !$0.label.isEmpty })
}
