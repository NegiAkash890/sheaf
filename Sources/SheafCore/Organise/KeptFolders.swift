import Foundation

/// The folders Sheaf filled for the person. They approved every move into them, so each is a collection of its own, the way it stands
/// on the disk: the folders in it are its chapters, and its files are in no other collection.
struct KeptFolders: Codable, Equatable {
    struct Home: Codable, Equatable {
        /// The name of its collection.
        var label: String
        /// The change that filled it last.
        var tx: Int64
        /// For a folder that was there before: only the files Sheaf put into it. Nil for one Sheaf made, where everything counts.
        var only: Set<Int64>?
        /// Where each file stood the last time, seen from this folder. Only a file that is new or was moved is placed again, so what the
        /// person changes in the collection later stays changed.
        var at: [Int64: String] = [:]
    }
    /// The last change that was looked at.
    var through: Int64 = 0
    var homes: [String: Home] = [:]
}

extension Store {
    static let keptFoldersKey = "keptFolders"
    func keptFolders() -> KeptFolders {
        guard let d = setting(Store.keptFoldersKey)?.data(using: .utf8) else { return KeptFolders() }
        return (try? JSONDecoder().decode(KeptFolders.self, from: d)) ?? KeptFolders()
    }
    private func saveKeptFolders(_ k: KeptFolders) {
        if let d = try? JSONEncoder().encode(k) { setSetting(Store.keptFoldersKey, String(decoding: d, as: UTF8.self)) }
    }
    /// A collection has another name now. Its folder keeps the one it has.
    func relabelKeptFolders(from old: String, to new: String) {
        var k = keptFolders()
        let mine = k.homes.filter { $0.value.label.caseInsensitiveCompare(old) == .orderedSame }.map(\.key)
        guard !mine.isEmpty, !new.isEmpty else { return }
        for h in mine { k.homes[h]?.label = new }
        saveKeptFolders(k)
    }
    /// The files that are in a collection because of the folder they are in.
    public func inKeptFolder(_ id: Int64) -> Bool {
        ((try? db.query("SELECT 1 FROM pins WHERE file_id=? AND folder=1", [.int(id)]).isEmpty) ?? true) == false
    }

    private static func parent(_ p: String) -> String { (p as NSString).deletingLastPathComponent }
    /// The nearest of `homes` that `dir` is or is in.
    private static func home(of dir: String, in homes: Set<String>) -> String? {
        var d = dir
        while d.count > 1 { if homes.contains(d) { return d }; let up = parent(d); if up.count >= d.count { return nil }; d = up }
        return nil
    }
    /// "Payslips/2024" for a folder two levels into `home`, and nothing for `home` itself.
    private static func inside(_ dir: String, _ home: String) -> String {
        dir.split(separator: "/").dropFirst(home.split(separator: "/").count).joined(separator: "/")
    }

    /// Brings the collections in line with the folders Sheaf filled: after files were organised or put back, when files come and go in
    /// those folders, and once for everything organised with an earlier version. What the person said about a file in Sheaf itself
    /// comes first. Nothing on the disk changes. True when a collection changed.
    @discardableResult
    public func followKeptFolders() throws -> Bool {
        try db.transaction {
            var k = keptFolders()
            let was = k
            try takeUpOrganised(&k)
            guard !k.homes.isEmpty else {
                if k != was { saveKeptFolders(k) }
                return false
            }
            let changed = try placeAsOnDisk(&k)
            if k != was { saveKeptFolders(k) }
            return changed
        }
    }

