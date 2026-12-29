import Foundation

/// Back and forward, as in a browser: every place you were is kept once, and nothing happens on a press that would lead to where
/// you already are.
public struct StepHistory<Place: Equatable> {
    public private(set) var back: [Place] = []
    public private(set) var forward: [Place] = []
    private let most: Int
    public init(most: Int = 60) { self.most = most }

    /// You went somewhere new. What was ahead is gone, as in a browser.
    public mutating func went(from old: Place, to new: Place) {
        guard old != new else { return }
        if back.last != old { back.append(old) }
        if back.count > most { back.removeFirst(back.count - most) }
        forward.removeAll()
    }

    /// Where Back leads. `fix` takes out of a place what no longer exists, such as a collection that was merged.
    public mutating func goBack(from now: Place, fix: (Place) -> Place = { $0 }) -> Place? {
        while let last = back.popLast() {
            let place = fix(last)
            if place != now { forward.append(now); return place }
        }
        return nil
    }

    public mutating func goForward(from now: Place, fix: (Place) -> Place = { $0 }) -> Place? {
        while let next = forward.popLast() {
            let place = fix(next)
            if place != now { back.append(now); return place }
        }
        return nil
    }

    /// Changes every place kept, for example when collections were made again under new numbers.
    public mutating func update(_ change: (Place) -> Place) {
        back = back.map(change); forward = forward.map(change)
    }
}
