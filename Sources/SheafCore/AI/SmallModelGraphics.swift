#if !PORTABLE
import Foundation
import Accelerate
import Metal
import MetalPerformanceShaders

/// The layers of SmallModel on the graphics part of the chip, in 16 bits. It is for long lists only: many files read at once. If
/// anything is not as it should be it says nil, and the cores do the work.
///
/// The large sums are Apple's own (MPSMatrixMultiplication), which are ready at once. What stands between them is the few lines of
/// Metal below. All the pieces of a batch lie below each other, each text as long as it is, so nothing is worked out for padding.
final class SmallModelGraphics: @unchecked Sendable {
    /// The pieces that go through together. About a fiftieth of a second, so that the window stays smooth meanwhile.
    static let most = 2048

    private let device: MTLDevice, queue: MTLCommandQueue
    private let width: Int, heads: Int, inner: Int
    private let look: MTLComputePipelineState, bend: MTLComputePipelineState, even: MTLComputePipelineState
    private let three: MTLBuffer, big: MTLBuffer, some: MTLBuffer
    private var layers: [Layer] = []
    private let lock = NSLock()
    /// Set once, when something went wrong: what it was.
    private(set) var trouble: String? { didSet { if let t = trouble, ProcessInfo.processInfo.environment["SHEAF_TIMES"] == "1" { FileHandle.standardError.write(Data("graphics: \(t)\n".utf8)) } } }
    private var broken: Bool { trouble != nil }

    private struct Layer { let qkv, qkvAdd, o, oAdd, gain1, add1, up, upAdd, down, downAdd, gain2, add2: MTLBuffer }

    init?(_ w: SmallModel.Weights, width: Int, heads: Int, inner: Int) {
        guard let d = MTLCreateSystemDefaultDevice(), d.hasUnifiedMemory, d.supportsFamily(.apple7), MPSSupportsMTLDevice(d), let q = d.makeCommandQueue(),
              width % 4 == 0, inner % 4 == 0, (width / heads) % 4 == 0,
              let library = try? d.makeLibrary(source: SmallModelGraphics.source, options: nil) else { return nil }
        func ready(_ name: String) -> MTLComputePipelineState? { library.makeFunction(name: name).flatMap { try? d.makeComputePipelineState(function: $0) } }
        guard let look = ready("look"), let bend = ready("bend"), let even = ready("even"),
              let three = d.makeBuffer(length: SmallModelGraphics.most * width * 3 * 2, options: .storageModePrivate),
              let big = d.makeBuffer(length: SmallModelGraphics.most * inner * 2, options: .storageModePrivate),
              let some = d.makeBuffer(length: SmallModelGraphics.most * width * 2, options: .storageModePrivate) else { return nil }
        device = d; queue = q; self.width = width; self.heads = heads; self.inner = inner
        self.look = look; self.bend = bend; self.even = even; self.three = three; self.big = big; self.some = some
        func hold(_ a: [Float]) -> MTLBuffer? {
            guard let b = d.makeBuffer(length: a.count * 2, options: .storageModeShared) else { return nil }
            a.withUnsafeBufferPointer { SmallModelGraphics.half($0.baseAddress!, b.contents(), a.count) }
            return b
        }
        // The weights lie a row for each number that comes out; here a row for each that goes in, so that x · w is all there is to it.
        func turned(_ x: SmallModel.Dense) -> [Float] {
            var t = [Float](repeating: 0, count: x.w.count)
            vDSP_mtrans(x.w, 1, &t, 1, vDSP_Length(x.in_), vDSP_Length(x.out))
            return t
        }
        for l in w.layers {
            let q = turned(l.q), k = turned(l.k), v = turned(l.v)
            var side: [Float] = []
            side.reserveCapacity(q.count * 3)
            for r in 0..<width { for m in [q, k, v] { side += m[(r * width)..<((r + 1) * width)] } }
            guard let a = hold(side), let b = hold(l.q.b + l.k.b + l.v.b), let c = hold(turned(l.o)), let e = hold(l.o.b), let f = hold(l.n1.w), let g = hold(l.n1.b),
                  let h = hold(turned(l.up)), let i = hold(l.up.b), let j = hold(turned(l.down)), let m = hold(l.down.b), let n = hold(l.n2.w), let o = hold(l.n2.b) else { return nil }
            layers.append(Layer(qkv: a, qkvAdd: b, o: c, oAdd: e, gain1: f, add1: g, up: h, upAdd: i, down: j, downAdd: m, gain2: n, add2: o))
        }
    }

