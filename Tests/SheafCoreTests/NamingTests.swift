import Testing
@testable import SheafCore

@Test func gluedNamesGetTheirSpacesBack() {
    #expect(PathSafety.spaced("Riya_Kapoor_Resume2024") == "Riya Kapoor Resume 2024")
    #expect(PathSafety.spaced("DessertRecipes") == "Dessert Recipes")
    #expect(PathSafety.spaced("Kitebase V2Ideas") == "Kitebase V2 Ideas")
    #expect(PathSafety.spaced("IndiGo E-Ticket") == "IndiGo E-Ticket")
    #expect(PathSafety.spaced("iPhone Backup") == "iPhone Backup")
    #expect(ClusterEngine.capWords("Animal Bird Plant Flower") == "Animal Bird Plant")
}

@Test func ownerNameIsTakenOutAnywhere() {
    let owners = ["ARJUN RAO"]
    #expect(ClusterEngine.withoutOwner("Rao Identification Records", owners: owners) == "Identification Records")
    #expect(ClusterEngine.withoutOwner("Exam-Admission-Documents-for-ARJUN-RAO", owners: owners) == "Exam Admission Documents")
    #expect(ClusterEngine.withoutOwner("ARJUN RAO Resumes PGX Related", owners: owners) == "Resumes PGX Related")
    #expect(ClusterEngine.withoutOwner("Arjun Rao's Orbit Learning Employment Records", owners: owners) == "Orbit Learning Employment Records")
    #expect(ClusterEngine.withoutOwner("Arjun", owners: owners) == "Arjun")   // nothing left: keep it
}

@Test func peoplesNamesAreNotCollectionNames() {
    let people = ["Ramesh Singh Rao", "Neha Mehta"]
    #expect(ClusterEngine.withoutPeople("Ramesh Singh Rao's", people: people) == "")
    #expect(ClusterEngine.withoutPeople("Neha Mehta UXR Materials", people: people) == "UXR Materials")
    #expect(ClusterEngine.withoutPeople("Tax Returns", people: people) == "Tax Returns")
    #expect(ClusterEngine.kindLabel([1, 2, 3], kinds: [1: "identity", 2: "identity", 3: "marksheet"]) == "ID Documents")
}

@Test func kindOfPaperFromNameAndFirstPage() {
    #expect(DocKind.guess(name: "Newest_Resume.pdf", text: "") == "resume")
    #expect(DocKind.guess(name: "Chess_Certificate.pdf", text: "") == "certificate")
    #expect(DocKind.guess(name: "COURSERA_Certificate_Basics.pdf", text: "") == "course certificate")
    #expect(DocKind.guess(name: "scan0042.pdf", text: "This certificate of completion is awarded to") == "course certificate")
    #expect(DocKind.guess(name: "In house training day.pdf", text: "") == "course certificate")
    #expect(DocKind.guess(name: "Charactor Certificate Arjun.pdf", text: "") == "transfer certificate")
    #expect(DocKind.guess(name: "Acorn_Internship_Completion_Certificate.pdf", text: "") == "experience letter")
    #expect(DocKind.guess(name: "Aadhar scan.png", text: "") == "identity")
    #expect(DocKind.guess(name: "School Transfer Cetificate.pdf", text: "") == "transfer certificate")
    #expect(DocKind.guess(name: "test_output_1.json", text: "") == "software")
    // Cases from a real Downloads folder that went into the wrong collection.
    #expect(DocKind.guess(name: "passport size.png", text: "") == "portrait photo")
    #expect(DocKind.guess(name: "JD_Acorn_Analyst.pdf", text: "") == "job description")
    #expect(DocKind.guess(name: "scan.pdf", text: "Key Responsibilities: own the roadmap") == "job description")
    #expect(DocKind.guess(name: "IMG_2231.jpg", text: "INCOME TAX DEPARTMENT Permanent Account Number Card") == "identity")
    #expect(DocKind.guess(name: "PackageHelper-v1.2.0-macOS-universal/LICENSE", text: "MIT License Permission is hereby granted, free of charge") == "software")
    #expect(DocKind.guess(name: "rag.js", text: "") == "software")
    #expect(DocKind.guess(name: "IMG_0412.jpg", text: "Shows: beach, sea, sky") == "photo")
    #expect(DocKind.guess(name: "download.pdf", text: "") == nil)
    #expect(DocKind.guess(name: "scan.pdf", text: "This is to certify that Arjun has successfully completed") == "course certificate")
}
@Test func NoHangingWordAfterTheCut() {
    #expect(ClusterEngine.withoutPeople("Investment Trends in", people: []) == "Investment Trends")
    #expect(ClusterEngine.withoutPeople("Trip to the", people: []) == "Trip")
    #expect(ClusterEngine.withoutPeople("Goa Trip Photos", people: []) == "Goa Trip Photos")
}
@Test func AndDoesNotCountAsAWord() {
    #expect(ClusterEngine.capWords("Resume and Cover Letters") == "Resume & Cover Letters")
    #expect(ClusterEngine.capWords("Flower and Plant Photos Collection") == "Flower & Plant Photos")
    #expect(ClusterEngine.capWords("Goa Trip Photos From 2024") == "Goa Trip Photos")
}

