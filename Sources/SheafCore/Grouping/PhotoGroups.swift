import Foundation

/// Sorts loose photos into collections by what they show ("Bird Photos"), after the documents have been grouped. Collections
/// that are mostly documents are not touched, and neither is any photo whose place the user chose.
extension ClusterEngine {
    /// A photo collection the user named. Its photos stay together under that name when the rest is grouped again.
    struct NamedPhotos { let label: String, description: String, rationale: String, ids: [Int64] }

    /// Folder names that say nothing about the photos in them. Photos in any other small folder ("Goa 2024") were sorted by the
    /// user already.
    static func saysNothing(folder name: String) -> Bool {
        let bare = name.lowercased().replacingOccurrences(of: "[^\\p{L}]+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        let plain: Set<String> = ["", "photo", "photos", "image", "images", "img", "picture", "pictures", "pics", "camera", "camera roll", "camera uploads", "dcim",
            "apple", "canon", "whatsapp", "whatsapp images", "whatsapp image", "media", "download", "downloads", "desktop", "documents", "files", "misc", "other",
            "new folder", "untitled folder", "unsorted", "saved pictures", "temp", "library", "export", "exports", "backup"]
        return plain.contains(bare)
    }

    func isPicture(_ f: FileRecord) -> Bool { TextExtractor.isImage(path: f.path, uti: f.uti) }

    /// Photo collections the user named: mostly pictures, under a name they typed.
    func namedPhotos(_ clusters: [Cluster], files: [Int64: FileRecord]) -> [NamedPhotos] {
        let typed = Set((store.setting("userLabels") ?? "").split(separator: "\n").map(String.init))
        return clusters.compactMap { c in
            let known = c.memberIDs.compactMap { files[$0] }
            guard typed.contains(c.label.lowercased()), !known.isEmpty, known.filter(isPicture).count * 10 >= known.count * 7 else { return nil }
            return NamedPhotos(label: c.label, description: c.description, rationale: c.rationale, ids: known.map(\.id))
        }
    }

    /// The photos that may be sorted: read, looked at, not a screenshot or a page of text, not placed by the user, and not in a
    /// folder the user made for them.
    func loosePhotos(files: [Int64: FileRecord], vectors: [Int64: [Float]]) throws -> [Int64] {
        let pinned = try store.placedByHand(), roots = Set(try store.roots().map(\.path))
        let inDataset = Set(ClusterEngine.datasets(files: files.values.map { ($0.id, $0.path) }, roots: roots).values.flatMap { $0 })
        func folder(_ f: FileRecord) -> String { (f.path as NSString).deletingLastPathComponent }
        let held = Dictionary(grouping: files.values, by: folder).mapValues(\.count)
        return files.values.filter { f in
            guard vectors[f.id] != nil, isPicture(f), !pinned.contains(f.id), !inDataset.contains(f.id) else { return false }
            let dir = folder(f), n = held[dir] ?? 0
            if !roots.contains(dir), (2...60).contains(n), !ClusterEngine.saysNothing(folder: (dir as NSString).lastPathComponent) { return false }
            // Only the Mac's labels and the words in the photo itself: a description written by a model is not a page of text.
            let page = (try? store.excerpt(fileID: f.id, maxChars: 3000)) ?? ""
            let shows = page.components(separatedBy: "\n").first { $0.hasPrefix("Shows: ") }
            let own = shows == nil && f.extractMethod != "vision" ? page : SemanticSearch.ownWords(page)
            let text = [shows, own].compactMap { $0 }.joined(separator: "\n")
            let kind = ImageKind.classify(name: f.name, ext: f.ext, text: text, header: ImageKind.header(path: f.path))
            guard kind == .photo || (kind == .illustration && ["jpg", "jpeg", "heic", "heif"].contains(f.ext.lowercased())) else { return false }
            // A photographed ticket or certificate goes with its papers.
            return DocKind.guess(name: f.name, text: text).map(DocKind.shelf).map { ["photo", "portrait photo"].contains($0) } ?? true
        }.map(\.id).sorted()
    }

