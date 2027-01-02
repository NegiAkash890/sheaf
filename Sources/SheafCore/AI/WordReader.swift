import Foundation
#if !PORTABLE
import Accelerate
#endif

/// Sheaf's own reader: it says what a text is about without any AI being installed or running.
///
/// It has two halves. One is a small language model (see SmallModel). The other, here, is a table with a few numbers for each of some
/// 60,000 words: a text is the sum of its words, which takes microseconds. The numbers were learned from EmbeddingGemma 2 (Apache 2.0) reading made-up papers and
/// dictionary entries, so words that mean the same point the same way. Words it does not know count too: each gets numbers of its
/// own, always the same, so two files that share "Kitebase" are still drawn together.
///
/// The file is used as it lies on the disk: nothing is loaded or built when Sheaf opens.
///   "SHWR", version, dimensions, words, slots, strange, common, 0 (4 bytes each), then: slots × (hash, row + 1), a scale per word (Float), the numbers, two to a byte:
/// -7 to 7, which was found to read as well as -127 to 127 does and takes half the room.
public final class WordReader: @unchecked Sendable {
    /// What stands for this reader where the name of a model does. The number goes up when the table changes: files are then read again.
    public static let name = "sheaf-reader-1"
    public static func isBuiltIn(_ model: String) -> Bool { model.hasPrefix("sheaf-reader") }

    public let dimensions: Int
    /// Where its files lie.
    let folder: URL
    let words: Int
    private let data: Data
    private let slots: Int
    private let slotsAt: Int, scalesAt: Int, rowsAt: Int
    /// How much a word that is not in the table counts, beside those that are.
    private let strange: Float
    /// What any two texts have in common, whatever they say. It puts how alike two texts are on the same scale as EmbeddingGemma does,
    /// so that everything in Sheaf that asks "alike enough?" means the same thing with either of them. Kept in the last number.
    private let common: Float

    /// The small language model that reads along (see SmallModel). Without it the table still reads by itself.
    public private(set) var model: SmallModel?

    /// The reader that comes with Sheaf. Nil only when its table is missing from the app.
    public static let shared: WordReader? = {
        let env = ProcessInfo.processInfo.environment["SHEAF_READER"].map { [URL(fileURLWithPath: $0)] } ?? []
        let beside = Bundle.main.resourceURL.map { [$0.appendingPathComponent("Reader/words.bin")] } ?? []
        // Built from source and started from the package folder, or tested.
        let here = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/Reader/words.bin")
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Reader/words.bin")
        return (env + beside + [here, source]).lazy.compactMap { WordReader(url: $0) }.first
    }()