@Test func picturesAreNamedFromEvidenceOnly() {
    let none = ImageKind.Header(), cam = ImageKind.Header(camera: true, alpha: false, year: 2023), clear = ImageKind.Header(camera: false, alpha: true, year: nil)
    #expect(ImageKind.classify(name: "Screenshot 2026-03-01 at 10.12.44.png", ext: "png", text: "", header: none) == .screenshot)
    #expect(ImageKind.classify(name: "screenshot.png", ext: "png", text: "", header: none) == .screenshot)
    #expect(ImageKind.classify(name: "DSC_0412.JPG", ext: "JPG", text: "Shows: people, celebration", header: none) == .photo)
    #expect(ImageKind.classify(name: "holiday.jpg", ext: "jpg", text: "", header: cam) == .photo)
    #expect(ImageKind.classify(name: "robot_wave.png", ext: "png", text: "Shows: easter egg, cartoon", header: none) == .illustration)
    #expect(ImageKind.classify(name: "robot_sit.png", ext: "png", text: "", header: clear) == .illustration)
    #expect(ImageKind.classify(name: "passport size.png", ext: "png", text: "", header: none) == .portrait)
    let app = String(repeating: "Fresh Toned Milk Add to cart ", count: 5)
    #expect(ImageKind.classify(name: "a1.png", ext: "png", text: app, header: none) == .screenshot)
    #expect(ImageKind.classify(name: "10th Marksheet IMG.jpg", ext: "jpg", text: app, header: none) == nil)
    #expect(ImageKind.classify(name: "robot_idle.webp", ext: "webp", text: "", header: clear) == .illustration)
    #expect(ImageKind.sharedNameWord(["Studio Headshot 1.png", "Studio Headshot 2.png", "passport size.png"]) == nil)

    let sprig = ImageKind.collectionName(kinds: [.illustration, .illustration, .illustration], total: 3,
                                         names: ["robot_wave.png", "robot_sit.png", "robot-happy.png"], years: [])
    #expect(sprig?.label == "Robot Illustrations")
    let dsc = ImageKind.collectionName(kinds: [.photo, .photo, .photo, .photo], total: 4,
                                       names: ["DSC_0401.JPG", "DSC_0402.JPG", "DSC_0403.JPG", "DSC_0404.JPG"], years: [2024, 2024, 2024, 2023])
    #expect(dsc?.label == "Photos 2024")
    let shots = ImageKind.collectionName(kinds: [.screenshot, .screenshot], total: 2, names: ["Screenshot 1.png", "Screenshot 2.png"], years: [])
    #expect(shots?.label == "Screenshots")
    // Mostly documents: the writing model names it.
    #expect(ImageKind.collectionName(kinds: [.photo], total: 3, names: ["a.pdf", "b.pdf", "c.jpg"], years: []) == nil)
}

