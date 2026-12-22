import Foundation

/// The parts of a search that are about a file's kind, age, size, folder or name rather than its
/// content: "pkg files", "pdfs from last week about rent", "videos larger than 1 GB", "not images".
/// Found with plain rules (no model), applied as one database lookup, and taken out of the query so
/// what is left ("about rent") is searched by meaning. Each filter keeps the words it came from, so
/// the app can show it as a chip and take it off again.
public struct QueryFilters: Equatable {
    public struct Filter: Equatable, Identifiable {
        public enum Kind: Equatable {
            case kind(name: String, exts: Set<String>)
            case notKind(name: String, exts: Set<String>)
            case modified(after: Double?, before: Double?)
            case size(min: Int64?, max: Int64?)
            case folder(String)
            case named(String)
            case source(String)
        }
        public var kind: Kind
        /// The words in the query this filter came from.
        public var words: String
        /// A short label for a chip: "Installers", "Last week", "Over 1 GB".
        public var label: String
        public var id: String { label }
    }
    public var filters: [Filter] = []
    /// The query with the filter words taken out.
    public var rest: String = ""
    public var isEmpty: Bool { filters.isEmpty }
    /// Kinds of file are the only thing asked for besides the words to look for ("movie notes", not "photos from november").
    var onlyKinds: Bool { !filters.isEmpty && filters.allSatisfy { if case .kind = $0.kind { return true } else { return false } } }

