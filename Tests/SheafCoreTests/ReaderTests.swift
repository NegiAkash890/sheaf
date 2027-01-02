import Foundation
import Testing
@testable import SheafCore

/// Sheaf's own reader, the reading of Office files, and what goes with them. All of it on made-up files.
private enum Made {
    static let word = "UEsDBBQAAAAIAFiInl3UHNEBBgAAAAQAAAATAAAAW0NvbnRlbnRfVHlwZXNdLnhtbLNJ1LcDAFBLAwQUAAAACABYiJ5dkk/qdfoAAAAoAgAAEQAAAHdvcmQvZG9jdW1lbnQueG1shZLdasQgEIVfRSzsre2y/cFNhG5or5fSFzBm2i470aDTNXn7EpNNshDojQf1mzPHnyzKypnfGiyxtkYbZMx55CqLsnRV12uThqPvhXQZRmVRXjTmHOGLuFCZuO6KiR5K1NERge+YQR1C4hK0QPrWMjTaQM4bDwH8BbhiG103e3Y+oWWbu5ftw/N++3RTL8Z0VGISM+UdWxeou7EixRPD8kdgu8f7FSsxmIjJMplVgJNnBfgJLalvZ6HnrvPZJtG1ka9I4K0mKJwlsJQWix93MrBIeHDtbY4FVBv5rhFLbc7/VMyYWO0cZemHs4uF05ut1u9geHox/w31B1BLAQIUAxQAAAAIAFiInl3UHNEBBgAAAAQAAAATAAAAAAAAAAAAAACAAQAAAABbQ29udGVudF9UeXBlc10ueG1sUEsBAhQDFAAAAAgAWIieXZJP6nX6AAAAKAIAABEAAAAAAAAAAAAAAIABNwAAAHdvcmQvZG9jdW1lbnQueG1sUEsFBgAAAAACAAIAgAAAAGABAAAAAA=="
    static let slides = "UEsDBBQAAAAIAFiInl00502xMAAAAGMAAAAWAAAAcHB0L3NsaWRlcy9zbGlkZTEwLnhtbLMpsCrOSbGzSbQqABFFIKLELiQ1ryTDRh/EBJFFYLIAXVVuflGqQn6aAi7V+hCzAVBLAwQUAAAACABYiJ5dFZiyQjEAAABlAAAAFQAAAHBwdC9zbGlkZXMvc2xpZGUyLnhtbLMpsCrOSbGzSbQqABFFIKLELjg1OT8vxUYfxAaRRWCyAF1Zbn5RqkJ+mgJO5foQ0wFQSwMEFAAAAAgAWIieXe1irRIwAAAAYwAAABUAAABwcHQvc2xpZGVzL3NsaWRlMS54bWyzKbAqzkmxs0m0KgARRSCixM4ts6i4xEYfxASRRWCyAF1Vbn5RqkJ+mgIu1foQswFQSwMEFAAAAAgAWIieXSuEJhIGAAAABAAAACAAAABwcHQvc2xpZGVzL19yZWxzL3NsaWRlMS54bWwucmVsc7Op0LcDAFBLAQIUAxQAAAAIAFiInl00502xMAAAAGMAAAAWAAAAAAAAAAAAAACAAQAAAABwcHQvc2xpZGVzL3NsaWRlMTAueG1sUEsBAhQDFAAAAAgAWIieXRWYskIxAAAAZQAAABUAAAAAAAAAAAAAAIABZAAAAHBwdC9zbGlkZXMvc2xpZGUyLnhtbFBLAQIUAxQAAAAIAFiInl3tYq0SMAAAAGMAAAAVAAAAAAAAAAAAAACAAcgAAABwcHQvc2xpZGVzL3NsaWRlMS54bWxQSwECFAMUAAAACABYiJ5dK4QmEgYAAAAEAAAAIAAAAAAAAAAAAAAAgAErAQAAcHB0L3NsaWRlcy9fcmVscy9zbGlkZTEueG1sLnJlbHNQSwUGAAAAAAQABAAYAQAAbwEAAAAA"
    static let sheet = "UEsDBBQAAAAIAFiInl27qpBERwAAAHMAAAAPAAAAeGwvd29ya2Jvb2sueG1ssynPL8pOys/PtrMpzkhNLSmG0gp5ibmptkrBqakpxQpqibkF1goF+SXFSgpgWc8UWyVDJX1Utc75xSgKjEAK9GGm6sMtAgBQSwMEFAAAAAgAWIieXe5b/MgxAAAASwAAABQAAAB4bC9zaGFyZWRTdHJpbmdzLnhtbLMpLi6xsynOtLMpsQvJz00sybfRL7Gz0QeJgHARSMIpESJYBOUXZ+bABcAq9UGmAABQSwECFAMUAAAACABYiJ5du6qQREcAAABzAAAADwAAAAAAAAAAAAAAgAEAAAAAeGwvd29ya2Jvb2sueG1sUEsBAhQDFAAAAAgAWIieXe5b/MgxAAAASwAAABQAAAAAAAAAAAAAAIABdAAAAHhsL3NoYXJlZFN0cmluZ3MueG1sUEsFBgAAAAACAAIAfwAAANcAAAAAAA=="
    static let table = "U0hXUgIAAAAIAAAABgAAABAAAAAAAMA/AACAPgAAAACb0SuaBQAAAAAAAAAAAAAAqVVrUQQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAHiIJwsCAAAAAAAAAAAAAAAAAAAAAAAAAB9xEk0BAAAAeeHy1QMAAADGi4UeBgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEmSpD6SJAk/AACAPkmSpD6SJMk+AACAPh96l5P3iIiHm535e6l/yXarqbFWu1eZvw=="
    /// What bench/reader/reader.py makes of the same texts with the same table.
    static let read: [(String, [Float])] = [
        ("RentAgreement_2024 flats", [0.49013, 0.34806, 0.37648, -0.01421, -0.01421, 0.41199, -0.27703, 0.50000]),
        ("Pottery, pottery! baking", [0.22534, 0.24514, 0.54969, 0.03159, -0.28852, 0.43890, -0.24514, 0.50000]),
        ("Zorblax quux", [0.00000, 0.61237, 0.00000, -0.61237, 0.00000, 0.00000, 0.00000, 0.50000]),
        ("Zorblax rent naïve", [0.75610, -0.20768, -0.02944, -0.34305, 0.09828, 0.00880, -0.08299, 0.50000]),
        ("...", [0.00000, 0.00000, 0.00000, 0.00000, 0.00000, 0.00000, 0.00000, 1.00000]),
        ("", [0.00000, 0.00000, 0.00000, 0.00000, 0.00000, 0.00000, 0.00000, 1.00000]),
    ]

