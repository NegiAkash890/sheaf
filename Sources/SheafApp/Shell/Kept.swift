import SwiftUI
import SheafCore

/// Something worked out from the lists, and kept until they change. Screens ask for the same things again on every redraw.
final class Kept<Key: Equatable, Value> {
    private var key: Key?
    private var value: Value?
    func get(_ k: Key, _ make: () -> Value) -> Value {
        if let value, key == k { return value }
        let v = make()
        key = k; value = v
        return v
    }
    /// Worked out elsewhere, ahead of being asked for.
    func put(_ k: Key, _ v: Value) { key = k; value = v }
}

/// What is typed in a search field. It changes with every letter, so it lives apart from AppState: only the fields and the
/// lists under them watch it, and the screens are not redrawn for each letter.
@MainActor
final class Typing: ObservableObject {
    @Published var query = ""
}

/// What the Overview and the bars say about the files on screen, from one pass over them.
struct Glance: Sendable {
    struct Slice: Identifiable, Sendable { let kind: FileKind; let count: Int; let bytes: Int64; var id: String { kind.rawValue } }
    var present: [FileRecord] = [], read: [FileRecord] = []
    var pending = 0, failed = 0
    var slices: [Slice] = []
    var newest: [FileRecord] = [], thisWeek = 0
    /// Files changed in each of the last twelve months, the oldest first.
    var months: [(start: Date, count: Int)] = []
    var older = 0
    /// Whether the files span more than one month, so a chart of them says something.
    var spans = false

    init() {}
    init(_ files: [FileRecord], now: Date = Date()) {
        present = files.filter { !$0.missing }
        read = present.filter { $0.status == .indexed }
        let cal = Calendar.current, month = cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? now
        let starts = (0..<12).compactMap { cal.date(byAdding: .month, value: $0 - 11, to: month) }
        let edges = starts.map(\.timeIntervalSince1970), end = cal.date(byAdding: .month, value: 1, to: month)?.timeIntervalSince1970 ?? .infinity
        let week = now.timeIntervalSince1970 - 7 * 86_400
        var counts = [Int](repeating: 0, count: starts.count)
        var of: [FileKind: (Int, Int64)] = [:], top: [(Double, FileRecord)] = []
        var marks = Set<DateComponents>()
        for f in present {
            if !spans {
                marks.insert(cal.dateComponents([.year, .month], from: Date(timeIntervalSince1970: f.mtime)))
                spans = marks.count > 1
            }
            if f.status == .pending { pending += 1 } else if f.status == .failed { failed += 1 }
            let k = FileKind.of(f), was = of[k] ?? (0, 0)
            of[k] = (was.0 + 1, was.1 + f.size)
            let seen = max(f.ctime, f.mtime)
            if seen >= week { thisWeek += 1 }
            if top.count < 5 || seen > top[top.count - 1].0 {
                top.insert((seen, f), at: top.firstIndex { seen > $0.0 } ?? top.count)
                if top.count > 5 { top.removeLast() }
            }
            if let i = edges.lastIndex(where: { f.mtime >= $0 }) { if f.mtime < end { counts[i] += 1 } } else { older += 1 }
        }
        newest = top.map(\.1)
        slices = FileKind.allCases.compactMap { k in of[k].map { Slice(kind: k, count: $0.0, bytes: $0.1) } }.sorted { $0.count > $1.count }
        months = zip(starts, counts).map { (start: $0, count: $1) }
    }
}
