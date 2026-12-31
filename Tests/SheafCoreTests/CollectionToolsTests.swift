import Foundation
import Testing
#if canImport(ImageIO)
import CoreGraphics
import ImageIO
#endif
@testable import SheafCore

/// Inside one collection: the arrow keys, copies, better names, and a folder of all of it.
@Suite struct CollectionToolsTests {
    @Test func arrowKeysGoTheWayTheyPoint() {
        // Two parts of a page, two files across:  1 2 / 3 4 / 5   and   6 7 / 8
        let page: [[Int64]] = [[1, 2, 3, 4, 5], [], [6, 7, 8]]
        func go(_ id: Int64, _ k: GridSteps.Key, _ columns: Int = 2) -> Int64? { GridSteps.next(from: id, k, in: page, columns: columns) }
        #expect(go(1, .right) == 2 && go(2, .right) == 3 && go(5, .right) == 6 && go(8, .right) == nil)
        #expect(go(2, .left) == 1 && go(6, .left) == 5 && go(1, .left) == nil)
        #expect(go(1, .down) == 3 && go(3, .down) == 5 && go(4, .down) == 5 && go(5, .down) == 6 && go(7, .down) == 8 && go(8, .down) == nil)
        #expect(go(8, .up) == 6 && go(7, .up) == 5 && go(6, .up) == 5 && go(4, .up) == 2 && go(2, .up) == nil)
        // One below the other, down and right are the same.
        #expect((1...8).allSatisfy { go(Int64($0), .down, 1) == go(Int64($0), .right, 1) && go(Int64($0), .up, 1) == go(Int64($0), .left, 1) })
        #expect(go(99, .down) == nil && GridSteps.next(from: 1, .down, in: [], columns: 0) == nil)
    }

    @Test func aFolderOfOneCollectionTakesAllOfIt() throws {
        let sb = try Sandbox(["a.txt", "b.txt", "c.txt"]), i = try ["a", "b", "c"].map { try sb.id($0 + ".txt") }
        try sb.store.replaceClusters([("Pottery", "", "", [(i[0], 1), (i[1], 1), (i[2], 0.2)])], tiers: [i[2]: 1])
        let id = try #require(try sb.store.clusters().first).id, o = Organizer(store: sb.store)
        #expect(try sb.store.planOps(o.propose(rootID: sb.root.id, rename: false, onlyGroup: id)).filter(\.approved).count == 3)
        #expect(try sb.store.planOps(o.propose(rootID: sb.root.id, rename: false)).filter(\.approved).count == 2)      // the whole folder at once: as before
    }

    // MARK: Copies

    private func copies(_ files: [(name: String, text: String, hash: String)], looks: [String: Copies.Look] = [:]) throws -> [CopySet] {
        let sb = try Sandbox(files.map(\.name)), all = try sb.store.files()
        let of = Dictionary(uniqueKeysWithValues: files.map { ($0.name, $0) })
        return Copies.find(all, hashes: Dictionary(uniqueKeysWithValues: all.map { ($0.id, of[$0.name]!.hash) }), text: { of[$0.name]!.text }, look: { looks[$0.name] })
    }
    private let letter = "Dear Suresh Rao, the pottery class of this spring starts on Monday 4 May in the old mill by the river. Please bring an apron, a towel and a small sponge. Clay and tools are there for everyone. The kiln is fired twice, in week 3 and in week 8, and the pieces can be taken home a few days later."

    @Test func theSameFileTwiceIsFound() throws {
        let found = try copies([("rent.txt", "short", "A"), ("rent (1).txt", "short", "A"), ("rent copy.txt", "short", "A"), ("other.txt", "short too", "B")])
        #expect(found.count == 1 && found[0].exact)
        #expect(found[0].files.first?.name == "rent.txt")              // the one that does not look like a download copy stays
        #expect(Set(found[0].files.filter { found[0].spare.contains($0.id) }.map(\.name)) == ["rent (1).txt", "rent copy.txt"])
    }