    static func file(_ base64: String, _ name: String) -> URL {
        let u = tempDir().appendingPathComponent(name)
        try! Data(base64Encoded: base64)!.write(to: u)
        return u
    }
}

@Test func theReaderAgreesWithTheOneThatTaughtIt() throws {
    let r = try #require(WordReader(url: Made.file(Made.table, "words.bin")))
    #expect(r.dimensions == 8 && r.words == 6)
    for (text, want) in Made.read {
        let got = r.read(text)
        #expect(zip(got, want).allSatisfy { abs($0 - $1) < 0.002 }, "\(text): \(got)")
        #expect(abs(VectorMath.dot(got, got) - 1) < 0.001)
    }
    let many = (0..<40).map { "rent \($0) zorb\($0 % 3 == 0 ? "a" : "b")" }
    #expect(r.read(many) == many.map { r.read($0) })
}

@Test func aBrokenTableIsNotUsed() throws {
    let d = Data(base64Encoded: Made.table)!, dir = tempDir()
    for (i, bad) in [Data(), d.prefix(20), d.dropLast(9), Data("NOPE".utf8) + d.dropFirst(4)].enumerated() {
        let u = dir.appendingPathComponent("\(i).bin")
        try bad.write(to: u)
        #expect(WordReader(url: u) == nil)
    }
}

