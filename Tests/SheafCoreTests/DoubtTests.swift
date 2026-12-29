import Foundation
import Testing
@testable import SheafCore

@Test func whatIsAskedAboutACollection() {
    func ask(_ n: Int, _ linked: Double, _ told: Double) -> String {
        let v = CollectionDoubt.judge(files: n, linked: linked, borneOut: told, sure: false)
        return v.together ? "together" : v.name ? "name" : "nothing"
    }
    #expect(ask(6, 0.9, 0.9) == "nothing")
    #expect(ask(6, 0.9, 0.2) == "name")
    #expect(ask(6, 0.2, 0.2) == "together")       // never the name of a pile that does not hold
    #expect(ask(9, 0.25, 0.8) == "nothing")       // few ties, but nearly all say what the name says
    #expect(ask(30, 0.35, 0.1) == "name")         // in a large collection fewer ties are enough
    let typed = CollectionDoubt.judge(files: 6, linked: 0, borneOut: 0, sure: true)
    #expect(!typed.together && !typed.name)
}

@Test func aNameIsBorneOutByTheFilesThemselves() {
    #expect(ClusterEngine.borneOut("Pottery Certificates", by: ["kiln certification 2024", "Certificate of glaze", "clay invoice"]) > 0.6)
    #expect(ClusterEngine.borneOut("Related Documents", by: ["documents", "documents"]) == 0)
    #expect(ClusterEngine.borneOut("Art", by: ["the cart is part of the start"]) == 0)      // a word, not a piece of one
}

/// Three collections with their names: one that fits, one with a name its files never mention, and one that is just a pile.
@Test func onlyTheDoubtfulAreAsked() throws {
    let s = makeStore()
    let root = try s.addRoot(path: "/virtual")
    func add(_ name: String, _ text: String, _ v: [Float]) throws -> Int64 {
        _ = try s.upsertScanned(rootID: root, path: "/virtual/\(name)", name: name, ext: "txt", size: 1, mtime: 1, ctime: 1, uti: nil)
        let id = try s.files().first { $0.name == name }!.id
        try s.saveIndexed(fileID: id, analysis: .init(summary: "", docType: "", topics: [], suggestedName: nil, entities: []),
                          extractMethod: "text", chunks: [(text, v)], fileVector: v)
        return id
    }
    let v = unit([0: 1])
    let a = try add("pottery one.txt", "Pottery class with clay and glaze for the kiln.", v), b = try add("pottery two.txt", "The pottery kiln needs a second glaze.", v)
    let c = try add("orchard one.txt", "Orchard pruning of the apple trees in winter.", v), d = try add("orchard two.txt", "Orchard harvest, apple crates and a ladder.", v)
    let e = try add("zebra.txt", "Stripes on the plain.", v), f = try add("teapot.txt", "A lid and a spout.", v)
    for (x, y) in [(a, b), (c, d)] { try s.db.run("INSERT INTO relationships(a, b, kind, weight, explanation) VALUES(?,?,'semantic',0.8,'')", [.int(min(x, y)), .int(max(x, y))]) }
    try s.replaceClusters([("Pottery Class", "", "", [(a, 1), (b, 1)]), ("Quarterly Strategy", "", "", [(c, 1), (d, 1)]), ("Household Plans", "", "", [(e, 1), (f, 1)])])
    let engine = ClusterEngine(store: s, ai: OllamaClient())
    func asked(_ label: String) throws -> CollectionDoubt? { 
        let all = try s.clusters()
        return engine.doubt(about: try #require(all.first { $0.label == label }), used: Set(all.map { $0.label.lowercased() }))
    }
    #expect(try asked("Pottery Class") == nil)
    guard case .name(let ideas)? = try asked("Quarterly Strategy") else { Issue.record("the name should be asked about"); return }
    #expect(ideas.allSatisfy { !$0.isEmpty && $0 != "Quarterly Strategy" })
    #expect(try asked("Household Plans") == .together)
    // Once they do belong together, the name comes next; and a name that is kept is not asked about again.
    s.keepTogether("Household Plans")
    if case .name? = try asked("Household Plans") {} else { Issue.record("now the name should be asked about") }
    s.keepName("Household Plans")
    #expect(try asked("Household Plans") == nil)
}
