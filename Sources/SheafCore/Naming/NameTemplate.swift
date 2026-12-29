import Foundation

/// File-name recipes per kind of paper ("ITR AY 2024-25", "BESCOM Bill Mar 2026").
///
/// The writing model does not invent the name. It reads values off the page (who issued it, which month,
/// whose return), every value is checked against the page, and code builds the name from the recipe, so
/// papers of one kind are named one way and a guess the page does not support never reaches a name.
///
/// Safeguards, each answering a way this goes wrong:
/// - Wrong kind: a recipe is only used when the page's own text says it is that kind, or the model
///   confirms it; otherwise the free-form name is used ("Goa itinerary.docx" is not a ticket).
/// - Same name twice: monthly papers need their month, a statement gets its period, a tax return says
///   whose it is (when it is not the owner's) and whether it is a revised return or the acknowledgement.
/// - Made-up values: names must appear as whole words, a journey in the order the page gives it, and a
///   year only counts where the page prints it as part of a date.
/// - Partial reading: the top of the page is read first; more is read only while a required value is
///   missing, and the model is never shown the same text twice.
public enum NameTemplate {
    public enum Slot: String, CaseIterable { case issuer, place, subject, holder, year, month, endYear = "end_year", endMonth = "end_month", ay, fy }
    enum Part { case word(String), slot(Slot), date, period, flags }

    struct Recipe {
        let parts: [Part]
        let required: [Slot]
        var optional: [Slot] = []
        var modelSlots: [Slot] {
            var s: [Slot] = []
            for p in parts {
                switch p {
                case .slot(let x) where ![.ay, .fy].contains(x): s.append(x)
                case .date: s += [.year, .month]
                case .period: s += [.year, .month, .endYear, .endMonth]
                default: break
                }
            }
            return (s + optional).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        }
    }

    // Only use issuer-based patterns where the organisation and date are
    // meaningful. The same grounding and learned-style checks apply to each.
    private static let dated: [String: Recipe] = {
        let kinds = [
            "onboarding paper", "employment contract", "appraisal letter", "employment verification",
            "employment record", "internship certificate", "internship offer", "promotion notice",
            "transfer letter", "bonus letter", "equity grant", "probation letter", "redundancy notice",
            "admission letter", "degree certificate", "tuition statement", "enrolment record",
            "tax assessment", "loan closure", "pension statement", "retirement account", "provident fund",
            "mortgage", "card statement", "brokerage statement", "rent receipt", "medical bill",
            "health insurance", "home insurance", "travel insurance", "vehicle insurance",
            "professional licence", "warranty", "hotel booking", "purchase order", "payment receipt"
        ]
        let monthly: Set<String> = ["rent receipt", "card statement", "brokerage statement", "medical bill", "payment receipt", "hotel booking"]
        var output: [String: Recipe] = [:]
        for kind in kinds {
            let label = kind == "onboarding paper" ? "Onboarding" : kind.capitalized
            output[kind] = Recipe(parts: [.slot(.issuer), .word(label), .date],
                                  required: monthly.contains(kind) ? [.issuer, .year, .month] : [.issuer, .year])
        }
        return output
    }()

    static let recipes: [String: Recipe] = dated.merging([
        "tax return":       Recipe(parts: [.word("ITR AY"), .slot(.ay), .flags, .slot(.holder)], required: [.ay]),
        "form 16":          Recipe(parts: [.word("Form 16 FY"), .slot(.fy), .slot(.issuer), .slot(.holder)], required: [.fy, .issuer]),
        "payslip":          Recipe(parts: [.slot(.issuer), .word("Payslip"), .date, .slot(.holder)], required: [.year, .month]),
        "utility bill":     Recipe(parts: [.slot(.issuer), .word("Bill"), .date], required: [.issuer, .year, .month]),
        "bank statement":   Recipe(parts: [.slot(.issuer), .word("Statement"), .period, .slot(.holder)], required: [.issuer, .year]),
        "insurance policy": Recipe(parts: [.slot(.issuer), .word("Policy"), .slot(.year), .slot(.holder)], required: [.issuer]),
        "lab report":       Recipe(parts: [.slot(.issuer), .word("Lab Report"), .date, .slot(.holder)], required: [.year, .month]),
        "ticket":           Recipe(parts: [.slot(.issuer), .word("Ticket"), .slot(.place), .date], required: [.place, .year, .month]),
        "rent agreement":   Recipe(parts: [.word("Rent Agreement"), .slot(.place), .slot(.year)], required: [.year]),
        "offer letter":     Recipe(parts: [.slot(.issuer), .word("Offer Letter"), .date], required: [.issuer, .year]),
        "admit card":       Recipe(parts: [.slot(.subject), .word("Admit Card"), .slot(.year)], required: [.subject]),
        "experience letter": Recipe(parts: [.slot(.issuer), .word("Experience Letter"), .date], required: [.issuer, .year]),
        "receipt":          Recipe(parts: [.slot(.issuer), .word("Receipt"), .date], required: [.issuer, .year, .month]),
        "loan paper":       Recipe(parts: [.slot(.issuer), .word("Loan Papers"), .slot(.year)], required: [.issuer, .year]),
        "marksheet":        Recipe(parts: [.slot(.subject), .word("Marksheet"), .slot(.year), .slot(.holder)], required: [.subject, .year]),
        "course certificate": Recipe(parts: [.slot(.subject), .word("Certificate"), .slot(.year), .slot(.holder)], required: [.subject]),
    ]) { _, original in original }

