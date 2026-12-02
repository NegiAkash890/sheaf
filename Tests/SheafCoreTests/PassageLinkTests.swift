import Testing
import Foundation
@testable import SheafCore

@Test func passageAmountsNormaliseAcrossWritings() {
        let keys = ["Monthly rent: ₹42,000", "Amount received Rs. 42000.00", "Paid INR 42,000 today", "42,000 rupees"]
            .map { PassageLinker.amounts(in: $0).first?.key }
        #expect(Set(keys.compactMap { $0 }) == ["INR:42000"])
        #expect(PassageLinker.amounts(in: "Total $1,250.50").first?.key == "USD:1250.50")
        #expect(PassageLinker.amounts(in: "Room 42000 on floor 3").isEmpty)
        #expect(PassageLinker.amounts(in: "Tip $5").isEmpty)
    }

@Test func passageDatesLinkByMonthAndKnowTheDay() {
        let a = PassageLinker.dates(in: "For the month of March 2023").first
        let b = PassageLinker.dates(in: "Paid on 4 March 2023").first
        let c = PassageLinker.dates(in: "Debit on 2023-03-04").first
        let d = PassageLinker.dates(in: "Due March 4, 2023").first
        #expect(a?.key == "2023-03"); #expect(b?.key == "2023-03")
        #expect(b?.exactKey == "2023-03-04"); #expect(c?.exactKey == "2023-03-04"); #expect(d?.exactKey == "2023-03-04")
        #expect(a?.exactKey != b?.exactKey)
        #expect(PassageLinker.dates(in: "04/03/2023").isEmpty)
    }

@Test func passageNamesMatchWholeWords() {
        #expect(PassageLinker.find(name: "Priya Nair", in: "Hi priya nair, welcome") != nil)
        #expect(PassageLinker.find(name: "Ann", in: "Annual report") == nil)
    }

@Test func passageLinksJoinTheRightLines() {
        let lease = PassageLinker.Input(id: 1, pages: [(1, "LEASE\nTenant: Priya Nair\nMonthly rent: ₹42,000")], names: ["Priya Nair"])
        let receipt = PassageLinker.Input(id: 2, pages: [(1, "RECEIPT\nAmount received: Rs. 42,000\nFor March 2023")], names: [])
        let email = PassageLinker.Input(id: 3, pages: [(0, "Hi Priya Nair,\nWelcome home.")], names: ["Priya Nair"])
        let links = PassageLinker.links([lease, receipt, email])
        let amount = links.first { $0.kind == .amount }
        #expect(amount?.a.line == "Monthly rent: ₹42,000")
        #expect(amount?.b.line == "Amount received: Rs. 42,000")
        #expect(amount?.exact == true)
        let name = links.first { $0.kind == .name }
        #expect(Set([name?.a.fileID, name?.b.fileID]) == [1, 3])
        #expect(links.first { $0.kind == .date } == nil)
    }

@Test func passageCommonValuesAreLeftOut() {
        let files = (1...8).map { PassageLinker.Input(id: Int64($0), pages: [(0, "Invoice for ₹1,000")], names: []) }
        #expect(PassageLinker.links(files).isEmpty)
    }

@Test func passageSimilarPassagesOnlyWhereNothingExactJoins() {
        let a = PassageLinker.Input(id: 1, pages: [(0, "Paid ₹5,000 deposit")], names: [])
        let b = PassageLinker.Input(id: 2, pages: [(0, "Deposit of ₹5,000 received")], names: [])
        let sim = PassageLinker.SimilarPair(a: (1, "The deposit covers damage to the flat."), b: (2, "Any damage is taken from the deposit."), page: (0, 0))
        #expect(PassageLinker.links([a, b], similar: [sim]).first { $0.kind == .topic } == nil)
        let c = PassageLinker.Input(id: 3, pages: [(0, "Nothing shared here")], names: [])
        let sim2 = PassageLinker.SimilarPair(a: (1, "The deposit covers damage to the flat."), b: (3, "Any damage is taken from the deposit."), page: (0, 0))
        let topic = PassageLinker.links([a, c], similar: [sim2]).first { $0.kind == .topic }
        #expect(topic?.label == "deposit")
        #expect(topic?.exact == false)
    }

@Test func passageShortSurnamesAloneDoNotLink() {
    let a = PassageLinker.Input(id: 1, pages: [(0, "Signed: Suresh Rao")], names: ["Rao", "Suresh Rao"])
    let b = PassageLinker.Input(id: 2, pages: [(0, "Landlord Mr Rao")], names: ["Rao"])
    #expect(PassageLinker.links([a, b]).isEmpty)
}
