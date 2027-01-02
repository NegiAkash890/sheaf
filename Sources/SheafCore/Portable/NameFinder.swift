import Foundation

/// Finds the people, places and organisations in a text by lists and by what stands around a word, for computers without Apple's
/// language tools. The lists are Resources/Reader/known.txt: first names, family names, places and ordinary words.
enum NameFinder {
    struct Lists {
        var first: Set<String> = [], last: Set<String> = [], big: Set<String> = [], places: Set<String> = [], common: Set<String> = []
        init() {}
        init(_ text: String) {
            var part = "", kept: [String: Set<String>] = [:]
            for l in text.split(whereSeparator: \.isNewline) {
                if l.first == "[" { part = String(l.dropFirst().dropLast()) } else { kept[part, default: []].insert(String(l)) }
            }
            first = kept["first"] ?? []; last = kept["last"] ?? []; common = kept["common"] ?? []
            // The places everyone knows, which win over a first name ("Sydney"); the rest does not.
            big = (kept["big"] ?? []).union(EntityRules.places)
            places = (kept["places"] ?? []).union(big)
        }
    }
    static let lists: Lists = {
        guard let folder = WordReader.shared?.folder, let t = try? String(contentsOf: folder.appendingPathComponent("known.txt"), encoding: .utf8) else { return Lists() }
        return Lists(t)
    }()

    private static let titles: Set<String> = ["mr", "mrs", "ms", "miss", "dr", "prof", "shri", "smt", "sri", "master", "kumari"]
    private static let after: Set<String> = ["bhai", "didi", "ji", "uncle", "aunty", "aunt", "saab", "sahib", "sir", "madam", "kaka", "kaki", "mausi", "chacha", "anna", "akka"]
    private static let greetings: Set<String> = ["dear", "hi", "hello", "hey", "thanks", "thank", "regards", "sincerely", "love", "cheers"]
    private static let kin: Set<String> = ["mother", "father", "wife", "husband", "son", "daughter", "sister", "brother", "cousin", "uncle", "aunt", "landlord", "tenant", "landlady",
        "teacher", "nephew", "niece"]
    private static let beforePerson: Set<String> = kin.union(["by", "with", "call", "ask", "tell", "told", "asked", "and", "from", "for", "to", "of", "name", "signed", "paid", "owes", "cc", "attn",
        "contact", "author", "friend"])
    private static let beforePlace: Set<String> = ["in", "at", "near", "via", "from", "to", "around", "towards", "visit", "reach", "reached", "leave", "through", "outside", "toward", "of"]
    private static let afterPerson: Set<String> = ["said", "says", "will", "is", "was", "has", "had", "asked", "wants", "owes", "paid", "can", "told", "sent", "called", "came", "brought", "thinks",
        "knows", "likes", "would", "took", "and", "pays", "brings", "buys", "made", "makes", "gave", "got", "to", "did", "does", "wrote", "writes", "lent", "booked"]
    private static let speaking: Set<String> = ["said", "says", "asked", "wants", "owes", "paid", "told", "sent", "called", "brought", "thinks", "likes"]
    private static let days: Set<String> = Set("monday tuesday wednesday thursday friday saturday sunday mon tue tues wed thu thur thurs fri sat sun january february march april may june july august september october november december jan feb mar apr jun jul aug sep sept oct nov dec today tomorrow yesterday".split(separator: " ").map(String.init))
    private static let peoples: Set<String> = Set("english hindi marathi french german spanish portuguese italian tamil telugu bengali gujarati punjabi urdu malayalam kannada sanskrit japanese chinese korean russian arabic dutch latin greek indian british american european irish welsh scottish norwegian".split(separator: " ").map(String.init))
    private static let firms: Set<String> = EntityRules.thingEnds.union(["company", "co", "trust", "clinic", "motors", "traders", "enterprises", "stores", "bakery", "press", "garage"])
    private static let ground: Set<String> = EntityRules.placeWords.union(["island", "islands", "river", "hill", "hills", "valley", "point", "bay", "lake", "fort", "cape", "mount", "province", "county",
        "park", "bridge", "castle"])
    private static let sides: Set<String> = ["new", "north", "south", "east", "west", "upper", "lower", "old"]
    private static let links: Set<String> = ["do", "de", "da", "van", "von", "bin", "del", "la"]

