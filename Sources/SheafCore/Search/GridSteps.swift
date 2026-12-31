import Foundation

/// Where an arrow key goes in a list of files that is laid out in rows and columns, as the chapters of an open book are.
public enum GridSteps {
    public enum Key: Sendable { case left, right, up, down }

    /// The file after `id` in the direction of `key`. `grids` are the parts of the page from top to bottom, each filled row by row with
    /// `columns` files across. Nil at the ends, and for a file that is not on the page.
    public static func next(from id: Int64, _ key: Key, in grids: [[Int64]], columns: Int) -> Int64? {
        let grids = grids.filter { !$0.isEmpty }, wide = max(1, columns)
        guard let g = grids.firstIndex(where: { $0.contains(id) }), let i = grids[g].firstIndex(of: id) else { return nil }
        let here = grids[g], column = i % wide
        switch key {
        case .right: return i + 1 < here.count ? here[i + 1] : g + 1 < grids.count ? grids[g + 1][0] : nil
        case .left: return i > 0 ? here[i - 1] : g > 0 ? grids[g - 1].last : nil
        case .down:
            if i + wide < here.count { return here[i + wide] }
            // The last row may be shorter than the one above it.
            if i / wide < (here.count - 1) / wide { return here.last }
            return g + 1 < grids.count ? grids[g + 1][min(column, grids[g + 1].count - 1)] : nil
        case .up:
            if i >= wide { return here[i - wide] }
            guard g > 0 else { return nil }
            let above = grids[g - 1], row = (above.count - 1) / wide * wide
            return above[min(row + column, above.count - 1)]
        }
    }
}