@Test func wordFilesSlidesAndSheetsAreRead() throws {
    #expect(OfficeReader.word(Made.file(Made.word, "a.docx")) == "Pottery class & kiln ’26\nClay\tRs 450\nBox\nEnd\n")
    #expect(OfficeReader.slides(Made.file(Made.slides, "b.pptx")) == ["First\nmore of First\n", "Second\nmore of Second\n", "Tenth\nmore of Tenth\n"])
    #expect(OfficeReader.sheets(Made.file(Made.sheet, "c.xlsx")) == "Seeds & pots\nCosts\nTomato\nBasil\n")
    let u = Made.file(Made.slides, "d.pptx"), e = TextExtractor.extract(path: u.path, uti: nil, size: 900)
    #expect(e.method == "document" && e.pages.count == 3 && e.text.contains("more of Second"))
    // Cut short, or something else under that name.
    #expect(Zip(data: Data(base64Encoded: Made.word)!.dropLast(30)) == nil)
    #expect(OfficeReader.word(Made.file(Data("not a document at all, only words".utf8).base64EncodedString(), "e.docx")) == nil)
}

@Test func wordsAreFoundTheWayAnExpressionFindsThem() {
    let text = "Day 2: Fort  Aguada and the lighthouse, then Lake\nPichola. Riya went to the fort. A baker's dozen; Baker, bakery, _rose rose-water naïve café Goa's GOA"
    let f = WordFinder(text)
    for w in ["aguada", "fort", "baker", "bake", "rose", "goa", "riya", "naïve", "café", "caf", "water", "dozen", "a", "lake\npichola"] {
        #expect(f.has(w) == (text.range(of: "\\b\(NSRegularExpression.escapedPattern(for: w))\\b", options: .regularExpression) != nil), "\(w)")
    }
    for n in ["Aguada", "Pichola", "Riya", "Baker", "Goa", "the", "went to"] { #expect(f.afterPlaceWord(n) == EntityRules.followsPlaceWord(n, in: text), "\(n)") }
}

@Test func aChangeInsideAChangeIsUndoneAlone() throws {
    let store = makeStore()
    struct Stop: Error {}
    try store.db.transaction {
        try store.db.run("INSERT INTO settings(key, value) VALUES('one', '1')")
        try? store.db.transaction {
            try store.db.run("INSERT INTO settings(key, value) VALUES('two', '2')")
            throw Stop()
        }
        try store.db.transaction { try store.db.run("INSERT INTO settings(key, value) VALUES('three', '3')") }
    }
    #expect(store.setting("one") == "1" && store.setting("two") == nil && store.setting("three") == "3")
}

@Test func nothingNewMeansNothingToSort() throws {
    let sb = try Sandbox(["a.txt", "b.txt"]), s = sb.store
    #expect(!s.isSorted)
    s.rememberSorted()
    #expect(s.isSorted)
    try s.db.run("UPDATE files SET analyzed_at=5 WHERE name='a.txt'")
    #expect(!s.isSorted)
    s.rememberSorted()
    s.setSetting("collectionDetail", "detailed")
    #expect(!s.isSorted)
}

@Test func anotherReaderNeedsNoFileToBeOpenedAgain() async throws {
    let sb = try Sandbox(["a.txt"]), s = sb.store, id = try sb.id("a.txt")
    try s.saveIndexed(fileID: id, analysis: .init(summary: "", docType: "", topics: [], suggestedName: nil, entities: []), extractMethod: "text",
                      chunks: [(text: "rent for the flat", vector: [1, 0, 0]), (text: "pottery", vector: [0, 1, 0])], fileVector: [1, 0, 0])
    s.setSetting("vectorsModel", "someone-else")
    let ai = OllamaClient()
    ai.embedModel = WordReader.name
    #expect(Indexer.isStale(s, for: ai))
    try FileManager.default.removeItem(atPath: sb.dir.path + "/a.txt")
    #expect(try await Indexer(store: s, ai: ai).remakeVectors() == 1)
    #expect(!Indexer.isStale(s, for: ai))
    let v = try #require(try s.fileVectors().first?.vector)
    #expect(v.count == WordReader.shared?.dimensions)
}

@Test func whatAllFilesShareSaysNothingAboutAnyTwo() {
    // Every file has the owner's name on it (the first number); two are about rent, two about clay.
    let v: [[Float]] = [[5, 1, 0, 0], [5, 0.9, 0.1, 0], [5, 0, 1, 0], [5, 0, 0.9, 0.1], [5, 0, 0, 1]].map(VectorMath.normalize)
    let t = VectorTable(v.enumerated().map { (id: Int64($0.offset + 1), vector: $0.element) })
    #expect(t.dot(0, 2) > 0.9)
    let own = t.together(k: 0, lean: 0, common: 0.4)
    #expect(own.dim == 5 && own.dot(0, 1) > 0.9 && own.dot(2, 3) > 0.9 && own.dot(0, 2) < 0.4)
    #expect(abs(own.dot(0, 0) - 1) < 0.001)
    let near = t.together(k: 1, lean: 1, common: 0.4)
    #expect(near.dot(0, 1) >= own.dot(0, 1) - 0.01 && near.dot(0, 2) < 0.4)
}

@Test func wordsAreCountedAsASearchFindsThem() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt", "d.txt"]), s = sb.store
    let ids = try ["a.txt", "b.txt", "c.txt", "d.txt"].map(sb.id)
    try s.savePages(fileID: ids[0], pages: ["Rent for May", "rents and rent"], method: "pdf", mtime: 1)
    try s.savePages(fileID: ids[1], pages: ["Pottery and rent"], method: "text", mtime: 1)
    try s.savePages(fileID: ids[2], pages: ["Pottery class"], method: "text", mtime: 1)
    try s.savePages(fileID: ids[3], pages: ["Rent that is gone"], method: "text", mtime: 1)
    try s.db.run("UPDATE files SET missing=1 WHERE id=?", [.int(ids[3])])
    let c = WordCounts(s.db)
    for w in ["rent", "pottery", "class", "nothing"] { #expect(c.files(with: w) == s.fileIDs(textContaining: w).count, "\(w)") }
    #expect(c.files(with: "rent", outside: [ids[0]]) == 1 && c.files(with: "rent") == 2)
    #expect(WordCounts(s.db).about("rent") == 2)
    // One file with 6,000 pages about rent, every other of them also about clay: far too many to go through for a rough idea.
    try s.savePages(fileID: ids[1], pages: (0..<6000).map { $0 % 2 == 0 ? "rent and clay" : "rent" }, method: "text", mtime: 1)
    let many = WordCounts(s.db)
    #expect((1...3).contains(many.about("rent")) && (1...3).contains(many.about("clay")) && many.about("nothing") == 0)
}

@Test func aPageIsReadInOneGo() {
    #expect(TextExtractor.stripTags("<p class=\"a\">Clay&nbsp;&amp; <b>glaze</b></p><SCRIPT>var x = 1 < 2</Script>\tkiln").trimmingCharacters(in: .whitespaces) == "Clay & glaze kiln")
    #expect(TextExtractor.stripTags("<style>p{}</style>2 < 3 and no more") == " 2 < 3 and no more")
    #expect(TextExtractor.stripTags("<script>never ended <b>but</b> read").contains("never ended"))
    // These took minutes with an expression.
    let t = Date()
    _ = TextExtractor.stripTags(String(repeating: "<", count: 300_000))
    _ = TextExtractor.stripTags(String(repeating: "<script>", count: 60_000) + ">")
    _ = OfficeReader.text(in: Data(String(repeating: "<w:t", count: 60_000).utf8), run: "w:t", breaks: [])
    #expect(Date().timeIntervalSince(t) < 5)
}

@Test func aFileThatTakesForeverDoesNotHoldUpTheOthers() async {
    let stuck = await aside(atMost: 0.2) { Thread.sleep(forTimeInterval: 2); return 1 }
    #expect(stuck == nil)
    #expect(await aside(atMost: 5) { 2 } == 2)
}

@Test func anOldLibraryKnowsThatItsReaderWasChanged() throws {
    let sb = try Sandbox(["a.txt"]), s = sb.store
    try s.db.run("UPDATE files SET status='indexed'")
    s.setSetting("embedModel", "embeddinggemma-2:270m-q8_0-text")          // read before it was written down who made the vectors
    Indexer.choose(WordReader.name, in: s)
    let ai = OllamaClient(); ai.embedModel = WordReader.name
    #expect(Indexer.isStale(s, for: ai))
    #expect(AIConfig.readsByItself(store: s) == (WordReader.shared != nil))
}

/// What the model it was made from, run in Python, makes of the same texts: the pieces, and the first eight numbers of what the model says
/// and of what the reader makes of it together with its table.
private let spoken: [(String, [Int], [Float], [Float])] = [
        ("Rent agreement between Suresh Rao and Riya Kapoor for the flat in Pune", [101, 9278, 3820, 2090, 2469, 4095, 10546, 1998, 15544, 3148, 17129, 2005, 1996, 4257, 1999, 16920, 102], [-0.0198, -0.0379, -0.0326, -0.0419, -0.0366, 0.0775, -0.0249, -0.0066], [0.0243, 0.0488, 0.0738, 0.0438, -0.0385, -0.0427, 0.0142, 0.0355]),
        ("Pottery class, week 3: glazing and firing (kiln at 1,240 °C)", [101, 11378, 2465, 1010, 2733, 1017, 1024, 1043, 2721, 6774, 1998, 7493, 1006, 11382, 19666, 2012, 1015, 1010, 11212, 6362, 1007, 102], [0.0293, 0.0879, -0.0156, 0.0179, -0.0735, -0.0493, 0.0025, -0.1015], [0.0022, 0.0152, -0.0450, -0.0566, 0.0042, 0.0479, 0.0211, 0.0003]),
        ("Café réglé — déjà payé: 40 €", [101, 7668, 19723, 2571, 1517, 2139, 3900, 3477, 2063, 1024, 2871, 1574, 102], [-0.0126, 0.0491, 0.0217, 0.0136, -0.0178, 0.0308, 0.0850, 0.0393], [0.1028, -0.1544, -0.0482, -0.0666, -0.0419, 0.0825, 0.0010, -0.0073]),
        ("मसाला डोसा recipe", [101, 1331, 29874, 29876, 29870, 29876, 1321, 29879, 29874, 29876, 17974, 102], [-0.0649, -0.0138, -0.0440, 0.0342, -0.1146, 0.0180, 0.0282, -0.0108], [0.0304, -0.0247, -0.0277, -0.0034, 0.0150, 0.0813, 0.0013, -0.0551]),
        ("你好 world", [101, 100, 100, 2088, 102], [-0.0083, 0.0327, 0.0228, -0.0256, 0.0270, -0.0699, 0.1046, -0.0348], [0.0374, 0.0113, -0.0383, -0.0763, -0.0908, -0.0070, -0.0330, -0.0516]),
        ("supercalifragilisticexpialidocious x_y-z@mail.com 12,400.50", [101, 3565, 9289, 10128, 29181, 24411, 4588, 10288, 19312, 21273, 10085, 6313, 1060, 1035, 1061, 1011, 1062, 1030, 5653, 1012, 4012, 2260, 1010, 4278, 1012, 2753, 102], [-0.0071, -0.0093, 0.0480, -0.0116, -0.0551, -0.0340, 0.0943, 0.0749], [-0.0506, 0.0124, 0.0099, -0.0771, -0.0610, 0.0130, 0.0347, 0.0062]),
        ("...", [101, 1012, 1012, 1012, 102], [-0.0675, -0.0049, -0.0314, -0.0991, 0.0527, 0.0364, 0.1073, 0.0739], [-0.0259, 0.0222, 0.0018, 0.0354, -0.0601, -0.0292, 0.0827, -0.0414]),
        (String(repeating: "Invoice no. 2231. ", count: 60), [], [-0.0199, 0.0492, -0.0138, -0.0513, -0.0983, 0.0015, -0.0239, -0.0112], [0.0031, -0.0411, -0.0366, -0.0972, -0.0362, -0.0149, 0.0182, 0.0152]),
]

@Test func theSmallModelAgreesWithTheOneItCameFrom() throws {
    let r = try #require(WordReader.shared), m = try #require(r.model)
    #expect(m.out == r.dimensions)
    for (text, pieces, _, _) in spoken where !pieces.isEmpty { #expect(m.pieces(of: text) == pieces, "\(text)") }
    #expect(m.pieces(of: String(repeating: "word ", count: 5000)).count == 192)
    #expect(m.pieces(of: "") == [101, 102])
    #if PORTABLE
    let close: Float = 0.006         // in 8 bits; the next test says how close that is for whole texts
    #else
    let close: Float = 0.003
    #endif
    let plain = m.plain(spoken.map(\.0)), both = r.read(spoken.map(\.0))
    for (i, s) in spoken.enumerated() {
        #expect(zip(plain[i], s.2).allSatisfy { abs($0 - $1) < close }, "\(s.0): \(plain[i].prefix(8))")
        #expect(zip(both[i], s.3).allSatisfy { abs($0 - $1) < close + 0.001 }, "\(s.0): \(both[i].prefix(8))")
        // One by one, or together with others, it says the same.
        #expect(VectorMath.dot(both[i], r.read(s.0)) > 0.9999)
    }
    // Different words, the same matter. The table alone cannot know that.
    func near(_ a: String, _ b: String) -> Float { VectorMath.dot(m.plain([a])[0], m.plain([b])[0]) }
    #expect(near("How do I get my money back?", "Refund policy") > near("How do I get my money back?", "Pottery class timings") + 0.2)
    // It lets go of what it unpacked, and picks it up again.
    m.rest()
    #expect(VectorMath.dot(m.plain([spoken[0].0])[0], plain[0]) > 0.9999)
}

#if PORTABLE
/// With the plain sums, in 13 bits and in 8 bits, on one core or on several, the model says the same. A model of its own, so that
/// other tests keep the best way.
@Test func everyWayOfReadingSaysTheSame() throws {
    let url = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/Reader/model.bin")
    let texts = (0..<40).map { i in spoken[i % spoken.count].0 + String(repeating: " and number \(i)", count: i * 5 % 61) }
    func said(_ most: Int) throws -> [[Float]] { let m = try #require(SmallModel(url: url)); m.way = most; return m.plain(texts) }
    let plain = try said(0)
    for (way, close) in [(1, Float(0.99999)), (3, Float(0.9995))] {
        for (a, b) in zip(plain, try said(way)) { #expect(VectorMath.dot(a, b) > close, "way \(way)") }
    }
}
#endif

@Test func aBrokenModelIsNotUsed() throws {
    let whole = try Data(contentsOf: URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/Reader/model.bin")), dir = tempDir()
    for (i, bad) in [Data(), Data(whole.prefix(60)), Data(whole.dropLast(4)), Data("NOPE".utf8) + whole.dropFirst(4)].enumerated() {
        let u = dir.appendingPathComponent("\(i).bin")
        try bad.write(to: u)
        #expect(SmallModel(url: u) == nil)
    }
    // Without it the table reads by itself.
    let r = try #require(WordReader(url: Made.file(Made.table, "words.bin")))
    #expect(r.model == nil && r.read("rent").count == 8)
}

@Test func theGraphicsPartOfTheChipSaysTheSameAsTheCores() throws {
    let m = try #require(WordReader.shared?.model)
    let texts = (0..<30).map { i in spoken[i % spoken.count].0 + String(repeating: " and number \(i)", count: i % 23) }
    let cores = m.plain(texts, on: .cores), graphics = m.plain(texts, on: .graphics)
    for i in texts.indices { #expect(VectorMath.dot(cores[i], graphics[i]) > 0.999, "\(texts[i].prefix(40))") }
}

@Test func aCollectionGetsTheNamePeopleGiveSuchThings() throws {
    let list = try #require(CommonNames.shared), r = try #require(WordReader.shared)
    #expect(list.names.count > 200 && Set(list.names).count == list.names.count)
    func name(_ texts: [String]) -> CommonNames.Match? { list.closest(to: r.read(texts)) }
    let cooking = name(["Dal tadka. 1 cup lentils, 2 tomatoes, cumin, garlic. Pressure cook, then fry the spices in ghee.",
                        "Banana bread: three ripe bananas, 250 g flour, 100 g butter. Bake for 50 minutes at 180.", "Soak the rice for the dosa overnight and grind it in the morning."])
    #expect(cooking?.name == "Recipes" && (cooking?.alike ?? 0) > 0.5)
    let wedding = name(["Guest list for the reception, 140 people, bride's side first", "Caterer quote for the wedding dinner, per plate", "Hall booking for the wedding, stage and flowers included"])
    #expect(wedding?.name == "Wedding")
    // Things that have nothing to do with each other get no name out of it.
    let odd = name(["Quarterly numbers of the pump factory", "How to fold a paper crane", "Bus timings from the harbour"])
    #expect((odd?.alike ?? 0) < 0.42 || (odd?.share ?? 0) < 0.5)
    #expect(list.closest(to: []) == nil)
}
