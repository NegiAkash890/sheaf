import Foundation
import Testing
@testable import SheafCore

/// Papers of one job, organised into one folder with a folder for each kind.
private func organised() throws -> (sb: Sandbox, papers: [String]) {
    let papers = ["Payslip 1.txt", "Payslip 2.txt", "Payslip 3.txt", "Offer Letter.txt", "Offer Letter signed.txt"]
    let sb = try Sandbox(papers + ["clay notes.txt", "kiln notes.txt"])
    let s = sb.store
    for f in try s.files() {
        try s.saveIndexed(fileID: f.id, analysis: .init(summary: "", docType: "", topics: [], suggestedName: nil, entities: []), extractMethod: "text",
                          chunks: [("content of \(f.name)", unit([0: 1]))], fileVector: unit([0: 1]), contentHash: nil)
    }
    try s.replaceClusters([("Orchard Job", "", "", try papers.map { (try sb.id($0), 1) })])
    var book = ChapterBook(); book.plan.by = .kind
    s.saveChapterBook(book, for: "Orchard Job")
    _ = try FileOperator(store: s).apply(planID: try Organizer(store: s).propose(rootID: sb.root.id, rename: false))
    // What an earlier version left behind: the collections were sorted anew since then, and nothing is known of the chapters.
    s.saveChapterBook(ChapterBook(), for: "Orchard Job")
    let ids = try s.files()
    func of(_ words: String...) -> [(Int64, Double)] { ids.filter { f in words.contains { f.name.hasPrefix($0) } }.map { ($0.id, 1) } }
    try s.replaceClusters([("Payslips", "", "", of("Payslip")), ("Letters and Clay", "", "", of("Offer", "clay", "kiln"))])
    return (sb, papers)
}
private func names(_ s: Store, _ label: String) throws -> [String] {
    let files = Dictionary(uniqueKeysWithValues: try s.files().map { ($0.id, $0.name) })
    return try s.clusters().filter { $0.label == label }.flatMap(\.memberIDs).compactMap { files[$0] }.sorted()
}
private func chapters(_ s: Store, _ label: String) throws -> [String: Int] {
    let c = try #require(try s.clusters().first { $0.label == label })
    let files = try c.memberIDs.compactMap { try s.file($0) }
    return Dictionary(uniqueKeysWithValues: Chapters.contents(files.map(\.id), facts: s.facts(of: files), book: s.chapterBook(label)).map { ($0.path.joined(separator: "/"), $0.total) })
}