    public static func hasRecipe(_ kind: String) -> Bool { recipes[kind] != nil }

    // MARK: Building the name

    /// The name, or nil when a required value is missing. `flags` are short words such as "Revised".
    public static func assemble(kind: String, values: [Slot: String], flags: [String] = [], style: String? = nil) -> String? {
        guard let r = recipes[kind] else { return nil }
        for s in r.required where (values[s] ?? "").isEmpty { return nil }
        if let style, let n = render(style, values: values, flags: flags) { return n }
        var out: [String] = []
        func has(_ y: String) -> Bool { out.joined(separator: " ").contains(y) }
        for p in r.parts {
            switch p {
            case .word(let w): out.append(w)
            case .flags: out += flags
            case .slot(.year): if let y = values[.year], !y.isEmpty, !has(y) { out.append(y) }
            case .slot(let s): if let v = values[s], !v.isEmpty { out.append(v) }
            case .date:
                if let y = values[.year], !y.isEmpty {
                    if let m = values[.month], !m.isEmpty { out.append(m) }
                    if !has(y) { out.append(y) }
                }
            case .period:
                guard let y = values[.year], !y.isEmpty else { break }
                let start = [values[.month], y].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
                let ey = values[.endYear] ?? ""
                let end = [values[.endMonth], ey].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
                out.append(!ey.isEmpty && end != start ? "\(start) to \(end)" : start)
            }
        }
        let name = PathSafety.sanitizeComponent(out.joined(separator: " "))
        return name.isEmpty ? nil : name
    }

    // MARK: Values found by pattern, without a model

