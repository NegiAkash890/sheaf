import Foundation

/// Apple's name tagger finds names well but often gets their kind wrong ("Python" as a person,
/// "Play Store" as a place). These rules fix the common cases for free; `EntityVerifier` asks the
/// local reasoning model about the names Sheaf actually shows.
public enum EntityRules {
    /// Brands, apps, languages, exams, degrees and other well-known things.
    static let things: Set<String> = [
        "python", "java", "javascript", "typescript", "swift", "swiftui", "kotlin", "rust", "golang", "c", "c++", "sql", "mysql",
        "postgresql", "postgres", "mongodb", "html", "css", "react", "react native", "angular", "vue", "node", "nodejs", "node js",
        "django", "flask", "spring", "docker", "kubernetes", "aws", "azure", "gcp", "firebase", "excel", "ms excel", "word",
        "powerpoint", "tableau", "power bi", "figma", "notion", "jira", "slack", "github", "gitlab", "git", "linux", "android",
        "ios", "macos", "windows", "xcode", "claude", "chatgpt", "gpt", "gemini", "copilot", "openai", "anthropic", "ollama",
        "google", "google play", "play store", "google play store", "app store", "apple", "microsoft", "meta", "youtube",
        "instagram", "linkedin", "facebook", "whatsapp", "twitter", "x", "reddit", "telegram", "zomato", "swiggy", "paytm",
        "phonepe", "gpay", "google pay", "upi", "tata neu", "tata", "flipkart", "amazon", "myntra", "ola", "uber", "coursera",
        "udemy", "orbit learning", "mba", "pgdm", "btech", "b tech", "mtech", "bca", "mca", "ece", "cse", "cat", "gmat", "gre", "nmat",
        "snap", "xat", "jee", "neet", "aadhar", "aadhaar", "pan", "gst", "pf", "epf", "ppf", "uan", "esi", "emi", "kyc", "api",
        "sdk", "ui", "ux", "seo", "crm", "erp", "saas", "mvp", "kpi", "okr", "ngo", "cms", "pdf", "ai", "ml", "llm", "aiesec",
    ]
    /// Common places the tagger mislabels.
    static let places: Set<String> = [
        "india", "delhi", "new delhi", "noida", "greater noida", "gurgaon", "gurugram", "mumbai", "bombay", "bangalore",
        "bengaluru", "chennai", "kolkata", "hyderabad", "pune", "jaipur", "lucknow", "ghaziabad", "faridabad", "chandigarh",
        "dehradun", "manipal", "worli", "goa", "uttar pradesh", "maharashtra", "karnataka", "haryana", "punjab", "rajasthan",
        "uttarakhand", "kerala", "tamil nadu", "gujarat", "bihar", "west bengal", "usa", "united states", "uk",
        "united kingdom", "london", "germany", "berlin", "dubai", "singapore", "japan", "tokyo", "canada", "australia",
    ]
    /// A name ending in one of these is a company, product or institution.
    static let thingEnds: Set<String> = [
        "store", "app", "apps", "pay", "play", "cloud", "drive", "ltd", "limited", "inc", "pvt", "corp", "corporation", "bank",
        "services", "technologies", "technology", "tech", "labs", "software", "analytics", "university", "college", "school",
        "institute", "portal", "foundation", "academy", "solutions", "systems", "platform", "studio", "studios", "group",
        "exchange", "api", "os", "ai", "network", "media", "games", "club", "society", "council", "board", "ministry",
    ]
    /// A name containing one of these is an address or area.
    static let placeWords: Set<String> = [
        "road", "street", "marg", "nagar", "sector", "colony", "lane", "avenue", "district", "village", "enclave", "vihar",
        "puram", "bagh", "chowk", "market", "block", "phase", "villa", "casa", "hotel", "resort", "residency",
        "apartment", "apartments", "tower", "towers", "homestay", "inn", "beach", "fort", "lake", "palace", "temple",
        "airport", "station", "mall", "hospital", "hostel", "cafe",
    ]
    /// Words written before a place's name ("Fort Aguada", "Lake Pichola"). The tagger often keeps only the
    /// second word and calls it a person.
    static let placePrefixes: Set<String> = [
        "fort", "lake", "mount", "mt", "port", "villa", "hotel", "casa", "cafe", "resort", "temple", "palace", "beach",
        "airport", "hostel", "cape", "isle", "island", "bay", "river",
    ]
    /// True when the text has the name right after a place word, so it is a place.
    public static func followsPlaceWord(_ name: String, in text: String) -> Bool {
        let p = "(?i)\\b(" + placePrefixes.sorted().joined(separator: "|") + ")\\s+" + NSRegularExpression.escapedPattern(for: name) + "\\b"
        return text.range(of: p, options: .regularExpression) != nil
    }

