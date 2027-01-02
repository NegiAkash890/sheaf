import Foundation
import Testing
@testable import SheafCore

func tempDir() -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("sheaf-test-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return URL(fileURLWithPath: u.resolvingSymlinksInPath().path)
}
/// Windows gives a new file the birth of one of the same name that went less than 15 seconds ago. This waits until it no longer does.
func untilTheOldFileIsForgotten() {
    #if os(Windows)
    Thread.sleep(forTimeInterval: 17)
    #endif
}
func write(_ text: String, _ url: URL) {
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! text.write(to: url, atomically: true, encoding: .utf8)
}
func makeStore() -> Store { try! Store(path: tempDir().appendingPathComponent("t.sqlite").path) }

@Test func databaseRoundTrip() throws {
    let s = makeStore()
    try s.db.exec("CREATE TABLE t(a INTEGER, b TEXT, c REAL, d BLOB)")
    try s.db.run("INSERT INTO t VALUES(?,?,?,?)", [.int(7), .text("héllo"), .double(1.5), .blob(Data([1, 2, 3]))])
    let r = try s.db.query("SELECT * FROM t")[0]
    #expect(r["a"].int == 7)
    #expect(r["b"].string == "héllo")
    #expect(r["c"].double == 1.5)
    #expect(r["d"].data == Data([1, 2, 3]))
}

@Test func transactionRollsBackOnError() throws {
    let s = makeStore()
    try s.db.exec("CREATE TABLE t(a INTEGER)")
    struct Boom: Error {}
    #expect(throws: Boom.self) {
        try s.db.transaction { try s.db.run("INSERT INTO t VALUES(1)"); throw Boom() }
    }
    #expect(try s.db.query("SELECT * FROM t").isEmpty)
}

@Test func scanIsIncrementalAndReadOnly() throws {
    let dir = tempDir()
    write("alpha", dir.appendingPathComponent("a.txt"))
    write("beta", dir.appendingPathComponent("sub/b.md"))
    write("hidden", dir.appendingPathComponent(".secret"))
    let s = makeStore()
    let root = try s.root(try s.addRoot(path: dir.path))!
    let before = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent("a.txt").path)[.modificationDate] as! Date

    var sum = try Scanner(store: s).scan(root: root)
    #expect(sum == ScanSummary(added: 2, changed: 0, unchanged: 0, removed: 0))
    sum = try Scanner(store: s).scan(root: root)
    #expect(sum == ScanSummary(added: 0, changed: 0, unchanged: 2, removed: 0))

    write("alpha changed and longer", dir.appendingPathComponent("sub/b.md"))
    try FileManager.default.removeItem(at: dir.appendingPathComponent("a.txt"))
    write("new", dir.appendingPathComponent("c.txt"))
    sum = try Scanner(store: s).scan(root: root)
    #expect(sum == ScanSummary(added: 1, changed: 1, unchanged: 0, removed: 1))
    #expect(try s.files().count == 2)
    #expect(try s.files(includeMissing: true).count == 3)
    _ = before
}

@Test func vectorMath() {
    let v = VectorMath.normalize([3, 4])
    #expect(abs(VectorMath.dot(v, v) - 1) < 1e-6)
    #expect(VectorMath.decode(VectorMath.encode([1.5, -2, 0.25])) == [1.5, -2, 0.25])
    let m = VectorMath.mean([[1, 0], [0, 1]])
    #expect(abs(m[0] - m[1]) < 1e-6)
}

@Test func scanStaysOutOfProjectsAndDependencies() throws {
    let dir = tempDir()
    write("notes", dir.appendingPathComponent("notes.txt"))
    write("{}", dir.appendingPathComponent("webapp/package.json"))
    write("code", dir.appendingPathComponent("webapp/src/index.js"))
    write("dep", dir.appendingPathComponent("webapp/node_modules/lib/a.js"))
    write("dep", dir.appendingPathComponent("stray/node_modules/lib/b.js"))
    write("doc", dir.appendingPathComponent("stray/readme.txt"))
    write("x", dir.appendingPathComponent("papers/deep/paper.txt"))
    FileManager.default.createFile(atPath: dir.path + "/empty.txt", contents: Data())
    let s = makeStore()
    let root = try s.root(try s.addRoot(path: dir.path))!

    var sum = try Scanner(store: s).scan(root: root)
    #expect(try s.files().map { $0.name }.sorted() == ["notes.txt", "paper.txt", "readme.txt"])
    #expect(sum.skippedFolders == 2)                       // the project, and the stray node_modules
    #expect(s.skippedFolders().count == 2)

    sum = try Scanner(store: s, policy: ScanPolicy(lookInsideProjects: true)).scan(root: root)
    #expect(try s.files().map { $0.name }.sorted() == ["index.js", "notes.txt", "package.json", "paper.txt", "readme.txt"])
    #expect(sum.skippedFolders == 2)                       // both node_modules folders, never read

    sum = try Scanner(store: s).scan(root: root, topLevelOnly: true)
    #expect(try s.files().map { $0.name } == ["notes.txt"])
}

