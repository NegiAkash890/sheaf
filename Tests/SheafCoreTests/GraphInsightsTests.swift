import Foundation
import Testing
@testable import SheafCore

@Test func graphExplainsWhyGroupsAreLinked() {
    func rel(_ a: Int64, _ b: Int64, _ w: Double, _ kind: String, _ text: String) -> Relationship {
        Relationship(id: a * 100 + b, a: a, b: b, kind: kind, weight: w, explanation: text)
    }
    let rels = [rel(1, 2, 0.9, "semantic", "Their content is 90% similar in meaning."),
                rel(1, 3, 0.8, "entity", "Both mention Meera Pillai, Linden Court."),
                rel(2, 3, 0.7, "entity", "Both mention Meera Pillai."),
                rel(2, 4, 0.75, "semantic", "Their content is 75% similar in meaning.")]
    let clusters = [Cluster(id: 10, label: "Flat", description: "", rationale: "", memberIDs: [1, 2]),
                    Cluster(id: 20, label: "Bills", description: "", rationale: "", memberIDs: [3, 4])]
    let g = GraphInsights(relationships: rels, clusters: clusters, scope: [1, 2, 3, 4, 5])
    let why = g.whyLinked(10, 20)
    #expect(why.first == "Both mention Meera Pillai, Linden Court")   // most shared name first
    #expect(why.last == "1 pair of files similar in meaning")
    #expect(g.whyLinked(20, 10) == why)                               // order does not matter
    #expect(g.members(of: 10).count == 2)
    #expect(g.members(of: nil) == [5])
    #expect(GraphInsights.names(inExplanation: "Both mention A, B C") == ["A", "B C"])
}
