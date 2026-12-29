import Foundation
import CryptoKit

public struct IndexProgress {
    public var done: Int
    public var total: Int
    public var current: String
}

public struct IndexSummary {
    public var indexed = 0
    public var failed = 0
    /// Seconds spent reading files (text extraction, OCR, hashing) and embedding them.
    public var readSeconds = 0.0
    /// Seconds the vision model spent describing pictures.
    public var lookSeconds = 0.0
    public var embedSeconds = 0.0
    public var slowest: [(name: String, seconds: Double)] = []
    public var reusedCopies = 0
    public var nameOnly = 0
    public var touched: [Int64] = []
    public var firstError: String?
}

/// Incremental understanding pipeline: only files whose status is `pending`
/// (new or changed since the last scan) are processed. Read-only on disk.
public final class Indexer: @unchecked Sendable {
    public let store: Store
    public let ai: OllamaClient

    /// Pictures already read and described in this run, waiting to be embedded.
    private var looked: [Int64: (ExtractedText, String?)] = [:]

    /// An image with at least this much readable text is treated as a screenshot or scan:
    /// its text already says what it is, so it is not sent to the vision model.
    static let screenshotText = 200

    public init(store: Store, ai: OllamaClient) {
        self.store = store
        self.ai = ai
    }

    /// When true, every file is summarised by the reasoning model as it is read (slow).
    /// When false (the default), files are read and embedded only; summaries are written
    /// later for the few files that need one (group representatives, files you open,
    /// files being renamed).
    /// The library owner's names, left out of names built from a recipe (see NameTemplate).
    public var owners: [String] = []
    public var ownerPeople: [String] = []
    /// Words of people's names: a file called after a person does not say what it is (see ClearNames).
    private lazy var people = store.personWords()
    /// Issuers the library shows per kind of paper (see ClusterEngine.issuerBook).
    public var issuerBook: [String: [String]] = [:]

    public var thorough: Bool { store.setting("summariseEverything") == "1" }

    static func schema(wantName: Bool) -> [String: Any] {
        var props: [String: Any] = [
            "summary": ["type": "string"],
            "document_type": ["type": "string"],
            "topics": ["type": "array", "items": ["type": "string"]],
        ]
        var required = ["summary", "document_type", "topics"]
        if wantName { props["suggested_filename"] = ["type": "string"]; required.append("suggested_filename") }
        return ["type": "object", "properties": props, "required": required]
    }

    static func system(wantName: Bool) -> String {
        """
        You analyse one file for a private, on-device file organiser. Use only the content you are given. Reply in JSON.
        - summary: one plain sentence saying what this file is and what it is about.
        - document_type: two or three words for the kind of document (your own words).
        - topics: 2 to 4 short subject phrases.
        """ + (wantName ? "\n- suggested_filename: a clear, human-friendly file name without extension, at most 6 words, based on the content." : "")
    }

    public struct Deep {
        public var summary: String
        public var docType: String
        public var topics: [String]
        public var suggestedName: String?
    }

