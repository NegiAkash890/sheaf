import Foundation
#if !PORTABLE
import Accelerate
#endif

public enum VectorMath {
    public static func encode(_ v: [Float]) -> Data {
        v.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    // MARK: Vectors as they are stored: one byte a number instead of four

    /// Two letters in front, then the scale, then one byte per number. The length is never a multiple of four, as it always is for
    /// vectors stored as plain numbers by earlier versions, so the two are told apart by themselves.
    static let packedHead = 6
    /// Measured on real passages: 98.8% keep the same closest passage, and no similarity moves by more than 0.003.
    public static func pack(_ v: [Float]) -> Data {
        guard !v.isEmpty, v.count % 4 == 0 else { return encode(v) }
        let (ints, size) = shrink(v)
        var scale = size
        var d = Data(capacity: packedHead + v.count)
        d.append(contentsOf: [0x56, 0x38])          // "V8"
        withUnsafeBytes(of: &scale) { d.append(contentsOf: $0) }
        ints.withUnsafeBytes { d.append(contentsOf: $0) }
        return d
    }
    static func packedScale(_ b: UnsafeRawBufferPointer) -> Float {
        var s: Float = 0
        memcpy(&s, b.baseAddress! + 2, 4)
        return s
    }
    static func packedNumbers(_ b: UnsafeRawBufferPointer) -> UnsafeBufferPointer<Int8> {
        UnsafeBufferPointer(start: (b.baseAddress! + packedHead).assumingMemoryBound(to: Int8.self), count: b.count - packedHead)
    }
    /// Each number as one byte, and what to multiply them by.
    static func shrink(_ v: [Float]) -> (ints: [Int8], scale: Float) {
        var top: Float = 0
        vDSP_maxmgv(v, 1, &top, vDSP_Length(v.count))
        var ints = [Int8](repeating: 0, count: v.count)
        var scale: Float = 0
        if top > 0, top.isFinite {
            var up: Float = 127 / top
            var wide = [Float](repeating: 0, count: v.count)
            vDSP_vsmul(v, 1, &up, &wide, 1, vDSP_Length(v.count))
            vDSP_vfixr8(wide, 1, &ints, 1, vDSP_Length(v.count))
            // The length of the vector is kept exactly, so a normalised one stays normalised.
            var back = [Float](repeating: 0, count: v.count)
            vDSP_vflt8(ints, 1, &back, 1, vDSP_Length(v.count))
            let was = sqrt(dot(v, v)), now = sqrt(dot(back, back))
            scale = now > 0 ? was / now : 0
        }
        return (ints, scale)
    }
    /// How many numbers a stored vector has.
    static func dimension(_ bytes: UnsafeRawBufferPointer) -> Int {
        isPacked(bytes) ? bytes.count - packedHead : bytes.count / MemoryLayout<Float>.size
    }
    static func isPacked(_ b: UnsafeRawBufferPointer) -> Bool { b.count > packedHead && b.count % 4 == 2 && b[0] == 0x56 && b[1] == 0x38 }

    /// Writes a stored vector, of either kind, into `out`, which has room for `dimension` numbers.
    static func unpack(_ b: UnsafeRawBufferPointer, into out: UnsafeMutablePointer<Float>) {
        guard let base = b.baseAddress else { return }
        guard isPacked(b) else {
            memcpy(out, base, b.count / MemoryLayout<Float>.size * MemoryLayout<Float>.size)
            return
        }
        var scale: Float = 0
        memcpy(&scale, base + 2, 4)
        let n = vDSP_Length(b.count - packedHead)
        vDSP_vflt8((base + packedHead).assumingMemoryBound(to: Int8.self), 1, out, 1, n)
        vDSP_vsmul(out, 1, &scale, out, 1, n)
    }

    public static func decode(_ d: Data) -> [Float] {
        let n = d.withUnsafeBytes { dimension($0) }
        guard n > 0 else { return [] }
        return [Float](unsafeUninitializedCapacity: n) { out, count in
            d.withUnsafeBytes { unpack($0, into: out.baseAddress!) }
            count = n
        }
    }
    public static func dot(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var r: Float = 0
        vDSP_dotpr(a, 1, b, 1, &r, vDSP_Length(a.count))
        return r
    }
    public static func normalize(_ v: [Float]) -> [Float] {
        let n = sqrt(dot(v, v))
        guard n > 0 else { return v }
        var out = [Float](repeating: 0, count: v.count)
        var d = n
        vDSP_vsdiv(v, 1, &d, &out, 1, vDSP_Length(v.count))
        return out
    }
    /// Normalised mean of already-normalised vectors.
    public static func mean(_ vs: [[Float]]) -> [Float] {
        guard let first = vs.first else { return [] }
        var acc = [Float](repeating: 0, count: first.count)
        for v in vs where v.count == first.count { vDSP_vadd(acc, 1, v, 1, &acc, 1, vDSP_Length(acc.count)) }
        return normalize(acc)
    }
}

/// The vectors of all files as one block of numbers, so that comparing a file with every other is one product of matrices, on every
/// core and on the Mac's matrix unit, instead of a loop over separate lists.
public final class VectorTable: @unchecked Sendable {
    public let ids: [Int64]
    public let dim: Int
    /// Row after row, `ids.count` times `dim` numbers.
    let numbers: [Float]
    public let row: [Int64: Int]
    public init(ids: [Int64], dim: Int, numbers: [Float]) {
        self.ids = ids; self.dim = dim; self.numbers = numbers
        var m: [Int64: Int] = [:]
        m.reserveCapacity(ids.count)
        for (i, id) in ids.enumerated() { m[id] = i }
        row = m
    }
    convenience init(_ vectors: [(id: Int64, vector: [Float])]) {
        let d = vectors.first?.vector.count ?? 0
        var ids: [Int64] = [], all: [Float] = []
        all.reserveCapacity(d * vectors.count)
        for v in vectors where v.vector.count == d && d > 0 { ids.append(v.id); all.append(contentsOf: v.vector) }
        self.init(ids: ids, dim: d, numbers: all)
    }
    public var count: Int { ids.count }

