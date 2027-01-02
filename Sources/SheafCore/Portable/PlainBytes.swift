#if PORTABLE
import Foundation

/// SHA-256 as Apple's CryptoKit has it, as far as Sheaf uses it.
struct SHA256 {
    private var h: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
    private var rest: [UInt8] = [], total: UInt64 = 0
    private static let k: [UInt32] = {
        // The first 32 bits of the fractions of the cube roots of the first 64 primes.
        var out: [UInt32] = [], n = 2
        while out.count < 64 {
            if (2..<n).allSatisfy({ n % $0 != 0 }) { let r = cbrt(Double(n)); out.append(UInt32((r - r.rounded(.down)) * 4294967296)) }
            n += 1
        }
        return out
    }()
    mutating func update(data: Data) {
        total += UInt64(data.count)
        var all = rest; all.append(contentsOf: data)
        let whole = all.count / 64 * 64
        all.withUnsafeBufferPointer { p in var i = 0; while i < whole { block(p.baseAddress! + i); i += 64 } }
        rest = Array(all[whole...])
    }
    func finalize() -> [UInt8] {
        var s = self, tail = rest + [0x80]
        while tail.count % 64 != 56 { tail.append(0) }
        for i in (0..<8).reversed() { tail.append(UInt8(truncatingIfNeeded: (total * 8) >> UInt64(i * 8))) }
        tail.withUnsafeBufferPointer { p in var i = 0; while i < tail.count { s.block(p.baseAddress! + i); i += 64 } }
        return s.h.flatMap { v in [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: v >> UInt32($0)) } }
    }
    static func hash(data: Data) -> [UInt8] { var s = SHA256(); s.update(data: data); return s.finalize() }

    private mutating func block(_ p: UnsafePointer<UInt8>) {
        withUnsafeTemporaryAllocation(of: UInt32.self, capacity: 64) { w in
            func r(_ x: UInt32, _ n: UInt32) -> UInt32 { x >> n | x << (32 - n) }
            for i in 0..<16 { w[i] = UInt32(p[i * 4]) << 24 | UInt32(p[i * 4 + 1]) << 16 | UInt32(p[i * 4 + 2]) << 8 | UInt32(p[i * 4 + 3]) }
            for i in 16..<64 {
                let a = w[i - 15], b = w[i - 2]
                w[i] = w[i - 16] &+ (r(a, 7) ^ r(a, 18) ^ a >> 3) &+ w[i - 7] &+ (r(b, 17) ^ r(b, 19) ^ b >> 10)
            }
            var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], x = h[7]
            SHA256.k.withUnsafeBufferPointer { k in
                for i in 0..<64 {
                    let t = x &+ (r(e, 6) ^ r(e, 11) ^ r(e, 25)) &+ ((e & f) ^ (~e & g)) &+ k[i] &+ w[i], u = (r(a, 2) ^ r(a, 13) ^ r(a, 22)) &+ ((a & b) ^ (a & c) ^ (b & c))
                    x = g; g = f; f = e; e = d &+ t; d = c; c = b; b = a; a = t &+ u
                }
            }
            for (i, v) in [a, b, c, d, e, f, g, x].enumerated() { h[i] = h[i] &+ v }
        }
    }
}

/// Unpacks what is inside a zip file (deflate, RFC 1951).
enum Inflate {
    /// Exactly `size` bytes, or nil when the packed ones are broken or make something else.
    static func raw(_ p: UnsafePointer<UInt8>, _ n: Int, size: Int) -> Data? {
        var out = [UInt8](); out.reserveCapacity(size)
        var at = 0, bits: UInt64 = 0, have = 0
        func fill() { while have <= 48, at < n { bits |= UInt64(p[at]) << UInt64(have); at += 1; have += 8 } }
        func take(_ k: Int) -> Int? {
            if k == 0 { return 0 }
            fill(); guard have >= k else { return nil }
            let v = Int(bits & (1 << UInt64(k) - 1)); bits >>= UInt64(k); have -= k
            return v
        }
        /// For each of the next 15 bits: the symbol and how many bits it takes.
        func table(_ lengths: [Int]) -> [UInt32]? {
            var count = [Int](repeating: 0, count: 16), next = count
            for l in lengths where l > 0 { count[l] += 1 }
            var code = 0
            for l in 1...15 { code = (code + count[l - 1]) << 1; next[l] = code; if code + count[l] > 1 << l { return nil } }
            var t = [UInt32](repeating: 0, count: 1 << 15)
            for (s, l) in lengths.enumerated() where l > 0 {
                var c = next[l], turned = 0; next[l] += 1
                for _ in 0..<l { turned = turned << 1 | c & 1; c >>= 1 }
                var i = turned
                while i < 1 << 15 { t[i] = UInt32(s) << 4 | UInt32(l); i += 1 << l }
            }
            return t
        }
        func symbol(_ t: [UInt32]) -> Int? {
            fill()
            let e = t[Int(bits & 0x7FFF)], l = Int(e & 15)
            guard l > 0, have >= l else { return nil }
            bits >>= UInt64(l); have -= l
            return Int(e >> 4)
        }
        let base = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
        let extra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
        let far = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
        while true {
            guard let last = take(1), let kind = take(2) else { return nil }
            if kind == 0 {
                bits >>= UInt64(have & 7); have -= have & 7
                guard let l = take(16), let no = take(16), l ^ no == 0xFFFF else { return nil }
                for _ in 0..<l { guard out.count < size, let b = take(8) else { return nil }; out.append(UInt8(b)) }
            } else {
                var words = [Int](), steps = [Int](repeating: 5, count: 30)
                if kind == 1 { words = (0..<288).map { $0 < 144 ? 8 : $0 < 256 ? 9 : $0 < 280 ? 7 : 8 } }
                else if kind == 2 {
                    guard let a = take(5), let b = take(5), let c = take(4) else { return nil }
                    var first = [Int](repeating: 0, count: 19)
                    for i in [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15].prefix(c + 4) { guard let l = take(3) else { return nil }; first[i] = l }
                    guard let t = table(first) else { return nil }
                    var all = [Int]()
                    while all.count < a + 257 + b + 1 {
                        guard let s = symbol(t) else { return nil }
                        switch s {
                        case 0..<16: all.append(s)
                        case 16: guard let x = all.last, let r = take(2) else { return nil }; all += [Int](repeating: x, count: r + 3)
                        case 17: guard let r = take(3) else { return nil }; all += [Int](repeating: 0, count: r + 3)
                        default: guard let r = take(7) else { return nil }; all += [Int](repeating: 0, count: r + 11)
                        }
                    }
                    guard all.count == a + 257 + b + 1 else { return nil }
                    words = Array(all[..<(a + 257)]); steps = Array(all[(a + 257)...])
                } else { return nil }
                guard let tw = table(words), let ts = table(steps) else { return nil }
                while true {
                    guard let s = symbol(tw) else { return nil }
                    if s == 256 { break }
                    if s < 256 { guard out.count < size else { return nil }; out.append(UInt8(s)); continue }
                    guard s < 286, let e = take(extra[s - 257]), let d = symbol(ts), d < 30, let f = take(d < 4 ? 0 : d / 2 - 1) else { return nil }
                    let l = base[s - 257] + e, back = far[d] + f
                    guard back <= out.count, out.count + l <= size else { return nil }
                    for _ in 0..<l { out.append(out[out.count - back]) }
                }
            }
            if last == 1 { break }
        }
        return out.count == size ? Data(out) : nil
    }
}
#endif