    @Test func nearlyTheSameIsShownButNeverTicked() throws {
        let found = try copies([("letter.txt", letter, "A"), ("letter v2.txt", letter + " Best wishes, Riya", "B"), ("recipe.txt", String(repeating: "flour butter sugar eggs milk vanilla ", count: 12), "C")])
        #expect(found.count == 1 && !found[0].exact && found[0].spare.isEmpty && Set(found[0].files.map(\.name)) == ["letter.txt", "letter v2.txt"])
        // Two payslips have the same words and other numbers.
        func slip(_ month: String, _ a: Int) -> String {
            var t = "Orbit Learning payslip for the month of \(month) 2026."
            for k in 1...20 { let sum = a * k + 7; t += " Allowance of kind \(k) paid to the employee \(sum)." }
            return t
        }
        #expect(try copies([("nov.txt", slip("November", 311), "A"), ("dec.txt", slip("December", 457), "B")]).isEmpty)
        // Too little text to tell.
        #expect(try copies([("a.txt", "To do", "A"), ("b.txt", "To do", "B")]).isEmpty)
    }

    @Test func picturesHaveToLookAndReadTheSame() throws {
        let one = Copies.Look(bits: 0x0F0F_3355_00FF_A5A5, shape: 0.5), near = Copies.Look(bits: 0x0F0F_3355_00FF_A5A4, shape: 0.5), other = Copies.Look(bits: 0xF0F0_CCAA_FF00_5A5A, shape: 0.5)
        #expect(one.isLike(near) && !one.isLike(other) && !one.isLike(Copies.Look(bits: 0x0F0F_3355_00FF_A5A5, shape: 1.6)))
        #expect(!Copies.Look(bits: 0, shape: 1).isLike(Copies.Look(bits: 0, shape: 1)))
        let ride = "Choose your ride\nBike 42\nAuto 81\nCab 140\nPay by cash", pay = "Pay for your ride\nWallet 300\nCard ending 11\nAdd money\nTotal 81"
        #expect(try copies([("a.png", ride, "A"), ("b.png", ride, "B")], looks: ["a.png": one, "b.png": near]).count == 1)
        #expect(try copies([("a.png", ride, "A"), ("b.png", pay, "B")], looks: ["a.png": one, "b.png": near]).isEmpty)        // two screens of one app
        #expect(try copies([("a.jpg", "Shows: bird", "A"), ("b.jpg", "Shows: bird, sky", "B")], looks: ["a.jpg": one, "b.jpg": near]).count == 1)
        #expect(try copies([("a.jpg", "Shows: bird", "A"), ("b.jpg", "Shows: bird", "B")], looks: ["a.jpg": one, "b.jpg": other]).isEmpty)
    }

    #if canImport(ImageIO)
    @Test func aPictureSavedSmallerLooksTheSame() throws {
        let dir = tempDir()
        func draw(_ name: String, _ w: Int, _ h: Int, _ shift: Int) throws -> String {
            let c = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            for y in 0..<8 { for x in 0..<8 {
                let spread: Int = shift * (x + 1) * (y + 3), tone: Int = (x * 37 + y * 53 + spread) % 97
                c.setFillColor(gray: CGFloat(tone) / 97, alpha: 1)
                c.fill(CGRect(x: x * w / 8, y: y * h / 8, width: w / 8 + 1, height: h / 8 + 1))
            } }
            let u = dir.appendingPathComponent(name), out = try #require(CGImageDestinationCreateWithURL(u as CFURL, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(out, try #require(c.makeImage()), nil)
            #expect(CGImageDestinationFinalize(out)); return u.path
        }
        let big = try #require(Copies.Look(path: draw("big.png", 1600, 800, 0))), small = try #require(Copies.Look(path: draw("small.png", 800, 400, 0)))
        let other = try #require(Copies.Look(path: draw("other.png", 1600, 800, 11)))
        #expect(big.isLike(small) && !big.isLike(other))
        #expect(Copies.Look(path: dir.path + "/none.png") == nil)
    }
    #endif

    @Test func copiesThatWereKeptAreNotShownAgain() async throws {
        let dir = tempDir(), s = makeStore()
        for n in ["a.txt", "a copy.txt"] { write(letter, dir.appendingPathComponent(n)) }
        let root = try #require(try s.root(try s.addRoot(path: dir.path)))
        _ = try Scanner(store: s).scan(root: root)
        for f in try s.files() {
            try s.saveIndexed(fileID: f.id, analysis: .init(summary: "", docType: "", topics: [], suggestedName: nil, entities: []), extractMethod: "text",
                              chunks: [(letter, unit([0: 1]))], fileVector: unit([0: 1]), contentHash: Indexer.contentHash(path: f.path, size: f.size))
        }
        let sets = s.copies(among: try s.files())
        #expect(sets.count == 1 && sets[0].exact && sets[0].files[0].name == "a.txt")
        s.keepCopies(sets)
        #expect(s.copies(among: try s.files()).isEmpty)
    }