    func vector(_ i: Int) -> [Float] { Array(numbers[(i * dim)..<((i + 1) * dim)]) }

    func dot(_ i: Int, _ j: Int) -> Float {
        var r: Float = 0
        numbers.withUnsafeBufferPointer { p in
            vDSP_dotpr(p.baseAddress! + i * dim, 1, p.baseAddress! + j * dim, 1, &r, vDSP_Length(dim))
        }
        return r
    }
    /// The similarity of one vector to every row.
    func similarities(to v: [Float]) -> [Float] {
        var out = [Float](repeating: 0, count: count)
        guard v.count == dim, count > 0 else { return out }
        vDSP_mmul(numbers, 1, v, 1, &out, 1, vDSP_Length(count), 1, vDSP_Length(dim))
        return out
    }

    struct Near { var kth: Float = -1; var best: [(row: Int, s: Float)] = [] }
    /// For each of the given rows: the similarity of its k-th closest other row (-1 when there are fewer), and its closest others at
    /// or above `line`, the closest first, at most `most` of them.
    func nearest(_ rows: [Int], k: Int, line: Float, most: Int) -> [Near] {
        let n = count, d = dim
        guard n > 0, d > 0, !rows.isEmpty else { return rows.map { _ in Near() } }
        let block = 64
        let blocks = (rows.count + block - 1) / block
        var out = [Near](repeating: Near(), count: rows.count)
        out.withUnsafeMutableBufferPointer { result in
            let results = UncheckedBox(result.baseAddress!)
            numbers.withUnsafeBufferPointer { all in
                let base = UncheckedBox(UnsafeMutablePointer(mutating: all.baseAddress!))
                DispatchQueue.concurrentPerform(iterations: blocks) { b in
                    let from = b * block, to = min(rows.count, from + block), m = to - from
                    var some = [Float](repeating: 0, count: m * d)
                    some.withUnsafeMutableBufferPointer { p in
                        for r in 0..<m { memcpy(p.baseAddress! + r * d, base.value + rows[from + r] * d, d * MemoryLayout<Float>.size) }
                    }
                    // One line per file asked about, one column per file of the library.
                    var sims = [Float](repeating: 0, count: m * n)
                    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, Int32(m), Int32(n), Int32(d), 1, some, Int32(d),
                                base.value, Int32(d), 0, &sims, Int32(n))
                    sims.withUnsafeBufferPointer { s in
                        for r in 0..<m { results.value[from + r] = VectorTable.pick(s.baseAddress! + r * n, n: n, own: rows[from + r], k: k, line: line, most: most) }
                    }
                }
            }
        }
        return out
    }

