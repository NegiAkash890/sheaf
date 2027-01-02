import Foundation
import Testing
@testable import SheafCore

// Collections the person made or named are theirs: whatever comes later, they keep their files and their names.

private func sort(_ s: Store, _ ids: [Int64]) async throws -> [Cluster] {
    try RelationshipEngine(store: s).update(fileIDs: ids)
    return try await ClusterEngine(store: s, ai: OllamaClient(embedModel: "sheaf-no-such-model-test")).recluster(isCancelled: { true })
}
private func files(_ c: [Cluster], _ name: String) -> Set<Int64> { Set(c.first { $0.label == name }?.memberIDs ?? []) }

@Test func aRenamedCollectionKeepsItsFilesWhenOthersCome() async throws {
    let s = makeStore(), root = try s.addRoot(path: "/virtual")
    // Two things in one collection, which sorting would part: the person wants them together.
    let clay = try (0..<4).map { try addIndexed(s, root: root, name: "clay \($0)", vector: unit([0: 1, 5: 0.01 * Float($0)])) }
    let pumps = try (0..<4).map { try addIndexed(s, root: root, name: "pump \($0)", vector: unit([1: 1, 6: 0.01 * Float($0)])) }
    try s.replaceClusters([(label: "Papers", description: "", rationale: "", members: (clay + pumps).map { ($0, 0.0) })])
    try s.renameCluster(try #require(s.clusters().first?.id), to: "Riya's things")
    var now = try await sort(s, clay + pumps)
    #expect(files(now, "Riya's things") == Set(clay + pumps))
    // New files that have nothing to do with it make a pile of their own.
    let birds = try (0..<5).map { try addIndexed(s, root: root, name: "bird \($0)", vector: unit([2: 1, 7: 0.01 * Float($0)])) }
    now = try await sort(s, birds)
    #expect(files(now, "Riya's things") == Set(clay + pumps))
    #expect(now.contains { Set($0.memberIDs) == Set(birds) })
    #expect(s.madeByHand(now).map(\.label) == ["Riya's things"])
    // It teaches nothing, and nobody is told that they put these files there.
    #expect(try s.pins().isEmpty)
}

@Test func aNewCollectionTakesNothingFromTheOthers() async throws {
    let s = makeStore(), root = try s.addRoot(path: "/virtual")
    let all = try (0..<9).map { try addIndexed(s, root: root, name: "clay \($0)", vector: unit([0: 1, 5: 0.01 * Float($0)])) }
    try s.replaceClusters([(label: "Clay", description: "", rationale: "", members: all.prefix(4).map { ($0, 0.0) }),
                           (label: "More clay", description: "", rationale: "", members: all.dropFirst(4).map { ($0, 0.0) })])
    try s.renameCluster(try #require(s.clusters().first { $0.label == "Clay" }?.id), to: "Pottery")
    try s.createGroup(label: "For the fair", fileIDs: Array(all.suffix(3)))
    let now = try await sort(s, all)
    #expect(files(now, "Pottery").isSuperset(of: all.prefix(4)) && files(now, "For the fair").isSuperset(of: all.suffix(3)))
    #expect(Set(s.madeByHand(now).map(\.label)) == ["Pottery", "For the fair"])
    // Better names are for Sheaf's own collections, not for these.
    _ = try ClusterEngine(store: s, ai: OllamaClient()).dropGivenNames()
    #expect(try Set(s.madeByHand(s.clusters()).map(\.label)) == ["Pottery", "For the fair"])
}

@Test func whatIsMovedOutByHandStaysOut() async throws {
    let s = makeStore(), root = try s.addRoot(path: "/virtual")
    let all = try (0..<5).map { try addIndexed(s, root: root, name: "clay \($0)", vector: unit([0: 1, 5: 0.01 * Float($0)])) }
    try s.replaceClusters([(label: "Clay", description: "", rationale: "", members: all.map { ($0, 0.0) })])
    try s.renameCluster(try #require(s.clusters().first?.id), to: "Pottery")
    try s.removeFromGroups(fileIDs: [all[0]])
    let now = try await sort(s, all)
    #expect(files(now, "Pottery") == Set(all.dropFirst()))
    // Removing the folder is what ends it, and Sheaf can say so before.
    #expect(try s.ownCollections(with: root) == ["Pottery"])
    try s.removeRoot(root)
    #expect(try s.clusters().isEmpty)
}

@Test func aCollectionOfOneFileIsShown() async throws {
    let s = makeStore(), root = try s.addRoot(path: "/virtual")
    let all = try (0..<4).map { try addIndexed(s, root: root, name: "clay \($0)", vector: unit([0: 1, 5: 0.01 * Float($0)])) }
    try s.replaceClusters([(label: "Clay", description: "", rationale: "", members: all.map { ($0, 0.0) })])
    try s.createGroup(label: "Just this", fileIDs: [all[0]])
    let state = try LocalService(store: s, client: { OllamaClient() }) { _ in }.state()
    let shown = (state["collections"] as? [[String: Any]] ?? [])
    #expect(shown.contains { $0["name"] as? String == "Just this" && $0["mine"] as? Bool == true && $0["files"] as? Int == 1 })
}