    /// Finds the folders that were filled since the last look, in the log of changes.
    private func takeUpOrganised(_ k: inout KeptFolders) throws {
        let new = try db.query("SELECT id, plan_id, state FROM transactions WHERE id>? ORDER BY id", [.int(k.through)])
        guard !new.isEmpty else { return }
        let roots = Set(try self.roots().map(\.path)), typed = Set((setting("userLabels") ?? "").split(separator: "\n").map(String.init))
        for t in new {
            guard let tx = t["id"].int, let state = t["state"].string, state != "applying" else { break }
            k.through = tx
            guard state == "applied" || state == "rolled_back_partial" else { continue }
            let log = try db.query("SELECT op, file_id, src, dst FROM journal WHERE tx_id=? AND state='done' ORDER BY seq", [.int(tx)])
            let made = Set(log.filter { $0["op"].string == "mkdir" }.compactMap { $0["dst"].string })
            var labels: [String: String] = [:]
            for r in try db.query("SELECT folder, group_label FROM plan_folders WHERE plan_id=? AND ifnull(group_label,'')<>''", [t["plan_id"]]) {
                if let f = r["folder"].string, let l = r["group_label"].string { labels[f] = l }
            }
            let chapters = Dictionary(chapterPlaces().map { ($0.folder, $0) }, uniquingKeysWith: { a, _ in a })
            var filled: [String: (label: String, files: Set<Int64>)] = [:]
            for m in log where m["op"].string == "move" {
                guard let id = m["file_id"].int, let src = m["src"].string, let dst = m["dst"].string, case let dir = Store.parent(dst),
                      dir != Store.parent(src) else { continue }         // only another name
                let home: String, label: String
                if let planned = Store.home(of: dir, in: Set(labels.keys)) { home = planned; label = labels[planned] ?? "" }
                else if let c = chapters[dir] { home = c.home; label = c.label }
                else if made.contains(dir) {
                    var top = dir
                    while made.contains(Store.parent(top)) { top = Store.parent(top) }
                    home = top; label = (top as NSString).lastPathComponent
                } else { continue }
                guard !label.isEmpty, !roots.contains(home) else { continue }
                filled[home, default: (label, [])].files.insert(id)
            }
            for (home, f) in filled {
                var label = f.label
                // Given another name in Sheaf since then.
                var now: [String: Int] = [:]
                for id in f.files {
                    if let l = try db.query("SELECT c.label l FROM cluster_members m JOIN clusters c ON c.id=m.cluster_id WHERE m.file_id=?", [.int(id)]).first?["l"].string, !l.isEmpty { now[l, default: 0] += 1 }
                }
                if let top = now.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), top.value * 2 > f.files.count, typed.contains(top.key.lowercased()) { label = top.key }
                let before = k.homes[home]
                let whole = made.contains(home) || (before != nil && before?.only == nil)
                k.homes[home] = KeptFolders.Home(label: label, tx: tx, only: whole ? nil : (before?.only ?? []).union(f.files),
                                                 at: before?.label.caseInsensitiveCompare(label) == .orderedSame ? before?.at ?? [:] : [:])
            }
        }
    }

    private func placeAsOnDisk(_ k: inout KeptFolders) throws -> Bool {
        struct Here { let id: Int64, dir: String, ready: Bool }
        var dirs: [String: [Here]] = [:], dirOf: [Int64: String] = [:]
        try db.each("SELECT id, path, status, missing FROM files") { r in
            let id = r.int(0), dir = Store.parent(r.text(1))
            dirs[dir, default: []].append(Here(id: id, dir: dir, ready: r.text(2) == "indexed" && r.int(3) == 0))
            dirOf[id] = dir
        }
        func under(_ homes: Set<String>) -> [String: [Here]] {
            var out: [String: [Here]] = [:]
            for (dir, list) in dirs { if let h = Store.home(of: dir, in: homes) { out[h, default: []] += list } }
            return out
        }
        // A folder that was renamed or moved in Finder: its files went along, and stand in it as before. Not one whose change was
        // undone: those files went back where they came from, and are let go of below.
        let roots = Set(try self.roots().map(\.path))
        var now = under(Set(k.homes.keys))
        for (home, h) in k.homes where now[home] == nil && !FileManager.default.fileExists(atPath: home) {
            guard try db.query("SELECT state s FROM transactions WHERE id=?", [.int(h.tx)]).first?["s"].string == "applied" else { continue }
            var bases: [String: Int] = [:]
            for (id, rel) in h.at {
                guard let dir = dirOf[id] else { continue }
                if rel.isEmpty { bases[dir, default: 0] += 1 } else if dir.hasSuffix("/" + rel) { bases[String(dir.dropLast(rel.count + 1)), default: 0] += 1 }
            }
            guard let to = bases.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), to.value >= 2, to.value * 2 > h.at.count, !roots.contains(to.key),
                  k.homes[to.key] == nil, (to.key as NSString).lastPathComponent == (home as NSString).lastPathComponent
                    || Store.parent(to.key) == Store.parent(home) else { continue }
            k.homes[home] = nil
            k.homes[to.key] = h
        }
        now = under(Set(k.homes.keys))

        var pins: [Int64: (label: String, folder: Bool)] = [:]
        for r in try db.query("SELECT file_id, label, folder FROM pins WHERE folder<2") { pins[r["file_id"].int!] = (r["label"].string ?? "", r["folder"].int == 1) }
        let places = Dictionary(chapterPlaces().map { ($0.folder, $0) }, uniquingKeysWith: { a, _ in a })
        func same(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }
        var changed = false
        // What leaves one folder may be in another by now, so all leave before any arrives.
        for (home, h) in k.homes {
            let here = Set((now[home] ?? []).filter { h.only?.contains($0.id) ?? true }.map(\.id))
            let gone = h.at.keys.filter { !here.contains($0) }
            guard !gone.isEmpty else { continue }
            var book = chapterBook(h.label)
            for id in gone {
                k.homes[home]?.at[id] = nil
                if let p = pins[id], p.folder, same(p.label, h.label) { try db.run("DELETE FROM pins WHERE file_id=? AND folder=1", [.int(id)]); pins[id] = nil }
                if pins[id].map({ !same($0.label, h.label) }) ?? true { book.placed[id] = nil }
                changed = true
            }
            saveChapterBook(book, for: h.label)
            if now[home] == nil, !FileManager.default.fileExists(atPath: home) { k.homes[home] = nil }
        }
        for home in k.homes.keys.sorted() {
            guard var h = k.homes[home] else { continue }
            let here = (now[home] ?? []).filter { $0.ready && (h.only?.contains($0.id) ?? true) }
            let new = here.filter { h.at[$0.id] != Store.inside($0.dir, home) }.sorted { $0.id < $1.id }
            guard !new.isEmpty else { continue }
            var book = chapterBook(h.label)
            let plain = book.isEmpty && !here.contains { $0.dir != home }          // no chapters, on the disk or in Sheaf
            for f in new {
                let rel = Store.inside(f.dir, home)
                h.at[f.id] = rel
                changed = true
                if let p = pins[f.id], !p.folder { if !same(p.label, h.label) { continue } }           // the person put it elsewhere
                else {
                    try db.run("INSERT INTO pins(file_id, label, folder) VALUES(?,?,1) ON CONFLICT(file_id) DO UPDATE SET label=excluded.label, folder=1",
                               [.int(f.id), .text(h.label)])
                    pins[f.id] = (h.label, true)
                }
                // What stands beside the folders goes by what it says, if it says anything.
                guard !rel.isEmpty else { book.placed[f.id] = nil; continue }
                if let p = places[f.dir], same(p.label, h.label) { book.placed[f.id] = p.path }
                else { book.placed[f.id] = rel.split(separator: "/").map(String.init) }
            }
            if plain { book.plan.settled = true }          // one folder without folders in it is shown as one
            else if book.plan == Arrangement(), let by = try divided(here.map { ($0.id, $0.dir) }, home: home) { book.plan.by = by }
            saveChapterBook(book, for: h.label)
            rememberUserLabel(h.label)
            k.homes[home] = h
        }
        return try gatherPinned() || changed
    }

    /// How a folder was divided, when its folders say so ("Payslips", "Offer Letters"): a paper that comes later finds its chapter by it.
    private func divided(_ files: [(id: Int64, dir: String)], home: String) throws -> Facet? {
        var chapter: [Int64: String] = [:]
        for f in files { if let c = Store.inside(f.dir, home).split(separator: "/").first { chapter[f.id] = String(c) } }
        guard chapter.count >= 3, Set(chapter.values).count >= 2 else { return nil }
        let facts = facts(of: try chapter.keys.sorted().prefix(200).compactMap { try file($0) })
        for facet in Facet.allCases {
            let right = facts.filter { id, says in says[facet].map { Store.folderName($0).caseInsensitiveCompare(chapter[id] ?? "") == .orderedSame } ?? false }.count
            if right * 10 >= facts.count * 7 { return facet }
        }
        return nil
    }

    /// Files held by their folder that are still in another collection, or in none, go to their own.
    private func gatherPinned() throws -> Bool {
        let astray = try db.query("""
            SELECT p.file_id f, p.label l FROM pins p JOIN files x ON x.id=p.file_id
            LEFT JOIN cluster_members m ON m.file_id=p.file_id LEFT JOIN clusters c ON c.id=m.cluster_id
            WHERE p.folder=1 AND p.label<>'' AND x.missing=0 AND x.status='indexed' AND (c.label IS NULL OR c.label<>p.label COLLATE NOCASE)
            ORDER BY p.file_id
            """)
        guard !astray.isEmpty else { return false }
        var ids: [String: Int64] = [:]
        for r in astray {
            guard let f = r["f"].int, let label = r["l"].string else { continue }
            if ids[label.lowercased()] == nil {
                ids[label.lowercased()] = try db.query("SELECT id FROM clusters WHERE label=? COLLATE NOCASE", [.text(label)]).first?["id"].int
                    ?? db.run("INSERT INTO clusters(label, description, rationale, created_at) VALUES(?, '', 'You created this group.', ?)", [.text(label), .double(Store.now)])
            }
            guard let to = ids[label.lowercased()] else { continue }
            try db.run("DELETE FROM cluster_members WHERE file_id=?", [.int(f)])
            try db.run("INSERT INTO cluster_members(cluster_id, file_id, score) VALUES(?,?,0)", [.int(to), .int(f)])
        }
        try db.run("DELETE FROM clusters WHERE id NOT IN (SELECT cluster_id FROM cluster_members)")
        return true
    }
}
