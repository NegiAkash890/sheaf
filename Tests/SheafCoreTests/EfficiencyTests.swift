import Foundation
import Testing
@testable import SheafCore

/// Reading a file again can give it as many passages as before, and SQLite then reuses the same row ids.
/// The search index must still notice.
@Test func passageKeyChangesWhenAFileIsReadAgain() throws {
    let s = makeStore()
    let root = try s.addRoot(path: "/virtual")
    _ = try addIndexed(s, root: root, name: "a", vector: unit([0: 1]))
    let b = try addIndexed(s, root: root, name: "b", vector: unit([1: 1]))
    let before = s.passageKey()
    #expect(s.passageKey() == before)                  // nothing changed: the index is kept
    Thread.sleep(forTimeInterval: 0.05)
    try s.saveIndexed(fileID: b, analysis: .init(summary: "b", docType: "note", topics: [], suggestedName: nil, entities: []),
                      extractMethod: "text", chunks: [("new words", unit([2: 1]))], fileVector: unit([2: 1]))
    #expect(try s.passageRows().map(\.text).contains("new words"))
    #expect(s.passageKey() != before)
}

/// One file going missing while another comes back leaves the counts equal, but the passages differ.
@Test func passageKeyChangesWhenFilesSwapPlaces() throws {
    let s = makeStore()
    let root = try s.addRoot(path: "/virtual")
    let a = try addIndexed(s, root: root, name: "a", vector: unit([0: 1]))
    let b = try addIndexed(s, root: root, name: "b", vector: unit([1: 1]))
    try s.db.run("UPDATE files SET missing=1 WHERE id=?", [.int(a)])
    let before = s.passageKey()
    try s.db.run("UPDATE files SET missing=0 WHERE id=?", [.int(a)])
    try s.db.run("UPDATE files SET missing=1 WHERE id=?", [.int(b)])
    #expect(s.passageKey() != before)
}

/// Fixed pseudo-random vectors, the same on every run.
private func sampleVectors(_ n: Int, dims: Int = 16) -> [[Float]] {
    var x: UInt64 = 42
    func next() -> Float { x = x &* 6364136223846793005 &+ 1442695040888963407; return Float(x >> 40) / Float(1 << 24) - 0.5 }
    return (0..<n).map { _ in VectorMath.normalize((0..<dims).map { _ in next() }) }
}

/// Stepping straight to every n-th pair must give the threshold that counting through all pairs gave.
@Test func calibrationSamplesTheSamePairs() {
    for n in [4, 5, 60, 400, 700] {
        let v = sampleVectors(n)
        let step = max(1, n * (n - 1) / 2 / 60_000)
        var sims: [Float] = [], k = 0
        for i in 0..<n { for j in (i + 1)..<n { if k % step == 0 { sims.append(VectorMath.dot(v[i], v[j])) }; k += 1 } }
        sims.sort()
        let median = sims[sims.count / 2]
        let off = sims.map { abs($0 - median) }.sorted()
        #expect(RelationshipEngine.calibrate(v) == min(0.9, max(0.42, median + 1.3 * 1.4826 * off[off.count / 2])))
    }
}

/// The k-th closest file, checked against sorting everything.
@Test func kthSimilarityMatchesAFullSort() {
    let v = sampleVectors(40).enumerated().map { (id: Int64($0.offset), vector: $0.element) }
    for a in v {
        let all = v.filter { $0.id != a.id }.map { VectorMath.dot(a.vector, $0.vector) }.sorted(by: >)
        #expect(RelationshipEngine.kthSimilarity(of: a.id, a.vector, among: v, k: 8) == all[7])
    }
    #expect(RelationshipEngine.kthSimilarity(of: 0, v[0].vector, among: Array(v.prefix(5)), k: 8) == -1)
}

/// Short prompts share one context size, so the model is not loaded again; long ones still get room.
@Test func contextSizeStaysSmallWhenThePromptFits() {
    #expect(OllamaClient.contextSize(for: String(repeating: "rent agreement ", count: 100), reply: 220) == 2048)
    #expect(OllamaClient.contextSize(for: String(repeating: "4821 ", count: 600), reply: 220) == 4096)
    #expect(OllamaClient.contextSize(for: String(repeating: "किराया ", count: 200), reply: 220) == 4096)
}