    /// True when the text also uses the word in lowercase, as itself or with an ending (bake, baking, bakes).
    public static func usedAsWord(_ name: String, in text: String) -> Bool {
        let l = name.lowercased()
        guard l != name, l.count >= 3, l.allSatisfy(\.isLetter) else { return false }
        let stem = l.hasSuffix("e") ? String(l.dropLast()) : l
        let forms = Set([l, l + "s", l + "es", l + "ed", stem + "ing", stem + "ed"])
        // Not inside an email address, a web address or a user name ("asha@...", "rao.a").
        let p = "(?<![@.\\w])(" + forms.sorted().map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|") + ")(?![@\\w]|\\.\\w)"
        return text.range(of: p, options: .regularExpression) != nil
    }

    /// A name containing one of these is a school or institute, even when written like a person's name
    /// ("HILL VIEW DPS CEN" is a DPS school).
    static let institutionWords: Set<String> = [
        "dav", "dps", "kendriya", "vidyalaya", "vidyalay", "iit", "iim", "nit", "imi", "aiims", "convent", "centenary",
    ]
    /// Ordinary words that the tagger picks up from headings and forms. Not names.
    static let ordinary: Set<String> = [
        "list", "days", "day", "company", "page", "pages", "schedule", "tax", "ded", "total", "date", "name", "form", "report",
        "summary", "note", "notes", "table", "figure", "section", "chapter", "certificate", "application", "receipt", "invoice",
        "amount", "balance", "statement", "account", "details", "address", "phone", "email", "subject", "dear", "thanks",
        "regards", "deduction", "deducton", "income", "salary", "period", "month", "year", "week", "item", "items", "price",
        "status", "type", "mode", "step", "steps", "result", "results", "description", "id", "no", "yes", "january", "february",
        "march", "april", "may", "june", "july", "august", "september", "october", "november", "december", "monday",
        "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "electronics", "list of", "contents",
        "ltd", "pvt", "inc", "llp",
    ]

    /// Ordinary English words from the system word list (/usr/share/dict/words): lowercase entries are
    /// common words, capitalised ones are proper names. Empty if the list is missing.
    static let dictionary: (common: Set<String>, proper: Set<String>) = {
        #if PORTABLE
        // Windows has no such list; the one that comes with Sheaf's reader does the same.
        let l = NameFinder.lists
        return (l.common, l.first.union(l.last).union(l.places))
        #else
        guard let text = try? String(contentsOfFile: "/usr/share/dict/words", encoding: .utf8) else { return ([], []) }
        var common = Set<String>(), proper = Set<String>()
        for w in text.split(separator: "\n") {
            guard let f = w.first else { continue }
            if f.isUppercase { proper.insert(w.lowercased()) } else { common.insert(String(w)) }
        }
        return (common, proper)
        #endif
    }()

    /// A capitalised ordinary word with an ending ("Departs", "Arrives", "Included"): a word from a heading
    /// or the start of a line, not a name. The word list has no endings, so the stem is looked up.
    static func isInflectedWord(_ norm: String) -> Bool {
        let d = dictionary
        guard !norm.contains(" "), norm.count >= 5, !d.common.contains(norm), !d.proper.contains(norm) else { return false }
        for end in ["ing", "ed", "es", "s", "d"] where norm.hasSuffix(end) {
            let stem = String(norm.dropLast(end.count))
            if stem.count >= 3, d.common.contains(stem), !d.proper.contains(stem) { return true }
            if end == "ing", d.common.contains(stem + "e") { return true }
        }
        return false
    }

    /// Fixes that hold even after the reasoning model has answered: a place or school word in the name,
    /// a heading word, or an ordinary word with an ending. nil when there is nothing to fix.
    public static func strongFix(name: String, type: String) -> String? {
        let norm = Store.normalizeEntity(name)
        let words = norm.split(separator: " ").map(String.init)
        guard !words.isEmpty, !things.contains(norm), !places.contains(norm) else { return nil }
        if words.count == 1, ordinary.contains(norm) { return type == "none" ? nil : "none" }
        if type == "person", name.contains(where: \.isNumber) { return "organisation" }       // a router, not a person
        if words.contains(where: institutionWords.contains) { return type == "organisation" ? nil : "organisation" }
        if type == "person", words.count > 1, words.contains(where: placeWords.contains) { return "place" }
        if type != "person", type != "none", isInflectedWord(norm) { return "none" }
        return nil
    }

    /// The kind a name should have: "person", "place", "organisation" (shown as Things), or "none" to hide it.
    /// `lowercaseSeen`: the same word also appears in lowercase in the text ("a python script"), so it is a
    /// common word or term, not someone's name.
    public static func correct(name: String, type: String, lowercaseSeen: Bool = false) -> String {
        let norm = Store.normalizeEntity(name)
        let words = norm.split(separator: " ").map(String.init)
        guard let last = words.last, norm.count >= 2 else { return "none" }
        if things.contains(norm) { return "organisation" }
        if places.contains(norm) { return "place" }
        if words.count == 1, ordinary.contains(norm) { return "none" }
        if type != "organisation", words.contains(where: ordinary.contains) { return "none" }
        if words.contains(where: institutionWords.contains) { return "organisation" }
        if words.count > 1, thingEnds.contains(last) { return "organisation" }
        if words.contains(where: placeWords.contains) { return "place" }
        if type == "person", name.contains(where: \.isNumber) { return "organisation" }
        let letters = name.filter(\.isLetter)
        // Short all-caps words are acronyms (MBA, ECE), not people or places.
        if type != "organisation", !name.contains(" "), letters.count <= 3, letters == letters.uppercased() { return "organisation" }
        if lowercaseSeen, words.count == 1, type == "person" || type == "place" { return "organisation" }
        if type != "person", isInflectedWord(norm) { return "none" }
        return type
    }
}

