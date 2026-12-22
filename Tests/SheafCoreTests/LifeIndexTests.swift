import Foundation
import Testing
@testable import SheafCore

@Test func internationalHeadingsAndFilenames() {
    let samples = [
        "Relevé de notes": "marksheet", "Leistungsübersicht": "marksheet", "成績証明書": "marksheet",
        "Form I-20": "student visa record", "UCAS application": "application record",
        "Bulletin de paie": "payslip", "Entgeltabrechnung": "payslip", "Nómina": "payslip",
        "Record of employment": "employment record", "Arbeitszeugnis": "employment verification",
        "Form 1099-NEC": "contractor tax", "Form 16A": "tax withholding", "T4 Slip": "salary tax certificate",
        "IR8A": "salary tax certificate", "P45": "salary tax certificate", "W-2": "salary tax certificate",
        "CPF Yearly Statement": "provident fund", "RRSP statement": "retirement account",
        "401(k) statement": "retirement account", "Einkommensteuerbescheid": "tax assessment",
        "Mietvertrag": "rent agreement", "Quittance de loyer": "rent receipt",
        "Explanation of Benefits": "health benefits", "Titre de séjour": "residence permit",
        "Statement of Work": "statement of work", "Training log": "training log"
    ]
    for (heading, kind) in samples {
        #expect(DocKind.guess(name: heading + ".pdf", text: "") == kind, "\(heading)")
        #expect(DocKind.sure(name: "scan.pdf", text: "Example Ltd\n" + heading + "\n2025") == kind, "\(heading)")
    }
    #expect(DocKind.sure(name: "scan.pdf", text: "Ask for a copy of the pension statement before leaving") == nil)
    #expect(DocKind.guess(name: "P450.docx", text: "") == nil)
    #expect(DocKind.guess(name: "Form 1099-NEC.json", text: "") == "software")
    #expect(PaperCatalogue.byKind.count >= 200)
    for row in PaperCatalogue.papers.prefix(PaperCatalogue.headingCount) {
        for phrase in row.names {
            #expect(DocKind.guess(name: phrase + ".pdf", text: "") == row.kind, "\(phrase)")
        }
    }
}

@Test func qualificationNamesAreLocalAndAmbiguityIsPreserved() {
    let samples: [String: StudyLevel] = [
        "A Levels": .school, "Abitur": .school, "NCEA": .school, "IB Diploma": .school,
        "Cégep": .collegeQuebec, "Associate of Science": .associate, "Foundation Degree": .foundation,
        "Licence en informatique": .college, "BSc": .college, "Post Graduate Diploma": .postgraduate,
        "Graduate Diploma": .graduateDiploma, "MBA": .postgraduate, "DPhil": .doctorate,
        "Ausbildung": .vocational, "Staatsexamen": .stateExam, "HND": .diploma
    ]
    for (text, expected) in samples { #expect(StudyLevel.of(name: "scan.pdf", text: text) == expected, "\(text)") }
    #expect(StudyLevel.of(name: "levels.pdf", text: "Level 5") == nil)
    #expect(StudyLevel.of(name: "scan.pdf", text: "Bachelor of Arts or Master of Arts") == nil)
    #expect(StudyLevel.of(name: "Degree.pdf", text: "May 2025") == nil)
}

@Test func lifePathsUseOnlyContextOnThePage() {
    func path(_ kind: String, _ text: String) -> [String] {
        LifeEntry.route(kind: kind, name: "scan.pdf", text: text, collection: nil)
    }
    #expect(path("marksheet", "University: Lake College\nProgramme: MBA\nMajor: Marketing\nAcademic Year: 2025-26\nTerm: 3") ==
            ["Education", "PG", "Lake College", "MBA", "Marketing", "2025-26", "Term 3", "Marksheets"])
    #expect(path("payslip", "Employeur: Jardin SARL\nPoste: Analyste") == ["Work", "Jardin", "Analyste", "Pay and benefits", "Payslips"])
    #expect(path("photo", "Shows: bride, flower") == ["Pictures", "Wedding"])
    #expect(path("receipt", "Destination: Porto\nTrip dates: 2026-06-01") == ["Travel", "Porto", "2026-06-01", "Receipts"])
    #expect(PaperFields("Client: One\nClient: Two").client == nil)
    #expect(PaperFields("Provider: 999999999999").provider == nil)
    #expect(NameTemplate.assemble(kind: "pension statement", values: [.issuer: "Orbit", .year: "2025"]) == "Orbit Pension Statement 2025")
    #expect(NameTemplate.assemble(kind: "rent receipt", values: [.issuer: "Orbit", .year: "2025"]) == nil)
    for key in NameTemplate.recipes.keys { #expect(PaperCatalogue.byKind[key] != nil) }
}

@Test func contextualRegroupRespectsManualDecisionsAndDates() async throws {
    let papers = [
        ("Offer letter.pdf", "Employer: Acorn LLC"), ("Payslip.pdf", "Employer: Acorn LLC"),
        ("Relieving letter.pdf", "Employer: Acorn LLC"), ("Bonus letter.pdf", "Employer: Acorn LLC"),
        ("Hotel booking.pdf", "Destination: Porto\nTrip dates: 2025-03-01"),
        ("Flight ticket.pdf", "Destination: Porto\nTrip dates: 2025-03-01"),
        ("Taxi receipt.pdf", "Destination: Porto\nTrip dates: 2026-03-01"),
        ("Mietvertrag.pdf", "Mietobjekt: 21 Lindenstrasse"), ("Utility bill.pdf", "Service address: 21 Lindenstrasse"),
        ("Academic transcript.pdf", "University: Valley College\nProgram: MBA"),
        ("Degree certificate.pdf", "University: Valley College\nProgram: MBA")
    ]
    let sb = try Sandbox(papers.map { $0.0 })
    let db = sb.store
    var ids: [Int64] = []
    for (name, page) in papers {
        let id = try sb.id(name)
        ids.append(id)
        try db.saveIndexed(fileID: id, analysis: .init(summary: "", docType: "", topics: [], suggestedName: nil, entities: []),
                           extractMethod: "text", chunks: [(page, [1])], fileVector: [1])
    }
    _ = try db.createGroup(label: "Private", fileIDs: [ids[3]])
    for _ in 1...2 {
        let groups = try await ClusterEngine(store: db, ai: OllamaClient()).recluster()
        let members = groups.map { Set($0.memberIDs) }
        for expected in [[0,1,2], [3], [4,5], [7,8], [9,10]] {
            #expect(members.contains(Set(expected.map { ids[$0] })), "\(expected)")
        }
        #expect(try db.cluster(forFile: ids[3])?.label == "Private")
        #expect(try db.cluster(forFile: ids[6]) == nil)
        #expect(Set(members.flatMap { $0 }).count == members.reduce(0) { $0 + $1.count })
    }
}

@Test func noContextNeverProducesAnEmptyGroup() {
    #expect(FilingContext.groups([:], kinds: [:], excluding: []).isEmpty)
    #expect(Employer.name(in: "Employer: Aster LLC\nEmployer: Bright LLC") == nil)
    #expect(PaperFields("Semestre: 3").term == "Semester 3")
    #expect(StudyLevel.of(name: "MA Transcript.pdf", text: "") == .postgraduate)
    #expect(StudyLevel.of(name: "Graduate Certificate.pdf", text: "") == .graduateCertificate)
    #expect(DocKind.guess(name: "T4-2024.pdf", text: "") == "salary tax certificate")
    #expect(DocKind.guess(name: "T4 lounge.pdf", text: "") == nil)
    for name in ["IRP5", "IR56B", "IR8A"] {
        #expect(DocKind.guess(name: name + ".pdf", text: "") == "salary tax certificate")
    }
}

@Test func learnedFilingIsScopedToTheEmployer() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt", "d.txt"])
    let ids = try sb.store.files().map(\.id).sorted()
    try #require(ids.count == 4)
    _ = try sb.store.createGroup(label: "First job", fileIDs: Array(ids.prefix(2)))
    let kinds = Dictionary(uniqueKeysWithValues: ids.map { ($0, "payslip") })
    var contexts: [Int64: FilingContext] = [:]
    for id in ids {
        let page = id == ids[3] ? "Employer: Beta LLC" : "Employer: Acorn LLC"
        contexts[id] = FilingContext(kind: "payslip", name: "scan.pdf", page: page)
    }
    let placed = try sb.store.placements(kinds: kinds, contexts: contexts)
    #expect(placed[ids[2]] == "First job")
    #expect(placed[ids[3]] == nil)
}

