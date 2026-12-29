import Foundation
import Testing
@testable import SheafCore

private let tag = OllamaClient.pictureTag(OllamaClient.pictureModel)
private let nothing = Store.Analysis(summary: "", docType: "", topics: [], suggestedName: nil, entities: [])

/// One direction for each subject: a photo made with `look("Bird Photos")` is clearly of a bird and of nothing else.
private func look(_ album: String) -> [Float] { PhotoThemes.albums.map { $0.name == album ? 1 : 0 } }
private func keepPhrases(_ store: Store) {
    let all = PhotoThemes.albums.enumerated().flatMap { i, a in a.phrases.flatMap { _ in PhotoThemes.albums.indices.map { Float($0 == i ? 1 : 0) } } }
    store.setSetting(PhotoThemes.key, VectorMath.encode(all).base64EncodedString())
}

/// A library that has been read and looked at. No model is needed: the phrase vectors are already kept.
private struct Library {
    let store = makeStore(), dir = tempDir()
    var engine: ClusterEngine { ClusterEngine(store: store, ai: OllamaClient(chatModel: "sheaf-no-such-model-test")) }
    var id: [String: Int64] = [:]

    /// `photos`: path in the library -> subject.  `notes`: documents.
    init(photos: [String: String], notes: [String] = []) throws {
        for (i, n) in (photos.keys.sorted() + notes).enumerated() {
            let url = dir.appendingPathComponent(n)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("made-up \(i)".utf8).write(to: url)
        }
        _ = try Scanner(store: store).scan(root: try store.root(try store.addRoot(path: dir.path))!)
        for f in try store.files() { id[f.name] = f.id }
        for (n, subject) in photos { try see((n as NSString).lastPathComponent, subject) }
        for n in notes {
            try store.saveIndexed(fileID: id[n]!, analysis: nothing, extractMethod: "text", chunks: [("Minutes of the allotment meeting", [1, 0])], fileVector: [1, 0], contentHash: "h-" + n)
        }
        keepPhrases(store)
    }
    func see(_ name: String, _ subject: String) throws {
        try store.saveIndexed(fileID: id[name]!, analysis: nothing, extractMethod: "labels", chunks: [("Shows: outdoor", [0, 1])], fileVector: [0, 1], contentHash: "h-" + name)
        try store.savePictureVector(fileID: id[name]!, tag: tag, hash: "h-" + name, vector: look(subject))
    }
    /// Collection name -> the names of the files in it.
    func shelves() throws -> [String: [String]] {
        let name = Dictionary(uniqueKeysWithValues: id.map { ($1, $0) })
        return Dictionary(uniqueKeysWithValues: try store.clusters().map { ($0.label, $0.memberIDs.compactMap { name[$0] }.sorted()) })
    }
    func put(_ label: String, _ files: [String]) throws {
        let c = try store.db.run("INSERT INTO clusters(label, description, rationale, created_at) VALUES(?, '', '', 0)", [.text(label)])
        for f in files { try store.db.run("INSERT INTO cluster_members(cluster_id, file_id, score, tier) VALUES(?,?,0,0)", [.int(c), .int(id[f]!)]) }
    }
}
private func shots(_ numbers: ClosedRange<Int>, _ subject: String, in folder: String = "") -> [String: String] {
    Dictionary(uniqueKeysWithValues: numbers.map { ("\(folder)IMG_\(1000 + $0).jpg", subject) })
}
private func files(_ numbers: ClosedRange<Int>) -> [String] { numbers.map { "IMG_\(1000 + $0).jpg" } }

@Test func photosAreSortedByWhatTheyShow() async throws {
    let lib = try Library(photos: shots(1...4, "Bird Photos").merging(shots(5...7, "Beach Photos")) { a, _ in a }.merging(shots(8...9, "Train Photos")) { a, _ in a },
                          notes: ["minutes.txt", "plan.txt"])
    try lib.put("Photos", files(1...9)); try lib.put("Allotment", ["minutes.txt", "plan.txt"])
    #expect(lib.engine.photosNeedSorting)
    #expect(try await lib.engine.groupPhotos() == 9)
    // Two trains are not a collection: they stand on their own.
    #expect(try lib.shelves() == ["Bird Photos": files(1...4), "Beach Photos": files(5...7), "Allotment": ["minutes.txt", "plan.txt"]])
    #expect(!lib.engine.photosNeedSorting)
    #expect(try await lib.engine.groupPhotos() == 0)
    // Grouping everything again gives the same photo collections, with no model running.
    let again = try await lib.engine.recluster().filter { $0.label.hasSuffix("Photos") }
    #expect(Set(again.map(\.label)) == ["Bird Photos", "Beach Photos"])
}

