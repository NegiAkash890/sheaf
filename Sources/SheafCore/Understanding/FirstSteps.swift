import Foundation

/// The small things a new person does first, in order. Each one is ticked by doing it, not by opening a screen,
/// and each gives something back before the next is asked for. Moving files comes last.
public enum FirstStep: String, CaseIterable, Sendable {
    case folder, find, collection, fix, organise
}

public struct FirstSteps: Equatable, Sendable {
    public var done: Set<FirstStep>
    /// A library that already had collections before these steps existed. Nothing is held back from it.
    public var established: Bool

    public init(done: Set<FirstStep> = [], established: Bool = false) { self.done = done; self.established = established }

    /// The one step to show now, or nil when there are none left.
    public var next: FirstStep? { FirstStep.allCases.first { !done.contains($0) } }
    public var count: Int { done.count }

    /// Organise is offered once a collection has been looked at: before that there is nothing to judge a move by.
    public var offersOrganise: Bool { established || done.contains(.collection) || done.contains(.organise) }
    /// Whole folders and clearer file names are offered after one collection has been organised.
    public var offersWholeFolder: Bool { established || done.contains(.organise) }

    /// Good collections to organise first: named, small enough to check at a glance, and scattered over more than one folder.
    public static func easyToOrganise(_ clusters: [Cluster], paths: [Int64: String], limit: Int = 3) -> [Cluster] {
        func folders(_ c: Cluster) -> Int { Set(c.memberIDs.compactMap { paths[$0].map { ($0 as NSString).deletingLastPathComponent } }).count }
        func far(_ c: Cluster) -> Int { abs(c.memberIDs.count - 6) }
        return clusters.filter { !$0.label.isEmpty && (3...20).contains($0.memberIDs.count) }
            .map { (c: $0, spread: folders($0) > 1) }
            .sorted { ($0.spread ? 0 : 1, far($0.c), $0.c.id) < ($1.spread ? 0 : 1, far($1.c), $1.c.id) }
            .prefix(limit).map(\.c)
    }
}

extension Store {
    private static let stepsKey = "firstSteps"

    /// How far this library has got. The first time it is asked, a library that already has collections or has moved files
    /// is marked as established, with the steps it has plainly done.
    public func firstSteps() -> FirstSteps {
        if let saved = setting(Self.stepsKey) {
            let words = saved.split(separator: " ").map(String.init)
            return FirstSteps(done: Set(words.compactMap(FirstStep.init)), established: words.contains("established"))
        }
        let groups = (try? clusters()) ?? [], moved = ((try? transactions()) ?? []).contains { $0.moveCount > 0 }
        guard !groups.isEmpty || moved else { save(FirstSteps()); return FirstSteps() }
        var s = FirstSteps(done: [.folder, .collection], established: true)
        let c = corrections()
        if c.recent + c.before > 0 || !madeByHand(groups).isEmpty { s.done.insert(.fix) }
        if ((try? db.query("SELECT count(*) n FROM search_picks"))?.first?["n"].int ?? 0) > 0 { s.done.insert(.find) }
        if moved { s.done.insert(.organise) }
        save(s)
        return s
    }

    /// Ticks a step. Returns false when it was ticked already.
    @discardableResult public func finish(_ step: FirstStep) -> Bool {
        var s = firstSteps()
        guard s.done.insert(step).inserted else { return false }
        save(s)
        return true
    }

    private func save(_ s: FirstSteps) {
        setSetting(Self.stepsKey, (FirstStep.allCases.filter(s.done.contains).map(\.rawValue) + (s.established ? ["established"] : [])).joined(separator: " "))
    }
}