    /// Puts loose photos into collections by what they show and saves the change. Other collections keep their rows. Does nothing
    /// until the picture model has looked at some photos: then it returns nil, and otherwise how many photos changed place.
    @discardableResult
    func placePhotos(named: [NamedPhotos]) async throws -> Int? {
        guard ProcessInfo.processInfo.environment["SHEAF_PHOTO_THEMES"] != "0" else { return nil }
        let tag = OllamaClient.pictureTag(ai.pictureModel ?? OllamaClient.pictureModel)
        guard !(try store.pictureRows(tag: tag)).isEmpty, let phrases = await PhotoThemes.phrases(store: store, ai: ai) else { return nil }
        let key = photoGroupsKey()
        // Everything below is read and written without waiting, so a change the user makes meanwhile is not lost.
        let vectors = Dictionary(uniqueKeysWithValues: try store.pictureRows(tag: tag).map { ($0.fileID, VectorMath.decode($0.vector)) })
            .filter { $0.value.count == phrases[0].count }
        let files = Dictionary(uniqueKeysWithValues: try store.files().filter { $0.status == .indexed && !$0.missing }.map { ($0.id, $0) })
        let pictures = Set(files.values.filter(isPicture).map(\.id)), among = try store.filedAmongDocuments(pictures: pictures)
        let ofNamed = Set(named.flatMap(\.ids)), stay = Set(try store.held().keys).subtracting(ofNamed)      // in a collection of the person's that is not one of photos
        let loose = try loosePhotos(files: files, vectors: vectors).filter { !among.contains($0) && !stay.contains($0) }
        var subjects: [Int64: [(name: String, score: Float)]] = [:]
        for id in loose { subjects[id] = PhotoThemes.ranked(vectors[id]!, phrases: phrases) }

        // Photos in a collection the user named stay there, and new ones like most of them join.
        var standing: [String: String] = [:], place: [Int64: (label: String, score: Float, sure: Bool)] = [:]
        let pinned = try store.placedByHand()
        for n in named {
            let mine = n.ids.filter { subjects[$0] != nil }
            for id in n.ids where files[id] != nil && !pinned.contains(id) { place[id] = (n.label, subjects[id]?.first?.score ?? 0, true) }
            let of = Dictionary(grouping: mine.compactMap { subjects[$0]!.first }.filter { !$0.name.isEmpty && $0.score >= PhotoThemes.floor }, by: \.name).mapValues(\.count)
            if let top = of.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), top.value * 10 >= n.ids.count * 7, standing[top.key] == nil { standing[top.key] = n.label }
        }
        for (id, t) in PhotoThemes.sort(subjects.filter { place[$0.key] == nil }, standing: Set(standing.keys)) {
            place[id] = (standing[t.name] ?? t.name, t.score, t.sure)
        }
        let moved = try store.sortPhotos(place, loose: Set(loose), named: named.map { ($0.label, $0.description, $0.rationale) },
                                         pictures: pictures)
        store.setSetting("photosSorted", key)
        return moved
    }

    /// Changes whenever photos were looked at since they were last sorted, so the app knows to sort them.
    func photoGroupsKey() -> String { store.pictureKey(tag: OllamaClient.pictureTag(ai.pictureModel ?? OllamaClient.pictureModel)) + "-themes1" }
    public var photosNeedSorting: Bool {
        let key = photoGroupsKey()
        return !key.contains("-0-0-0") && store.setting("photosSorted") != key
    }

    /// Sorts photos on their own, once they have been looked at. Document collections stay exactly as they are; photo collections
    /// that were broken up are named again.
    @discardableResult
    public func groupPhotos() async throws -> Int {
        let files = Dictionary(uniqueKeysWithValues: try store.files().filter { $0.status == .indexed }.map { ($0.id, $0) })
        let moved = try await placePhotos(named: namedPhotos(try store.clusters(), files: files)) ?? 0
        if moved > 0 { try await nameUnnamed() }
        return moved
    }
}

extension Store {
    /// Pictures in a collection that is mostly documents. They stay with them.
    func filedAmongDocuments(pictures: Set<Int64>) throws -> Set<Int64> {
        var members: [Int64: [Int64]] = [:]
        for r in try db.query("SELECT cluster_id, file_id FROM cluster_members") { members[r["cluster_id"].int!, default: []].append(r["file_id"].int!) }
        return Set(members.values.filter { m in m.filter(pictures.contains).count * 2 <= m.count }.joined()).intersection(pictures)
    }

