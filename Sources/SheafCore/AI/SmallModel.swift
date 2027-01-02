import Foundation
#if PORTABLE
import CSheaf
#else
import Accelerate
#endif

/// A small language model that comes with Sheaf: all-MiniLM-L6-v2 (Apache 2.0), six layers, 8 bits a number. It reads whole sentences,
/// where the table of words in WordReader only adds up words, and the two together do nearly as well as a model twenty times this size.
/// Written out in plain matrix sums, so there is nothing to install, nothing to load into a graphics card and nothing macOS has to approve.
///
/// The words are used as they lie on the disk. The rest is unpacked when it is first needed (43 MB) and let go of when nobody has asked
/// for a while.
///   "SHLM", version, pieces, positions, layers, width, inner, heads, out (4 bytes each), slots; then: slots × (hash, piece + 1);
///   then every table, in the order of `unpack` below.
public final class SmallModel: @unchecked Sendable {
    let width: Int, heads: Int, layers: Int, inner: Int, positions: Int
    /// How much what it says counts beside the table of words.
    let share: Float
    /// How many numbers come out, in the space of the table of words.
    public let out: Int
    private let data: Data
    private let pieces: Int, slots: Int, slotsAt: Int, scalesAt: Int, wordsAt: Int, restAt: Int
    private let cls: Int, sep: Int, unknown: Int

    /// What has been unpacked, and when it was last used.
    private var ready: Weights?
    private var usedAt = Date.distantPast
    private var watching = false
    private let lock = NSLock()

    struct Dense { let w: [Float], b: [Float], out: Int, in_: Int }
    struct Norm { let w: [Float], b: [Float] }
    struct Layer { let q, k, v, o: Dense, n1: Norm, up, down: Dense, n2: Norm }
    final class Weights: @unchecked Sendable {
        /// The same layers for the graphics part of the chip, once they are asked for. Nil inside when it cannot be used.
        var graphics: SmallModelGraphics?? = nil
        #if PORTABLE
        /// The layers as Intel and AMD processors are quickest with them (see reader.c). Then `layers` stays empty.
        var quick: Quick? = nil
        #endif
        var place: [Float] = [], first = Norm(w: [], b: []), layers: [Layer] = [], mean: [Float] = [], turn: [Float] = []
    }

