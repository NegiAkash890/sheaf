import Foundation

/// A suggested file name must be backed by the file itself. The writing model sometimes names a file after
/// something the page never mentions ("Exchange Rate History" for a fund-holdings table), and a confident wrong
/// name is worse than the name the file already has. A name is kept when more than half of its distinctive words
/// (not a kind of paper like "report", not a month or year) show up in the file's text or current name. Half is enough when one of
/// them is a name the page writes with a capital: "Goa Travel Tips" on a page about Goa that never says "travel".
/// Text that is not mostly Latin script is not checked, so names for other scripts are never blocked by this.
/// `SHEAF_NAME_GROUNDING=0` turns it off.
enum NameGrounding {
    static var enabled: Bool { ProcessInfo.processInfo.environment["SHEAF_NAME_GROUNDING"] != "0" }

    /// Words that say what kind of paper it is, not what it is about.
    static let kindWords: Set<String> = [
        "document", "documents", "doc", "docs", "report", "reports", "notes", "note", "summary", "analysis", "guide", "overview",
        "list", "details", "detail", "record", "records", "file", "files", "data", "study", "plan", "letter", "certificate",
        "statement", "invoice", "receipt", "form", "sheet", "slides", "deck", "photo", "image", "screenshot", "scene",
        "itinerary", "tips", "ideas", "breakdown", "features", "specs", "steps", "instructions", "tracker",
        "illustration", "table", "brief", "draft", "copy", "final", "version", "information", "description", "details",
        "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december",
        "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec", "the", "and", "for", "from", "with"]

    static func words(_ s: String) -> [String] {
        s.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count >= 3 }
    }

    /// A year in a suggested name that is neither on the page nor in the name the file has: writing models make them up ("Budget 2024").
    /// The rest of the name stays. "2024-25" stands on "2024", "FY 24-25" or "14/03/24".
    static func withoutInventedYears(_ name: String, page: String, fileName: String) -> String {
        guard enabled else { return name }
        let have = page + " " + fileName
        func said(_ year: String) -> Bool {
            if have.contains(year) { return true }
            // Written short on the page: 14/03/24, Mar '24, FY24-25.
            return have.range(of: "(?:[/.'’-]|FY\\s?|AY\\s?)" + year.suffix(2) + "(?!\\d)", options: [.regularExpression, .caseInsensitive]) != nil
        }
        guard let r = try? NSRegularExpression(pattern: "(?<!\\d)((?:19|20)\\d\\d)(?:\\s?[-–/]\\s?(?:(?:19|20)?\\d\\d))?(?!\\d)") else { return name }
        var out = name, cut = false
        for m in r.matches(in: name, range: NSRange(name.startIndex..., in: name)).reversed() {
            guard let y = Range(m.range(at: 1), in: name), let all = Range(m.range, in: name), !said(String(name[y])) else { continue }
            out.removeSubrange(out.index(out.startIndex, offsetBy: name.distance(from: name.startIndex, to: all.lowerBound))..<out.index(out.startIndex, offsetBy: name.distance(from: name.startIndex, to: all.upperBound)))
            cut = true
        }
        guard cut else { return name }
        // What it leaves behind: "Budget ()", "Report for", "Trip - ".
        out = out.replacingOccurrences(of: "\\(\\s*\\)|\\[\\s*\\]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: " -–_,"))
        // "Report for June" loses the month with its year, and then the "for".
        for _ in 0..<3 { out = out.replacingOccurrences(of: "(?i)\\s+(for|of|in|from|the|year|fy|ay|january|february|march|april|may|june|july|august|september|october|november|december)$", with: "", options: .regularExpression) }
        return out.trimmingCharacters(in: CharacterSet(charactersIn: " -–_,"))
    }

    static func mostlyLatin(_ s: String) -> Bool {
        var letters = 0, latin = 0
        for u in s.unicodeScalars where CharacterSet.letters.contains(u) { letters += 1; if u.value < 0x250 { latin += 1 } }
        return letters == 0 || latin * 10 >= letters * 8
    }

    static func supported(name: String, page: String, fileName: String) -> Bool {
        guard enabled, mostlyLatin(page) else { return true }
        let own = words(name).filter { !kindWords.contains($0) && !AppleNames.kindWords.contains($0) }
        if own.isEmpty { return true }
        let have = Set(words(page + " " + fileName))
        let found = own.filter { w in
            let stem = String(w.prefix(5))
            return have.contains { $0.hasPrefix(stem) || (stem.hasPrefix($0) && $0.count >= 4) }
        }
        if found.count * 2 > own.count { return true }
        guard found.count * 2 == own.count else { return false }
        let capitals = Set(page.split(whereSeparator: { !$0.isLetter }).filter { $0.first?.isUppercase == true && $0.contains(where: \.isLowercase) }.map { $0.lowercased() })
        let small = Set(page.split(whereSeparator: { !$0.isLetter }).filter { $0.first?.isLowercase == true }.map(String.init))
        return found.contains { capitals.contains($0) && !small.contains($0) }
    }
}
