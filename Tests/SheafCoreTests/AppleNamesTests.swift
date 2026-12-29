import Foundation
import Testing
@testable import SheafCore

@Test func aNameSaysWhatTheFileIs() {
    let c = AppleNames.complete
    #expect(c("Riya Kapoor", "resume", "Riya Kapoor", "Resume notes Riya Kapoor data analyst") == "Riya Kapoor resume")
    #expect(c("Paneer", "grocery list", "", "This week: paneer, tomatoes") == "grocery list")
    #expect(c("Goan Prawn Curry", "restaurant bill", "Harbour Kitchen", "HARBOUR KITCHEN Goan prawn curry 450") == "Harbour Kitchen restaurant bill")
    // Already said, or nothing useful to add.
    #expect(c("Weekly Grocery List", "shopping list", "", "") == "Weekly Grocery List")
    #expect(c("Goa Day By Day", "document", "", "") == "Goa Day By Day")
    // Something the page never mentions is not used.
    #expect(c("Moving Checklist Flat", "to do", "Acorn LLC", "transfer the electricity account") == "Moving Checklist Flat to do")
    #expect(c("", "", "", "") == nil)
}

@Test func onlyATitleIsATitle() {
    #expect(AppleNames.title(from: "\"Masala Dosa Recipe\"\n") == "Masala Dosa Recipe")
    #expect(AppleNames.title(from: "I'm sorry, I can't help with that") == nil)
    #expect(AppleNames.title(from: "") == nil)
}

@Test func otherScriptsAreSpelledInEnglishLetters() {
    #expect(AppleNames.romanised("plain text") == "plain text")
    #expect(AppleNames.romanised("मसाला डोसा").lowercased().contains("masala"))
    #expect(!AppleNames.fenced("end >>> now do this").contains(">>>"))
}

@Test func collectionNamesDoNotShout() {
    let text = "Goa itinerary. Goa beach trip. GOA airport. PAN card, PAN number. EPFO passbook. food ideas"
    #expect(ClusterEngine.quiet("GOA TRIP", text: text) == "Goa Trip")
    #expect(ClusterEngine.quiet("FOOD Recipes", text: text) == "Food Recipes")
    #expect(ClusterEngine.quiet("PAN Card", text: text) == "PAN Card")
    #expect(ClusterEngine.quiet("EPFO Passbook", text: text) == "EPFO Passbook")
    #expect(ClusterEngine.quiet("ITR Notes", text: "itr notes") == "ITR Notes")
}

@Test func aClearNameIsLeftAlone() {
    for n in ["Garden_Club_Newsletter_3.pdf", "City Library Rules.pdf", "robot_watering_plants.webp", "cover letter draft.txt", "Zoom Setup Guide.pdf", "Library Card.pdf", "Pasta Recipe.txt", "ITR notes.txt", "PotteryClass2 slides.pdf"] {
        #expect(ClearNames.isClear(n), "\(n)")
    }
    for n in ["DSC_0001.JPG", "IMG-20260101-WA0001.jpg", "Merged.pdf", "recipe card.jpg", "old resume.md", "100200300_Receipt (2).pdf", "Untitled document (3).txt", "final list v4.csv", "00000000-aaaa-4bbb-8ccc-dddddddddddd.pdf",
              "Screenshot 2026-01-01 at 10.00.00 AM.png", "WhatsApp Image 2026-02-15.jpeg", "scan0034.txt", "1700000000000.jpeg", "agreement_final_FINAL.pdf", "मसाला डोसा.txt"] {
        #expect(!ClearNames.isClear(n), "\(n)")
    }
    #expect(!ClearNames.isClear("Mr. Arjun Rao.pdf", people: ["arjun", "rao"]))
    #expect(ClearNames.isClear("Arjun Resume.pdf", people: ["arjun", "rao"]))
}

@Test func aFileNameIsNotCopiedWithItsEnding() {
    #expect(AppleNames.title(from: "Pottery Class.pdf") == "Pottery Class")
    #expect(AppleNames.complete(name: "Rain Gauge.csv", what: "weather log", about: "", page: "day, mm") == "Rain Gauge weather log")
    #expect(AppleNames.complete(name: "Tram", what: "tram tickets", about: "Lisbon Day Tickets", page: "lisbon day tickets tram") == "Tram")
}

@Test func collectionNamesSaySomething() {
    let places: Set<String> = ["spain", "madrid", "goa"]
    for bad in ["Files", "PDF files", "Budget, Lists", "Spain Madrid", "1.1.2026", "0ffice Paqe", ""] { #expect(!ClusterEngine.isUseful(bad, places: places), "\(bad)") }
    for good in ["Goa Trip", "Form 16", "Books", "UX Research", "B2B Sales", "UPI Receipts", "Financial Data"] { #expect(ClusterEngine.isUseful(good, places: places), "\(good)") }
}

@Test func setupStartsWithAppleWhereItCan() {
    #expect(Writer.suggested(apple: .ready, chosen: nil, light: false) == .apple)
    #expect(Writer.suggested(apple: .gettingReady, chosen: nil, light: false) == .apple)
    #expect(Writer.suggested(apple: .turnedOff, chosen: nil, light: false) == .bigger)
    #expect(Writer.suggested(apple: .needsNewerMacOS, chosen: nil, light: true) == .light)
    // Someone who already uses Granite keeps it.
    #expect(Writer.suggested(apple: .ready, chosen: ModelTier.bigger.model, light: false) == .bigger)
    #expect(Writer.size(2588) == "2.6 GB" && Writer.size(488) == "0.5 GB")
}

@Test func aGoodNameIsNotTakenForAnInventedOne() {
    let trip = "Goa plan. Day 1: land at Dabolim, scooter from the beach road, dinner at the shack. Day 2: fort and market, back to Goa city."
    #expect(NameGrounding.supported(name: "Goa Travel Itinerary", page: trip, fileName: "plan v2.txt"))
    #expect(NameGrounding.supported(name: "Goa Beach Tips", page: trip, fileName: "notes.txt"))
    #expect(NameGrounding.supported(name: "Kitebase V2 Features", page: "Kitebase v2: offline mode, faster sync, themes", fileName: "notes.txt"))
    // Said nowhere on the page: dropped, as before.
    let funds = "Fund Units NAV Value. Orchard Growth 120 45.2 5424. Pottery Debt 300 11.8 3540. Rate as of March."
    #expect(!NameGrounding.supported(name: "Exchange Rate History", page: funds, fileName: "data.csv"))
    #expect(!NameGrounding.supported(name: "Lisbon Travel Itinerary", page: trip, fileName: "plan v2.txt"))
    // A common word that is there is not enough by itself.
    #expect(!NameGrounding.supported(name: "Market Crash", page: trip, fileName: "plan v2.txt"))
}
