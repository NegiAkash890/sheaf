import Foundation
import Testing
import CoreText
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

    let code = try await engine.search("where is ZX-9917")
    #expect(code.first?.file.name == "contract.pdf")
    #expect(code.first?.page == 3)

    #expect(try await engine.search("pets in the lease").first?.file.name == "lease.txt")
    #expect(try await engine.search("\"second shipment\"").first?.file.name == "scan_0043.txt")
    #expect(try await engine.search("scan_0042").first?.file.name == "scan_0042.txt")

    // Saved text is reused, and a removed file's text leaves search with it.
    let f = try store.files().first { $0.name == "lease.txt" }!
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
