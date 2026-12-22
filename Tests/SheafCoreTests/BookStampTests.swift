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
