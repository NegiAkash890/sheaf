import Foundation

/// A better name for one file, for the person to take, change or leave.
public struct NameIdea: Identifiable, Sendable, Equatable {
    public let id: Int64
    public let oldName: String
    /// Without its ending.
    public var name: String
    /// It comes from what the file says. When not, it is only the collection and a number.
    public let told: Bool
    public init(id: Int64, oldName: String, name: String, told: Bool) { self.id = id; self.oldName = oldName; self.name = name; self.told = told }
}

/// Names for the files of a collection that are called "Screenshot 2026-12-30 at 11.02.31" or "IMG_4831".
public struct ClearerNames {
    let store: Store
    public init(store: Store) { self.store = store }

    /// Whether a name says nothing at all, not even a little ("Screenshot 2026-12-30 at 11.02", "IMG_4831", "Scan 14").
    public static func saysNothing(_ fileName: String) -> Bool {
        let stem = (fileName as NSString).deletingPathExtension
        guard NameGrounding.mostlyLatin(stem) else { return false }
        return !stem.split(whereSeparator: { !$0.isLetter }).contains { part in
            let w = part.lowercased()
            return w.count >= 3 && !ClearNames.filler.contains(w) && !Indexer.emptyNameWords.contains(w) && w.contains { "aeiouy".contains($0) }
        }
    }

    /// Files whose names say nothing, and that Sheaf can say something about: pictures, and what it has read.
    public static func waiting(_ files: [FileRecord]) -> [FileRecord] {
        files.filter { !$0.missing && $0.status == .indexed && ($0.extractMethod != "metadata" || Copies.pictures.contains($0.ext.lowercased())) && saysNothing($0.name) }
    }

