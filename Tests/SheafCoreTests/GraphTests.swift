import Foundation
import Testing
@testable import SheafCore

func unit(_ dims: [Int: Float], n: Int = 8) -> [Float] {
    var v = [Float](repeating: 0, count: n)
    for (i, x) in dims { v[i] = x }
    return VectorMath.normalize(v)
}

/// Inserts an already-"understood" file with a given vector and entities.
func addIndexed(_ s: Store, root: Int64, name: String, vector: [Float], entities: [String] = []) throws -> Int64 {
    _ = try s.upsertScanned(rootID: root, path: "/virtual/\(name)", name: name, ext: "txt", size: 1, mtime: 1, ctime: 1, uti: nil)
    let id = try s.files().first { $0.name == name }!.id
    try s.saveIndexed(fileID: id, analysis: .init(summary: name, docType: "note", topics: [], suggestedName: nil,
                                                  entities: entities.map { ($0, "person") }),
                      extractMethod: "text", chunks: [("\(name). A short note with enough words in it to count as a real document.", vector)], fileVector: vector)
    return id
}

@Test func communitiesSeparateDenseGroups() {
    var e: [Pair: Double] = [:]
    for (a, b) in [(1, 2), (2, 3), (1, 3), (4, 5), (5, 6), (4, 6)] { e[Pair(Int64(a), Int64(b))] = 1 }
    e[Pair(3, 4)] = 0.05                               // weak bridge
    let g = ClusterEngine.communities(nodes: Array(1...7), edges: e)
    #expect(g == [[1, 2, 3], [4, 5, 6]])               // node 7 has no relationships: left alone
    #expect(ClusterEngine.communities(nodes: [1, 2], edges: [:]).isEmpty)
}

@Test func relationshipsAreIncremental() throws {
    let s = makeStore()
    let root = try s.addRoot(path: "/virtual")
    let a = try addIndexed(s, root: root, name: "a", vector: unit([0: 1, 1: 0.1]), entities: ["Dev Malhotra"])
    let b = try addIndexed(s, root: root, name: "b", vector: unit([0: 1, 1: 0.2]), entities: ["Dev Malhotra"])
    let c = try addIndexed(s, root: root, name: "c", vector: unit([5: 1]))
    let eng = RelationshipEngine(store: s)
    eng.config.minSimilarity = 0.8
    try eng.update(fileIDs: [a, b, c])
    var rels = try s.allRelationships()
    #expect(Set(rels.map { $0.kind }) == ["semantic", "entity"])
    #expect(rels.allSatisfy { Pair($0.a, $0.b) == Pair(a, b) })
    #expect(rels.first { $0.kind == "entity" }!.explanation.contains("Dev Malhotra"))

    // A new file related to c: only the new file is recomputed, existing edges stay.
    let d = try addIndexed(s, root: root, name: "d", vector: unit([5: 1, 6: 0.1]))
    try eng.update(fileIDs: [d])
    rels = try s.allRelationships()
    #expect(rels.contains { Pair($0.a, $0.b) == Pair(c, d) && $0.kind == "semantic" })
    #expect(rels.filter { Pair($0.a, $0.b) == Pair(a, b) }.count == 2)

    // Changing b so it no longer resembles a removes that semantic edge.
    try s.saveIndexed(fileID: b, analysis: .init(summary: "b", docType: "note", topics: [], suggestedName: nil, entities: []),
                      extractMethod: "text", chunks: [("b", unit([3: 1]))], fileVector: unit([3: 1]))
    try eng.update(fileIDs: [b])
    #expect(try s.allRelationships().filter { Pair($0.a, $0.b) == Pair(a, b) }.isEmpty)
}

@Test func chunkerCoversWholeDocument() {
    let text = (1...200).map { "Paragraph number \($0) talks about something specific." }.joined(separator: "\n\n")
    let chunks = Chunker.chunk(text, target: 300, maxChunks: 10)
    #expect(chunks.count == 10)
    #expect(chunks.first!.contains("number 1 "))
    #expect(chunks.last!.contains("number 200"))       // the end of the document is represented too
    #expect(Chunker.chunk("short").count == 1)
    #expect(Chunker.chunk(String(repeating: "word ", count: 500), target: 200).allSatisfy { $0.count <= 200 })
}

