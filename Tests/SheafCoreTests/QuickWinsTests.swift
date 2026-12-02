import Foundation
import Testing
@testable import SheafCore

@Test func quickWinsFindsExactCopiesAndKeepsTheOriginal() throws {
    let dir = tempDir()
    let big = String(repeating: "same bytes ", count: 500)
    write(big, dir.appendingPathComponent("report.pdf"))
    write(big, dir.appendingPathComponent("report (1).pdf"))       // a download copy of it
    write(big, dir.appendingPathComponent("elsewhere/report.pdf")) // a third copy in a subfolder
    write(String(repeating: "other bytes", count: 500), dir.appendingPathComponent("different.pdf")) // same length, different content
    write("x", dir.appendingPathComponent("tiny.txt"))
    let store = makeStore()
    let root = try store.root(try store.addRoot(path: dir.path))!
    _ = try Scanner(store: store).scan(root: root)
    let q = QuickWins.analyse(files: try store.files(), apps: [])
    #expect(q.duplicates.count == 1)
    let set = q.duplicates[0]
    #expect(set.extras.count == 2)
    #expect(!set.keep.name.contains("(1)"))
    #expect(set.extras.contains { $0.name == "report (1).pdf" })
    #expect(!q.trashIDs.contains(set.keep.id))
    #expect(q.reclaimableBytes == Int64(big.utf8.count * 2))
}

@Test func quickWinsFlagsInstallersOnlyForInstalledApps() throws {
    let dir = tempDir()
    write("a", dir.appendingPathComponent("Firefox 128.0.dmg"))
    write("bb", dir.appendingPathComponent("Spotify-installer.pkg"))
    write("ccc", dir.appendingPathComponent("notes.dmg"))
    let store = makeStore()
    let root = try store.root(try store.addRoot(path: dir.path))!
    _ = try Scanner(store: store).scan(root: root)
    let q = QuickWins.analyse(files: try store.files(), apps: ["Firefox", "Slack"])
    #expect(q.installers.map(\.file.name) == ["Firefox 128.0.dmg"])
    #expect(q.installers[0].app == "Firefox")
}
