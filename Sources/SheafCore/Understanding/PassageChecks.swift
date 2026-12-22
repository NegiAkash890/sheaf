import Foundation

/// What a check found.
public enum CheckVerdict: String, Sendable, CaseIterable {
    /// Two files state different values for the same thing.
    case differs
    /// Something the files imply should exist is not among them.
    case missing
    /// The same file is saved more than once.
    case duplicate
    /// The files agree.
    case agrees
}

/// One thing worth knowing about a collection, with the passages that show it.
public struct CanvasCheck: Identifiable, Hashable, Sendable {
    public var id: String
    public var verdict: CheckVerdict
    public var title: String
    public var detail: String
    /// The lines that show it, in the order to read them.
    public var evidence: [Passage]
    /// Threads to draw between evidence in different files.
    public var links: [PassageLink]
    public var fileIDs: Set<Int64> { Set(evidence.map(\.fileID) + links.flatMap { [$0.a.fileID, $0.b.fileID] }) }
}

/// Checks a collection's files against each other: amounts that should agree, monthly records with
/// months missing, items with no document behind them, and files saved twice. Rules only, no model,
/// so every finding can point at the exact lines it came from.
public enum PassageChecks {

    // MARK: Money in a line

    static let moneyWords = try! NSRegularExpression(
        pattern: #"\b(rent|paid|pay|salary|amount|total|fee|fees|deposit|premium|tax|tds|ctc|price|cost|bill|due|received|refund|emi|charges?)\b"#,
        options: [.caseInsensitive])
    static let bare = try! NSRegularExpression(
        pattern: #"(?<![\d.,₹$€£])\d{1,3}(?:,\d{2,3})+(?![\d,])(?!\s?(?:km|kg|kwh|units|%|percent|m\b|gb|mb))"#,
        options: [.caseInsensitive])

