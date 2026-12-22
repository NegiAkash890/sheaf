import Foundation

/// What kind of paper a file is (a résumé, a certificate, a marksheet…), guessed from its name and
/// first page with plain keyword rules: no model. Collections use it so a résumé that lists a few
/// certificates does not end up among the certificates. Nil when nothing clearly matches.
public enum DocKind {
    /// The list itself is in PaperCatalogue. Here its words are turned into bytes once: a library has thousands of pages, and
    /// looking for bytes is many times faster than looking for characters.
    private struct Rule: Sendable { let kind: String; let names: [[UInt8]]; let cues: [[UInt8]] }
    private static let rules: [Rule] = PaperCatalogue.papers.map { Rule(kind: $0.kind, names: $0.names.map { Array($0.utf8) }, cues: $0.cues.map { Array($0.utf8) }) }

    /// Where `needle` first appears, in bytes.
    private static func position(_ needle: [UInt8], in hay: [UInt8]) -> Int? {
        guard !needle.isEmpty, hay.count >= needle.count else { return nil }
        return hay.withUnsafeBytes { h in
            needle.withUnsafeBytes { n in
                guard let base = h.baseAddress, let hit = memmem(base, h.count, n.baseAddress!, n.count) else { return nil }
                return UnsafeRawPointer(hit) - base
            }
        }
    }
    /// The top of a page in small letters with single spaces, so words split over two lines are still found.
    private static func page(_ text: String) -> String {
        String(text.prefix(1500)).lowercased().replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }
    private static func kind(ofPage t: [UInt8]) -> String? {
        rules.first { r in r.cues.contains { position($0, in: t) != nil } }?.kind
    }

    static let broadKinds: Set<String> = ["photo", "software"]
    static let codeExtensions: Set<String> = ["js", "mjs", "cjs", "ts", "tsx", "jsx", "py", "ipynb", "swift", "java", "kt", "go", "rs", "rb",
                                              "php", "c", "cc", "cpp", "h", "hpp", "cs", "sh", "zsh", "json", "yml", "yaml", "toml", "xml",
                                              "css", "scss", "sql", "lock", "gradle", "plist", "env"]
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "tif", "tiff", "bmp"]

    /// The kind the page's own words show, ignoring the file name. Used to check a name-based guess before
    /// a file is named after its kind.
    public static func fromText(_ text: String) -> String? {
        let t = page(text)
        return kind(ofPage: Array(t.utf8)) ?? (looksLikeTicket(t) ? "ticket" : nil)
    }

    /// One mention of an "e-ticket" or a PNR does not make a page a ticket (support tickets, booking policies, app screens). A
    /// boarding pass says so; anything else needs a second sign of a journey.
    static func looksLikeTicket(_ page: String) -> Bool {
        let words = Set(page.split(whereSeparator: { !$0.isLetter && $0 != "-" }).map(String.init))
        guard !words.isDisjoint(with: ["pnr", "e-ticket", "eticket"]) else { return false }
        let signs: Set<String> = ["pnr", "e-ticket", "eticket", "onward", "passenger", "passengers", "departure", "depart", "arrival", "gate", "seat", "berth", "coach", "flight", "train", "boarding"]
        return words.intersection(signs).count >= 2
    }

    /// Papers that stand on their own wherever they turn up: a marksheet belongs with marksheets, an ID with IDs. Receipts,
    /// tickets, bills, rent papers and photos are not among them: they go with their trip or their flat.
    static let ownShelf: Set<String> = Set(PaperCatalogue.papers.filter { $0.shelf == .own }.map(\.kind))
    /// What a page is but not what it is about: an assignment and a syllabus belong with their course, so these never pull
    /// files together or apart.
    static let topical: Set<String> = Set(PaperCatalogue.papers.filter { $0.shelf == .topic }.map(\.kind))

    /// Kinds that share a shelf: a blood test belongs with the prescriptions.
    static func shelf(_ kind: String) -> String { kind == "lab report" ? "medical paper" : kind }

    /// The kind, only when there is no doubt: the file's name says it, or its page does near the top or in two ways. A kind
    /// mentioned once further down (an Aadhaar number on a vaccination certificate) is not enough to move a file.
    public static func sure(name: String, text: String) -> String? {
        guard let kind = guess(name: name, text: text) else { return nil }
        if guess(name: name, text: "") == kind { return kind }
        let t = Array(page(text).utf8)
        let found = rules.filter { $0.kind == kind }.flatMap(\.cues).compactMap { position($0, in: t) }
        guard let first = found.min() else { return nil }
        return found.count >= 2 || first < 300 ? kind : nil
    }

    public static func guess(name: String, text: String) -> String? {
        let base = (name as NSString).lastPathComponent
        let ext = (base as NSString).pathExtension.lowercased()
        let n = " " + base.lowercased().replacingOccurrences(of: "[_\\-.]+", with: " ", options: .regularExpression) + " "
        // "transcript.json" is a program's output, not a marksheet.
        if codeExtensions.contains(ext) { return "software" }
        let nameBytes = Array(n.utf8)
        if let r = rules.first(where: { r in r.names.contains { position($0, in: nameBytes) != nil } }) { return r.kind }
        let t = page(text)
        if let k = kind(ofPage: Array(t.utf8)) { return k }
        if looksLikeTicket(t) { return "ticket" }
        // A picture with little writing in it is a photo; one of a single person (labels from Apple's
        // classifier) is kept apart from trip and event photos.
        if imageExtensions.contains(ext) {
            let words = t.split(whereSeparator: { !$0.isLetter }).filter { $0.count >= 4 }
            if t.contains("portrait") || t.contains("headshot") || t.contains("selfie") { return "portrait photo" }
            if words.count < 40 { return "photo" }
        }
        return nil
    }

    /// Edge weights with the kind of paper taken into account: same kind pulls together, two different
    /// known kinds pull apart. Files of unknown kind are left as they were.
    public static func adjust(_ edges: [Pair: Double], kinds: [Int64: String]) -> [Pair: Double] {
        guard !kinds.isEmpty else { return edges }
        var out = edges
        for (p, w) in edges {
            guard let a = kinds[p.a], let b = kinds[p.b], !topical.contains(a), !topical.contains(b) else { continue }
            // Broad kinds (any photo, any software file) only keep apart from other kinds; being both photos
            // says nothing about being the same trip, so they get no pull together.
            out[p] = a != b ? w * 0.45 : (broadKinds.contains(a) ? w : w * 1.3)
        }
        return out
    }
}
