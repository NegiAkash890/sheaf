import Foundation

/// Names made without a writing model: the kind of paper, or the words a collection's files share. A new library has them as soon
/// as its files are read, and a writing model puts better ones in their place when there is one.
extension Store {
    /// The collections that still carry a plain name, by lower-case name, because regrouping makes new rows for the same collections.
    public func plainLabels() -> Set<String> {
        Set((setting("plainLabels") ?? "").split(separator: "\n").map(String.init))
    }
    /// `label` replaces `old` on a collection. It is noted when no model wrote it, and `old` is forgotten.
    func notePlainLabel(_ label: String, plain: Bool, insteadOf old: String) {
        var all = plainLabels()
        let before = all
        all.remove(old.lowercased())
        if plain, !label.isEmpty { all.insert(label.lowercased()) } else { all.remove(label.lowercased()) }
        if all != before { setSetting("plainLabels", all.sorted().joined(separator: "\n")) }
    }
    /// The same for many new names at once.
    func notePlainLabels(_ labels: [String]) {
        let before = plainLabels(), all = before.union(labels.filter { !$0.isEmpty }.map { $0.lowercased() })
        if all != before { setSetting("plainLabels", all.sorted().joined(separator: "\n")) }
    }
    /// Gives a collection a better name than the plain one it had. Its colour and logo stay.
    func replacePlainName(_ id: Int64, was old: String, label: String, description: String, rationale: String) throws {
        try nameCluster(id, label: label, description: description, rationale: rationale)
        if !old.isEmpty, old.caseInsensitiveCompare(label) != .orderedSame {
            // Files placed by hand follow the collection to its new name.
            try db.run("UPDATE pins SET label=? WHERE label=?", [.text(label), .text(old)])
            carryLook(from: old, to: label)
        }
    }
}

extension ClusterEngine {
    /// Collections a writing model could name: the ones without a name, and the ones with a plain one.
    public func waitingForNames() -> [Cluster] {
        let plain = plainNames ? [] : store.plainLabels()
        let typed = Set((store.setting("userLabels") ?? "").split(separator: "\n").map(String.init))
        return ((try? store.clusters()) ?? []).filter { c in
            c.label.isEmpty || (plain.contains(c.label.lowercased()) && !typed.contains(c.label.lowercased()))
        }
    }

    /// A name no model was asked for. What kind of paper most of the files are says it best; otherwise the words they share.
    func plainName(members: [FileRecord], sharedEntities: [String]) -> (String, String, String) {
        let kinds = memberKinds(members), ids = members.map(\.id)
        let kind = ClusterEngine.kindLabel(ids, kinds: kinds)
        let shared = sharedEntities.filter { s in !ownerNames.contains { $0.caseInsensitiveCompare(s) == .orderedSame } }
        let words = try? keywordName(members: members, sharedEntities: shared)
        if kind != "Related Files" { return (kind, words?.1 ?? "", words?.2 ?? "") }
        let good = words.map { ClusterEngine.isUseful($0.0, places: []) && ClusterEngine.isTrue($0.0, ids: ids, kinds: kinds) } ?? false
        // What they plainly are ("Wedding"), then the words they share, a proper name first ("Bluefin Coffee").
        // Two words that happen to be on many pages ("Pain Heel") make way for a common name sooner than a proper name does.
        let proper = words.map { w in shared.first.map { w.0.localizedCaseInsensitiveContains($0) } ?? false } ?? false
        if let common = commonName(members: members, loosely: !good || !proper) { return (common, words?.1 ?? "", words?.2 ?? "") }
        if let words, good { return words }
        return (kind, words?.1 ?? "", words?.2 ?? "")
    }
}