extension Store {
    /// Re-applies the rules to stored names the reasoning model has not checked. `readSince`: the texts are looked into only for names in
    /// files read after that moment.
    @discardableResult
    public func correctEntityTypes(readSince: Double? = nil) -> Int {
        let fresh: Set<Int64>? = readSince.flatMap { t in
            (try? db.query("SELECT DISTINCT fe.entity_id e FROM file_entities fe JOIN files f ON f.id=fe.file_id WHERE f.analyzed_at>=?", [.double(t)]))
                .map { Set($0.compactMap { $0["e"].int }) }
        }
        var changed = 0
        guard let rows = try? db.query("SELECT id, name, type, verified FROM entities") else { return 0 }
        func set(_ id: Int64, _ type: String) { _ = try? db.run("UPDATE entities SET type=? WHERE id=?", [.text(type), .int(id)]); changed += 1 }
        var current: [(id: Int64, name: String, type: String)] = []
        for r in rows {
            guard let id = r["id"].int, let name = r["name"].string else { continue }
            let type = r["type"].string ?? ""
            let fixed = r["verified"].int == 1 ? (EntityRules.strongFix(name: name, type: type) ?? type)
                                               : EntityRules.correct(name: name, type: type)
            if fixed != type { set(id, fixed) }
            current.append((id, name, fixed))
        }
        // Words of full names in the library ("Rose" of "Rose Fernandes"): kept as names below even if
        // they are also English words.
        let fullNameWords = Set(current.filter { $0.type == "person" }.flatMap { e -> [String] in
            let w = Store.normalizeEntity(e.name).split(separator: " ").map(String.init)
            return w.count >= 2 ? w : []
        })
        // A one-word "person" written right after a place word in its files ("Fort Aguada") is a place.
        for e in current where e.type == "person" && !e.name.contains(" ") && fresh?.contains(e.id) != false {
            let lower = e.name.lowercased()
            let stem = lower.hasSuffix("e") ? String(lower.dropLast()) : lower
            let like = "%" + stem.replacingOccurrences(of: "%", with: "") + "%"
            let texts = (try? db.query("""
                SELECT c.text FROM chunks c JOIN file_entities fe ON fe.file_id=c.file_id
                WHERE fe.entity_id=? AND c.text LIKE ? LIMIT 8
                """, [.int(e.id), .text(like)]))?.compactMap { $0["text"].string } ?? []
            if texts.contains(where: { WordFinder($0).afterPlaceWord(e.name) }) {
                set(e.id, "place")
                if let i = current.firstIndex(where: { $0.id == e.id }) { current[i].type = "place" }
            } else if !fullNameWords.contains(lower), EntityRules.dictionary.common.contains(lower) || EntityRules.isInflectedWord(lower),
                      texts.contains(where: { EntityRules.usedAsWord(e.name, in: $0) }) {
                // An English word that is also written in lowercase in its own files ("Bake at 180 C" beside
                // "baking soda"): an ordinary word that started a line, not someone's name.
                set(e.id, "none")
                if let i = current.firstIndex(where: { $0.id == e.id }) { current[i].type = "none" }
            }
        }
        // A single word that is part of a person's full name elsewhere in the library is that person
        // ("Rao" beside "Suresh Rao"), not a place or a company.
        var nameParts = Set<String>()
        let notName = EntityRules.ordinary.union(EntityRules.thingEnds).union(EntityRules.placeWords).union(EntityRules.institutionWords)
        for e in current where e.type == "person" {
            let w = Store.normalizeEntity(e.name).split(separator: " ").map(String.init)
            // Only names that look like a person's: no heading, company, address or school words.
            guard w.count >= 2, !w.contains(where: { notName.contains($0) || EntityRules.dictionary.common.contains($0) }) else { continue }
            nameParts.formUnion(w.filter { $0.count >= 3 })
        }
        for e in current where e.type == "place" || e.type == "organisation" {
            let n = Store.normalizeEntity(e.name)
            let letters = e.name.filter(\.isLetter)
            guard !n.contains(" "), nameParts.contains(n), !EntityRules.places.contains(n), !EntityRules.things.contains(n),
                  !EntityRules.dictionary.common.contains(n), letters != letters.uppercased() else { continue }
            set(e.id, "person")
        }
        return changed
    }

