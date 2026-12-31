import Foundation
#if canImport(ImageIO)
import ImageIO
import CoreGraphics
#endif

/// Files of one collection that are the same thing saved more than once. Read-only: what happens to them is up to the person.
public struct CopySet: Identifiable, Equatable {
    /// Best to keep first.
    public var files: [FileRecord]
    /// Those that are the same as another one here, byte for byte. Only these are ever offered with a tick.
    public var spare: Set<Int64>
    public var id: Int64 { files.first?.id ?? 0 }
    /// Every file here has the same bytes.
    public var exact: Bool { spare.count == files.count - 1 }
    public init(files: [FileRecord], spare: Set<Int64>) { self.files = files; self.spare = spare }
    public static func == (a: CopySet, b: CopySet) -> Bool { a.files.map(\.id) == b.files.map(\.id) && a.spare == b.spare }
}

public enum Copies {
    /// Words that tell two texts apart, and the numbers in them. A payslip and the next month's have nearly the same words, so the
    /// numbers have to agree too.
    struct Page {
        let words: Set<Int>, numbers: Set<String>, count: Int
        init(_ text: String) {
            let all = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            count = all.count
            numbers = Set(all.filter { $0.contains(where: \.isNumber) })
            words = all.count < 3 ? [] : Set((0..<(all.count - 2)).map { var h = Hasher(); h.combine(all[$0]); h.combine(all[$0 + 1]); h.combine(all[$0 + 2]); return h.finalize() })
        }
        static func share<T: Hashable>(_ a: Set<T>, _ b: Set<T>) -> Double {
            if a.isEmpty && b.isEmpty { return 1 }
            let both = a.intersection(b).count
            return Double(both) / Double(a.count + b.count - both)
        }
        func isLike(_ o: Page) -> Bool {
            guard count >= 40, o.count >= 40, Double(min(count, o.count)) / Double(max(count, o.count)) >= 0.8 else { return false }
            return Page.share(numbers, o.numbers) >= 0.95 && Page.share(words, o.words) >= 0.85
        }
    }