    /// Small letters without accents, and without the 's of "Riya's".
    static func plain(_ w: String) -> String {
        var s = w
        if let l = s.last, l == "s" || l == "S", let q = s.dropLast().last, q == "'" || q == "’" { s.removeLast(2) } else if s.last == "'" || s.last == "’" { s.removeLast() }
        return s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
    }

    private struct Token { let text: String; let from: Int; let to: Int; let line: Int; var isCapital: Bool { text.first.map { $0.isLetter && $0.isUppercase } ?? false } }

    /// Words, numbers and marks, each with where it stands.
    private static func tokens(_ c: [Character]) -> [Token] {
        var out: [Token] = [], i = 0, line = 0
        out.reserveCapacity(c.count / 4)
        while i < c.count {
            let x = c[i]
            if x.isNewline { out.append(Token(text: "\n", from: i, to: i + 1, line: line)); line += 1; i += 1; continue }
            if x.isWhitespace { i += 1; continue }
            var j = i + 1
            if x.isLetter {
                while j < c.count, c[j].isLetter || ((c[j] == "'" || c[j] == "’") && j + 1 < c.count && c[j + 1].isLetter) { j += 1 }
            } else if x.isNumber { while j < c.count, c[j].isNumber { j += 1 } }
            out.append(Token(text: String(c[i..<j]), from: i, to: j, line: line)); i = j
        }
        return out
    }

    /// Every name in the text, in order, as often as it is there.
    static func find(_ text: String, _ k: Lists = lists) -> [(name: String, type: String)] {
        let c = Array(text), t = tokens(c)
        guard !t.isEmpty, !k.common.isEmpty else { return [] }
        let small = Set(t.lazy.map(\.text).filter { $0.first?.isLowercase == true && $0 == $0.lowercased() })
        var times: [String: Int] = [:]
        for x in t where x.isCapital { times[bare(x.text), default: 0] += 1 }
        // Lines all in capitals: a heading, where a capital says nothing.
        let shouted = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { l -> Bool in
            var all = 0, up = 0
            for x in l where x.isLetter { all += 1; if x.isUppercase { up += 1 } }
            return all >= 6 && up * 10 >= all * 8
        }
        var out: [(name: String, type: String)] = [], i = 0
        while i < t.count {
            guard t[i].isCapital else { i += 1; continue }
            var j = i
            while !ends(t[j].text) {
                var n = j + 1
                if n < t.count, t[n].text == ".", t[j].text.count == 1 || titles.contains(plain(t[j].text)) { n += 1 }
                if n < t.count, t[n].isCapital, t[n].from - t[j].to <= 2, (t[n - 1].to..<t[n].from).allSatisfy({ c[$0] == " " }), t[n].from - t[n - 1].to <= 1 { j = n }
                else if n + 1 < t.count, links.contains(t[n].text), t[n + 1].isCapital, t[n].from - t[j].to == 1 { j = n + 1 }
                else { break }
            }
            let run = t[i...j].filter { $0.text != "." }.map(\.text), before = i > 0 ? t[i - 1].text : "\n", next = j + 1 < t.count ? t[j + 1].text : "\n"
            let start = ".!?:\n-•*(#>|\"".contains(before) || before.first?.isNumber == true
            let chat = next == ":" && (before == "\n" || before == "-" || before == "]")
            out += judge(run, before: plain(before), next: plain(next), start: start, chat: chat, shouted: shouted.indices.contains(t[j].line) && shouted[t[j].line], small, times, k)
            i = j + 1
        }
        return out
    }
    private static func ends(_ w: String) -> Bool { w.hasSuffix("'s") || w.hasSuffix("’s") || w.hasSuffix("'") || w.hasSuffix("’") }
    private static func bare(_ w: String) -> String { w.hasSuffix("'s") || w.hasSuffix("’s") ? String(w.dropLast(2)) : w }

