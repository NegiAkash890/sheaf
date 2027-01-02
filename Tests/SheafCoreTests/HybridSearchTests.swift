import Foundation
import Testing
#if canImport(CoreText)
import CoreText
#endif
@testable import SheafCore

@Test func queryPartsFindIdentifiersAndPhrases() {
    let p = QueryParts.parse("invoice INV-2043 from \"Blue Dart\" error 0x80070005 in 2024")
    #expect(p.phrases == ["Blue Dart"])
    #expect(p.identifiers == ["INV-2043", "0x80070005"])
    #expect(p.words.contains("invoice"))
    #expect(!p.identifiers.contains("2024"))
    #expect(QueryParts.isIdentifier("parse_query") && QueryParts.isIdentifier("useEffect") && QueryParts.isIdentifier("104238"))
    #expect(QueryParts.isIdentifier("28,500") && QueryParts.parse("paid ₹28,500 rent").identifiers == ["28,500"])
    #expect(QueryParts.parse("notes from Dev Malhotra").names == ["Dev Malhotra"])
    #expect(QueryParts.parse("Dev Malhotra").names == ["Dev Malhotra"])
    #expect(QueryParts.parse("photos from the Japan trip").names.isEmpty)
    #expect(!QueryParts.isIdentifier("lease") && !QueryParts.isIdentifier("2024") && !QueryParts.isIdentifier("Delhi"))
}

/// A PDF with a real text layer, one string per page.
#if canImport(CoreText)
func makePDF(_ pages: [String], _ url: URL) {
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    let ctx = CGContext(url as CFURL, mediaBox: &box, nil)!
    let font = CTFontCreateWithName("Helvetica" as CFString, 11, nil)
    for t in pages {
        ctx.beginPDFPage(nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: t, attributes: [kCTFontAttributeName as NSAttributedString.Key: font]))
        ctx.textPosition = CGPoint(x: 30, y: 700)
        CTLineDraw(line, ctx)
        ctx.endPDFPage()
    }
    ctx.closePDF()
}
#else
func makePDF(_ pages: [String], _ url: URL) {
    // The smallest PDF there is: a list, its pages, and a line of Helvetica on each.
    let kids = pages.indices.map { "\(4 + $0 * 2) 0 R" }.joined(separator: " ")
    var parts = ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [\(kids)] /Count \(pages.count) >>", "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
    for (i, t) in pages.enumerated() {
        let safe = t.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "(", with: "\\(").replacingOccurrences(of: ")", with: "\\)")
        let line = "BT /F1 11 Tf 30 700 Td (\(safe)) Tj ET"
        parts.append("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 3 0 R >> >> /Contents \(5 + i * 2) 0 R >>")
        parts.append("<< /Length \(line.utf8.count) >>\nstream\n\(line)\nendstream")
    }
    var out = "%PDF-1.4\n", places: [Int] = []
    for (i, x) in parts.enumerated() { places.append(out.utf8.count); out += "\(i + 1) 0 obj\n\(x)\nendobj\n" }
    let table = out.utf8.count
    out += "xref\n0 \(parts.count + 1)\n0000000000 65535 f \n" + places.map { String(format: "%010d 00000 n \n", $0) }.joined()
    out += "trailer\n<< /Size \(parts.count + 1) /Root 1 0 R >>\nstartxref\n\(table)\n%%EOF\n"
    try! Data(out.utf8).write(to: url)
}
#endif

@Test func wordsFindFilesBeforeTheModelAndOpenAtThePage() async throws {
    let dir = tempDir()
    write("Lease agreement for the flat in Saket. Pets are allowed with a deposit of two months rent.", dir.appendingPathComponent("lease.txt"))
    write("Invoice INV-2043 from Blue Dart for courier charges, paid by UPI.", dir.appendingPathComponent("scan_0042.txt"))
    write("Invoice INV-2044 from Blue Dart, the second shipment of books.", dir.appendingPathComponent("scan_0043.txt"))
    write("Grocery list for the week: milk, eggs, bread and coffee.", dir.appendingPathComponent("notes.txt"))
    let filler = "This page covers the general terms and conditions of the agreement."
    makePDF([filler, filler, "Section 9: the tenant must not sublet. Reference code ZX-9917 applies.", filler],
            dir.appendingPathComponent("contract.pdf"))
    let store = makeStore()
    let root = try store.root(try store.addRoot(path: dir.path))!
    _ = try Scanner(store: store).scan(root: root)

    // Read ahead with no model available at all.
    let ai = OllamaClient(embedModel: "sheaf-no-such-model-test")
    #expect(await Indexer(store: store, ai: ai).readAhead() == 5)
    #expect(try store.unreadFiles().isEmpty)
    let engine = SemanticSearch(store: store, ai: ai)

    let inv = try await engine.search("INV-2043")
    #expect(inv.first?.file.name == "scan_0042.txt")
    #expect(inv.first?.exact == true && inv.first?.wordsOnly == true)
    #expect(!inv.contains { $0.file.name == "scan_0043.txt" && $0.exact })

    guard TextExtractor.readsPDF else { return }
    let code = try await engine.search("where is ZX-9917")
    #expect(code.first?.file.name == "contract.pdf")
    #expect(code.first?.page == 3)

    #expect(try await engine.search("pets in the lease").first?.file.name == "lease.txt")
    #expect(try await engine.search("\"second shipment\"").first?.file.name == "scan_0043.txt")
    #expect(try await engine.search("scan_0042").first?.file.name == "scan_0042.txt")

    // Saved text is reused, and a removed file's text leaves search with it.
    let f = try #require(store.files().first { $0.name == "lease.txt" })
    #expect(store.readText(fileID: f.id, mtime: f.mtime)?.text.contains("Pets") == true)
    try store.db.run("DELETE FROM files WHERE id=?", [.int(f.id)])
    #expect(store.fileIDs(textContaining: "pets").isEmpty)
}