@Test func contextGroupsKeepReturnJobsAndEventsApart() {
    var contexts: [Int64: FilingContext] = [:]
    var kinds: [Int64: String] = [:]
    func add(_ id: Int64, _ kind: String, _ text: String) {
        kinds[id] = kind
        contexts[id] = FilingContext(kind: kind, name: "scan.pdf", page: text)
    }
    for id in Int64(1)...6 {
        let period = id < 4 ? "2021 to 2022" : "2024 to 2025"
        add(id, id % 3 == 0 ? "offer letter" : "payslip", "Employer: Acorn LLC\nEmployment period: \(period)")
    }
    add(7, "payslip", "Employer: Acorn LLC")
    add(8, "event booking", "Event: Wedding\nEvent date: 2026-04-06")
    add(9, "photo", "Event: Wedding\nEvent date: 2026-04-06")
    add(10, "photo", "Event: Wedding\nEvent date: 2025-04-06")
    add(11, "purchase order", "Client: Acorn\nProject: Orchid")
    add(12, "receipt", "Client: Acorn\nProject: Orchid")
    #expect(FilingContext.groups(contexts, kinds: kinds, excluding: []) == [[1,2,3], [4,5,6], [8,9], [11,12]])
    #expect(FilingContext.groups(contexts, kinds: kinds, excluding: [3,8,12]) == [[4,5,6]])
}

@Test func confirmedHeadingsCanUseGroundedNamesOffline() async {
    let body = "Pension Statement\nProvider: Orbit\nIssue date: "
    let named = await NameTemplate.named(kind: "pension statement", text: body + "2025-03-17", style: "{year}-{mm} {issuer} Pension") { _, _, _ in
        Issue.record("A labelled issuer and ISO date need no model")
        return [:]
    }
    #expect(named?.modelCalls == 0)
    #expect(named?.name == "2025-03 Orbit Pension")
    for date in ["2025-02-31", "03/04/2025", "2025-02-15\nIssue date: 2025-04-20"] {
        let skipped = await NameTemplate.named(kind: "pension statement", text: body + date) { _, _, _ in [:] }
        #expect(skipped == nil)
    }
}

@Test func browserReadsSearchablePagesBeforeVectors() throws {
    let sb = try Sandbox(["scan.pdf"])
    let file = try #require(sb.store.files().first)
    try sb.store.savePages(fileID: file.id, pages: ["Bulletin de paie\nEmployeur: Jardin SARL"], method: "pdf", mtime: file.mtime)
    let browser = try sb.store.lifeEntries(files: [file], collections: [])
    #expect(browser.first?.path == ["Work", "Jardin", "Pay and benefits", "Payslips"])
    #expect(try sb.store.clusters().isEmpty)
}
