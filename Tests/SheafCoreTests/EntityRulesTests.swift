import Foundation
import Testing
@testable import SheafCore

@Test func KnownMistakes() {
    #expect(EntityRules.correct(name: "Python", type: "person") == "organisation")
    #expect(EntityRules.correct(name: "Play Store", type: "place") == "organisation")
    #expect(EntityRules.correct(name: "App Store", type: "place") == "organisation")
    #expect(EntityRules.correct(name: "Tata Neu", type: "person") == "organisation")
    #expect(EntityRules.correct(name: "Claude", type: "person") == "organisation")
    #expect(EntityRules.correct(name: "Delhi", type: "organisation") == "place")
    #expect(EntityRules.correct(name: "Dr. Annie Besant Road", type: "person") == "place")
    #expect(EntityRules.correct(name: "MBA", type: "person") == "organisation")
    #expect(EntityRules.correct(name: "List", type: "place") == "none")
    #expect(EntityRules.correct(name: "Tax Deducton", type: "person") == "none")
}
@Test func RealNamesKept() {
    #expect(EntityRules.correct(name: "Ramesh Singh Rao", type: "person") == "person")
    #expect(EntityRules.correct(name: "Noida", type: "place") == "place")
    #expect(EntityRules.correct(name: "Riya Kapoor", type: "person") == "person")
}
@Test func LowercaseUseMeansNotAName() {
    #expect(EntityRules.correct(name: "Pandas", type: "person", lowercaseSeen: true) == "organisation")
    #expect(EntityRules.correct(name: "Pandas", type: "person") == "person")
}
@Test func SampleLibraryMistakes() {
    // Seen in the shipped sample: a guesthouse read as a person, a school as a person, a heading word as a thing.
    #expect(EntityRules.correct(name: "Casa Azul", type: "person") == "place")
    #expect(EntityRules.strongFix(name: "Casa Azul", type: "person") == "place")
    #expect(EntityRules.strongFix(name: "SARLA CHOPRA DAV CEN", type: "person") == "organisation")
    #expect(EntityRules.strongFix(name: "Departs", type: "organisation") == "none")
    #expect(EntityRules.strongFix(name: "LTD", type: "organisation") == "none")
    // Real names stay.
    #expect(EntityRules.strongFix(name: "Riya Kapoor", type: "person") == nil)
    #expect(EntityRules.strongFix(name: "Goa", type: "place") == nil)
    #expect(EntityRules.strongFix(name: "Honda City", type: "organisation") == nil)
    #expect(EntityRules.strongFix(name: "Lakeview", type: "place") == nil)
}
@Test func SurnameIsAPerson() throws {
    let path = NSTemporaryDirectory() + "surname-\(UUID().uuidString).sqlite"
    let store = try Store(path: path)
    for (n, t, v) in [("Suresh Rao", "person", 1), ("Rao", "place", 1), ("Goa", "place", 1)] {
        _ = try store.db.run("INSERT INTO entities(name, norm, type, verified) VALUES(?,?,?,?)",
                             [.text(n), .text(Store.normalizeEntity(n)), .text(t), .int(Int64(v))])
    }
    store.correctEntityTypes()
    let types = Dictionary(uniqueKeysWithValues: try store.db.query("SELECT name, type FROM entities").map { ($0["name"].string!, $0["type"].string!) })
    #expect(types["Rao"] == "person")
    #expect(types["Goa"] == "place")
}
@Test func PlaceAfterPlaceWord() {
    #expect(EntityRules.followsPlaceWord("Aguada", in: "Day 2: Fort Aguada and the lighthouse"))
    #expect(!EntityRules.followsPlaceWord("Riya", in: "Riya went to the fort"))
}
@Test func OrdinaryWordAtLineStart() {
    #expect(EntityRules.usedAsWord("Bake", in: "200 g flour, 1 tsp baking soda\nBake at 180 C"))
    #expect(EntityRules.usedAsWord("Banana", in: "2 ripe bananas"))
    #expect(!EntityRules.usedAsWord("Riya", in: "Riya Kapoor paid the rent"))
    #expect(!EntityRules.usedAsWord("Rose", in: "Rose sent the invoice"))
    #expect(!EntityRules.usedAsWord("Pai", in: "Mr Pai paid the fee"))
    #expect(!EntityRules.usedAsWord("Munshi", in: "write to munshi@example.com"))
}
