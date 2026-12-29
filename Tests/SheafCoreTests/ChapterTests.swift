import Foundation
import Testing
@testable import SheafCore

@Test func aFileSaysWhereItBelongs() {
    #expect(Facet.term(in: " statistics sem iii notes ") == "Semester 3")
    #expect(Facet.term(in: " 2nd trimester result ") == "Trimester 2")
    #expect(Facet.term(in: " term 5 fees ") == "Term 5")
    #expect(Facet.term(in: " long term plan ") == nil)
    #expect(Facet.stage(in: " 12th marksheet ") == "Class 12")
    #expect(Facet.stage(in: " class x result ") == "Class 10")
    #expect(Facet.stage(in: " 2nd year project ") == "Year 2")
    #expect(Facet.year(in: "fees 2022-23") == "2022-23")
    #expect(Facet.year(in: " fees 2022 2023 ") == "2022-23")
    #expect(Facet.year(in: "result 2021.pdf") == "2021")
    #expect(Facet.year(in: "from 2015 to 2021") == nil)
}

/// Ten made-up study papers: two levels, and terms inside one of them.
private let papers: [Int64: [Facet: String]] = [
    1: [.level: "School", .stage: "Class 10"], 2: [.level: "School", .stage: "Class 12"],
    3: [.level: "Postgraduate", .term: "Term 1"], 4: [.level: "Postgraduate", .term: "Term 1"], 5: [.level: "Postgraduate", .term: "Term 2"],
    6: [.level: "Postgraduate", .term: "Term 2"], 7: [.level: "Postgraduate", .term: "Term 10"], 8: [.level: "Postgraduate", .term: "Term 10"],
    9: [.level: "Postgraduate"], 10: [:]]
private let ids = papers.keys.sorted()

@Test func aCollectionIsDividedStepByStep() throws {
    var book = ChapterBook()
    var page = Chapters.contents(ids, facts: papers, book: book)
    #expect(page.count == 1 && page[0].asks)
    #expect(page[0].choices.first?.facet == .level)
    #expect(page[0].choices.first?.parts.map(\.name) == ["School", "Postgraduate"] && page[0].choices.first?.unsorted == 1)

    book.plan.change([]) { $0.by = .level }
    page = Chapters.contents(ids, facts: papers, book: book)
    #expect(page.map(\.title) == ["", "School", "Postgraduate", "Not sorted yet"])
    #expect(page.map(\.total) == [10, 2, 7, 1])
    // The next question is about the inside of the large one, and it does not offer level again.
    let next = try #require(page.first { $0.asks })
    #expect(next.path == ["Postgraduate"] && next.choices.map(\.facet) == [.term])

    book.plan.change(["Postgraduate"]) { $0.by = .term }
    page = Chapters.contents(ids, facts: papers, book: book)
    #expect(page.map(\.title) == ["", "School", "Postgraduate", "Term 1", "Term 2", "Term 10", "Not sorted yet", "Not sorted yet"])
    #expect(page.map(\.depth) == [0, 1, 1, 2, 2, 2, 2, 1])
    #expect(!page.contains { $0.asks })
    // No file is lost and none is there twice.
    #expect(page.flatMap(\.files).sorted() == ids)
}

@Test func whatThePersonDoesByHandStays() {
    var book = ChapterBook()
    book.plan.change([]) { $0.by = .level }
    book.placed[10] = ["School"]
    book.own = [["Clubs"]]
    book.titles[ChapterBook.key(["Postgraduate"])] = "Business school"
    var page = Chapters.contents(ids, facts: papers, book: book)
    #expect(page.map(\.title) == ["", "School", "Business school", "Clubs"])
    #expect(page.first { $0.title == "School" }?.files == [1, 2, 10])
    // A new file finds its own chapter.
    var more = papers; more[11] = [.level: "School"]
    page = Chapters.contents(ids + [11], facts: more, book: book)
    #expect(page.first { $0.title == "School" }?.files == [1, 2, 10, 11])
    // Left as it is: not asked again.
    var plain = ChapterBook(); plain.plan.settled = true
    #expect(!Chapters.contents(ids, facts: papers, book: plain)[0].asks)
}

@Test func theInsideIsKeptAndFollowsTheName() throws {
    let s = makeStore()
    var book = ChapterBook()
    book.plan.change(["Postgraduate"]) { $0.by = .term }; book.plan.by = .level; book.placed[4] = ["School", "Class 10"]
    s.saveChapterBook(book, for: "Education")
    #expect(s.chapterBook("education") == book)
    s.carryLook(from: "Education", to: "My Studies")
    #expect(s.chapterBook("My Studies") == book && s.chapterBook("Education").isEmpty)
}

@Test func chaptersBecomeFoldersInTheFolder() throws {
    let sb = try Sandbox(["algebra sem 1.txt", "poetry sem 1.txt", "history sem 2.txt", "botany sem 2.txt", "library card.txt"])
    let all = try sb.store.files()
    try sb.store.replaceClusters([("Studies", "", "", all.map { ($0.id, 1) })])
    var book = ChapterBook(); book.plan.by = .term
    sb.store.saveChapterBook(book, for: "Studies")
    let plan = try Organizer(store: sb.store).propose(rootID: sb.root.id, rename: false)
    let to = Set(try sb.store.planOps(plan).map { String($0.dst.dropFirst(sb.root.path.count + 1)) })
    #expect(to == ["Studies/Semester 1/algebra sem 1.txt", "Studies/Semester 1/poetry sem 1.txt", "Studies/Semester 2/history sem 2.txt",
                   "Studies/Semester 2/botany sem 2.txt", "Studies/library card.txt"])
    // Once they are there, there is nothing left to move: a chapter's folder is not taken for the folder of the collection.
    _ = try FileOperator(store: sb.store).apply(planID: plan)
    let again = try Organizer(store: sb.store).propose(rootID: sb.root.id, rename: false)
    #expect(try sb.store.planOps(again).isEmpty)
}
