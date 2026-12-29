import Foundation

/// Small true things about a folder, to read while Sheaf is still working. They need only names, sizes and dates, so they are
/// there from the first scan. A fact that says nothing about this folder is left out.
public enum LibraryFacts {
    public static func make(_ all: [FileRecord], now: Date = Date(), calendar: Calendar = .current) -> [String] {
        let files = all.filter { !$0.missing }
        guard files.count >= 3 else { return [] }
        var out: [String] = []
        let total = files.count
        func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
        func say(_ d: Double, _ format: String) -> String {
            let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = Locale(identifier: "en_GB"); f.dateFormat = format
            return f.string(from: Date(timeIntervalSince1970: d))
        }
        func stem(_ f: FileRecord) -> String { (f.name as NSString).deletingPathExtension }
        func matches(_ pattern: String) -> [FileRecord] {
            files.filter { stem($0).range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        }

        // Dates before 2000 are a camera or a program that did not know the time.
        let dated = files.filter { $0.mtime > 946_684_800 && $0.mtime <= now.timeIntervalSince1970 }
        if let old = dated.min(by: { ($0.mtime, $0.id) < ($1.mtime, $1.id) }), now.timeIntervalSince1970 - old.mtime > 180 * 86_400 {
            out.append("Your oldest file here is from \(say(old.mtime, "MMMM yyyy")): “\(old.name)”.")
        }
        let space = files.reduce(Int64(0)) { $0 + $1.size }
        if let big = files.max(by: { ($0.size, $1.id) < ($1.size, $0.id) }), space > 0, big.size > 20_000_000 {
            let share = Int((Double(big.size) / Double(space) * 100).rounded())
            out.append("The biggest file is “\(big.name)”, \(bytes(big.size))." + (share >= 10 && share < 100 ? " That is \(share)% of everything here." : ""))
        }
        let shots = matches("^(screenshot|screen shot|screen recording|cleanshot)")
        if shots.count >= 5 {
            out.append("\(shots.count) of your \(total) files are screenshots.")
        }
        let copies = matches("(\\(\\d{1,2}\\)| copy( \\d+)?)$")
        if copies.count >= 2 { out.append("\(copies.count) file names end in “(1)”, “(2)” or “copy”.") }
        let final = matches("(^|[^a-z])final([^a-z]|$)")
        if final.count >= 2 { out.append("\(final.count) files here are called “final”.") }
        let digits = files.filter { f in let s = stem(f); return s.count >= 4 && s.allSatisfy { $0.isNumber || "-_ ".contains($0) } && s.contains(where: \.isNumber) }
        if digits.count >= 3 { out.append("\(digits.count) files have only numbers for a name.") }
        // The day most of them came. When nearly all share one day the folder was copied, and the day means nothing.
        let days = Dictionary(grouping: files.filter { $0.ctime > 946_684_800 && $0.ctime <= now.timeIntervalSince1970 }) { calendar.startOfDay(for: Date(timeIntervalSince1970: $0.ctime)) }
        if days.count >= 5, let top = days.max(by: { ($0.value.count, $1.key) < ($1.value.count, $0.key) }), top.value.count >= 5, top.value.count * 2 < total {
            out.append("The busiest day was \(say(top.key.timeIntervalSince1970, "d MMMM yyyy")): \(top.value.count) files came in.")
        }
        if let long = files.max(by: { (stem($0).count, $1.id) < (stem($1).count, $0.id) }), stem(long).count >= 70 {
            out.append("The longest file name here has \(stem(long).count) characters.")
        }
        let kinds = Dictionary(grouping: files.filter { !$0.ext.isEmpty }) { $0.ext.lowercased() }
        if let top = kinds.max(by: { ($0.value.count, $1.key) < ($1.value.count, $0.key) }), top.value.count * 4 >= total, top.value.count < total, kinds.count >= 3 {
            out.append("\(top.value.count) of \(total) files are \(top.key.uppercased())s. There are \(kinds.count) kinds of file in all.")
        }
        return out
    }
}
