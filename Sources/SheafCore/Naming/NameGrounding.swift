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
