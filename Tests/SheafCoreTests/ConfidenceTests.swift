import Testing
@testable import SheafCore

/// Two tight sets of files joined by one weak link, plus one file hanging on by a thread.
private func twoCliques() -> (nodes: [Int64], edges: [Pair: Double]) {
    var e: [Pair: Double] = [:]
    let a: [Int64] = Array(1...6), b: [Int64] = Array(11...16)
    for x in a { for y in a where x < y { e[Pair(x, y)] = 0.9 } }
    for x in b { for y in b where x < y { e[Pair(x, y)] = 0.9 } }
    e[Pair(6, 11)] = 0.3
    e[Pair(1, 99)] = 0.2      // a stray file linked to one member only
    return (a + b + [99], e)
}

@Test func bigMixedGroupIsSplit() {
    let (nodes, e) = twoCliques()
    let r = ClusterEngine.refine([nodes], edges: e, splitAbove: 8)
    #expect(r.groups.count == 2)
    #expect(r.groups.contains { Set($0).isSuperset(of: Set(1...6)) })
    #expect(r.groups.contains { Set($0) == Set(11...16) })
}

@Test func strayFileIsVeryWeakAndCoreIsStrong() {
    let (nodes, e) = twoCliques()
    let r = ClusterEngine.refine([nodes], edges: e, splitAbove: 8)
    #expect(r.tier[99] == .veryWeak)
    #expect(r.tier[3] == .strong)
    #expect(r.tier[13] == .strong)
}
