import Foundation
import Testing
@testable import SheafCore

private func sorted(_ groups: [[Int64]], _ kinds: [Int64: String]) -> (groups: [[Int64]], moved: Set<Int64>, leftOut: Set<Int64>) {
    ClusterEngine.sortByKind(groups, kinds: kinds, sure: kinds)
}

@Test func aForm16DoesNotStayAmongTariffPapers() {
    // Tariff papers of no known kind, and the four parts of a Form 16.
    let mine: [Int64] = [21, 22, 23, 24]
    let kinds = Dictionary(uniqueKeysWithValues: mine.map { ($0, "form 16") })
    for tariffs in [Array(Int64(1)...10), Array(Int64(1)...4)] {
        let r = sorted([tariffs + mine], kinds)
        #expect(Set(r.groups) == Set([tariffs, mine]))
        #expect(r.moved == Set(mine) && r.leftOut.isEmpty)
    }
    #expect(sorted([Array(Int64(1)...8) + [21]], [21: "form 16"]).leftOut == [21])
}

@Test func marksheetsAndIDsAreToldApart() {
    var kinds: [Int64: String] = [:]
    for i in Int64(1)...5 { kinds[i] = "identity" }
    for i in Int64(6)...7 { kinds[i] = "marksheet" }
    // No marksheet collection yet: the two start one.
    #expect(Set(sorted([Array(Int64(1)...7)], kinds).groups) == Set([Array(Int64(1)...5), [6, 7]]))
    // A third, found among photos, goes to the collection there is.
    kinds[8] = "marksheet"; for i in Int64(9)...12 { kinds[i] = "photo" }
    let r = sorted([Array(Int64(1)...5), [6, 7], Array(Int64(8)...12)], kinds)
    #expect(r.groups.contains([6, 7, 8]) && r.groups.contains([9, 10, 11, 12]))
    // One marksheet among IDs and no other anywhere: left out of the IDs.
    #expect(sorted([[1, 2, 3, 4, 6]], kinds).leftOut == [6])
}

@Test func thingsOfOneTripOrJobStayTogether() {
    let trip: [Int64: String] = [1: "ticket", 2: "receipt", 3: "photo", 4: "photo"]
    #expect(sorted([[1, 2, 3, 4, 5]], trip).groups == [[1, 2, 3, 4, 5]])
    let job: [Int64: String] = [1: "offer letter", 2: "experience letter", 3: "payslip", 4: "payslip"]
    let r = sorted([[1, 2, 3, 4, 5, 6]], job)
    #expect(r.groups == [[1, 2, 3, 4, 5, 6]] && r.moved.isEmpty && r.leftOut.isEmpty)
}

@Test func onlyAPlainKindMovesAFile() {
    let far = String(repeating: "word ", count: 90)
    #expect(DocKind.sure(name: "12th Marksheet.pdf", text: "") == "marksheet")
    #expect(DocKind.sure(name: "scan.pdf", text: "Government of India. Aadhaar") == "identity")
    // Vaccination certificate that gives an Aadhaar number further down.
    #expect(DocKind.guess(name: "Health Pass.pdf", text: far + "aadhaar") == "identity")
    #expect(DocKind.sure(name: "Health Pass.pdf", text: far + "aadhaar") == nil)
}

@Test func aNameHasToBeTrue() {
    let kinds: [Int64: String] = [1: "ticket", 2: "receipt", 3: "software"]
    #expect(!ClusterEngine.isTrue("Tickets", ids: [1, 2, 3, 4], kinds: kinds))
    #expect(ClusterEngine.isTrue("Tickets", ids: [1, 2], kinds: kinds))
    #expect(!ClusterEngine.isTrue("Source Code", ids: [4, 5, 3], kinds: kinds))
    #expect(ClusterEngine.isTrue("Goa Trip", ids: [1, 2, 3], kinds: kinds))
    #expect(DocKind.guess(name: "notes.txt", text: "Raise an e-ticket with support") == nil)
    #expect(DocKind.guess(name: "scan.pdf", text: "E-Ticket PNR: ABC123 Passenger: A. Rao Departure 06:10") == "ticket")
    #expect(DocKind.guess(name: "transcript.json", text: "") == "software")
}