@Test func whatWasOrganisedIsShownAsItWasOrganised() async throws {
    let (sb, papers) = try organised(), s = sb.store
    #expect(try s.followKeptFolders())
    #expect(try names(s, "Orchard Job") == papers.sorted())
    #expect(try names(s, "Payslips").isEmpty)
    #expect(try names(s, "Letters and Clay") == ["clay notes.txt", "kiln notes.txt"])
    #expect(try chapters(s, "Orchard Job") == ["": 5, "Payslips": 3, "Offer Letters": 2])
    // Once is enough, sorting anew changes nothing, and there is nothing to move.
    #expect(try s.followKeptFolders() == false)
    for f in try s.files() { #expect(try s.db.query("SELECT 1 FROM cluster_members WHERE file_id=?", [.int(f.id)]).count == 1) }
    _ = try await ClusterEngine(store: s, ai: OllamaClient(embedModel: "sheaf-no-such-model-test")).recluster(isCancelled: { true })
    #expect(try names(s, "Orchard Job") == papers.sorted())
    #expect(try s.planOps(try Organizer(store: s).propose(rootID: sb.root.id, rename: false)).filter { $0.dst.contains("Payslip") || $0.dst.contains("Offer") }.isEmpty)
    // It is held by its folder, which teaches nothing about payslips elsewhere.
    #expect(s.filingRules().isEmpty)
}

@Test func whatThePersonSaysInSheafComesFirst() throws {
    let (sb, _) = try organised(), s = sb.store
    _ = try s.followKeptFolders()
    let slip = try sb.id("Orchard Job/Payslips/Payslip 1.txt"), clay = try #require(try s.clusters().first { $0.label == "Letters and Clay" })
    try s.move(fileIDs: [slip], toCluster: clay.id)
    _ = try s.followKeptFolders()
    #expect(try names(s, "Letters and Clay").contains("Payslip 1.txt"))
    #expect(try !names(s, "Orchard Job").contains("Payslip 1.txt"))
    // Another name, and divided another way: both stay.
    try s.renameCluster(try #require(try s.clusters().first { $0.label == "Orchard Job" }).id, to: "My first job")
    var book = s.chapterBook("My first job"); book.divide([], by: nil); s.saveChapterBook(book, for: "My first job")
    _ = try s.followKeptFolders()
    #expect(try names(s, "My first job").count == 4)
    #expect(try chapters(s, "My first job") == ["": 4])
    #expect(s.keptFolders().homes.values.map(\.label) == ["My first job"])
}

@Test func undoneOrMovedAwayItIsLetGo() throws {
    var (sb, _) = try organised(), s = sb.store
    _ = try s.followKeptFolders()
    _ = try FileOperator(store: s).rollback(txID: try #require(try s.transactions().first).id)
    #expect(try s.followKeptFolders())
    #expect(try s.pins().isEmpty && s.keptFolders().homes.isEmpty)

    (sb, _) = try organised(); s = sb.store
    _ = try s.followKeptFolders()
    // The whole folder gets another name in Finder: still the same collection.
    let fm = FileManager.default
    try fm.moveItem(at: sb.dir.appendingPathComponent("Orchard Job"), to: sb.dir.appendingPathComponent("First Job"))
    for f in try s.files() where f.path.contains("/Orchard Job/") { try s.updatePath(fileID: f.id, newPath: f.path.replacingOccurrences(of: "/Orchard Job/", with: "/First Job/")) }
    _ = try s.followKeptFolders()
    #expect(s.keptFolders().homes.keys.map { ($0 as NSString).lastPathComponent } == ["First Job"])
    #expect(try names(s, "Orchard Job").count == 5)
    // One file is taken out, another changes chapter.
    try s.updatePath(fileID: try sb.id("First Job/Payslips/Payslip 1.txt"), newPath: sb.dir.path + "/Payslip 1.txt")
    try s.updatePath(fileID: try sb.id("First Job/Payslips/Payslip 2.txt"), newPath: sb.dir.path + "/First Job/Offer Letters/Payslip 2.txt")
    #expect(try s.followKeptFolders())
    #expect(try s.pins()[sb.id("Payslip 1.txt")] == nil)
    #expect(try s.chapterBook("Orchard Job").placed[sb.id("First Job/Offer Letters/Payslip 2.txt")] == ["Offer Letters"])
}

@Test func aPaperThatComesLaterFindsItsChapter() throws {
    let (sb, _) = try organised(), s = sb.store
    _ = try s.followKeptFolders()
    #expect(s.chapterBook("Orchard Job").plan.by == .kind)
    // A folder that was there before: only what Sheaf put into it is held.
    let two = try Sandbox(["Garden/old list.txt", "seeds.txt", "bulbs.txt"])
    for f in try two.store.files() { try two.store.saveIndexed(fileID: f.id, analysis: .init(summary: "", docType: "", topics: [], suggestedName: nil, entities: []), extractMethod: "text", chunks: [("x", unit([0: 1]))], fileVector: unit([0: 1]), contentHash: nil) }
    let p = try two.plan([("seeds.txt", "Garden/seeds.txt"), ("bulbs.txt", "Garden/bulbs.txt")])
    try two.store.setPlanFolders(p, [PlanFolder(folder: two.dir.path + "/Garden", note: "", existing: true, groupLabel: "Planting")])
    _ = try FileOperator(store: two.store).apply(planID: p)
    _ = try two.store.followKeptFolders()
    #expect(try names(two.store, "Planting") == ["bulbs.txt", "seeds.txt"])
}