@Test func extractorReadsTextAndIgnoresBinary() {
    let d = tempDir()
    write("A plain note about a rental agreement and deposit.", d.appendingPathComponent("n.unknownext"))
    try! Data([0, 1, 2, 3, 0, 255, 254] + [UInt8](repeating: 0, count: 64)).write(to: d.appendingPathComponent("b.bin"))
    #expect(TextExtractor.extract(path: d.path + "/n.unknownext", uti: nil, size: 50).method == "text")
    let bin = TextExtractor.extract(path: d.path + "/b.bin", uti: nil, size: 71)
    #expect(bin.method == "metadata" && bin.text.isEmpty)
}

@Test func manualGroupMovesSurviveRegrouping() async throws {
    let s = makeStore()
    let root = try s.addRoot(path: "/virtual")
    let a = try addIndexed(s, root: root, name: "a", vector: unit([0: 1, 1: 0.10]))
    let b = try addIndexed(s, root: root, name: "b", vector: unit([0: 1, 1: 0.12]))
    let c = try addIndexed(s, root: root, name: "c", vector: unit([5: 1, 6: 0.10]))
    let d = try addIndexed(s, root: root, name: "d", vector: unit([5: 1, 6: 0.12]))
    let e = try addIndexed(s, root: root, name: "e", vector: unit([5: 1, 6: 0.14]))
    let eng = RelationshipEngine(store: s); eng.config.minSimilarity = 0.8
    try eng.update(fileIDs: [a, b, c, d, e])
    try s.replaceClusters([("Alpha", "", "", [(a, 1), (b, 1)]), ("Beta", "", "", [(c, 1), (d, 1), (e, 1)])])
    let beta = try s.clusters().first { $0.label == "Beta" }!.id

    // The user drags b from Alpha into Beta, and takes e out of every group.
    try s.move(fileIDs: [b], toCluster: beta)
    try s.removeFromGroups(fileIDs: [e])
    #expect(try s.cluster(forFile: b)?.label == "Beta")
    #expect(try s.cluster(forFile: e) == nil)
    #expect(try s.clusters().map { $0.label } == ["Beta"])      // Alpha is down to one file, and those are not shown

    // Automatic regrouping must respect both choices. Every group keeps a known name here,
    // so the reasoning model is never called (the client below points at nothing useful).
    let after = try await ClusterEngine(store: s, ai: OllamaClient()).recluster()
    #expect(after.count == 1)
    #expect(Set(after[0].memberIDs) == [b, c, d])
    #expect(after[0].label == "Beta")
    #expect(try s.cluster(forFile: e) == nil)

    // A new group made by hand, then renamed: pins follow the new name.
    let g = try s.createGroup(label: "Mine/../x", fileIDs: [a, e])
    #expect(try s.clusters().first { $0.id == g }?.label.contains("/") == false)     // names are made path-safe
    try s.renameCluster(g, to: "Keepers")
    let again = try await ClusterEngine(store: s, ai: OllamaClient()).recluster()
    #expect(Set(again.first { $0.label == "Keepers" }?.memberIDs ?? []) == [a, e])
}

