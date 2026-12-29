import Foundation

/// What Sheaf would rather ask than guess about a collection.
public enum CollectionDoubt: Equatable, Sendable {
    /// The files may have little to do with each other. Asked first: a name for a pile that is no collection helps nobody.
    case together
    /// They belong together, but the files do not bear the name out. `ideas` are names made from their own words.
    case name(ideas: [String])

    /// `linked` is how many of all pairs of files are tied to each other, `borneOut` how many of the files say something of the
    /// name. Both from 0 to 1. `sure` is a name that needs no asking: typed by the person, or what the files plainly are.
    static func judge(files n: Int, linked: Double, borneOut: Double, sure: Bool) -> (together: Bool, name: Bool) {
        if sure { return (false, false) }
        // In a large collection not every file knows every other.
        let holds = linked >= (n <= 10 ? 0.55 : 0.3) || borneOut >= 0.6
        return holds ? (false, borneOut < 0.6) : (true, false)
    }
}

extension ClusterEngine {
    /// How many of the files say something of the name: one of its words, in their own name or on their first page. A word counts in
    /// another form too ("Certificates" and "certification"). Words that fit any pile ("Documents") do not count.
    static func borneOut(_ label: String, by texts: [String]) -> Double {
        func split(_ t: String) -> [String] { t.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init) }
        let small: Set<String> = ["and", "the", "for", "with", "from"]
        var words: [String] = []
        for w in split(label) where w.count >= 3 && !w.allSatisfy(\.isNumber) && !vague.contains(w) && !small.contains(w) {
            let keep = Int((Double(w.count) * 0.65).rounded())
            words.append(w.count <= 4 ? w : String(w.prefix(max(4, keep))))
        }
        guard !words.isEmpty, !texts.isEmpty else { return 0 }
        var yes = 0
        for t in texts {
            let own = split(t)
            if own.contains(where: { w in words.contains { w.hasPrefix($0) } }) { yes += 1 }
        }
        return Double(yes) / Double(texts.count)
    }

    /// What to ask about one collection that has its name, or nil when there is nothing to ask. `used` are the names, in lower
    /// case, that other collections have.
    public func doubt(about c: Cluster, used: Set<String>) -> CollectionDoubt? {
        let label = c.label
        guard !label.isEmpty, c.memberIDs.count >= 2 else { return nil }
        let typed = Set((store.setting("userLabels") ?? "").split(separator: "\n").map(String.init))
        guard !typed.contains(label.lowercased()), !PhotoThemes.isTheme(label), !c.rationale.hasPrefix("Folders that differ only"),
              !((try? store.pins()) ?? [:]).values.contains(where: { $0.caseInsensitiveCompare(label) == .orderedSame }) else { return nil }
        let some = Array(c.memberIDs.prefix(40))
        let members = some.compactMap { (try? store.file($0)) ?? nil }
        guard members.count >= 2 else { return nil }
        // "Payslips" on payslips: the name is what the files are.
        let bare = label.replacingOccurrences(of: " +[0-9]+$", with: "", options: .regularExpression)
        if let plain = evidenceName(members), plain.0.caseInsensitiveCompare(bare) == .orderedSame { return nil }
        let texts: [String] = members.map { f in
            let page: String = (try? store.excerpt(fileID: f.id, maxChars: 1500)) ?? ""
            return (f.name as NSString).deletingPathExtension + " " + page
        }
        let told = ClusterEngine.isUseful(label, places: []) ? ClusterEngine.borneOut(label, by: texts) : 0
        let kept = store.keptTogether().contains(label.lowercased())
        let verdict = CollectionDoubt.judge(files: members.count, linked: kept ? 1 : store.linkedShare(of: members.map(\.id)), borneOut: told, sure: false)
        if verdict.together { return .together }
        guard verdict.name else { return nil }
        let kind = ClusterEngine.kindLabel(members.map(\.id), kinds: memberKinds(members))
        var ideas: [String] = []
        var tries: [String] = []
        if let words = try? keywordName(members: members, sharedEntities: []) { tries.append(words.0) }
        if kind != "Related Files" { tries.append(kind) }
        for idea in tries where ClusterEngine.isUseful(idea, places: []) && !used.contains(idea.lowercased()) && !ideas.contains(idea) { ideas.append(idea) }
        return .name(ideas: ideas)
    }
}

extension Store {
    /// The share of all pairs among these files that are tied to each other in any way.
    func linkedShare(of ids: [Int64]) -> Double {
        guard ids.count >= 2 else { return 0 }
        let list = ids.map(String.init).joined(separator: ",")
        let n = (try? db.query("SELECT count(*) n FROM (SELECT DISTINCT a, b FROM relationships WHERE a IN (\(list)) AND b IN (\(list)))"))?.first?["n"].int ?? 0
        return min(1, Double(n) / (Double(ids.count * (ids.count - 1)) / 2))
    }
    /// Collections the person said do belong together, by lower-case name.
    func keptTogether() -> Set<String> { Set((setting("keptTogether") ?? "").split(separator: "\n").map(String.init)) }
    public func keepTogether(_ label: String) { setSetting("keptTogether", keptTogether().union([label.lowercased()]).sorted().joined(separator: "\n")) }
    /// The name is right: it is not asked about again, and it stays through sorting like one the person typed.
    public func keepName(_ label: String) { rememberUserLabel(label) }
}