@Test func photosTheUserPlacedStayWhereTheyAre() async throws {
    let lib = try Library(photos: shots(1...8, "Bird Photos").merging(shots(20...24, "Bird Photos", in: "Goa 2024/")) { a, _ in a }.merging(shots(30...33, "Beach Photos", in: "Camera Roll/")) { a, _ in a },
                          notes: ["minutes.txt", "plan.txt"])
    try lib.put("Allotment", ["minutes.txt", "plan.txt", "IMG_1001.jpg"]); try lib.put("Photos", files(2...8) + files(20...24))
    let fav = try lib.store.createGroup(label: "Best Ones", fileIDs: [lib.id["IMG_1002.jpg"]!, lib.id["IMG_1003.jpg"]!])
    try lib.store.removeFromGroups(fileIDs: [lib.id["IMG_1004.jpg"]!])
    try await lib.engine.groupPhotos()
    let now = try lib.shelves()
    #expect(fav > 0 && now["Best Ones"] == files(2...3))          // put there by hand
    #expect(now["Allotment"] == ["IMG_1001.jpg", "minutes.txt", "plan.txt"])   // mostly documents: not touched
    #expect(now["Bird Photos"] == files(5...8))                   // 4 was taken out of its collection by hand
    #expect(now["Beach Photos"] == files(30...33))                // "Camera Roll" is nobody's sorting
    #expect(!now.contains { $0.key != "Photos" && $0.value.contains("IMG_1020.jpg") })      // "Goa 2024" is
}

@Test func aNameTheUserTypedSurvivesAndNewPhotosJoin() async throws {
    var lib = try Library(photos: shots(1...4, "Bird Photos").merging(shots(5...7, "Beach Photos")) { a, _ in a })
    try await lib.engine.groupPhotos()
    let birds = try #require(try lib.store.clusters().first { $0.label == "Bird Photos" })
    try lib.store.renameCluster(birds.id, to: "Garden Visitors")
    try Data("made-up new".utf8).write(to: lib.dir.appendingPathComponent("IMG_1050.jpg"))
    _ = try Scanner(store: lib.store).scan(root: try lib.store.roots()[0])
    for f in try lib.store.files() { lib.id[f.name] = f.id }
    try lib.see("IMG_1050.jpg", "Bird Photos")
    #expect(lib.engine.photosNeedSorting)
    let want = ["Garden Visitors": files(1...4) + ["IMG_1050.jpg"], "Beach Photos": files(5...7)]
    try await lib.engine.groupPhotos()
    #expect(try lib.shelves() == want)
    try await lib.engine.recluster()
    #expect(try lib.shelves() == want)
}

@Test func aLongDescriptionIsNotAPageOfText() async throws {
    let lib = try Library(photos: shots(1...3, "Bird Photos").merging(shots(4...7, "Building Photos")) { a, _ in a })
    let story = String(repeating: "A small green bird sits on a mossy branch and looks to the left. ", count: 6)
    for n in files(1...3) {
        try lib.store.saveIndexed(fileID: lib.id[n]!, analysis: nothing, extractMethod: "vision", chunks: [(story + "\nShows: animal, bird", [0, 1])], fileVector: [0, 1], contentHash: "h-" + n)
    }
    // A photographed page has many words of its own and is sorted by them.
    try lib.store.saveIndexed(fileID: lib.id["IMG_1007.jpg"]!, analysis: nothing, extractMethod: "ocr",
                              chunks: [("Shows: document\n" + String(repeating: "The committee agreed to repaint the east wall before the monsoon. ", count: 6), [0, 1])], fileVector: [0, 1], contentHash: "h-7")
    try await lib.engine.groupPhotos()
    #expect(try lib.shelves() == ["Bird Photos": files(1...3), "Building Photos": files(4...6)])
}

@Test func onlyClearSubjectsMakeACollection() {
    typealias S = (name: String, score: Float)
    let sure: [S] = [("Bird Photos", 0.12), ("Pet Photos", 0.05)], torn: [S] = [("Sky Photos", 0.100), ("Bird Photos", 0.095)]
    let faint: [S] = [("Bird Photos", 0.05), ("Pet Photos", 0.01)], paper: [S] = [("", 0.12), ("Food Photos", 0.11)]
    let out = PhotoThemes.sort([1: sure, 2: sure, 3: sure, 4: torn, 5: faint, 6: paper])
    #expect(out.mapValues(\.name) == [1: "Bird Photos", 2: "Bird Photos", 3: "Bird Photos", 4: "Bird Photos"])
    #expect(out[1]!.sure && !out[4]!.sure)
    #expect(PhotoThemes.sort([1: sure, 2: sure, 4: torn]).isEmpty)
    #expect(PhotoThemes.isTheme("Bird Photos 2") && !PhotoThemes.isTheme("Photos 2") && !PhotoThemes.isTheme("Wedding Photos"))
    #expect(ClusterEngine.saysNothing(folder: "100APPLE") && ClusterEngine.saysNothing(folder: "WhatsApp Images") && !ClusterEngine.saysNothing(folder: "Goa 2024"))
}
