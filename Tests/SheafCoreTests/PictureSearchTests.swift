#if !PORTABLE
import AppKit
import Foundation
import Testing
@testable import SheafCore

private let tag = OllamaClient.pictureTag(OllamaClient.pictureModel)
private let nothing = Store.Analysis(summary: "", docType: "", topics: [], suggestedName: nil, entities: [])

/// A plain picture with one emoji on it.
private func draw(_ emoji: String, _ url: URL) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 480, pixelsHigh: 360, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor(red: 0.75, green: 0.88, blue: 0.95, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: 480, height: 360).fill()
    NSAttributedString(string: emoji, attributes: [.font: NSFont.systemFont(ofSize: 210)]).draw(at: NSPoint(x: 110, y: 50))
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .jpeg, properties: [:])!.write(to: url)
}

/// A store with the given files scanned and marked as read.
private func library(_ names: [String]) throws -> (Store, URL, (String) throws -> FileRecord) {
    let dir = tempDir()
    for (i, n) in names.enumerated() { try Data("made-up picture \(i)".utf8).write(to: dir.appendingPathComponent(n)) }
    let store = makeStore()
    _ = try Scanner(store: store).scan(root: try store.root(try store.addRoot(path: dir.path))!)
    return (store, dir, { n in try store.files().first { $0.name == n }! })
}

@Test func theModelWithSightSharesTheTextVectors() {
    #expect(OllamaClient.vectorsTag(OllamaClient.pictureModel) == OllamaClient.vectorsTag(OllamaClient.defaultEmbedModel))
    #expect(OllamaClient.vectorsTag("nomic-embed-text:latest") == "nomic-embed-text")
    #expect(OllamaClient.vectorsTag("nomic-embed-text") != OllamaClient.vectorsTag(OllamaClient.pictureModel))
}

@Test func photosAndScreenshotsWaitForThePictureModel() throws {
    let (store, _, file) = try library(["beach.jpg", "receipt.png", "sign.jpg", "notes.txt"])
    func save(_ n: String, _ method: String, _ text: String) throws {
        try store.saveIndexed(fileID: file(n).id, analysis: nothing, extractMethod: method, chunks: [(text, [1, 0])], fileVector: [1, 0], contentHash: "h-" + n)
    }
    try save("beach.jpg", "labels", "Shows: beach, sky")
    try save("receipt.png", "ocr", String(repeating: "Paid by card at the counter. ", count: 12))
    try save("sign.jpg", "ocr", "No entry")
    try save("notes.txt", "text", "Short note")
    #expect(Set(try store.photosWithoutVector(tag: tag).map(\.file.name)) == ["beach.jpg", "receipt.png", "sign.jpg"])
    try store.savePictureVector(fileID: file("receipt.png").id, tag: tag, hash: "h-receipt.png", vector: [1, 1])
    try store.savePictureVector(fileID: file("beach.jpg").id, tag: tag, hash: "h-beach.jpg", vector: [0, 1])
    try store.savePictureVector(fileID: file("sign.jpg").id, tag: tag, hash: "h-sign.jpg", vector: [])      // could not be opened
    #expect(try store.photosWithoutVector(tag: tag).isEmpty)
    #expect(try store.pictureRows(tag: tag).map(\.fileID).sorted() == [file("beach.jpg").id, file("receipt.png").id].sorted())
    #expect(try store.photosWithoutVector(tag: "another model").count == 3)
}

@Test func aPictureVectorStaysUntilThePhotoChanges() throws {
    let (store, _, file) = try library(["a.jpg", "copy of a.jpg"])
    let a = try file("a.jpg").id, b = try file("copy of a.jpg").id
    func read(_ hash: String) throws {
        try store.saveIndexed(fileID: a, analysis: nothing, extractMethod: "labels", chunks: [("Shows: dog", [1, 0])], fileVector: [1, 0], contentHash: hash)
    }
    try read("one")
    try store.savePictureVector(fileID: a, tag: tag, hash: "one", vector: [0, 1])
    let key = store.pictureKey(tag: tag)
    try store.markAllPending()
    #expect(try store.pictureRows(tag: tag).isEmpty)
    try read("one")                                                     // read again, unchanged
    #expect(try store.pictureRows(tag: tag).count == 1 && store.pictureKey(tag: tag) == key)
    try store.copyIndexed(from: a, to: b)                               // an identical copy needs no second look
    #expect(try store.pictureRows(tag: tag).count == 2 && store.pictureKey(tag: tag) != key)
    #expect(store.pictureVector(hash: "one", tag: tag) == [0, 1])
    try read("two")                                                     // the photo was edited
    #expect(try store.pictureRows(tag: tag).map(\.fileID) == [b])
    #expect(try store.photosWithoutVector(tag: tag).map(\.file.id) == [a])
    // Text vectors, which collections are made from, never move.
    #expect(try store.fileVectors().allSatisfy { $0.vector == [1, 0] })
}

