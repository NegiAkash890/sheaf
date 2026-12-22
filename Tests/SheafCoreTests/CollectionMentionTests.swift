import Foundation
import Testing
@testable import SheafCore

private let shelf: [Cluster] = [("Goa Trip Planning", 9), ("Bengaluru Rental", 10), ("Birds & Flowers", 14), ("Career Files", 7), ("", 3)].enumerated().map { i, c in
    Cluster(id: Int64(i + 1), label: c.0, description: "", rationale: "", memberIDs: (0..<c.1).map(Int64.init))
}

@Test func anAtSignNamesOneCollection() {
    func p(_ q: String) -> [String]? { CollectionMention.parse(q, in: shelf).map { [$0.label, $0.rest] } }
    #expect(p("@goa") == ["Goa Trip Planning", ""])
    #expect(p("@goa rent") == ["Goa Trip Planning", "rent"])
    #expect(p("@Goa Trip Planning hotel bill") == ["Goa Trip Planning", "hotel bill"])
    #expect(p("hotel @goa") == ["Goa Trip Planning", "hotel"])
    #expect(p("@rental deposit") == ["Bengaluru Rental", "deposit"])
    #expect(p("@Birds & Flowers rose") == ["Birds & Flowers", "rose"])
    #expect(p("@nothing here") == nil)
    #expect(p("mail riya@goa.com") == nil)
    #expect(p("goa") == nil)
    #expect(p("@") == nil)
}

@Test func collectionsAreOfferedUntilTheNameIsWhole() {
    func s(_ q: String) -> [String] { CollectionMention.suggestions(q, in: shelf).map(\.label) }
    #expect(s("@") == ["Birds & Flowers", "Bengaluru Rental", "Goa Trip Planning", "Career Files"])
    #expect(s("@b") == ["Birds & Flowers", "Bengaluru Rental"])
    #expect(s("@goa tr") == ["Goa Trip Planning"])
    #expect(s("@rent") == ["Bengaluru Rental"])
    #expect(s("@Goa Trip Planning ").isEmpty)
    #expect(s("@Goa Trip Planning hotel").isEmpty)
    #expect(s("goa").isEmpty)
    #expect(CollectionMention.completing("hotel @go", with: "Goa Trip Planning") == "hotel @Goa Trip Planning ")
}

@Test func aQuestionMarkInFrontIsNotSomethingToLookFor() {
    #expect(CollectionMention.withoutQuestionMark("? screenshots from today") == "screenshots from today")
    #expect(CollectionMention.withoutQuestionMark("?") == "")
    for q in ["? screenshots from today", "screenshots from today?", "screenshots from today ?"] {
        let f = QueryFilters.parse(q)
        #expect(f.filters.count == 2 && f.rest.isEmpty)
    }
    #expect(CollectionMention.typed("hotel @go")?.alone == false)
    #expect(CollectionMention.typed("@go")?.name == "go")
}

@Test func aCommandHasAVerbAndWhatItIsAbout() {
    func p(_ q: String) -> [String?]? { QuickCommand.parse(q).map { [$0.verb, $0.argument] } }
    #expect(p(">") == ["", nil])
    #expect(p("> peo") == ["peo", nil])
    #expect(p("> people ") == ["people", ""])
    #expect(p(">People Riya Kapoor") == ["people", "riya kapoor"])
    #expect(QuickCommand.parse("> add a folder")?.whole == "add a folder")
    #expect(p("people riya") == nil)
    #expect(QuickCommand.fits("kap ri", "Riya Kapoor"))
    #expect(QuickCommand.fits("", "Riya Kapoor"))
    #expect(!QuickCommand.fits("riya x", "Riya Kapoor"))
}
