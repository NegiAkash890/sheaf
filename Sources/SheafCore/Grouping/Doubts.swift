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
        let words = label.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            .filter { $0.count >= 3 && !$0.allSatisfy(\.isNumber) && !vague.contains($0) && !["and", "the", "for", "with", "from"].contains($0) }
            .map { $0.count <= 4 ? $0 : String($0.prefix(max(4, Int((Double($0.count) * 0.65).rounded())))) }
        guard !words.isEmpty, !texts.isEmpty else { return 0 }
        let yes = texts.filter { t in
            let own = t.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            return own.contains { w in words.contains { w.hasPrefix($0) } }
        }.count
        return Double(yes) / Double(texts.count)
    }

    /// What to ask about one collection that has its name, or nil when there is nothing to ask.
    public func doubt(about c: Cluster) -> CollectionDoubt? {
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
        let texts = members.map { f in
            (f.name as NSString).deletingPathExtension.replacingOccurrences(of: "[_\\-.]+", with: " ", options: .regularExpression) + " " + ((try? store.excerpt(fileID: f.id, maxChars: 1500)) ?? "")
        }
        let told = ClusterEngine.isUseful(label, places: []) ? ClusterEngine.borneOut(label, by: texts) : 0
        let kept = store.keptTogether().contains(label.lowercased())
        let verdict = CollectionDoubt.judge(files: members.count, linked: kept ? 1 : store.linkedShare(of: members.map(\.id)), borneOut: told, sure: false)
        if verdict.together { return .together }
        guard verdict.name else { return nil }
        let used = Set(((try? store.clusters()) ?? []).map { $0.label.lowercased() })
        let kind = ClusterEngine.kindLabel(members.map(\.id), kinds: memberKinds(members))
        var ideas: [String] = []
        for idea in [(try? keywordName(members: members, sharedEntities: []))?.0, kind == "Related Files" ? nil : kind].compactMap({ $0 })
            where ClusterEngine.isUseful(idea, places: []) && !used.contains(idea.lowercased()) && !ideas.contains(idea) { ideas.append(idea) }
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
