import Testing
import Foundation
@testable import SheafCore

private func file(_ id: Int64, _ name: String, _ text: String, page: Int = 0, hash: String? = nil) -> PassageChecks.FileInfo {
    PassageChecks.FileInfo(id: id, name: name, pages: [(page, text)], hash: hash)
}
private let nov2026 = DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 11, day: 25).date!

private let lease = file(1, "agreement_final_FINAL.pdf", """
RENTAL AGREEMENT
Between Mr Suresh Rao (Landlord) and Ms Riya Kapoor (Tenant)
Term: 11 months from 1 March 2026
Monthly rent: Rs. 28,500 payable by the 5th
Security deposit: Rs. 1,50,000 (refundable)
Minor repairs below Rs. 2,000 are paid by the tenant.
A one-time pet deposit of Rs. 10,000 applies.
""", page: 1)
private let receipts = file(2, "rent receipts.csv", """
month,amount_inr,paid_on,mode,landlord
March 2026,28500,2026-03-04,UPI,Suresh Rao
April 2026,28500,2026-04-03,UPI,Suresh Rao
May 2026,28500,2026-05-05,UPI,Suresh Rao
""")
private let scan = file(3, "Scan 14-06-2026.pdf", """
RENT RECEIPT
Received from Riya Kapoor
Rs. 28,500 forJune 2026
Signed: Suresh Rao
""", page: 1)
private let itr = file(4, "itr notes.txt", """
Income tax return, FY 2025-26 (AY 2026-27), old regime
- HRA exemption: rent paid 3,42,000 a year, landlord PAN needed as rent is above 1 lakh
""")

@Test func checkRentAgreesAcrossFiles() {
    let c = PassageChecks.run([lease, receipts, scan], today: nov2026)
    let agree = c.first { $0.id == "agree:rent" }
    #expect(agree?.verdict == .agrees)
    #expect(agree?.title == "Rent is ₹28,500 in all 3 files")
}

@Test func checkMissingMonthsUpToNow() {
    let c = PassageChecks.run([lease, receipts, scan], today: nov2026)
    let gap = c.first { $0.id == "series:rent" }
    #expect(gap?.verdict == .missing)
    #expect(gap?.title == "No rent record for July–November 2026")
    #expect(gap?.evidence.first?.line == "Term: 11 months from 1 March 2026")
}

@Test func checkYearlyFigureAgainstTheYearCovered() {
    let c = PassageChecks.run([lease, receipts, scan, itr], today: nov2026)
    let y = c.first { $0.id.hasPrefix("yearly:rent") }
    #expect(y?.verdict == .differs)
    #expect(y?.detail.contains("covers 1 month of that year, ₹28,500 in all") == true)
}

@Test func checkDepositWithoutProof() {
    let c = PassageChecks.run([lease, receipts], today: nov2026)
    let d = c.filter { $0.id.hasPrefix("deposit:") }
    #expect(d.count == 1, "only the security deposit, not the pet deposit")
    #expect(d.first?.verdict == .missing)
    #expect(d.first?.title == "No record of the ₹1,50,000 deposit being paid")
}

@Test func checkRentThatDiffers() {
    let other = file(5, "receipt july.txt", "RENT RECEIPT\nRs. 27,000 for July 2026")
    let c = PassageChecks.run([lease, receipts, scan, other], today: nov2026)
    let d = c.first { $0.verdict == .differs && $0.id.hasPrefix("differs:rent") }
    #expect(d?.title == "Rent differs: ₹27,000 here, ₹28,500 elsewhere")
}

@Test func checkItemsWithoutAReceipt() {
    let expenses = file(10, "expenses (1).csv", """
    item,paid_by,amount_inr,split
    Flights BLR-GOX return,Riya,9842,Riya
    Casa Azul resort 3 nights,Meghna,21600,Riya+Meghna
    Scooter rental 3 days,Riya,1500,Riya+Meghna
    """)
    let ticket = file(11, "flight_eticket.pdf", "IndiGo - Electronic Ticket Itinerary\nFare summary: base fare and taxes, total Rs. 9,842")
    let hotel = file(12, "IMG_4471.png", "Booking confirmed\nCasa Azul Beach Resort\nTotal paid: Rs. 21,600")
    let c = PassageChecks.run([expenses, ticket, hotel], today: nov2026)
    let i = c.first { $0.id == "items:10" }
    #expect(i?.verdict == .missing)
    #expect(i?.title == "1 of 3 items in expenses (1).csv have no document")
    #expect(i?.detail.contains("Scooter rental 3 days (₹1,500)") == true)
    #expect(i?.links.count == 2)
}

@Test func checkDuplicates() {
    let a = file(20, "flight_eticket.pdf", "IndiGo ticket", hash: "abcdef123456")
    let b = file(21, "flight_eticket (1).pdf", "IndiGo ticket", hash: "abcdef123456")
    let c = PassageChecks.run([a, b], today: nov2026)
    #expect(c.first?.verdict == .duplicate)
    #expect(c.first?.title == "flight_eticket.pdf is saved 2 times")
}

@Test func checkMoneyFormattingAndNoiseFree() {
    #expect(PassageChecks.rupees(342000) == "₹3,42,000")
    #expect(PassageChecks.rupees(9842) == "₹9,842")
    #expect(PassageChecks.money(in: "Honda City service due at 40,000 km").isEmpty)
    let recipes = file(30, "recipe.txt", "Bake at 180 C for 45 minutes")
    #expect(PassageChecks.run([recipes], today: nov2026).isEmpty)
}
