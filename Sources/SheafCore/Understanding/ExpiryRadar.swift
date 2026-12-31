import Foundation

/// A date in a file that someone will want to know about: "Expiry date 14/03/2027", "Renewal due 1 June 2027".
public struct RadarItem: Identifiable, Hashable {
    public var id: String { "\(fileID)-\(Int(date.timeIntervalSince1970))-\(label)" }
    public let fileID: Int64
    public let label: String          // Expires, Renews, Due, Ends, Matures
    public let date: Date
    public let snippet: String        // the words around it, for a glance
    /// The sentence with the date in it. A snippet starts and ends wherever 30 letters fall, often mid-word
    /// ("ith cream and methi. Passport expires 14 Mar 2027."), so the parts around that sentence are dropped.
    public var headline: String {
        let parts = snippet.replacingOccurrences(of: " · ", with: ". ").components(separatedBy: ". ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " .")) }.filter { !$0.isEmpty }
        let word = "expir|valid|renew|due|matur|end"
        func has(_ t: String, _ p: String) -> Bool { t.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil }
        let best = parts.first { has($0, word) && has($0, "\\d") } ?? parts.joined(separator: ". ")
        guard let first = best.first else { return label }
        return first.uppercased() + best.dropFirst()
    }
    /// What it is and what happens: "Passport expires", "Insurance policy renews". Just "Expires" when the text does not say what.
    public var title: String {
        let line = headline
        guard let k = line.range(of: ExpiryRadar.keywords, options: [.regularExpression, .caseInsensitive]) else { return label }
        let before = line[..<k.lowerBound].components(separatedBy: CharacterSet(charactersIn: ",;:|()#*\"")).last ?? ""
        let small: Set<String> = ["your", "the", "this", "is", "its", "a", "an", "and", "of", "to", "for", "on", "will", "be", "has", "-", "–"]
        var words = before.split(separator: " ").map(String.init)
        while let f = words.first, small.contains(f.lowercased()) { words.removeFirst() }
        while let l = words.last, small.contains(l.lowercased()) { words.removeLast() }
        words = Array(words.suffix(4))
        guard let first = words.first, words.joined().contains(where: \.isLetter), !words.joined().contains(where: \.isNumber) else { return label }
        words[0] = first.prefix(1).uppercased() + first.dropFirst()
        return words.joined(separator: " ") + " " + label.lowercased()
    }
    public func daysLeft(from now: Date = Date()) -> Int {
        Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: now), to: Calendar.current.startOfDay(for: date)).day ?? 0
    }
}

/// Finds expiry, renewal and due dates in the text of files, with plain rules (no model): a keyword
/// ("valid until", "renewal date", "expires on") followed closely by a date. Day-first dates are assumed
/// ("03/04/2027" is 3 April) unless the numbers can only mean month-first.
public enum ExpiryRadar {
    static let keywords = "date of expiry|expiry date|expiry|expires on|expires|expired|expiration date|expiration|valid until|valid till|valid upto|valid up to|valid through|valid thru|valid to|valid upto|renewal date|renewal due|renews on|renew by|renewal|due date|due on|due by|next due|payment due|policy end date|policy end|end date|maturity date|matures on"
    static let months = "jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?"
    static let datePattern = "(\\d{4}-\\d{2}-\\d{2}|\\d{1,2}[/.\\-]\\d{1,2}[/.\\-]\\d{2,4}|\\d{1,2}(?:st|nd|rd|th)?[\\s,.\\-]+(?:of\\s+)?(?:\(months))[a-z]*[\\s,.\\-]+\\d{2,4}|(?:\(months))[a-z]*\\.?\\s+\\d{1,2}(?:st|nd|rd|th)?,?\\s+\\d{4})"
    static let regex = try! NSRegularExpression(pattern: "(\(keywords))[^\\n\\d]{0,24}?(?:[:\\-–]\\s*)?[^\\n]{0,24}?\(datePattern)", options: [.caseInsensitive])

    static func label(for keyword: String) -> String {
        let k = keyword.lowercased()
        if k.contains("renew") { return "Renews" }
        if k.contains("due") { return "Due" }
        if k.contains("matur") { return "Matures" }
        if k.contains("end") { return "Ends" }
        return "Expires"
    }

