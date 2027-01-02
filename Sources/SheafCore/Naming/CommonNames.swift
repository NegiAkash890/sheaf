import Foundation
#if !PORTABLE
import Accelerate
#endif

/// What people call their collections: "Recipes", "Home Loan", "Wedding". A collection without a kind of paper to its name is given the
/// one that is closest to it in meaning, found with Sheaf's own reader. No writing model is needed for that.
///
/// The list is Resources/Reader/names.txt: a name, a few words about it, and for some the wider name that is the safer one of the two.
final class CommonNames: @unchecked Sendable {
    static let shared: CommonNames? = {
        guard let r = WordReader.shared, let text = try? String(contentsOf: r.folder.appendingPathComponent("names.txt"), encoding: .utf8) else { return nil }
        return CommonNames(text, reader: r)
    }()

    let names: [String]
    private let wider: [Int: Int]
    private let mean: [Float], table: [Float], dim: Int

    init?(_ text: String, reader: WordReader) {
        let lines = text.split(separator: "\n").compactMap { l -> (String, String, String?)? in
            let p = l.split(separator: "|").map(String.init)
            return p.count >= 2 ? (p[0], p[0] + ". " + p[1], p.count > 2 ? p[2] : nil) : nil
        }
        guard lines.count > 1 else { return nil }
        let v = reader.read(lines.map(\.1))
        let d = reader.dimensions
        var mean = [Float](repeating: 0, count: d)
        for r in v { vDSP_vadd(mean, 1, r, 1, &mean, 1, vDSP_Length(d)) }
        var by = Float(v.count)
        vDSP_vsdiv(mean, 1, &by, &mean, 1, vDSP_Length(d))
        let row = Dictionary(lines.enumerated().map { ($1.0, $0) }, uniquingKeysWith: { a, _ in a })
        wider = Dictionary(uniqueKeysWithValues: lines.enumerated().compactMap { i, l in l.2.flatMap { row[$0] }.map { (i, $0) } })
        names = lines.map(\.0); dim = d; self.mean = mean
        table = v.flatMap { CommonNames.apart($0, mean) }
    }
    /// What is special about it: without what all the names have in common.
    private static func apart(_ v: [Float], _ mean: [Float]) -> [Float] {
        var o = [Float](repeating: 0, count: v.count)
        vDSP_vsub(mean, 1, v, 1, &o, 1, vDSP_Length(v.count))
        return VectorMath.normalize(o)
    }

    struct Match { let name: String, alike: Float, share: Float }
    /// The name closest to these files together, how close it is, and for how many of them it is among the five closest.
    func closest(to files: [[Float]]) -> Match? {
        let files = files.filter { $0.count == dim }
        guard !files.isEmpty else { return nil }
        func scores(_ v: [Float]) -> [Float] {
            var out = [Float](repeating: 0, count: names.count)
            vDSP_mmul(table, 1, CommonNames.apart(v, mean), 1, &out, 1, vDSP_Length(names.count), 1, vDSP_Length(dim))
            return out
        }
        let all = scores(VectorMath.mean(files))
        guard var best = all.indices.max(by: { all[$0] < all[$1] }) else { return nil }
        // "Tea" for a pile of recipes with one for masala chai: the wider name when it fits nearly as well.
        if let w = wider[best], all[w] > all[best] - 0.1 { best = w }
        let near = files.filter { f in let s = scores(f), own = s[best]; return s.reduce(0) { $0 + ($1 > own ? 1 : 0) } < 5 }.count
        return Match(name: names[best], alike: all[best], share: Float(near) / Float(files.count))
    }
}

extension ClusterEngine {
    /// The common name that fits these files, when one surely does. `loosely` is for files that would have no name of their own at all.
    func commonName(members: [FileRecord], loosely: Bool = false) -> String? {
        guard ai.readsByItself, ProcessInfo.processInfo.environment["SHEAF_COMMON_NAMES"] != "0", let list = CommonNames.shared, members.count > 1 else { return nil }
        // Nothing was read inside a picture without words or an archive: only their names, which say little.
        let vectors = store.vectors(of: members.filter { $0.extractMethod != "metadata" }.map(\.id))
        guard vectors.count * 2 >= members.count, let m = list.closest(to: vectors) else { return nil }
        return m.alike >= (loosely ? 0.42 : 0.47) && m.share >= (loosely ? 0.5 : 0.6) ? m.name : nil
    }
}
extension Store {
    func vectors(of ids: [Int64]) -> [[Float]] {
        guard !ids.isEmpty else { return [] }
        return ((try? db.query("SELECT vector FROM files WHERE vector IS NOT NULL AND id IN (\(ids.prefix(60).map(String.init).joined(separator: ",")))")) ?? [])
            .compactMap { $0["vector"].data.map(VectorMath.decode) }.filter { !$0.isEmpty }
    }
}
