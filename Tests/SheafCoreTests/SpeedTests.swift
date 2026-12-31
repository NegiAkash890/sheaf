import Foundation
import Testing
@testable import SheafCore

/// Times the slow parts on a made-up library. Skipped unless SHEAF_SPEED=1; run it with a release build:
///   SHEAF_SPEED=1 swift test -c release -Xswiftc -enable-testing --filter speedOfAMadeUpLibrary
/// Uses nothing newer than 0.1.7, so the same file can be dropped into an older version to compare.
@Test func speedOfAMadeUpLibrary() async throws {
    guard ProcessInfo.processInfo.environment["SHEAF_SPEED"] == "1" else { return }
    let count = Int(ProcessInfo.processInfo.environment["SHEAF_SPEED_FILES"] ?? "") ?? 2000
    func ms(_ name: String, _ work: () async throws -> Void) async rethrows {
        let t0 = DispatchTime.now().uptimeNanoseconds
        try await work()
        print("SPEED | \(name) | \(String(format: "%.1f", Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6))")
    }

    // Files on disk: papers of eight kinds about sixty subjects, in forty folders.
    let kinds = ["Payslip", "Marksheet", "Invoice", "Rent receipt", "Meeting notes", "Boarding pass", "Lab report", "Offer letter"]
    let people = ["Riya Kapoor", "Suresh Rao", "Dev Malhotra", "Kavya Menon", "Asha Verma", "Imran Sheikh"]
    let dir = tempDir()
    func text(_ i: Int) -> String {
        (0..<12).map { l in "\(kinds[i % 8]) line \(l) for \(people[(i + l) % 6]) about subject \(i % 60), Rs. \(1000 + (i * 37 + l * 11) % 9000), \(1 + l) March 20\(20 + i % 7)." }.joined(separator: "\n")
    }
    func path(_ i: Int) -> String { "folder \(i % 40)/\(kinds[i % 8]) \(i).txt" }
    for i in 0..<count { write(text(i), dir.appendingPathComponent(path(i))) }

    let store = makeStore()
    let root = try store.root(try store.addRoot(path: dir.path))!

    // While a scan runs, how long does something else wait to read the library? That wait is a frozen window.
    final class Longest: @unchecked Sendable {
        private let lock = NSLock()
        private var ms = 0.0, on = true
        func note(_ took: Double) -> Bool { lock.lock(); defer { lock.unlock() }; if on { ms = max(ms, took) }; return on }
        func stop() -> Double { lock.lock(); defer { lock.unlock() }; on = false; return ms }
    }
    let longest = Longest()
    let asker = Thread {
        while true {
            let t0 = DispatchTime.now().uptimeNanoseconds
            _ = try? store.counts()
            guard longest.note(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6) else { return }
            Thread.sleep(forTimeInterval: 0.002)
        }
    }
    asker.start()
    try await ms("First scan of \(count) files") { _ = try Scanner(store: store).scan(root: root) }
    print("SPEED | Longest wait while scanning | \(String(format: "%.1f", longest.stop()))")
    try await ms("Scan again, nothing changed") { _ = try Scanner(store: store).scan(root: root) }

    // What reading would have stored, with made-up vectors: files on one subject are close to each other.
    var seed: UInt64 = 42
    func next() -> Float { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Float(seed >> 40) / Float(1 << 24) - 0.5 }
    let dims = 768
    let subjects = (0..<60).map { _ in (0..<dims).map { _ in next() } }
    let files = try store.files().sorted { $0.id < $1.id }
    try await ms("Save what was read from \(count) files") {
        for (i, f) in files.enumerated() {
            let v = VectorMath.normalize(subjects[i % 60].map { $0 + 0.9 * next() })
            let page = (try? String(contentsOfFile: f.path, encoding: .utf8)) ?? ""
            try store.savePages(fileID: f.id, pages: [page], method: "text", mtime: f.mtime)
            try store.saveIndexed(fileID: f.id, analysis: .init(summary: "", docType: "", topics: [], suggestedName: nil,
                                                               entities: [(people[i % 6], "person"), ("Subject \(i % 60)", "organisation")]),
                                  extractMethod: "text", chunks: [(page, v)], fileVector: v)
        }
    }
    let links = RelationshipEngine(store: store)
    try await ms("Link every file") { try links.update(fileIDs: files.map(\.id)) }
    try await ms("Link one new file") { try links.update(fileIDs: [files[count / 2].id]) }

    let engine = ClusterEngine(store: store, ai: OllamaClient(embedModel: "sheaf-no-such-model-test"))
    var at = DispatchTime.now().uptimeNanoseconds
    engine.stage = { what in
        let now = DispatchTime.now().uptimeNanoseconds
        print("SPEED |   sorting: \(what) | \(String(format: "%.0f", Double(now - at) / 1e6))")
        at = now
    }
    try await ms("Sort into collections, without names") { _ = try await engine.recluster(isCancelled: { true }) }
    // Names so that plans can be made.
    for (i, c) in try store.clusters().enumerated() { try store.nameCluster(c.id, label: "Collection \(i + 1)", description: "", rationale: "") }
    let search = SemanticSearch(store: store, ai: OllamaClient(embedModel: "sheaf-no-such-model-test"))
    _ = try? await search.search("payslip suresh")
    try await ms("Search by words") { _ = try await search.search("payslip suresh subject") }
    let some = Array(files.prefix(40).map(\.id))
    await ms("Canvas for 40 files") { _ = PassageLinker.load(store: store, fileIDs: some); _ = PassageChecks.load(store: store, fileIDs: some) }

    var plan: Int64 = 0
    try await ms("  plan: what each file says of itself") { _ = store.facts(of: try store.files()) }
    try await ms("  plan: the chapters of every collection") { for c in try store.clusters() { _ = store.chapterFolders(of: try c.memberIDs.compactMap { try store.file($0) }, label: c.label) } }
    try await ms("  plan: why each file is where it is") {
        for c in try store.clusters() { for f in c.memberIDs { _ = try ClusterEngine.explainMembership(fileID: f, cluster: c, store: store, includeRationale: false); _ = ClusterEngine.briefReason(fileID: f, cluster: c, store: store) } }
    }
    try await ms("Make a plan in Organise") { plan = try Organizer(store: store).propose(rootID: root.id, rename: false) }
    let ops = try store.planOps(plan)
    // Up to 0.1.7 every tick read all of this again. Now a tick is only the first line.
    try await ms("Tick, the change itself") { if let o = ops.first { try store.setApproved(opID: o.id, false) } }
    try await ms("Tick, everything read again") {
        _ = try store.roots(); _ = try store.files(); _ = try store.clusters(); _ = try store.allRelationships(); _ = try store.transactions()
        _ = try store.planOps(plan); _ = try store.planFolders(plan); _ = try store.suggestions()
    }
    try await ms("Move the files of that plan") { _ = try FileOperator(store: store).apply(planID: plan) }
}