    /// Every file seen together with those closest to it. What all files of a library share is taken off first (a name on every page says
    /// nothing about any one of them); then each file leans a little towards its `k` closest, `lean` as much as it is itself. Files that
    /// are about the same thing in different words are brought together by those in between. `common` puts how alike two files are
    /// back on the scale of the reader (see WordReader).
    typealias How = (k: Int, lean: Float, common: Float)
    /// Only for vectors by Sheaf's own reader. For the benchmarks: SHEAF_TOGETHER=5,0.5,0.55, or "no".
    static func how(madeBy model: String?) -> How? {
        if let asked = ProcessInfo.processInfo.environment["SHEAF_TOGETHER"] {
            let p = asked.split(separator: ",").compactMap { Float($0) }
            return p.count == 3 ? (Int(p[0]), p[1], p[2]) : nil
        }
        return WordReader.isBuiltIn(model ?? "") ? (0, 0, 0.5) : nil
    }

    func together(k: Int, lean: Float, common: Float) -> VectorTable {
        let n = count, d = dim
        guard n > 2, d > 0 else { return self }
        var mean = [Float](repeating: 0, count: d)
        var own = [Float](repeating: 0, count: n * d)
        numbers.withUnsafeBufferPointer { p in
            for i in 0..<n { vDSP_vadd(mean, 1, p.baseAddress! + i * d, 1, &mean, 1, vDSP_Length(d)) }
            var by = Float(n)
            vDSP_vsdiv(mean, 1, &by, &mean, 1, vDSP_Length(d))
            own.withUnsafeMutableBufferPointer { o in
                for i in 0..<n {
                    let row = o.baseAddress! + i * d
                    vDSP_vsub(mean, 1, p.baseAddress! + i * d, 1, row, 1, vDSP_Length(d))
                    VectorTable.toLengthOne(row, d)
                }
            }
        }
        let bare = VectorTable(ids: ids, dim: d, numbers: own)
        let near = k > 0 && lean > 0 ? bare.nearest(Array(0..<n), k: 0, line: 0, most: k) : []
        var out = [Float](repeating: 0, count: n * (d + 1))
        out.withUnsafeMutableBufferPointer { o in
            own.withUnsafeBufferPointer { p in
                let to = UncheckedBox(o.baseAddress!), from = UncheckedBox(UnsafeMutablePointer(mutating: p.baseAddress!))
                DispatchQueue.concurrentPerform(iterations: n) { i in
                    let row = to.value + i * (d + 1)
                    let best = near.isEmpty ? [] : near[i].best, all = best.reduce(Float(0)) { $0 + $1.s }
                    if all > 0 { for b in best { var s = lean * b.s / all; vDSP_vsma(from.value + b.row * d, 1, &s, row, 1, row, 1, vDSP_Length(d)) } }
                    vDSP_vadd(row, 1, from.value + i * d, 1, row, 1, vDSP_Length(d))
                    VectorTable.toLengthOne(row, d)
                    var s = (1 - common).squareRoot()
                    vDSP_vsmul(row, 1, &s, row, 1, vDSP_Length(d))
                    row[d] = common.squareRoot()
                }
            }
        }
        return VectorTable(ids: ids, dim: d + 1, numbers: out)
    }
    private static func toLengthOne(_ p: UnsafeMutablePointer<Float>, _ d: Int) {
        var sq: Float = 0
        vDSP_svesq(p, 1, &sq, vDSP_Length(d))
        guard sq > 0 else { return }
        var s = 1 / sq.squareRoot()
        vDSP_vsmul(p, 1, &s, p, 1, vDSP_Length(d))
    }

    private static func pick(_ s: UnsafePointer<Float>, n: Int, own: Int, k: Int, line: Float, most: Int) -> Near {
        // Kept in order, smallest first. Nearly every similarity is below the smallest and costs one comparison.
        let room = max(k, most)
        var top: [(row: Int, s: Float)] = []
        top.reserveCapacity(room + 1)
        var least = -Float.infinity
        for i in 0..<n where i != own {
            let v = s[i]
            if top.count >= room && v <= least { continue }
            var at = top.count
            while at > 0 && top[at - 1].s >= v { at -= 1 }
            top.insert((i, v), at: at)
            if top.count > room { top.removeFirst() }
            if top.count == room { least = top[0].s }
        }
        var near = Near()
        if k > 0, top.count >= k { near.kth = top[top.count - k].s }
        near.best = Array(top.reversed().prefix(most).filter { $0.s >= line })
        return near
    }
}

/// Lets a pointer be used from several threads that each write to their own part of it.
struct UncheckedBox<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }
