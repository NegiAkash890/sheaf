import Foundation
import Accelerate

public enum VectorMath {
    public static func encode(_ v: [Float]) -> Data {
        v.withUnsafeBufferPointer { Data(buffer: $0) }
    }
    public static func decode(_ d: Data) -> [Float] {
        let n = d.count / MemoryLayout<Float>.size
        var out = [Float](repeating: 0, count: n)
        _ = out.withUnsafeMutableBytes { d.copyBytes(to: $0, count: n * MemoryLayout<Float>.size) }
        return out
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