@Test func codeFilesStayOutOfTheLibraryUnlessAskedFor() throws {
    let dir = tempDir()
    write("notes", dir.appendingPathComponent("notes.txt"))
    write("let a = 1", dir.appendingPathComponent("loose/app.js"))
    write("{}", dir.appendingPathComponent("loose/data.json"))
    let s = makeStore()
    let root = try s.root(try s.addRoot(path: dir.path))!

    _ = try Scanner(store: s).scan(root: root)                 // on by default
    #expect(try s.files().map { $0.name } == ["notes.txt"])

    s.setSetting("skipCodeFiles", "0")                         // switched off in Settings
    _ = try Scanner(store: s).scan(root: root)
    #expect(try s.files().map { $0.name }.sorted() == ["app.js", "data.json", "notes.txt"])

    s.setSetting("skipCodeFiles", "1")                         // switched on again: they leave the library
    _ = try Scanner(store: s).scan(root: root)
    #expect(try s.files().map { $0.name } == ["notes.txt"])
}

@Test func databasesLogsAndLeftOutFoldersStayOutOfTheLibrary() throws {
    let dir = tempDir()
    for n in ["notes.txt", "loose/app.sqlite", "loose/app.sqlite-wal", "loose/RUN.LOG", "loose/fix.patch", "loose/Core.pcm", "loose/letter.pdf",
              "Checks/light/one.png", "Checks/result.txt", "Checks 2/kept.txt"] { write("x", dir.appendingPathComponent(n)) }
    let s = makeStore()
    let root = try s.root(try s.addRoot(path: dir.path))!
    func names() throws -> [String] { try s.files().map { $0.name }.sorted() }

    _ = try Scanner(store: s).scan(root: root)
    #expect(try names() == ["kept.txt", "letter.pdf", "notes.txt", "one.png", "result.txt"])

    s.leftOutFolders = [root.path + "/Checks"]                 // left out in Settings: the folder and all in it, not its neighbour
    _ = try Scanner(store: s).scan(root: root)
    #expect(try names() == ["kept.txt", "letter.pdf", "notes.txt"])

    s.leftOutFolders = []                                      // taken back in
    _ = try Scanner(store: s).scan(root: root)
    #expect(try names() == ["kept.txt", "letter.pdf", "notes.txt", "one.png", "result.txt"])
    #expect(FileManager.default.fileExists(atPath: dir.path + "/loose/app.sqlite"))

    s.leftOutTypes = ["png", "pdf"]                            // kinds of file left out, also with code switched back on
    s.setSetting("skipCodeFiles", "0")
    _ = try Scanner(store: s).scan(root: root)
    #expect(try !names().contains { $0.hasSuffix(".png") || $0.hasSuffix(".pdf") } && names().contains("app.sqlite"))
    #expect(ScanPolicy.fileType(" .DMG ") == "dmg" && ScanPolicy.fileType("*.zip") == "zip" && ScanPolicy.fileType("tar.gz") == "gz")
    #expect(ScanPolicy.fileType("my/files") == nil && ScanPolicy.fileType("*") == nil && ScanPolicy.fileType(".") == nil)
}

@Test func identicalCopiesShareOneAnalysis() throws {
    let s = makeStore()
    let root = try s.addRoot(path: "/virtual")
    let a = try addIndexed(s, root: root, name: "report.pdf", vector: unit([0: 1]), entities: ["Kavya Menon"])
    try s.db.run("UPDATE files SET content_hash='abc' WHERE id=?", [.int(a)])
    _ = try s.upsertScanned(rootID: root, path: "/virtual/report (1).pdf", name: "report (1).pdf", ext: "pdf", size: 1, mtime: 1, ctime: 1, uti: nil)
    let b = try s.files().first { $0.name == "report (1).pdf" }!.id
    #expect(try s.indexedTwin(hash: "abc", excluding: b) == a)
    try s.copyIndexed(from: a, to: b)
    let copy = try s.file(b)!
    #expect(copy.status == .indexed && copy.summary == "report.pdf")
    #expect(try s.entities(fileID: b).map { $0.name } == ["Kavya Menon"])
    #expect(try s.chunks().filter { $0.fileID == b }.count == 1)
}

@Test func folderInsideAnAddedFolderGetsItsOwnFiles() throws {
    let sb = try Sandbox(["a.txt", "Inner/b.txt", "Inner/Deep/c.txt"])
    #expect(try sb.store.files(rootID: sb.root.id).count == 3)
    // Add the inner folder on its own: its files move over to it, nothing is duplicated.
    let inner = try sb.store.root(try sb.store.addRoot(path: sb.dir.path + "/Inner"))!
    _ = try Scanner(store: sb.store).scan(root: sb.root)
    _ = try Scanner(store: sb.store).scan(root: inner)
    #expect(try sb.store.files(rootID: inner.id).map { $0.name }.sorted() == ["b.txt", "c.txt"])
    #expect(try sb.store.files(rootID: sb.root.id).map { $0.name } == ["a.txt"])
    #expect(try sb.store.files().count == 3)
    // Scanning the outer folder again leaves the inner folder's files alone.
    let again = try Scanner(store: sb.store).scan(root: sb.root)
    #expect(again.removed == 0 && again.added == 0)
    // Removing the inner folder hands its files back instead of forgetting them.
    try sb.store.removeRoot(inner.id)
    #expect(try sb.store.files(rootID: sb.root.id).count == 3)
}