    public init?(url: URL) {
        guard let d = try? Data(contentsOf: url, options: .alwaysMapped), d.count > 32, d.prefix(4) == Data("SHWR".utf8) else { return nil }
        func number(_ i: Int) -> Int { Int(d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4 + i * 4, as: UInt32.self) }) }
        // As in SmallModel: a damaged file must be turned down, not multiplied.
        guard number(0) == 2, number(1) < 1 << 16, number(2) < 1 << 28, number(3) < 1 << 28 else { return nil }
        folder = url.deletingLastPathComponent()
        dimensions = number(1); words = number(2); slots = number(3)
        strange = d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 20, as: Float.self) }
        common = d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 24, as: Float.self) }
        slotsAt = 32; scalesAt = slotsAt + slots * 8; rowsAt = scalesAt + words * 4
        guard common >= 0, common < 1, dimensions > 4, dimensions % 2 == 0, dimensions % 4 == 0, slots > 0, slots & (slots - 1) == 0, d.count >= rowsAt + words * dimensions / 2 else { return nil }
        data = d
        if let m = SmallModel(url: url.deletingLastPathComponent().appendingPathComponent("model.bin")), m.out == dimensions, ProcessInfo.processInfo.environment["SHEAF_READER_ALONE"] != "1" { model = m }
    }

    // MARK: Words

    static func hash(_ w: UnsafeBufferPointer<UInt8>) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in w { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return h
    }

    private func row(_ w: UnsafeBufferPointer<UInt8>, _ base: UnsafeRawPointer) -> Int? {
        let h = WordReader.hash(w), check = UInt32(truncatingIfNeeded: h >> 32)
        var i = Int(truncatingIfNeeded: h) & (slots - 1)
        while true {
            let at = slotsAt + i * 8
            let r = base.loadUnaligned(fromByteOffset: at + 4, as: UInt32.self)
            if r == 0 { return nil }
            if base.loadUnaligned(fromByteOffset: at, as: UInt32.self) == check { return Int(r) - 1 }
            i = (i + 1) & (slots - 1)
        }
    }

    private static let endings: [(cut: [UInt8], add: [UInt8])] = [("'s", ""), ("ies", "y"), ("es", ""), ("s", ""), ("ing", ""), ("ing", "e"), ("ed", ""), ("ed", "e"), ("ly", "")]
        .map { (Array($0.0.utf8), Array($0.1.utf8)) }

    /// The word itself, or the form of it that the table has.
    private func find(_ word: inout [UInt8], _ base: UnsafeRawPointer) -> Int? {
        if let r = word.withUnsafeBufferPointer({ row($0, base) }) { return r }
        for e in WordReader.endings where word.count - e.cut.count >= 3 && word.suffix(e.cut.count).elementsEqual(e.cut) {
            var stem = Array(word.dropLast(e.cut.count)); stem += e.add
            if let r = stem.withUnsafeBufferPointer({ row($0, base) }) { return r }
        }
        return nil
    }

    /// Calls `each` with every word of a text, in small letters. "RentAgreement_2024" is "rent" and "agreement".
    static func eachWord(_ text: String, _ each: (inout [UInt8]) -> Void) {
        var word: [UInt8] = []
        word.reserveCapacity(32)
        var lowerBefore = false
        func end() { if word.count > 1 { each(&word) }; word.removeAll(keepingCapacity: true); lowerBefore = false }
        var t = text
        t.withUTF8 { b in
            var i = 0
            while i < b.count {
                let c = b[i]
                if c >= 97 && c <= 122 { word.append(c); lowerBefore = true; i += 1; continue }
                if c >= 65 && c <= 90 { if lowerBefore { end() }; word.append(c + 32); lowerBefore = false; i += 1; continue }
                if c < 128 { end(); i += 1; continue }
                // Another script, or a letter with an accent. A dash or a curly quote ends the word like any other mark.
                let n = c >= 0xF0 ? 4 : c >= 0xE0 ? 3 : 2
                let end4 = min(b.count, i + n)
                let s = String(decoding: b[i..<end4], as: UTF8.self)
                if let u = s.unicodeScalars.first, u.properties.isAlphabetic || u.properties.generalCategory == .nonspacingMark || u.properties.generalCategory == .spacingMark {
                    if lowerBefore, u.properties.isUppercase { end() }
                    word.append(contentsOf: s.lowercased().utf8); lowerBefore = !u.properties.isUppercase
                } else { end() }
                i = end4
            }
        }
        end()
    }

    // MARK: Texts

    /// The two numbers that each byte stands for.
    private static let pairs: [SIMD2<Float>] = (0..<256).map { SIMD2(Float($0 & 15) - 8, Float($0 >> 4) - 8) }

    /// What a text is about, as one vector of length 1. A text without words gets one that is close to nothing in particular.
    public func read(_ text: String) -> [Float] { read([text])[0] }

    /// The words of a text added up, one long, with nothing in the last number. All zeros when there are none.
    private func added(_ text: String) -> [Float] {
        var sum = [Float](repeating: 0, count: dimensions)
        var seen: [Int: Float] = [:], other: [UInt64: Float] = [:]
        data.withUnsafeBytes { raw in
            let base = raw.baseAddress!
            WordReader.eachWord(text) { w in
                if let r = find(&w, base) { seen[r, default: 0] += 1 }
                else { other[w.withUnsafeBufferPointer { WordReader.hash($0) }, default: 0] += 1 }
            }
            let half = dimensions / 2
            WordReader.pairs.withUnsafeBufferPointer { pairs in
                sum.withUnsafeMutableBytes { bytes in
                    let sum = bytes.bindMemory(to: SIMD2<Float>.self)
                    for (r, times) in seen.sorted(by: { $0.key < $1.key }) {
                        let row = (base + rowsAt + r * half).assumingMemoryBound(to: UInt8.self)
                        let s = base.loadUnaligned(fromByteOffset: scalesAt + r * 4, as: Float.self) * (1 + log(times))
                        for i in 0..<half { sum[i] += pairs[Int(row[i])] * s }
                    }
                }
            }
        }
        let each = strange / Float(dimensions).squareRoot()
        for (h, times) in other.sorted(by: { $0.key < $1.key }) {
            let s = each * (1 + log(times))
            var x = h
            var i = 0
            while i < dimensions {
                // SplitMix64: sixty-four signs at a time.
                x = x &+ 0x9E3779B97F4A7C15
                var z = x
                z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
                z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
                z ^= z >> 31
                for _ in 0..<min(64, dimensions - i) { sum[i] += z & 1 == 1 ? s : -s; z >>= 1; i += 1 }
            }
        }
        sum[dimensions - 1] = 0
        return VectorMath.normalize(sum)
    }

    /// Puts what the words say and what the model says together.
    private func finish(_ words: [Float], _ said: [Float]?) -> [Float] {
        var sum = words
        if let said, let model { var s = model.share; vDSP_vsma(said, 1, &s, words, 1, &sum, 1, vDSP_Length(dimensions)); sum[dimensions - 1] = 0 }
        var size: Float = 0
        vDSP_svesq(sum, 1, &size, vDSP_Length(dimensions))
        guard size > 0 else { sum[dimensions - 1] = 1; return sum }
        var s = ((1 - common) / size).squareRoot()
        sum.withUnsafeMutableBufferPointer { vDSP_vsmul($0.baseAddress!, 1, &s, $0.baseAddress!, 1, vDSP_Length(dimensions)) }
        sum[dimensions - 1] = common.squareRoot()
        return sum
    }

    /// What the model said of the passages it read last. A file is asked about twice, with its name for a search and without it for its
    /// collection; the name counts among the words, so the model needs to read each passage only once.
    private var lately: [String: [Float]] = [:]
    private let lock = NSLock()
    private func said(of texts: [String]) -> [[Float]]? {
        guard let model else { return nil }
        lock.lock(); let known = texts.map { lately[$0] }; lock.unlock()
        let new = texts.indices.filter { known[$0] == nil }
        guard !new.isEmpty else { return known.map { $0! } }
        let read = model.read(new.map { texts[$0] })
        var out = known
        for (i, v) in zip(new, read) { out[i] = v }
        // Questions are not kept: they are asked once.
        if texts.count > 1 {
            lock.lock()
            if lately.count + new.count > 6000 { lately = [:] }
            for (i, v) in zip(new, read) { lately[texts[i]] = v }
            lock.unlock()
        }
        return out.map { $0! }
    }
    /// Lets go of everything that can be read again.
    public func rest() {
        lock.lock(); lately = [:]; lock.unlock()
        model?.rest()
    }

    /// Several texts at once. A title is what stands over a text: the name of its file, and of its folder.
    public func read(_ texts: [String], titles: [String?]? = nil) -> [[Float]] {
        let whole = titles.map { t in texts.enumerated().map { i, x in (i < t.count ? t[i] : nil).map { $0 + "\n" + x } ?? x } } ?? texts
        let words = allAdded(whole), said = said(of: texts)
        return words.indices.map { i in finish(words[i], words[i].allSatisfy { $0 == 0 } && texts[i].allSatisfy(\.isWhitespace) ? nil : said?[i]) }
    }
    private func allAdded(_ texts: [String]) -> [[Float]] {
        guard texts.count > 8 else { return texts.map { added($0) } }
        var out = [[Float]](repeating: [], count: texts.count)
        out.withUnsafeMutableBufferPointer { p in
            let q = SendableOut(p: p)
            DispatchQueue.concurrentPerform(iterations: (texts.count + 15) / 16) { k in
                for i in (k * 16)..<min(texts.count, k * 16 + 16) { q.p[i] = added(texts[i]) }
            }
        }
        return out
    }
    private struct SendableOut: @unchecked Sendable { let p: UnsafeMutableBufferPointer<[Float]> }
}
