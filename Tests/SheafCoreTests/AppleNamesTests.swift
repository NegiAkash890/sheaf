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