@Test func withoutThePictureModelNothingIsLookedAt() async throws {
    let (store, _, file) = try library(["a.jpg"])
    try store.saveIndexed(fileID: file("a.jpg").id, analysis: nothing, extractMethod: "labels", chunks: [("Shows: dog", [1, 0])], fileVector: [1, 0], contentHash: "x")
    #expect(await Indexer(store: store, ai: OllamaClient()).readPictures() == 0)
    #expect(try store.photosWithoutVector(tag: tag).count == 1)
    // A model that cannot be used leaves the photo waiting for another day.
    let ai = OllamaClient(); ai.pictureModel = "sheaf-no-such-model-test"
    let (jpgs, dir, _) = try library((1...5).map { "p\($0).jpg" })
    for i in 1...5 { draw("🐶", dir.appendingPathComponent("p\(i).jpg")) }
    for f in try jpgs.files() {
        try jpgs.saveIndexed(fileID: f.id, analysis: nothing, extractMethod: "labels", chunks: [("Shows: dog", [1, 0])], fileVector: [1, 0], contentHash: f.name)
    }
    #expect(await Indexer(store: jpgs, ai: ai).readPictures() == 0)
    #expect(try jpgs.photosWithoutVector(tag: OllamaClient.pictureTag("sheaf-no-such-model-test")).count == 5)
}

@Suite(.enabled("needs a local Ollama server with the picture model", {
    guard let models = try? await OllamaClient().installedModels() else { return false }
    return OllamaClient.has(OllamaClient.pictureModel, in: models)
}), .serialized)
struct RealPictureTests {
    @Test func photosAreFoundByWhatTheyShow() async throws {
        let dir = tempDir()
        for (i, e) in ["🚂", "🌻", "🍕", "🐘"].enumerated() { draw(e, dir.appendingPathComponent("IMG_\(7001 + i).jpg")) }
        write("Rent agreement for the flat in Saket. The deposit is two months rent and pets are allowed.", dir.appendingPathComponent("a1.txt"))
        write("Quarterly sales figures for the Pune office, with targets for the next quarter.", dir.appendingPathComponent("b2.txt"))
        let store = makeStore()
        _ = try Scanner(store: store).scan(root: try store.root(try store.addRoot(path: dir.path))!)

        // Read without photo search first, as an existing library was.
        store.setSetting("embedModel", OllamaClient.defaultEmbedModel)          // someone who uses the model, not Sheaf's own reader
        store.setSetting("describeImages", "0")
        let plain = await AIConfig.makeClient(store: store)
        #expect(plain.pictureModel == nil)
        #expect(await Indexer(store: store, ai: plain).indexPending().failed == 0)
        store.setSetting("vectorsModel", OllamaClient.vectorsTag(plain.embedModel))
        let vectors = try store.fileVectors().map(\.vector)

        // Turning it on reads no document again and moves no text vector.
        store.setSetting("describeImages", "1")
        let ai = await AIConfig.makeClient(store: store)
        #expect(ai.pictureModel == OllamaClient.pictureModel && ai.embedModel == OllamaClient.pictureModel)
        #expect(await AIConfig.reconcileVectors(store: store, client: ai) == 0)

        // Stopped after one photo, it carries on with the rest.
        var asked = 0
        #expect(await Indexer(store: store, ai: ai).readPictures(isCancelled: { asked += 1; return asked > 1 }) == 1)
        #expect(await Indexer(store: store, ai: ai).readPictures() == 3)
        #expect(await Indexer(store: store, ai: ai).readPictures() == 0)
        #expect(try store.fileVectors().map(\.vector) == vectors)

        let engine = SemanticSearch(store: store, ai: ai)
        for (q, want) in [("an old steam train", "IMG_7001.jpg"), ("yellow sunflower", "IMG_7002.jpg"), ("a slice of pizza", "IMG_7003.jpg"), ("हाथी", "IMG_7004.jpg")] {
            let hit = try await engine.search(q).first
            #expect(hit?.file.name == want && hit?.weak == false, "\(q) found \(hit?.file.name ?? "nothing")")
        }
        let deposit = try await engine.search("deposit for the rented flat").first
        #expect(deposit?.file.name == "a1.txt" && deposit?.foundBy.contains(.text) == true && deposit?.foundBy.contains(.photo) == false)
        #expect(try await engine.search("yellow sunflower").first?.foundBy == [.photo])      // Apple's labels are not text in the file
        #expect(try await engine.search("IMG_7003").first?.foundBy.contains(.text) == true)   // the name counts as text
        // Questions are answered from text, so photos stay out of them.
        #expect(try await !engine.search("yellow sunflower", pictures: false).contains { $0.why.contains("what the photo shows") })
    }
}

@Test func onlyApplesLabelsGiveWayToThePictureModel() {
    #expect(SemanticSearch.onlyLabels("Shows: animal, fish, water"))
    #expect(!SemanticSearch.onlyLabels("Shows: document\nPaid by card at the counter"))   // it has words of its own
    #expect(!SemanticSearch.onlyLabels("A blue fish swims past a reef.\nShows: animal, fish"))
}

@Test func whatAPhotoIsSaidToShowIsNotItsText() {
    #expect(SemanticSearch.ownWords("Shows: fruit, boat").isEmpty)
    #expect(SemanticSearch.ownWords("Boats full of fruit.\nShows: fruit, boat").isEmpty)
    #expect(SemanticSearch.ownWords("A till receipt.\nShows: document\nPaid by card\nat the counter") == "Paid by card\nat the counter")
}
#endif
