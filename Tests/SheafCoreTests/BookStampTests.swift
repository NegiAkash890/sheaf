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
