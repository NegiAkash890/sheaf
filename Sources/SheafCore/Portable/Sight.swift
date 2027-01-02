#if PORTABLE
import CSheaf
import Foundation

/// What a picture shows, in a few plain words ("animal, bird, bald eagle"), by a small model that comes with Sheaf (see pictures.c and
/// windows/pictures/make.py). On a Mac, macOS says it. Nothing is said unless the model is fairly sure.
final class Sight: @unchecked Sendable {
    static let shared: Sight? = WordReader.shared.flatMap { Sight(url: $0.folder.appendingPathComponent("sees.bin")) }

    private let file: Data, things: Int
    /// For each thing the model knows, which word it counts towards; 0 for none.
    private let counts: [UInt8]
    private let close: [String], wide: [String]
    private let lock = NSLock()
    private var ready: OpaquePointer?, users = 0, usedAt = Date.distantPast, watching = false

    init?(url: URL) {
        guard let d = try? Data(contentsOf: url, options: .alwaysMapped), d.count > 28, d.prefix(4) == Data("SHPI".utf8) else { return nil }
        func number(_ at: Int) -> Int { Int(d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt32.self) }) }
        let n = number(12), body = number(16), at = 20 + body + n
        guard n > 0, n < 100_000, body < 1 << 28, d.count >= at + 8 else { return nil }
        let a = number(at), b = number(at + 4)
        guard a < 1 << 20, b < 1 << 20, d.count == at + 8 + a + b else { return nil }
        func lines(_ from: Int, _ size: Int) -> [String] { String(decoding: d[(d.startIndex + from)..<(d.startIndex + from + size)], as: UTF8.self).components(separatedBy: "\n") }
        let close = lines(at + 8, a), wide = lines(at + 8 + a, b), counts = [UInt8](d[(d.startIndex + 20 + body)..<(d.startIndex + at)])
        guard close.count == n, counts.allSatisfy({ Int($0) <= wide.count }) else { return nil }
        self.close = close; self.wide = wide; self.counts = counts; file = d; things = n
    }
    deinit { sheaf_sight_free(ready) }

    /// How sure it is of each thing. Empty when the picture is not the right size or there is no memory.
    func look(_ points: Data) -> [Float] {
        guard points.count == 224 * 224 * 3 else { return [] }
        lock.lock()
        if ready == nil { ready = file.withUnsafeBytes { sheaf_sight_make($0.bindMemory(to: UInt8.self).baseAddress!, file.count) } }
        guard let m = ready else { lock.unlock(); return [] }
        users += 1; usedAt = Date()
        if !watching { watching = true; rest() }
        lock.unlock()
        defer { lock.withLock { users -= 1; usedAt = Date() } }
        var out = [Float](repeating: 0, count: things)
        return points.withUnsafeBytes { sheaf_sight_look(m, $0.bindMemory(to: UInt8.self).baseAddress!, &out) } == 1 ? out : []
    }
    /// What was unpacked goes when nobody has asked for a minute.
    private func rest() {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            if self.users == 0, Date().timeIntervalSince(self.usedAt) > 60 { sheaf_sight_free(self.ready); self.ready = nil; self.watching = false; self.lock.unlock(); return }
            self.lock.unlock(); self.rest()
        }
    }

    /// The wide word, a closer one, and the thing itself when that is clear.
    func words(for points: Data) -> [String] {
        let sure = look(points)
        guard sure.count == counts.count else { return [] }
        var sums = [Float](repeating: 0, count: wide.count)
        for (s, c) in zip(sure, counts) where c > 0 { sums[Int(c) - 1] += s }
        guard let best = sums.indices.max(by: { sums[$0] < sums[$1] }), sums[best] >= 0.5 else { return [] }
        let all = wide[best], plain = all.hasSuffix("~") ? String(all.dropLast()) : all
        var out = plain.components(separatedBy: ", ")
        if all == plain, let one = sure.indices.filter({ Int(counts[$0]) == best + 1 }).max(by: { sure[$0] < sure[$1] }), sure[one] >= 0.6, !out.contains(close[one].lowercased()) { out.append(close[one].lowercased()) }
        return out
    }
}
#endif
