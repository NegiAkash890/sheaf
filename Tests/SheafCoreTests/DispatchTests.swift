import Foundation
import Testing
@testable import SheafCore

/// "Visa application" becomes a folder with copies of the papers it needs.
@Suite struct DispatchTests {
    private func titles(_ s: String, _ c: [(id: Int64, label: String)] = []) -> [String] { DispatchRequest.read(s, collections: c).needs.map(\.title) }

    @Test func aListIsTakenAsItIsWritten() {
        let r = DispatchRequest.read("passport, Form 16, last 3 payslips and rent agreement")
        #expect(r.needs.map(\.title) == ["Passport", "Form 16", "Payslip", "Rent Agreement"])
        #expect(r.needs[2].most == 3)
        #expect(!r.isUsual)
        #expect(r.name == "Passport and 3 More")
        #expect(DispatchRequest.read("latest payslip").needs[0].most == 1)
        #expect(DispatchRequest.read("six months bank statements").needs[0].most == 6)
        #expect(titles("Flat hunt: PAN card and photo") == ["PAN Card", "Passport Photo"])
        #expect(DispatchRequest.read("Flat hunt: PAN card and photo").name == "Flat Hunt")
    }

    @Test func anOccasionBringsItsUsualPapers() {
        let visa = DispatchRequest.read("papers for my visa application")
        #expect(visa.isUsual && visa.name == "Visa Application")
        #expect(visa.needs.map(\.title).contains("Passport") && visa.needs.map(\.title).contains("Bank Statement"))
        #expect(DispatchRequest.read("passport renewal").name == "Passport Application")
        #expect(DispatchRequest.read("home loan").name == "Loan Application")
        // Something added to it goes in too, and a number that was asked for wins over the usual one.
        let more = DispatchRequest.read("visa application, 6 payslips, Statement of Purpose")
        #expect(more.needs.first { $0.title == "Payslip" }?.most == 6)
        #expect(more.needs.contains { $0.title == "Statement of Purpose" })
        for o in DispatchRequest.occasions { #expect(DispatchRequest.read(o).name == o, "\(o)") }
    }

    @Test func otherWordsAreLookedFor() {
        #expect(titles("terms and conditions") == ["Terms Conditions"])
        let shelf: [(id: Int64, label: String)] = [(7, "Goa Trip"), (8, "Pottery")]
        #expect(DispatchRequest.read("everything from the goa trip", collections: shelf).needs.first?.collection == 7)
        #expect(DispatchRequest.read("pottery", collections: shelf).needs.first?.collection == 8)
        #expect(DispatchRequest.read("  ").needs.isEmpty)
        #expect(DispatchRequest.read("10th marksheet").needs.first?.title == "10th Marksheet")
        #expect(DispatchRequest.read("Form 16 2025").needs.first?.hints == ["2025"])
        #expect(titles("proof of address, letter of recommendation") == ["Address Proof", "Recommendation Letter"])
    }

    private func library() throws -> Store {
        let s = makeStore(), root = try s.addRoot(path: "/virtual")
        func add(_ name: String, _ text: String, _ at: Double) throws {
            _ = try s.upsertScanned(rootID: root, path: "/virtual/\(name)", name: name, ext: (name as NSString).pathExtension, size: Int64(at), mtime: at, ctime: at, uti: nil)
            let id = try s.files().first { $0.name == name }!.id
            try s.saveIndexed(fileID: id, analysis: .init(summary: "", docType: "", topics: [], suggestedName: nil, entities: []),
                              extractMethod: "text", chunks: [(text, unit([0: 1]))], fileVector: unit([0: 1]))
        }
        try add("scan 1.pdf", "Republic of India Passport. Name Riya Kapoor. Date of expiry 14 Mar 2031.", 10)
        try add("pan_card.pdf", "Income Tax Department. Permanent Account Number Card. Riya Kapoor", 20)
        for (i, m) in ["Jan", "Feb", "Mar", "Apr", "May"].enumerated() {
            try add("payslip \(m) 2026.pdf", "Orbit Learning. Payslip for \(m) 2026. Employee Riya Kapoor. Basic pay, allowances, deductions, net pay for the month of \(m).", Double(100 + i))
        }
        try add("payslip May 2026 (1).pdf", "Orbit Learning. Payslip for May 2026. Employee Riya Kapoor. Basic pay, allowances, deductions, net pay for the month of May.", 90)
        try add("Form 16 2025.pdf", "Form 16. Certificate of tax deducted at source. Assessment year 2025-26.", 50)
        try add("Form 16 2024.pdf", "Form 16. Certificate of tax deducted at source. Assessment year 2024-25.", 60)
        try add("soup.txt", "Tomato soup recipe with basil.", 70)
        return s
    }

    @Test func theRightPapersAreFound() async throws {
        let s = try library(), finder = DispatchFinder(store: s, ai: OllamaClient())
        func picked(_ q: String) async -> [[String]] {
            await finder.find(DispatchRequest.read(q)).map { f in f.files.filter { f.picked.contains($0.id) }.map(\.name) }
        }
        #expect(await picked("passport, PAN card") == [["scan 1.pdf"], ["pan_card.pdf"]])
        // The newest three, and the one that was saved twice only once.
        #expect(await picked("last 3 payslips") == [["payslip May 2026.pdf", "payslip Apr 2026.pdf", "payslip Mar 2026.pdf"]])
        // The year that was asked for, though there is one for a later year.
        #expect(await picked("Form 16 2024") == [["Form 16 2024.pdf"]])
        #expect(await picked("Form 16") == [["Form 16 2025.pdf"]])
        // Nothing stands in for a paper that is not there.
        let none = await finder.find(DispatchRequest.read("travel insurance"))
        #expect(none.count == 1 && none[0].files.isEmpty)
    }

    /// A month in the paper counts, not the day it was saved. Two halves of one paper go together, and an old copy or a screenshot does not.
    @Test func theBestCopyGoesIn() async throws {
        let s = makeStore(), root = try s.addRoot(path: "/virtual")
        func add(_ name: String, _ text: String, _ at: Double) throws {
            _ = try s.upsertScanned(rootID: root, path: "/virtual/\(name)", name: name, ext: (name as NSString).pathExtension, size: Int64(at), mtime: at, ctime: at, uti: nil)
            let id = try s.files().first { $0.name == name }!.id
            try s.saveIndexed(fileID: id, analysis: .init(summary: "", docType: "", topics: [], suggestedName: nil, entities: []), extractMethod: "text", chunks: [(text, unit([0: 1]))], fileVector: unit([0: 1]))
        }
        try add("payslip MAR-2024.pdf", "Payslip. Orchard Works. Net pay.", 10)
        try add("payslip 2022 MAY.pdf", "Payslip. Orchard Works. Net pay for the month.", 90)
        try add("payslip.pdf", "Payslip for 01/02/2024 to 29/02/2024. Orchard Works. Net pay.", 50)
        try add("APR-2024.pdf", "Orchard Works Private Limited, Lakeview Road. " + String(repeating: "Hours worked in the glass house. ", count: 14) + "Net pay: 100", 12)
        try add("payslip JAN-2024.pdf", "Orchard Works Private Limited, Lakeview Road. Payslip for January. Net pay.", 11)
        try add("college offer letter.pdf", "Offer letter. Your admission to the programme is confirmed. Tuition fee is due in June 2026.", 80)
        try add("offer letter.pdf", "Offer letter. Orchard Works is pleased to offer you a position. 4 May 2021.", 9)
        try add("PART_A_77.pdf", "FORM NO. 16. Part A. Certificate under section 203. Tax deducted at source. Assessment year 2025-26", 20)
        try add("PART_B_77.pdf", "FORM NO. 16. Part B (Annexure). Details of salary paid and tax deducted at source. Assessment year 2025-26", 21)
        try add("pan card.pdf", "Income Tax Department. Permanent Account Number Card. Riya Kapoor", 5)
        try add("Screenshot of pan card.pdf", "Income Tax Department. Permanent Account Number Card. Riya Kapoor, on a screen", 95)
        try add("answers.csv", "People who cancelled, and what they asked. Kept in check.", 96)
        let finder = DispatchFinder(store: s, ai: OllamaClient())
        func picked(_ q: String) async -> [String] { await finder.find(DispatchRequest.read(q)).flatMap { f in f.files.filter { f.picked.contains($0.id) }.map(\.name) } }
        #expect(await picked("last 2 payslips") == ["APR-2024.pdf", "payslip MAR-2024.pdf"])
        #expect(await picked("offer letter") == ["offer letter.pdf"])
        #expect(await Set(picked("form 16")) == ["PART_A_77.pdf", "PART_B_77.pdf"])
        #expect(await picked("pan card") == ["pan card.pdf"])
        #expect(await finder.find(DispatchRequest.read("cancelled cheque"))[0].files.isEmpty)
    }

    @Test func theMonthOfAPaperIsRead() {
        let now = Date(timeIntervalSince1970: 1_798_700_000) // the end of 2026
        func m(_ y: Int, _ k: Int) -> Int { y * 12 + k }
        #expect(PaperMonth.of("MAR-2024", now: now) == m(2024, 3))
        #expect(PaperMonth.of("2022 MAY _ Intern", now: now) == m(2022, 5))
        #expect(PaperMonth.of("statement April to June 2026", now: now) == m(2026, 6))
        #expect(PaperMonth.of("01/01/2025 to 31/03/2025", now: now) == m(2025, 1))
        #expect(PaperMonth.of("ITR 2025", now: now) == m(2025, 1))
        #expect(PaperMonth.of("Salary_Slip_DEC-2023", now: now) == m(2023, 12))
        #expect(PaperMonth.of("valid to 01/01/2049, signed 5 May 2020", now: now) == m(2020, 5))
        #expect(PaperMonth.of("scan 0007", now: now) == nil)
    }

    @Test func theFolderHoldsCopiesAndTheFilesStay() throws {
        let dir = tempDir(), out = dir.appendingPathComponent("Out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for n in ["a.pdf", "b.pdf", "c.txt"] { write("content of \(n)", dir.appendingPathComponent(n)) }
        let items = [DispatchFolder.Item(path: dir.path + "/a.pdf", name: "Payslip"), .init(path: dir.path + "/b.pdf", name: "Payslip"), .init(path: dir.path + "/c.txt")]
        var told = ""
        let made = try DispatchFolder.make(items, name: "Visa: Application", in: out) { told = $0 }
        #expect(try FileManager.default.contentsOfDirectory(atPath: made.path).sorted() == ["Payslip 1.pdf", "Payslip 2.pdf", "c.txt"])
        #expect(made.lastPathComponent == "Visa Application" && told == made.standardizedFileURL.path)
        #expect(try String(contentsOf: made.appendingPathComponent("Payslip 1.pdf"), encoding: .utf8) == "content of a.pdf")
        for n in ["a.pdf", "b.pdf", "c.txt"] { #expect(FileManager.default.fileExists(atPath: dir.path + "/" + n)) }
        // A second one does not touch the first.
        #expect(try DispatchFolder.make(items, name: "Visa Application", in: out).lastPathComponent == "Visa Application 2")
        // A file that has gone: no half-filled folder is left behind.
        #expect(throws: AIError.self) { try DispatchFolder.make(items + [.init(path: dir.path + "/gone.pdf")], name: "Third", in: out) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path).sorted() == ["Visa Application", "Visa Application 2"])
    }

    /// Copies in a folder Sheaf looks after would turn up as new files in every collection.
    @Test func theCopiesAreNotReadAgain() throws {
        let sb = try Sandbox(["a.txt", "b.txt"])
        _ = try DispatchFolder.make([.init(path: sb.dir.path + "/a.txt")], name: "Sent", in: sb.dir) { sb.store.leftOutFolders.append($0) }
        _ = try Scanner(store: sb.store).scan(root: sb.root)
        #expect(try sb.store.files().filter { !$0.missing }.count == 2)
    }

    @Test func twoCopiesNeverShareAName() {
        let n = DispatchFolder.names([.init(path: "/x/scan.pdf"), .init(path: "/y/Scan.pdf"), .init(path: "/z/one.jpg", name: "Scan")])
        #expect(n == ["scan.pdf", "Scan 2.pdf", "Scan.jpg"])
    }
}