@Test func embeddingPromptsFollowEachModel() {
    #expect(OllamaClient.embedPrompt("flight time", model: "nomic-embed-text:latest", kind: .query) == "search_query: flight time")
    #expect(OllamaClient.embedPrompt("a", model: "nomic-embed-text", kind: .document) == "search_document: a")
    #expect(OllamaClient.embedPrompt("flight time", model: "embeddinggemma:latest", kind: .query) == "task: search result | query: flight time")
    #expect(OllamaClient.embedPrompt("a", model: "embeddinggemma", kind: .document) == "title: none | text: a")
    #expect(OllamaClient.embedPrompt("x", model: "qwen3-embedding:0.6b", kind: .query).hasSuffix("Query: x"))
    #expect(OllamaClient.embedPrompt("x", model: "qwen3-embedding:0.6b", kind: .document) == "x")
    #expect(OllamaClient.embedPrompt("x", model: "something-else", kind: .query) == "x")
}

@Test func disconnectedRootKeepsIndexedFiles() throws {
    let dir = tempDir()
    let folder = dir.appendingPathComponent("Mounted")
    write("test", folder.appendingPathComponent("note.txt"))
    let s = makeStore()
    let root = try s.root(try s.addRoot(path: folder.path))!
    let scanner = Scanner(store: s)
    _ = try scanner.scan(root: root)
    try FileManager.default.moveItem(at: folder, to: dir.appendingPathComponent("Disconnected"))
    #expect(throws: (any Error).self) { try scanner.scan(root: root) }
    #expect(try s.files().count == 1)
}

@Test func oneFolderThatIsAwayDoesNotStopTheOthers() throws {
    let dir = tempDir(), a = dir.appendingPathComponent("Drive"), b = dir.appendingPathComponent("Papers")
    write("on the drive", a.appendingPathComponent("a.txt"))
    write("at home", b.appendingPathComponent("b.txt"))
    let s = makeStore()
    let drive = try s.addRoot(path: a.path)
    _ = try s.addRoot(path: b.path)
    #expect(Scanner.scanAll(store: s).added == 2)
    let id = try #require(s.files().first { $0.name == "a.txt" }).id
    try s.saveIndexed(fileID: id, analysis: .init(summary: "", docType: "", topics: [], suggestedName: nil, entities: []),
                      extractMethod: "text", chunks: [("on the drive", [1])], fileVector: [1])

    let elsewhere = dir.appendingPathComponent("Unplugged")
    try FileManager.default.moveItem(at: a, to: elsewhere)
    write("new", b.appendingPathComponent("c.txt"))
    let away = Scanner.scanAll(store: s)
    #expect(away.offlineRoots == [drive] && away.added == 1 && away.removed == 0)
    #expect(try s.files().count == 3)
    #expect(s.offlineRoots() == [drive])
    // Reading everything again leaves out what cannot be read, so what is known about it is not lost.
    #expect(try s.markReadablePending() == 2)
    #expect(try s.file(id)?.status == .indexed)
    try s.requeue(fileID: id)
    let pending = try s.pendingFiles()
    #expect(s.readable(pending).map(\.name).sorted() == ["b.txt", "c.txt"])

    try FileManager.default.moveItem(at: elsewhere, to: a)
    let back = Scanner.scanAll(store: s)
    #expect(back.offlineRoots.isEmpty && back.unchanged == 3 && back.removed == 0)
}

#if !os(Windows)        // there a folder is not locked by the numbers this test sets
@Test func aFolderThatCannotBeOpenedIsPassedBy() throws {
    let dir = tempDir()
    for n in ["a.txt", "locked/b.txt", "locked too/d.txt", "z/c.txt"] { write("text of \(n)", dir.appendingPathComponent(n)) }
    let s = makeStore()
    let root = try s.root(try s.addRoot(path: dir.path))!
    #expect(try Scanner(store: s).scan(root: root).added == 4)

    let locked = dir.appendingPathComponent("locked").path
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked) }
    try FileManager.default.removeItem(at: dir.appendingPathComponent("a.txt"))
    try FileManager.default.removeItem(at: dir.appendingPathComponent("locked too"))
    write("new", dir.appendingPathComponent("z/e.txt"))
    let sum = try Scanner(store: s).scan(root: root)
    // The locked file stays. The deleted ones go, also from a folder whose name begins the same. The rest is read.
    #expect(sum.unreadableFolders == 1 && sum.removed == 2 && sum.added == 1 && sum.unchanged == 1)
    #expect(try s.files().map(\.name).sorted() == ["b.txt", "c.txt", "e.txt"])
}
#endif
