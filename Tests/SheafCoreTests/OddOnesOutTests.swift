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
    #expect(DocKind.guess(name: "COVID Dose 1.pdf", text: far + "aadhaar") == "identity")
    #expect(DocKind.sure(name: "COVID Dose 1.pdf", text: far + "aadhaar") == nil)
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