@Test func generatedDatasetsBecomeOneCollection() {
    var files: [(id: Int64, path: String)] = []
    var id: Int64 = 0
    for i in 0..<12 { for n in ["screenshot.png", "hierarchy.xml", "frame_info.json"] {
        id += 1; files.append((id, "/U/Desktop/recorder/recording/_observations/obs_1000000\(i)00/\(n)"))
    } }
    for i in 0..<6 { id += 1; files.append((id, "/U/Desktop/recorder/recording_2026010\(i)_1000/actions/action_00\(i).json")) }
    // Ordinary folders with a year in their names are not a dataset.
    for y in ["Tax 2021", "Tax 2022", "Resumes"] { id += 1; files.append((id, "/U/Desktop/Papers/\(y)/a.pdf")) }
    let d = ClusterEngine.datasets(files: files, roots: ["/U/Desktop"])
    #expect(d.keys.sorted() == ["/U/Desktop/recorder"])
    #expect(d["/U/Desktop/recorder"]?.count == 42)
    #expect(ClusterEngine.looksLikeFileName("play.py") && ClusterEngine.looksLikeFileName("hierarchy.xml"))
    #expect(!ClusterEngine.looksLikeFileName("Tax Returns") && !ClusterEngine.looksLikeFileName("Node.js Notes"))
}

@Test func shoutedNamesAreCalmedButAcronymsStay() {
    #expect(ClusterEngine.unshout("LICENSES AGREEMENTS") == "Licenses Agreements")
    #expect(ClusterEngine.unshout("ABC RECEIPTS") == "ABC Receipts")
    #expect(ClusterEngine.unshout("PAN Card") == "PAN Card")
    #expect(ClusterEngine.unshout("my garden notes") == "My Garden Notes")
}

@Test func pilesOfTheSameKindAreJoined() {
    let groups: [[Int64]] = [[1, 2, 3, 4], [5, 6], [7, 8, 9], [10, 11]]
    let key: ([Int64]) -> String? = { g in g.contains(1) || g.contains(5) ? "kind:resume" : (g.contains(7) ? "kind:payslip" : nil) }
    let merged = ClusterEngine.mergeSameKind(groups, key: key, limit: 40)
    #expect(merged.count == 3)
    #expect(Set(merged[0]) == [1, 2, 3, 4, 5, 6])
    // Never past the size limit.
    #expect(ClusterEngine.mergeSameKind(groups, key: key, limit: 5).count == 4)
}