    private static func judge(_ run: [String], before: String, next: String, start began: Bool, chat: Bool, shouted: Bool, _ small: Set<String>, _ times: [String: Int], _ k: Lists) -> [(name: String, type: String)] {
        var words = run[...], b = run.map(plain)[...], before = before, start = began, titled = false, greeted = false
        let owns = run.last.map { $0.hasSuffix("'s") || $0.hasSuffix("’s") } ?? false
        func drop() { words = words.dropFirst(); b = b.dropFirst() }
        func ordinary(_ w: String) -> Bool {
            if days.contains(w) || EntityRules.ordinary.contains(w) || peoples.contains(w) || greetings.contains(w) { return true }
            if EntityRules.things.contains(w) { return false }
            let c = k.common
            guard c.contains(w) || (w.hasSuffix("s") && c.contains(String(w.dropLast()))) || (w.hasSuffix("ed") && (c.contains(String(w.dropLast(2))) || c.contains(String(w.dropLast()))))
                || (w.hasSuffix("ing") && (c.contains(String(w.dropLast(3))) || c.contains(w.dropLast(3) + "e"))) else { return false }
            return !(k.first.contains(w) && !small.contains(w))
        }
        // "Harbour Bank" is one name; of "Call Harbour Bank" at the start of a line the first word goes.
        func isOne() -> Bool { b.count > 1 && (firms.contains(b.last!) || ground.contains(b.last!)) && (!start || b.count == 2) }
        while let f = b.first, !titled {
            if titles.contains(f) { titled = true; drop(); continue }
            guard ordinary(f), !isOne(), !k.places.contains(b.joined(separator: " ")) else { break }
            greeted = greeted || greetings.contains(f); before = f; start = false; drop()
        }
        while let l = b.last, ordinary(l), !(b.count > 1 && (EntityRules.thingEnds.contains(l) || EntityRules.placeWords.contains(l))), !k.places.contains(b.joined(separator: " ")),
              !(titled && b.count == 1), !after.contains(l), !(b.count > 1 && k.last.contains(l) && k.first.contains(b.first!)) { words = words.dropLast(); b = b.dropLast() }
        guard let first = b.first, let last = b.last else { return [] }
        func name(_ w: ArraySlice<String>) -> String { w.map(bare).joined(separator: " ") }
        let all = name(words)
        if titled { return [(all, "person")] }
        if b.count > 1 {
            let full = b.joined(separator: " ")
            if after.contains(last) { return b.count <= 3 ? [(name(words.dropLast()), "person")] : [] }
            if k.places.contains(full) { return [(all, "place")] }
            if firms.contains(last) { return [(all, "organisation")] }
            if b.contains(where: ground.contains) { return [(all, "place")] }
            // "North Goa", not somebody called North.
            if sides.contains(first), b.dropFirst().allSatisfy(k.places.contains) { return [(all, "place")] }
            if b.count <= 4 {
                // "Link Archer C" is a thing with a letter for its kind; "Suresh R" is somebody.
                let odd = b.contains { k.common.contains($0) && !k.first.contains($0) && !k.last.contains($0) } || (last.count == 1 && k.common.contains(first))
                let person = k.first.contains(first) || k.last.contains(last) || (k.last.contains(first) && k.first.contains(last))
                if !odd, person { return [(all, "person")] }
                if k.first.contains(first), k.last.contains(last) { return [(all, "person")] }
            }
            if b.contains(where: k.places.contains), b.allSatisfy({ k.places.contains($0) || sides.contains($0) }) { return [(all, "place")] }
            if shouted { return [] }
            // Several names side by side.
            let each = zip(words, b).compactMap { w, x -> (name: String, type: String)? in
                if k.places.contains(x), !k.first.contains(x) { return (bare(w), "place") }
                return k.first.contains(x) && !k.common.contains(x) ? (bare(w), "person") : nil
            }
            if !each.isEmpty { return each }
            return !start && b.count <= 4 && !b.allSatisfy(k.common.contains) ? [(all, "organisation")] : []
        }
        let w = first
        guard w.count >= 3 else { return [] }
        let seen = times[all] ?? 1, common = k.common.contains(w), isFirst = k.first.contains(w), isLast = k.last.contains(w), lower = small.contains(w)
        if all == all.uppercased(), all.count <= 5, !shouted, !isFirst {
            return !common && !days.contains(w) && all.allSatisfy(\.isLetter) ? [(all, "organisation")] : []
        }
        if EntityRules.things.contains(w) { return [(all, "organisation")] }
        let likePerson = chat || greeted || owns || beforePerson.contains(before) || afterPerson.contains(next) || after.contains(next), likePlace = beforePlace.contains(before)
        if k.places.contains(w), !chat, !greeted, !lower, !(common && start),
           !isFirst || (k.big.contains(w) && !owns && (!afterPerson.contains(next) || ["and", "to", "is", "was", "has"].contains(next))) || (likePlace && !["from", "to", "of"].contains(before)) {
            return [(all, "place")]
        }
        guard !lower else { return [] }
        if common, ["the", "a", "an", "this", "that", "our", "your", "my", "no", "some"].contains(before) { return [] }
        if isFirst { return !common || (likePerson && !start) || (chat && seen > 1) ? [(all, "person")] : [] }
        guard !common else { return [] }
        if isLast {
            if ["in", "at", "near", "via", "reach", "visit"].contains(before) { return [(all, "place")] }
            if likePerson || !start { return [(all, "person")] }
        }
        guard !shouted else { return [] }
        if (chat && seen > 1) || greeted || after.contains(next) || (owns && !start) || kin.contains(before) { return [(all, "person")] }
        if likePlace, !start, before != "of" { return [(all, "place")] }
        return speaking.contains(next) ? [(all, "person")] : []
    }

