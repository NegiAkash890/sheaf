import Foundation

/// What the screens of the Mac app show beside their lists, for a window to show as well. See WindowService.
extension LocalService {
    func aboutScreens(_ what: String, _ a: Ask) async throws -> [String: Any]? {
        switch what {
        case "loose":
            let taken = Set(try store.clusters().filter { !$0.label.isEmpty && $0.memberIDs.count > 1 }.flatMap { $0.memberIDs })
            return ["files": try store.files(rootID: scope).filter { $0.status == .indexed && !$0.missing && !taken.contains($0.id) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.prefix(3000).map(short)]
        case "scope":
            // The folder every screen shows. Nothing chosen shows them all.
            let id = a.maybe("folder")
            scope = try id.flatMap { try store.root($0) }?.id
            return try state()
        case "words":
            // All the words in a file, for a look at it.
            var left = 60_000, out: [String] = []
            for p in store.pageTexts(fileID: try a.number("file")) where left > 0 { out.append(String(p.text.prefix(left))); left -= p.text.count }
            return ["text": out.joined(separator: "\n\n")]
        case "dismiss":
            // "No, it is fine where it is."
            guard let c = try store.clusters().first(where: { $0.id == (try? a.number("collection")) }) else { throw Refused(why: "That collection is not there any more.") }
            return try await alone { try store.dismissSuggestion(fileID: try a.number("file"), label: c.label); return [:] }
        case "life":
            let files = try store.files(rootID: scope).filter { !$0.missing }
            return ["entries": try store.lifeEntries(files: files, collections: try store.clusters()).map { ["file": $0.id, "name": $0.name, "path": $0.path, "collection": $0.collection ?? "", "kind": $0.kind ?? ""] as [String: Any] }]
        case "overview": return try overview(scope)
        case "names":
            // The names worth showing, as People lists them: people, places, or organisations.
            let type = a.a["type"] as? String ?? "person"
            return ["names": try names().filter { $0.type == type }.prefix(400).map { ["id": $0.id, "name": $0.name, "type": $0.type, "files": $0.files.count] as [String: Any] }]
        case "named":
            // One name: the files that mention it, each with the line it is on, and the names that stand beside it.
            let id = try a.number("name"), all = try names()
            guard let me = all.first(where: { $0.id == id }) else {
                // Not one of the sure ones, but a file says it.
                guard let e = try store.entityNames()[id] else { throw Refused(why: "That name is not there any more.") }
                let ids = Array(try store.entityIndex()[id] ?? [])
                return try told(id: id, name: e, type: try store.entityTypes()[id] ?? "person", files: ids, beside: [])
            }
            let mine = Set(me.files)
            let beside = all.filter { $0.id != id }.map { ($0, $0.files.reduce(0) { $0 + (mine.contains($1) ? 1 : 0) }) }.filter { $0.1 >= 2 }.sorted { $0.1 > $1.1 }.prefix(3).map { $0.0 }
            return try told(id: id, name: me.name, type: me.type, files: me.files, beside: Array(beside))
        case "checks":
            // What the papers of one collection say about each other.
            guard let c = try store.clusters().first(where: { $0.id == (try? a.number("collection")) }) else { throw Refused(why: "That collection is not there any more.") }
            let ids = Array(c.memberIDs.prefix(40))
            func end(_ p: Passage) -> [String: Any] { ["file": p.fileID, "page": p.page, "line": p.line, "from": p.start, "length": p.length] }
            return ["checks": PassageChecks.load(store: store, fileIDs: ids).map { k in
                ["id": k.id, "verdict": k.verdict.rawValue, "title": k.title, "detail": k.detail, "evidence": k.evidence.map(end),
                 "links": k.links.map { ["kind": $0.kind.rawValue, "why": $0.why, "a": end($0.a), "b": end($0.b)] as [String: Any] }] as [String: Any]
            }]
        case "stamp":
            // The logo on a collection's cover. Without one, Sheaf chooses again.
            guard let c = try store.clusters().first(where: { $0.id == (try? a.number("collection")) }) else { throw Refused(why: "That collection is not there any more.") }
            return try await alone { store.setStamp((a.a["stamp"] as? String).flatMap { BookStamp(rawValue: $0) }, for: c.label); return try state() }
        case "stamps": return ["stamps": BookStamp.allCases.map { ["stamp": $0.rawValue, "title": $0.title] }]
        case "highlight":
            // One kind of file lit up: in which collections it is, and how often. Without a kind: which kinds there are.
            guard let kind = a.a["kind"] as? String, let exts = QueryFilters.fileKinds.first(where: { $0.label == kind })?.exts else { return ["kinds": QueryFilters.fileKinds.map(\.label)] }
            let lit = Set(try store.files(rootID: scope).filter { exts.contains($0.ext.lowercased()) && !$0.missing }.map(\.id))
            var books: [[String: Any]] = [], placed = Set<Int64>()
            for c in try store.clusters() where !c.label.isEmpty && c.memberIDs.count > 1 {
                let mine = lit.intersection(c.memberIDs)
                if !mine.isEmpty { books.append(["collection": c.id, "files": mine.count]); placed.formUnion(mine) }
            }
            return ["books": books, "loose": lit.subtracting(placed).count]
        case "steps":
            // The first steps of somebody new, ticked by doing them.
            if let s = (a.a["finish"] as? String).flatMap(FirstStep.init) { store.finish(s) }
            let s = store.firstSteps()
            return ["done": FirstStep.allCases.filter { s.done.contains($0) }.map(\.rawValue), "next": s.next?.rawValue ?? "", "all": FirstStep.allCases.count, "established": s.established,
                    "easy": FirstSteps.easyToOrganise(try store.clusters(), paths: Dictionary(uniqueKeysWithValues: try store.files().map { ($0.id, $0.path) }), limit: 1).first?.id ?? 0]
        case "letDecide": return try await alone { try store.unpin(fileIDs: a.numbers("files")); return try state() }
        #if PORTABLE
        case "windowModel":
            WindowModel.shared.set(ready: a.flag("ready")) { [weak self] q in self?.tell(q) }
            return [:]
        case "wrote":
            WindowModel.shared.wrote(Int(try a.number("n")), a.a["text"] as? String)
            return [:]
        #endif
        default: return nil
        }
    }

    private func told(id: Int64, name: String, type: String, files ids: [Int64], beside: [NameChecker.Candidate]) throws -> [String: Any] {
        let files = try store.files(ids: ids).values.filter { !$0.missing }.sorted { max($0.ctime, $0.mtime) > max($1.ctime, $1.mtime) }
        let lines = store.mentionLines(of: name, in: files.prefix(200).map { $0.id })
        var home: [Int64: Int64] = [:]
        for c in try store.clusters() where !c.label.isEmpty && c.memberIDs.count > 1 { for f in c.memberIDs where home[f] == nil { home[f] = c.id } }
        return ["id": id, "name": name, "type": type, "beside": beside.map { ["id": $0.id, "name": $0.name, "type": $0.type] as [String: Any] },
                "files": files.map { f -> [String: Any] in
                    var o = short(f)
                    if let c = home[f.id] { o["collection"] = c }
                    if let l = lines[f.id] { o["before"] = l.before; o["match"] = l.match; o["after"] = l.after }
                    return o
                }]
    }

    /// The names Sheaf is sure of, the most mentioned first. Kept until something changes.
    func names() throws -> [NameChecker.Candidate] {
        if let kept = keptNames { return kept }
        let here = Set(try store.files().filter { !$0.missing }.map { $0.id }), types = try store.entityTypes(), called = try store.entityNames(), kinds: Set<String> = ["person", "place", "organisation"]
        var all: [NameChecker.Candidate] = []
        for (e, ids) in try store.entityIndex() {
            guard let t = types[e], kinds.contains(t), let n = called[e] else { continue }
            let f = Array(ids).filter { here.contains($0) }
            if !f.isEmpty { all.append(NameChecker.Candidate(id: e, name: n, type: t, files: f)) }
        }
        let sure = NameChecker.confident(all, store: store).sorted { $0.files.count != $1.files.count ? $0.files.count > $1.files.count : $0.name < $1.name }
        keptNames = sure
        return sure
    }

    private func overview(_ root: Int64?) throws -> [String: Any] {
        let files = try store.files(rootID: root).filter { !$0.missing }, m = store.metrics()
        var kinds: [(String, Int, Int64)] = QueryFilters.fileKinds.map { ($0.label, 0, 0) } + [("Other", 0, 0)]
        for f in files {
            let e = (f.name as NSString).pathExtension.lowercased()
            let i = QueryFilters.fileKinds.firstIndex { $0.exts.contains(e) } ?? kinds.count - 1
            kinds[i].1 += 1; kinds[i].2 += f.size
        }
        let cal = Calendar(identifier: .gregorian), now = Date()
        let first = cal.date(byAdding: .month, value: -11, to: cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? now) ?? now
        var months = [Int](repeating: 0, count: 12), older = 0
        for f in files {
            let d = Date(timeIntervalSince1970: f.mtime)
            if d < first { older += 1 } else { let n = cal.dateComponents([.month], from: first, to: d).month ?? 0; months[max(0, min(11, n))] += 1 }
        }
        let books = try store.clusters().filter { !$0.label.isEmpty && $0.memberIDs.count > 1 }
        return ["files": files.count, "searchable": files.filter { $0.status == .indexed }.count, "waiting": files.filter { $0.status == .pending }.count, "failed": files.filter { $0.status == .failed }.count,
                "new": m.newThisWeek, "changes": m.undoableChanges, "freed": m.freedBytes, "sorted": Set(books.flatMap { $0.memberIDs }).count,
                "kinds": kinds.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.map { ["name": $0.0, "files": $0.1, "size": $0.2] as [String: Any] },
                "newest": files.sorted { max($0.ctime, $0.mtime) > max($1.ctime, $1.mtime) }.prefix(6).map(short),
                "months": months, "from": Int(first.timeIntervalSince1970), "older": older,
                "facts": m.nameCounts]
    }
}
