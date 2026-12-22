import Foundation
import Testing
@testable import SheafCore

@Test func BookStampFollowsTheName() {
    #expect(BookStamp.forName("Bengaluru Rental") == .house)
    #expect(BookStamp.forName("Goa Trip Planning") == .plane)
    #expect(BookStamp.forName("Birds & Flowers") == .flower)
    #expect(BookStamp.forName("Career Development Files") == .briefcase)
    #expect(BookStamp.forName("Food & Groceries") == .utensils)
    #expect(BookStamp.forName("Kitebase Sync Files") == .code)
    #expect(BookStamp.forName("Case Studies") == .study)
    #expect(BookStamp.forName("Invoices") == .receipt)
    // Whole words only: "Cartography" is not a car, and "Said" is not AI.
    #expect(BookStamp.forName("Cartography") == .wheat)
    #expect(BookStamp.forName("") == .wheat)
}

@Test func BookStampChoiceFollowsTheCollection() throws {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent("stamps-\(UUID().uuidString).sqlite").path
    defer { try? FileManager.default.removeItem(atPath: path) }
    let s = try Store(path: path)
    s.setStamp(.trophy, for: "Case Rounds")
    #expect(s.stamps()["case rounds"] == .trophy)
    #expect((s.setting("userLabels") ?? "").contains("case rounds"))   // the name is kept through regrouping
    s.setStamp(nil, for: "Case Rounds")
    #expect(s.stamps().isEmpty)
}

@Test func aBookKeepsItsCloth() throws {
    let s = try Store(path: ":memory:")
    let first = s.cloths(for: ["Alpha", "Beta", "Gamma"], outOf: 12)
    #expect([first["alpha"], first["beta"], first["gamma"]] == [0, 1, 2])
    // A new collection that sorts first takes an unused cloth and leaves the others alone.
    let later = s.cloths(for: ["Aardvark", "Alpha", "Beta", "Gamma"], outOf: 12)
    #expect([later["alpha"], later["beta"], later["gamma"]] == [0, 1, 2])
    #expect(later["aardvark"] == 3)
}
