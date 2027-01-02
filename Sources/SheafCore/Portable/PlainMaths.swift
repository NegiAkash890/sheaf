#if PORTABLE
import Foundation
import CSheaf

// The few sums of Apple's Accelerate that Sheaf uses, under the same names, so the reader and the search are written once. The steps
// between numbers (always 1 here) are ignored. The work is done in CSheaf.
typealias vDSP_Length = UInt
typealias In = UnsafePointer<Float>
typealias Out = UnsafeMutablePointer<Float>
enum CBLAS_ORDER { case row }
enum CBLAS_TRANSPOSE { case asIs, turned }
let CblasRowMajor = CBLAS_ORDER.row, CblasNoTrans = CBLAS_TRANSPOSE.asIs, CblasTrans = CBLAS_TRANSPOSE.turned

@inline(__always) func vDSP_dotpr(_ a: In, _: Int, _ b: In, _: Int, _ r: Out, _ n: UInt) { r.pointee = sheaf_dot(a, b, Int(n)) }
@inline(__always) func vDSP_svesq(_ a: In, _: Int, _ r: Out, _ n: UInt) { r.pointee = sheaf_dot(a, a, Int(n)) }
@inline(__always) func vDSP_measqv(_ a: In, _: Int, _ r: Out, _ n: UInt) { r.pointee = n > 0 ? sheaf_dot(a, a, Int(n)) / Float(n) : 0 }
@inline(__always) func vDSP_sve(_ a: In, _: Int, _ r: Out, _ n: UInt) { r.pointee = sheaf_sum(a, Int(n)) }
@inline(__always) func vDSP_meanv(_ a: In, _: Int, _ r: Out, _ n: UInt) { r.pointee = n > 0 ? sheaf_sum(a, Int(n)) / Float(n) : 0 }
@inline(__always) func vDSP_maxv(_ a: In, _: Int, _ r: Out, _ n: UInt) { r.pointee = sheaf_max(a, Int(n)) }
@inline(__always) func vDSP_maxmgv(_ a: In, _: Int, _ r: Out, _ n: UInt) { r.pointee = sheaf_largest(a, Int(n)) }
@inline(__always) func vDSP_vadd(_ a: In, _: Int, _ b: In, _: Int, _ d: Out, _: Int, _ n: UInt) { sheaf_scaled_add(a, 1, b, d, Int(n)) }
/// d = b − a: Apple has them the other way round.
@inline(__always) func vDSP_vsub(_ a: In, _: Int, _ b: In, _: Int, _ d: Out, _: Int, _ n: UInt) { sheaf_scaled_add(a, -1, b, d, Int(n)) }
@inline(__always) func vDSP_vsma(_ a: In, _: Int, _ by: In, _ c: In, _: Int, _ d: Out, _: Int, _ n: UInt) { sheaf_scaled_add(a, by.pointee, c, d, Int(n)) }
@inline(__always) func vDSP_vma(_ a: In, _: Int, _ b: In, _: Int, _ c: In, _: Int, _ d: Out, _: Int, _ n: UInt) { sheaf_multiply_add(a, b, c, d, Int(n)) }
@inline(__always) func vDSP_vmul(_ a: In, _: Int, _ b: In, _: Int, _ d: Out, _: Int, _ n: UInt) { for i in 0..<Int(n) { d[i] = a[i] * b[i] } }
@inline(__always) func vDSP_vsmul(_ a: In, _: Int, _ by: In, _ d: Out, _: Int, _ n: UInt) { sheaf_scale(a, by.pointee, d, Int(n)) }
@inline(__always) func vDSP_vsdiv(_ a: In, _: Int, _ by: In, _ d: Out, _: Int, _ n: UInt) { sheaf_scale(a, 1 / by.pointee, d, Int(n)) }
@inline(__always) func vDSP_vsadd(_ a: In, _: Int, _ by: In, _ d: Out, _: Int, _ n: UInt) { sheaf_shift(a, by.pointee, d, Int(n)) }
@inline(__always) func vDSP_vflt8(_ a: UnsafePointer<Int8>, _: Int, _ d: Out, _: Int, _ n: UInt) { sheaf_widen(a, d, Int(n)) }
@inline(__always) func vDSP_vfixr8(_ a: In, _: Int, _ d: UnsafeMutablePointer<Int8>, _: Int, _ n: UInt) { for i in 0..<Int(n) { d[i] = Int8(max(-128, min(127, a[i].rounded(.toNearestOrEven)))) } }
/// c (rows × columns) = a (rows × inner) · b (inner × columns). One column is a row of dot products.
func vDSP_mmul(_ a: In, _: Int, _ b: In, _: Int, _ c: Out, _: Int, _ rows: UInt, _ columns: UInt, _ inner: UInt) {
    let m = Int(rows), n = Int(columns), p = Int(inner)
    if n == 1 { for i in 0..<m { c[i] = sheaf_dot(a + i * p, b, p) } } else { sheaf_product(m, n, p, 1, a, p, b, n, 0, c, n) }
}
func vvexpf(_ d: Out, _ x: In, _ n: UnsafePointer<Int32>) {
    if UnsafePointer(d) != x { d.update(from: x, count: Int(n.pointee)) }
    sheaf_exp(d, Int(n.pointee))
}
func cblas_sgemm(_: CBLAS_ORDER, _: CBLAS_TRANSPOSE, _ tb: CBLAS_TRANSPOSE, _ m: Int32, _ n: Int32, _ k: Int32, _ by: Float, _ a: In, _ la: Int32, _ b: In, _ lb: Int32,
                 _: Float, _ c: Out, _ lc: Int32) {
    sheaf_product(Int(m), Int(n), Int(k), by, a, Int(la), b, Int(lb), tb == .turned ? 1 : 0, c, Int(lc))
}
#endif
