import Testing
import Foundation
@testable import SheafCore

private func ymd(_ d: Date) -> String {
    let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: d); return "\(c.year!)-\(c.month!)-\(c.day!)"
}

@Test func radarReadsDatesInManyForms() {
    #expect(ymd(ExpiryRadar.parse("14/03/2027")!) == "2027-3-14")
    #expect(ymd(ExpiryRadar.parse("03/14/2027")!) == "2027-3-14")
    #expect(ymd(ExpiryRadar.parse("14 March 2027")!) == "2027-3-14")
    #expect(ymd(ExpiryRadar.parse("March 14, 2027")!) == "2027-3-14")
    #expect(ymd(ExpiryRadar.parse("2027-03-14")!) == "2027-3-14")
    #expect(ExpiryRadar.parse("31/02/2027") == nil)
}

@Test func radarFindsKeywordedDates() {
    let t = "Passport No. Z1234567\nDate of expiry: 14/03/2027\nPolicy renewal due on 1 June 2027. Thank you."
    let found = ExpiryRadar.scan(t, fileID: 1)
    #expect(found.count == 2)
    #expect(found.contains { $0.label == "Expires" && ymd($0.date) == "2027-3-14" })
    #expect(found.contains { $0.label == "Renews" && ymd($0.date) == "2027-6-1" })
    #expect(ExpiryRadar.scan("Invoice date 14/03/2027", fileID: 1).isEmpty)
}

@Test func radarHeadlineIsTheSentenceWithTheDate() {
    func line(_ snippet: String) -> String { RadarItem(fileID: 1, label: "Expires", date: Date(), snippet: snippet).headline }
    #expect(line("ith cream and methi. Passport expires 14 Mar 2027.") == "Passport expires 14 Mar 2027")
    #expect(line("hard to notice. Library card expires 10 Nov 2026.") == "Library card expires 10 Nov 2026")
    #expect(line("Koramangala. Insurance policy renewal due 5 Dec 2026. Thank y") == "Insurance policy renewal due 5 Dec 2026")
    #expect(line("valid until 30 Jun 2027") == "Valid until 30 Jun 2027")
    #expect(line("") == "Expires")
}

@Test func radarTitleSaysWhatExpires() {
    func title(_ snippet: String, _ label: String) -> String { RadarItem(fileID: 1, label: label, date: Date(), snippet: snippet).title }
    #expect(title("ith cream and methi. Passport expires 14 Mar 2027.", "Expires") == "Passport expires")
    #expect(title("Koramangala. Insurance policy renewal due 5 Dec 2026. Thank y", "Renews") == "Insurance policy renews")
    #expect(title("Thanks, Riya · Warranty valid until 30 Jun 2027", "Expires") == "Warranty expires")
    #expect(title("Valid until 30 Jun 2027", "Expires") == "Expires")
    #expect(title("Invoice 4417 due date 3 May 2027", "Due") == "Due")
    #expect(title("Your licence is valid till 3 May 2027", "Expires") == "Licence expires")
}

@Test func mentionLineKeepsTheWordsAroundTheName() {
    let pages = ["Rent receipt\nReceived from Riya  Kapoor Rs. 28,500 for June\nSigned"]
    let m = MentionLine.find("riya kapoor", in: pages)
    #expect(m == MentionLine(before: "Received from ", match: "Riya Kapoor", after: " Rs. 28,500 for June"))
    #expect(MentionLine.find("Rao", in: ["Raoul sent it"]) == nil)
    #expect(MentionLine.find("Goa", in: ["", "Goa"]) == MentionLine(before: "", match: "Goa", after: ""))
    #expect(MentionLine.find("", in: pages) == nil)
}

/// Not a real test: with SHEAF_LIVE=1 it prints what the radar finds in the live library.
@Test func liveRadar() throws {
    guard ProcessInfo.processInfo.environment["SHEAF_LIVE"] != nil else { return }
    let s = try Store(path: Store.defaultPath())
    let t0 = Date()
    let items = s.radar()
    print("RADAR \(items.count) dates in \(String(format: "%.2f", Date().timeIntervalSince(t0))) s")
    for i in items.prefix(40) {
        let name = (try? s.file(i.fileID))??.name ?? "?"
        print("RADAR \(i.label) \(ymd(i.date)) | \(name) | \(i.snippet)")
    }
}

/// With SHEAF_LIVE=1 and SHEAF_ASK="question", asks the live library and prints the answer.
@Test func liveAsk() async throws {
    guard ProcessInfo.processInfo.environment["SHEAF_LIVE"] != nil, let q = ProcessInfo.processInfo.environment["SHEAF_ASK"] else { return }
    let s = try Store(path: Store.defaultPath())
    let t0 = Date()
    let a = try await FolderAsker(store: s, ai: OllamaClient()).ask(q)
    print("ASK \(String(format: "%.1f", Date().timeIntervalSince(t0))) s | \(q)")
    print("ASK answer: \(a.text.replacingOccurrences(of: "\n", with: " "))")
    for h in a.sources { print("ASK source: \(h.file.name)") }
}

/// With SHEAF_LIVE=1 prints the names the People screen would list.
@Test func livePeople() throws {
    guard ProcessInfo.processInfo.environment["SHEAF_LIVE"] != nil else { return }
    let s = try Store(path: Store.defaultPath())
    let types = try s.entityTypes(), names = try s.entityNames()
    for (e, fs) in try s.entityIndex().sorted(by: { $0.value.count > $1.value.count }) {
        guard let t = types[e], ["person", "place", "organisation"].contains(t) else { continue }
        print("PEOPLE \(t) | \(names[e] ?? "?") | \(fs.count)")
    }
}

@Test func liveConfidentPeople() throws {
    guard ProcessInfo.processInfo.environment["SHEAF_LIVE"] != nil else { return }
    let s = try Store(path: Store.defaultPath())
    let types = try s.entityTypes(), names = try s.entityNames()
    var cands: [NameChecker.Candidate] = []
    for (e, fs) in try s.entityIndex() { if let t = types[e], ["person", "place", "organisation"].contains(t), let n = names[e] { cands.append(.init(id: e, name: n, type: t, files: fs)) } }
    let t0 = Date()
    let kept = NameChecker.confident(cands, store: s)
    print("KEPT \(kept.count) of \(cands.count) in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
    for k in kept.sorted(by: { $0.files.count > $1.files.count }) { print("KEPT \(k.type) | \(k.name) | \(k.files.count)") }
}