@Test func onlyPicturesStayAmongPhotos() {
    let kinds: [Int64: String] = [1: "photo", 2: "photo", 3: "portrait photo", 5: "marksheet"]
    // 4 is a note, 5 a photographed marksheet, 6 a picture of no known kind.
    #expect(ClusterEngine.oddOnesOut(amongPictures: [1, 2, 3, 4, 5, 6], isPicture: { $0 != 4 }, kinds: kinds) == [4, 5])
    #expect(ImageKind.isPlainName("Photos 2026") && ImageKind.isPlainName("Screenshots") && !ImageKind.isPlainName("Goa Beach Photos"))
    #expect(ClusterEngine.kindLabel([1, 2, 4], kinds: [1: "photo", 2: "photo"]) == "Related Files")
}

@Test func theAnnexureToAForm16IsOneToo() {
    #expect(DocKind.guess(name: "Annexure_1.pdf", text: "Employee No.: 1 Name: A B TAN of Employer: X Assessment Year: 2023-2024") == "form 16")
    #expect(DocKind.guess(name: "a.pdf", text: "Net payable on delivery") == nil)
}

@Test func thePapersMostPeopleKeepAreKnown() {
    let named = ["Domicile Certificate.pdf": "government certificate", "Vaccination Certificate.pdf": "medical paper", "EPF Form.pdf": "retirement paper",
                 "Sale Deed Flat 4B.pdf": "property paper", "RC Book.pdf": "vehicle paper", "Home Loan Sanction Letter.pdf": "loan paper",
                 "Cover Letter Acme.docx": "cover letter", "Wedding Invitation.jpg": "invitation", "NDA Acme.pdf": "agreement",
                 "Birth Certificate.pdf": "government certificate", "Hotel Voucher Goa.pdf": "hotel booking"]
    for (name, kind) in named { #expect(DocKind.guess(name: name, text: "") == kind) }
    // What was known before stays as it was.
    #expect(DocKind.guess(name: "Rental Agreement.pdf", text: "") == "rent agreement")
    #expect(DocKind.guess(name: "TC.pdf", text: "") == "transfer certificate")
    #expect(DocKind.guess(name: "scan.pdf", text: "Payslip Gross earnings 50,000 Employees Provident Fund 1,800") == "payslip")
    #expect(DocKind.shelf("lab report") == "medical paper")
    #expect(DocKind.ownShelf.map(DocKind.shelf).allSatisfy { ClusterEngine.kindNames[$0] != nil })
    // Every line of the table is read, and every kind has a name.
    #expect(PaperCatalogue.papers.count == PaperCatalogue.table.split(separator: "\n").count)
    #expect(PaperCatalogue.byKind.values.allSatisfy { $0.title != "-" })
    #expect(Set(PaperCatalogue.papers.map(\.stage)) == Set(LifeStage.allCases))
}

@Test func aLifeInPapers() {
    let named = ["Class 10 Report Card.pdf": "marksheet", "Provisional Certificate.pdf": "degree certificate", "GATE Scorecard.pdf": "exam result",
                 "Joining Letter Acme.pdf": "onboarding paper", "Increment Letter 2025.pdf": "appraisal letter", "FNF Statement.pdf": "exit paper",
                 "Form 130 TY 2026-27.pdf": "form 130", "Form 16 Part A.pdf": "form 16", "26AS.pdf": "tax statement", "P60 2024.pdf": "salary tax certificate",
                 "W-2 2024.pdf": "salary tax certificate", "PPO Order.pdf": "retirement paper", "Jeevan Pramaan.pdf": "retirement paper",
                 "Will and Testament.pdf": "legal paper", "Rent Receipt May.pdf": "rent receipt", "Home Loan Statement.pdf": "loan paper",
                 "Ration Card.jpg": "identity", "DBMS Assignment 2.pdf": "assignment", "Goa Itinerary.docx": "trip plan"]
    for (name, kind) in named { #expect(DocKind.guess(name: name, text: "") == kind) }
    #expect(DocKind.guess(name: "scan.pdf", text: "FORM NO. 130\nPART A") == "form 130")
    #expect(PaperCatalogue.stage(of: "payslip") == .work && PaperCatalogue.stage(of: "retirement paper") == .retirement)
}

@Test func aJobIsOneCollection() {
    #expect(Employer.name(in: "DETAILS OF YOU WORKING WITH ORBIT LEARNING EDUCATION PVT. LTD. from May")?.lowercased() == "orbit learning")
    #expect(Employer.name(in: "Orbit Learning Educaton Pvt. Ltd. Payslip for August 2023") == "Orbit Learning")
    #expect(Employer.name(in: "exciting opportunities with TATA Consultancy Services Limited") == "TATA Consultancy Services")
    #expect(Employer.name(in: "Location Delhi DOJ 02/05/2022 Orbit Learning Educaton Pvt. Ltd. Ground Floor") == "Orbit Learning")
    #expect(Employer.name(in: "Dear Asha, thank you") == nil)
    let kinds: [Int64: String] = [1: "offer letter", 2: "payslip", 3: "payslip", 4: "experience letter", 5: "offer letter", 6: "payslip"]
    let who: [Int64: String] = [1: "Orbit Learning", 2: "ORBIT LEARNING", 3: "Orbit Learning", 4: "Orbit Learning", 5: "TCS"]
    let r = ClusterEngine.byEmployer([[2, 3, 6], [1, 5, 9], [4, 7, 8]], kinds: kinds, employer: who)
    #expect(Set(r.groups) == Set([[1, 2, 3, 4], [5, 9], [7, 8]]))
    // Payslips alone are not a job.
    #expect(ClusterEngine.byEmployer([[2, 3, 6]], kinds: kinds, employer: [2: "A", 3: "A", 6: "A"]).moved.isEmpty)
}

@Test func schoolAndCollegeMarksheetsAreTwoCollections() {
    #expect(StudyLevel.of(name: "XIIth Marksheet.pdf", text: "") == .school)
    #expect(StudyLevel.of(name: "Marksheet UG.pdf", text: "") == .college)
    #expect(StudyLevel.of(name: "scan.pdf", text: "Post Graduate Diploma in Management") == .postgraduate)
    #expect(StudyLevel.of(name: "scan.pdf", text: "Doctor of Philosophy") == .doctorate)
    #expect(StudyLevel.of(name: "scan.pdf", text: "hello") == nil)
    var kinds: [Int64: String] = [:]
    for i in Int64(1)...6 { kinds[i] = "marksheet" }
    let level: [Int64: StudyLevel] = [1: .school, 2: .school, 3: .school, 4: .college, 5: .college]
    #expect(Set(ClusterEngine.byLevel([Array(Int64(1)...6)], kinds: kinds, level: level)) == Set([[1, 2, 3, 6], [4, 5]]))
    // One from college is not a collection.
    #expect(ClusterEngine.byLevel([[1, 2, 3, 4]], kinds: kinds, level: level) == [[1, 2, 3, 4]])
}

@Test func anAlbumIsNamedAfterWhatMostOfItShows() {
    let w = "Shows: people, wedding, sari", p = "Shows: people, crowd", egg = "Shows: easter egg, art"
    #expect(ImageKind.scene([w, w, p]) == "Wedding")
    #expect(ImageKind.scene([w, p, p, p]) == nil)
    #expect(ImageKind.scene([egg, egg, egg]) == nil)
}

@Test func marksheetsAndExperienceLettersHaveANamePattern() {
    #expect(NameTemplate.assemble(kind: "marksheet", values: [.subject: "Class 12", .year: "2018"]) == "Class 12 Marksheet 2018")
    #expect(NameTemplate.assemble(kind: "experience letter", values: [.issuer: "Orbit Learning", .year: "2024", .month: "Mar"]) == "Orbit Learning Experience Letter Mar 2024")
    #expect(NameTemplate.assemble(kind: "marksheet", values: [.subject: "Class 12"]) == nil)
}

@Test func regroupKeepsCollectionsWhileTheWholeLibraryIsPending() async throws {
    let sb = try Sandbox(["one.txt", "two.txt"])
    let ids = try sb.store.files().map(\.id)
    try #require(ids.count == 2)
    try sb.store.replaceClusters([("Notes", "", "", ids.map { ($0, 1.0) })])
    let before = try sb.store.clusters()
    try #require(before.count == 1)
    let result = try await ClusterEngine(store: sb.store, ai: OllamaClient()).recluster()
    #expect(result.first?.id == before.first?.id)
    let saved = try sb.store.clusters()
    #expect(saved.first?.label == "Notes")
    #expect(Set(saved.first?.memberIDs ?? []) == Set(ids))
}

private func read(_ store: Store, _ id: Int64, _ text: String) throws {
    try store.saveIndexed(fileID: id, analysis: .init(summary: "", docType: "", topics: [], suggestedName: nil, entities: []),
                          extractMethod: "text", chunks: [(text, [1])], fileVector: [1])
}

@Test func collectionsWaitForTheirFilesButNotForNewOnes() async throws {
    let job = ["Offer letter.pdf", "Payslip.pdf", "Relieving letter.pdf"], notes = (1...7).map { "note \($0).txt" }
    let sb = try Sandbox(job + notes)
    let ids = try (job + notes).map { try sb.id($0) }
    func text(_ i: Int) -> String { i < 3 ? "Employer: Acorn LLC" : "note number \(i)" }
    for (i, id) in ids.enumerated() { try read(sb.store, id, text(i)) }
    try sb.store.replaceClusters([("Old", "", "", ids.map { ($0, 1.0) })])
    let engine = ClusterEngine(store: sb.store, ai: OllamaClient())

    // One of ten still has to be read again: nothing changes.
    try sb.store.requeue(fileID: ids[9])
    let held = try await engine.recluster()
    #expect(held.map(\.label) == ["Old"] && Set(held[0].memberIDs) == Set(ids))
    #expect(try sb.store.waitingInCollections().ready == [ids[9]])

    // Read, with a new file waiting that is in no collection: the collections are made again.
    try read(sb.store, ids[9], text(9))
    write("new", sb.dir.appendingPathComponent("new.txt"))
    #expect(try Scanner(store: sb.store).scan(root: sb.root).added == 1)
    let after = try await engine.recluster()
    #expect(after.contains { Set($0.memberIDs) == Set(ids.prefix(3)) })
}

@Test func filesThatAreAwayKeepTheirCollection() async throws {
    let sb = try Sandbox(["a.txt", "b.txt"])
    let drive = tempDir().appendingPathComponent("Drive")
    for n in ["x.txt", "y.txt"] { write("trip \(n)", drive.appendingPathComponent(n)) }
    _ = try sb.store.addRoot(path: drive.path)
    _ = Scanner.scanAll(store: sb.store)
    let files = try sb.store.files()
    for f in files { try read(sb.store, f.id, f.name) }
    let trip = files.filter { $0.path.hasPrefix(drive.path) }.map(\.id)
    try #require(trip.count == 2)
    try sb.store.replaceClusters([("Goa Trip", "", "", trip.map { ($0, 1.0) })])

    // Everything has to be read again, and the drive is not there.
    for id in trip { try sb.store.requeue(fileID: id) }
    try FileManager.default.removeItem(at: drive)
    #expect(try sb.store.waitingInCollections().away == Set(trip))
    let after = try await ClusterEngine(store: sb.store, ai: OllamaClient()).recluster()
    #expect(Set(after.first { $0.label == "Goa Trip" }?.memberIDs ?? []) == Set(trip))
}

@Test func aCertificateOfAchievementIsACourseCertificate() {
    #expect(DocKind.guess(name: "11.png", text: "Certificate of Achievement\nThis is awarded to Riya Kapoor") == "course certificate")
}

@Test func loneTaxPapersFindEachOther() {
    // One of each, spread over rent papers and a job: together they are a pile, alone they are not.
    let kinds: [Int64: String] = [1: "rent receipt", 2: "rent receipt", 3: "tax return", 4: "tax saving proof", 11: "form 16"]
    let r = sorted([[1, 2, 3, 4], [11, 12, 13, 14]], kinds)
    #expect(Set(r.groups) == Set([[1, 2], [12, 13, 14], [3, 4, 11]]))
    #expect(r.moved == [3, 4, 11] && r.leftOut.isEmpty)
    // A pile of mixed tax papers is left whole, and a stray joins it.
    let mixed: [Int64: String] = [1: "form 16", 2: "tax statement", 3: "tax return", 21: "tax saving proof"]
    #expect(Set(sorted([[1, 2, 3, 4], [20, 21, 22, 23]], mixed).groups) == Set([[1, 2, 3, 4, 21], [20, 22, 23]]))
}