/// How long the small model takes. SHEAF_SPEED=1 swift test -c release -Xswiftc -enable-testing --filter speedOfTheSmallModel
@Test func speedOfTheSmallModel() throws {
    guard ProcessInfo.processInfo.environment["SHEAF_SPEED"] == "1", let r = WordReader.shared, let m = r.model else { return }
    let words = "rent agreement pottery kiln invoice total amount flat Pune lease monthly glaze firing booking hotel the and of to in for with ticket paid receipt school doctor report solar pump survey".split(separator: " ")
    var seed: UInt64 = 7
    func next(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % n }
    let texts = (0..<1000).map { _ in (0..<(20 + next(80))).map { _ in String(words[next(words.count)]) }.joined(separator: " ") }
    func time(_ what: String, _ n: Int, _ work: () -> Void) {
        let t = Date(), c = clock(); work()
        let s = Date().timeIntervalSince(t)
        print("SPEED | \(what) | \(Int(s * 1000)) ms, \(Int(Double(n) / s)) a second, processor \(Int(Double(clock() - c) / Double(CLOCKS_PER_SEC) / s * 100)) %")
    }
    time("small model: into pieces", 1000) { for t in texts { _ = m.pieces(of: t) } }
    print("SPEED | pieces | \(texts.reduce(0) { $0 + m.pieces(of: $1).count })")
    for _ in 0..<2 {
        time("small model: 1,000 passages, cores", 1000) { _ = m.plain(texts, on: .cores) }
        time("small model: 1,000 passages, graphics", 1000) { _ = m.plain(texts, on: .graphics) }
    }
    time("small model: 50 questions, one by one", 50) { for i in 0..<50 { _ = m.plain([texts[i].split(separator: " ").prefix(7).joined(separator: " ")]) } }
    m.rest()
    time("small model: waking up, and one question", 1) { _ = m.plain(["pottery"]) }
    time("the whole reader: 1,000 passages", 1000) { _ = r.read(texts) }
}