@Test func filtersAreFoundAndContentWordsAreLeftAlone() {
    let f = QueryFilters.parse("pdfs from last week about rent")
    #expect(f.filters.map(\.label) == ["PDFs", "Last week"])
    #expect(f.rest == "rent")
    #expect(QueryFilters.parse("pkg files").filters.map(\.label) == ["Installers"])
    #expect(QueryFilters.parse("pkg files").rest.isEmpty)
    #expect(QueryFilters.parse("videos larger than 1 GB").filters.map(\.label) == ["Videos", "Over 1 GB"])
    #expect(QueryFilters.parse("not images in downloads").filters.map(\.label) == ["Not images", "In Downloads"])
    // Words that only look like filters stay content.
    #expect(QueryFilters.parse("old resume").isEmpty)
    #expect(QueryFilters.parse("zip code for the flat").isEmpty)
    #expect(QueryFilters.parse("balance sheet").isEmpty)
    #expect(QueryFilters.parse("error code E_SYNC_409").isEmpty)
    #expect(QueryFilters.parse("big house plans").isEmpty)
}

@Test func plainSentencesNeedNoSignInFront() {
    func p(_ q: String) -> [String] { let f = QueryFilters.parse(q); return f.filters.map(\.label) + [f.rest] }
    #expect(p("I want to search for screenshot from this week") == ["Screenshots", "This week", ""])
    #expect(p("rent agreement from the last month") == ["Past month", "rent agreement"])
    #expect(p("show me all pdfs from the last 3 days") == ["PDFs", "Past 3 days", ""])
    #expect(p("images") == ["Images", ""])
    #expect(p("zip") == ["Archives", ""])
    #expect(QueryFilters.plain("where is my rent agreement") == "rent agreement")
    // Not a request: left alone.
    for q in ["search engine notes", "showroom invoice", "open source licence", "lookbook"] { #expect(QueryFilters.plain(q) == q) }
}

@Test func lastMonthIsTheMonthBeforeThisOne() {
    let cal = Calendar.current
    let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 10))!
    func range(_ q: String) -> [Double?] {
        for f in QueryFilters.parse(q, now: now).filters { if case .modified(let a, let b) = f.kind { return [a, b] } }
        return []
    }
    func at(_ y: Int, _ m: Int, _ d: Int) -> Double { cal.date(from: DateComponents(year: y, month: m, day: d))!.timeIntervalSince1970 }
    #expect(range("bills from last month") == [at(2026, 11, 1), at(2026, 12, 1)])
    #expect(range("photos from november") == [at(2026, 11, 1), at(2026, 12, 1)])
    #expect(range("photos from november 2024") == [at(2024, 11, 1), at(2024, 12, 1)])
    #expect(range("bills from the last month") == [now.timeIntervalSince1970 - 30 * 86_400, nil])
}

@Test func aFileThatArrivedThisWeekCountsAsThisWeeks() throws {
    let s = try Store(path: ":memory:")
    let root = try s.addRoot(path: "/virtual")
    let now = Date().timeIntervalSince1970
    // Written in 2023, downloaded an hour ago.
    _ = try s.upsertScanned(rootID: root, path: "/virtual/a.pdf", name: "a.pdf", ext: "pdf", size: 1, mtime: 1_680_000_000, ctime: now - 3600, uti: nil)
    _ = try s.upsertScanned(rootID: root, path: "/virtual/b.pdf", name: "b.pdf", ext: "pdf", size: 1, mtime: 1_680_000_000, ctime: 1_680_000_000, uti: nil)
    #expect(s.fileIDs(passing: QueryFilters.parse("pdfs from this week")).count == 1)
}

@Test func filterOnlySearchListsFilesWithoutAnyModel() async throws {
    let dir = tempDir()
    for n in ["Zoom.pkg", "Docker.dmg", "notes.txt", "photo.jpg"] { write("x", dir.appendingPathComponent(n)) }
    let store = makeStore()
    let root = try store.root(try store.addRoot(path: dir.path))!
    _ = try Scanner(store: store).scan(root: root)
    let engine = SemanticSearch(store: store, ai: OllamaClient(embedModel: "sheaf-no-such-model-test"))
    #expect(Set(try await engine.search("pkg files").map(\.file.name)) == ["Zoom.pkg", "Docker.dmg"])
    #expect(Set(try await engine.search("installers").map(\.file.name)) == ["Zoom.pkg", "Docker.dmg"])
}

@Test func everydayNounsTaggedAsVerbsAreStillSearchWords() {
    #expect(SemanticSearch.words("meeting").contains("meeting"))
    #expect(SemanticSearch.words("training certificates").contains("training"))
    #expect(!SemanticSearch.words("find the lease").contains("find"))
}
