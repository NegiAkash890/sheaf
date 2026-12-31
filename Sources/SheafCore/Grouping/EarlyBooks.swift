import Foundation

/// The first books for someone new, long before everything has been read. Two kinds, one after the other:
/// from what papers say they are, which needs no AI and so comes while the AI is still being downloaded; and, when there were none of
/// those, from the files read so far. Nothing of them is kept but what the person did with them: the collections made at the end are
/// the same as if these had never been there.
public final class EarlyBooks: @unchecked Sendable {
    private let store: Store
    private let ai: OllamaClient
    /// Nothing has been read and there are no collections yet.
    public let isNew: Bool
    private var next = 40
    /// How many files the books made from papers hold, while those are the ones on the shelf.
    private var inPapers = 0
    /// Set while the collections in the library are early ones.
    static let mark = "earlyBooks"

    public init(store: Store, ai: OllamaClient) {
        self.store = store
        self.ai = ai
        isNew = EarlyBooks.nothingRead(store) && ((try? store.clusters().isEmpty) ?? false)
    }
    private static func nothingRead(_ store: Store) -> Bool { ((try? store.counts().indexed) ?? 1) == 0 }

    /// Files that are read in a moment: no pictures, and no PDF so large that it is likely a scan.
    static func isQuick(_ f: FileRecord) -> Bool {
        !TextExtractor.isImage(path: f.path, uti: f.uti) && f.size < (f.ext.lowercased() == "pdf" ? 500_000 : 5_000_000)
    }

    /// The first books within a few seconds, before anything is given to the AI: from the names of the files at once, then from the
    /// words in the newest files that are quick to read. What is read here is kept and not read again. `found` is called when there
    /// are books to show. Meanwhile the AI is being loaded, so none of this makes anyone wait longer.
    public func quickly(seconds: Double? = nil, isCancelled: @escaping () -> Bool = { false }, found: () async -> Void) async {
        guard isNew else { return }
        let ai = self.ai
        // Sheaf's own reader is ready at once, and has read the first files before anyone could look at these books.
        let seconds = seconds ?? (ai.readsByItself ? 0.3 : 3)
        if !ai.readsByItself { Task.detached { _ = try? await ai.embed(["ready"], kind: .query) } }
        if EarlyBooks.fromPapers(store: store) { await found() }
        let end = Date().addingTimeInterval(seconds)
        await Indexer(store: store, ai: ai).readAhead(only: EarlyBooks.isQuick, isCancelled: { isCancelled() || Date() > end })
        if !isCancelled(), EarlyBooks.fromPapers(store: store) { await found() }
        inPapers = Set(((try? store.clusters()) ?? []).flatMap(\.memberIDs)).count
    }

    /// Makes books from the files read so far, after 40 of them, then 160, 640 and so on. True when there are new ones to show.
    /// Books made from papers stay until twice as many files have been read as they hold, or the shelf would get emptier.
    public func make(from touched: [Int64]) async -> Bool {
        guard isNew, touched.count >= next, touched.count >= inPapers * 2 else { return false }
        if inPapers > 0 {
            // Once the person has done something with them, they are left alone.
            guard ((try? store.pins().isEmpty) ?? false), (store.setting("userLabels") ?? "").isEmpty,
                  (try? store.replaceClusters([])) != nil else { return false }
            inPapers = 0
        }
        next = max(next, touched.count) * 4
        let engine = ClusterEngine(store: store, ai: ai)
        engine.plainNames = true
        do {
            try RelationshipEngine(store: store).update(fileIDs: touched.sorted())
            try await engine.recluster()
            store.setSetting(EarlyBooks.mark, "1")
            return true
        } catch { return false }
    }

    /// Books of papers that say what they are (payslips, marksheets) and of papers that belong to one job, trip or home, from the words
    /// on their first page. Needs no AI. True when there are new ones to show.
    public static func fromPapers(store: Store) -> Bool {
        guard nothingRead(store) else { return false }
        let early = store.setting(mark) == "1"
        guard early || ((try? store.clusters().isEmpty) ?? false) else { return false }
        // Once the person has done something with them, they are left alone.
        guard ((try? store.pins().isEmpty) ?? false), (store.setting("userLabels") ?? "").isEmpty else { return false }
        let files = ((try? store.files()) ?? []).filter { !$0.missing }
        let pages = store.firstPages(maxChars: 1500)
        var kinds: [Int64: String] = [:], contexts: [Int64: FilingContext] = [:]
        for f in files {
            let page = pages[f.id] ?? ""
            guard let k = DocKind.sure(name: f.name, text: page).map(DocKind.shelf), !DocKind.topical.contains(k), k != "software" else { continue }
            kinds[f.id] = k
            if !page.isEmpty { contexts[f.id] = FilingContext(kind: k, name: f.name, page: page) }
        }
        var out: [(label: String, description: String, rationale: String, members: [(Int64, Double)])] = []
        var used = Set<String>()
        func add(_ title: String, _ why: String, _ ids: [Int64]) {
            let name = PathSafety.sanitizeComponent(title)
            guard !name.isEmpty, used.insert(name.lowercased()).inserted else { return }
            out.append((name, why, why, ids.sorted().map { ($0, 0.0) }))
        }
        var placed = Set<Int64>()
        for g in FilingContext.groups(contexts, kinds: kinds, excluding: []) {
            guard let c = contexts[g[0]] else { continue }
            add(c.title, c.reason, g)
            placed.formUnion(g)
        }
        let rest = Dictionary(grouping: kinds.filter { !placed.contains($0.key) }, by: { $0.value }).mapValues { $0.map(\.key) }
        for (kind, ids) in rest.sorted(by: { ($0.value.count, $1.key) > ($1.value.count, $0.key) }) where ids.count >= 3 {
            if let title = ClusterEngine.kindNames[kind] { add(title, "These papers say they are the same kind.", ids) }
        }
        guard !out.isEmpty, (try? store.replaceClusters(out)) != nil else { return false }
        store.setSetting(mark, "1")
        return true
    }

    /// Before the real ones are made: takes the given names away, so nothing of the early ones is carried over. True when there were
    /// any; the ties are then to be worked out again for every file. Early ones stay while files in them wait to be read.
    public func clear() throws -> Bool {
        guard store.setting(EarlyBooks.mark) == "1", try store.waitingInCollections().ready.isEmpty else { return false }
        try ClusterEngine(store: store, ai: ai).dropGivenNames()
        store.forgetSetting(EarlyBooks.mark)
        return true
    }
}