    static let monthIndex: [String: Int] = ["jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6, "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12]

    /// Reads one date as written; nil when it is not a real date.
    public static func parse(_ raw: String) -> Date? {
        let s = raw.lowercased().trimmingCharacters(in: .whitespaces)
        var d = 0, m = 0, y = 0
        func year(_ v: Int) -> Int { v < 100 ? 2000 + v : v }
        let nums = s.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        if let r = s.range(of: "^\\d{4}-\\d{2}-\\d{2}$", options: .regularExpression), r.lowerBound == s.startIndex, nums.count == 3 {
            y = nums[0]; m = nums[1]; d = nums[2]
        } else if let mon = monthIndex.first(where: { s.contains($0.key) })?.value {
            m = mon
            // "14 march 2027" or "march 14, 2027": the day is the small number, the year the other.
            guard nums.count >= 2 else { return nil }
            let dayNum = nums.first { $0 <= 31 } ?? 0
            let yearNum = nums.last { $0 != dayNum || $0 > 31 } ?? 0
            d = dayNum; y = year(yearNum)
        } else if nums.count == 3 {
            d = nums[0]; m = nums[1]; y = year(nums[2])
            if m > 12 && d <= 12 { swap(&d, &m) }          // month-first, as "03/14/2027"
        } else { return nil }
        guard (1...12).contains(m), (1...31).contains(d), (1990...2100).contains(y) else { return nil }
        var c = DateComponents(); c.year = y; c.month = m; c.day = d; c.hour = 12
        let cal = Calendar(identifier: .gregorian)
        guard let date = cal.date(from: c), cal.component(.day, from: date) == d else { return nil }
        return date
    }

    /// Dates found in one piece of text.
    public static func scan(_ text: String, fileID: Int64) -> [RadarItem] {
        let ns = text as NSString
        var out: [RadarItem] = []
        regex.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m, m.numberOfRanges >= 3,
                  let date = parse(ns.substring(with: m.range(at: 2))) else { return }
            let kw = ns.substring(with: m.range(at: 1))
            let from = max(0, m.range.location - 30)
            let to = min(ns.length, m.range.location + m.range.length + 20)
            let snip = ns.substring(with: NSRange(location: from, length: to - from))
                .replacingOccurrences(of: "\\s*\\n\\s*", with: " · ", options: .regularExpression)     // lines stay apart
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            out.append(RadarItem(fileID: fileID, label: label(for: kw), date: date, snippet: snip))
        }
        return out
    }
}

extension Store {
    /// Every expiry, renewal and due date from -1 year to +15 years found in the library, soonest first.
    public func radar(now: Date = Date()) -> [RadarItem] {
        // The word index finds the pages that speak of such a date. Text read off a card often runs its words together
        // ("DateofExpiry"), which only a look inside the words finds.
        var pages: [(Int64, String)] = []
        try? db.each("""
            SELECT p.file_id f, p.text t FROM pages p JOIN files x ON x.id=p.file_id
            WHERE x.missing=0 AND (p.text LIKE '%expir%' OR p.text LIKE '%renew%' OR p.text LIKE '%matur%'
               OR p.id IN (SELECT rowid FROM pages_fts WHERE pages_fts MATCH 'valid OR due OR "end date" OR "policy end"*')) ORDER BY p.id
            """) { pages.append(($0.int(0), $0.text(1))) }
        let lo = now.addingTimeInterval(-365 * 86_400), hi = now.addingTimeInterval(15 * 365 * 86_400)
        var seen = Set<String>(), out: [RadarItem] = []
        var perFile: [Int64: Int] = [:]
        for (f, t) in pages {
            for item in ExpiryRadar.scan(t, fileID: f) where item.date >= lo && item.date <= hi {
                guard seen.insert(item.id).inserted, perFile[f, default: 0] < 3 else { continue }
                perFile[f, default: 0] += 1
                out.append(item)
            }
        }
        return out.sorted { $0.date < $1.date }
    }
}