    static let kinds: [(names: [String], label: String, exts: Set<String>)] = [
        (["installer", "installers", "pkg", "pkgs", "mpkg", "dmg", "dmgs", "setup files"], "Installers", ["pkg", "mpkg", "dmg"]),
        (["zip files", "zip file", "zips", "archive", "archives", "rar", "7z", "tar", "compressed files"], "Archives", ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz"]),
        (["screenshot", "screenshots", "screen shot", "screen shots"], "Screenshots", ["png", "jpg", "jpeg", "heic"]),
        (["image", "images", "photo", "photos", "picture", "pictures", "pic", "pics", "jpg", "jpeg", "png", "heic", "gif"], "Images",
         ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tif", "tiff", "bmp", "raw", "cr2", "nef", "dng"]),
        (["video", "videos", "movie", "movies", "mp4", "mov", "screen recordings"], "Videos", ["mp4", "mov", "m4v", "avi", "mkv", "webm"]),
        (["audio", "song", "songs", "music", "mp3", "voice memo", "voice memos", "podcast"], "Audio", ["mp3", "m4a", "wav", "aac", "flac", "aiff", "aif", "ogg"]),
        (["pdf", "pdfs"], "PDFs", ["pdf"]),
        (["spreadsheet", "spreadsheets", "excel", "excel files", "csv", "csvs", "xlsx"], "Spreadsheets", ["xls", "xlsx", "numbers", "csv", "tsv", "ods"]),
        (["presentation", "presentations", "slide decks", "ppt", "pptx", "keynote files"], "Presentations", ["ppt", "pptx", "key", "odp"]),
        (["word doc", "word docs", "word file", "word files", "docx"], "Word files", ["doc", "docx", "pages", "rtf", "odt"]),
        (["text file", "text files", "txt", "markdown", "md files"], "Text files", ["txt", "md", "markdown", "rtf"]),
        (["source code", "code files", "python files", "swift files", "javascript files", "scripts"], "Code",
         ["swift", "py", "js", "ts", "tsx", "jsx", "java", "kt", "c", "h", "cpp", "m", "go", "rs", "rb", "php", "sh", "sql", "html", "css"]),
        (["font", "fonts"], "Fonts", ["ttf", "otf", "woff", "woff2"]),
        (["ebook", "ebooks", "epub"], "Ebooks", ["epub", "mobi", "azw3"]),
    ]
    /// Words for a kind of file that are just as often about something else: "movie ticket", "excel certificate", "font licence".
    /// Right in front of another word they describe it, so they are looked for like any word. Alone, at the end ("goa trip
    /// video") or before "files", "from" or "of" they still mean the kind.
    static let everyday: Set<String> = [
        "installer", "archive", "archives", "image", "photo", "picture", "pic", "video", "movie", "movies", "audio", "song", "songs", "music", "podcast",
        "voice memo", "spreadsheet", "excel", "presentation", "font", "ebook", "markdown",
    ]
    /// Everyday words that mean the kind only when nothing else is asked for: "scripts for the play" is not about code.
    static let onlyAlone: Set<String> = ["scripts", "archive", "archives"]
    /// What can follow a kind without being the thing it describes.
    static let afterKind = "(?=\\s*$|[?.,!](?:\\s|$)|\\s+(?:files?|sheets?|documents?|from|in|of|on|by|with|about|for|to|at|since|during|before|after|via|called|named|and|or|not|without|except|"
        + "larger|bigger|smaller|over|under|above|below|more|less|older|modified|created|downloaded|sent|received|i|that|which|"
        + "today|yesterday|this|last|past|previous|recent|[0-9]+|[?.,!-])(?:\\s|$|[?.,!]))"

    static let datesAndPlaces = "today|yesterday|week|month|year|january|february|march|april|may|june|july|august|september|october|november|december|"
        + "(?:19|20)[0-9][0-9]|downloads|desktop|documents"

    static let fillers: Set<String> = ["file", "files", "all", "my", "the", "show", "find", "me", "of", "any", "some", "every"]

    /// "I want to search for the rent agreement" asks for "rent agreement": the asking is not something to look for.
    /// Only at the start, and only when something is left.
    public static func plain(_ query: String) -> String {
        let polite = "(?:(?:please|can you|could you|i want(?: you)? to|i need(?: you)? to|i wanna|i would like to|i['’]d like to|help me|let me)\\s+)*"
        let asking = "(?:(?:search|look|looking|searching)\\s+for|(?:find|show|get|give|bring)\\s+(?:me|my|all|the)|find|i(?:['’]m| am)\\s+(?:looking|searching)\\s+for|where\\s+(?:is|are)|where['’]s|i\\s+(?:want|need))"
        let small = "(?:\\s+(?:me|my|the|a|an|all|some))*\\s+"
        let q = query.trimmingCharacters(in: .whitespaces)
        guard let r = q.range(of: "^" + polite + asking + small, options: [.regularExpression, .caseInsensitive]) else { return query }
        let rest = String(q[r.upperBound...])
        return rest.contains(where: { $0.isLetter || $0.isNumber }) ? rest : query
    }

    public static func parse(_ query: String, now: Date = Date()) -> QueryFilters {
        var query = plain(query)
        // Words that could mean something else in a longer search ("zip code", "doc brown") are plain enough on their own.
        let alone = ["zip": "zips", "doc": "word docs", "docs": "word docs", "slides": "presentations", "sheets": "spreadsheets"]
        if let whole = alone[query.trimmingCharacters(in: .whitespaces).lowercased()] { query = whole }
        var out = QueryFilters()
        var text = " " + query.lowercased().replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression) + " "
        func take(_ pattern: String, _ make: ([String]) -> Filter?) {
            guard let re = try? NSRegularExpression(pattern: pattern) else { return }
            while let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let r = Range(m.range, in: text) {
                let groups = (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: text).map { String(text[$0]) } ?? "" }
                if let f = make(groups) { out.filters.append(f) }
                text.replaceSubrange(r, with: " ")
            }
        }
        let cal = Calendar.current
        let day: Double = 86_400
        let t = now.timeIntervalSince1970
        let startOfToday = cal.startOfDay(for: now).timeIntervalSince1970
        func ext(_ e: String) -> Set<String> { [e.replacingOccurrences(of: ".", with: "")] }

        // Names: "called budget", "named final_v2".
        take("\\b(?:called|named)\\s+\"?([^\\s\"]+)\"?") { g in Filter(kind: .named(g[1]), words: g[0].trimmed, label: "Named \u{201C}\(g[1])\u{201D}") }
        // Exclusions: "not pdfs", "except images", "no screenshots".
        for k in kinds {
            let alts = k.names.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
            take("\\b(?:not|except|without|no|excluding)\\s+(?:the\\s+)?(\(alts))\\b") { g in
                Filter(kind: .notKind(name: k.label, exts: k.exts), words: g[0].trimmed, label: "Not \(k.label.lowercased())")
            }
        }
        // Kinds, by word or by extension (".docx", "docx files").
        for k in kinds {
            let kind: ([String]) -> Filter? = { g in Filter(kind: .kind(name: k.label, exts: k.exts), words: g[0].trimmed, label: k.label) }
            func alts(_ names: [String]) -> String { names.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|") }
            let sure = k.names.filter { !everyday.contains($0) && !onlyAlone.contains($0) }
            if !sure.isEmpty { take("(?<![\\w.])(\(alts(sure)))(?![\\w])", kind) }
            let usual = k.names.filter { everyday.contains($0) && !onlyAlone.contains($0) }
            if !usual.isEmpty { take("(?<![\\w.])(\(alts(usual)))(?![\\w])" + afterKind, kind) }
            let bare = k.names.filter(onlyAlone.contains)
            if !bare.isEmpty { take("(?<![\\w.])(\(alts(bare)))(?=\\s+files?\\b|\\s*$|\\s+(?:from|in|since) (?:(?:the|this|last|past|my) )*(?:\(datesAndPlaces)))", kind) }
        }
        take("(?<![\\w])\\.([a-z0-9]{2,5})\\b") { g in Filter(kind: .kind(name: "." + g[1], exts: ext(g[1])), words: g[0].trimmed, label: "." + g[1]) }
        // Dates.
        take("\\b(today)\\b") { g in Filter(kind: .modified(after: startOfToday, before: nil), words: g[0].trimmed, label: "Today") }
        take("\\b(yesterday)\\b") { g in Filter(kind: .modified(after: startOfToday - day, before: startOfToday), words: g[0].trimmed, label: "Yesterday") }
        let spans: [String: Double] = ["day": day, "week": 7 * day, "month": 30 * day, "year": 365 * day]
        let counts: [String: Double] = ["couple of": 2, "few": 3, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6]
        take("\\b(?:from |in |of |during |within )?(?:the )?(?:last|past) (\\d+|couple of|few|two|three|four|five|six) (day|week|month|year)s?\\b") { g in
            let n = counts[g[1]] ?? Double(g[1]) ?? 1
            return Filter(kind: .modified(after: t - n * (spans[g[2]] ?? day), before: nil), words: g[0].trimmed, label: "Past \(Int(n)) \(g[2])\(n == 1 ? "" : "s")")
        }
        // "this month", "the last month" and "the past month" run up to now. "last month" is the month before this one.
        take("\\b(?:from |in |of |during |within )?(the )?(this|last|past|previous) (week|month|year)\\b") { g in
            let toNow = g[2] == "this" || g[2] == "past" || (g[2] == "last" && !g[1].isEmpty)
            if toNow {
                return Filter(kind: .modified(after: t - (spans[g[3]] ?? day), before: nil), words: g[0].trimmed,
                              label: g[2] == "this" ? "This \(g[3])" : "Past \(g[3])")
            }
            let unit: Calendar.Component = g[3] == "week" ? .weekOfYear : (g[3] == "month" ? .month : .year)
            guard let start = cal.dateInterval(of: unit, for: now)?.start, let before = cal.date(byAdding: unit, value: -1, to: start) else { return nil }
            return Filter(kind: .modified(after: before.timeIntervalSince1970, before: start.timeIntervalSince1970), words: g[0].trimmed, label: "Last \(g[3])")
        }
        // "from november", "in march 2024". Without a year, the latest one that has begun.
        let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
        take("\\b(?:from|in|during) (\(months.joined(separator: "|")))(?: ((?:19|20)\\d\\d))?\\b") { g in
            guard let m = months.firstIndex(of: g[1]) else { return nil }
            let thisYear = cal.component(.year, from: now), thisMonth = cal.component(.month, from: now)
            let year = Int(g[2]) ?? (m + 1 > thisMonth ? thisYear - 1 : thisYear)
            guard let a = cal.date(from: DateComponents(year: year, month: m + 1, day: 1)), let b = cal.date(byAdding: .month, value: 1, to: a) else { return nil }
            return Filter(kind: .modified(after: a.timeIntervalSince1970, before: b.timeIntervalSince1970), words: g[0].trimmed, label: "\(g[1].capitalized) \(year)")
        }
        take("\\b(?:from|in|since|during)\\s+((?:19|20)\\d\\d)\\b") { g in
            guard let y = Int(g[1]), let a = cal.date(from: DateComponents(year: y, month: 1, day: 1)),
                  let b = cal.date(from: DateComponents(year: y + (g[0].contains("since") ? 100 : 1), month: 1, day: 1)) else { return nil }
            return Filter(kind: .modified(after: a.timeIntervalSince1970, before: b.timeIntervalSince1970), words: g[0].trimmed,
                          label: g[0].contains("since") ? "Since \(y)" : "In \(y)")
        }
        take("\\b(?:older than|over) (\\d+) (day|week|month|year)s?(?: old)?\\b") { g in
            let n = Double(g[1]) ?? 1, unit: Double = ["day": day, "week": 7 * day, "month": 30 * day, "year": 365 * day][g[2]] ?? day
            return Filter(kind: .modified(after: nil, before: t - n * unit), words: g[0].trimmed, label: "Older than \(g[1]) \(g[2])\(n == 1 ? "" : "s")")
        }
        // "recent files", "old downloads": only next to a word for files, so "old resume" stays a content search.
        let fileNoun = "(?=\\s+(?:files?|downloads|stuff|photos|images|pdfs|videos|screenshots|installers|documents)\\b)"
        take("\\b(recent|latest)\\b" + fileNoun) { g in Filter(kind: .modified(after: t - 30 * day, before: nil), words: g[0].trimmed, label: "Last 30 days") }
        take("\\b(old)\\b" + fileNoun) { g in Filter(kind: .modified(after: nil, before: t - 365 * day), words: g[0].trimmed, label: "Over a year old") }
        // Size.
        func bytes(_ n: String, _ u: String) -> Int64 {
            let v = Double(n) ?? 0
            return Int64(v * ["kb": 1e3, "mb": 1e6, "gb": 1e9][u, default: 1e6])
        }
        take("\\b(?:larger|bigger|more|over|above) than (\\d+(?:\\.\\d+)?) ?(kb|mb|gb)\\b") { g in
            Filter(kind: .size(min: bytes(g[1], g[2]), max: nil), words: g[0].trimmed, label: "Over \(g[1]) \(g[2].uppercased())")
        }
        take("\\b(?:smaller|less|under|below) than (\\d+(?:\\.\\d+)?) ?(kb|mb|gb)\\b") { g in
            Filter(kind: .size(min: nil, max: bytes(g[1], g[2])), words: g[0].trimmed, label: "Under \(g[1]) \(g[2].uppercased())")
        }
        take("\\b(big|large|huge|largest|biggest|heavy)\\b" + fileNoun) { g in Filter(kind: .size(min: 100_000_000, max: nil), words: g[0].trimmed, label: "Over 100 MB") }
        // Where a download came from: "from gmail", "downloaded from slack", "via whatsapp", "from irctc.co.in".
        let alts = SourceTag.searchNames.keys.sorted { $0.count > $1.count }.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        take("\\b(?:downloaded |sent |received )?(?:from|via|on) (?:my |the )?(\(alts))\\b(?: files?| downloads?)?") { g in
            let n = SourceTag.searchNames[g[1]] ?? g[1].capitalized
            return Filter(kind: .source(n), words: g[0].trimmed, label: "From \(n)")
        }
        take("\\b(?:downloaded )?(?:from|via) ([a-z0-9-]+(?:\\.[a-z0-9-]+)+)\\b") { g in
            Filter(kind: .source(g[1]), words: g[0].trimmed, label: "From \(g[1])")
        }
        // Folders.
        take("\\b(?:in|on|from) (?:my |the )?(downloads|desktop|documents|pictures|movies|music)(?: folder)?\\b") { g in
            Filter(kind: .folder(g[1].capitalized), words: g[0].trimmed, label: "In \(g[1].capitalized)")
        }
        let joining: Set<String> = ["from", "in", "with", "and", "about", "on"]
        var rest: [String] = []
        for w in text.split(separator: " ").map(String.init) where !fillers.contains(w) && !joining.contains(w) {
            // A "?" or a dash left over is nothing to look for.
            if w.contains(where: { $0.isLetter || $0.isNumber }) { rest.append(w) }
        }
        // "about" etc. only matter between words; keep the original wording for meaning search.
        out.rest = out.filters.isEmpty ? query : rest.joined(separator: " ")
        return out
    }
}

private extension String { var trimmed: String { trimmingCharacters(in: .whitespaces) } }

extension Store {
    /// Ids of files (read or not) that pass every filter, as one query on the files table.
    public func fileIDs(passing f: QueryFilters) -> Set<Int64> {
        var sql = "SELECT id FROM files WHERE missing=0"
        var params: [DBValue] = []
        var kindSets: [Set<String>] = []
        for x in f.filters {
            switch x.kind {
            case .kind(_, let exts): kindSets.append(exts)
            case .notKind(_, let exts):
                sql += " AND lower(ifnull(ext,'')) NOT IN (\(exts.map { _ in "?" }.joined(separator: ",")))"; params += exts.map { .text($0) }
            case .modified(let a, let b):
                // A file counts by when it was changed or when it arrived here: last week's download can hold a page written in 2023.
                switch (a, b) {
                case let (a?, b?):
                    sql += " AND ((mtime >= ? AND mtime < ?) OR (ifnull(ctime,0) >= ? AND ifnull(ctime,0) < ?))"
                    params += [.double(a), .double(b), .double(a), .double(b)]
                case let (a?, nil): sql += " AND max(mtime, ifnull(ctime,0)) >= ?"; params.append(.double(a))
                case let (nil, b?): sql += " AND max(mtime, ifnull(ctime,0)) < ?"; params.append(.double(b))
                case (nil, nil): break
                }
            case .size(let lo, let hi):
                if let lo { sql += " AND size >= ?"; params.append(.int(lo)) }
                if let hi { sql += " AND size <= ?"; params.append(.int(hi)) }
            case .folder(let name):
                sql += " AND path LIKE ?"; params.append(.text("%/\(name)/%"))
            case .named(let n):
                sql += " AND lower(name) LIKE ?"; params.append(.text("%\(n.lowercased())%"))
            case .source(let n):
                sql += " AND lower(ifnull(source,'')) LIKE ?"; params.append(.text("%\(n.lowercased())%"))
            }
        }
        // Several kinds ("pdfs and images") mean either one.
        let union = kindSets.reduce(Set<String>()) { $0.union($1) }
        if !union.isEmpty {
            sql += " AND lower(ifnull(ext,'')) IN (\(union.map { _ in "?" }.joined(separator: ",")))"; params += union.map { .text($0) }
        }
        if f.filters.contains(where: { $0.label == "Screenshots" }) { sql += " AND lower(name) LIKE '%screen%'" }
        return Set(((try? db.query(sql, params)) ?? []).compactMap { $0["id"].int })
    }
}
