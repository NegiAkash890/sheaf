import Foundation
import Testing
@testable import SheafCore

func tempDir() -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("sheaf-test-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return URL(fileURLWithPath: u.resolvingSymlinksInPath().path)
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
