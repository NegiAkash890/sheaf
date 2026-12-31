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
    var page = Chapters.contents(ids, facts: papers, book: book, worthAsking: 6)
    #expect(page.count == 1 && page[0].asks)
    #expect(page[0].choices.first?.facet == .level)
    #expect(page[0].choices.first?.parts.map(\.name) == ["School", "Postgraduate"] && page[0].choices.first?.unsorted == 1)

    book.plan.change([]) { $0.by = .level }
    page = Chapters.contents(ids, facts: papers, book: book, worthAsking: 6)
    #expect(page.map(\.title) == ["", "School", "Postgraduate", "Not sorted yet"])
    #expect(page.map(\.total) == [10, 2, 7, 1])
    // The next question is about the inside of the large one, and it does not offer level again.
    let next = try #require(page.first { $0.asks })
    #expect(next.path == ["Postgraduate"] && next.choices.map(\.facet) == [.term])

    book.plan.change(["Postgraduate"]) { $0.by = .term }
    page = Chapters.contents(ids, facts: papers, book: book, worthAsking: 6)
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
    var page = Chapters.contents(ids, facts: papers, book: book, worthAsking: 6)
    #expect(page.map(\.title) == ["", "School", "Business school", "Clubs"])
    #expect(page.first { $0.title == "School" }?.files == [1, 2, 10])
    // A new file finds its own chapter.
    var more = papers; more[11] = [.level: "School"]
    page = Chapters.contents(ids + [11], facts: more, book: book)
    #expect(page.first { $0.title == "School" }?.files == [1, 2, 10, 11])
    // Left as it is: not asked again.
    var plain = ChapterBook(); plain.plan.settled = true
    #expect(!Chapters.contents(ids, facts: papers, book: plain, worthAsking: 6)[0].asks)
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

/// What the plan would do, as "file -> folder inside the root".
private func moves(_ sb: Sandbox, _ plan: Int64) throws -> [String: String] {
    Dictionary(uniqueKeysWithValues: try sb.store.planOps(plan).map { op in
        (String(op.src.split(separator: "/").last ?? ""), String((op.dst as NSString).deletingLastPathComponent.dropFirst(sb.root.path.count + 1)))
    })
}
private func studies() throws -> (sb: Sandbox, id: Int64) {
    let sb = try Sandbox(["algebra sem 1.txt", "poetry sem 1.txt", "chess sem 1.txt", "botany sem 2.txt"])
    try sb.store.replaceClusters([("Studies", "", "", try sb.store.files().map { ($0.id, 1) })])
    var book = ChapterBook(); book.divide([], by: .term)
    sb.store.saveChapterBook(book, for: "Studies")
    _ = try FileOperator(store: sb.store).apply(planID: try Organizer(store: sb.store).propose(rootID: sb.root.id, rename: false))
    return (sb, try #require(try sb.store.clusters().first).id)
}

/// Most files stand in one chapter's folder. Whatever happens to that chapter, its folder is not the folder of the collection.
@Test func aChaptersOldFolderNeverBecomesTheCollectionsFolder() throws {
    // Another title: only that chapter moves, to a folder beside the old one.
    var (sb, _) = try studies()
    var book = sb.store.chapterBook("Studies")
    book.titles[ChapterBook.key(["Semester 1"])] = "First Half"
    sb.store.saveChapterBook(book, for: "Studies")
    var plan = try moves(sb, Organizer(store: sb.store).propose(rootID: sb.root.id, rename: false))
    #expect(plan.count == 3 && Set(plan.values) == ["Studies/First Half"])
    // Put back together: everything into the collection's own folder.
    sb = try studies().sb
    book = sb.store.chapterBook("Studies"); book.divide([], by: nil)
    sb.store.saveChapterBook(book, for: "Studies")
    plan = try moves(sb, Organizer(store: sb.store).propose(rootID: sb.root.id, rename: false))
    #expect(plan.count == 4 && Set(plan.values) == ["Studies"])
}

@Test func renamingFoldersOfAPlanKeepsTheChapters() throws {
    let sb = try Sandbox(["algebra sem 1.txt", "poetry sem 1.txt", "botany sem 2.txt", "library card.txt"]), s = sb.store
    try s.replaceClusters([("Studies", "", "", try s.files().map { ($0.id, 1) })])
    var book = ChapterBook(); book.divide([], by: .term)
    s.saveChapterBook(book, for: "Studies")
    let plan = try Organizer(store: s).propose(rootID: sb.root.id, rename: false)
    try s.renamePlanFolder(planID: plan, folder: sb.root.path + "/Studies", to: "College")
    #expect(try Set(moves(sb, plan).values) == ["College", "College/Semester 1", "College/Semester 2"])
    try s.renamePlanFolder(planID: plan, folder: sb.root.path + "/College/Semester 1", to: "First Half")
    #expect(try moves(sb, plan)["poetry sem 1.txt"] == "College/First Half")
    // A file sent to a chapter's folder is in that chapter from now on.
    let card = try #require(try s.planOps(plan).first { $0.src.hasSuffix("library card.txt") })
    try s.retarget(opID: card.id, toFolder: sb.root.path + "/College/First Half")
    let again = try Organizer(store: s).propose(rootID: sb.root.id, rename: false)
    #expect(try moves(sb, again) == ["algebra sem 1.txt": "College/First Half", "poetry sem 1.txt": "College/First Half",
                                     "library card.txt": "College/First Half", "botany sem 2.txt": "College/Semester 2"])
}