/// Two names for one file, from two writing models, for the person to choose between.
public struct NameChoice: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let fileName: String
    /// Who wrote each, in the order they are shown. The order changes from file to file, so nobody is always on the left.
    public let first: (writer: Writer, name: String), second: (writer: Writer, name: String)
    public static func == (a: NameChoice, b: NameChoice) -> Bool { a.id == b.id && a.first.name == b.first.name && a.second.name == b.second.name }

    /// Nil when there is nothing to choose: a name is missing, or both wrote the same.
    public init?(id: Int64, fileName: String, _ a: (Writer, String?), _ b: (Writer, String?)) {
        func bare(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        guard let x = a.1, let y = b.1, !bare(x).isEmpty, !bare(y).isEmpty, bare(x) != bare(y) else { return nil }
        self.id = id; self.fileName = fileName
        let swap = id % 2 == 0
        first = swap ? (b.0, y) : (a.0, x)
        second = swap ? (a.0, x) : (b.0, y)
    }
    public func name(by w: Writer) -> String? { first.writer == w ? first.name : second.writer == w ? second.name : nil }

    /// Who was picked more often. Nil when nothing was picked, or it came out even.
    public static func winner(_ picks: [Writer]) -> Writer? {
        let counts = Dictionary(grouping: picks, by: { $0 }).mapValues(\.count)
        guard let top = counts.max(by: { $0.value < $1.value }), counts.values.filter({ $0 == top.value }).count == 1 else { return nil }
        return top.key
    }
}

/// Lets two writing models name a few of the person's own files. Nothing is saved, and no file is renamed.
public struct NameComparison: Sendable {
    let store: Store
    public init(store: Store) { self.store = store }

    /// Files worth asking about: read, with words in them, and called something that does not say what they are.
    /// One from each kind first, so it is not five receipts.
    public func candidates(limit: Int = 12) -> [FileRecord] {
        let people = store.personWords()
        let all = ((try? store.files()) ?? []).filter { $0.status == .indexed && !$0.missing && $0.extractMethod != "metadata" && $0.extractMethod != "labels" }
            .filter { !ClearNames.isClear($0.name, people: people) }
            .sorted { ($0.mtime, $1.id) > ($1.mtime, $0.id) }
        var byKind: [String: [FileRecord]] = [:], order: [String] = []
        for f in all {
            let text = (try? store.excerpt(fileID: f.id, maxChars: 600)) ?? ""
            // Too little to go on names nothing well, whoever writes it.
            guard text.count >= 80 else { continue }
            let k = DocKind.guess(name: f.name, text: text) ?? f.ext.lowercased()
            if byKind[k] == nil { order.append(k) }
            byKind[k, default: []].append(f)
        }
        var out: [FileRecord] = [], round = 0
        while out.count < limit, order.contains(where: { byKind[$0]!.count > round }) {
            for k in order where out.count < limit && byKind[k]!.count > round { out.append(byKind[k]![round]) }
            round += 1
        }
        return out
    }

    /// `a` names all the files before `b` starts: two models taking turns would push each other out of memory on a small Mac.
    /// Stops once there are `wanted` files with two different names.
    public func run(_ a: (writer: Writer, ai: OllamaClient), _ b: (writer: Writer, ai: OllamaClient), wanted: Int = 5,
                    progress: @escaping @Sendable (Double) -> Void = { _ in }, isCancelled: @escaping @Sendable () -> Bool = { false }) async -> [NameChoice] {
        let files = candidates()
        guard !files.isEmpty else { return [] }
        func indexer(_ ai: OllamaClient) -> Indexer {
            let i = Indexer(store: store, ai: ai), engine = ClusterEngine(store: store, ai: ai)
            i.owners = engine.ownerNames; i.ownerPeople = engine.ownerPeople; i.issuerBook = engine.issuerBook()
            return i
        }
        let one = indexer(a.ai), two = indexer(b.ai)
        var names: [(FileRecord, String)] = [], out: [NameChoice] = []
        for (n, f) in files.enumerated() {
            if isCancelled() { return [] }
            if let p = try? await one.proposeName(f) { names.append((f, p.name)) }
            progress(0.5 * Double(n + 1) / Double(files.count))
        }
        for (n, item) in names.enumerated() {
            if isCancelled() || out.count >= wanted { break }
            let other = try? await two.proposeName(item.0)
            if let c = NameChoice(id: item.0.id, fileName: item.0.name, (a.writer, item.1), (b.writer, other?.name)) { out.append(c) }
            progress(0.5 + 0.5 * Double(n + 1) / Double(names.count))
        }
        progress(1)
        return out
    }
}