    private static func half(_ from: UnsafePointer<Float>, _ to: UnsafeMutableRawPointer, _ n: Int) {
        var a = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: from), height: 1, width: vImagePixelCount(n), rowBytes: n * 4)
        var b = vImage_Buffer(data: to, height: 1, width: vImagePixelCount(n), rowBytes: n * 2)
        vImageConvert_PlanarFtoPlanar16F(&a, &b, 0)
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    // Each piece looks at all the pieces of its own text. A thread for each piece and head. x holds what is asked, what is offered and
    // what is said, side by side, still without the number that is added to each.
    kernel void look(device const half4 *x [[buffer(0)]], device const half4 *add [[buffer(1)]], device const uint2 *spans [[buffer(2)]],
                     device half4 *out [[buffer(3)]], constant uint2 &size [[buffer(4)]], uint2 at [[thread_position_in_grid]]) {
        const uint w = size.x, each = size.y;                       // in fours
        const uint2 span = spans[at.x];
        const uint head = at.y * each;
        half4 ask[16];
        for (uint i = 0; i < each; i++) ask[i] = x[at.x * w * 3 + head + i] + add[head + i];
        float score[192];
        float top = -INFINITY;
        const float by = 1.0f / sqrt(float(each * 4));
        for (uint j = 0; j < span.y; j++) {
            float s = 0;
            device const half4 *k = x + (span.x + j) * w * 3 + w + head;
            for (uint i = 0; i < each; i++) s += dot(float4(ask[i]), float4(k[i] + add[w + head + i]));
            score[j] = s * by;
            top = max(top, score[j]);
        }
        float sum = 0;
        for (uint j = 0; j < span.y; j++) { score[j] = exp(score[j] - top); sum += score[j]; }
        float4 mix[16];
        for (uint i = 0; i < each; i++) mix[i] = 0;
        for (uint j = 0; j < span.y; j++) {
            device const half4 *v = x + (span.x + j) * w * 3 + 2 * w + head;
            for (uint i = 0; i < each; i++) mix[i] += score[j] * float4(v[i]);
        }
        for (uint i = 0; i < each; i++) out[at.x * w + head + i] = half4(mix[i] / sum + float4(add[2 * w + head + i]));
    }

    // x times the part of the bell curve that lies below x (Abramowitz and Stegun 7.1.28).
    kernel void bend(device half4 *x [[buffer(0)]], device const half4 *add [[buffer(1)]], constant uint2 &size [[buffer(2)]], uint2 at [[thread_position_in_grid]]) {
        const float4 v = float4(x[at.y * size.x + at.x] + add[at.x]), a = abs(v) * 0.70710678f;
        float4 p = 1 + a * (0.0705230784f + a * (0.0422820123f + a * (0.0092705272f + a * (0.0001520143f + a * (0.0002765672f + a * 0.0000430638f)))));
        p *= p; p *= p; p *= p; p *= p;
        const float4 tail = 0.5f / p;
        x[at.y * size.x + at.x] = half4(v * select(tail, 1 - tail, v >= 0));
    }

    // x becomes x + y + add, each row brought to the same mean and spread, then times gain plus shift.
    kernel void even(device half4 *x [[buffer(0)]], device const half4 *y [[buffer(1)]], device const half4 *add [[buffer(2)]], device const half4 *gain [[buffer(3)]],
                     device const half4 *shift [[buffer(4)]], constant uint2 &size [[buffer(5)]], uint row [[thread_position_in_grid]]) {
        const uint w = size.x;
        float4 r[96];
        float4 sum = 0;
        for (uint i = 0; i < w; i++) { r[i] = float4(x[row * w + i]) + float4(y[row * w + i]) + float4(add[i]); sum += r[i]; }
        const float mean = dot(sum, 1.0f) / float(w * 4);
        float spread = 0;
        for (uint i = 0; i < w; i++) { r[i] -= mean; spread += dot(r[i], r[i]); }
        const float s = rsqrt(spread / float(w * 4) + 1e-12f);
        for (uint i = 0; i < w; i++) x[row * w + i] = half4(r[i] * s * float4(gain[i]) + float4(shift[i]));
    }
    """

    private func times(_ c: MTLCommandBuffer, _ x: MTLBuffer, _ rows: Int, _ columns: Int, _ w: MTLBuffer, _ out: Int, _ into: MTLBuffer) {
        func matrix(_ b: MTLBuffer, _ r: Int, _ n: Int) -> MPSMatrix { MPSMatrix(buffer: b, descriptor: MPSMatrixDescriptor(rows: r, columns: n, rowBytes: n * 2, dataType: .float16)) }
        MPSMatrixMultiplication(device: device, transposeLeft: false, transposeRight: false, resultRows: rows, resultColumns: out, interiorColumns: columns, alpha: 1, beta: 0)
            .encode(commandBuffer: c, leftMatrix: matrix(x, rows, columns), rightMatrix: matrix(w, columns, out), resultMatrix: matrix(into, rows, out))
    }
    private func run(_ c: MTLCommandBuffer, _ what: MTLComputePipelineState, _ buffers: [MTLBuffer], _ size: SIMD2<UInt32>, _ grid: MTLSize) -> Bool {
        guard let e = c.makeComputeCommandEncoder() else { return false }
        e.setComputePipelineState(what)
        for (i, b) in buffers.enumerated() { e.setBuffer(b, offset: 0, index: i) }
        var size = size
        e.setBytes(&size, length: 8, index: buffers.count)
        let wide = what.threadExecutionWidth, high = grid.height > 1 ? max(1, min(grid.height, what.maxTotalThreadsPerThreadgroup / wide)) : 1
        e.dispatchThreads(grid, threadsPerThreadgroup: MTLSize(width: min(wide, max(1, grid.width)), height: high, depth: 1))
        e.endEncoding()
        return true
    }

    /// What the texts say, each one long. `begin` puts in what goes into the first layer for one text.
    func read(_ all: [[Int]], begin: ([Int], UnsafeMutablePointer<Float>) -> Void) -> [[Float]]? {
        lock.lock(); defer { lock.unlock() }
        guard !broken, all.allSatisfy({ !$0.isEmpty && $0.count <= 192 }), width / 4 <= 96, width / heads / 4 <= 16 else { return nil }
        var parts: [[Int]] = [[]], size = 0
        for i in all.indices {
            if size + all[i].count > SmallModelGraphics.most { parts.append([]); size = 0 }
            parts[parts.count - 1].append(i); size += all[i].count
        }
        var out = [[Float]](repeating: [], count: all.count)
        var under: [(c: MTLCommandBuffer, x: MTLBuffer, part: [Int], rows: Int)] = []
        let room = UnsafeMutablePointer<Float>.allocate(capacity: SmallModelGraphics.most * width)
        defer { room.deallocate() }

        func take() -> Bool {
            let u = under.removeFirst()
            u.c.waitUntilCompleted()
            guard u.c.status == .completed else { trouble = "stopped: \(u.c.error.map { "\($0)" } ?? "\(u.c.status.rawValue)")"; return false }
            var a = vImage_Buffer(data: u.x.contents(), height: 1, width: vImagePixelCount(u.rows * width), rowBytes: u.rows * width * 2)
            var b = vImage_Buffer(data: room, height: 1, width: vImagePixelCount(u.rows * width), rowBytes: u.rows * width * 4)
            vImageConvert_Planar16FtoPlanarF(&a, &b, 0)
            var at = 0
            for i in u.part {
                var m = [Float](repeating: 0, count: width)
                m.withUnsafeMutableBufferPointer { m in
                    for r in at..<(at + all[i].count) { vDSP_vadd(m.baseAddress!, 1, room + r * width, 1, m.baseAddress!, 1, vDSP_Length(width)) }
                }
                at += all[i].count
                var sq: Float = 0
                vDSP_svesq(m, 1, &sq, vDSP_Length(width))
                guard sq.isFinite, sq > 0 else { trouble = "no number for a text of \(all[i].count) pieces: \(all[i].prefix(200))"; return false }
                out[i] = VectorMath.normalize(m)
            }
            return true
        }

        for part in parts {
            let ok = autoreleasepool { () -> Bool in
                let rows = part.reduce(0) { $0 + all[$1].count }
                guard let x = device.makeBuffer(length: rows * width * 2, options: .storageModeShared), let spans = device.makeBuffer(length: rows * 8, options: .storageModeShared),
                      let c = queue.makeCommandBuffer() else { return false }
                let s = spans.contents().bindMemory(to: SIMD2<UInt32>.self, capacity: rows)
                var at = 0
                for i in part {
                    begin(all[i], room + at * width)
                    for r in 0..<all[i].count { s[at + r] = SIMD2(UInt32(at), UInt32(all[i].count)) }
                    at += all[i].count
                }
                SmallModelGraphics.half(room, x.contents(), rows * width)
                let w = UInt32(width / 4), line = MTLSize(width: rows, height: 1, depth: 1)
                for l in layers {
                    times(c, x, rows, width, l.qkv, width * 3, three)
                    guard run(c, look, [three, l.qkvAdd, spans, some], SIMD2(w, UInt32(width / heads / 4)), MTLSize(width: rows, height: heads, depth: 1)) else { return false }
                    times(c, some, rows, width, l.o, width, big)
                    guard run(c, even, [x, big, l.oAdd, l.gain1, l.add1], SIMD2(w, 0), line) else { return false }
                    times(c, x, rows, width, l.up, inner, big)
                    guard run(c, bend, [big, l.upAdd], SIMD2(UInt32(inner / 4), 0), MTLSize(width: inner / 4, height: rows, depth: 1)) else { return false }
                    times(c, big, rows, inner, l.down, width, some)
                    guard run(c, even, [x, some, l.downAdd, l.gain2, l.add2], SIMD2(w, 0), line) else { return false }
                }
                c.commit()
                under.append((c, x, part, rows))
                return under.count < 3 || take()
            }
            guard ok else { if !broken { trouble = "no room" }; break }
        }
        while !broken, !under.isEmpty { _ = take() }
        for u in under { u.c.waitUntilCompleted() }
        return broken ? nil : out
    }
}
#else

/// Only Apple's chips are asked for help with their graphics part so far.
final class SmallModelGraphics: @unchecked Sendable {
    init?(_ w: SmallModel.Weights, width: Int, heads: Int, inner: Int) { return nil }
    func read(_ all: [[Int]], begin: ([Int], UnsafeMutablePointer<Float>) -> Void) -> [[Float]]? { nil }
}
#endif