    static func allMatches(_ pattern: String, in text: String) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            (1..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
        }
    }
    static func matches(_ pattern: String, _ text: String) -> Bool {
        (try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]))?
            .firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    /// "2024" and "25" (or "2025") -> "2024-25", only when the second year follows the first.
    static func yearPair(_ a: String, _ b: String) -> String? {
        guard let y = Int(a), (1990...2100).contains(y), let z = Int(b.suffix(2)), z == (y + 1) % 100 else { return nil }
        return String(format: "%d-%02d", y, z)
    }

    /// The one year pair the page prints after `label`; two different pairs make the page ambiguous.
    static func onlyYearPair(_ label: String, in text: String) -> String? {
        let found = Set(allMatches("(?:\(label))\\s*[:\\-]?\\s*(20\\d\\d)\\s*[-–/]\\s*(\\d{2,4})", in: text).compactMap { yearPair($0[0], $0[1]) })
        return found.count == 1 ? found.first : nil
    }

    /// Assessment and financial year from the words printed on Indian tax papers (one gives the other).
    public static func patternValues(_ text: String) -> [Slot: String] {
        var v: [Slot: String] = [:]
        if let p = onlyYearPair("assessment\\s*year|\\bA\\.?\\s?Y\\.?", in: text) { v[.ay] = p }
        if let p = onlyYearPair("financial\\s*year|\\bF\\.?\\s?Y\\.?|previous\\s*year", in: text) { v[.fy] = p }
        if v[.fy] == nil, let ay = v[.ay], let y = Int(ay.prefix(4)) { v[.fy] = String(format: "%d-%02d", y - 1, y % 100) }
        if v[.ay] == nil, let fy = v[.fy], let y = Int(fy.prefix(4)) { v[.ay] = String(format: "%d-%02d", y + 1, (y + 2) % 100) }
        return v
    }

    /// Words that tell two tax returns for the same year apart.
    public static func flags(kind: String, text: String) -> [String] {
        guard kind == "tax return" else { return [] }
        var f: [String] = []
        if matches("\\brevised\\b|139\\s*\\(\\s*5\\s*\\)", text) { f.append("Revised") }
        if matches("\\bITR[\\s-]?V\\b|acknowledg", text) { f.append("Acknowledgement") }
        return f
    }

    // MARK: Checking what the model says against the page

    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    static let monthWords = ["january|jan", "february|feb", "march|mar", "april|apr", "may", "june|jun", "july|jul",
                             "august|aug", "september|sept|sep", "october|oct", "november|nov", "december|dec"]
    static let anyMonth = "(?:" + monthWords.joined(separator: "|") + ")"
    static let filler: Set<String> = ["the", "and", "of", "pvt", "ltd", "limited", "private", "to", "from", "via", "for"]
    static let kindWords: Set<String> = ["ticket", "tickets", "e-ticket", "eticket", "bill", "statement", "policy", "report", "payslip", "pay", "slip",
                                         "invoice", "letter", "receipt", "agreement", "card", "admit", "offer", "document", "certificate"]
    static let roleWords: Set<String> = ["lab", "laboratory", "bank", "company", "airline", "insurer", "insurance", "utility", "issuer", "organisation", "organization"]

    static func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
    static func words(_ s: String) -> [String] {
        s.split(whereSeparator: { !$0.isLetter }).map { String($0) }.filter { $0.count >= 3 && !filler.contains($0.lowercased()) }
    }
    /// Where `word` first appears on the page as a whole word ("CAT" is not found inside "Category").
    static func wordPosition(_ word: String, in page: String) -> Int? {
        let p = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: fold(word)) + "(?![\\p{L}\\p{N}])"
        guard let re = try? NSRegularExpression(pattern: p) else { return nil }
        let f = fold(page)
        return re.firstMatch(in: f, range: NSRange(location: 0, length: (f as NSString).length))?.range.location
    }
    static func grounded(_ value: String, in page: String) -> Bool {
        let w = words(value)
        return !w.isEmpty && w.allSatisfy { wordPosition($0, in: page) != nil }
    }
    /// "Delhi to Goa": both cities on the page, origin first (a return ticket lists the outward leg first).
    static func journey(_ value: String, in page: String) -> String? {
        let ends = value.replacingOccurrences(of: "\\s+to\\s+", with: "\u{1}", options: [.regularExpression, .caseInsensitive])
            .components(separatedBy: "\u{1}").map { $0.trimmingCharacters(in: .whitespaces) }
        guard ends.count == 2, ends.allSatisfy({ grounded($0, in: page) }),
              let a = words(ends[0]).first.flatMap({ wordPosition($0, in: page) }),
              let b = words(ends[1]).first.flatMap({ wordPosition($0, in: page) }), a < b else { return nil }
        return ends[0] + " to " + ends[1]
    }

    /// The year is printed as part of a date ("12/03/2026", "March 2026", "Bill date: 2026"), not just anywhere.
    static func datedYear(_ y: Int, in page: String) -> Bool {
        let Y = String(y)
        return matches("\\b\\d{1,2}[/\\-.]\\d{1,2}[/\\-.]\(Y)\\b", page)
            || matches("\\b\(Y)[/\\-.]\\d{1,2}[/\\-.]\\d{1,2}\\b", page)
            || matches("\\b\(anyMonth)\\b\\.?[\\s,\\-']*(?:\\d{1,2}(?:st|nd|rd|th)?[\\s,]*)?\(Y)\\b", page)
            || matches("\\b\(Y)\\s*[-–]\\s*(?:\\d{2}|\\d{4})\\b", page)
            || matches("\\b(?:date|dated|period|month|year|issued|billing|bill|statement|valid|exam|journey|travel|departure|session)\\b[^\\n\\d]{0,25}\(Y)\\b", page)
    }
    /// The month is printed next to a day or year ("March 2026", "12 Mar"), or as the month of a numeric date.
    static func monthAppears(_ m: Int, in page: String) -> Bool {
        let w = "(?:" + monthWords[m - 1] + ")"
        let mm = "0?\(m)"
        return matches("\\b\(w)\\b\\.?[\\s,\\-']*\\d{1,4}", page)
            || matches("\\b\\d{1,2}(?:st|nd|rd|th)?[\\s\\-]*\(w)\\b", page)
            || matches("\\b\\d{1,2}[/\\-.]\(mm)[/\\-.](?:20)?\\d\\d\\b", page)
            || matches("\\b20\\d\\d[/\\-.]\(mm)[/\\-.]\\d{1,2}\\b", page)
    }

    /// Words in a company's legal name that a person leaves out ("Orbit Learning Education" is "Orbit Learning"). Matched with
    /// one letter of slack, so a misspelt "Educaton" on the page goes too.
    static let companyWords = ["education", "services", "consultancy", "technologies", "technology", "solutions", "systems",
                               "enterprises", "india", "trust", "corporation", "industries", "ventures", "group"]

    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var row = Array(0...b.count)
        for i in 1...max(a.count, 1) where !a.isEmpty {
            var prev = row[0]; row[0] = i
            for j in 1...max(b.count, 1) where !b.isEmpty {
                let cur = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, prev + (a[i - 1] == b[j - 1] ? 0 : 1))
                prev = cur
            }
        }
        return a.isEmpty ? b.count : row[b.count]
    }
    static func isCompanyWord(_ w: String) -> Bool {
        let l = w.lowercased()
        return l.count >= 5 && companyWords.contains { distance(l, $0) <= 1 }
    }

    static func issuerName(_ cleaned: String) -> String? {
        let kept = cleaned.split(separator: " ").map(String.init).filter { !kindWords.contains($0.lowercased()) && $0.lowercased() != "e" }
        guard !kept.isEmpty, !kept.allSatisfy({ roleWords.contains($0.lowercased()) }) else { return nil }
        // Trimmed only while most of the name is left: "Orbit Learning Education" -> "Orbit Learning", but "Acorn Consultancy
        // Services" stays whole rather than becoming "Acorn".
        let short = kept.filter { !isCompanyWord($0) }
        return (short.isEmpty || short.count * 2 < kept.count ? kept : short).prefix(3).joined(separator: " ")
    }

    static let banks = ["bank", "sbi", "hdfc", "icici", "axis", "kotak", "pnb", "canara", "idfc", "indusind", "federal", "paytm", "rbl", "hsbc", "citi", "baroda", "dbs"]
    /// A bank statement is issued by a bank; a name without one is a transfer on the statement.
    static func looksLikeBank(_ issuer: String) -> Bool {
        let w = issuer.lowercased().split(separator: " ").map(String.init)
        return w.contains { banks.contains($0) }
    }
    /// "Acorn Consultancy Services" is "ACS" when the page itself uses the short form.
    static func shortForm(_ raw: String, in page: String) -> String? {
        let w = raw.split(separator: " ").map(String.init).filter { $0.first?.isLetter == true && !filler.contains($0.lowercased()) }
        guard w.count >= 3 else { return nil }
        let initials = String(w.compactMap(\.first)).uppercased()
        return page.range(of: "\\b" + initials + "\\b", options: .regularExpression) != nil ? initials : nil
    }

    /// Where the issuer has to be printed: the letterhead. A bank statement names the people and companies
    /// money came from further down, and none of them issued it.
    static let letterhead = 400

    /// The year printed right after the exam's name ("CAT 2024", "NMAT by GMAC 2024").
    static func yearAfter(_ subject: String, _ y: Int, in page: String) -> Bool {
        guard let last = words(subject).last else { return false }
        return matches("(?<![\\p{L}])" + NSRegularExpression.escapedPattern(for: last) + "\\W{0,12}(?:[\\p{L}]+\\W{1,3}){0,2}\(y)\\b", page)
    }

    /// One spelling per word across a set of names: the brand style ("Orbit Learning", "IndiGo") when any name uses it,
    /// otherwise the most common. Keeps "Orbit Learning Payslip" and "Orbit Learning Payslip" from sitting side by side.
    public static func sameSpelling(_ names: [String]) -> [String] {
        var variants: [String: [String: Int]] = [:]
        for n in names { for w in n.split(separator: " ").map(String.init) where w.contains(where: \.isLetter) { variants[w.lowercased(), default: [:]][w, default: 0] += 1 } }
        func brand(_ w: String) -> Bool { w.dropFirst().contains(where: \.isUppercase) && w.contains(where: \.isLowercase) }
        let pick = variants.mapValues { v in v.keys.filter(brand).max { (v[$0]!, $1) < (v[$1]!, $0) } ?? v.max { ($0.value, $1.key) < ($1.value, $0.key) }!.key }
        return names.map { $0.split(separator: " ").map { pick[$0.lowercased()] ?? String($0) }.joined(separator: " ") }
    }
    /// A person's name, kept only when it is not the library owner's (your own name on your own papers adds
    /// nothing; your father's name on his return is what tells the two returns apart).
    static func holderName(_ cleaned: String, owners: [String]) -> String? {
        let parts = cleaned.split(separator: " ").map(String.init)
        guard (2...4).contains(parts.count), parts.allSatisfy({ $0.allSatisfy { $0.isLetter || $0 == "." } }) else { return nil }
        let ownerWords = Set(owners.flatMap { fold($0).split(separator: " ").map(String.init) }.filter { $0.count >= 3 })
        if let first = parts.first, ownerWords.contains(fold(first)) { return nil }
        return parts.prefix(3).joined(separator: " ")
    }

    /// Cleans what the model returned and keeps only what the page supports.
    public static func checkedValues(_ json: [String: Any], kind: String, text page: String, owners: [String] = [], trusted: [String] = []) -> [Slot: String] {
        guard let r = recipes[kind] else { return [:] }
        var v: [Slot: String] = [:]
        func cleanIn(_ json: [String: Any], _ key: String, maxWords: Int) -> String? {
            guard let raw = json[key] as? String else { return nil }
            let unbracketed = raw.replacingOccurrences(of: "\\([^)]*\\)|\\[[^\\]]*\\]", with: " ", options: .regularExpression)
            let c = Indexer.tidyName(PathSafety.spaced(unbracketed.trimmingCharacters(in: .whitespacesAndNewlines)))
            guard !c.isEmpty, c.split(separator: " ").count <= maxWords, c.filter({ $0.isNumber }).count < 4 else { return nil }
            return c
        }
        func clean(_ key: String, maxWords: Int) -> String? { cleanIn(json, key, maxWords: maxWords) }
        func number(_ key: String) -> Int? { (json[key] as? Int) ?? (json[key] as? Double).map(Int.init) ?? (json[key] as? String).flatMap(Int.init) }
        for s in r.modelSlots {
            switch s {
            case .issuer:
                let top = String(page.prefix(letterhead))
                guard let full = clean("issuer", maxWords: 5), let x = issuerName(full), grounded(x, in: top) else { break }
                // A person is never the issuer (your own name is not who sent you a statement).
                if holderName(x, owners: []) != nil, holderName(x, owners: owners) == nil { break }
                if owners.contains(where: { o in words(o).contains { w in words(x).contains { fold($0) == fold(w) } } }) { break }
                if kind == "bank statement", !looksLikeBank(x), !trusted.contains(where: { fold($0) == fold(x) }) { break }
                v[.issuer] = shortForm(full, in: page) ?? x
            case .place:
                if let x = clean("place", maxWords: 6) {
                    if kind == "ticket" { v[.place] = journey(x, in: page) } else if grounded(x, in: page) { v[.place] = x }
                }
            case .subject:
                // An exam's short name in brackets is the one people use ("COMMON ADMISSION TEST (CAT)" is CAT);
                // its year is a separate part of the name, so "CAT 2024" is read as CAT.
                guard let raw = json["subject"] as? String else { break }
                let acronym = allMatches("\\(\\s*([A-Z]{2,6})\\s*\\)", in: raw).first?.first
                let yearless = raw.replacingOccurrences(of: "\\b(?:19|20)\\d\\d(?:\\s*[-–]\\s*\\d{2,4})?\\b", with: " ", options: .regularExpression)
                var j2 = json; j2["subject"] = acronym ?? yearless
                if let x = cleanIn(j2, "subject", maxWords: 5), grounded(x, in: page) { v[.subject] = x }
            case .holder: if let x = clean("holder", maxWords: 4).flatMap({ holderName($0, owners: owners) }), grounded(x, in: page) { v[.holder] = x }
            case .year: if let y = number("year"), (1990...2100).contains(y), datedYear(y, in: page) { v[.year] = String(y) }
            case .endYear: if let y = number("end_year"), (1990...2100).contains(y), datedYear(y, in: page) { v[.endYear] = String(y) }
            default: break
            }
        }
        if v[.year] == nil, let sub = v[.subject], let y = number("year"), (1990...2100).contains(y), yearAfter(sub, y, in: page) { v[.year] = String(y) }
        if v[.year] != nil, let m = number("month"), (1...12).contains(m), monthAppears(m, in: page) { v[.month] = months[m - 1] }
        if v[.endYear] != nil, let m = number("end_month"), (1...12).contains(m), monthAppears(m, in: page) { v[.endMonth] = months[m - 1] }
        return v
    }

    // MARK: The model call

    static func schema(for kind: String, confirm: Bool) -> [String: Any] {
        let slots = recipes[kind]?.modelSlots ?? []
        var props: [String: Any] = [:]
        var req = slots.map(\.rawValue)
        for s in slots { props[s.rawValue] = ["type": [.year, .month, .endYear, .endMonth].contains(s) ? "integer" : "string"] }
        if confirm { props["is_match"] = ["type": "boolean"]; req.insert("is_match", at: 0) }
        return ["type": "object", "properties": props, "required": req]
    }

    static func system(for kind: String, confirm: Bool) -> String {
        var lines = ["You read values off one document for a private file organiser. Copy names exactly as written on the page. If the page does not show a value, leave a text field empty and a number 0. Never guess. Never include account, ID, policy, phone or email numbers. Reply in JSON."]
        if confirm { lines.append("- is_match: true only if this document itself is a \(kind). False for anything else, such as a plan, a list, a guide, or a form not yet filled in.") }
        for s in recipes[kind]?.modelSlots ?? [] {
            switch s {
            case .issuer: lines.append("- issuer: the organisation that issued this \(kind) (company, bank, utility, insurer, lab, airline), not the person it is addressed to.")
            case .place: lines.append(kind == "ticket" ? "- place: the two cities of the journey, origin then destination, joined by the word to." : "- place: the locality and city of the property.")
            case .subject:
                switch kind {
                case "marksheet": lines.append("- subject: the class or degree the marks are for, for example Class 12 or B.Tech.")
                case "course certificate": lines.append("- subject: the course, training or competition the certificate is for, in its own words.")
                default: lines.append("- subject: the name of the exam or event, for example CAT or GATE.")
                }
            case .holder: lines.append("- holder: the full name of the person this \(kind) belongs to.")
            case .year: lines.append(kind == "bank statement" ? "- year: the four-digit year the statement period starts." : "- year: the four-digit year the document is dated or covers.")
            case .month: lines.append(kind == "bank statement" ? "- month: the month number 1 to 12 the statement period starts." : "- month: the month number 1 to 12 the document is dated or covers.")
            case .endYear: lines.append("- end_year: the four-digit year the statement period ends.")
            case .endMonth: lines.append("- end_month: the month number 1 to 12 the statement period ends.")
            default: break
            }
        }
        return lines.joined(separator: "\n")
    }

    /// How much of the page is read at each step: most papers say who, what and when at the top.
    static let windows = [500, 1200, 3000]

    /// Values that are only ever taken from the letterhead. The first look already covers the letterhead, so
    /// reading further down cannot supply them: when only these are missing, reading stops.
    static let letterheadOnly: Set<Slot> = [.issuer]

    /// A recipe name, with what it was built from (kept so the name can be rebuilt in a style you teach).
    public struct Named {
        public let kind: String
        public let name: String
        public let values: [Slot: String]
        public let flags: [String]
        /// How many times the model was asked: 0 when everything came from the page and the library.
        public let modelCalls: Int

        public var json: String {
            var d = Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, $0.value) })
            d["_kind"] = kind; d["_flags"] = flags.joined(separator: ",")
            return (try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        }
        public static func from(json: String) -> (kind: String, values: [Slot: String], flags: [String])? {
            guard let d = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: String], let kind = d["_kind"] else { return nil }
            var v: [Slot: String] = [:]
            for (k, x) in d { if let s = Slot(rawValue: k) { v[s] = x } }
            return (kind, v, (d["_flags"] ?? "").split(separator: ",").map(String.init))
        }
    }

    // MARK: Issuers the library already knows

    /// "ESI NO", "UAN Number", "GST:": the label of a form field, not an organisation.
    static func isFieldLabel(_ name: String, in page: String) -> Bool {
        matches("(?<![\\p{L}])" + NSRegularExpression.escapedPattern(for: name) + "\\s*(?:no\\b|no\\.|number\\b|code\\b|id\\b|:)", page)
    }

    /// The one issuer from `known` printed on the letterhead, or nil when none or several are.
    static func knownIssuer(_ known: [String], in page: String, owners: [String]) -> String? {
        let top = String(page.prefix(letterhead))
        var found: [String: String] = [:]
        for k in known {
            let c = Indexer.tidyName(PathSafety.spaced(k))
            guard let x = issuerName(c), grounded(x, in: top), !isFieldLabel(x, in: top) else { continue }
            if owners.contains(where: { o in words(o).contains { w in words(x).contains { fold($0) == fold(w) } } }) { continue }
            found[fold(x)] = found[fold(x)] ?? pageSpelling(x, in: top)
        }
        return found.count == 1 ? found.values.first : nil
    }

    /// `name` written the way this page writes it ("Orbit Learning", not the "Orbit Learning" another paper used). A word the
    /// page prints in capitals only ("CANARA BANK") keeps the spelling Sheaf already had ("Canara Bank").
    static func pageSpelling(_ name: String, in page: String) -> String {
        let ns = page as NSString
        guard (fold(page) as NSString).length == ns.length else { return name }
        return name.split(separator: " ").map { w -> String in
            let known = String(w)
            guard let at = wordPosition(known, in: page), at + (known as NSString).length <= ns.length else { return known }
            let seen = ns.substring(with: NSRange(location: at, length: (known as NSString).length))
            if seen.contains(where: \.isLowercase) { return seen }
            return known.contains(where: \.isLowercase) ? known : seen
        }.joined(separator: " ")
    }

    /// The one month a paper says it is for ("for the month of November 2018", "Pay period: 11/2018"). Nil when
    /// the page gives no such line or two different ones.
    static func periodDate(_ page: String) -> (month: String, year: String)? {
        let lead = "(?:for\\s+the\\s+month\\s+of|month\\s+of|pay\\s*period|salary\\s+for|pay\\s*slip\\s+for|payslip\\s+for|salary\\s+slip\\s+for|bill(?:ing)?\\s+month|billing\\s+period)"
        var found = Set<String>()
        for g in allMatches(lead + "\\s*[:\\-]?\\s*(" + anyMonth + ")\\b\\.?[\\s,\\-']*(20\\d\\d)\\b", in: page) {
            if let m = monthWords.firstIndex(where: { matches("^(?:\($0))$", g[0]) }) { found.insert("\(m + 1)/\(g[1])") }
        }
        for g in allMatches(lead + "\\s*[:\\-]?\\s*(\\d{1,2})\\s*[/\\-]\\s*(20\\d\\d)\\b", in: page) {
            if let m = Int(g[0]), (1...12).contains(m) { found.insert("\(m)/\(g[1])") }
        }
        guard found.count == 1, let f = found.first else { return nil }
        let p = f.split(separator: "/")
        return (months[Int(p[0])! - 1], String(p[1]))
    }

    // MARK: The name, read off the page

    public static func name(kind: String, text: String, confirmed: Bool = true, owners: [String] = [],
                            ask: (_ system: String, _ user: String, _ schema: [String: Any]) async throws -> [String: Any]) async -> String? {
        await named(kind: kind, text: text, confirmed: confirmed, owners: owners, ask: ask)?.name
    }

    /// The finished name, or nil when the free-form name should be used instead: the page is not really
    /// this kind, or a required value cannot be found.
    /// - confirmed: the page's own text (not only its file name) shows the kind.
    /// - owners / ownerPeople: the library owner's names (all of them / only people's names).
    /// - known: issuers the library has seen for this kind. trusted: issuers you taught it by renaming.
    /// - style: a naming pattern you taught it for this kind.
    public static func named(kind: String, text: String, confirmed: Bool = true, owners: [String] = [], ownerPeople: [String] = [],
                             known: [String] = [], book: [String] = [], trusted: [String] = [], style: String? = nil,
                             ask: (_ system: String, _ user: String, _ schema: [String: Any]) async throws -> [String: Any]) async -> Named? {
        guard let r = recipes[kind] else { return nil }
        let page = String(text.prefix(windows.last!))
        var values = patternValues(page)
        let flagWords = flags(kind: kind, text: page)
        let complete = { r.required.allSatisfy { !(values[$0] ?? "").isEmpty } }
        func done(_ calls: Int) -> Named? {
            assemble(kind: kind, values: values, flags: flagWords, style: style).map { Named(kind: kind, name: $0, values: values, flags: flagWords, modelCalls: calls) }
        }
        // Issuers that may stand without the model's word. A bank statement only takes a bank, or a name you gave it.
        // Issuers Sheaf confirmed or you taught it come first; ones the library merely shows only when those find none.
        let bankOnly = { (l: [String]) in kind == "bank statement" ? l.filter { looksLikeBank($0) } : l }
        let eligible = bankOnly(known) + trusted, fromBook = bankOnly(book)
        let issuerOnPage = { knownIssuer(eligible, in: page, owners: owners) ?? knownIssuer(fromBook, in: page, owners: owners) }

        // A paper in a known series needs no model: its kind is on the page, it is the owner's own (their name is
        // on it, so no other holder to find), its issuer is one the library already knows, and it says plainly
        // which month it is for. Anything less and the model is asked as usual.
        if confirmed, dated[kind] != nil {
            let fields = PaperFields(page)
            let stage = PaperCatalogue.stage(of: kind)
            let source: String?
            switch stage {
            case .work: source = fields.employer
            case .education: source = fields.school
            case .retirement, .money: source = fields.provider
            case .health: source = fields.facility
            default: source = nil
            }
            // Use ISO issue dates only. Local day/month ordering is ambiguous
            // and the computer's locale need not match the issuer's country.
            if let issuer = fields.issuer ?? source, let date = fields.issued,
               date.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil {
                let parts = date.split(separator: "-").compactMap { Int($0) }
                if parts.count == 3, DateComponents(calendar: Calendar(identifier: .gregorian), year: parts[0], month: parts[1], day: parts[2]).isValidDate {
                    let fields = checkedValues(["issuer": issuer, "year": parts[0], "month": parts[1]],
                                               kind: kind, text: page, owners: owners, trusted: trusted)
                    if fields[.issuer] != nil && fields[.year] != nil && fields[.month] != nil {
                        values = fields
                        return done(0)
                    }
                }
            }
        }
        let fast: Set<Slot> = [.issuer, .year, .month, .holder]
        if confirmed, Set(r.modelSlots).isSubset(of: fast),
           ownerPeople.contains(where: { words($0).count >= 2 && grounded($0, in: page) }) {
            var v = values
            if r.modelSlots.contains(.issuer), let i = issuerOnPage() { v[.issuer] = i }
            if let d = periodDate(page) { v[.year] = d.year; if r.modelSlots.contains(.month) { v[.month] = d.month } }
            if r.modelSlots.filter({ $0 != .holder }).allSatisfy({ !(v[$0] ?? "").isEmpty }) { values = v; return done(0) }
        }

        var calls = 0, lastLength = -1
        for w in windows {
            // The first look is always taken (it confirms the kind and fills the optional parts); later, longer
            // looks only while something required is missing that can be printed further down.
            if calls > 0 {
                if complete() { break }
                let missing = r.required.filter { (values[$0] ?? "").isEmpty }
                if missing.allSatisfy(letterheadOnly.contains) { break }
            }
            let seen = String(page.prefix(w))
            if seen.count == lastLength { break }
            lastLength = seen.count
            let confirm = !confirmed && calls == 0
            guard let j = try? await ask(system(for: kind, confirm: confirm), "Content:\n" + seen, schema(for: kind, confirm: confirm)) else { break }
            calls += 1
            if confirm, (j["is_match"] as? Bool) != true { return nil }
            for (k, x) in checkedValues(j, kind: kind, text: seen, owners: owners, trusted: trusted) where values[k] == nil { values[k] = x }
            // The model named no issuer the page supports: one the library knows, printed on the letterhead, will do.
            if r.modelSlots.contains(.issuer), values[.issuer] == nil, let i = issuerOnPage() { values[.issuer] = i }
        }
        return done(calls)
    }

    // MARK: Learning your style

    static let placeholders: [String] = ["issuer", "holder", "place", "subject", "ay", "fy", "flags", "monthLong", "month", "mm", "year"]
    static let longMonths = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]

    /// Fills a learned pattern ("Payslip {year}-{mm} {issuer}"). A word whose values are all missing is dropped.
    static func render(_ style: String, values: [Slot: String], flags: [String]) -> String? {
        let mi = values[.month].flatMap { months.firstIndex(of: $0) }
        let fill: [String: String] = [
            "issuer": values[.issuer] ?? "", "holder": values[.holder] ?? "", "place": values[.place] ?? "", "subject": values[.subject] ?? "",
            "ay": values[.ay] ?? "", "fy": values[.fy] ?? "", "flags": flags.joined(separator: " "), "year": values[.year] ?? "",
            "month": values[.month] ?? "", "monthLong": mi.map { longMonths[$0] } ?? "", "mm": mi.map { String(format: "%02d", $0 + 1) } ?? "",
        ]
        var out: [String] = []
        for token in style.split(separator: " ").map(String.init) {
            var t = token, hadAny = false, filledAny = false
            for p in placeholders where t.contains("{\(p)}") {
                hadAny = true
                let v = fill[p] ?? ""
                if !v.isEmpty { filledAny = true }
                t = t.replacingOccurrences(of: "{\(p)}", with: v)
            }
            if hadAny && !filledAny { continue }
            t = t.trimmingCharacters(in: CharacterSet(charactersIn: "-_.,"))
            if !t.isEmpty { out.append(t) }
        }
        let name = PathSafety.sanitizeComponent(out.joined(separator: " "))
        return name.isEmpty ? nil : name
    }

    /// Works out your pattern from one rename: the values this paper was named from are found in your name and
    /// replaced by their slot, the words you typed stay as they are. "Payslip 2018-11 Orbit Learning" from a payslip
    /// read as Orbit Learning / Nov / 2018 gives "Payslip {year}-{mm} {issuer}". Nil when your name shares nothing with
    /// the values, or keeps a year of its own (that would stamp one year on every paper).
    public static func learnStyle(kind: String, values: [Slot: String], flags: [String], userName: String) -> String? {
        guard recipes[kind] != nil else { return nil }
        var s = userName
        var placed = 0
        func put(_ value: String?, _ slot: String) {
            guard let v = value, !v.isEmpty else { return }
            let p = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: v) + "(?![\\p{L}\\p{N}])"
            guard let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]) else { return }
            let range = NSRange(s.startIndex..., in: s)
            guard re.firstMatch(in: s, range: range) != nil else { return }
            s = re.stringByReplacingMatches(in: s, range: range, withTemplate: NSRegularExpression.escapedTemplate(for: "{\(slot)}"))
            placed += 1
        }
        put(values[.issuer], "issuer"); put(values[.holder], "holder"); put(values[.place], "place"); put(values[.subject], "subject")
        put(values[.ay], "ay"); put(values[.fy], "fy")
        if !flags.isEmpty { for f in flags { put(f, "flags") }; s = s.replacingOccurrences(of: "{flags} {flags}", with: "{flags}") }
        if let m = values[.month], let i = months.firstIndex(of: m) { put(longMonths[i], "monthLong"); put(m, "month") }
        put(values[.year], "year")
        if let m = values[.month], let i = months.firstIndex(of: m) {
            let n = "0?\(i + 1)"
            s = s.replacingOccurrences(of: "\\{year\\}([\\-_./])\(n)(?![0-9])", with: "{year}$1{mm}", options: .regularExpression)
            s = s.replacingOccurrences(of: "(?<![0-9])\(n)([\\-_./])\\{year\\}", with: "{mm}$1{year}", options: .regularExpression)
        }
        guard placed > 0, !matches("\\b(?:19|20)\\d\\d\\b", s), s != userName else { return nil }
        return s
    }

    /// The issuer in a name you typed, when the paper had none the recipe could use ("Canara Statement Feb 2019"
    /// teaches that Canara issues bank statements): the first one to three words, printed on the letterhead.
    public static func issuerFromRename(_ name: String, page: String) -> String? {
        let w = name.split(separator: " ").map(String.init)
        let top = String(page.prefix(letterhead))
        for n in stride(from: min(3, w.count), through: 1, by: -1) {
            let cand = w.prefix(n).joined(separator: " ")
            guard !cand.contains(where: \.isNumber), let x = issuerName(cand), x.count == cand.count || n == 1, grounded(x, in: top) else { continue }
            return x
        }
        return nil
    }
}
