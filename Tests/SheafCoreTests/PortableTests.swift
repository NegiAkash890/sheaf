#if PORTABLE
import Foundation
import Testing
@testable import SheafCore

/// What stands in for Apple's libraries where they are not.
@Suite struct PortableTests {
    private func bytes(_ hex: String) -> [UInt8] { stride(from: 0, to: hex.count, by: 2).map { i in UInt8(hex.dropFirst(i).prefix(2), radix: 16)! } }

    @Test func sentencesWithoutTheSystem() {
        let t = "Dr. Rao signed it. Did she? Yes! The rent is Rs. 9.50 a day, e.g. on Monday. J. Kapoor paid"
        let got = PassageLinker.plainSentences(t)
        #expect(got == ["Dr. Rao signed it. ", "Did she? ", "Yes! ", "The rent is Rs. 9.50 a day, e.g. on Monday. ", "J. Kapoor paid"])
        #expect(got.joined() == t)
        #expect(PassageLinker.plainSentences("").isEmpty)
    }

    @Test func fingerprints() {
        func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }
        #expect(hex(SHA256.hash(data: Data())) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(hex(SHA256.hash(data: Data("abc".utf8))) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        var s = SHA256()
        for _ in 0..<1000 { s.update(data: Data("pottery".utf8)) }
        #expect(hex(s.finalize()) == "2143a54e78d049d3eb9b70dc1cdc2dbaf4e12c8292b83d2b960a331e1ebfb2f2")
    }

    @Test func packedFilesAreUnpacked() {
        let text = String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 20) + "Pottery, clay and glaze: 1234567890 äöü", size = text.utf8.count
        for h in ["0bc94855282ccd4cce56482aca2fcf5348cbaf50c82acd2d2856c82f4b2d5228014ae72456552aa4e4a7eb29848c2a1e553caa98da8a03f24b4a528b2a75149273122b1512f35214d28192a9560a8646c626a666e61696060a87971cde76780f00",
                  "0bc94855282ccd4cce56482aca2fcf5348cbaf50c82acd2d2856c82f4b2d5228014ae72456552aa4e4a7eb29848c2a1e553caa98da8a03f24b4a528b2a75149273122b1512f35214d28192a9560a8646c626a666e61696060a87971cde76780f00",
                  "01ae0351fc54686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f672e2054686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f672e2054686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f672e2054686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f672e2054686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f672e2054686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f672e2054686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f672e2054686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f672e2054686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f672e2054686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f672e2054686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f672e2054686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f672e2054686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f672e2054686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f672e2054686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f672e2054686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f672e2054686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f672e2054686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f672e2054686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f672e2054686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f672e20506f74746572792c20636c617920616e6420676c617a653a203132333435363738393020c3a4c3b6c3bc"] {
            let b = bytes(h)
            #expect(Inflate.raw(b, b.count, size: size).map { String(decoding: $0, as: UTF8.self) } == text)
            // Cut short, the wrong size, or rubbish: nothing, and no crash.
            #expect(Inflate.raw(b, b.count / 2, size: size) == nil)
            #expect(Inflate.raw(b, b.count, size: size - 1) == nil)
            for i in stride(from: 0, to: b.count, by: 7) { var c = b; c[i] ^= 0x5A; _ = Inflate.raw(c, c.count, size: size) }
        }
    }

    @Test func officeFilesFromBefore2007AreRead() throws {
        let dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Fixtures/formats")
        func words(_ n: String) -> String { OldOffice.read(dir.appendingPathComponent(n)) ?? "" }
        #expect(words("pottery.doc").hasPrefix("Pottery class with Meghna Iyer\nWeek three is about glazing and firing."))
        #expect(words("orchard.xls") == "Orchard\nTree\tPlanted\tKilos\nMango\t2019\t140\nGuava\t2021\t62\nLemon\t2020\t35\n")
        #expect(words("pump.ppt").hasPrefix("Solar pump for the orchard\nTwo panels of 330 watts"))
        #expect(OldOffice.read(dir.appendingPathComponent("pottery.docx")) == nil)
        // Broken ones give nothing, or less, and never stop Sheaf.
        let out = tempDir().appendingPathComponent("broken.doc")
        var seed: UInt64 = 11
        func next(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % n }
        for n in ["pottery.doc", "orchard.xls", "pump.ppt"] {
            let whole = [UInt8](try Data(contentsOf: dir.appendingPathComponent(n)))
            for round in 0..<60 {
                var b = round % 3 == 0 ? Array(whole.prefix(next(whole.count))) : whole
                for _ in 0..<(1 + round) where !b.isEmpty { b[round % 2 == 0 ? next(min(b.count, 2048)) : next(b.count)] = UInt8(next(256)) }
                try Data(b).write(to: out)
                _ = OldOffice.read(out)
            }
        }
    }

    @Test func aPictureOfNothingIsCalledNothing() throws {
        let url = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/Reader/sees.bin"), sight = try #require(Sight(url: url))
        let grey = Data(repeating: 128, count: 224 * 224 * 3), sure = sight.look(grey)
        #expect(sure.count == 1001 && abs(sure.reduce(0, +) - 1) < 0.001)
        #expect(sight.words(for: grey).isEmpty && sight.words(for: Data(count: 5)).isEmpty)
        // A damaged file is turned down, or used without harm.
        let whole = try Data(contentsOf: url), dir = tempDir()
        for (i, bad) in [Data(), Data(whole.prefix(100)), Data(whole.dropLast(3)), Data("NOPE".utf8) + whole.dropFirst(4)].enumerated() {
            let u = dir.appendingPathComponent("\(i).bin")
            try bad.write(to: u)
            #expect(Sight(url: u) == nil)
        }
    }

    @Test func textWithTwoBytesALetterIsRead() {
        // "Unicode" in Notepad.
        let t = "Agenda for the residents meeting\nSuresh Rao reads the minutes, Café Réglé brings tea.\n", dir = tempDir()
        for (name, d) in [("little.txt", Data([0xFF, 0xFE]) + t.data(using: .utf16LittleEndian)!), ("big.txt", Data([0xFE, 0xFF]) + t.data(using: .utf16BigEndian)!)] {
            let u = dir.appendingPathComponent(name)
            try? d.write(to: u)
            #expect(TextExtractor.extract(path: u.path, uti: "public.plain-text", size: Int64(d.count)).text == t.trimmingCharacters(in: .whitespacesAndNewlines), "\(name)")
        }
        let u = dir.appendingPathComponent("not text.txt")
        try? Data([0xFF, 0xFE, 0, 0, 1, 2, 3, 0]).write(to: u)
        #expect(TextExtractor.extract(path: u.path, uti: nil, size: 8).text.isEmpty)
    }

    @Test func richTextLosesOnlyItsMarks() {
        let r = #"{\rtf1\ansi{\fonttbl{\f0 Helvetica;}}{\colortbl;\red0\green0\blue0;}{\*\generator Riched20;}\f0\fs24 Rent agreement\par Between \b Suresh Rao\b0  and Riya\'92s caf\u233 ?\tab 12\\3\par}"#
        #expect(RichText.plain(Data(r.utf8)) == "Rent agreement\nBetween Suresh Rao and Riya’s café\t12\\3\n")
        #expect(RichText.plain(Data("no".utf8)) == nil)
    }

    @Test func theSumsAreRight() {
        func some(_ n: Int, _ seed: Int) -> [Float] { (0..<n).map { Float(($0 * 7919 + seed * 104_729) % 2003) / 1001 - 1 } }
        for n in [1, 7, 8, 31, 256, 384, 1000] {
            let a = some(n, 1), b = some(n, 2)
            #expect(abs(VectorMath.dot(a, b) - zip(a, b).reduce(0) { $0 + $1.0 * $1.1 }) < 1e-2)
            var d = [Float](repeating: 0, count: n)
            vDSP_vsub(a, 1, b, 1, &d, 1, UInt(n))
            #expect(zip(d, zip(a, b)).allSatisfy { abs($0 - ($1.1 - $1.0)) < 1e-6 })
        }
        for (m, n, k) in [(1, 1, 1), (5, 17, 9), (13, 40, 33)] {
            let a = some(m * k, 3), b = some(n * k, 4)
            var c = [Float](repeating: 0, count: m * n)
            cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, Int32(m), Int32(n), Int32(k), 2, a, Int32(k), b, Int32(k), 0, &c, Int32(n))
            for i in 0..<m { for j in 0..<n { #expect(abs(c[i * n + j] - 2 * (0..<k).reduce(0) { $0 + a[i * k + $1] * b[j * k + $1] }) < 1e-3) } }
        }
    }

    @Test func namesAreFoundWithoutApple() {
        let t = "Dear Riya,\n\nSuresh Rao from Harbour Bank will visit Pune on Friday. Ask Dr. Mensah about the X-ray.\nMeera: can Kabir's sister come to Goa?\nMeera: yes. The Clay and the Glaze are in Kovalam."
        let n = NameTags.names(t)
        func all(_ k: String) -> Set<String> { Set(n.filter { $0.type == k }.map(\.name)) }
        #expect(all("person") == ["Riya", "Suresh Rao", "Mensah", "Meera", "Kabir"])
        #expect(all("organisation").contains("Harbour Bank"))
        #expect(all("place") == ["Pune", "Goa", "Kovalam"])
        #expect(NameTags.names("").isEmpty)
        // A part of a place, and a thing with a letter for its kind, are nobody.
        #expect(!NameTags.names("The hotel is in North Goa.\nThe new router is a Link Archer C and it is fast.").contains { $0.type == "person" })
        #expect(SemanticSearch.words("Find the rent agreement that Riya signed in March 2024") == ["rent", "agreement", "riya", "signed", "march", "2024"])
    }
}
#endif