@Test func graphInsightsFindNeighboursMisfitsAndLoners() {
    // Files 1-3 form group 10, files 4-6 group 20. File 3 is in group 10 but linked mostly to group 20.
    // File 7 is linked to nothing.
    func rel(_ a: Int64, _ b: Int64, _ w: Double, _ kind: String = "semantic") -> Relationship {
        Relationship(id: a * 100 + b, a: a, b: b, kind: kind, weight: w,
                     explanation: kind == "semantic" ? "Their content is \(Int(w * 100))% similar in meaning." : "Both mention Meera Pillai.")
    }
    let rels = [rel(1, 2, 0.9), rel(2, 3, 0.6), rel(3, 4, 0.9), rel(3, 5, 0.9), rel(4, 5, 0.9), rel(5, 6, 0.85), rel(1, 2, 0.8, "entity")]
    let clusters = [Cluster(id: 10, label: "Flat", description: "", rationale: "", memberIDs: [1, 2, 3]),
                    Cluster(id: 20, label: "Lumen", description: "", rationale: "", memberIDs: [4, 5, 6])]
    let g = GraphInsights(relationships: rels, clusters: clusters, scope: [1, 2, 3, 4, 5, 6, 7])

    let n = g.neighbours(of: 1)
    #expect(n.map(\.fileID) == [2])
    #expect(n[0].reasons.contains("90% similar in meaning") && n[0].reasons.contains("Both mention Meera Pillai"))
    #expect(g.misplaced.map(\.fileID) == [3])
    #expect(g.misplaced.first?.to == 20 && g.misplaced.first?.from == 10)
    #expect(g.unconnected == [7])
    #expect(g.groupLinks.count == 1 && g.groupLinks[0].links == 2)
    #expect(g.secondRing(of: 1, firstRing: [2]).map(\.fileID) == [3])

    // Saying "keep it here" or pinning the file by hand silences the finding.
    #expect(GraphInsights(relationships: rels, clusters: clusters, scope: [1, 2, 3, 4, 5, 6], dismissed: ["3|Lumen"]).misplaced.isEmpty)
    #expect(GraphInsights(relationships: rels, clusters: clusters, scope: [1, 2, 3, 4, 5, 6], pinned: [3]).misplaced.isEmpty)
}

/// Leaving files out, or sorting again with nothing changed, is no reason to give a collection another name.
@Test func collectionsKeepTheirNamesWhenNothingInThemChanged() async throws {
    let s = makeStore(), root = try s.addRoot(path: "/virtual"), engine = ClusterEngine(store: s, ai: OllamaClient())
    var bills: [Int64] = [], notes: [Int64] = []
    for i in 0..<5 { bills.append(try addIndexed(s, root: root, name: "Invoice 10\(i).txt", vector: unit([0: 1, 2 + i % 3: 0.2]))) }
    for i in 0..<5 { notes.append(try addIndexed(s, root: root, name: "garden plan \(i).txt", vector: unit([1: 1, 5 + i % 3: 0.2]))) }
    try RelationshipEngine(store: s).update(fileIDs: bills + notes)
    _ = try await engine.recluster(isCancelled: { true })
    let made = try s.clusters()
    let billsID = try #require(made.first { Set($0.memberIDs) == Set(bills) }?.id), notesID = try #require(made.first { Set($0.memberIDs) == Set(notes) }?.id)
    let rule = try #require(engine.evidenceName(try s.files().filter { bills.contains($0.id) })?.0)
    try s.db.run("UPDATE clusters SET label=? WHERE id=?", [.text(rule), .int(billsID)])            // named by what its files are
    try s.db.run("UPDATE clusters SET label='Garden Plans' WHERE id=?", [.int(notesID)])            // named by the AI
    func names() throws -> [String: Set<Int64>] { Dictionary(uniqueKeysWithValues: try s.clusters().map { ($0.label, Set($0.memberIDs)) }) }

    _ = try await engine.recluster(isCancelled: { true })                                           // sorted again, and no naming allowed
    #expect(try names() == [rule: Set(bills), "Garden Plans": Set(notes)])

    // One of five leaves: both names stay. Three of five leave: that collection is to be named after what is left.
    var before = try s.clusters()
    try s.db.run("UPDATE files SET missing=1 WHERE id=?", [.int(bills[0])])
    #expect(try engine.nameAfterLeaving(since: before) == 0)
    #expect(try names() == [rule: Set(bills.dropFirst()), "Garden Plans": Set(notes)])
    before = try s.clusters()
    for id in notes.prefix(3) { try s.db.run("UPDATE files SET missing=1 WHERE id=?", [.int(id)]) }
    #expect(try engine.nameAfterLeaving(since: before) == 1)
    #expect(try names() == [rule: Set(bills.dropFirst()), "": Set(notes.suffix(2))])

    // Back in the library they are where they were.
    try s.db.run("UPDATE files SET missing=0")
    #expect(try s.placedFiles() == Set(bills + notes))
    #expect(try names()[rule] == Set(bills))
}