    /// Writes where photos go. `place` holds a collection name for each photo that has one; the other `loose` photos leave a
    /// photo collection only when it is being broken up. Returns how many photos changed place.
    func sortPhotos(_ place: [Int64: (label: String, score: Float, sure: Bool)], loose: Set<Int64>,
                    named: [(label: String, description: String, rationale: String)], pictures: Set<Int64>) throws -> Int {
        var changed = 0
        try db.transaction {
            try rememberPlacesOfMissing()
            var label: [Int64: String] = [:], members: [Int64: Set<Int64>] = [:], home: [Int64: Int64] = [:]
            for r in try db.query("SELECT id, label FROM clusters ORDER BY id") { label[r["id"].int!] = r["label"].string ?? "" }
            for r in try db.query("SELECT cluster_id, file_id FROM cluster_members") {
                members[r["cluster_id"].int!, default: []].insert(r["file_id"].int!); home[r["file_id"].int!] = r["cluster_id"].int!
            }
            // A collection that is mostly documents keeps the pictures in it.
            let ofPhotos = Set(members.filter { m in m.value.filter(pictures.contains).count * 2 > m.value.count }.keys)
            let typed = Set((setting("userLabels") ?? "").split(separator: "\n").map(String.init))
            let mine = Dictionary(named.map { ($0.label.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
            var target: [String: Int64] = [:], broken = Set<Int64>(), count: [String: Int] = [:]
            for p in place.values { count[p.label, default: 0] += 1 }
            func collection(_ name: String) throws -> Int64 {
                if let id = target[name] { return id }
                var use = name, n = 2
                while let id = label.first(where: { $0.value.caseInsensitiveCompare(use) == .orderedSame })?.key {
                    // The same name on a collection of documents, or typed by the user for something else: a second one.
                    if members[id]?.isEmpty != false || ofPhotos.contains(id), mine[name.lowercased()] != nil || !typed.contains(use.lowercased()) { target[name] = id; return id }
                    use = "\(name) \(n)"; n += 1
                }
                let own = mine[name.lowercased()], about = "Photos Sheaf put together by what they show."
                let id = try db.run("INSERT INTO clusters(label, description, rationale, created_at) VALUES(?,?,?,?)",
                                    [.text(use), .text(own?.description ?? about), .text(own?.rationale ?? "Grouped by what the photos show."), .double(Store.now)])
                label[id] = use; members[id] = []; target[name] = id
                return id
            }
            for (file, p) in place.sorted(by: { $0.key < $1.key }) {
                if let h = home[file], !ofPhotos.contains(h) { continue }
                let to = try collection(p.label)
                if home[file] != to {
                    if let h = home[file] { broken.insert(h); members[h]?.remove(file) }
                    members[to, default: []].insert(file); home[file] = to; changed += 1
                }
                try db.run("DELETE FROM cluster_members WHERE file_id=?", [.int(file)])
                try db.run("INSERT INTO cluster_members(cluster_id, file_id, score, tier) VALUES(?,?,?,?)",
                           [.int(to), .int(file), .double(Double(p.score)), .int(p.sure ? 0 : 1)])
            }
            // What is left of a pile that was broken up has nothing in common: those photos stand on their own.
            let kept = Set(target.values)
            for (id, name) in label where !kept.contains(id) && ofPhotos.contains(id) && (broken.contains(id) || (PhotoThemes.isTheme(name) && !typed.contains(name.lowercased()))) {
                for file in members[id] ?? [] where loose.contains(file) && place[file] == nil {
                    try db.run("DELETE FROM cluster_members WHERE file_id=?", [.int(file)]); members[id]?.remove(file); changed += 1
                }
                if !typed.contains(name.lowercased()) { try db.run("UPDATE clusters SET label='', description='', rationale='' WHERE id=?", [.int(id)]) }
            }
            // Photos that no longer belong to the subject they were filed under.
            for id in kept {
                for file in members[id] ?? [] where loose.contains(file) && place[file] == nil {
                    try db.run("DELETE FROM cluster_members WHERE file_id=?", [.int(file)]); changed += 1
                }
            }
            // One file left behind is not a collection.
            for id in broken where !kept.contains(id) && !typed.contains((label[id] ?? "").lowercased()) && (members[id]?.count ?? 0) < 2 {
                try db.run("DELETE FROM cluster_members WHERE cluster_id=?", [.int(id)])
            }
            try db.run("DELETE FROM clusters WHERE id NOT IN (SELECT cluster_id FROM cluster_members)")
        }
        return changed
    }
}
