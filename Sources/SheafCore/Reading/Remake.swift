import Foundation

/// Another reader for a library that was read already. The text of every passage is in the library, so only its vectors are made again:
/// no file is opened, no scan is read off a picture, no name is looked for anew. With Sheaf's own reader this takes seconds.
extension Indexer {
    /// Whether the vectors in the library were made by another reader than the one in use.
    public static func isStale(_ store: Store, for ai: OllamaClient) -> Bool {
        // Libraries from before this was written down were made with the model that was chosen, or with Nomic.
        let recorded = (store.setting("vectorsModel") ?? store.setting("embedModel") ?? "nomic-embed-text").replacingOccurrences(of: ":latest", with: "")
        return recorded != OllamaClient.vectorsTag(ai.embedModel)
    }

    /// Remembers which reader was chosen. A library from before it was written down who made its vectors gets that written down first, or
    /// the new one would be taken for the one that made them.
    public static func choose(_ model: String, in store: Store) {
        if store.setting("vectorsModel") == nil, ((try? store.counts().indexed) ?? 0) > 0 {
            store.setSetting("vectorsModel", OllamaClient.vectorsTag(store.setting("embedModel") ?? "nomic-embed-text"))
        }
        store.setSetting("embedModel", model)
    }

    /// Makes the vector of every passage and every file again. Safe to stop: the library then still says who made the old ones, and the
    /// next time begins anew. Returns how many files were done.
    @discardableResult
    public func remakeVectors(progress: @escaping (Int, Int) -> Void = { _, _ in }, isCancelled: @escaping () -> Bool = { false }) async throws -> Int {
        _ = title(name: "", path: "", rootID: 0)          // asks for the folders now: nothing may be asked for in the middle of a read
        let ids = try store.db.query("SELECT id FROM files WHERE status='indexed' ORDER BY id").compactMap { $0["id"].int }
        var done = 0
        let size = ai.readsByItself ? 200 : 12
        for from in stride(from: 0, to: ids.count, by: size) {
            if isCancelled() { return done }
            let part = Array(ids[from..<min(from + size, ids.count)])
            let list = part.map(String.init).joined(separator: ",")
            var rows: [(id: Int64, file: Int64, text: String)] = [], titles: [String?] = []
            try store.db.each("""
                SELECT c.id, c.file_id, c.text, f.extract_method, f.name, f.path, f.root_id FROM chunks c JOIN files f ON f.id=c.file_id WHERE c.file_id IN (\(list)) ORDER BY c.file_id, c.idx
                """, []) { r in
                // A file nobody can look into is known by its name, without its ending and its marks.
                let nameOnly = r.text(3) == "metadata"
                rows.append((r.int(0), r.int(1), nameOnly ? Indexer.label(for: r.text(4)) : r.text(2)))
                titles.append(nameOnly ? nil : title(name: r.text(4), path: r.text(5), rootID: r.int(6)))
            }
            let vectors = try await ai.embed(rows.map(\.text), kind: .document, titles: titles)
            guard vectors.count == rows.count else { throw AIError("The reader gave back too few answers") }
            var ofFile: [Int64: (texts: [String], vectors: [[Float]], title: String?)] = [:]
            for (i, r) in rows.enumerated() { ofFile[r.file, default: ([], [], titles[i])].texts.append(r.text); ofFile[r.file]?.vectors.append(vectors[i]) }
            try store.db.transaction {
                for (r, v) in zip(rows, vectors) { try store.db.run("UPDATE chunks SET vector=? WHERE id=?", [.blob(VectorMath.pack(v)), .int(r.id)]) }
                for (f, vs) in ofFile {
                    try store.db.run("UPDATE files SET vector=?, analyzed_at=? WHERE id=?", [.blob(VectorMath.pack(whole(vs.texts, vs.vectors, title: vs.title))), .double(Store.now), .int(f)])
                    try store.db.run("DELETE FROM cluster_vectors WHERE file_id=?", [.int(f)])
                }
            }
            done += part.count
            progress(done, ids.count)
        }
        store.setSetting("vectorsModel", OllamaClient.vectorsTag(ai.embedModel))
        // How alike two files have to be is a matter of who read them.
        store.forgetSetting("similarityThreshold")
        store.forgetVectors()
        SemanticSearch.PassageCache.shared.forget(store)
        return done
    }

    /// The name of a file as words.
    static func label(for name: String) -> String {
        let l = (name as NSString).deletingPathExtension.replacingOccurrences(of: "[_\\-.]+", with: " ", options: .regularExpression)
        return l.isEmpty ? name : l
    }
}
