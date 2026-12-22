import Testing
@testable import SheafCore

@Test func aForm16DoesNotStayAmongTariffPapers() {
    // Ten tariff papers of no known kind, three parts of a Form 16 and its annexure.
    let tariffs = Array(Int64(1)...10), mine: [Int64] = [21, 22, 23, 24]
    let kinds = Dictionary(uniqueKeysWithValues: mine.map { ($0, "form 16") })
    // They leave together, also when they are half of a small collection.
    #expect(ClusterEngine.separateOwnPapers([[1, 2, 3, 4] + mine], kinds: kinds).groups.contains(mine))
    let r = ClusterEngine.separateOwnPapers([tariffs + mine], kinds: kinds)
    #expect(r.groups.count == 2)
    #expect(r.groups.contains(tariffs))
    #expect(r.groups.contains(mine))
    #expect(r.moved == Set(mine) && r.leftOut.isEmpty)
}

@Test func aSingleTaxPaperIsLeftOutOrJoinsItsKind() {
    let work = Array(Int64(1)...8)
    let alone = ClusterEngine.separateOwnPapers([work + [20]], kinds: [20: "form 16"])
    #expect(alone.leftOut == [20] && alone.moved.isEmpty)
    let joined = ClusterEngine.separateOwnPapers([work + [20], [30, 31]], kinds: [20: "form 16", 30: "form 16", 31: "form 16"])
    #expect(joined.groups.contains([20, 30, 31]) && joined.groups.contains(work))
}

@Test func payslipsStayWithTheJobTheyCameFrom() {
    let kinds: [Int64: String] = [1: "offer letter", 2: "experience letter", 3: "payslip"]
    let r = ClusterEngine.separateOwnPapers([[1, 2, 3, 4, 5, 6]], kinds: kinds)
    #expect(r.groups == [[1, 2, 3, 4, 5, 6]] && r.moved.isEmpty && r.leftOut.isEmpty)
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