    static let pictures: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "webp", "gif", "tiff", "bmp"]

    /// The copies among `files`. `text` is what was read in each, `look` a small print of a picture; tests hand in their own.
    static func find(_ files: [FileRecord], hashes: [Int64: String], text: (FileRecord) -> String, look: (FileRecord) -> Look?) -> [CopySet] {
        let live = files.filter { !$0.missing && $0.size > 0 }
        // The very same bytes.
        var same: [String: [FileRecord]] = [:], alone: [FileRecord] = []
        for f in live { if let h = hashes[f.id] { same[h, default: []].append(f) } else { alone.append(f) } }
        var piles = same.values.map { $0.sorted(by: QuickWins.keepOrder) } + alone.map { [$0] }
        piles.sort { $0[0].id < $1[0].id }
        // Nearly the same. Only one of each pile is looked at, and not in a collection so big that it would take long.
        if piles.count <= 400 {
            let one = piles.map { $0[0] }
            let isPicture = one.map { pictures.contains($0.ext.lowercased()) }
            let pages = one.map { Page(text($0).components(separatedBy: "\n").filter { !$0.hasPrefix("Shows:") }.joined(separator: "\n")) }
            let looks = one.indices.map { isPicture[$0] ? look(one[$0]) : nil }
            var root = Array(one.indices)
            func top(_ i: Int) -> Int { var i = i; while root[i] != i { i = root[i] }; return i }
            for i in one.indices {
                for j in one.indices where j > i && isPicture[i] == isPicture[j] {
                    let like: Bool
                    if isPicture[i] {
                        guard let a = looks[i], let b = looks[j], a.isLike(b) else { continue }
                        // Two screens of one app look alike. What is written on them has to be the same as well.
                        like = pages[i].count < 6 && pages[j].count < 6
                            || Page.share(pages[i].numbers, pages[j].numbers) >= 0.8 && Page.share(pages[i].words, pages[j].words) >= 0.8
                    } else { like = pages[i].isLike(pages[j]) }
                    if like { root[top(j)] = top(i) }
                }
            }
            var joined: [Int: [[FileRecord]]] = [:]
            for i in piles.indices { joined[top(i), default: []].append(piles[i]) }
            return joined.values.compactMap { made($0) }.sorted(by: order)
        }
        return piles.compactMap { made([$0]) }.sorted(by: order)
    }

    private static func made(_ piles: [[FileRecord]]) -> CopySet? {
        guard piles.reduce(0, { $0 + $1.count }) > 1 else { return nil }
        // Of versions that differ, the newest one is most likely wanted.
        let best = piles.sorted { $0[0].mtime != $1[0].mtime ? $0[0].mtime > $1[0].mtime : QuickWins.keepOrder($0[0], $1[0]) }
        return CopySet(files: best.flatMap { $0 }, spare: Set(piles.flatMap { $0.dropFirst().map(\.id) }))
    }
    private static func order(_ a: CopySet, _ b: CopySet) -> Bool {
        (a.exact ? 0 : 1, -a.files.reduce(0) { $0 + $1.size }, a.id) < (b.exact ? 0 : 1, -b.files.reduce(0) { $0 + $1.size }, b.id)
    }

    /// A picture made so small that only light and dark places are left: 8 by 8 yes-or-no answers to "is it brighter than its neighbour".
    public struct Look: Sendable, Equatable {
        let bits: UInt64, shape: Double
        func isLike(_ o: Look) -> Bool {
            // An all but empty picture looks like every other one.
            guard (6...58).contains(bits.nonzeroBitCount), (6...58).contains(o.bits.nonzeroBitCount) else { return false }
            return abs(shape - o.shape) / max(shape, o.shape) < 0.02 && (bits ^ o.bits).nonzeroBitCount <= 4
        }
        init(bits: UInt64, shape: Double) { self.bits = bits; self.shape = shape }

        init?(path: String) {
            #if canImport(ImageIO)
            guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
                  let small = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 96,
                                                                          kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary),
                  let ctx = CGContext(data: nil, width: 9, height: 8, bitsPerComponent: 8, bytesPerRow: 9, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return nil }
            ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 9, height: 8))
            ctx.interpolationQuality = .medium
            ctx.draw(small, in: CGRect(x: 0, y: 0, width: 9, height: 8))
            guard let px = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
            var b: UInt64 = 0
            for y in 0..<8 { for x in 0..<8 { b = b << 1 | (Int(px[y * 9 + x]) > Int(px[y * 9 + x + 1]) + 2 ? 1 : 0) } }
            bits = b; shape = Double(small.width) / Double(max(1, small.height))
            #else
            return nil
            #endif
        }
    }
}

extension Store {
    /// The copies in a collection. Exact ones come from what was noted when the files were read, so nothing is read again for those.
    public func copies(among files: [FileRecord]) -> [CopySet] {
        let kept = copiesKept()
        return Copies.find(files, hashes: contentHashes(fileIDs: files.map(\.id)), text: { (try? self.excerpt(fileID: $0.id, maxChars: 8000)) ?? "" }, look: { Copies.Look(path: $0.path) })
            .filter { !kept.contains(Store.copyKey($0)) }
    }
    /// Sets the person wants to keep as they are. A set that has another file in it by now is asked about again.
    private static func copyKey(_ s: CopySet) -> String { s.files.map(\.id).sorted().map(String.init).joined(separator: ",") }
    private func copiesKept() -> Set<String> { Set((setting("copiesKept") ?? "").split(separator: " ").map(String.init)) }
    public func keepCopies(_ sets: [CopySet]) {
        let all = copiesKept().union(sets.map(Store.copyKey))
        setSetting("copiesKept", all.sorted().suffix(500).joined(separator: " "))
    }
}