    public init?(url: URL) {
        guard let d = try? Data(contentsOf: url, options: .alwaysMapped), d.count > 64, d.prefix(4) == Data("SHLM".utf8) else { return nil }
        func number(_ i: Int) -> Int { Int(d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4 + i * 4, as: UInt32.self) }) }
        // Numbers no reader has are those of a damaged file. Multiplied, they would stop Sheaf before the size below is looked at.
        guard number(0) == 1, (1...11).allSatisfy({ number($0) < 1 << 24 }), (3...7).allSatisfy({ number($0) < 1 << 16 }) else { return nil }
        pieces = number(1); positions = number(2); layers = number(3); width = number(4); inner = number(5); heads = number(6); out = number(7); slots = number(8)
        share = d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 52, as: Float.self) }
        cls = number(9); sep = number(10); unknown = number(11)
        slotsAt = 64; scalesAt = slotsAt + slots * 8; wordsAt = scalesAt + pieces * 4; restAt = wordsAt + pieces * width
        guard width > 0, heads > 0, width % heads == 0, slots > 0, slots & (slots - 1) == 0, layers > 0, layers < 100,
              d.count == restAt + SmallModel.restSize(positions: positions, layers: layers, width: width, inner: inner, out: out) else { return nil }
        data = d
    }
    private static func restSize(positions p: Int, layers l: Int, width w: Int, inner i: Int, out o: Int) -> Int {
        p * 4 + p * w + w * 8 + layersSize(layers: l, width: w, inner: i) + w * 4 + o * w * 4
    }
    private static func layersSize(layers l: Int, width w: Int, inner i: Int) -> Int {
        func dense(_ rows: Int, _ columns: Int) -> Int { rows * 4 + rows * columns + rows * 4 }
        return l * (4 * dense(w, w) + dense(i, w) + dense(w, i) + 2 * w * 8)
    }

    #if PORTABLE
    final class Quick: @unchecked Sendable {
        let it: OpaquePointer
        init?(_ from: UnsafeRawPointer, layers: Int, width: Int, inner: Int, heads: Int, way: Int) {
            guard way > 0, let p = sheaf_layers_make(from, Int32(layers), Int32(width), Int32(inner), Int32(heads), Int32(way)) else { return nil }
            it = p
        }
        deinit { sheaf_layers_free(it) }
    }
    /// For the benchmarks. `way`: 0 for the plain sums, 1 for 13 bits, 3 for the best there is. `workers`: how many threads read at once.
    public var way = ProcessInfo.processInfo.environment["SHEAF_READER_WAY"].flatMap(Int.init) ?? 3, workers: Int?

    /// Each text by itself, the longest first, on every core: one text at a time stays within the memory that lies close to a core.
    private func quickly(_ all: [[Int]], _ w: Weights, _ q: Quick) -> [[Float]] {
        let order = all.indices.sorted { all[$0].count > all[$1].count }, longest = order.first.map { all[$0].count } ?? 0, d = width
        var out = [[Float]](repeating: [], count: all.count)
        out.withUnsafeMutableBufferPointer { p in
            let slot = UncheckedBox(p.baseAddress!), turn = UncheckedBox(NSLock()), next = UncheckedBox(Counter())
            let n = min(workers ?? ProcessInfo.processInfo.activeProcessorCount, (all.count + 1) / 2)
            DispatchQueue.concurrentPerform(iterations: max(1, n)) { _ in
                let x = UnsafeMutablePointer<Float>.allocate(capacity: max(1, longest * d)), size = sheaf_layers_room(q.it, Int32(longest)) + 64
                let room = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 64)
                defer { x.deallocate(); room.deallocate() }
                while true {
                    let j = turn.value.withLock { next.value.up() }
                    guard j < order.count else { return }
                    let ids = all[order[j]]
                    begin(ids, x, w)
                    sheaf_layers_run(q.it, x, Int32(ids.count), room)
                    slot.value[order[j]] = together(x, ids.count)
                }
            }
        }
        return out
    }
    #endif
    /// What a text says: what was made of its pieces added up, one long.
    private func together(_ x: UnsafePointer<Float>, _ n: Int) -> [Float] {
        var m = [Float](repeating: 0, count: width)
        m.withUnsafeMutableBufferPointer { m in for r in 0..<n { vDSP_vadd(m.baseAddress!, 1, x + r * width, 1, m.baseAddress!, 1, vDSP_Length(width)) } }
        return VectorMath.normalize(m)
    }

    private func weights() -> Weights {
        lock.lock(); defer { lock.unlock() }
        usedAt = Date()
        if let r = ready { return r }
        let r = unpack()
        ready = r
        if !watching { watching = true; watch() }
        return r
    }
    /// Looks now and then whether it is still needed.
    private func watch() {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self else { return }
            self.rest(after: 60)
            self.lock.lock(); let on = self.ready != nil; self.watching = on; self.lock.unlock()
            if on { self.watch() }
        }
    }
    /// Lets go of what was unpacked when it has not been used for this long.
    public func rest(after seconds: Double = 0) {
        lock.lock(); if Date().timeIntervalSince(usedAt) >= seconds { ready = nil }; lock.unlock()
    }

    private func unpack() -> Weights {
        var at = restAt
        return data.withUnsafeBytes { raw -> Weights in
            let base = raw.baseAddress!
            func floats(_ n: Int) -> [Float] {
                var a = [Float](repeating: 0, count: n)
                a.withUnsafeMutableBytes { $0.copyMemory(from: UnsafeRawBufferPointer(start: base + at, count: n * 4)) }
                at += n * 4
                return a
            }
            func rows(_ n: Int, _ columns: Int) -> [Float] {
                let scale = floats(n)
                var a = [Float](repeating: 0, count: n * columns)
                a.withUnsafeMutableBufferPointer { p in
                    vDSP_vflt8((base + at).assumingMemoryBound(to: Int8.self), 1, p.baseAddress!, 1, vDSP_Length(n * columns))
                    for i in 0..<n { var s = scale[i]; vDSP_vsmul(p.baseAddress! + i * columns, 1, &s, p.baseAddress! + i * columns, 1, vDSP_Length(columns)) }
                }
                at += n * columns
                return a
            }
            func dense(_ n: Int, _ m: Int) -> Dense { let w = rows(n, m); return Dense(w: w, b: floats(n), out: n, in_: m) }
            func norm() -> Norm { let w = floats(width); return Norm(w: w, b: floats(width)) }
            let r = Weights()
            r.place = rows(positions, width)
            r.first = norm()
            #if PORTABLE
            r.quick = Quick(base + at, layers: layers, width: width, inner: inner, heads: heads, way: way)
            if r.quick != nil { at += SmallModel.layersSize(layers: layers, width: width, inner: inner) }
            let plain = r.quick == nil ? layers : 0
            #else
            let plain = layers
            #endif
            for _ in 0..<plain {
                let q = dense(width, width), k = dense(width, width), v = dense(width, width), o = dense(width, width), n1 = norm()
                let up = dense(inner, width), down = dense(width, inner), n2 = norm()
                r.layers.append(Layer(q: q, k: k, v: v, o: o, n1: n1, up: up, down: down, n2: n2))
            }
            r.mean = floats(width)
            r.turn = floats(out * width)
            return r
        }
    }

    // MARK: Words into pieces

    private func piece(_ s: ArraySlice<UInt8>, inside: Bool, _ base: UnsafeRawPointer) -> Int? {
        var h: UInt64 = 0xcbf29ce484222325
        if inside { for _ in 0..<2 { h = (h ^ 0x23) &* 0x100000001b3 } }                  // "##" stands before a piece that goes on
        for b in s { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        let check = UInt32(truncatingIfNeeded: h >> 32)
        var i = Int(truncatingIfNeeded: h) & (slots - 1)
        while true {
            let at = slotsAt + i * 8, r = base.loadUnaligned(fromByteOffset: at + 4, as: UInt32.self)
            if r == 0 { return nil }
            if base.loadUnaligned(fromByteOffset: at, as: UInt32.self) == check { return Int(r) - 1 }
            i = (i + 1) & (slots - 1)
        }
    }

    private static func isMark(_ u: Unicode.Scalar) -> Bool {
        switch u.value {
        case 33...47, 58...64, 91...96, 123...126: return true
        case 0...127: return false
        default:
            switch u.properties.generalCategory {
            case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation, .finalPunctuation, .otherPunctuation: return true
            default: return false
            }
        }
    }
    private static func isHan(_ v: UInt32) -> Bool { (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0x20000...0x2A6DF).contains(v) || (0xF900...0xFAFF).contains(v) }

    /// The pieces of a text, with the mark for the beginning and the one for the end.
    func pieces(of text: String, limit: Int = 192) -> [Int] {
        let limit = min(limit, positions)
        var words: [[UInt8]] = [], letters: [Int] = [], cur: [UInt8] = [], n = 0
        func end() { if !cur.isEmpty { words.append(cur); letters.append(n); cur = []; n = 0 } }
        for u in text.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars {
            if u.value < 128 {
                let v = UInt8(u.value)
                if (v >= 97 && v <= 122) || (v >= 48 && v <= 57) { cur.append(v); n += 1; continue }
                if v == 32 || (v >= 9 && v <= 10) || v == 13 { end() } else if v < 32 || v == 127 { continue }
                else { end(); words.append([v]); letters.append(1) }
            } else {
                let k = u.properties.generalCategory
                if k == .nonspacingMark || k == .control || k == .format || u.value == 0xFFFD { continue }
                if k == .spaceSeparator { end(); continue }
                let bytes = Array(String(Character(u)).utf8)
                if SmallModel.isMark(u) || SmallModel.isHan(u.value) { end(); words.append(bytes); letters.append(1) } else { cur.append(contentsOf: bytes); n += 1 }
            }
            if words.count > limit { break }
        }
        end()
        var out = [cls]
        data.withUnsafeBytes { raw in
            let base = raw.baseAddress!
            for (w, letters) in zip(words, letters) {
                if letters > 100 { out.append(unknown); continue }
                var i = 0, some: [Int] = []
                while i < w.count {
                    var j = w.count, found: Int?
                    while j > i {
                        // Never in the middle of a letter.
                        if j == w.count || w[j] & 0xC0 != 0x80, let p = piece(w[i..<j], inside: i > 0, base) { found = p; break }
                        j -= 1
                    }
                    guard let p = found else { some = [unknown]; break }
                    some.append(p); i = j
                }
                out.append(contentsOf: some)
                if out.count >= limit { break }
            }
        }
        return Array(out.prefix(limit - 1)) + [sep]
    }

    // MARK: Reading

    private static func normalise(_ x: UnsafeMutablePointer<Float>, _ n: Int, _ w: Int, _ by: Norm) {
        by.w.withUnsafeBufferPointer { gain in by.b.withUnsafeBufferPointer { add in
            for i in 0..<n {
                let row = x + i * w
                var mean: Float = 0, sq: Float = 0
                vDSP_meanv(row, 1, &mean, vDSP_Length(w))
                var minus = -mean
                vDSP_vsadd(row, 1, &minus, row, 1, vDSP_Length(w))
                vDSP_measqv(row, 1, &sq, vDSP_Length(w))
                var s = 1 / (sq + 1e-12).squareRoot()
                vDSP_vsmul(row, 1, &s, row, 1, vDSP_Length(w))
                vDSP_vma(row, 1, gain.baseAddress!, 1, add.baseAddress!, 1, row, 1, vDSP_Length(w))
            }
        } }
    }
    /// out = x · wᵀ + b, for n rows at once.
    private static func through(_ d: Dense, _ x: UnsafePointer<Float>, _ n: Int, _ out: UnsafeMutablePointer<Float>) {
        d.w.withUnsafeBufferPointer { w in
            cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, Int32(n), Int32(d.out), Int32(d.in_), 1, x, Int32(d.in_), w.baseAddress!, Int32(d.in_), 0, out, Int32(d.out))
        }
        d.b.withUnsafeBufferPointer { b in for i in 0..<n { vDSP_vadd(out + i * d.out, 1, b.baseAddress!, 1, out + i * d.out, 1, vDSP_Length(d.out)) } }
    }
    private final class Counter { private var n = -1; func up() -> Int { n += 1; return n } }
    private typealias Eight = SIMD8<Float>
    /// x · Φ(x), with Φ worked out from Abramowitz and Stegun 7.1.28, which is right to six places and needs no exponentials.
    private static func gelu(_ x: UnsafeMutablePointer<Float>, _ n: Int) {
        func one(_ v: Eight) -> Eight {
            let a = v.replacing(with: -v, where: v .< 0) * 0.70710678
            var p = Eight(repeating: 0.0000430638)
            p = p * a + 0.0002765672; p = p * a + 0.0001520143; p = p * a + 0.0092705272
            p = p * a + 0.0422820123; p = p * a + 0.0705230784; p = p * a + 1
            p = p * p; p = p * p; p = p * p; p = p * p
            let tail = 0.5 / p                               // the part of the bell beyond |v|
            return v * tail.replacing(with: 1 - tail, where: v .>= 0)
        }
        let raw = UnsafeMutableRawPointer(x)
        var i = 0
        while i + 8 <= n {
            let at = i * 4
            raw.storeBytes(of: one(raw.loadUnaligned(fromByteOffset: at, as: Eight.self)), toByteOffset: at, as: Eight.self)
            i += 8
        }
        while i < n { x[i] = one(Eight(repeating: x[i]))[0]; i += 1 }
    }
    /// Makes a row of numbers into shares that add up to one, each as large as e to the number.
    private static func shares(_ x: UnsafeMutablePointer<Float>, _ n: Int) {
        var top: Float = 0, sum: Float = 0
        vDSP_maxv(x, 1, &top, vDSP_Length(n))
        var minus = -top, c = Int32(n)
        vDSP_vsadd(x, 1, &minus, x, 1, vDSP_Length(n))
        vvexpf(x, x, &c)
        vDSP_sve(x, 1, &sum, vDSP_Length(n))
        vDSP_vsdiv(x, 1, &sum, x, 1, vDSP_Length(n))
    }

    /// What goes into the first layer: each piece, and where it stands.
    private func begin(_ ids: [Int], _ x: UnsafeMutablePointer<Float>, _ w: Weights) {
        let d = width
        data.withUnsafeBytes { raw in
            let base = raw.baseAddress!
            w.place.withUnsafeBufferPointer { place in
                for (p, id) in ids.enumerated() {
                    let row = x + p * d
                    vDSP_vflt8((base + wordsAt + id * d).assumingMemoryBound(to: Int8.self), 1, row, 1, vDSP_Length(d))
                    var s = base.loadUnaligned(fromByteOffset: scalesAt + id * 4, as: Float.self)
                    vDSP_vsma(row, 1, &s, place.baseAddress! + p * d, 1, row, 1, vDSP_Length(d))
                }
            }
        }
        SmallModel.normalise(x, ids.count, d, w.first)
    }
    private func graphics(_ w: Weights) -> SmallModelGraphics? {
        guard ProcessInfo.processInfo.environment["SHEAF_NO_GRAPHICS"] != "1" else { return nil }
        lock.lock(); defer { lock.unlock() }
        if let g = w.graphics { return g }
        let g = SmallModelGraphics(w, width: width, heads: heads, inner: inner)
        w.graphics = .some(g)
        return g
    }

    /// What some texts say, as the model puts it, each one long. All their pieces go through the layers together; only the looking from
    /// piece to piece stays inside each text.
    private func run(_ all: [[Int]], _ w: Weights) -> [[Float]] {
        let total = all.reduce(0) { $0 + $1.count }, d = width, h = heads, each = d / h
        guard total > 0 else { return all.map { _ in [] } }
        let longest = all.map(\.count).max() ?? 1
        let x = UnsafeMutablePointer<Float>.allocate(capacity: total * d), q = UnsafeMutablePointer<Float>.allocate(capacity: total * d)
        let k = UnsafeMutablePointer<Float>.allocate(capacity: total * d), v = UnsafeMutablePointer<Float>.allocate(capacity: total * d)
        let mix = UnsafeMutablePointer<Float>.allocate(capacity: total * d), big = UnsafeMutablePointer<Float>.allocate(capacity: total * inner)
        let look = UnsafeMutablePointer<Float>.allocate(capacity: longest * longest)
        defer { for p in [x, q, k, v, mix, big, look] { p.deallocate() } }
        var i = 0
        for ids in all { begin(ids, x + i * d, w); i += ids.count }
        let by = 1 / Float(each).squareRoot()
        for l in w.layers {
            SmallModel.through(l.q, x, total, q); SmallModel.through(l.k, x, total, k); SmallModel.through(l.v, x, total, v)
            var from = 0
            for ids in all {
                let n = ids.count
                for a in 0..<h {
                    let at = from * d + a * each
                    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, Int32(n), Int32(n), Int32(each), by, q + at, Int32(d), k + at, Int32(d), 0, look, Int32(n))
                    for r in 0..<n { SmallModel.shares(look + r * n, n) }
                    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, Int32(n), Int32(each), Int32(n), 1, look, Int32(n), v + at, Int32(d), 0, mix + at, Int32(d))
                }
                from += n
            }
            SmallModel.through(l.o, mix, total, q)
            vDSP_vadd(x, 1, q, 1, x, 1, vDSP_Length(total * d))
            SmallModel.normalise(x, total, d, l.n1)
            SmallModel.through(l.up, x, total, big)
            SmallModel.gelu(big, total * inner)
            SmallModel.through(l.down, big, total, q)
            vDSP_vadd(x, 1, q, 1, x, 1, vDSP_Length(total * d))
            SmallModel.normalise(x, total, d, l.n2)
        }
        var out: [[Float]] = [], from = 0
        for ids in all {
            out.append(together(x + from * d, ids.count))
            from += ids.count
        }
        return out
    }

    /// The pieces of the texts, on as many cores as there are.
    private func allPieces(_ texts: [String]) -> [[Int]] {
        guard texts.count > 8 else { return texts.map { pieces(of: $0) } }
        var out = [[Int]](repeating: [], count: texts.count)
        out.withUnsafeMutableBufferPointer { p in
            let place = UncheckedBox(p.baseAddress!)
            DispatchQueue.concurrentPerform(iterations: (texts.count + 15) / 16) { k in
                for i in (k * 16)..<min(texts.count, k * 16 + 16) { place.value[i] = pieces(of: texts[i]) }
            }
        }
        return out
    }

    /// Where the work is done: the graphics part of the chip takes a long list several times faster and leaves the cores to the reading
    /// of files; a question or two is answered sooner without it.
    public enum Place { case best, cores, graphics }

    /// What the texts say, as the model itself puts it.
    func plain(_ texts: [String], on place: Place = .best) -> [[Float]] {
        guard !texts.isEmpty else { return [] }
        let w = weights(), all = allPieces(texts)
        #if PORTABLE
        if let q = w.quick {
            let out = quickly(all, w, q)
            lock.lock(); usedAt = Date(); lock.unlock()
            return out
        }
        #endif
        if place == .graphics || (place == .best && texts.count >= 24), let g = graphics(w), let out = g.read(all, begin: { self.begin($0, $1, w) }) {
            lock.lock(); usedAt = Date(); lock.unlock()
            return out
        }
        // Alike in length, and about two thousand pieces at a time.
        let order = all.indices.sorted { all[$0].count < all[$1].count }
        var parts: [[Int]] = [[]], size = 0
        for i in order {
            if size + all[i].count > 2048, size > 0 { parts.append([]); size = 0 }
            parts[parts.count - 1].append(i); size += all[i].count
        }
        var out = [[Float]](repeating: [], count: texts.count)
        out.withUnsafeMutableBufferPointer { p in
            let slot = UncheckedBox(p.baseAddress!), list = parts
            // The cores share one or two units for sums of this kind. More than a few of them at it get in each other's way.
            let turn = UncheckedBox(NSLock()), next = UncheckedBox(Counter())
            DispatchQueue.concurrentPerform(iterations: min(3, list.count)) { _ in
                while true {
                    let j = turn.value.withLock { next.value.up() }
                    guard j < list.count else { return }
                    for (i, v) in zip(list[j], run(list[j].map { all[$0] }, w)) { slot.value[i] = v }
                }
            }
        }
        lock.lock(); usedAt = Date(); lock.unlock()
        return out
    }

    /// The same in the space of the table of words, each one long.
    public func read(_ texts: [String]) -> [[Float]] {
        let w = weights()
        return plain(texts).map { v in
            var c = [Float](repeating: 0, count: width), o = [Float](repeating: 0, count: out)
            vDSP_vsub(w.mean, 1, v, 1, &c, 1, vDSP_Length(width))
            vDSP_mmul(w.turn, 1, c, 1, &o, 1, vDSP_Length(out), 1, vDSP_Length(width))
            return VectorMath.normalize(o)
        }
    }
}