    /// Sums of money in a line: written with a currency, or comma-grouped numbers in a line about money
    /// ("rent paid 3,42,000 a year").
    static func money(in line: String) -> [(value: Double, range: NSRange)] {
        let ns = line as NSString
        var out: [(Double, NSRange)] = PassageLinker.amounts(in: line).compactMap { m in
            let parts = m.key.split(separator: ":")
            guard parts.count == 2, let v = Double(parts[1]) else { return nil }
            return (v, m.range)
        }
        if moneyWords.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) != nil {
            for m in bare.matches(in: line, range: NSRange(location: 0, length: ns.length))
            where !out.contains(where: { NSIntersectionRange($0.1, m.range).length > 0 }) {
                if let v = Double(ns.substring(with: m.range).filter(\.isNumber)), v >= 100 { out.append((v, m.range)) }
            }
        }
        return out.sorted { $0.1.location < $1.1.location }
    }

    // MARK: What an amount is for

    /// Words that name what a sum is for, most specific first.
    static let vocabulary: [(word: String, label: String)] = [
        ("security deposit", "deposit"), ("deposit", "deposit"), ("advance", "deposit"),
        ("rent", "rent"), ("salary", "salary"), ("cost to company", "ctc"), ("ctc", "ctc"),
        ("tds", "tds"), ("premium", "premium"), ("electricity", "electricity"), ("bescom", "electricity"),
        ("maintenance", "maintenance"), ("emi", "emi"), ("sip", "sip"), ("fare", "fare"),
    ]
    /// Words that say a sum was paid or due but not what for: the document's own subject decides.
    static let generic = ["amount due", "amount received", "amount paid", "total paid", "total", "amount", "paid", "received"]

    static func contains(_ text: String, word: String) -> Int? {
        PassageLinker.find(name: word, in: text).map { $0.location }
    }

    static let vocabularyWords: [(re: NSRegularExpression, label: String)] = vocabulary.map { w, l in
        (try! NSRegularExpression(pattern: "(?<![\\p{L}])" + NSRegularExpression.escapedPattern(for: w) + "(?![\\p{L}])", options: [.caseInsensitive]), l)
    }

    /// The label nearest before the amount, within the same clause.
    static func label(prefix: String, docLabel: String?) -> String? {
        var best: (Int, String)?
        for (re, l) in vocabularyWords {
            if let m = re.matches(in: prefix, range: NSRange(location: 0, length: (prefix as NSString).length)).last,
               best == nil || m.range.location > best!.0 { best = (m.range.location, l) }
        }
        if let b = best { return b.1 }
        if prefix.rangeOfCharacter(from: .letters) == nil { return docLabel }
        let lower = prefix.lowercased()
        if generic.contains(where: { lower.contains($0) }) { return docLabel }
        return nil
    }

    /// A document's subject, read from its title, when the title says it is a record of a payment
    /// ("RENT RECEIPT", "ELECTRICITY BILL - JANUARY 2026", "rent receipts.csv").
    static func docLabel(title: String, fileName: String) -> String? {
        let t = title + " " + (fileName as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " ")
        let record = ["receipt", "receipts", "bill", "invoice", "statement", "slip", "payslip", "challan"].contains { contains(t, word: $0) != nil }
        guard record else { return nil }
        return vocabulary.first { contains(t, word: $0.word) != nil }?.label
    }

    // MARK: Months

    /// Months counted from year 0, so ranges are simple integers.
    static func monthIndex(_ key: String) -> Int? {
        let p = key.split(separator: "-")
        guard p.count >= 2, let y = Int(p[0]), let m = Int(p[1]) else { return nil }
        return y * 12 + (m - 1)
    }
    static let monthNames = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    public static func monthName(_ i: Int) -> String { "\(monthNames[i % 12]) \(i / 12)" }
    static func span(_ a: Int, _ b: Int) -> String {
        if a == b { return monthName(a) }
        if a / 12 == b / 12 { return "\(monthNames[a % 12])–\(monthName(b))" }
        return "\(monthName(a))–\(monthName(b))"
    }
    /// Runs of consecutive months, written briefly: "July–November 2026", "March 2026 and May 2026".
    static func runs(_ months: [Int]) -> String {
        var parts: [String] = []
        var i = 0
        let m = months.sorted()
        while i < m.count {
            var j = i
            while j + 1 < m.count && m[j + 1] == m[j] + 1 { j += 1 }
            parts.append(span(m[i], m[j])); i = j + 1
        }
        return parts.count <= 2 ? parts.joined(separator: " and ") : parts.dropLast().joined(separator: ", ") + " and " + parts.last!
    }

    static let gluedMonth = try! NSRegularExpression(pattern: "(?<=[a-z])(?=(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec))")
    /// The month a line refers to, if it names one ("for June 2026", "forJune 2026").
    static func month(in line: String) -> (index: Int, day: Int?)? {
        let spaced = gluedMonth.stringByReplacingMatches(in: line, range: NSRange(location: 0, length: (line as NSString).length), withTemplate: " ")
        guard let d = PassageLinker.dates(in: spaced).first, let i = monthIndex(d.key) else { return nil }
        let day = d.exactKey.split(separator: "-").count == 3 ? Int(d.exactKey.split(separator: "-")[2]) : nil
        return (i, day)
    }

    static let term = try! NSRegularExpression(pattern: #"\b(\d{1,2})\s+months?\s+(?:from|starting|beginning|commencing)\s+(.{6,40})"#, options: [.caseInsensitive])
    static let fy = try! NSRegularExpression(pattern: #"\bF\.?Y\.?\s?(\d{4})\s?[-–/]\s?(\d{2,4})\b"#, options: [.caseInsensitive])
    static let yearly = try! NSRegularExpression(pattern: #"\b(a year|per year|per annum|p\.a\.|annual|annually|yearly)\b"#, options: [.caseInsensitive])

    /// Indian grouping for rupees (₹3,42,000), plain grouping for other sums.
    public static func rupees(_ v: Double) -> String {
        // A long reference number read as a sum would not fit a whole number.
        guard let n = Int(exactly: v.rounded()) else { return "₹" + String(format: "%.0f", v) }
        var s = String(n)
        guard s.count > 3 else { return "₹" + s }
        let last3 = String(s.suffix(3)); s = String(s.dropLast(3))
        var groups: [String] = []
        while s.count > 2 { groups.insert(String(s.suffix(2)), at: 0); s = String(s.dropLast(2)) }
        if !s.isEmpty { groups.insert(s, at: 0) }
        return "₹" + groups.joined(separator: ",") + "," + last3
    }

    // MARK: Reading files

    struct Fact {
        var passage: Passage
        var value: Double
        var label: String?
        var month: Int?
        var yearly: Bool
        /// The row's own name in a table ("Scooter rental 3 days").
        var item: String?
        var fromTable: Bool
        var fileID: Int64 { passage.fileID }
    }

    struct Term { var label: String; var start: Int; var months: Int; var startText: String; var passage: Passage }

    struct Doc {
        var id: Int64
        var name: String
        var facts: [Fact] = []
        var terms: [Term] = []
        var fy: (start: Int, label: String)?
        /// A table with a money column and no month column: a list of items, each of which a document could back.
        var itemTable = false
        var tableLabel: String?
    }

    public struct FileInfo: Sendable {
        public var id: Int64
        public var name: String
        public var pages: [(page: Int, text: String)]
        public var hash: String?
        public init(id: Int64, name: String, pages: [(page: Int, text: String)], hash: String?) {
            self.id = id; self.name = name; self.pages = pages; self.hash = hash
        }
    }

    static func cells(_ line: String) -> [String] { line.split(separator: ",", omittingEmptySubsequences: false).map { String($0) } }

    static func read(_ f: FileInfo) -> Doc {
        var doc = Doc(id: f.id, name: f.name)
        let lines = PassageLinker.readableLines(pages: f.pages)
        guard !lines.isEmpty else { return doc }
        let title = lines.prefix(2).map(\.text).joined(separator: " ")
        let dLabel = docLabel(title: title, fileName: f.name)
        let docMonth = lines.prefix(3).lazy.compactMap { month(in: $0.text)?.index }.first

        // A table: the first line names its columns and the following lines have as many cells.
        let header = cells(lines[0].text)
        let rows = lines.dropFirst().filter { cells($0.text).count == header.count }
        if header.count >= 2, rows.count >= 2, rows.count >= (lines.count - 1) * 2 / 3 {
            let h = header.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
            guard let amountCol = h.firstIndex(where: { c in ["amount", "inr", "price", "cost", "total"].contains { c.contains($0) } })
            else { return doc }
            let monthCol = h.firstIndex(of: "month") ?? h.indices.first { i in
                i != amountCol && rows.allSatisfy { r in month(in: cells(r.text)[i]) != nil && Double(cells(r.text)[i].trimmingCharacters(in: .whitespaces)) == nil }
            }
            let itemCol = h.indices.first { i in i != amountCol && i != monthCol && rows.allSatisfy { r in
                let c = cells(r.text)[i].trimmingCharacters(in: .whitespaces)
                return c.rangeOfCharacter(from: .letters) != nil
            } }
            let tLabel = vocabulary.first { contains((f.name as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " "), word: $0.word) != nil }?.label
            doc.tableLabel = tLabel
            doc.itemTable = monthCol == nil && itemCol != nil
            for r in rows {
                let c = cells(r.text)
                guard let v = Double(c[amountCol].filter { $0.isNumber || $0 == "." }), v > 0 else { continue }
                let start = c[..<amountCol].reduce(0) { $0 + ($1 as NSString).length + 1 }
                let p = Passage(fileID: f.id, page: r.page, line: r.text, start: start, length: (c[amountCol] as NSString).length)
                doc.facts.append(Fact(passage: p, value: v, label: tLabel, month: monthCol.flatMap { month(in: c[$0])?.index },
                                      yearly: false, item: itemCol.map { c[$0].trimmingCharacters(in: .whitespaces) }, fromTable: true))
            }
            return doc
        }

        for l in lines {
            let ns = l.text as NSString
            var clauseStart = 0
            let lineMonth = month(in: l.text)?.index
            let isYearly = yearly.firstMatch(in: l.text, range: NSRange(location: 0, length: ns.length)) != nil
            for m in money(in: l.text) {
                var from = clauseStart
                let before = ns.substring(with: NSRange(location: 0, length: m.range.location))
                for sep in [". ", "; ", ", "] {
                    let r = (before as NSString).range(of: sep, options: .backwards)
                    if r.location != NSNotFound { from = max(from, r.location + r.length) }
                }
                let prefix = ns.substring(with: NSRange(location: from, length: m.range.location - from))
                let p = Passage(fileID: f.id, page: l.page, line: l.text, start: m.range.location, length: m.range.length)
                doc.facts.append(Fact(passage: p, value: m.value, label: label(prefix: prefix, docLabel: dLabel),
                                      month: lineMonth ?? (dLabel != nil ? docMonth : nil), yearly: isYearly, item: nil, fromTable: false))
                clauseStart = m.range.location + m.range.length
            }
            if doc.fy == nil, let m = fy.firstMatch(in: l.text, range: NSRange(location: 0, length: ns.length)), let y = Int(ns.substring(with: m.range(at: 1))) {
                doc.fy = (y * 12 + 3, "FY \(y)-\(String(format: "%02d", (y + 1) % 100))")
            }
            if let m = term.firstMatch(in: l.text, range: NSRange(location: 0, length: ns.length)),
               let n = Int(ns.substring(with: m.range(at: 1))), n >= 1, let start = month(in: ns.substring(with: m.range(at: 2))) {
                let startText = PassageLinker.dates(in: ns.substring(with: m.range(at: 2))).first?.label ?? monthName(start.index)
                doc.terms.append(Term(label: "", start: start.index, months: n, startText: startText,
                                      passage: Passage(fileID: f.id, page: l.page, line: l.text, start: m.range.location, length: m.range.length)))
            }
        }
        // A term applies to what the same document charges every month ("Monthly rent: Rs. 28,500").
        if !doc.terms.isEmpty {
            let monthly = Set(doc.facts.filter { !$0.yearly && $0.month == nil }.compactMap(\.label)).filter { $0 != "deposit" }
            doc.terms = doc.terms.flatMap { t in monthly.map { var x = t; x.label = $0; return x } }
        }
        return doc
    }

    // MARK: Checks

    static func link(_ kind: LinkKind, _ key: String, _ label: String, _ a: Passage, _ b: Passage, exact: Bool = true) -> PassageLink {
        PassageLink(kind: kind, key: key, label: label, a: a, b: b, exact: exact, fileCount: 2)
    }

    /// Everything worth checking in these files. `today` bounds which months should have a record by now.
    public static func run(_ files: [FileInfo], today: Date = Date()) -> [CanvasCheck] {
        let docs = files.map(read)
        let names = Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0.name) })
        let comps = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: today)
        let now = (comps.year ?? 2000) * 12 + (comps.month ?? 1) - 1
        var out: [CanvasCheck] = []
        let facts = docs.flatMap(\.facts)

        // 1. What a file charges every month, agreed or not across files.
        var monthlyValue: [String: Double] = [:]
        for label in ["rent", "maintenance", "emi", "premium", "salary", "sip"] {
            var perFile: [(Fact, Set<Double>)] = []
            for d in docs {
                let fs = d.facts.filter { $0.label == label && !$0.yearly }
                guard !fs.isEmpty else { continue }
                perFile.append((fs[0], Set(fs.map(\.value))))
            }
            let clear = perFile.filter { $0.1.count == 1 }
            guard clear.count >= 2 else { if let only = clear.first { monthlyValue[label] = only.0.value }; continue }
            let values = Set(clear.map(\.0.value))
            if values.count == 1 {
                monthlyValue[label] = clear[0].0.value
                let chain = zip(clear, clear.dropFirst()).map { link(.agrees, "\(label)", rupees(clear[0].0.value), $0.0.passage, $1.0.passage) }
                out.append(CanvasCheck(id: "agree:\(label)", verdict: .agrees,
                    title: "\(label.capitalized) is \(rupees(clear[0].0.value)) in all \(clear.count) files",
                    detail: "The same \(label) appears in \(clear.map { names[$0.0.fileID] ?? "" }.joined(separator: ", ")).",
                    evidence: clear.map(\.0.passage), links: chain))
            } else {
                // The figure most files give is taken as the usual one; the others are shown against it.
                let common = Dictionary(grouping: clear, by: { $0.0.value }).max { $0.value.count < $1.value.count }!.key
                monthlyValue[label] = common
                let base = clear.first { $0.0.value == common }!.0
                for (f, _) in clear where f.value != common {
                    out.append(CanvasCheck(id: "differs:\(label):\(f.fileID)", verdict: .differs,
                        title: "\(label.capitalized) differs: \(rupees(f.value)) here, \(rupees(common)) elsewhere",
                        detail: "\(names[f.fileID] ?? "One file") gives \(rupees(f.value)), but \(names[base.fileID] ?? "another file") gives \(rupees(common)). It may have changed, or one of them may be wrong.",
                        evidence: [base.passage, f.passage], links: [link(.differs, label, rupees(f.value), base.passage, f.passage)]))
                }
            }
        }

        // 2. Monthly records with months missing.
        let terms = docs.flatMap(\.terms)
        for label in Set(facts.filter { $0.month != nil && !$0.yearly }.compactMap(\.label)) {
            let records = facts.filter { $0.label == label && $0.month != nil && !$0.yearly }
            let found = Set(records.compactMap(\.month))
            guard let first = found.min(), let last = found.max() else { continue }
            var expected = Set(first...last)
            let t = terms.first { $0.label == label }
            // An agreement that starts after today has no months to account for yet.
            if let t, t.start <= now { expected.formUnion(t.start...min(t.start + t.months - 1, now)) }
            guard found.count >= 2 || t != nil else { continue }
            let missing = expected.subtracting(found).filter { $0 <= now }.sorted()
            let latest = records.max { ($0.month ?? 0) < ($1.month ?? 0) }!
            let foundText = "\(runs(Array(found))) (\(found.count) \(found.count == 1 ? "month" : "months"))"
            if missing.isEmpty {
                guard found.count >= 3 else { continue }
                out.append(CanvasCheck(id: "series:\(label)", verdict: .agrees,
                    title: "\(label.capitalized) recorded every month, \(runs(Array(found)))",
                    detail: "No month is missing between the first and the latest record.",
                    evidence: records.sorted { ($0.month ?? 0) < ($1.month ?? 0) }.map(\.passage), links: []))
            } else {
                var detail = "Records found for \(foundText)."
                if let t { detail += " The agreement runs \(t.months) months from \(t.startText), so \(missing.count) \(missing.count == 1 ? "month" : "months") up to now \(missing.count == 1 ? "has" : "have") no record here." }
                detail += " They may be paid but not saved in this collection."
                var evidence = [latest.passage]
                var links: [PassageLink] = []
                if let t { evidence.insert(t.passage, at: 0); links.append(link(.missing, "series:\(label)", "no record", t.passage, latest.passage, exact: false)) }
                out.append(CanvasCheck(id: "series:\(label)", verdict: .missing,
                    title: "No \(label) record for \(runs(missing))", detail: detail, evidence: evidence, links: links))
            }
        }

        // 3. Yearly totals against what is charged each month, and the months a year actually covers.
        for d in docs { for f in d.facts where f.yearly {
            guard let label = f.label, let m = monthlyValue[label], let base = facts.first(where: { $0.label == label && !$0.yearly && $0.value == m }) else { continue }
            if let fy = d.fy, let t = terms.first(where: { $0.label == label }) {
                let covered = Set(fy.start...(fy.start + 11)).intersection(Set(t.start...(t.start + t.months - 1))).count
                let expected = Double(covered) * m
                if covered < 12, abs(expected - f.value) > 1 {
                    out.append(CanvasCheck(id: "yearly:\(label):\(d.id)", verdict: .differs,
                        title: "\(rupees(f.value)) of \(label) for \(fy.label) doesn't match the agreement",
                        detail: "\(names[d.id] ?? "This file") gives \(rupees(f.value)) for \(fy.label) (\(span(fy.start, fy.start + 11))). The agreement starts \(t.startText), so it covers \(covered) \(covered == 1 ? "month" : "months") of that year\(covered == 1 ? ", \(rupees(expected)) in all" : ": \(rupees(expected)) at \(rupees(m)) a month"). If an earlier home makes up the rest, keep its receipts too.",
                        evidence: [f.passage, t.passage, base.passage],
                        links: [link(.differs, "yearly:\(label)", rupees(f.value), f.passage, t.passage)]))
                    continue
                }
            }
            if abs(f.value - 12 * m) <= 1 {
                out.append(CanvasCheck(id: "yearly:\(label):\(d.id)", verdict: .agrees,
                    title: "\(rupees(f.value)) a year is 12 months of \(rupees(m)) \(label)",
                    detail: "The yearly figure in \(names[d.id] ?? "this file") matches the monthly \(label).",
                    evidence: [f.passage, base.passage], links: [link(.agrees, "yearly:\(label)", rupees(f.value), f.passage, base.passage)]))
            }
        } }

        // 4. A deposit with no record of it being paid.
        let proofs = facts.filter { !$0.fromTable }
        for f in facts where f.label == "deposit" && !f.fromTable {
            let lower = f.passage.line.lowercased()
            guard lower.contains("security deposit") || lower.contains("advance") else { continue }
            let paid = proofs.first { $0.fileID != f.fileID && $0.value == f.value &&
                ($0.passage.line.lowercased().contains("deposit") || $0.passage.line.lowercased().contains("advance") || $0.label == "deposit") }
            if let p = paid {
                out.append(CanvasCheck(id: "deposit:\(f.fileID)", verdict: .agrees,
                    title: "Deposit of \(rupees(f.value)) has a payment record",
                    detail: "\(names[p.fileID] ?? "Another file") shows the same deposit.",
                    evidence: [f.passage, p.passage], links: [link(.agrees, "deposit", rupees(f.value), f.passage, p.passage)]))
            } else {
                out.append(CanvasCheck(id: "deposit:\(f.fileID)", verdict: .missing,
                    title: "No record of the \(rupees(f.value)) deposit being paid",
                    detail: "\(names[f.fileID] ?? "A file") mentions a deposit of \(rupees(f.value)), but nothing else in this collection shows it being paid. A receipt or bank record helps when you ask for it back.",
                    evidence: [f.passage], links: []))
            }
        }

        // 5. Items in a list that no document backs ("expenses.csv": which have a receipt).
        for d in docs where d.itemTable {
            var backed: [(Fact, Fact)] = [], unbacked: [Fact] = []
            for f in d.facts where f.value >= 500 {
                if let p = proofs.first(where: { $0.fileID != d.id && $0.value == f.value }) { backed.append((f, p)) } else { unbacked.append(f) }
            }
            // A list where nothing at all matches is a statement or a summary, not a claim list; stay quiet.
            guard !backed.isEmpty else { continue }
            let total = backed.count + unbacked.count
            if unbacked.isEmpty {
                out.append(CanvasCheck(id: "items:\(d.id)", verdict: .agrees,
                    title: "Every item in \(d.name) has a document",
                    detail: "Each of the \(total) amounts appears in another file.",
                    evidence: backed.flatMap { [$0.0.passage, $0.1.passage] },
                    links: backed.map { link(.agrees, "items:\(d.id)", rupees($0.0.value), $0.0.passage, $0.1.passage) }))
            } else {
                let list = unbacked.map { "\($0.item ?? "An item") (\(rupees($0.value)))" }.joined(separator: ", ")
                out.append(CanvasCheck(id: "items:\(d.id)", verdict: .missing,
                    title: "\(unbacked.count) of \(total) items in \(d.name) have no document",
                    detail: "No receipt or record in this collection shows \(list)." +
                        (backed.isEmpty ? "" : " The other \(backed.count) match a document, joined by a line."),
                    evidence: unbacked.map(\.passage) + backed.flatMap { [$0.0.passage, $0.1.passage] },
                    links: backed.map { link(.agrees, "items:\(d.id)", rupees($0.0.value), $0.0.passage, $0.1.passage) }))
            }
        }

        // 6. The same file saved twice.
        let byHash = Dictionary(grouping: files.filter { ($0.hash ?? "").count > 8 }, by: { $0.hash! })
        for (h, same) in byHash where same.count >= 2 {
            let sorted = same.sorted { $0.name.count < $1.name.count }
            let first = sorted.map { f in Passage(fileID: f.id, page: f.pages.first?.page ?? 0,
                                                  line: PassageLinker.readableLines(pages: f.pages).first?.text ?? f.name, start: 0, length: 0) }
            out.append(CanvasCheck(id: "dup:\(h)", verdict: .duplicate,
                title: "\(sorted[0].name) is saved \(same.count) times",
                detail: "\(sorted.dropFirst().map(\.name).joined(separator: ", ")) \(same.count == 2 ? "is" : "are") an exact copy. Keeping one is enough.",
                evidence: first, links: zip(first, first.dropFirst()).map { link(.agrees, "dup:\(h)", "same file", $0, $1) }))
        }

        let order: [CheckVerdict: Int] = [.differs: 0, .missing: 1, .duplicate: 2, .agrees: 3]
        return out.sorted { (order[$0.verdict]!, $0.title) < (order[$1.verdict]!, $1.title) }
    }
}

extension PassageChecks {
    /// The checks for these files, read from the index.
    public static func load(store: Store, fileIDs: [Int64], today: Date = Date()) -> [CanvasCheck] {
        let hashes = store.contentHashes(fileIDs: fileIDs)
        let infos = fileIDs.prefix(60).compactMap { id -> FileInfo? in
            guard let f = try? store.file(id) else { return nil }
            return FileInfo(id: id, name: f.name, pages: store.pageTexts(fileID: id), hash: hashes[id])
        }
        return run(infos, today: today)
    }
}