    // MARK: Words that say something

    private static let empty: Set<String> = Set("""
        a an the and or but nor so yet if then else than as at by for from in into of off on onto out over to up with without within upon i me my mine myself we us our ours ourselves you your yours yourself he him his himself she her hers herself it its itself they them their theirs themselves this that these those who whom whose which what when where why how is am are was were be been being have has had having do does did doing done will would shall should can could may might must ought not no yes all any both each few more most other some such only own same too very just also again once here there now ever never always often sometimes because while until although though since unless whether either neither every everyone everything someone something anyone anything nobody nothing about above across after against along among around before behind below beneath beside besides between beyond despite down during except inside like near outside past per plus regarding round through throughout toward towards under underneath unlike via really quite rather almost already still even much many well away back please thanks
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    /// Names, things, qualities and numbers of three letters or more, in small letters. What only holds a sentence together is left out.
    static func words(_ s: String) -> [String] {
        var out: [String] = [], word = ""
        func end() {
            defer { word = "" }
            while word.last == "'" || word.last == "’" { word.removeLast() }
            guard word.count >= 3 else { return }
            let w = word.lowercased()
            if empty.contains(w) || SemanticSearch.helperVerbs.contains(w) || (w.hasSuffix("ly") && w.count > 5 && lists.common.contains(String(w.dropLast(2)))) { return }
            out.append(w)
        }
        for c in s { if c.isLetter || c.isNumber || ((c == "'" || c == "’") && !word.isEmpty) || (c == "." && word.last?.isNumber == true) { word.append(c) } else { end() } }
        end()
        return out
    }
}
