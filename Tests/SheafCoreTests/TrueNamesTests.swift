import Foundation
import Testing
@testable import SheafCore

@Test func aYearNobodyWroteIsTakenOut() {
    func t(_ name: String, _ page: String, _ file: String = "scan.pdf") -> String { NameGrounding.withoutInventedYears(name, page: page, fileName: file) }
    #expect(t("Pottery Budget 2024", "Pottery budget. Clay 300, glaze 120.") == "Pottery Budget")
    #expect(t("Pottery Budget (2024)", "Pottery budget.") == "Pottery Budget")
    #expect(t("Rent Receipt for June 2023", "Rent received from Riya Kapoor") == "Rent Receipt")
    #expect(t("2022 Orchard Harvest Notes", "Orchard harvest") == "Orchard Harvest Notes")
    // On the page, in the file's name, or written short: it stays.
    #expect(t("Pottery Budget 2024", "Budget for 2024") == "Pottery Budget 2024")
    #expect(t("Pottery Budget 2024", "Budget", "budget_2024.xlsx") == "Pottery Budget 2024")
    #expect(t("Lease 2024", "Signed on 14/03/24 by Suresh Rao") == "Lease 2024")
    #expect(t("Tax Return 2024-25", "Assessment year 2024-25") == "Tax Return 2024-25")
    #expect(t("Tax Return 2021-22", "Assessment year 2024-25") == "Tax Return")
    #expect(t("Kitebase V2 Features", "Kitebase v2") == "Kitebase V2 Features")
}

/// A name that is cleared at the next start was asked for again at every start, and the collection stood there without one.
@Test func aCollectionKeepsTheNameItGets() async throws {
    let s = makeStore(), root = try s.addRoot(path: "/virtual")
    for (i, n) in ["clip one.mp4", "bundle.tar", "notes.bundle"].enumerated() {
        _ = try s.upsertScanned(rootID: root, path: "/virtual/\(n)", name: n, ext: (n as NSString).pathExtension, size: 10, mtime: Double(i), ctime: Double(i), uti: nil)
    }
    let engine = ClusterEngine(store: s, ai: OllamaClient())
    #expect(engine.stays("Garden Plans") && engine.stays("Related Files"))
    #expect(!engine.stays("") && !engine.stays("play.py"))
}