    /// The most-mentioned names the reasoning model has not checked yet.
    public func uncheckedEntities(limit: Int) throws -> [Entity] {
        try db.query("""
            SELECT e.id, e.name, e.type, count(*) n FROM entities e JOIN file_entities fe ON fe.entity_id=e.id
            JOIN files f ON f.id=fe.file_id
            WHERE e.verified=0 AND e.type IN ('person','place','organisation') AND f.missing=0 AND f.status='indexed'
            GROUP BY e.id ORDER BY n DESC LIMIT ?
            """, [.int(Int64(limit))]).map { Entity(id: $0["id"].int!, name: $0["name"].string!, type: $0["type"].string ?? "") }
    }

    public func setEntityType(_ id: Int64, _ type: String) {
        _ = try? db.run("UPDATE entities SET type=?, verified=1 WHERE id=?", [.text(type), .int(id)])
    }
}

/// Asks the local reasoning model what kind each of the most-mentioned names is. A few seconds, once:
/// answers are saved and never asked again.
public struct EntityVerifier {
    let store: Store, ai: OllamaClient
    public init(store: Store, ai: OllamaClient) { self.store = store; self.ai = ai }

    static let system = """
        You sort names found in someone's own files. Answer one kind for the name:
        person: a real human's name.
        place: a country, state, city, area, address or landmark.
        thing: a company, brand, app, website, product, programming language, exam, degree, course, \
        institution or other named thing.
        none: not a name, such as an ordinary word, a heading or a fragment.
        """
    static let schema: [String: Any] = ["type": "object", "required": ["kind"],
        "properties": ["kind": ["type": "string", "enum": ["person", "place", "thing", "none"]]]]

    /// What kind of name it is, by the writing model alone. One name to a question: a list of bare names is turned down by Apple's model
    /// ("does not know this language"), and the others leave half of it out.
    public func ask(_ name: String) async -> String? {
        let k = (try? await ai.generateJSON(system: Self.system, user: "Name: \(name)", schema: Self.schema, maxTokens: 20))?["kind"] as? String
        return k.flatMap { ["person": "person", "place": "place", "thing": "organisation", "none": "none"][$0] }
    }

    public func run(limit: Int = 40, isCancelled: () -> Bool = { false }) async -> Int {
        guard let names = try? store.uncheckedEntities(limit: limit), !names.isEmpty else { return 0 }
        var checked = 0
        for e in names {
            if isCancelled() || Task.isCancelled { break }
            // Known names stay as the rules say; the model is asked only to settle the rest.
            let ruled = EntityRules.correct(name: e.name, type: e.type), n = Store.normalizeEntity(e.name)
            var answered = ruled
            if !EntityRules.things.contains(n), !EntityRules.places.contains(n) {
                guard let k = await ask(e.name) else { continue }
                answered = k
            }
            // The rules that hold after any answer (a school word, a place word, a heading word) win.
            store.setEntityType(e.id, EntityRules.strongFix(name: e.name, type: answered) ?? answered)
            checked += 1
        }
        return checked
    }
}
