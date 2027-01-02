import Foundation

/// Finds groups of related files from the relationship graph and asks the local
/// model to name groups when the catalogue and shared fields cannot name them.
public final class ClusterEngine: @unchecked Sendable {
    let store: Store
    let ai: OllamaClient
    public init(store: Store, ai: OllamaClient) { self.store = store; self.ai = ai }
    /// There is no writing model on this Mac: collections get plain names, which a model replaces later (see PlainNames).
    public var plainNames = false
    private let countsLock = NSLock()
    private var countsKept: (counts: WordCounts, files: Int)?

    /// Modularity-based community detection (local-moving phase of Louvain).
    /// Deterministic: nodes are visited in id order.
    /// How sure Sheaf is that a file belongs in its collection, worked out from the relationship graph
    /// alone (no model): `coverage` is the share of the collection's files it is linked to, and `margin`
    /// is how much more it is linked to this collection than to the next best one (silhouette-style,
    /// -1 to 1). Very weak members are kept on record but not shown.
    public enum FitTier: Int, Sendable { case strong = 0, weak = 1, veryWeak = 2 }

    /// Folder context as evidence (the "path affinity" of a relationship graph): files the user keeps in the
    /// same specific folder ("Resumes", "Salary Slips") are pulled together. Weak for big folders and none for
    /// the added folders themselves (Downloads says nothing). A folder of many look-alike subfolders (a
    /// dataset or export: obs_1/, obs_2/… each with the same files) counts as one folder.
    /// `SHEAF_FOLDER_CONTEXT=0` turns it off.
    /// Machine-made datasets (a recorder's obs_001…obs_400 folders, run_1…run_50): a folder with at least
    /// five subfolders whose names differ only in their digits. Each becomes one collection named after its
    /// outermost such folder, instead of dozens of near-identical collections. Returns folder -> files.
    public static func datasets(files: [(id: Int64, path: String)], roots: Set<String>, minFiles: Int = 20) -> [String: [Int64]] {
        guard ProcessInfo.processInfo.environment["SHEAF_DATASETS"] != "0" else { return [:] }
        func parent(_ p: String) -> String { (p as NSString).deletingLastPathComponent }
        // Every folder that holds files, and every folder above it up to its added root.
        var children: [String: Set<String>] = [:]
        // Looked at once for each folder, not for each file in it.
        let dirs = files.map { parent($0.path) }
        for start in Set(dirs) {
            var d = start
            while !roots.contains(d), d.count > 1 {
                let up = parent(d)
                children[up, default: []].insert((d as NSString).lastPathComponent)
                if roots.contains(up) { break }
                d = up
            }
        }
        var isDataset = Set<String>()
        for (dir, kids) in children {
            let shapes = Dictionary(grouping: kids, by: { $0.replacingOccurrences(of: "[0-9]+", with: "#", options: .regularExpression) })
            if shapes.contains(where: { $0.key.contains("#") && $0.value.count >= 5 }) { isDataset.insert(dir) }
        }
        guard !isDataset.isEmpty else { return [:] }
        var out: [String: [Int64]] = [:], outermost: [String: String] = [:]
        for start in Set(dirs) {
            // The outermost dataset folder below the added folder.
            var d = start
            while d.count > 1 {
                if isDataset.contains(d), !roots.contains(d) { outermost[start] = d }
                if roots.contains(d) { break }
                d = parent(d)
            }
        }
        for (f, d) in zip(files, dirs) { if let found = outermost[d] { out[found, default: []].append(f.id) } }
        return out.filter { $0.value.count >= minFiles }
    }

