import Foundation

/// How far down each list was, by name, so coming back to a screen shows what was there when it was left.
public struct ScrollMemory {
    private var places: [String: CGPoint] = [:]
    public init() {}

    public func place(_ key: String) -> CGPoint? { places[key] }
    public mutating func left(_ key: String, at p: CGPoint) { places[key] = p }

    /// The list starts at the top next time: it was opened anew, not gone back to.
    public mutating func forget(_ key: String) { places[key] = nil }

    /// Collections get new numbers when they are sorted again. Their pages keep their place.
    public mutating func rename(_ old: String, to new: String) {
        guard old != new, let p = places.removeValue(forKey: old) else { return }
        places[new] = p
    }

    /// Where a list of this size can be scrolled to now. A long list measures itself bit by bit, so what is wanted may lie past the
    /// end at first: `reached` says whether it is there yet.
    public static func target(_ wanted: CGPoint, content: CGSize, window: CGSize, top: CGFloat = 0, bottom: CGFloat = 0) -> (point: CGPoint, reached: Bool) {
        let mostX = max(0, content.width - window.width), mostY = max(-top, content.height + bottom - window.height)
        let p = CGPoint(x: min(max(0, wanted.x), mostX), y: min(max(-top, wanted.y), mostY))
        return (p, abs(p.x - wanted.x) < 1 && abs(p.y - wanted.y) < 1)
    }

    /// Whether a list moved only because it became shorter, as when it is being taken off the screen. Nobody scrolled it there.
    public static func onlyShrank(from old: CGPoint, content: CGSize, window: CGSize, bottom: CGFloat = 0) -> Bool {
        (old.y > 0 && old.y + window.height > content.height + bottom + 1) || (old.x > 0 && old.x + window.width > content.width + 1)
    }
}