@Test func bothModelSizesAreOfferedAndTheBiggerIsPreferred() {
    #expect(OllamaClient.recommendedChatModel == ModelTier.bigger.model)
    #expect(OllamaClient.preferredChatModels.first == ModelTier.bigger.model)
    for t in ModelTier.allCases { #expect(OllamaClient.chatChoices.contains { $0.name == t.model }) }
    #expect(ModelTier.bigger.label.contains("Recommended"))
    #expect(ModelTier.light.label.contains("Quicker"))
}

// MARK: Name recipes

private final class Calls: @unchecked Sendable { var n = 0; var seen: [Int] = []; var systems: [String] = [] }

@Test func taxYearsAreReadByPattern() {
    let v = NameTemplate.patternValues("Indian Income Tax Return Acknowledgement. Assessment Year: 2024-25. PAN XXXXX")
    #expect(v[.ay] == "2024-25" && v[.fy] == "2023-24")
    #expect(NameTemplate.patternValues("Financial Year 2023-24")[.ay] == "2024-25")
    #expect(NameTemplate.patternValues("Assessment Year 2024-27")[.ay] == nil)
    #expect(NameTemplate.patternValues("Assessment Year 2024-25 ... compared with Assessment Year 2023-24")[.ay] == nil)
    #expect(NameTemplate.assemble(kind: "tax return", values: [.ay: "2024-25"]) == "ITR AY 2024-25")
    #expect(NameTemplate.assemble(kind: "tax return", values: [:]) == nil)
}

@Test func twoPapersOfOneKindDoNotGetTheSameName() {
    // A monthly bill without its month is not named by the recipe (twelve "BESCOM Bill 2026"s otherwise).
    #expect(NameTemplate.assemble(kind: "utility bill", values: [.issuer: "BESCOM", .year: "2026"]) == nil)
    #expect(NameTemplate.assemble(kind: "utility bill", values: [.issuer: "BESCOM", .month: "Mar", .year: "2026"]) == "BESCOM Bill Mar 2026")
    // Original, revised and acknowledgement; someone else's return carries their name.
    let ack = "ITR-V Indian Income Tax Return Acknowledgement Assessment Year 2024-25"
    #expect(NameTemplate.flags(kind: "tax return", text: ack) == ["Acknowledgement"])
    #expect(NameTemplate.flags(kind: "tax return", text: "Return filed under section 139(5) Assessment Year 2024-25") == ["Revised"])
    #expect(NameTemplate.assemble(kind: "tax return", values: [.ay: "2024-25", .holder: "Ramesh Singh Rao"], flags: ["Revised"]) == "ITR AY 2024-25 Revised Ramesh Singh Rao")
    // A statement is named by its period.
    #expect(NameTemplate.assemble(kind: "bank statement", values: [.issuer: "Axis Bank", .month: "Apr", .year: "2025", .endMonth: "Mar", .endYear: "2026"]) == "Axis Bank Statement Apr 2025 to Mar 2026")
    #expect(NameTemplate.assemble(kind: "bank statement", values: [.issuer: "Axis Bank", .month: "Mar", .year: "2026", .endMonth: "Mar", .endYear: "2026"]) == "Axis Bank Statement Mar 2026")
    #expect(NameTemplate.assemble(kind: "admit card", values: [.subject: "CAT 2025", .year: "2025"]) == "CAT 2025 Admit Card")
}

@Test func theOwnersNameIsLeftOutAndOthersAreKept() {
    let page = "Name: RAMESH SINGH RAO. Assessment Year 2024-25"
    let owners = ["Arjun Rao"]
    #expect(NameTemplate.checkedValues(["holder": "Ramesh Singh Rao"], kind: "tax return", text: page, owners: owners)[.holder] == "Ramesh Singh Rao")
    #expect(NameTemplate.checkedValues(["holder": "Arjun Rao"], kind: "tax return", text: "Name: ARJUN RAO", owners: owners)[.holder] == nil)
    #expect(NameTemplate.checkedValues(["holder": "Riya"], kind: "tax return", text: "Name: Riya", owners: owners)[.holder] == nil)   // one word is not a full name
}

@Test func valuesMustBeOnThePageAsWholeWordsAndRealDates() {
    // "CAT" is not found inside "Category"; "May" in "you may" is not a month.
    #expect(NameTemplate.checkedValues(["subject": "CAT", "year": 2025], kind: "admit card", text: "Category: General. Exam date 24/11/2025")[.subject] == nil)
    #expect(NameTemplate.checkedValues(["subject": "CAT", "year": 2025], kind: "admit card", text: "CAT 2025 Admit Card. Exam date 24/11/2025")[.subject] == "CAT")
    let bill = "BESCOM Electricity Bill. Bill date 12/03/2026. You may pay online. Since 1998 serving Bengaluru."
    #expect(NameTemplate.checkedValues(["issuer": "Bescom", "year": 2026, "month": 5], kind: "utility bill", text: bill)[.month] == nil)
    #expect(NameTemplate.checkedValues(["issuer": "Bescom", "year": 2026, "month": 3], kind: "utility bill", text: bill)[.month] == "Mar")
    // A year printed only as "since 1998" is not the bill's date.
    #expect(NameTemplate.checkedValues(["issuer": "Bescom", "year": 1998, "month": 3], kind: "utility bill", text: bill)[.year] == nil)
    // Made-up issuers and numbers never pass.
    #expect(NameTemplate.checkedValues(["issuer": "Tata Power", "year": 2026, "month": 3], kind: "utility bill", text: bill)[.issuer] == nil)
    #expect(NameTemplate.checkedValues(["issuer": "Bescom 123456"], kind: "utility bill", text: bill)[.issuer] == nil)
}

@Test func aJourneyIsReadInTheOrderThePageGivesIt() {
    let page = "IndiGo e-ticket. PNR 8XK2LM. Onward: DEL Delhi to GOI Goa, 14 Dec 2026. Return: Goa to Delhi, 20 Dec 2026"
    let ok = NameTemplate.checkedValues(["issuer": "IndiGo e-ticket", "place": "Delhi to Goa", "year": 2026, "month": 12], kind: "ticket", text: page)
    #expect(ok[.issuer] == "IndiGo" && ok[.place] == "Delhi to Goa" && ok[.month] == "Dec")
    #expect(NameTemplate.checkedValues(["place": "Goa to Delhi", "year": 2026], kind: "ticket", text: page)[.place] == nil)
    #expect(NameTemplate.checkedValues(["place": "City to City", "year": 2026], kind: "ticket", text: page)[.place] == nil)
    #expect(NameTemplate.checkedValues(["issuer": "lab", "year": 2026], kind: "lab report", text: "Reference range lab 12/03/2026")[.issuer] == nil)
}

@Test func aFileIsOnlyNamedAfterAKindItReallyIs() async {
    // A day-by-day itinerary is a trip plan even if a ticket recipe was requested.
    let plan = "Day 1: land in Goa, Baga beach. Day 2: Old Goa churches. Budget 20,000. Dec 2026"
    let calls = Calls()
    let n = await NameTemplate.name(kind: "ticket", text: plan, confirmed: false) { sys, _, _ in
        calls.systems.append(sys); return ["is_match": false]
    }
    #expect(n == nil && calls.systems.first?.contains("is_match") == true)
    #expect(DocKind.fromText(plan) == "trip plan")
    #expect(DocKind.fromText("Boarding pass. Gate 12. Seat 14C") == "ticket")
    // When the page itself shows the kind, the model is not asked to confirm it.
    let calls2 = Calls()
    _ = await NameTemplate.name(kind: "ticket", text: "Boarding pass", confirmed: true) { sys, _, _ in calls2.systems.append(sys); return [:] }
    #expect(calls2.systems.first?.contains("is_match") == false)
}

@Test func readingStopsAsSoonAsTheRecipeIsFilled() async {
    let top = "Pay slip for the month of March 2026. Employer: Acme Software Pvt Ltd. " + String(repeating: "x ", count: 600)
    let calls = Calls()
    let name = await NameTemplate.name(kind: "payslip", text: top) { _, user, _ in
        calls.n += 1; calls.seen.append(user.count)
        return ["issuer": "Acme Software Pvt Ltd.", "year": 2026, "month": 3, "holder": ""]
    }
    #expect(name == "Acme Software Payslip Mar 2026")
    #expect(calls.n == 1 && calls.seen[0] < 700)

    let late = "Acme Software. " + String(repeating: "Employee earnings and deductions. ", count: 25) + "Salary for March 2026"
    let calls2 = Calls()
    let name2 = await NameTemplate.name(kind: "payslip", text: late) { _, user, _ in
        calls2.n += 1
        return user.contains("2026") ? ["issuer": "Acme Software", "year": 2026, "month": 3] : ["issuer": "", "year": 0, "month": 0]
    }
    #expect(name2 == "Acme Software Payslip Mar 2026" && calls2.n >= 2)

    let calls3 = Calls()
    let name3 = await NameTemplate.name(kind: "payslip", text: "Employee earnings and deductions", ask: { _, _, _ in calls3.n += 1; return ["year": 2031, "month": 5] })
    #expect(name3 == nil && calls3.n == 1)
    // A tax return's year comes from the page; one look is still taken for whose return it is.
    let calls4 = Calls()
    let name4 = await NameTemplate.name(kind: "tax return", text: "ITR-V Income Tax Return Acknowledgement Assessment Year 2025-26 Name: Ramesh Singh Rao", owners: ["Arjun Rao"]) { _, _, _ in
        calls4.n += 1; return ["holder": "Ramesh Singh Rao"]
    }
    #expect(name4 == "ITR AY 2025-26 Acknowledgement Ramesh Singh Rao" && calls4.n == 1)
}

@Test func moreKindsOfPaperAreRecognised() {
    #expect(DocKind.guess(name: "ITR-V_2024.pdf", text: "") == "tax return")
    #expect(DocKind.guess(name: "scan.pdf", text: "Indian Income Tax Return Acknowledgement Assessment Year 2024-25") == "tax return")
    #expect(DocKind.guess(name: "Form16_Acme.pdf", text: "") == "form 16")
    #expect(DocKind.guess(name: "scan.pdf", text: "Certificate under section 203 of the Income-tax Act. Income Tax Department") == "form 16")
    #expect(DocKind.guess(name: "Electricity Bill March.pdf", text: "") == "utility bill")
    #expect(DocKind.guess(name: "scan.pdf", text: "Meter reading 4521. Units consumed 310") == "utility bill")
    #expect(DocKind.guess(name: "Rental Agreement Koramangala.pdf", text: "") == "rent agreement")
    #expect(DocKind.guess(name: "Health Insurance Policy.pdf", text: "") == "insurance policy")
    #expect(DocKind.guess(name: "scan.pdf", text: "Test name Hemoglobin. Reference range 13-17 g/dL") == "lab report")
    #expect(DocKind.guess(name: "IndiGo E-Ticket.pdf", text: "") == "ticket")
    #expect(DocKind.guess(name: "IMG_2231.jpg", text: "INCOME TAX DEPARTMENT Permanent Account Number Card") == "identity")
    #expect(Indexer.tidyName("Acme Software Pvt Ltd.") == "Acme Software")
}

// Issuers are named the way a person would name them.
@Test func issuersAreNamedTheWayAPersonWould() {
    #expect(NameTemplate.issuerName("Orbit Learning Educaton") == "Orbit Learning")
    #expect(NameTemplate.issuerName("Orbit Learning Education") == "Orbit Learning")
    #expect(NameTemplate.issuerName("Axis Bank") == "Axis Bank")
    #expect(NameTemplate.sameSpelling(["Orbit Learning Payslip May 2018", "Orbit Learning Payslip Nov 2018", "ACS Offer Letter"]) == ["Orbit Learning Payslip May 2018", "Orbit Learning Payslip Nov 2018", "ACS Offer Letter"])
    // A bank statement's issuer is on its letterhead, not a transfer further down.
    let stmt = "CANARA BANK. Savings Account Statement. Statement period 01/02/2019 to 28/02/2019. " + String(repeating: "Opening balance ", count: 30) + "IFT Orbit Learning Education salary credit 05/02/2019"
    #expect(NameTemplate.checkedValues(["issuer": "IFT Orbit Learning Education", "year": 2019], kind: "bank statement", text: stmt)[.issuer] == nil)
    #expect(NameTemplate.checkedValues(["issuer": "Canara Bank", "year": 2019], kind: "bank statement", text: stmt)[.issuer] == "Canara Bank")
    // Bracketed codes are left out; an exam's year is taken from beside its name.
    #expect(NameTemplate.checkedValues(["subject": "ABC (ABCD ABCD C)", "year": 2020], kind: "admit card", text: "ABC admit card 4 Feb 2020")[.subject] == "ABC")
    #expect(NameTemplate.checkedValues(["subject": "CAT", "year": 2019], kind: "admit card", text: "Common Admission Test CAT 2019 Admit Card")[.year] == "2019")
    #expect(NameTemplate.checkedValues(["subject": "NMAT by GMAC", "year": 2019], kind: "admit card", text: "NMAT by GMAC 2019 Admit Card")[.year] == "2019")
}

@Test func aStatementIsIssuedByABankNotByAPerson() {
    let short = "IFT Orbit Learning Education salary credit 05/02/2019. Arjun Rao. Statement period Feb 2019"
    #expect(NameTemplate.checkedValues(["issuer": "IFT Orbit Learning Education", "year": 2019], kind: "bank statement", text: short)[.issuer] == nil)
    #expect(NameTemplate.checkedValues(["issuer": "Arjun Rao", "year": 2019], kind: "bank statement", text: short, owners: ["Arjun Rao"])[.issuer] == nil)
    #expect(NameTemplate.checkedValues(["issuer": "Federal Bank", "year": 2019], kind: "bank statement", text: "Federal Bank statement Feb 2019")[.issuer] == "Federal Bank")
    #expect(NameTemplate.checkedValues(["issuer": "Acorn Consultancy Services", "year": 2019], kind: "offer letter", text: "Acorn Consultancy Services Limited. ACS offer of employment 4 Feb 2019")[.issuer] == "ACS")
}

@Test func examNamesAreTheShortFormWithoutTheYear() {
    let cat = "CAT 2019 COMMON ADMISSION TEST (CAT) 2019 ADMIT CARD Shift S1"
    #expect(NameTemplate.checkedValues(["subject": "CAT 2019", "year": 2019], kind: "admit card", text: cat)[.subject] == "CAT")
    #expect(NameTemplate.checkedValues(["subject": "COMMON ADMISSION TEST (CAT)", "year": 2019], kind: "admit card", text: cat)[.subject] == "CAT")
    // "2024-2025" is printed as a session.
    #expect(NameTemplate.checkedValues(["subject": "NMAT by GMAC", "year": 2019], kind: "admit card", text: "ADMIT CARD 2019-2020 NMAT by GMAC ID AB000000001")[.year] == "2019")
    #expect(NameTemplate.issuerName("Acorn Consultancy Services") == "Acorn Consultancy Services")
}

// MARK: Quicker, without losing accuracy

@Test func aStatementWithoutABankOnItsLetterheadIsAskedOnce() async {
    // Reading further cannot help: the issuer is only taken from the letterhead, which the first look covers.
    let stmt = "IFT Orbit Learning Education salary credit 05/02/2019. Statement period Feb 2019. " + String(repeating: "Opening balance 1200 ", count: 120)
    let calls = Calls()
    let n = await NameTemplate.named(kind: "bank statement", text: stmt) { _, _, _ in calls.n += 1; return ["issuer": "IFT Orbit Learning", "year": 2019, "month": 2] }
    #expect(n == nil && calls.n == 1)
    // A date further down is still looked for.
    let late = "Acme Software. " + String(repeating: "Employee earnings and deductions. ", count: 25) + "Salary for March 2026"
    let calls2 = Calls()
    _ = await NameTemplate.named(kind: "payslip", text: late) { _, user, _ in
        calls2.n += 1; return user.contains("2026") ? ["issuer": "Acme Software", "year": 2026, "month": 3] : ["issuer": "Acme Software", "year": 0, "month": 0]
    }
    #expect(calls2.n >= 2)
}

@Test func aPaperInAKnownSeriesNeedsNoModel() async {
    let page = "Orbit Learning Education Private Limited. Payslip for the month of November 2018. Employee Name: Arjun Rao. Net pay 71,200"
    let calls = Calls()
    let n = await NameTemplate.named(kind: "payslip", text: page, ownerPeople: ["Arjun Rao"], known: ["Orbit Learning"]) { _, _, _ in calls.n += 1; return [:] }
    #expect(n?.name == "Orbit Learning Payslip Nov 2018" && n?.modelCalls == 0 && calls.n == 0)
    // Each condition missing sends it to the model: someone else's payslip, an unknown issuer, two months, kind only in the file name.
    for (text, ppl, known, confirmed) in [
        ("Orbit Learning Education. Payslip for the month of November 2018. Employee Name: Ramesh Singh Rao", ["Arjun Rao"], ["Orbit Learning"], true),
        (page, ["Arjun Rao"], ["Acme"], true),
        (page + " Arrears for the month of October 2018", ["Arjun Rao"], ["Orbit Learning"], true),
        (page, ["Arjun Rao"], ["Orbit Learning"], false),
    ] {
        let c = Calls()
        _ = await NameTemplate.named(kind: "payslip", text: text, confirmed: confirmed, ownerPeople: ppl, known: known) { _, _, _ in c.n += 1; return ["is_match": true] }
        #expect(c.n >= 1)
    }
    #expect(NameTemplate.periodDate("Pay period: 11/2018")! == ("Nov", "2018"))
    #expect(NameTemplate.periodDate("Joined on 12 March 2021") == nil)
}

@Test func issuersTheLibraryKnowsFillInWhenTheModelMissesThem() async {
    let page = "CANARA BANK LTD. Statement of account. Statement period 01/02/2019 to 28/02/2019. IFT Orbit Learning Education salary credit"
    let n = await NameTemplate.named(kind: "bank statement", text: page, known: ["Canara Bank"]) { _, _, _ in ["issuer": "IFT Orbit Learning", "year": 2019, "month": 2] }
    #expect(n?.name.hasPrefix("Canara Bank Statement") == true)
    // A name the library shows that is not a bank is never a statement's issuer, unless you taught it.
    let neo = "Saturn. Account statement. Statement period 01/02/2019 to 28/02/2019"
    let a = await NameTemplate.named(kind: "bank statement", text: neo, known: ["Saturn"]) { _, _, _ in ["issuer": "Saturn", "year": 2019, "month": 2] }
    #expect(a == nil)
    let b = await NameTemplate.named(kind: "bank statement", text: neo, trusted: ["Saturn"]) { _, _, _ in ["issuer": "Saturn", "year": 2019, "month": 2] }
    #expect(b?.name.hasPrefix("Saturn Statement") == true)
    // Two known issuers on one letterhead: neither is guessed.
    #expect(NameTemplate.knownIssuer(["Canara Bank", "Axis Bank"], in: "Canara Bank and Axis Bank", owners: []) == nil)
}

// MARK: Learning from your renames

@Test func yourRenameBecomesAPattern() {
    let v: [NameTemplate.Slot: String] = [.issuer: "Orbit Learning", .month: "Nov", .year: "2018"]
    let style = NameTemplate.learnStyle(kind: "payslip", values: v, flags: [], userName: "Payslip 2018-11 Orbit Learning")
    #expect(style == "Payslip {year}-{mm} {issuer}")
    #expect(NameTemplate.assemble(kind: "payslip", values: [.issuer: "Orbit Learning", .month: "Mar", .year: "2024"], style: style) == "Payslip 2024-03 Orbit Learning")
    #expect(NameTemplate.learnStyle(kind: "payslip", values: v, flags: [], userName: "Salary November 2018") == "Salary {monthLong} {year}")
    // A word for a part a paper lacks is dropped, not left as a gap.
    #expect(NameTemplate.render("{issuer} Bill {month} {year} {holder}", values: [.issuer: "BESCOM", .month: "Mar", .year: "2026"], flags: []) == "BESCOM Bill Mar 2026")
    // Nothing shared, or a year of your own, teaches no pattern.
    #expect(NameTemplate.learnStyle(kind: "payslip", values: v, flags: [], userName: "My first salary") == nil)
    #expect(NameTemplate.learnStyle(kind: "payslip", values: v, flags: [], userName: "Orbit Learning Payslip 2021") == nil)
    // What a name was built from survives the database.
    let named = NameTemplate.Named(kind: "payslip", name: "x", values: v, flags: ["Revised"], modelCalls: 1)
    let back = NameTemplate.Named.from(json: named.json)
    #expect(back?.kind == "payslip" && back?.values == v && back?.flags == ["Revised"])
}

@Test func aRenameTeachesTheIssuer() {
    let page = "CANARA BANK. Savings account statement. Statement period Feb 2019"
    #expect(NameTemplate.issuerFromRename("Canara Statement Feb 2019", page: page) == "Canara")
    #expect(NameTemplate.issuerFromRename("Axis Bank Statement Feb 2019", page: "Axis Bank statement") == "Axis Bank")
    #expect(NameTemplate.issuerFromRename("My Statement", page: page) == nil)
}

@Test func formFieldsAreNotIssuers() {
    let top = "Name ARJUN RAO. Orbit Learning Educaton Pvt. Ltd. PaySlip for the month of January 2019. PF No. ESI NO UAN NO."
    #expect(NameTemplate.isFieldLabel("ESI", in: top) && NameTemplate.isFieldLabel("UAN", in: top) && !NameTemplate.isFieldLabel("Orbit Learning", in: top))
    #expect(NameTemplate.knownIssuer(["Orbit Learning", "ESI", "UAN"], in: top, owners: []) == "Orbit Learning")
}

@Test func aKnownIssuerIsSpeltAsThisPageSpellsIt() {
    #expect(NameTemplate.knownIssuer(["Orbit Learning"], in: "Orbit Learning Educaton Pvt. Ltd. PaySlip", owners: []) == "Orbit Learning")
    #expect(NameTemplate.knownIssuer(["Canara Bank"], in: "CANARA BANK statement", owners: []) == "Canara Bank")
}