    /// "LICENSES AGREEMENTS" -> "Licenses Agreements"; short acronyms (IIT, PAN, IRS) stay as they are.
    static func unshout(_ label: String) -> String {
        // All lower case ("my garden notes") reads like a file name: give it capitals.
        if label == label.lowercased() { return label.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ") }
        return label.split(separator: " ").map { w -> String in
            let s = String(w)
            return s.count > 4 && s == s.uppercased() && s.contains(where: \.isLetter) ? s.capitalized : s
        }.joined(separator: " ")
    }

    /// "GOA TRIP" -> "Goa Trip" and "FOOD Recipes" -> "Food Recipes" when the files themselves do not shout these words; "PAN Card"
    /// and "EPFO Passbook" keep their capitals, because the files write them so.
    static func quiet(_ label: String, text: String) -> String {
        var count: [String: Int] = [:]
        for w in text.split(whereSeparator: { !$0.isLetter }) { count[String(w), default: 0] += 1 }
        return label.split(separator: " ").map { part -> String in
            let w = String(part)
            guard w.count >= 3, w.allSatisfy(\.isLetter), w == w.uppercased(), w != w.lowercased() else { return w }
            let shouted = count[w] ?? 0, named = count[w.capitalized] ?? 0, plain = count[w.lowercased()] ?? 0
            return (w.count == 3 ? named > shouted : shouted == 0 || named + plain > shouted) ? w.capitalized : w
        }.joined(separator: " ")
    }
    private func ownWords(_ members: [FileRecord]) -> String {
        members.prefix(12).map { $0.name + " " + ((try? store.excerpt(fileID: $0.id, maxChars: 500)) ?? "") }.joined(separator: " ")
    }

    /// A file name is not a collection name ("play.py", "hierarchy.xml").
    static func looksLikeFileName(_ label: String) -> Bool {
        label.range(of: "\\.[A-Za-z0-9]{1,5}$", options: .regularExpression) != nil && !label.contains(" ")
            || label.range(of: "\\.(py|js|ts|json|xml|html|css|md|txt|swift|java|kt|sh|yml|yaml|csv)$", options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func withFolderContext(_ edges: [Pair: Double], files: [FileRecord], roots: Set<String>) -> [Pair: Double] {
        let env = ProcessInfo.processInfo.environment
        guard env["SHEAF_FOLDER_CONTEXT"] != "0" else { return edges }
        let strength = env["SHEAF_FOLDER_W"].flatMap(Double.init) ?? 0.35
        func parent(_ p: String) -> String { (p as NSString).deletingLastPathComponent }
        // Look-alike subfolders: same parent, same set of file names, at least 5 of them.
        var byParent: [String: [String]] = [:]
        let dirs = files.map { parent($0.path) }
        for (f, d) in zip(files, dirs) { byParent[d, default: []].append(f.name) }
        var signatures: [String: [String: Int]] = [:]   // grandparent -> signature -> count
        let signature = byParent.mapValues { $0.sorted().joined(separator: "|") }
        for (dir, sig) in signature { signatures[parent(dir), default: [:]][sig, default: 0] += 1 }
        var alike: [String: String] = [:]
        for dir in byParent.keys {
            let gp = parent(dir)
            alike[dir] = (signatures[gp]?[signature[dir] ?? ""] ?? 0) >= 5 ? gp : dir
        }
        var members: [String: [Int64]] = [:], dataset = Set<String>()
        for (f, dir) in zip(files, dirs) {
            let d = alike[dir] ?? dir
            if d != dir { dataset.insert(d) }
            members[d, default: []].append(f.id)
        }
        var out = edges
        for (dir, ids) in members where ids.count >= 2 && !roots.contains(dir) {
            // A dataset of look-alike folders is one thing, however large. Otherwise smaller folders say
            // more, and past 60 files a folder is a dump, not a decision.
            guard dataset.contains(dir) ? ids.count <= 1500 : ids.count <= 60 else { continue }
            let w = dataset.contains(dir) ? strength : strength * (1 - log(Double(ids.count)) / log(61))
            guard w > 0.02 else { continue }
            let sorted = ids.sorted()
            for i in 0..<sorted.count { for j in (i + 1)..<sorted.count {
                let p = Pair(sorted[i], sorted[j])
                // Context strengthens a link the content already suggests, or adds a small one.
                out[p] = (out[p] ?? 0) + w
            } }
        }
        return out
    }

    /// Newman modularity of a partition of a weighted graph: how much more weight falls inside the parts
    /// than chance would put there. 0 means no structure; 0.3 and above is a clear split.
    static func modularity(_ parts: [[Int64]], edges: [Pair: Double]) -> Double {
        let m = edges.values.reduce(0, +)
        guard m > 0 else { return 0 }
        var part: [Int64: Int] = [:]
        for (i, p) in parts.enumerated() { for f in p { part[f] = i } }
        var inside = [Double](repeating: 0, count: parts.count), degree = [Double](repeating: 0, count: parts.count)
        for (p, w) in edges {
            guard let a = part[p.a], let b = part[p.b] else { continue }
            if a == b { inside[a] += w }
            degree[a] += w; degree[b] += w
        }
        return (0..<parts.count).reduce(0) { $0 + inside[$1] / m - pow(degree[$1] / (2 * m), 2) }
    }

    /// Split groups too big to be one idea, move files that fit another group clearly better, and grade
    /// every member. Deterministic. `SHEAF_REFINE=0` turns this off (benchmark baseline).
    public static func refine(_ groups: [[Int64]], edges: [Pair: Double], splitAbove: Int = 16, thin: Set<Int64> = [],
                              kinds: [Int64: String] = [:])
        -> (groups: [[Int64]], tier: [Int64: FitTier], margin: [Int64: Double]) {
        let env = ProcessInfo.processInfo.environment
        if env["SHEAF_REFINE"] == "0" { return (groups, [:], [:]) }
        let splitAbove = env["SHEAF_SPLIT_ABOVE"].flatMap(Int.init) ?? splitAbove
        var adj: [Int64: [Int64: Double]] = [:]
        for (p, w) in edges where w > 0 { adj[p.a, default: [:]][p.b] = w; adj[p.b, default: [:]][p.a] = w }
        // 1. A group this big is usually several ideas held together by a few shared words: look for
        //    the communities inside it.
        var parts: [[Int64]] = []
        // A smaller group is split too when it is clearly two or more tight clusters joined by a few
        // links (birds and flowers held together by "photo of a plant on a branch"): the split must have
        // high modularity and leave no part smaller than three files.
        let splitQ = env["SHEAF_SPLIT_Q"].flatMap(Double.init) ?? 0.1   // golden set: 0.71 -> 0.87 F1 in Broad
        // The links inside each group, sorted out in one go through all of them instead of one per group.
        var groupOf: [Int64: Int] = [:]
        for (i, g) in groups.enumerated() { for f in g { groupOf[f] = i } }
        var within = [[Pair: Double]](repeating: [:], count: groups.count)
        for (p, w) in edges { if let i = groupOf[p.a], groupOf[p.b] == i { within[i][p] = w } }
        for (index, g) in groups.enumerated() {
            let inner = within[index]
            if g.count > splitAbove {
                let sub = communities(nodes: g, edges: inner)
                if sub.count >= 2, (sub.map(\.count).max() ?? 0) < Int(Double(g.count) * 0.85) { parts += sub } else { parts.append(g) }
            } else if g.count >= 8, splitQ < 1 {
                let sub = communities(nodes: g, edges: inner)
                if let path = env["SHEAF_DEBUG_SPLIT"], let h = FileHandle(forWritingAtPath: path) {
                    h.seekToEndOfFile(); h.write("split? \(g.count) -> \(sub.map(\.count)) Q=\(modularity(sub, edges: inner))\n".data(using: .utf8)!); try? h.close()
                }
                if sub.count >= 2, sub.allSatisfy({ $0.count >= 3 }), modularity(sub, edges: inner) >= splitQ { parts += sub } else { parts.append(g) }
            } else {
                parts.append(g)
            }
        }
        var sets = parts.map(Set.init)
        var home: [Int64: Int] = [:]
        for (i, s) in sets.enumerated() { for f in s { home[f] = i } }
        /// How strongly a file is linked to each group it has links with: the sum and how many, from one look at its links.
        func links(_ f: Int64) -> [Int: (sum: Double, n: Int)] {
            var out: [Int: (sum: Double, n: Int)] = [:]
            for (o, w) in adj[f] ?? [:] where o != f {
                guard let h = home[o] else { continue }
                let was = out[h] ?? (0, 0)
                out[h] = (was.sum + w, was.n + 1)
            }
            return out
        }
        func mean(_ l: [Int: (sum: Double, n: Int)], _ g: Int, own: Bool) -> Double {
            let size = sets[g].count - (own ? 1 : 0)
            return size > 0 ? (l[g]?.sum ?? 0) / Double(size) : 0
        }
        // 2. One pass: a file linked clearly more (20%+) to another group moves there.
        for f in home.keys.sorted() {
            let h = home[f]!
            guard sets[h].count > 2 else { continue }
            let l = links(f)
            var best = h, bestV = mean(l, h, own: true)
            for j in l.keys.sorted() where j != h {
                let v = mean(l, j, own: false)
                if v > bestV * 1.2 { best = j; bestV = v }
            }
            if best != h { sets[h].remove(f); sets[best].insert(f); home[f] = best }
        }
        // 3. Grade every member.
        var tier: [Int64: FitTier] = [:], margin: [Int64: Double] = [:]
        for (i, s) in sets.enumerated() where s.count >= 2 {
            // The kind of paper most of the group is ("resume"): a member of that same kind is never left out.
            let kindCounts = Dictionary(grouping: s.compactMap { kinds[$0] }, by: { $0 }).mapValues(\.count)
            let mainKind = kindCounts.max(by: { $0.value < $1.value }).flatMap { $0.value * 2 >= s.count ? $0.key : nil }
            // How strongly a typical member is tied to the rest: a file far below it hangs on by a thread.
            let held = s.map { (f: $0, l: links($0)) }
            let typical = held.map { mean($0.l, i, own: true) }.sorted()[s.count / 2]
            for (f, l) in held {
                let a = mean(l, i, own: true), n = l[i]?.n ?? 0
                let rel = typical > 0 ? a / typical : 1
                var b = 0.0
                for j in l.keys where j != i { b = max(b, mean(l, j, own: false)) }
                let m = max(a, b) > 0 ? (a - b) / max(a, b) : -1
                let coverage = Double(n) / Double(s.count - 1)
                margin[f] = m
                tier[f] = m <= 0 || rel < 0.2 || (s.count >= 6 && coverage < 0.1) || thin.contains(f) ? .veryWeak
                    : (m < 0.3 || rel < 0.5 || coverage < 0.25 ? .weak : .strong)
                if let k = mainKind, kinds[f] == k, tier[f] == .veryWeak, !thin.contains(f) { tier[f] = .weak }
                // Code, licences and portraits do not belong among papers (a LICENSE file among offer letters,
                // a headshot among trip photos): a few of them in a group mostly of something else are left out.
                if let k = kinds[f], ["software", "portrait photo"].contains(k), k != mainKind,
                   Double(kindCounts[k] ?? 0) < 0.3 * Double(s.count) { tier[f] = .veryWeak }
            }
        }
        let out = sets.filter { $0.count >= 2 }.map { $0.sorted() }.sorted { $0[0] < $1[0] }
        return (out, tier, margin)
    }

    /// One collection, one thing. Every file is checked against the collection it landed in: a marksheet among ID papers, or a
    /// Form 16 among tariff petitions that use the same words, moves to the collection of its own kind. When there is none yet and
    /// two or more are looking for it, they start one, named after what set them apart. A single one with nowhere to go is left
    /// out of a collection that is clearly something else, and otherwise stays.
    /// `sure` holds only the kinds there is no doubt about; `kinds` holds every guess.
    static let jobPapers = Employer.papers
    static let taxPapers: Set<String> = ["form 16", "form 130", "tax return", "payslip"]
    /// Papers for one tax return. There is often just one of each, and one alone is no pile, so together they are.
    static let taxShelf: Set<String> = ["form 16", "form 130", "tax return", "tax statement", "tax saving proof", "salary tax certificate",
                                        "tax payment", "tax withholding", "tax assessment", "contractor tax", "investment tax"]

    static func sortByKind(_ groups: [[Int64]], kinds: [Int64: String], sure: [Int64: String]) -> (groups: [[Int64]], moved: Set<Int64>, leftOut: Set<Int64>) {
        // What a collection plainly is: six in ten of its files are of one kind.
        let main: [String?] = groups.map { g in
            let count = Dictionary(grouping: g.compactMap { kinds[$0] }, by: { $0 }).mapValues(\.count)
            guard let top = count.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), top.value * 10 >= g.count * 6 else { return nil }
            return top.key
        }
        // A pile of mixed tax papers is plainly that, though no one kind makes up most of it.
        let mixedTax: [Bool] = groups.indices.map { i in
            main[i] == nil && groups[i].filter { f in kinds[f].map { taxShelf.contains($0) } ?? false }.count * 10 >= groups[i].count * 6
        }
        var home: [String: Int] = [:]
        for i in groups.indices {
            guard let k = main[i], DocKind.ownShelf.contains(k) else { continue }
            if let h = home[k], groups[h].count >= groups[i].count { continue }
            home[k] = i
        }
        var strays: [String: [(file: Int64, from: Int)]] = [:]
        for (i, g) in groups.enumerated() {
            // An offer letter, its payslips and the experience letter are one job: they stay together.
            let job = g.filter { f in kinds[f].map { jobPapers.contains($0) } ?? false }.count * 2 >= g.count
            for f in g {
                guard let k = sure[f], DocKind.ownShelf.contains(k), k != main[i], !(job && jobPapers.contains(k)),
                      !(mixedTax[i] && taxShelf.contains(k)) else { continue }
                strays[k, default: []].append((f, i))
            }
        }
        var out = groups
        var moved = Set<Int64>(), leftOut = Set<Int64>()
        let loneTax = strays.keys.sorted().filter { taxShelf.contains($0) && home[$0] == nil && strays[$0]!.count < 2 }.map { strays[$0]![0] }
        let taxHome = groups.indices.filter { mixedTax[$0] }.max { groups[$0].count < groups[$1].count }
        for kind in strays.keys.sorted() {
            let list = strays[kind]!
            if home[kind] == nil && list.count < 2 {
                let s = list[0]
                if taxShelf.contains(kind), taxHome != nil || loneTax.count >= 2 { continue }
                if main[s.from] != nil || taxPapers.contains(kind) { leftOut.insert(s.file) }
                continue
            }
            for s in list { out[s.from].removeAll { $0 == s.file } }
            let files = list.map(\.file)
            if let h = home[kind] { out[h] = (out[h] + files).sorted() } else { out.append(files.sorted()) }
            moved.formUnion(files)
        }
        if taxHome != nil || loneTax.count >= 2 {
            for s in loneTax { out[s.from].removeAll { $0 == s.file } }
            let files = loneTax.map(\.file)
            if let h = taxHome { out[h] = (out[h] + files).sorted() } else { out.append(files.sorted()) }
            moved.formUnion(files)
        }
        return (out.filter { $0.count >= 2 }, moved, leftOut)
    }

    /// One job, one collection: at least three papers of at least two kinds from the same company ("Orbit Learning Job"). Payslips alone
    /// stay "Payslips".
    static func jobGroups(_ ids: [Int64], kinds: [Int64: String], employer: [Int64: String]) -> [[Int64]] {
        var jobs: [String: [Int64]] = [:]
        for id in ids {
            guard let company = employer[id], let kind = kinds[id], jobPapers.contains(kind) else { continue }
            jobs[company.lowercased(), default: []].append(id)
        }
        return jobs.keys.sorted().compactMap { company in
            guard let files = jobs[company], files.count >= 3,
                  Set(files.compactMap { kinds[$0] }).count >= 2 else { return nil }
            return files.sorted()
        }
    }

    static func byEmployer(_ groups: [[Int64]], kinds: [Int64: String], employer: [Int64: String]) -> (groups: [[Int64]], moved: Set<Int64>) {
        let jobs = jobGroups(groups.flatMap { $0 }, kinds: kinds, employer: employer)
        let moved = Set(jobs.joined())
        let rest = groups.map { $0.filter { !moved.contains($0) } }.filter { $0.count >= 2 }
        return (rest + jobs, moved)
    }

    /// Marksheets from school and from college are two collections once each has two. Those that do not say stay with the larger.
    static func byLevel(_ groups: [[Int64]], kinds: [Int64: String], level: [Int64: StudyLevel]) -> [[Int64]] {
        var out: [[Int64]] = []
        for g in groups {
            let studies = g.filter { f in kinds[f].map { levelled.contains($0) } ?? false }
            var parts: [StudyLevel: [Int64]] = [:]
            for f in g { if let l = level[f] { parts[l, default: []].append(f) } }
            let real = parts.filter { $0.value.count >= 2 }
            guard studies.count * 10 >= g.count * 6, real.count >= 2 else { out.append(g); continue }
            let order = StudyLevel.allCases.filter { real[$0] != nil }
            let largest = order.max { real[$0]!.count < real[$1]!.count }!
            let placed = Set(order.flatMap { real[$0]! })
            for l in order { out.append((real[l]! + (l == largest ? g.filter { !placed.contains($0) } : [])).sorted()) }
        }
        return out
    }
    static let levelled: Set<String> = ["marksheet", "degree certificate", "exam result", "admission letter"]

    /// The company at least seven in ten of these work papers are from.
    func commonEmployer(_ members: [FileRecord], kinds: [Int64: String]) -> String? {
        let work = members.filter { f in kinds[f.id].map { ClusterEngine.jobPapers.contains($0) } ?? false }
        guard work.count >= 3, work.count * 10 >= members.count * 7, Set(work.compactMap { kinds[$0.id] }).count >= 2 else { return nil }
        let names = work.compactMap { employer(of: $0.id) }
        let by = Dictionary(grouping: names, by: { $0.lowercased() })
        guard let top = by.max(by: { ($0.value.count, $1.key) < ($1.value.count, $0.key) }), top.value.count * 10 >= work.count * 7 else { return nil }
        // "Orbit Learning" rather than "ORBIT LEARNING" when any paper writes it so.
        return NameTemplate.sameSpelling(top.value).first
    }

    /// "School" when at least seven in ten of these marksheets are from school.
    func commonLevel(_ members: [FileRecord]) -> StudyLevel? {
        let levels = members.compactMap { StudyLevel.of(name: $0.name, text: (try? store.excerpt(fileID: $0.id, maxChars: 800)) ?? "") }
        guard let top = Dictionary(grouping: levels, by: { $0 }).max(by: { $0.value.count < $1.value.count }), top.value.count * 10 >= members.count * 7 else { return nil }
        return top.key
    }

    /// What a name promises. "Tickets" is only true of tickets and "Source Code" only of code; a name from the writing model that
    /// fewer than half of the files bear out is not used.
    static func isTrue(_ label: String, ids: [Int64], kinds: [Int64: String]) -> Bool {
        let l = label.lowercased()
        let kind: String
        if ["source code", "code", "code files", "scripts"].contains(l) { kind = "software" }
        else if let k = kindNames.first(where: { $0.value.lowercased() == l })?.key { kind = k }
        else { return true }
        let certificate = kind == "certificate"
        let bear = ids.filter { f in kinds[f].map { $0 == kind || (certificate && $0.contains("certificate")) } ?? false }.count
        return bear * 2 >= ids.count
    }

    /// In a collection that will be called "Photos", whatever is not a photo contradicts the name: notes, documents, and
    /// pictures of a page (a photographed marksheet).
    static func oddOnesOut(amongPictures g: [Int64], isPicture: (Int64) -> Bool, kinds: [Int64: String]) -> Set<Int64> {
        let odd = Set(g.filter { f in
            guard isPicture(f) else { return true }
            guard let k = kinds[f] else { return false }
            return k != "photo" && k != "portrait photo"
        })
        return g.count - odd.count >= 2 ? odd : []
    }

    /// How readily two piles are kept apart while files gather. 1 is the textbook value. 1.6 scored better on one Mac and worse on
    /// another (it took the flight tickets out of their trip), and on a real library people liked neither more, so it stays 1.
    /// `SHEAF_FINENESS` sets it for a comparison.
    public static var fineness: Double { ProcessInfo.processInfo.environment["SHEAF_FINENESS"].flatMap(Double.init) ?? 1 }

    /// Files gather in the pile they are most linked to, until none wants to move (the first phase of the Louvain method). The files are
    /// numbered in the order of their ids and everything is kept in lists by that number.
    public static func communities(nodes: [Int64], edges: [Pair: Double], fineness: Double = 1) -> [[Int64]] {
        let ordered = nodes.sorted()
        var number: [Int64: Int32] = [:]
        number.reserveCapacity(ordered.count)
        for (i, n) in ordered.enumerated() { number[n] = Int32(i) }
        var list: [(a: Int32, b: Int32, w: Double)] = []
        list.reserveCapacity(edges.count)
        for (p, w) in edges where w > 0 { if let a = number[p.a], let b = number[p.b] { list.append((a, b, w)) } }
        guard !list.isEmpty else { return [] }
        // In a set order, so that sums come out the same on every run.
        list.sort { ($0.a, $0.b) < ($1.a, $1.b) }
        let n = ordered.count
        var degree = [Double](repeating: 0, count: n), start = [Int](repeating: 0, count: n + 1), m2 = 0.0
        for e in list {
            degree[Int(e.a)] += e.w; degree[Int(e.b)] += e.w; m2 += 2 * e.w
            start[Int(e.a) + 1] += 1; start[Int(e.b) + 1] += 1
        }
        for i in 0..<n { start[i + 1] += start[i] }
        var other = [Int32](repeating: 0, count: list.count * 2), weight = [Double](repeating: 0, count: list.count * 2), at = start
        for e in list {
            let a = Int(e.a), b = Int(e.b)
            other[at[a]] = e.b; weight[at[a]] = e.w; at[a] += 1
            other[at[b]] = e.a; weight[at[b]] = e.w; at[b] += 1
        }
        var comm = (0..<n).map { Int32($0) }, tot = degree
        // What a file is linked to each pile with, and which piles that list holds just now.
        var to = [Double](repeating: 0, count: n), met: [Int32] = []
        var seen = [Bool](repeating: false, count: n)
        var moved = true, rounds = 0
        while moved && rounds < 30 {
            moved = false; rounds += 1
            for i in 0..<n where start[i] < start[i + 1] {
                let k = degree[i], cur = comm[i]
                met.removeAll(keepingCapacity: true)
                for e in start[i]..<start[i + 1] where Int(other[e]) != i {
                    let c = comm[Int(other[e])]
                    if !seen[Int(c)] { seen[Int(c)] = true; met.append(c) }
                    to[Int(c)] += weight[e]
                }
                tot[Int(cur)] -= k
                var best = cur, bestGain = to[Int(cur)] - fineness * tot[Int(cur)] * k / m2
                met.sort()
                for c in met {
                    let gain = to[Int(c)] - fineness * tot[Int(c)] * k / m2
                    if gain > bestGain + 1e-12 { best = c; bestGain = gain }
                }
                for c in met { to[Int(c)] = 0; seen[Int(c)] = false }
                tot[Int(best)] += k
                if best != cur { comm[i] = best; moved = true }
            }
        }
        var groups: [Int32: [Int64]] = [:]
        for i in 0..<n where start[i] < start[i + 1] { groups[comm[i], default: []].append(ordered[i]) }
        return groups.values.filter { $0.count >= 2 }.sorted { $0[0] < $1[0] }
    }

    static let schema: [String: Any] = [
        "type": "object",
        "properties": ["label": ["type": "string"], "description": ["type": "string"], "rationale": ["type": "string"]],
        "required": ["label", "description", "rationale"],
    ]

    /// Collection names are at most three words; anything longer is cut, without a dangling "&" or "and".
    static func capWords(_ label: String, max: Int = 3) -> String {
        // "and" becomes "&", which does not count as a word: "Resume and Cover Letters" stays whole as
        // "Resume & Cover Letters" instead of being cut to "Resume and Cover".
        var all = label.split(whereSeparator: { $0 == " " }).map { $0.lowercased() == "and" ? "&" : String($0) }
        var counted = 0, keep = 0
        for w in all { if w != "&" { if counted == max { break }; counted += 1 }; keep += 1 }
        all = Array(all.prefix(keep))
        var words = all
        while let last = words.last, ["&", "and", "-", "of", "for", "the", "+", "/"].contains(last.lowercased()) { words.removeLast() }
        return words.joined(separator: " ")
    }

    /// For as long as this engine is at one round of naming (see WordCounts).
    var wordCounts: WordCounts {
        countsLock.lock(); defer { countsLock.unlock() }
        if let c = countsKept { return c.counts }
        let c = WordCounts(store.db)
        countsKept = (c, store.searchableFileCount())
        return c
    }
    private var searchable: Int { _ = wordCounts; return countsLock.withLock { countsKept?.files ?? 0 } }
    func forgetWordCounts() { countsLock.withLock { countsKept = nil } }

    /// So many files of a collection are read for its name.
    private static let enough = 25
    /// The words of a file that say something: its name and how it begins. Finding out which those are takes macOS half a thousandth of
    /// a second, and a name is often tried twice, so they are kept until the round of naming is over.
    private func telling(_ f: FileRecord) -> Set<String> {
        if let known = tellingLock.withLock({ tellingSeen[f.id] }) { return known }
        let text = (try? store.excerpt(fileID: f.id, maxChars: 1500)) ?? ""
        let base = (f.name as NSString).deletingPathExtension.replacingOccurrences(of: "[_\\-.]+", with: " ", options: .regularExpression)
        let words = Set(SemanticSearch.words(base + " " + text))
        tellingLock.withLock { tellingSeen[f.id] = words }
        return words
    }
    private var tellingSeen: [Int64: Set<String>] = [:]
    private let tellingLock = NSLock()
    /// Looks at the words of many files at once, on as many cores as there are.
    private func lookAhead(_ piles: [[FileRecord]]) {
        let all = piles.flatMap { $0.prefix(ClusterEngine.enough) }
        tellingLock.withLock { tellingSeen = [:] }
        DispatchQueue.concurrentPerform(iterations: all.count) { _ = telling(all[$0]) }
    }

    /// Names a group with no model at all: a name the files share, plus the words that are common
    /// in these files and rare in the rest of the library. Used before (or instead of) a chat model.
    func keywordName(members: [FileRecord], sharedEntities: [String]) throws -> (String, String, String) {
        let total = Double(max(2, searchable)), counts = wordCounts
        var inGroup: [String: Int] = [:]
        for f in members.prefix(ClusterEngine.enough) {
            for w in telling(f) where w.count >= 4 && !w.allSatisfy(\.isNumber) {
                inGroup[w, default: 0] += 1
            }
        }
        let n = Double(members.count)
        // Badly scanned pages share words that are not words ("0ffice Paqe"): each has to be in a file's name or in the dictionary.
        let inNames = Set(members.flatMap { SemanticSearch.words(($0.name as NSString).deletingPathExtension.replacingOccurrences(of: "[_\\-.]+", with: " ", options: .regularExpression)) })
        let candidates = inGroup.filter { Double($0.value) >= max(2, n * 0.3) }.keys
            .filter { w in w.allSatisfy(\.isLetter) && (inNames.contains(w) || NameTags.isWord(w)) }
        let ranked = candidates.map { w -> (String, Double) in
            let df = Double(max(1, counts.about(w)))
            return (w, Double(inGroup[w]!) / n * log(total / df))
        }.filter { $0.1 > 0 }.sorted { ($0.1, $1.0) > ($1.1, $0.0) }        // the same name every time, also when two words come out even
        let shared = sharedEntities.first
        var words = ranked.map(\.0).filter { w in !(shared?.lowercased().contains(w) ?? false) }
        words = Array(words.prefix(shared == nil ? 2 : 1))
        let parts = (shared.map { [$0] } ?? []) + words.map { $0.prefix(1).uppercased() + $0.dropFirst() }
        let label = ClusterEngine.capWords(PathSafety.sanitizeComponent(parts.joined(separator: " ").replacingOccurrences(of: "Shows ", with: "")))
        let about = ranked.prefix(4).map(\.0)
        let desc = about.isEmpty ? "" : "Files about " + about.joined(separator: ", ") + "."
        let why = sharedEntities.isEmpty ? (about.isEmpty ? "" : "They share the words " + about.prefix(3).joined(separator: ", ") + ".")
            : "They mention " + sharedEntities.prefix(3).joined(separator: ", ") + "."
        let clean = tidy(label) ?? ClusterEngine.kindLabel(members.map(\.id), kinds: memberKinds(members))
        return (clean, desc, why)
    }

    /// Names found in a large share of all files: the library owner and their home city. They tie
    /// everything together, so they make poor group names.
    public lazy var ownerNames: [String] = {
        guard let index = try? store.entityIndex(), let names = try? store.entityNames(),
              let types = try? store.entityTypes() else { return [] }
        // Measured over files that name anyone or anything: a folder of machine output (no names at all)
        // must not make the owner look rare.
        let total = Set(index.values.flatMap { $0 }).count
        guard total >= 8 else { return [] }
        // Anything in a quarter of all files; a person in a tenth (your own name is on your CV, marksheets,
        // offer letters and ID papers, but not on your photos and code).
        return index.filter {
            let share = Double(Set($0.value).count) / Double(total)
            return share >= 0.25 || (types[$0.key] == "person" && share >= 0.10)
        }.compactMap { names[$0.key] }
    }()

    /// The owner's names that are people's names (not the home city).
    public lazy var ownerPeople: [String] = {
        guard let names = try? store.entityNames(), let types = try? store.entityTypes() else { return [] }
        let owners = Set(ownerNames)
        return names.filter { owners.contains($0.value) && types[$0.key] == "person" }.map(\.value)
    }()

    /// Organisations printed on the letterhead of at least two papers of the same kind, per kind: issuers the
    /// library itself shows, so a new bank or employer needs no change to Sheaf.
    public func issuerBook() -> [String: [String]] {
        guard let index = try? store.entityIndex(), let names = try? store.entityNames(), let types = try? store.entityTypes() else { return [:] }
        var top: [Int64: (kind: String, letterhead: String)?] = [:]
        var count: [String: [String: Int]] = [:]
        for (eid, files) in index where types[eid] == "organisation" {
            guard let name = names[eid] else { continue }
            for f in Set(files) {
                if top[f] == nil {
                    let page = (try? store.excerpt(fileID: f, maxChars: 1500)) ?? ""
                    let k = (try? store.file(f)).flatMap { $0 }.flatMap { DocKind.guess(name: $0.name, text: page) }
                    top[f] = k.flatMap { NameTemplate.hasRecipe($0) ? ($0, String(page.prefix(NameTemplate.letterhead))) : nil }
                }
                guard let t = top[f] ?? nil, NameTemplate.grounded(name, in: t.letterhead), !NameTemplate.isFieldLabel(name, in: t.letterhead) else { continue }
                count[t.kind, default: [:]][name, default: 0] += 1
            }
        }
        return count.mapValues { $0.filter { $0.value >= 2 }.map(\.key).sorted() }.filter { !$0.value.isEmpty }
    }

    /// Full names of people (two words or more, in 3+ files): the owner, family, signatories.
    lazy var peopleNames: [String] = {
        guard let index = try? store.entityIndex(), let names = try? store.entityNames(), let types = try? store.entityTypes() else { return [] }
        return index.filter { types[$0.key] == "person" && Set($0.value).count >= 3 }.compactMap { names[$0.key] }
            .filter { $0.contains(" ") }.sorted { $0.count > $1.count }
    }()

    /// Every word of every person's name in the library ("kapoor", "riya"), for checking single words.
    lazy var personWords: Set<String> = {
        guard let names = try? store.entityNames(), let types = try? store.entityTypes() else { return [] }
        return Set(types.filter { $0.value == "person" }.compactMap { names[$0.key] }
            .flatMap { Store.normalizeEntity($0).split(separator: " ").map(String.init) }.filter { $0.count >= 3 })
    }()

    /// A people-free version of a collection name, or nil when nothing useful is left.
    func tidy(_ label: String) -> String? {
        var l = ClusterEngine.withoutPeople(label, people: peopleNames)
        l = ClusterEngine.withoutOwner(l, owners: ownerNames)
        let owners = Set(ownerNames.flatMap { Store.normalizeEntity($0).split(separator: " ").map(String.init) })
        let left = l.split(separator: " ").filter { !owners.contains($0.lowercased()) }
        // The owner's own name, even a first name alone ("Arjun Code"), says nothing about a group.
        let kept = l.split(separator: " ").filter { !owners.contains($0.lowercased()) }.joined(separator: " ")
        return left.isEmpty || kept.trimmingCharacters(in: .whitespaces).isEmpty ? nil : ClusterEngine.capWords(ClusterEngine.unshout(kept))
    }

    /// Removes whole person names (and their "'s") from a label. Returns "" if nothing is left.
    static func withoutPeople(_ label: String, people: [String]) -> String {
        var l = label.replacingOccurrences(of: "[-_]", with: " ", options: .regularExpression)
        let small = l.lowercased()
        for p in people {
            // A library knows hundreds of people, and a name of three words mentions one of them at most.
            guard let first = p.split(whereSeparator: \.isWhitespace).first, small.contains(first.lowercased()) else { continue }
            let pat = "(?i)\\b" + NSRegularExpression.escapedPattern(for: p).replacingOccurrences(of: "\\ ", with: "\\s+") + "(['’]s)?\\b"
            l = l.replacingOccurrences(of: pat, with: " ", options: .regularExpression)
        }
        // Also the small words a three-word cut can leave hanging ("Investment Trends in").
        let glue: Set<String> = ["for", "of", "by", "from", "and", "&", "s", "'s", "’s", "in", "on", "at", "to", "the", "a", "an", "with"]
        var words = l.split(separator: " ").map(String.init)
        while let f = words.first, glue.contains(f.lowercased()) { words.removeFirst() }
        while let w = words.last, glue.contains(w.lowercased()) { words.removeLast() }
        return words.joined(separator: " ")
    }

    func memberKinds(_ members: [FileRecord]) -> [Int64: String] {
        var k: [Int64: String] = [:]
        for f in members { if let g = kind(of: f) { k[f.id] = g } }
        return k
    }

    /// The kind of each file, worked out once for a run: naming asks for the same files' kinds many times over.
    /// An empty text stands for a file of no known kind. Emptied when the collections are made again.
    private var kindsSeen: [Int64: String] = [:]
    private let kindsLock = NSLock()
    private func kind(of f: FileRecord) -> String? {
        kindsLock.lock()
        let seen = kindsSeen[f.id]
        kindsLock.unlock()
        if let seen { return seen.isEmpty ? nil : seen }
        let k = DocKind.guess(name: f.name, text: (try? store.excerpt(fileID: f.id, maxChars: 1500)) ?? "").map(DocKind.shelf)
        kindsLock.lock()
        kindsSeen[f.id] = k ?? ""
        kindsLock.unlock()
        return k
    }
    private func remember(_ id: Int64, kind: String?, company: String?) {
        kindsLock.lock(); defer { kindsLock.unlock() }
        kindsSeen[id] = kind ?? ""
        if let kind, ClusterEngine.jobPapers.contains(kind) { employersSeen[id] = company ?? "" }
    }
    private func forgetKinds() { forgetWordCounts(); kindsLock.lock(); kindsSeen = [:]; employersSeen = [:]; kindsLock.unlock() }
    /// The company named on a file's first page, worked out once for a run.
    private var employersSeen: [Int64: String] = [:]
    private func employer(of id: Int64) -> String? {
        kindsLock.lock()
        let seen = employersSeen[id]
        kindsLock.unlock()
        if let seen { return seen.isEmpty ? nil : seen }
        let e = Employer.name(in: (try? store.excerpt(fileID: id, maxChars: 1500)) ?? "")
        kindsLock.lock(); employersSeen[id] = e ?? ""; kindsLock.unlock()
        return e
    }

    /// A plain name from the kind of papers most of the group is ("ID Documents"), for when the model's
    /// name was only a person's name.
    static let kindNames: [String: String] = PaperCatalogue.byKind.mapValues(\.title).merging(["photo": "Photos"]) { a, _ in a }
    static let imageKinds: Set<String> = ["photo", "portrait photo"]
    static func kindLabel(_ ids: [Int64], kinds: [Int64: String]) -> String {
        let names = kindNames
        let counts = Dictionary(grouping: ids.compactMap { kinds[$0] }, by: { $0 }).mapValues(\.count)
        guard let top = counts.max(by: { $0.value < $1.value }), top.value * 2 >= ids.count else { return "Related Files" }
        // "Photos" is only true of a collection that is nearly all photos.
        if imageKinds.contains(top.key), top.value * 10 < ids.count * 7 { return "Related Files" }
        return names[top.key] ?? "Related Files"
    }

    /// Cleans every saved collection name of people's names. A name with nothing left is cleared so it is
    /// named again. Returns how many were changed.
    @discardableResult
    public func tidyNames() throws -> Int {
        var changed = 0
        let typed = Set((store.setting("userLabels") ?? "").split(separator: "\n").map(String.init))
        for c in try store.clusters() where !c.label.isEmpty && !typed.contains(c.label.lowercased()) && !PhotoThemes.isTheme(c.label) {
            let t = ClusterEngine.looksLikeFileName(c.label) ? "" : (tidy(c.label) ?? "")
            if t != c.label { try store.nameCluster(c.id, label: t, description: t.isEmpty ? "" : c.description, rationale: c.rationale); changed += 1 }
        }
        return changed
    }

    /// Whether `tidyNames` leaves something of this name.
    func stays(_ label: String) -> Bool { !label.isEmpty && !ClusterEngine.looksLikeFileName(label) && tidy(label) != nil }

    /// The owner's name taken out of a collection name wherever it appears ("Rao Identification Records",
    /// "Exam Admission Documents for ARJUN RAO", "Riya Kapoor's Files"), with the "for"/"of" it leaves behind.
    static func withoutOwner(_ label: String, owners: [String]) -> String {
        let tokens = Set(owners.flatMap { Store.normalizeEntity($0).split(separator: " ").map(String.init) }.filter { $0.count >= 3 })
        guard !tokens.isEmpty else { return label }
        let glue: Set<String> = ["for", "of", "by", "from", "and", "&", "s"]
        var words = label.replacingOccurrences(of: "[-_]", with: " ", options: .regularExpression)
            .split(separator: " ").map(String.init)
            .filter { w in
                let bare = w.lowercased().replacingOccurrences(of: "('s|’s)$", with: "", options: .regularExpression)
                    .trimmingCharacters(in: .punctuationCharacters)
                return !tokens.contains(bare)
            }
        while let f = words.first, glue.contains(f.lowercased()) { words.removeFirst() }
        while let l = words.last, glue.contains(l.lowercased()) { words.removeLast() }
        let out = words.joined(separator: " ")
        return out.isEmpty ? label : out
    }

    /// Names that could stand on any collection.
    static let vague: Set<String> = ["file", "files", "document", "documents", "pdf", "pdfs", "photo", "image", "images", "picture", "data", "academic", "related", "misc", "miscellaneous",
                                     "various", "items", "folder", "collection", "text", "html", "excel", "csv", "group", "papers", "other", "general", "labelled", "content", "contents"]
    /// Says something, and says it plainly: not "Files", not a date, not a list ("Budget, Lists"), not only a place ("Spain Madrid") and
    /// not a word read wrong off a scan ("0ffice").
    static func isUseful(_ label: String, places: Set<String>) -> Bool {
        let words = label.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard !label.contains(","), words.contains(where: { $0.filter(\.isLetter).count >= 2 }) else { return false }
        if words.contains(where: { $0.count >= 5 && $0.range(of: "^[0-9]\\p{L}{3,}|\\p{L}[0-9]\\p{L}", options: .regularExpression) != nil }) { return false }
        let own = words.filter { !$0.allSatisfy(\.isNumber) }
        return !own.allSatisfy(vague.contains) && !own.allSatisfy(places.contains)
    }
    private lazy var placeWords: Set<String> = {
        guard let names = try? store.entityNames(), let types = try? store.entityTypes() else { return [] }
        return Set(types.filter { $0.value == "place" }.compactMap { names[$0.key] }.flatMap { Store.normalizeEntity($0).split(separator: " ").map(String.init) })
    }()

    /// A collection's name, asked for again when the first answer is too vague to use. The words the files share, or the kind of paper
    /// they are, take its place when the writing model has nothing better, or will not read these files.
    func name(members: [FileRecord], sharedEntities: [String]) async throws -> (String, String, String) {
        var first: (String, String, String)?, refused = ""
        for _ in 0..<2 {
            do {
                let r = try await askName(members: members, sharedEntities: sharedEntities, not: refused)
                if ClusterEngine.isUseful(r.0, places: placeWords) { return r }
                first = first ?? r; refused = r.0
            } catch {
                guard AppleModel.isAboutTheText(error) else { if first == nil { throw error }; break }
                if let t = await shortName(members), ClusterEngine.isUseful(t, places: placeWords) { return (t, "", "") }
                break
            }
        }
        let shared = sharedEntities.filter { s in !ownerNames.contains { $0.caseInsensitiveCompare(s) == .orderedSame } }
        let kinds = memberKinds(members), ids = members.map(\.id)
        if let words = try? keywordName(members: members, sharedEntities: shared), ClusterEngine.isUseful(words.0, places: placeWords),
           ClusterEngine.isTrue(words.0, ids: ids, kinds: kinds) { return (words.0, first?.1 ?? words.1, first?.2 ?? words.2) }
        return (ClusterEngine.kindLabel(ids, kinds: kinds), first?.1 ?? "", first?.2 ?? "")
    }

    /// Apple's model turned the files' words down: ask once more with the file names alone.
    private func shortName(_ members: [FileRecord]) async -> String? {
        let list = members.prefix(8).map { "- " + AppleNames.romanised(($0.name as NSString).deletingPathExtension) }.joined(separator: "\n")
        guard let answer = try? await AppleModel.text(system: "Give a folder a title of 1 to 3 English words that says what its files have in common. Answer with the title only.",
                                                      user: list, maxTokens: 16, relaxed: true), let t = AppleNames.title(from: answer) else { return nil }
        let label = ClusterEngine.capWords(PathSafety.sanitizeComponent(t))
        guard ClusterEngine.isTrue(label, ids: members.map(\.id), kinds: memberKinds(members)) else { return nil }
        return tidy(label).map { ClusterEngine.quiet($0, text: ownWords(members)) }
    }

    private func askName(members: [FileRecord], sharedEntities: [String], not refused: String) async throws -> (String, String, String) {
        let owners = Set(ownerNames.map { $0.lowercased() })
        let shared = sharedEntities.filter { !owners.contains($0.lowercased()) }
        if ProcessInfo.processInfo.environment["SHEAF_NAMER"] == "keywords" {
            return plainName(members: members, sharedEntities: shared)
        }
        let lines = try members.prefix(10).map { f -> String in
            if let sum = f.summary { return "- \(f.docType ?? "file"): \(String(sum.prefix(170)))" }
            let ex = try store.excerpt(fileID: f.id, maxChars: 220).replacingOccurrences(of: "\n", with: " ")
            return "- “\(f.name)”\(ex.isEmpty ? "" : ": " + ex)"
        }
        let user = """
        These \(members.count) files were grouped because their contents are closely related. Each line is a file name and how it begins:
        \(lines.joined(separator: "\n"))
        \(shared.isEmpty ? "" : "Names they share: \(shared.joined(separator: ", "))")

        Give the group a folder name.
        - label: 1 to 3 words saying what kind of files these are or what they are about. Never a person's name: names printed on the files (the owner, a parent, a signatory) do not describe the group. A company, product, place or project name is fine. Use words from the lines above, not a generic category. Say only what the lines show: never guess an occasion, trip, event or place that is not written there.
        - description: one sentence describing what the group contains.
        - rationale: one sentence explaining what ties these files together.
        """ + (refused.isEmpty ? "" : "\nDo not answer “\(refused)”: it is too vague. Name the subject, the project or the kind of paper, as a title and not a list.")
        // Apple's model names a group after its first file unless it has said what they all have in common first.
        let apple = ai.chatModel == AppleModel.name && AppleNames.on
        var schema = ClusterEngine.schema
        if apple {
            schema["properties"] = ((schema["properties"] as? [String: Any]) ?? [:]).merging(["in_common": ["type": "string"]]) { a, _ in a }
            schema["required"] = ["in_common", "label", "description", "rationale"]
        }
        let j = try await ai.generateJSON(
            system: "You name groups of related files for a private, on-device file organiser. Be specific and literal. Reply in JSON.",
            user: apple ? user + "\n- in_common: written first, a few plain words on what nearly all of these files have in common. The label says the same thing in 1 to 3 words." : user,
            schema: schema, maxTokens: apple ? 260 : 200)
        var label = ClusterEngine.capWords(PathSafety.sanitizeComponent(PathSafety.spaced(((j["label"] as? String) ?? "").replacingOccurrences(of: "-", with: " "))))
        // People's names ("Riya Kapoor's Files", "Ramesh Singh Rao's") say nothing about a group: take them off.
        label = tidy(label).map { ClusterEngine.quiet($0, text: ownWords(members)) } ?? ClusterEngine.kindLabel(members.map(\.id), kinds: memberKinds(members))
        let kinds = memberKinds(members)
        if ClusterEngine.looksLikeFileName(label) { label = ClusterEngine.kindLabel(members.map(\.id), kinds: kinds) }
        if !ClusterEngine.isTrue(label, ids: members.map(\.id), kinds: kinds) {
            // The words these files share say it better than a name they do not bear out.
            let words = (try? keywordName(members: members, sharedEntities: shared))?.0 ?? ""
            label = words.isEmpty || !ClusterEngine.isTrue(words, ids: members.map(\.id), kinds: kinds) ? "Related Files" : words
        }
        func sentence(_ v: Any?) -> String {
            let t = ((v as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty || ".!?".contains(t.last!) ? t : t + "."
        }
        return (label.isEmpty ? "Related files" : label, sentence(j["description"]), sentence(j["rationale"]))
    }

    /// A plain, evidence-only name for a collection that is mostly pictures nobody has described
    /// ("Screenshots", "Photos 2024", "Robot Illustrations"). Nil when it is not mostly such pictures:
    /// pictures a vision model has described are named by the writing model from what they show.
    func pictureName(_ members: [FileRecord]) -> (String, String)? {
        guard ProcessInfo.processInfo.environment["SHEAF_PICTURE_NAMES"] != "0", !members.isEmpty else { return nil }
        var kinds: [ImageKind] = [], years: [Int] = [], described = 0
        for f in members where TextExtractor.isImage(path: f.path, uti: f.uti) {
            if f.extractMethod == "vision" { described += 1 }
            let h = ImageKind.header(path: f.path)
            guard let k = ImageKind.classify(name: f.name, ext: f.ext, text: (try? store.excerpt(fileID: f.id, maxChars: 800)) ?? "", header: h) else { continue }
            kinds.append(k)
            if let y = h.year { years.append(y) }
        }
        guard described * 2 < max(kinds.count, 1),
              let n = ImageKind.collectionName(kinds: kinds, total: members.count, names: members.map(\.name), years: years) else { return nil }
        // Photos say what they are of when the Mac sees the same thing in at least half of them ("Wedding Photos").
        if n.label.hasPrefix("Photos") {
            let shows = members.map { (try? store.excerpt(fileID: $0.id, maxChars: 800)) ?? "" }
            if let scene = ImageKind.scene(shows) { return (n.label.replacingOccurrences(of: "Photos", with: "\(scene) Photos"), n.description) }
        }
        // Screenshots have words on them: the one they share says what they are of ("Recipe Screenshots").
        if n.label.hasPrefix("Screenshots"), let w = screenWord(members), let l = tidy("\(w) Screenshots"), l != "Screenshots" { return (l, n.description) }
        let label = tidy(n.label).flatMap { $0.isEmpty ? nil : $0 } ?? ImageKind.collectionName(kinds: kinds, total: members.count, names: [], years: years)!.label
        return (label, n.description)
    }

    /// A word on at least six in ten of these screens and on few other files: the app or the subject they show. Nil when nothing
    /// stands out, as with a pile of unrelated screenshots.
    func screenWord(_ members: [FileRecord]) -> String? {
        guard members.count >= 2 else { return nil }
        let noise: Set<String> = ["screenshot", "screen", "search", "settings", "window", "today", "yesterday", "https", "with", "this", "that", "from", "your", "have"]
        var count: [String: Int] = [:]
        for f in members {
            let text = ((try? store.excerpt(fileID: f.id, maxChars: 1500)) ?? "").replacingOccurrences(of: "(?m)^Shows: .*$", with: "", options: .regularExpression)
            var words = Set<String>()
            for w in text.lowercased().split(whereSeparator: { !$0.isLetter }) where w.count >= 4 && !noise.contains(String(w)) { words.insert(String(w)) }
            for w in words where !personWords.contains(w) { count[w, default: 0] += 1 }
        }
        let ids = Set(members.map(\.id)), others = Double(max(1, searchable - ids.count))
        var best: (word: String, score: Double)?
        for (w, n) in count.sorted(by: { $0.key < $1.key }) where n >= 2 && n * 10 >= members.count * 6 {
            let elsewhere = Double(wordCounts.files(with: w, outside: ids)) / others
            guard elsewhere <= 0.05 else { continue }
            let score = Double(n) / Double(members.count) - 4 * elsewhere
            if score > (best?.score ?? 0) { best = (w, score) }
        }
        return best.map { $0.word.capitalized }
    }

    /// Names that need no writing model because the files say what they are: pictures (see pictureName),
    /// a clear majority of one kind of paper ("Resumes", "Payslips"), or code from one project
    /// ("Weather App Code"). Nil when the evidence is not clear.
    func evidenceName(_ members: [FileRecord]) -> (String, String)? {
        guard ProcessInfo.processInfo.environment["SHEAF_EVIDENCE_NAMES"] != "0", members.count >= 2 else { return nil }
        if let p = pictureName(members) { return p }
        let kinds = memberKinds(members)
        let counts = Dictionary(grouping: kinds.values, by: { $0 }).mapValues(\.count)
        if let company = commonEmployer(members, kinds: kinds) {
            let short = company.split(separator: " ").prefix(2).joined(separator: " ")
            return (tidy("\(short) Job") ?? "Job Papers", "Offer letters, payslips and other papers from \(company).")
        }
        if let top = counts.max(by: { $0.value < $1.value }), top.key != "software", top.key != "photo", !DocKind.topical.contains(top.key),
           top.value * 10 >= members.count * 7 {
            if ClusterEngine.levelled.contains(top.key), let l = commonLevel(members), let title = ClusterEngine.kindNames[top.key] {
                return ("\(l.rawValue) \(title)", "\(members.count) \(title.lowercased()) from \(l == .school ? "school" : "\(l.rawValue) studies").")
            }
            let label = ClusterEngine.kindLabel(members.map(\.id), kinds: kinds)
            if label != "Related Files" { return (label, "\(members.count) \(label.lowercased()).") }
        }
        if members.filter({ f in kinds[f.id].map { ClusterEngine.taxShelf.contains($0) } ?? false }).count * 10 >= members.count * 7 {
            return ("Tax Papers", "\(members.count) papers for your taxes.")
        }
        // Logs are what a program wrote down, not its source.
        if members.filter({ $0.ext.lowercased() == "log" }).count * 10 >= members.count * 7 {
            let word = ImageKind.sharedNameWord(members.map(\.name)).map { $0.capitalized + " " } ?? ""
            return (tidy(word + "Logs") ?? "Logs", "\(members.count) log files.")
        }
        // Code: named after the project folder the files share, below the added folder.
        let code = members.filter { DocKind.codeExtensions.contains($0.ext.lowercased()) }
        if code.count * 10 >= members.count * 7 {
            let roots = Set(((try? store.roots()) ?? []).map(\.path))
            let dirs = members.map { ($0.path as NSString).deletingLastPathComponent.split(separator: "/").map(String.init) }
            var common = dirs[0]
            for d in dirs.dropFirst() { common = Array(zip(common, d).prefix { $0.0 == $0.1 }.map(\.0)) }
            let generic: Set<String> = ["src", "lib", "app", "scripts", "code", "source", "sources", "js", "py", "tmp", "build", "dist", "public", "static"]
            var project: String?
            var path = "/" + common.joined(separator: "/")
            // Only folders inside an added folder: above it is the user's home, not a project.
            func inside(_ p: String) -> Bool { roots.contains { p.hasPrefix($0 + "/") } }
            while !common.isEmpty, inside(path) {
                let last = common.last!
                if !generic.contains(last.lowercased()) { project = last; break }
                common.removeLast(); path = "/" + common.joined(separator: "/")
            }
            // No project folder: the writing model names it from what the code says.
            guard project != nil else { return nil }
            let word = project.map { PathSafety.spaced($0.replacingOccurrences(of: "[-_.]", with: " ", options: .regularExpression)).capitalized }
            let label = ClusterEngine.capWords([word, "Code"].compactMap { $0 }.joined(separator: " "))
            return (tidy(label) ?? "Code", "\(members.count) code files" + (project.map { " from \($0)" } ?? "") + ".")
        }
        return nil
    }

    /// What a group plainly is, when its files say so: "kind:resume" (7 in 10 are one kind of paper) or
    /// "pic:illustration:robot" (pictures of one kind sharing a file-name word). Nil otherwise.
    func evidenceKey(_ g: [Int64], files: [Int64: FileRecord], kinds: [Int64: String]) -> String? {
        let counts = Dictionary(grouping: g.compactMap { kinds[$0] }, by: { $0 }).mapValues(\.count)
        if let company = commonEmployer(g.compactMap { files[$0] }, kinds: kinds) { return "job:" + company.lowercased() }
        if let top = counts.max(by: { $0.value < $1.value }), !DocKind.broadKinds.contains(top.key), top.key != "portrait photo",
           !DocKind.topical.contains(top.key), top.value * 10 >= g.count * 7 { return "kind:" + top.key }
        let members = g.compactMap { files[$0] }
        var pics: [ImageKind] = []
        for f in members where TextExtractor.isImage(path: f.path, uti: f.uti) {
            if let k = ImageKind.classify(name: f.name, ext: f.ext, text: (try? store.excerpt(fileID: f.id, maxChars: 800)) ?? "",
                                          header: ImageKind.header(path: f.path)) { pics.append(k) }
        }
        guard pics.count * 10 >= g.count * 7 else { return nil }
        let top = Dictionary(grouping: pics, by: { $0 }).max { $0.value.count < $1.value.count }!.key
        guard let word = ImageKind.sharedNameWord(members.map(\.name)) else {
            // Eleven little piles of screenshots with nothing to tell them apart are one pile.
            guard top == .screenshot, pictureName(members) != nil else { return nil }
            return "pic:screenshot:" + (screenWord(members)?.lowercased() ?? "")
        }
        return "pic:\(top.rawValue):\(word)"
    }

    /// Joins groups that are plainly the same thing (three piles of one person's résumés) when together
    /// they stay within the size a collection may have. The largest pile absorbs the others.
    static func mergeSameKind(_ groups: [[Int64]], key: ([Int64]) -> String?, limit: Int) -> [[Int64]] {
        guard ProcessInfo.processInfo.environment["SHEAF_MERGE_KIND"] != "0" else { return groups }
        var out: [[Int64]] = [], slot: [String: Int] = [:]
        for g in groups.sorted(by: { $0.count > $1.count }) {
            if let k = key(g), let i = slot[k], out[i].count + g.count <= limit {
                out[i] += g
            } else {
                if let k = key(g), slot[k] == nil { slot[k] = out.count }
                out.append(g)
            }
        }
        return out
    }

    /// Names several groups in one call to the writing model: most of the time of a call is the model
    /// reading its instructions, so six groups at once take about as long as two did one at a time.
    /// Returns a (label, description) per group, or nil where the model gave nothing usable.
    func nameBatch(_ groups: [(members: [FileRecord], shared: [String])]) async throws -> [(String, String)?] {
        let owners = Set(ownerNames.map { $0.lowercased() })
        var blocks: [String] = []
        for (i, g) in groups.enumerated() {
            let lines = try g.members.prefix(5).map { f -> String in
                if let sum = f.summary { return "  - \(String(sum.prefix(110)))" }
                let ex = try store.excerpt(fileID: f.id, maxChars: 110).replacingOccurrences(of: "\n", with: " ")
                return "  - “\(f.name)”\(ex.isEmpty ? "" : ": " + ex)"
            }
            let shared = g.shared.filter { !owners.contains($0.lowercased()) }
            blocks.append("Group \(i + 1) (\(g.members.count) files):\n" + lines.joined(separator: "\n")
                          + (shared.isEmpty ? "" : "\n  Shared names: " + shared.joined(separator: ", ")))
        }
        let user = """
        Each group below is files whose contents are closely related. Name every group.
        - label: 1 to 3 words saying what kind of files these are or what they are about. Never a person's name. A company, product, place or project name is fine. Use words from the lines above, not a generic category. Say only what the lines show: never guess an occasion, trip, event or place that is not written there. Different groups get different labels.
        - description: one short sentence about what the group contains.

        \(blocks.joined(separator: "\n\n"))
        """
        let schema: [String: Any] = [
            "type": "object", "required": ["groups"],
            "properties": ["groups": ["type": "array", "items": [
                "type": "object", "required": ["group", "label", "description"],
                "properties": ["group": ["type": "integer"], "label": ["type": "string"], "description": ["type": "string"]],
            ]]],
        ]
        let j = try await ai.generateJSON(
            system: "You name groups of related files for a private, on-device file organiser. Be specific and literal. Reply in JSON.",
            user: user, schema: schema, maxTokens: 70 * groups.count + 40)
        var out = [(String, String)?](repeating: nil, count: groups.count)
        for item in (j["groups"] as? [[String: Any]]) ?? [] {
            guard let n = (item["group"] as? NSNumber)?.intValue, n >= 1, n <= groups.count else { continue }
            var label = ClusterEngine.capWords(PathSafety.sanitizeComponent(PathSafety.spaced(((item["label"] as? String) ?? "").replacingOccurrences(of: "-", with: " "))))
            label = tidy(label).map { ClusterEngine.quiet($0, text: ownWords(groups[n - 1].members)) } ?? ClusterEngine.kindLabel(groups[n - 1].members.map(\.id), kinds: memberKinds(groups[n - 1].members))
            if ClusterEngine.looksLikeFileName(label) { continue }
            if !ClusterEngine.isTrue(label, ids: groups[n - 1].members.map(\.id), kinds: memberKinds(groups[n - 1].members)) { continue }
            if !ClusterEngine.isUseful(label, places: placeWords) { continue }
            guard !label.isEmpty else { continue }
            var d = ((item["description"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let last = d.last, !".!?".contains(last) { d += "." }
            out[n - 1] = (label, d)
        }
        return out
    }

    /// Recomputes groups. A group that is mostly unchanged keeps its existing name, so
    /// adding a file does not rename folders the user has already seen.
    ///
    /// Groups are saved straight away (new ones without a name) and then named one at a
    /// time, largest first, so they appear immediately and naming can be stopped and
    /// resumed. `progress` receives (named so far, total to name).
    /// Told as each part of `recluster` is done. For the speed test.
    public var stage: ((String) -> Void)?
    @discardableResult
    public func recluster(progress: @escaping (Int, Int) -> Void = { _, _ in },
                          isCancelled: @escaping () -> Bool = { false }) async throws -> [Cluster] {
        // What was organised into folders is settled first, and is not up for sorting.
        _ = try? store.followKeptFolders()
        let available = try store.files()
        let files = Dictionary(uniqueKeysWithValues: available.filter { $0.status == .indexed }.map { ($0.id, $0) })
        // Files that wait to be read again are not known well enough to sort. While any of them is in a collection the collections
        // stay exactly as they are, and are made again once reading is done. New files wait for nobody.
        let waiting = try store.waitingInCollections()
        if !waiting.ready.isEmpty || (files.isEmpty && available.contains(where: { $0.status == .pending })) {
            return try store.clusters()
        }
        forgetKinds()
        // Files on a drive that is not connected cannot be read now, and some could not be read this time. They keep their place (see below).
        let away = waiting.away
        let before = away.isEmpty ? [] : try store.clusters()
        let rels = try store.allRelationships().filter { files[$0.a] != nil && files[$0.b] != nil }
        let rawEdges = RelationshipEngine.combinedEdges(rels)
        // Files with almost no text ("untitled.txt", an empty note) look like everything; they never
        // count as a strong fit. Photos are judged by what they show, so they are left out of this.
        stage?("links read")
        let lengths = (try? store.textLengths()) ?? [:]
        let photo: Set<String> = ["jpg", "jpeg", "png", "heic", "gif", "webp", "tiff", "bmp"]
        let thin = Set(files.values.filter { !photo.contains($0.ext.lowercased()) && (lengths[$0.id] ?? 0) < 40 }.map(\.id))
        // The kind of paper (résumé, certificate, marksheet…) from names and first pages: same kind pulls
        // together, different kinds pull apart. Grouping only; the stored relationships are unchanged.
        var kinds: [Int64: String] = [:], sure: [Int64: String] = [:]
        var contexts: [Int64: FilingContext] = [:]
        var level: [Int64: StudyLevel] = [:]
        struct Seen { var kind: String?; var level: StudyLevel?; var context: FilingContext?; var sure: String?; var company: String? }
        let pages = store.excerpts(maxChars: 1500), list = Array(files.values)
        stage?("pages read")
        var seen = [Seen](repeating: Seen(), count: list.count)
        seen.withUnsafeMutableBufferPointer { out in
            let place = UncheckedBox(out.baseAddress)
            DispatchQueue.concurrentPerform(iterations: list.count) { i in
                let f = list[i], page = pages[f.id] ?? ""
                guard let k = DocKind.guess(name: f.name, text: page).map(DocKind.shelf) else { return }
                var s = Seen(kind: k)
                if ClusterEngine.levelled.contains(k) { s.level = StudyLevel.of(name: f.name, text: page) }
                if !page.isEmpty, !DocKind.topical.contains(k), k != "software" { s.context = FilingContext(kind: k, name: f.name, page: page) }
                if ClusterEngine.jobPapers.contains(k) { s.company = Employer.name(in: page) }
                if DocKind.ownShelf.contains(k) { s.sure = DocKind.sure(name: f.name, text: page).map(DocKind.shelf) }
                place.value?[i] = s
            }
        }
        for (f, s) in zip(list, seen) {
            // What was seen here is asked for again when the collections are named.
            remember(f.id, kind: s.kind, company: s.company)
            kinds[f.id] = s.kind; level[f.id] = s.level; contexts[f.id] = s.context; sure[f.id] = s.sure
        }
        stage?("kinds")
        // Files the user placed by hand are taken out before automatic grouping and put back exactly where the user
        // wants them afterwards. Papers of a kind placed by hand before go where the others were put (see Lessons).
        try store.holdNamedCollections()
        let held = try store.held().filter { files[$0.key] != nil }
        let pins = try store.placements(kinds: kinds, contexts: contexts).filter { files[$0.key] != nil && held[$0.key] == nil }
        let allEdges = ClusterEngine.withFolderContext(DocKind.adjust(rawEdges, kinds: kinds), files: Array(files.values),
                                                    roots: Set(((try? store.roots()) ?? []).map(\.path)))
        stage?("folders")
        // How finely to split: "broad" (default) keeps larger collections, "detailed" splits anything over 16.
        let split = store.setting("collectionDetail") == "detailed" ? 16 : 40
        let rootPaths = Set(((try? store.roots()) ?? []).map(\.path))
        let datasets = ClusterEngine.datasets(files: files.values.map { ($0.id, $0.path) }, roots: rootPaths)
        let inDataset = Set(datasets.values.flatMap { $0 })
        // Strong contextual evidence can connect even isolated files. Resolve it
        // before graph refinement so a later same-kind merge cannot undo it.
        let excluded = inDataset.union(pins.keys)
        let anchored = FilingContext.groups(contexts, kinds: kinds, excluding: excluded)
        let reserved = excluded.union(anchored.joined())
        let edges = reserved.isEmpty ? allEdges : allEdges.filter { !reserved.contains($0.key.a) && !reserved.contains($0.key.b) }
        let nodes = files.keys.filter { !reserved.contains($0) }
        stage?("contexts")
        let communities = ClusterEngine.communities(nodes: nodes, edges: edges, fineness: ClusterEngine.fineness).filter { $0.count >= 2 }
        stage?("piles")
        let graded = ClusterEngine.refine(communities, edges: edges, splitAbove: split, thin: thin, kinds: kinds)
        stage?("refined")
        let apart = ClusterEngine.sortByKind(graded.groups, kinds: kinds, sure: sure)
        var keys: [[Int64]: String] = [:]
        for g in apart.groups { keys[g] = evidenceKey(g, files: files, kinds: kinds) }
        stage?("evidence")
        let merged = ClusterEngine.mergeSameKind(apart.groups, key: { keys[$0] }, limit: split)
        let sorted = anchored + ClusterEngine.byLevel(merged, kinds: kinds, level: level)
        var tier = graded.tier
        for f in apart.moved { tier[f] = .strong }
        for f in apart.leftOut { tier[f] = .veryWeak }
        for g in sorted.dropFirst(anchored.count) where pictureName(g.compactMap { files[$0] }) != nil {
            let odd = ClusterEngine.oddOnesOut(amongPictures: g, isPicture: { id in
                files[id].map { TextExtractor.isImage(path: $0.path, uti: $0.uti) } ?? false
            }, kinds: kinds)
            for f in odd { tier[f] = .veryWeak }
        }
        // What the person named keeps its files. They were sorted with all the others, so new files that belong to them are seen: those
        // join when most of the collection is in the pile and is a fair part of it. Others in the pile are a pile of their own.
        var mine: [String: [Int64]] = [:]
        for (f, label) in held { mine[label, default: []].append(f) }
        let holds = mine.mapValues(\.count)
        for f in held.keys where tier[f] == .veryWeak { tier[f] = .weak }
        func left(_ g: [Int64]) -> [Int64] {
            var here: [String: Int] = [:]
            for f in g { if let l = held[f] { here[l, default: 0] += 1 } }
            guard let most = here.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) else { return g }
            let rest = g.filter { held[$0] == nil }
            guard most.value * 2 > holds[most.key] ?? 0, most.value * 5 >= g.count else { return rest.count > 1 ? rest : [] }
            mine[most.key, default: []] += rest
            return []
        }
        let inOrder = anchored.map(left).filter { !$0.isEmpty }, anchors = inOrder.count
        let groups = inOrder + sorted.dropFirst(anchored.count).map(left).filter { !$0.isEmpty }
        stage?("merged")
        // Very weak members are not shown; name matching uses only the ones that are.
        func shown(_ g: [Int64]) -> Set<Int64> { Set(g.filter { tier[$0] != .veryWeak }) }
        // Names written under older naming rules are dropped once, except the ones the user typed.
        let namingVersion = "5"
        // Names of groups the user moved files into count as theirs too.
        let userTyped = Set((store.setting("userLabels") ?? "").split(separator: "\n").map(String.init))
            .union(pins.values.filter { !$0.isEmpty }.map { $0.lowercased() })
        let previous = try store.clusters().filter { !$0.label.isEmpty }
            .filter { store.setting("namingVersion") == namingVersion || userTyped.contains($0.label.lowercased()) }
            // Photo collections are made afresh from what the photos show (see placePhotos), so their names are not handed on.
            .filter { !PhotoThemes.isTheme($0.label) || userTyped.contains($0.label.lowercased()) }
            .map { (c: Cluster) -> Cluster in
                // Compared without the files that are away, or a collection would lose its name for missing half of itself.
                var c = c
                if !away.isEmpty { c.memberIDs = c.memberIDs.filter { !away.contains($0) } }
                return c
            }

        var out: [(label: String, description: String, rationale: String, members: [(Int64, Double)])] = []
        var used = Set(holds.keys.map { $0.lowercased() })
        // Names the user typed are always kept; a guessed name on a collection of undescribed pictures is not.
        let userNamed = Set((store.setting("userLabels") ?? "").split(separator: "\n").map(String.init))
        func keepable(_ old: Cluster, _ g: [Int64]) -> Bool {
            if userNamed.contains(old.label.lowercased()) { return true }
            if ClusterEngine.looksLikeFileName(old.label) { return false }
            let bare = old.label.replacingOccurrences(of: " +[0-9]+$", with: "", options: .regularExpression)
            if let rule = evidenceName(shown(g).sorted().compactMap { files[$0] }) {
                // The name the files give themselves is the one it has: nothing to do again. Another one replaces it only when
                // the files have changed too, or when all it said was "Photos".
                if [bare, old.label].contains(where: { $0.caseInsensitiveCompare(rule.0) == .orderedSame }) { return true }
                return Set(old.memberIDs) == shown(g) && !ImageKind.isPlainName(old.label)
            }
            if !ClusterEngine.isTrue(bare, ids: Array(shown(g)), kinds: kinds) { return false }
            // "Photos" or "Photos 2026" on files that are no longer mostly photos.
            return !ImageKind.isPlainName(old.label)
        }
        // Which of the previous collections each file was in, so that a new one is compared only with those it shares files with.
        let theirs = Set(holds.keys.map { $0.lowercased() }), others = previous.filter { !theirs.contains($0.label.lowercased()) }
        var wasIn: [Int64: [Int]] = [:]
        for (i, c) in others.enumerated() { for f in Set(c.memberIDs) { wasIn[f, default: []].append(i) } }
        let sizes = others.map { Set($0.memberIDs).count }
        /// The previous collection most like this one, if six in ten of the files of both together are the same.
        func closest(to set: Set<Int64>) -> Cluster? {
            var shared: [Int: Int] = [:]
            for f in set { for i in wasIn[f] ?? [] { shared[i, default: 0] += 1 } }
            var best: (i: Int, like: Double)?
            for (i, n) in shared.sorted(by: { $0.key < $1.key }) {
                let like = Double(n) / Double(sizes[i] + set.count - n)
                if like > (best?.like ?? 0) { best = (i, like) }
            }
            return best.flatMap { $0.like >= 0.6 ? others[$0.i] : nil }
        }
        // A name the user typed is not lost because its collection grew, as the first books of a new library do: it goes to the
        // collection that has most of its files, when those are a fair part of that one and it is no other's.
        let sets = groups.map(shown), matches = sets.map(closest(to:))
        var owed: [Int: Cluster] = [:]
        let claimed = Set(matches.compactMap { $0?.label.lowercased() })
        var whereNow: [Int64: Int] = [:]
        for (i, s) in sets.enumerated() { for f in s { whereNow[f] = i } }
        for c in others where userNamed.contains(c.label.lowercased()) && !claimed.contains(c.label.lowercased()) {
            let counts = Dictionary(grouping: Set(c.memberIDs).compactMap { whereNow[$0] }, by: { $0 }).mapValues(\.count)
            guard let most = counts.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), most.value * 2 > c.memberIDs.count,
                  most.value * 5 >= sets[most.key].count, owed[most.key] == nil,
                  !userNamed.contains(matches[most.key]?.label.lowercased() ?? "") else { continue }
            owed[most.key] = c
        }
        for (index, g) in groups.enumerated() {
            let set = sets[index]
            var label = "", desc = "", why = ""
            if let old = owed[index] ?? matches[index], !used.contains(old.label.lowercased()), tidy(old.label) != nil, keepable(old, g) {
                // Kept, but without people's names; if only a name was left, it is named afresh.
                let cleaned = tidy(old.label) ?? ""
                (label, desc, why) = (cleaned, cleaned.isEmpty ? "" : old.description, old.rationale)
                used.insert(label.lowercased())
            }
            if index < anchors, label.isEmpty, let context = contexts[g[0]],
               let title = tidy(PathSafety.sanitizeComponent(context.title)), !title.isEmpty,
               !used.contains(title.lowercased()), !userTyped.contains(title.lowercased()) {
                label = title
                desc = context.reason
                why = context.reason
                used.insert(label.lowercased())
            }
            let scored = g.map { id in (id, g.reduce(0.0) { $0 + (edges[Pair(id, $1)] ?? 0) }) }
            out.append((label, desc, why, scored))
        }
        var wanted: [String: [Int64]] = [:]
        for (file, label) in pins where !label.isEmpty { wanted[label, default: []].append(file) }
        for (label, files) in mine { wanted[label, default: []] += files }
        for (label, ids) in wanted.sorted(by: { $0.key < $1.key }) {
            let members = ids.sorted().map { ($0, 0.0) }
            if let i = out.firstIndex(where: { $0.label.caseInsensitiveCompare(label) == .orderedSame }) {
                out[i].members += members
            } else {
                let old = previous.first { $0.label.caseInsensitiveCompare(label) == .orderedSame }
                out.append((label, old?.description ?? "", old?.rationale ?? "You created this group.", members))
            }
        }
        for (dir, ids) in datasets.sorted(by: { $0.key < $1.key }) {
            let pinned = Set(pins.keys).union(held.keys)
            let members = ids.filter { !pinned.contains($0) }.sorted().map { ($0, 0.0) }
            guard !members.isEmpty else { continue }
            let name = ClusterEngine.capWords(PathSafety.spaced((dir as NSString).lastPathComponent.replacingOccurrences(of: "[-_.]", with: " ", options: .regularExpression)).capitalized)
            var label = (name.split(separator: " ").count >= 3 ? name : name + " Dataset")
            if out.contains(where: { $0.label.lowercased() == label.lowercased() }) { label += " 2" }
            out.append((label, "\(members.count) files a program generated in \((dir as NSString).lastPathComponent).",
                        "Folders that differ only by a number: output of a tool, kept together.", members))
        }
        // Files that are away go back where they were: into the collection of the same name, or the one that now holds most of
        // their companions, or a collection of their own.
        for old in before {
            let ids = old.memberIDs.filter { away.contains($0) }
            guard !ids.isEmpty else { continue }
            let members = ids.map { ($0, 0.0) }
            let companions = Set(old.memberIDs).subtracting(away)
            var place = out.firstIndex { !$0.label.isEmpty && $0.label.caseInsensitiveCompare(old.label) == .orderedSame }
            if place == nil {
                var most = 0
                for (i, item) in out.enumerated() {
                    let shared = item.members.filter { companions.contains($0.0) }.count
                    if shared > most { most = shared; place = i }
                }
            }
            if let place { out[place].members += members } else { out.append((old.label, old.description, old.rationale, members)) }
        }
        stage?("kept names")
        let named = namedPhotos(try store.clusters(), files: files)
        try store.replaceClusters(out, tiers: tier.mapValues(\.rawValue), known: Set(available.map(\.id)))
        try await placePhotos(named: named)
        store.setSetting("namingVersion", namingVersion)
        stage?("saved")

        return try await nameUnnamed(progress: progress, isCancelled: isCancelled)
    }

    /// Takes the names Sheaf gave its collections off, so that `nameUnnamed` gives new ones. Names the person typed stay, and so do
    /// photo collections, which are named after what the photos show. Returns how many need a name.
    @discardableResult
    public func dropGivenNames() throws -> Int {
        let typed = Set((store.setting("userLabels") ?? "").split(separator: "\n").map(String.init))
        let given = try store.clusters().filter { !$0.label.isEmpty && !typed.contains($0.label.lowercased()) && !PhotoThemes.isTheme($0.label) }
        try store.db.transaction { for c in given { try store.db.run("UPDATE clusters SET label='', description='' WHERE id=?", [.int(c.id)]) } }
        return given.count
    }

    /// For when files have only left the library: every collection stays as it is without them, and one that lost most of its
    /// files gives up its name, to be named after what is left. Names the user typed stay. Returns how many need a name.
    @discardableResult
    public func nameAfterLeaving(since before: [Cluster]) throws -> Int {
        let typed = Set((store.setting("userLabels") ?? "").split(separator: "\n").map(String.init))
        let left = Dictionary(uniqueKeysWithValues: try store.clusters().map { ($0.id, $0.memberIDs.count) })
        let stale = before.filter { old in
            guard let n = left[old.id], !old.label.isEmpty, !typed.contains(old.label.lowercased()) else { return false }
            return n * 10 < old.memberIDs.count * 6
        }
        try store.db.transaction { for c in stale { try store.db.run("UPDATE clusters SET label='', description='' WHERE id=?", [.int(c.id)]) } }
        return stale.count
    }

    /// Names every collection that has no name yet, largest first. Safe to stop and run again: a run
    /// cut short (Sheaf quit while naming) picks up where it stopped. Saved names are first cleaned of
    /// people's names; any left empty are named again too.
    @discardableResult
    public func nameUnnamed(progress: @escaping (Int, Int) -> Void = { _, _ in },
                            isCancelled: @escaping () -> Bool = { false }) async throws -> [Cluster] {
        try tidyNames()
        let files = Dictionary(uniqueKeysWithValues: try store.files().filter { $0.status == .indexed }.map { ($0.id, $0) })
        let entityIndex = try store.entityIndex()
        let entityNames = try store.entityNames()
        var namesIn: [Int64: [Int64]] = [:]
        for (e, fs) in entityIndex { for f in fs { namesIn[f, default: []].append(e) } }
        stage?("names read")
        // A plain name stays on its collection until there is a better one.
        let unnamed = waitingForNames().sorted { $0.memberIDs.count > $1.memberIDs.count }
        // One at a time. With SHEAF_NAME_BATCH several go in one call, and a group the batch could not name is named on its own.
        var named: [Int64: (String, String, String)] = [:]
        let batchSize = ProcessInfo.processInfo.environment["SHEAF_NAME_BATCH"].flatMap(Int.init) ?? 1   // asked about several at once, every model mixes them up; the plain names stand there meanwhile
        func inputs(_ c: Cluster) -> (members: [FileRecord], shared: [String]) {
            // Counted from the files of the collection, not by going through every name in the library for each collection.
            let set = Set(c.memberIDs), enough = max(2, set.count / 2)
            var held: [Int64: Int] = [:]
            for f in set { for e in namesIn[f] ?? [] { held[e, default: 0] += 1 } }
            let shared = held.filter { $0.value >= enough }.keys
                .sorted { (entityIndex[$0]?.count ?? 0, $1) > (entityIndex[$1]?.count ?? 0, $0) }.prefix(5).compactMap { entityNames[$0] }
            return (c.memberIDs.compactMap { files[$0] }, shared)
        }
        // Pictures nobody has described get a plain name from evidence, not a guess from the writing model.
        var pictures = Set<Int64>()
        for c in unnamed { if let p = evidenceName(inputs(c).members) { named[c.id] = (p.0, p.1, p.1); pictures.insert(c.id) } }
        stage?("named after evidence")
        /// `label`, or something that tells it apart when another collection has it already.
        func apart(_ label: String, _ c: Cluster, _ members: [FileRecord], _ shared: [String], _ used: Set<String>) -> String {
            var unique = label, n = 2
            if used.contains(unique.lowercased()) {
                // A second "Educational Certificates" says what sets it apart before falling back to a number:
                // the kind of papers it mostly is, or the year most of its files are from.
                let kind = ClusterEngine.kindLabel(c.memberIDs, kinds: memberKinds(members))
                let years = members.map { f -> Int in
                    if let r = f.name.range(of: "(19|20)\\d{2}", options: .regularExpression), let y = Int(f.name[r]) { return y }
                    return Calendar.current.component(.year, from: Date(timeIntervalSince1970: f.mtime))
                }
                let year = Dictionary(grouping: years, by: { $0 }).max { $0.value.count < $1.value.count }?.key
                let words = label.split(separator: " ")
                let short = words.count >= 3 ? words.prefix(2).joined(separator: " ") : label
                // A word these files share and the rest of the library rarely uses ("Weather Station Logs").
                let lw = Set(label.lowercased().split(separator: " ").map(String.init))
                // Not for pictures: their words are the classifier's guesses ("easter egg") and stray marks.
                let distinct = pictures.contains(c.id) ? nil : (try? keywordName(members: members, sharedEntities: shared))?.0
                    .split(separator: " ").map(String.init).first { !lw.contains($0.lowercased()) && $0.count >= 3 }
                let options = [distinct.map { ClusterEngine.capWords("\($0) \(short)") },
                               kind == "Related Files" ? nil : kind, year.map { "\(short) \($0)" }].compactMap { $0 }
                // A qualifier is checked like any name: never part of the owner's name ("Kash" from "Arjun").
                let ownerBits = ownerNames.flatMap { Store.normalizeEntity($0).split(separator: " ").map(String.init) }
                let clean = options.compactMap { o -> String? in
                    let first = o.split(separator: " ").first.map { String($0).lowercased() } ?? ""
                    if ownerBits.contains(where: { $0.contains(first) && first.count >= 3 }) || personWords.contains(first) { return nil }
                    return tidy(o)
                }
                if let pick = clean.first(where: { !used.contains($0.lowercased()) }) { unique = pick }
            }
            // The month most of them are from tells two piles apart; a number tells nobody anything.
            if used.contains(unique.lowercased()), !label.contains(" ") {
                let f = DateFormatter(); f.dateFormat = "MMM yyyy"; f.locale = Locale(identifier: "en_US_POSIX")
                var months: [String: Int] = [:]
                for member in members { months[f.string(from: Date(timeIntervalSince1970: member.mtime)), default: 0] += 1 }
                let common: [String] = months.keys.sorted { a, b in
                    let x = months[a] ?? 0, y = months[b] ?? 0
                    return x == y ? a < b : x > y
                }
                for m in common where !used.contains("\(label) \(m)".lowercased()) { unique = "\(label) \(m)"; break }
            }
            while used.contains(unique.lowercased()) { unique = "\(label) \(n)"; n += 1 }
            return unique
        }
        // No collection goes without a name, not while the AI is still writing it and not when it is stopped or has no answer.
        // Until then the words of its files stand in for it. They are noted as plain, so the AI has another go at them later.
        var standing: [Int64: String] = [:]
        for c in unnamed where !c.label.isEmpty { standing[c.id] = c.label }
        let bare = unnamed.filter { standing[$0.id] == nil }
        // A hundred at a time: worked out first, then written in one change with the note that they are plain.
        for start in stride(from: 0, to: bare.count, by: 100) {
            var used = store.labelsInUse(besides: 0), made: [(c: Cluster, label: String, about: String, why: String)] = []
            lookAhead(bare[start..<min(start + 100, bare.count)].map { inputs($0).members })
            for c in bare[start..<min(start + 100, bare.count)] {
                let (members, shared) = inputs(c)
                let r = named[c.id] ?? plainName(members: members, sharedEntities: shared)
                let label = apart(stays(r.0) ? r.0 : "Related Files", c, members, shared, used)
                used.insert(label.lowercased())
                made.append((c, label, r.1, r.2))
            }
            try store.db.transaction {
                // Named by the person in the meantime: theirs stays.
                made = try made.filter { try store.db.query("SELECT 1 AS x FROM clusters WHERE id=? AND label=''", [.int($0.c.id)]).first != nil }
                for m in made { try store.replacePlainName(m.c.id, was: "", label: m.label, description: m.about, rationale: m.why) }
                // Without a writing model, what pictures and kinds of paper say for themselves is as good as it gets.
                store.notePlainLabels(made.filter { !plainNames || named[$0.c.id] == nil }.map(\.label))
            }
            for m in made { standing[m.c.id] = m.label }
        }
        tellingLock.withLock { tellingSeen = [:] }
        stage?("plain names")
        if plainNames { progress(unnamed.count, unnamed.count); return try store.clusters() }
        for (i, c) in unnamed.enumerated() {
            if isCancelled() { break }
            progress(i, unnamed.count)
            if i % batchSize == 0, batchSize > 1,
               ProcessInfo.processInfo.environment["SHEAF_NAMER"] != "keywords" {
                let batch = Array(unnamed[i..<min(i + batchSize, unnamed.count)]).filter { named[$0.id] == nil }
                if !batch.isEmpty, let got = try? await nameBatch(batch.map(inputs)) {
                    for (c2, r) in zip(batch, got) { if let r { named[c2.id] = (r.0, r.1, r.1) } }
                }
            }
            let (members, shared) = inputs(c)
            let result: (String, String, String)
            if let r = named[c.id] { result = r }
            else if let r = try? await name(members: members, sharedEntities: shared) { result = r }
            else { continue }
            var (label, desc, why) = result
            // A name that the next look at the names would take away again (a file's name, only people's names) is no name.
            if !stays(label) {
                let plain = plainName(members: members, sharedEntities: shared)
                (label, desc, why) = stays(plain.0) ? plain : ("Related Files", plain.1, plain.2)
            }
            // Another run may have named collections meanwhile: check against what is saved now. A name that only stands in on a
            // collection whose turn is still to come does not keep this one from having it.
            let was = standing.removeValue(forKey: c.id) ?? ""
            // Named by the person while the AI was at it: theirs stays.
            guard try store.db.query("SELECT label FROM clusters WHERE id=?", [.int(c.id)]).first?["label"].string == was else { continue }
            let later = Set(standing.values.map { $0.lowercased() })
            let taken = store.labelsInUse(besides: c.id)
            var unique = apart(label, c, members, shared, taken.subtracting(later))
            if !stays(unique) { var n = 2; repeat { unique = "\(label) \(n)"; n += 1 } while taken.contains(unique.lowercased()) }
            if let (other, old) = standing.first(where: { $0.value.caseInsensitiveCompare(unique) == .orderedSame }), let o = unnamed.first(where: { $0.id == other }) {
                let (theirs, names) = inputs(o)
                let new = apart(old, o, theirs, names, taken.union([unique.lowercased()]))
                try store.db.run("UPDATE clusters SET label=? WHERE id=?", [.text(new), .int(other)])
                try store.db.run("UPDATE pins SET label=? WHERE label=?", [.text(new), .text(old)])
                store.notePlainLabel(new, plain: true, insteadOf: old)
                standing[other] = new
            }
            try store.replacePlainName(c.id, was: was, label: unique, description: desc, rationale: why)
            store.notePlainLabel(unique, plain: false, insteadOf: was)
        }
        progress(unnamed.count, unnamed.count)
        return try store.clusters()
    }

    func jaccard(_ a: Set<Int64>, _ b: Set<Int64>) -> Double {
        let u = a.union(b).count
        return u == 0 ? 0 : Double(a.intersection(b).count) / Double(u)
    }

    /// Human-readable reason a file sits in its group, built from stored relationships.
    public static func explainMembership(fileID: Int64, cluster: Cluster, store: Store, includeRationale: Bool = true) throws -> String {
        let members = Set(cluster.memberIDs)
        var byOther: [Int64: [Relationship]] = [:]
        for r in try store.relationships(fileID: fileID) where members.contains(r.other(fileID)) {
            byOther[r.other(fileID), default: []].append(r)
        }
        let ranked = byOther.sorted { $0.value.reduce(0) { $0 + $1.weight } > $1.value.reduce(0) { $0 + $1.weight } }.prefix(2)
        var parts: [String] = []
        for (other, rs) in ranked {
            guard let f = try store.file(other) else { continue }
            let bits = rs.map { r -> String in
                r.kind == "semantic" ? "\(Int((r.weight * 100).rounded()))% similar in meaning"
                    : r.explanation.replacingOccurrences(of: "Both mention", with: "both mention").replacingOccurrences(of: ".", with: "")
            }
            parts.append("“\(f.name)” (\(bits.joined(separator: "; ")))")
        }
        var s = includeRationale ? cluster.rationale.trimmingCharacters(in: .whitespaces) : ""
        if !parts.isEmpty { s += (s.isEmpty ? "" : " ") + "Closest to \(parts.joined(separator: " and "))." }
        return s
    }

    /// A few words on what a file shares with the rest of its group, for the Organise list:
    /// "Mentions Suresh Rao, rent", "About leases, deposits". Rules only; empty when nothing specific is known.
    public static func briefReason(fileID: Int64, cluster: Cluster, store: Store) -> String {
        let members = Set(cluster.memberIDs)
        let rels = ((try? store.relationships(fileID: fileID)) ?? []).filter { members.contains($0.other(fileID)) }
            .sorted { $0.weight > $1.weight }
        // Names the file shares with another member: "Both mention A, B."
        for r in rels where r.kind != "semantic" && r.explanation.hasPrefix("Both mention ") {
            let names = r.explanation.dropFirst("Both mention ".count).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
                .components(separatedBy: ", ").filter { !$0.isEmpty }
            if !names.isEmpty { return "Mentions " + names.prefix(2).joined(separator: ", ") }
        }
        // Topics it has in common with its closest relative.
        if let me = try? store.file(fileID) {
            for r in rels {
                guard let other = try? store.file(r.other(fileID)) else { continue }
                let shared = me.topics.filter { t in other.topics.contains { $0.caseInsensitiveCompare(t) == .orderedSame } }
                if !shared.isEmpty { return "About " + shared.prefix(2).joined(separator: ", ") }
            }
            if let top = rels.first, let other = try? store.file(top.other(fileID)) {
                let n = (other.name as NSString).deletingPathExtension
                return "Similar to " + (n.count > 28 ? String(n.prefix(27)) + "…" : n)
            }
        }
        return ""
    }
}