    /// One reasoning-model call. The prompt and the requested output are kept small on
    /// purpose: generating text is the slow part of the whole pipeline.
    public func analyse(name: String, text: String, wantName: Bool) async throws -> Deep {
        let user = "File name: \(name)\n\nContent:\n\(String(text.prefix(1600)))"
        let j = try await ai.generateJSON(system: Indexer.system(wantName: wantName), user: user,
                                          schema: Indexer.schema(wantName: wantName), maxTokens: 260)
        let clean = { (v: Any?) in ((v as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let suggested = wantName
            ? (j["suggested_filename"] as? String).map(PathSafety.spaced).map(PathSafety.sanitizeComponent).flatMap { $0.isEmpty ? nil : $0 }
            : nil
        return Deep(summary: clean(j["summary"]), docType: clean(j["document_type"]),
                    topics: Array(((j["topics"] as? [String]) ?? []).prefix(4)), suggestedName: suggested)
    }

    static let renameSystem = "Name a file from its content. Say what the document is and who or what it is about: the issuer, company, place or subject, the kind of document, and the month and year when the content gives them. 2 to 6 words, Title Case, no file extension. Never include account numbers, ID numbers, phone numbers or email addresses. If the content is in another language, still write the name in English. For a table, name what the table records, not its numbers. Reply in JSON."
    static let renameShots: [(user: String, assistant: String)] = [
        ("Content:\nLIC of India. Premium due notice. Policy holder: A. Verma. Policy no 48XXXX21. Premium Rs 12,400 due 15 Aug 2026.", "{\"name\": \"LIC Premium Notice Aug 2026\"}"),
        ("Content:\nInvoice #2231 from FitZone Gym, Koramangala. Quarterly membership Jul-Sep 2026. Amount Rs 7,500. Paid by UPI.", "{\"name\": \"FitZone Gym Invoice Q3 2026\"}"),
        ("Content:\nGuest list - Ananya and Kabir wedding. Family: 42, friends: 31, office: 12. RSVP by 1 Dec.", "{\"name\": \"Ananya Kabir Wedding Guest List\"}"),
        ("Content:\ndate,amount,category,merchant\n2026-03-02,450,food,Swiggy\n2026-03-04,1200,travel,Uber", "{\"name\": \"Spending Log March 2026\"}"),
        ("Content:\nराजमा चावल बनाने की विधि\nराजमा को रात भर भिगोएँ, फिर प्याज़ टमाटर के मसाले में पकाएँ।", "{\"name\": \"Rajma Chawal Recipe\"}"),
        ("Content:\nTHE BLUE DOOR CAFE\nIndiranagar\nCappuccino 180\nCroissant 150\nTOTAL Rs. 330\n12/03/2026", "{\"name\": \"Blue Door Cafe Bill Mar 2026\"}"),
    ]
    /// Words an image classifier says about almost every picture. They name nothing.
    static let genericLabels: Set<String> = ["animal", "bird", "raptor", "plant", "flower", "recreation", "sport", "sports equipment", "outdoor",
        "grass", "land", "sky", "blue sky", "document", "printed page", "screenshot", "people", "adult", "structure", "building", "food", "vehicle", "water"]

    enum LabelOnly: Equatable { case notLabels, nothingSpecific, name(String) }
    /// A picture whose only readable content is the labels the image classifier gave it ("Shows: animal, bird, eagle")
    /// is named from its most specific label. No model is needed, and a model does worse ("Birds Show").
    static func labelOnly(_ text: String) -> LabelOnly {
        let lines = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        guard lines.count == 1, lines[0].hasPrefix("Shows:") else { return .notLabels }
        let labels = lines[0].dropFirst(6).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let best = labels.first(where: { !genericLabels.contains($0.lowercased()) }) else { return .nothingSpecific }
        return .name(best.capitalized)
    }

    /// Makes a model's file name read like a person wrote it: spaces for hyphens, capitals for lowercase words,
    /// ALL CAPS words in Title Case, company suffixes dropped, at most six words.
    static func tidyName(_ raw: String) -> String {
        let words = raw.replacingOccurrences(of: "[-_]+", with: " ", options: .regularExpression)
            .split(separator: " ").map(String.init)
            .map { w -> String in
                let letters = w.filter { $0.isLetter }
                if letters.count > 4, w == w.uppercased() { return w.capitalized }
                if !letters.isEmpty, w == w.lowercased() { return w.prefix(1).uppercased() + w.dropFirst() }
                return w
            }
            .filter { !["pvt", "ltd", "private", "limited"].contains($0.lowercased().trimmingCharacters(in: .punctuationCharacters)) }
        return words.prefix(6).joined(separator: " ")
    }

    /// A recipe name for a file whose kind has one, using what the library has learned: issuers it knows, and the
    /// pattern and issuers you taught it by renaming. Nil means: use the free-form name.
    public func recipeName(fileName: String, page: String) async -> NameTemplate.Named? {
        guard let kind = DocKind.guess(name: fileName, text: page), NameTemplate.hasRecipe(kind) else { return nil }
        let yours = (try? store.knownIssuers(kind: kind, onlyYours: true)) ?? []
        let known = (try? store.knownIssuers(kind: kind)) ?? []
        let r = await NameTemplate.named(kind: kind, text: page, confirmed: DocKind.fromText(page) == kind, owners: owners, ownerPeople: ownerPeople,
                                         known: known, book: issuerBook[kind] ?? [], trusted: yours, style: store.nameStyle(kind: kind)) { system, user, schema in
            try await self.ai.generateJSON(system: system, user: user, schema: schema, maxTokens: 80)
        }
        if let i = r?.values[.issuer] { try? store.recordIssuer(kind: kind, name: i, source: "seen") }
        return r
    }

    /// The free-form name for a file's text (one model call), without saving it. Your latest renames of files
    /// without a recipe go in as examples, after the built-in ones, so names follow your way of writing them.
    public func freeFormName(text: String, fileName: String = "") async throws -> String? {
        let body = text.components(separatedBy: "\n").filter { !$0.hasPrefix("Shows:") }.joined(separator: "\n")
        if ai.chatModel == AppleModel.name, AppleNames.on {
            let name = try await AppleNames.name(for: body.isEmpty ? text : body, fileName: fileName, yours: store.nameExamples().map(\.name), ai: ai)
            return name.map { PathSafety.sanitizeComponent(Indexer.tidyName(PathSafety.spaced($0))) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        let yours = store.nameExamples().map { (user: "Content:\n" + $0.excerpt, assistant: "{\"name\": \"" + $0.name.replacingOccurrences(of: "\"", with: "") + "\"}") }
        let j = try await ai.generateJSON(
            system: Indexer.renameSystem, user: "Content:\n\(body.isEmpty ? text : body)",
            schema: ["type": "object", "properties": ["name": ["type": "string"]], "required": ["name"]],
            maxTokens: 40, shots: Indexer.renameShots + yours)
        let name = PathSafety.sanitizeComponent(Indexer.tidyName(PathSafety.spaced((j["name"] as? String) ?? "")))
        return name.isEmpty ? nil : name
    }

    /// Suggests a clearer file name. Pictures that only have classifier labels are named by rule; everything else gets
    /// one short call to the writing model, with worked examples, and the answer is tidied.
    @discardableResult
    public func suggestName(fileID: Int64) async throws -> Bool {
        guard let f = try store.file(fileID), f.status == .indexed, f.extractMethod != "metadata", f.suggestedName == nil else { return false }
        guard let n = try await proposeName(f) else { return false }
        if n.source == "labels" { try store.saveSuggestedName(fileID: fileID, n.name) }
        else { try store.saveSuggestedName(fileID: fileID, n.name, source: n.source, values: n.values) }
        return true
    }

    /// The name `suggestName` would save, without saving it. `source` says how it was made: from a picture's labels, by a recipe, or
    /// by the writing model.
    public func proposeName(_ f: FileRecord) async throws -> (name: String, source: String, values: String?)? {
        let text = try store.excerpt(fileID: f.id, maxChars: 900)
        guard !text.isEmpty else { return nil }
        let clear = ClearNames.isClear(f.name, people: people)
        switch Indexer.labelOnly(text) {
        case .name(let n): return clear ? nil : (PathSafety.sanitizeComponent(n), "labels", nil)
        case .nothingSpecific: return nil
        case .notLabels: break
        }
        // A kind of paper with a name recipe ("ITR AY 2024-25") is named from values read off the page; the
        // free-form name below is the fallback when the page does not give them.
        let page = (try? store.excerpt(fileID: f.id, maxChars: 3000)) ?? text
        if let r = await recipeName(fileName: f.name, page: page) { return (r.name, "recipe", r.json) }
        // A name that already says what the file is stays as it is.
        if clear { return nil }
        guard let name = try await freeFormName(text: text, fileName: f.name) else { return nil }
        // A name the file does not support is dropped: the file keeps the name it has.
        guard NameGrounding.supported(name: name, page: page, fileName: f.name, alsoKinds: ai.chatModel == AppleModel.name && AppleNames.on ? AppleNames.kindWords : []) else {
            FileHandle.standardError.write(Data("[grounding] dropped '\(name)' for \(f.name)\n".utf8))
            return nil
        }
        return (name, "model", nil)
    }

    /// Writes a summary for a file that has already been read. Uses the stored passages,
    /// so the file is not opened again. Returns false when there is nothing to summarise.
    @discardableResult
    public func deepen(fileID: Int64, wantName: Bool = false) async throws -> Bool {
        guard let f = try store.file(fileID), f.status == .indexed, f.extractMethod != "metadata" else { return false }
        if f.deep && (!wantName || f.suggestedName != nil) { return false }
        let text = try store.excerpt(fileID: fileID, maxChars: 1600)
        guard !text.isEmpty else { return false }
        let d = try await analyse(name: f.name, text: text, wantName: wantName)
        guard !d.summary.isEmpty else { throw AIError("The model returned an empty summary") }
        try store.saveDeep(fileID: fileID, summary: d.summary, docType: d.docType, topics: d.topics, suggestedName: d.suggestedName)
        return true
    }

    /// SHA-256 of the file's bytes (streamed), or nil for files too large to be worth hashing.
    static func contentHash(path: String, size: Int64) -> String? {
        guard size <= TextExtractor.maxBytes, let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        var hasher = SHA256()
        while let d = try? fh.read(upToCount: 1 << 20), !d.isEmpty { hasher.update(data: d) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public enum Outcome { case understood, reusedCopy, nameOnly }

    /// What reading one file produced, before its passages are embedded.
    enum Prepared {
        case reused
        /// Nothing readable inside: only the name is embedded.
        case nameOnly(label: String, hash: String?)
        case passages([String], analysis: Store.Analysis, method: String, hash: String?, title: String?)

        var texts: [String] {
            switch self {
            case .reused: return []
            case .nameOnly(let label, _): return [label]
            case .passages(let ps, _, _, _, _): return ps
            }
        }
        var titles: [String?] {
            switch self {
            case .passages(let ps, _, _, _, let t): return Array(repeating: t, count: ps.count)
            case .nameOnly: return [nil]
            case .reused: return []
            }
        }
    }

    /// Passages sent to the embedding model in one call. A call per file spent most of its time on
    /// request overhead for short files, so files now share calls.
    static let batchPassages = 48

    private lazy var rootPaths: [Int64: String] =
        Dictionary(((try? store.roots()) ?? []).map { ($0.id, $0.path) }, uniquingKeysWith: { a, _ in a })

    /// Words that appear in file names without saying anything about the file.
    static let emptyNameWords: Set<String> = ["img", "image", "dsc", "dscn", "pxl", "photo", "pic", "screenshot", "screen", "shot",
        "scan", "untitled", "document", "doc", "new", "copy", "of", "final", "export", "download", "file", "draft", "version", "the"]

    /// A file or folder name with separators turned into spaces, or nil when it says nothing
    /// ("IMG_4831", "untitled", "doc1", "export (3)").
    static func meaningfulName(_ s: String) -> String? {
        let spaced = s.replacingOccurrences(of: "[_\\-.()\\[\\]]+", with: " ", options: .regularExpression)
        let words = spaced.split(separator: " ").map(String.init)
        let telling = words.contains { w in
            let core = w.lowercased().trimmingCharacters(in: .decimalDigits)
            return core.count >= 3 && core.allSatisfy(\.isLetter) && !emptyNameWords.contains(core)
        }
        return telling ? words.joined(separator: " ") : nil
    }

    /// A short title given to the embedding model with each passage: the file's name and, for a file
    /// inside a subfolder, the folder it sits in. A file named "Rent receipts" in "Flat/2024" is then
    /// found by those words even when its text is thin.
    func title(for f: FileRecord) -> String? {
        // Off by default: on the benchmark folder (flat, messy names) titles changed nothing for the
        // better, and turning them on means every library is read again. Kept for testing on real folders.
        guard ProcessInfo.processInfo.environment["SHEAF_FILE_TITLES"] == "1" else { return nil }
        var parts: [String] = []
        if let t = Indexer.meaningfulName((f.name as NSString).deletingPathExtension) { parts.append(t) }
        let folder = (f.path as NSString).deletingLastPathComponent
        if let root = rootPaths[f.rootID], folder.hasPrefix(root + "/") {
            let names = folder.dropFirst(root.count + 1).split(separator: "/").compactMap { Indexer.meaningfulName(String($0)) }
            if !names.isEmpty { parts.append("(in " + names.joined(separator: " / ") + ")") }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Reads one file and splits it into passages. No embedding happens here.
    func prepare(_ f: FileRecord) async throws -> Prepared {
        // An identical copy that is already understood costs nothing to "read" again.
        let hash = Indexer.contentHash(path: f.path, size: f.size)
        if let hash, let twin = try store.indexedTwin(hash: hash, excluding: f.id) {
            try store.copyIndexed(from: twin, to: f.id)
            return .reused
        }
        let (ex, seen): (ExtractedText, String?)
        if let ready = looked.removeValue(forKey: f.id) { (ex, seen) = ready } else { (ex, seen) = await look(f) }
        // Nothing readable inside (archives, audio, installers…): only the name is embedded.
        if ex.text.isEmpty {
            let label = (f.name as NSString).deletingPathExtension
                .replacingOccurrences(of: "[_\\-.]+", with: " ", options: .regularExpression)
            return .nameOnly(label: label.isEmpty ? f.name : label, hash: hash)
        }
        // Names are found with Apple's on-device recogniser. No reasoning-model call happens here.
        let analysis = Store.Analysis(summary: seen ?? "", docType: seen == nil ? "" : "Photo", topics: [], suggestedName: nil,
                                      entities: EntityRecognizer.recognize(ex.text))
        return .passages(Chunker.chunk(ex.text), analysis: analysis, method: ex.method, hash: hash, title: title(for: f))
    }

    /// Stores a prepared file with its passage vectors.
    func save(_ f: FileRecord, _ p: Prepared, vectors: [[Float]]) async throws -> Outcome {
        switch p {
        case .reused:
            return .reusedCopy
        case .nameOnly(_, let hash):
            let empty = Store.Analysis(summary: "", docType: "", topics: [], suggestedName: nil, entities: [])
            try store.saveIndexed(fileID: f.id, analysis: empty, extractMethod: "metadata",
                                  chunks: [(text: f.name, vector: vectors[0])], fileVector: vectors[0], contentHash: hash)
            return .nameOnly
        case .passages(let ps, let analysis, let method, let hash, _):
            try store.saveIndexed(fileID: f.id, analysis: analysis, extractMethod: method,
                                  chunks: Array(zip(ps, vectors)).map { (text: $0.0, vector: $0.1) },
                                  fileVector: VectorMath.mean(vectors), contentHash: hash)
            if thorough { try await deepen(fileID: f.id) }
            return .understood
        }
    }

    @discardableResult
    public func index(file f: FileRecord) async throws -> Outcome {
        let p = try await prepare(f)
        let v = p.texts.isEmpty ? [] : try await ai.embed(p.texts, kind: .document, titles: p.titles)
        return try await save(f, p, vectors: v)
    }

    /// Makes the grouping vector of every read file that has none for the current model: the file's name,
    /// its kind of paper and the start of its text, embedded with the model's clustering instruction.
    /// One short call per batch; nothing is read from disk again. Returns how many were made.
    @discardableResult
    public func fillClusterVectors(isCancelled: @escaping () -> Bool = { false }) async -> Int {
        guard ProcessInfo.processInfo.environment["SHEAF_CLUSTER_VEC"] == "1" else { return 0 }   // measured worse on the golden set (0.74 vs 0.86): off unless asked
        let tag = OllamaClient.clusterTag(ai.embedModel)
        guard let todo = try? store.filesWithoutClusterVector(tag: tag), !todo.isEmpty else { return 0 }
        var made = 0
        for start in stride(from: 0, to: todo.count, by: 16) {
            if isCancelled() { break }
            let part = Array(todo[start..<min(start + 16, todo.count)])
            let texts = part.map { f -> String in
                let text = (try? store.excerpt(fileID: f.id, maxChars: 1200)) ?? ""
                let name = PathSafety.spaced((f.name as NSString).deletingPathExtension)
                var lines = ["File: \(name)"]
                // The kind of paper helps tell papers apart; "photo" or "software" would only make every photo
                // (or every code file) look alike.
                if let k = DocKind.guess(name: f.name, text: text), !DocKind.broadKinds.contains(k), k != "portrait photo" { lines.append("Kind: \(k)") }
                if !text.isEmpty, text != f.name { lines.append(text) }
                return lines.joined(separator: "\n")
            }
            guard let vs = try? await ai.embed(texts, kind: .clustering), vs.count == part.count else { continue }
            for (f, v) in zip(part, vs) { try? store.saveClusterVector(fileID: f.id, tag: tag, vector: v); made += 1 }
        }
        return made
    }

    /// The file's text: saved earlier if the file has not changed since, otherwise read now and saved,
    /// so exact words (and pages) are searchable even before the file is embedded.
    func read(_ f: FileRecord) -> ExtractedText {
        if let saved = store.readText(fileID: f.id, mtime: f.mtime) { return saved }
        let ex = TextExtractor.extract(path: f.path, uti: f.uti, size: f.size)
        try? store.savePages(fileID: f.id, pages: ex.text.isEmpty ? [] : ex.pages, method: ex.method, mtime: f.mtime)
        return ex
    }

    /// Reads every file whose text is not saved yet, with no model involved: text layers, documents,
    /// and text in scans and screenshots (OCR, the slow part). Run while models download, it makes
    /// words searchable at once and leaves indexing with only the embedding to do.
    @discardableResult
    public func readAhead(progress: @escaping (Int, Int, String) -> Void = { _, _, _ in },
                          isCancelled: @escaping () -> Bool = { false }) async -> Int {
        let todo = store.readable((try? store.unreadFiles()) ?? [])
        var done = 0
        for f in todo {
            if isCancelled() { break }
            progress(done, todo.count, f.name)
            _ = read(f)
            done += 1
            await Task.yield()
        }
        progress(done, todo.count, "")
        return done
    }

    /// Reads one file. A picture with little or no text in it (a photo, not a screenshot) is also
    /// labelled by Apple's on-device classifier and, when a vision model is installed, described by it,
    /// so it can be found by what it shows.
    func look(_ f: FileRecord) async -> (ExtractedText, String?) {
        let ex = read(f)
        guard ex.text.count < Indexer.screenshotText, f.size <= TextExtractor.maxBytes,
              TextExtractor.isImage(path: f.path, uti: f.uti) else { return (ex, nil) }
        // A photo that was already described, and has not changed, keeps its description: re-reading
        // after a model change should not cost another trip through the slow vision model.
        var described: String?
        if let h = Indexer.contentHash(path: f.path, size: f.size) { described = store.storedPhotoDescription(fileID: f.id, hash: h) }
        if described == nil, ai.visionModel != nil, let jpeg = TextExtractor.smallJPEG(path: f.path) { described = try? await ai.describeImage(jpeg: jpeg) }
        let labels = ProcessInfo.processInfo.environment["SHEAF_NO_PHOTO_LABELS"] == "1" ? "" : TextExtractor.imageLabels(path: f.path)
        // Text recognition on a photo often yields stray marks. Keep it only when it reads like words.
        let words = ex.text.split(whereSeparator: { !$0.isLetter }).filter { $0.count >= 4 }
        let parts = [described, labels.isEmpty ? nil : "Shows: " + labels, words.count >= 3 ? ex.text : nil].compactMap { $0 }
        guard described != nil || !labels.isEmpty else { return (ex, nil) }
        return (ExtractedText(text: parts.joined(separator: "\n"), method: described != nil ? "vision" : "labels"), described)
    }

    /// Lets the picture model look at every photo it has not seen yet, one at a time. Runs after the documents:
    /// each photo is saved as it is done, so this can stop at any point and carry on later. When the model cannot
    /// be used (an older Ollama, or not enough memory) it stops, and photos are still found by Apple's labels.
    /// Returns how many photos were looked at.
    @discardableResult
    public func readPictures(progress: @escaping (Int, Int) -> Void = { _, _ in },
                             isCancelled: @escaping () -> Bool = { false }) async -> Int {
        guard let model = ai.pictureModel else { return 0 }
        let tag = OllamaClient.pictureTag(model)
        let known = (try? store.photosWithoutVector(tag: tag)) ?? []
        let here = Set(store.readable(known.map(\.file)).map(\.id))
        let todo = known.filter { here.contains($0.file.id) }
        var made = 0, failures = 0
        for (i, item) in todo.enumerated() {
            if isCancelled() { break }
            progress(i, todo.count)
            if let copy = store.pictureVector(hash: item.hash, tag: tag) {
                try? store.savePictureVector(fileID: item.file.id, tag: tag, hash: item.hash, vector: copy); made += 1
                continue
            }
            // Moved, or sent back to the cloud, since this began: left for the next time rather than marked or downloaded.
            guard FileManager.default.fileExists(atPath: item.file.path), !Scanner.isOnlyInCloud(item.file.path) else { continue }
            guard let jpeg = TextExtractor.smallJPEG(path: item.file.path) else {
                guard FileManager.default.fileExists(atPath: item.file.path) else { continue }
                try? store.savePictureVector(fileID: item.file.id, tag: tag, hash: item.hash, vector: [])   // not a picture macOS can open: do not try again
                continue
            }
            do {
                let v = try await ai.embed(picture: jpeg)
                try store.savePictureVector(fileID: item.file.id, tag: tag, hash: item.hash, vector: v)
                made += 1; failures = 0
            } catch {
                failures += 1
                if failures >= 3 { break }
            }
        }
        progress(todo.count, todo.count)
        return made
    }

    public func indexPending(progress: @escaping (IndexProgress) -> Void = { _ in },
                             isCancelled: @escaping () -> Bool = { false }) async -> IndexSummary {
        var summary = IndexSummary()
        let pending = store.readable((try? store.pendingFiles()) ?? [])
        /// Moved to the Trash since the list was made. It stays as it was, so it is read if it is put back.
        func gone(_ f: FileRecord) -> Bool { (try? store.file(f.id))?.missing == true }
        // Pictures are looked at first, all together. On a small Mac the vision model and
        // the embedding model push each other out of memory, so alternating between them
        // for every file would reload a model each time.
        let pictures = ai.visionModel == nil ? [] : pending.filter { TextExtractor.isImage(path: $0.path, uti: $0.uti) }
        let steps = pending.count + pictures.count
        for (i, f) in pictures.enumerated() {
            if isCancelled() { break }
            if gone(f) { continue }
            progress(IndexProgress(done: i, total: steps, current: "Looking at " + f.name))
            let t0 = Date()
            looked[f.id] = await look(f)
            summary.lookSeconds += Date().timeIntervalSince(t0)
        }
        func failed(_ f: FileRecord, _ error: Error) {
            if gone(f) { return }
            summary.failed += 1
            if summary.firstError == nil { summary.firstError = "\(error)" }
            try? store.setFailed(fileID: f.id, error: "\(error)")
        }
        var next = 0
        var stopped = false
        while next < pending.count, !stopped, !isCancelled() {
            // 1. Read files until enough passages are waiting for one call to the embedding model.
            var batch: [(f: FileRecord, p: Prepared)] = []
            var waiting = 0
            while next < pending.count, waiting < Indexer.batchPassages, !isCancelled() {
                let f = pending[next]; next += 1
                if gone(f) { continue }
                progress(IndexProgress(done: pictures.count + next - 1, total: steps, current: f.name))
                let t0 = Date()
                do {
                    let p = try await prepare(f)
                    let dt = Date().timeIntervalSince(t0)
                    summary.readSeconds += dt
                    summary.slowest.append((f.name, dt))
                    batch.append((f, p)); waiting += p.texts.count
                } catch { failed(f, error) }
            }
            // 2. Embed them together, then store each file.
            let t1 = Date()
            let texts = batch.flatMap { $0.p.texts }
            let shared: [[Float]]? = texts.isEmpty ? nil : try? await ai.embed(texts, kind: .document, titles: batch.flatMap { $0.p.titles })
            var offset = 0
            for (f, p) in batch {
                let n = p.texts.count
                let range = offset..<offset + n
                offset += n
                if gone(f) { continue }
                do {
                    var v: [[Float]] = []
                    if n > 0 {
                        if let shared, shared.count == texts.count { v = Array(shared[range]) }
                        else { v = try await ai.embed(p.texts, kind: .document, titles: p.titles) }  // the shared call failed: this file alone
                    }
                    switch try await save(f, p, vectors: v) {
                    case .reusedCopy: summary.reusedCopies += 1
                    case .nameOnly: summary.nameOnly += 1
                    case .understood: break
                    }
                    summary.indexed += 1
                    summary.touched.append(f.id)
                } catch {
                    failed(f, error)
                    // If the model server is down, stop instead of failing every file.
                    if !(await ai.isRunning()) {
                        try? store.requeue(fileID: f.id)
                        stopped = true
                        break
                    }
                }
            }
            summary.embedSeconds += Date().timeIntervalSince(t1)
            if summary.slowest.count > 40 { summary.slowest = Array(summary.slowest.sorted { $0.seconds > $1.seconds }.prefix(8)) }
        }
        looked = [:]
        progress(IndexProgress(done: steps, total: steps, current: ""))
        return summary
    }
}