@Test func chaptersSurviveMergingAndUndo() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt", "d.txt"]), s = sb.store
    let i = try ["a", "b", "c", "d"].map { try sb.id($0 + ".txt") }
    try s.replaceClusters([("Clay", "", "", [(i[0], 1), (i[1], 1)]), ("Kiln", "", "", [(i[2], 1), (i[3], 1)])])
    var clay = ChapterBook(); clay.own = [["Mugs"]]; clay.placed[i[0]] = ["Mugs"]
    var kiln = ChapterBook(); kiln.own = [["Repairs"]]; kiln.placed[i[2]] = ["Repairs"]
    s.saveChapterBook(clay, for: "Clay"); s.saveChapterBook(kiln, for: "Kiln")
    func id(_ label: String) throws -> Int64 { try #require(try s.clusters().first { $0.label == label }).id }

    var snap = try s.takeGroupSnapshot()
    try s.renameCluster(id("Clay"), to: "Pottery")
    #expect(s.chapterBook("Pottery") == clay)
    try s.restoreGroupSnapshot(snap)
    #expect(s.chapterBook("Clay") == clay)

    // Either name can be the one that stays.
    for name in [nil, "Kiln"] as [String?] {
        snap = try s.takeGroupSnapshot()
        try s.mergeCluster(id("Kiln"), into: id("Clay"), name: name)
        let both = s.chapterBook(name ?? "Clay")
        #expect(Set(both.own) == [["Mugs"], ["Repairs"]] && both.placed == [i[0]: ["Mugs"], i[2]: ["Repairs"]])
        try s.restoreGroupSnapshot(snap)
        #expect(s.chapterBook("Clay") == clay && s.chapterBook("Kiln") == kiln)
    }
}

@Test func dividingAnewLetsGoOfTheOldChapters() {
    var book = ChapterBook(); book.divide([], by: .term)
    book.placed = [1: ["Term 1"], 2: ["Clubs"], 3: []]; book.own = [["Clubs"]]
    book.divide([], by: .level)
    #expect(book.placed == [2: ["Clubs"]])
}

@Test func aChapterIsNeverAFolderTheScanPassesOver() {
    #expect(Store.folderName("node_modules") == "node_modules Files")
    #expect(Store.folderName("Notes.app") == "Notes.app Files")
    #expect(Store.folderName("Semester 1") == "Semester 1")
    #expect(Store.folderName(String(repeating: "\u{1F33B}", count: 80)).utf8.count <= 200)
}

/// A question interrupts: a small book, or one whose papers do not name a level, course or term, is divided only when asked for.
@Test func onlyAQuestionWorthAskingIsAsked() {
    #expect(!Chapters.contents(ids, facts: papers, book: ChapterBook())[0].asks)
    let many = Array(1...20).map(Int64.init)
    let kinds = Dictionary(uniqueKeysWithValues: many.map { ($0, [Facet.type: $0 % 2 == 0 ? "PDF" : "Pictures"]) })
    let page = Chapters.contents(many, facts: kinds, book: ChapterBook())
    #expect(!page[0].asks && page[0].choices.map(\.facet) == [.type])
    let terms = Dictionary(uniqueKeysWithValues: many.map { ($0, [Facet.term: "Term \($0 % 3 + 1)"]) })
    #expect(Chapters.contents(many, facts: terms, book: ChapterBook())[0].asks)
}

/// Nobody has to ask for it: a book is divided in the way that suits its files, and can be divided another way at any time.
@Test func aBookIsDividedInTheWayThatSuitsIt() throws {
    let study = Chapters.arranged(ids, facts: papers, book: ChapterBook())
    #expect(study.plan.by == .level)
    let page = Chapters.contents(ids, facts: papers, book: study)
    #expect(page.map(\.title) == ["", "School", "Postgraduate", "Not sorted yet"] && !page.contains { $0.asks })
    // Divided already, the other ways are still on offer.
    let many = Array(1...20).map(Int64.init)
    let mixed = Dictionary(uniqueKeysWithValues: many.map { ($0, [Facet.kind: $0 % 2 == 0 ? "Payslips" : "Offer Letters", .type: $0 % 4 == 0 ? "PDF" : "Pictures", .year: "\(2020 + $0 % 3)"]) })
    var job = Chapters.arranged(many, facts: mixed, book: ChapterBook())
    #expect(job.plan.by == .kind)
    let top = try #require(Chapters.contents(many, facts: mixed, book: job).first)
    #expect(top.divided && top.choices.map(\.facet) == [.year, .type])
    job.divide([], by: .year)
    #expect(Chapters.contents(many, facts: mixed, book: Chapters.arranged(many, facts: mixed, book: job)).filter { $0.depth == 1 }.map(\.title) == ["2020", "2021", "2022"])
    // Put together, it stays together. Chapters made by hand are the person's own way.
    job.divide([], by: nil)
    #expect(Chapters.arranged(many, facts: mixed, book: job).plan.by == nil)
    var own = ChapterBook(); own.own = [["Clubs"]]
    #expect(Chapters.arranged(many, facts: mixed, book: own) == own)
    #expect(Chapters.contents(many, facts: mixed, book: own)[0].choices.count == 3)
    // Files of one type only when there is nothing better, and nothing at all when few files say where they go.
    let types = Dictionary(uniqueKeysWithValues: many.map { ($0, [Facet.type: $0 % 3 == 0 ? "PDF" : "Slides"]) })
    #expect(Chapters.arranged(many, facts: types, book: ChapterBook()).plan.by == .type)
    let few = Dictionary(uniqueKeysWithValues: many.map { ($0, $0 < 12 ? [Facet.level: $0 % 2 == 0 ? "School" : "Postgraduate"] : [:]) })
    #expect(Chapters.arranged(many, facts: few, book: ChapterBook()).plan.by == nil)
}