    // MARK: Names

    @Test func whichNamesSayNothing() {
        for n in ["Screenshot 2026-12-30 at 11.02.31 AM.png", "IMG_4831.HEIC", "Scan 14.pdf", "untitled.txt", "WhatsApp Image 2026-01-02 at 10.11.12.jpeg", "document(3).pdf", "20261230_110231.jpg"] { #expect(ClearerNames.saysNothing(n), "\(n)") }
        for n in ["Rapid ride home.png", "resume.pdf", "Riya Kapoor.jpg", "clay order.txt", "राजमा.txt"] { #expect(!ClearerNames.saysNothing(n), "\(n)") }
    }

    @Test func aScreenIsNamedAfterItsHeading() {
        #expect(ClearerNames.heading("9:41\n5G 87%\nBack\nChoose Your Ride\nBike Rs 42\nAuto Rs 81\nCab Rs 140") == "Choose Your Ride")
        #expect(ClearerNames.heading("Finder File Edit View Go Window Help\nhttps://example.com/orders\nPottery Class Orders\n12 orders this week, and three of them are waiting for clay.") == "Pottery Class Orders")
        #expect(ClearerNames.heading("9:41\n87%\nSearch\nhttps://example.com") == nil)
        #expect(ClearerNames.heading("Shows: bird, sky") == nil && ClearerNames.heading("") == nil)
    }

    @Test func screenshotsGetNamesAndTheirOldOnesBack() async throws {
        let shots = ["Screenshot 2026-12-30 at 11.01.png", "Screenshot 2026-12-30 at 11.02.png", "Screenshot 2026-12-30 at 11.03.png", "Screenshot 2026-12-30 at 11.04.png"]
        let sb = try Sandbox(shots + ["Booking Details.png"]), s = sb.store
        let said = ["9:41\nChoose Your Ride\nBike Rs 42", "9:43\nBooking Details\nRider on the way", "9:41\nChoose Your Ride\nAuto Rs 81", "12\n34"]
        for (i, n) in shots.enumerated() {
            try s.saveIndexed(fileID: try sb.id(n), analysis: .init(summary: "", docType: "", topics: [], suggestedName: nil, entities: []), extractMethod: "vision",
                              chunks: [(said[i], unit([0: 1]))], fileVector: unit([0: 1]))
            try s.db.run("UPDATE files SET ctime=?, mtime=mtime WHERE name=?", [.double(1000 + Double(i)), .text(n)])
        }
        let waiting = ClearerNames.waiting(try s.files())
        #expect(Set(waiting.map(\.name)) == Set(shots))
        let ideas = await ClearerNames(store: s).ideas(for: waiting, label: "Ride Study", ai: nil)
        #expect(ideas.map(\.oldName) == shots)
        #expect(ideas.map(\.name) == ["Choose Your Ride", "Booking Details", "Choose Your Ride 2", "Ride Study Screen 1"])
        #expect(ideas.map(\.told) == [true, true, true, false])

        let before = sb.tree(), op = FileOperator(store: s)
        let r = try op.rename(ideas.map { ($0.id, $0.name) })
        #expect(r.count == 1 && r[0].moved == 4 && r[0].skipped.isEmpty)
        // The name of another file is never taken.
        #expect(sb.tree() == ["Booking Details 2.png", "Booking Details.png", "Choose Your Ride 2.png", "Choose Your Ride.png", "Ride Study Screen 1.png"])
        #expect(try s.followKeptFolders() == false)                 // another name is not a folder somebody filled
        #expect(try op.rollback(txID: r[0].txID).problems.isEmpty && sb.tree() == before)
        // Nothing to do: nothing is written down.
        #expect(try op.rename([(ideas[0].id, "  "), (ideas[1].id, (shots[1] as NSString).deletingPathExtension)]).isEmpty)
        // Only other capitals, and a name with a stroke in it.
        let one = try sb.id("Booking Details.png"), small = try op.rename([(one, "booking details")])
        #expect(small.first?.moved == 1 && sb.tree().contains("booking details.png"))
        #expect(try op.rollback(txID: try #require(small.first).txID).restored == 1 && sb.tree() == before)
        #expect(try op.rename([(one, "Ride 1/2")]).first?.moved == 1)
        #expect(sb.tree().contains { $0.hasPrefix("Ride 1") })
    }
}