    /// What a picture of a screen is of: the line on it that reads most like a heading. Nil when nothing does.
    static func heading(_ text: String) -> String? {
        let skip: Set<String> = ["search", "home", "back", "next", "cancel", "done", "ok", "skip", "menu", "login", "log in", "sign in", "sign up", "share", "close", "edit", "save",
                                 "settings", "more", "see all", "view all", "continue", "submit", "new", "profile", "notifications", "get started", "learn more", "read more"]
        let bar: Set<String> = ["file", "edit", "view", "history", "bookmarks", "window", "help", "tools", "tab", "profiles", "insert", "format", "go", "selection", "run", "terminal"]
        var best: (name: String, score: Double)?
        for (i, raw) in text.components(separatedBy: "\n").filter({ !$0.hasPrefix("Shows:") }).prefix(30).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "•·-–—*<>|:;,.›‹←→\"“”()[]"))), low = line.lowercased()
            let words = line.split(separator: " ").map(String.init), letters = line.filter(\.isLetter).count, solid = line.filter { !$0.isWhitespace }.count
            guard (4...60).contains(line.count), (1...8).contains(words.count), letters >= 4, Double(letters) >= Double(solid) * 0.7, !skip.contains(low),
                  !low.contains("@"), !low.contains("http"), !low.contains("www."), low.range(of: "\\.(com|in|org|net|io|app|ai|co)\\b", options: .regularExpression) == nil,
                  words.filter({ bar.contains($0.lowercased()) }).count < 3 else { continue }
            let telling = words.filter { w in let c = w.lowercased().filter(\.isLetter); return c.count >= 3 && !ClearNames.filler.contains(c) }
            guard !telling.isEmpty else { continue }
            var s = -Double(i) * 0.12
            s += (2...6).contains(words.count) ? 3 : words.count == 1 ? 1 : 0
            if line.first?.isUppercase == true { s += 1 }
            if words.allSatisfy({ $0.first?.isUppercase ?? false || $0.count <= 3 }) { s += 0.7 }
            if line.contains(where: \.isNumber) { s -= 0.7 }
            // The end of a sentence is no heading.
            if raw.hasSuffix(".") || raw.hasSuffix(",") { s -= 1.5 }
            if best.map({ s > $0.score }) ?? true { best = (line, s) }
        }
        guard let b = best, b.score > 0.4 else { return nil }
        let clean = PathSafety.sanitizeComponent(Indexer.tidyName(PathSafety.spaced(b.name)))
        return clean.isEmpty ? nil : clean
    }

    /// A name for each file, in the order they were made, so that numbered ones follow the story. `label` is the name of the collection.
    /// With `ai` the writing model is asked first; what it says about a file is kept and not asked again.
    public func ideas(for files: [FileRecord], label: String, ai: OllamaClient?, progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in },
                      isCancelled: @escaping @Sendable () -> Bool = { false }) async -> [NameIdea] {
        let files = files.sorted { ($0.ctime > 0 ? min($0.ctime, $0.mtime) : $0.mtime, $0.id) < ($1.ctime > 0 ? min($1.ctime, $1.mtime) : $1.mtime, $1.id) }
        let indexer = Indexer(store: store, ai: ai ?? OllamaClient())
        if let ai { let e = ClusterEngine(store: store, ai: ai); indexer.owners = e.ownerNames; indexer.ownerPeople = e.ownerPeople; indexer.issuerBook = e.issuerBook() }
        var out: [NameIdea] = [], used: [String: Int] = [:], numbered = 0
        for (n, f) in files.enumerated() {
            if isCancelled() { break }
            progress(n, files.count)
            let stem = (f.name as NSString).deletingPathExtension
            var name = f.suggestedName.flatMap { $0.isEmpty || $0.caseInsensitiveCompare(stem) == .orderedSame ? nil : $0 }
            if name == nil, ai != nil, let p = try? await indexer.proposeName(f) {
                name = p.name
                try? store.saveSuggestedName(fileID: f.id, p.name, source: p.source == "labels" ? nil : p.source, values: p.values)
            }
            if name == nil {
                let text = (try? store.excerpt(fileID: f.id, maxChars: 2500)) ?? ""
                if case .name(let l) = Indexer.labelOnly(text) { name = l } else if Copies.pictures.contains(f.ext.lowercased()) { name = ClearerNames.heading(text) }
            }
            var base = PathSafety.sanitizeComponent(name ?? ""), told = !base.isEmpty
            if !label.isEmpty, told, !base.contains(" "), !label.localizedCaseInsensitiveContains(base) { base = PathSafety.sanitizeComponent("\(label) \(base)") }
            if base.isEmpty {
                numbered += 1; told = false
                let what = ImageKind.classify(name: f.name, ext: f.ext, text: "", header: .init()) == .screenshot ? " Screen" : ""
                base = PathSafety.sanitizeComponent("\(label.isEmpty ? "File" : label)\(what) \(numbered)")
            }
            // Two screens with one heading are told apart by a number.
            let k = used[base.lowercased(), default: 0] + 1
            used[base.lowercased()] = k
            out.append(NameIdea(id: f.id, oldName: f.name, name: k == 1 ? base : "\(base) \(k)", told: told))
        }
        progress(files.count, files.count)
        return out
    }
}

extension FileOperator {
    /// Gives files other names where they are. Every one is written down like a move, so History puts the old name back.
    /// Names come without an ending; the file keeps its own. One result for each added folder the files are in.
    public func rename(_ names: [(fileID: Int64, name: String)]) throws -> [ApplyResult] {
        var byRoot: [Int64: [(fileID: Int64, src: String, dst: String, reason: String)]] = [:], order: [Int64] = [], claimed = Set<String>()
        for n in names {
            guard let f = try store.file(n.fileID), !f.missing else { continue }
            let dir = (f.path as NSString).deletingLastPathComponent, ext = (f.name as NSString).pathExtension
            let base = PathSafety.sanitizeComponent(n.name)
            guard !base.isEmpty else { continue }
            func path(_ k: Int) -> String { dir + "/" + (k == 1 ? base : "\(base) \(k)") + (ext.isEmpty ? "" : "." + ext) }
            var k = 1
            while path(k).lowercased() != f.path.lowercased(), claimed.contains(path(k).lowercased()) || FileManager.default.fileExists(atPath: path(k)) { k += 1 }
            guard path(k) != f.path else { continue }
            claimed.insert(path(k).lowercased())
            if byRoot[f.rootID] == nil { order.append(f.rootID) }
            byRoot[f.rootID, default: []].append((f.id, f.path, path(k), "A clearer name"))
        }
        return try order.map { root in try apply(planID: try store.createPlan(rootID: root, ops: byRoot[root]!)) }
    }
}
