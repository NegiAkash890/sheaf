import Foundation
import Testing
@testable import SheafCore

/// Two collections about different things, read but not named, and no writing model on this Mac.
private func library() throws -> (store: Store, engine: ClusterEngine, ids: [Int64]) {
    let s = makeStore()
    let root = try s.addRoot(path: "/virtual")
    func add(_ name: String, _ text: String, _ v: [Float]) throws -> Int64 {
        _ = try s.upsertScanned(rootID: root, path: "/virtual/\(name)", name: name, ext: "txt", size: 1, mtime: 1, ctime: 1, uti: nil)
        let id = try s.files().first { $0.name == name }!.id
        try s.saveIndexed(fileID: id, analysis: .init(summary: "", docType: "", topics: [], suggestedName: nil, entities: []),
                          extractMethod: "text", chunks: [(text, v)], fileVector: v)
        return id
    }
    let a = try add("pottery one.txt", "Pottery class. Bring clay and glaze for the kiln on Tuesday.", unit([0: 1, 1: 0.1]))
    let b = try add("pottery two.txt", "Pottery kiln firing. The glaze needs a second coat of clay slip.", unit([0: 1, 1: 0.12]))
    let c = try add("orchard one.txt", "Orchard pruning. Apple trees and pear trees need cutting in winter.", unit([5: 1, 6: 0.1]))
    let d = try add("orchard two.txt", "Orchard harvest. Apple crates, pear crates and a ladder.", unit([5: 1, 6: 0.12]))
    try s.replaceClusters([("", "", "", [(a, 1), (b, 1)]), ("", "", "", [(c, 1), (d, 1)])])
    let e = ClusterEngine(store: s, ai: OllamaClient())
    e.plainNames = true
    return (s, e, [a, b, c, d])
}

@Test func collectionsHaveNamesBeforeThereIsAWritingModel() async throws {
    let l = try library()
    #expect(l.engine.waitingForNames().count == 2)
    let named = try await l.engine.nameUnnamed()
    #expect(named.allSatisfy { !$0.label.isEmpty })
    #expect(Set(named.map { $0.label.lowercased() }).count == 2)
    // Done for now, but a writing model would still have something to do.
    #expect(l.engine.waitingForNames().isEmpty)
    let later = ClusterEngine(store: l.store, ai: OllamaClient())
    #expect(later.waitingForNames().count == 2)
}

@Test func aBetterNameTakesThePlaceOfAPlainOne() async throws {
    let l = try library()
    let named = try await l.engine.nameUnnamed()
    let later = ClusterEngine(store: l.store, ai: OllamaClient())
    let first = named[0], second = named[1]
    let cloth = l.store.cloths(for: named.map(\.label), outOf: 12)[first.label.lowercased()]
    // What a writing model does: the new name is kept, the colour of the book too, and it is not asked for again.
    try l.store.replacePlainName(first.id, was: first.label, label: "Weekend Classes", description: "", rationale: "")
    l.store.notePlainLabel("Weekend Classes", plain: false, insteadOf: first.label)
    #expect(l.store.cloths(for: ["Weekend Classes"], outOf: 12)["weekend classes"] == cloth)
    #expect(later.waitingForNames().map(\.id) == [second.id])
    // A name the person typed is theirs.
    try l.store.renameCluster(second.id, to: "Fruit Trees")
    #expect(later.waitingForNames().isEmpty)
    #expect(Set(try l.store.clusters().map(\.label)) == ["Weekend Classes", "Fruit Trees"])
}

@Test func onlyTwoDifferentNamesAreAChoice() {
    let c = NameChoice(id: 7, fileName: "scan0031.pdf", (.apple, "Rent Receipt June"), (.bigger, "Lakeview Receipt"))
    #expect(c?.name(by: .apple) == "Rent Receipt June" && c?.name(by: .bigger) == "Lakeview Receipt" && c?.name(by: .light) == nil)
    #expect(NameChoice(id: 7, fileName: "a", (.apple, "Rent Receipt"), (.bigger, "rent-receipt")) == nil)
    #expect(NameChoice(id: 7, fileName: "a", (.apple, "Rent Receipt"), (.bigger, nil)) == nil)
    #expect(NameChoice(id: 7, fileName: "a", (.apple, "  "), (.bigger, "Rent")) == nil)
    // Nobody is always on the left.
    let sides = (1...4).compactMap { NameChoice(id: $0, fileName: "a", (.apple, "One"), (.bigger, "Two"))?.first.writer }
    #expect(Set(sides) == [.apple, .bigger])
}

@Test func whoeverIsPickedMostWins() {
    #expect(NameChoice.winner([.apple, .bigger, .apple]) == .apple)
    #expect(NameChoice.winner([.apple, .bigger]) == nil)
    #expect(NameChoice.winner([]) == nil)
}

@Test func onlyUnclearNamesAreCompared() throws {
    let s = makeStore()
    let root = try s.addRoot(path: "/virtual")
    let long = String(repeating: "Notes about the garden club and its summer picnic. ", count: 4)
    for (name, text) in [("scan0031.txt", long), ("Garden Club Newsletter.txt", long), ("untitled.txt", "too short")] {
        _ = try s.upsertScanned(rootID: root, path: "/virtual/\(name)", name: name, ext: "txt", size: 1, mtime: 1, ctime: 1, uti: nil)
        let id = try s.files().first { $0.name == name }!.id
        try s.saveIndexed(fileID: id, analysis: .init(summary: "", docType: "", topics: [], suggestedName: nil, entities: []),
                          extractMethod: "text", chunks: [(text, unit([0: 1]))], fileVector: unit([0: 1]))
    }
    #expect(NameComparison(store: s).candidates().map(\.name) == ["scan0031.txt"])
}
