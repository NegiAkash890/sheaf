import Testing
import Foundation
@testable import SheafCore

@Test func sourceNamesFromStamp() {
    #expect(SourceTag.name(fromURLs: ["https://mail.google.com/mail/u/0?ui=2", "https://mail.google.com/"]) == "Gmail")
    #expect(SourceTag.name(fromURLs: ["https://files.slack.com/files-pri/T1/x.pdf"]) == "Slack")
    #expect(SourceTag.name(fromURLs: ["https://www.irctc.co.in/ticket.pdf"]) == "irctc.co.in")
    #expect(SourceTag.name(fromURLs: ["message:%3Cabc@x%3E"]) == "Mail")
    #expect(SourceTag.name(fromURLs: ["data:text/plain,hi"]) == nil)
}

@Test func searchUnderstandsSource() {
    let f = QueryFilters.parse("pdfs from gmail last week")
    #expect(f.filters.contains { $0.label == "From Gmail" })
    #expect(f.filters.contains { $0.label == "PDFs" })
    #expect(QueryFilters.parse("invoice downloaded from slack").filters.contains { $0.label == "From Slack" })
}

@Test func sourceIsKeptAndFiltered() throws {
    let s = try Store(path: ":memory:")
    let root = try s.addRoot(path: "/virtual")
    _ = try s.upsertScanned(rootID: root, path: "/virtual/a.pdf", name: "a.pdf", ext: "pdf", size: 1, mtime: 1, ctime: 1, uti: nil)
    _ = try s.upsertScanned(rootID: root, path: "/virtual/b.pdf", name: "b.pdf", ext: "pdf", size: 1, mtime: 1, ctime: 1, uti: nil)
    s.setSource(path: "/virtual/a.pdf", source: "Gmail")
    let ids = s.fileIDs(passing: QueryFilters.parse("from gmail"))
    #expect(ids.count == 1)
    #expect(try s.files().first { $0.name == "a.pdf" }?.source == "Gmail")
}
