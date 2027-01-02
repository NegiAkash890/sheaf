import Foundation
import Testing
@testable import SheafCore

/// The core as a window that is not written in Swift meets it: lines in, lines out.
@Suite struct ServiceTests {
    private final class Heard: @unchecked Sendable {
        private let lock = NSLock(); private var lines: [String] = []
        func add(_ s: String) { lock.lock(); lines.append(s); lock.unlock() }
        var all: [[String: Any]] { lock.lock(); defer { lock.unlock() }; return lines.compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] } }
    }
    private struct Window {
        let store: Store, heard = Heard(), service: LocalService
        init(_ s: Store) {
            store = s; let h = heard
            service = LocalService(store: s, client: { let c = OllamaClient(); c.embedModel = WordReader.name; c.chatModel = "none"; return c }) { h.add($0) }
        }
        func ask(_ id: Int, _ what: String, _ more: [String: Any] = [:]) async throws -> [String: Any] {
            let line = try JSONSerialization.data(withJSONObject: more.merging(["id": id, "do": what]) { a, _ in a })
            await service.handle(String(decoding: line, as: UTF8.self))
            return heard.all.last { $0["id"] as? Int == id } ?? [:]
        }
        func ok(_ id: Int, _ what: String, _ more: [String: Any] = [:]) async throws -> [String: Any] {
            let r = try await ask(id, what, more)
            return try #require(r["ok"] as? [String: Any], "\(what): \(r["error"] ?? "no answer")")
        }
    }

    /// Two files that want one name: the window learns who the other one is, and can put them side by side.
    @Test func whoHasTheNameAlready() async throws {
        let dir = tempDir()
        for d in ["a", "b"] { try FileManager.default.createDirectory(at: dir.appendingPathComponent(d), withIntermediateDirectories: true) }
        write("Glaze recipe with ash, clay and quartz.", dir.appendingPathComponent("a/glaze.txt"))
        write("Glaze recipe with ash, clay and quartz.", dir.appendingPathComponent("b/glaze.txt"))
        let w = Window(makeStore())
        let folder = try #require(try await w.ok(1, "add", ["path": dir.path])["folder"] as? Int)
        _ = try await w.ok(2, "check")
        try w.store.replaceClusters([(label: "Clay", description: "", rationale: "", members: try w.store.files().map { ($0.id, 1) })])
        let plan = try await w.ok(3, "plan", ["folder": folder])
        let moves = (plan["folders"] as? [[String: Any]] ?? []).flatMap { $0["moves"] as? [[String: Any]] ?? [] }
        let second = try #require(moves.first { $0["name"] as? String == "glaze 2.txt" }), other = try #require(second["other"] as? [String: Any])
        #expect(other["move"] as? Int == moves.first { $0["name"] as? String == "glaze.txt" }?["id"] as? Int)
        #expect(other["same"] as? Bool == true && (other["mine"] as? [String: Any])?["file"] as? Int == second["file"] as? Int)
        // Two AIs are asked about files that have something to go on. These have not, so nobody is asked.
        #expect((try await w.ok(4, "compareWriters", ["one": Writer.bigger.model, "two": Writer.light.model])["choices"] as? [Any])?.isEmpty == true)
        #expect(try await w.ask(5, "compareWriters", ["one": "nobody", "two": Writer.light.model])["error"] != nil)
        _ = try await w.ok(6, "suggestName", ["file": second["file"] ?? 0, "name": "Ash glaze"])
        #expect(try w.store.file(Int64(second["file"] as? Int ?? 0))?.suggestedName == "Ash glaze")
    }

    /// The AI that writes names can be switched off again, also when another program on the computer still has one.
    @Test func nobodyWrites() async throws {
        let w = Window(makeStore())
        _ = try await w.ok(1, "chooseWriter", ["model": Writer.light.model])
        _ = try await w.ok(2, "chooseWriter", ["model": AIConfig.nobody])
        #expect(await AIConfig.makeClient(store: w.store).chatModel == AIConfig.nobody)
        #expect(try await w.ok(3, "writers")["chosen"] as? String == "")
        #expect(try await w.ask(4, "betterNames")["error"] != nil)
        #expect(try await w.ask(5, "chooseWriter", ["model": "somebody"])["error"] != nil)
    }

    @Test func aFolderFromAddingToUndo() async throws {
        let dir = tempDir()
        write("Pottery class: bring clay and an apron. Wheel throwing on Monday.", dir.appendingPathComponent("class.txt"))
        write("Glaze recipe for the pottery class: ash, clay and quartz.", dir.appendingPathComponent("glaze.txt"))
        write("Boiler insurance, valid until 14 March 2030. Harbour Bank.", dir.appendingPathComponent("boiler.txt"))
        let w = Window(makeStore())
        let folder = try #require(try await w.ok(1, "add", ["path": dir.path])["folder"] as? Int)
        #expect(try await w.ok(2, "check")["new"] as? Int == 3)
        #expect(w.heard.all.contains { $0["event"] as? String == "reading" && $0["total"] as? Int == 3 })
        let state = try await w.ok(3, "state")
        #expect(state["files"] as? Int == 3 && state["waiting"] as? Int == 0)
        #expect((state["folders"] as? [[String: Any]])?.first?["files"] as? Int == 3)
        let found = try #require(try await w.ok(4, "search", ["text": "glaze"])["files"] as? [[String: Any]])
        #expect(found.first?["name"] as? String == "glaze.txt")
        #expect((try await w.ok(5, "dates")["dates"] as? [[String: Any]])?.first?["name"] as? String == "boiler.txt")

        // A collection, its new name, the plan, one file left out, the move and the way back.
        let ids = Dictionary(uniqueKeysWithValues: try w.store.files().map { ($0.name, $0.id) })
        try w.store.replaceClusters([(label: "Clay", description: "", rationale: "", members: [(ids["class.txt"]!, 1), (ids["glaze.txt"]!, 1), (ids["boiler.txt"]!, 1)])])
        let book = try #require((try await w.ok(6, "state")["collections"] as? [[String: Any]])?.first?["id"] as? Int)
        let named = try await w.ok(7, "rename", ["collection": book, "name": "Pottery"])
        #expect((named["collections"] as? [[String: Any]])?.first?["name"] as? String == "Pottery")
        #expect((try await w.ok(8, "collection", ["collection": book])["files"] as? [Any])?.count == 3)
        let plan = try await w.ok(9, "plan", ["folder": folder]), n = try #require(plan["plan"] as? Int)
        let moves = try #require((plan["folders"] as? [[String: Any]])?.first?["moves"] as? [[String: Any]])
        #expect(moves.count == 3 && FileManager.default.fileExists(atPath: dir.path + "/glaze.txt"))
        let boiler = try #require(moves.first { $0["name"] as? String == "boiler.txt" }?["id"] as? Int)
        _ = try await w.ok(10, "keep", ["plan": n, "moves": [boiler], "on": false])
        #expect(try await w.ok(11, "move", ["plan": n])["moved"] as? Int == 2)
        #expect(FileManager.default.fileExists(atPath: dir.path + "/Pottery/glaze.txt") && FileManager.default.fileExists(atPath: dir.path + "/boiler.txt"))
        let change = try #require((try await w.ok(12, "changes")["changes"] as? [[String: Any]])?.first?["id"] as? Int)
        #expect(try await w.ok(13, "undo", ["change": change])["restored"] as? Int == 2)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { !$0.hasPrefix(".") }.sorted() == ["boiler.txt", "class.txt", "glaze.txt"])

        // Copies to send, asked for by number.
        let made = try await w.ok(14, "makeDispatch", ["name": "Insurance", "in": tempDir().path, "files": [["file": ids["boiler.txt"]!, "name": "Boiler insurance"]]])
        #expect(FileManager.default.fileExists(atPath: (made["path"] as? String ?? "") + "/Boiler insurance.txt"))
    }

    private func numbers(_ r: [String: Any], _ list: String, _ key: String) -> [Int] { (r[list] as? [[String: Any]] ?? []).compactMap { $0[key] as? Int } }

    /// What the screens show beside their lists: numbers, logos, names with their lines, checks, one folder at a time.
    @Test func whatTheScreensShow() async throws {
        let sb = try Sandbox(["clay.txt", "glaze.txt", "kiln.txt", "boat.txt"]), w = Window(sb.store)
        try sb.store.db.run("UPDATE files SET status='indexed', analyzed_at=1")
        try sb.store.replaceClusters([(label: "Goa Trip", description: "Sand and sea", rationale: "", members: [(try sb.id("clay.txt"), 1.0), (try sb.id("glaze.txt"), 1.0), (try sb.id("kiln.txt"), 1.0)])])
        let s = try await w.ok(1, "state"), c = try #require((s["collections"] as? [[String: Any]])?.first), id = try #require(c["id"] as? Int)
        #expect(s["loose"] as? Int == 1 && c["stamp"] as? String == "plane" && c["mine"] as? Bool == false && c["cloth"] as? Int != nil && c["about"] as? String == "Sand and sea")
        #expect(((try await w.ok(2, "loose"))["files"] as? [[String: Any]])?.compactMap { $0["name"] as? String } == ["boat.txt"])
        let changed = try await w.ok(3, "stamp", ["collection": id, "stamp": "palette"])
        #expect((changed["collections"] as? [[String: Any]])?.first?["stamp"] as? String == "palette")

        let o = try await w.ok(4, "overview")
        #expect(o["files"] as? Int == 4 && o["sorted"] as? Int == 3 && (o["months"] as? [Int])?.reduce(0, +) == 4 && (o["newest"] as? [Any])?.count == 4)
        #expect((o["kinds"] as? [[String: Any]])?.compactMap { $0["files"] as? Int }.reduce(0, +) == 4)

        // One folder, and all of them again.
        #expect(try await w.ok(5, "scope", ["folder": Int(sb.root.id)])["files"] as? Int == 4)
        #expect(try await w.ok(6, "scope")["scope"] is NSNull)
        #expect((try await w.ok(7, "checks", ["collection": id])["checks"] as? [Any]) != nil)
        #expect((try await w.ok(8, "life")["entries"] as? [Any])?.count == 4)
        #expect((try await w.ok(9, "names", ["type": "place"])["names"] as? [Any]) != nil)
        #expect((try await w.ok(10, "graph")["alone"] as? [Any]) != nil)
        #expect(try await w.ask(11, "named", ["name": 999_999])["error"] != nil)
    }

    #if PORTABLE
    /// The model that comes with Windows is asked through the window, and a silent one is given up on.
    @Test func theWindowWrites() async throws {
        let m = WindowModel()
        #expect(!m.isReady)
        await #expect(throws: (any Error).self) { try await m.write(system: "s", user: "u", schema: nil, most: 9) }
        m.set(ready: true) { q in m.wrote(q["n"] as? Int ?? 0, "Here it is: {\"name\": \"Pottery\"}") }
        let said = try await m.write(system: "s", user: "u", schema: ["type": "object"], most: 9)
        #expect(WindowModel.object(in: said)?["name"] as? String == "Pottery" && WindowModel.object(in: "no") == nil)
        m.set(ready: true) { _ in }
        await #expect(throws: (any Error).self) { try await m.write(system: "s", user: "u", schema: nil, most: 9, patience: 0.05) }
    }
    #endif

    @Test func aWindowChangesCollectionsAndTakesItBack() async throws {
        let sb = try Sandbox(["clay.txt", "glaze.txt", "kiln.txt", "Old/boat.txt", "Old/Deep/oar.txt"]), w = Window(sb.store)
        try sb.store.db.run("UPDATE files SET status='indexed', analyzed_at=1")
        try sb.store.replaceClusters([(label: "Pottery", description: "", rationale: "", members: [(try sb.id("clay.txt"), 1.0), (try sb.id("glaze.txt"), 1.0), (try sb.id("kiln.txt"), 1.0)]),
                                      (label: "Boats", description: "", rationale: "", members: [(try sb.id("Old/boat.txt"), 1.0), (try sb.id("Old/Deep/oar.txt"), 1.0)])])
        func book(_ n: String) throws -> Int { Int(try #require(try sb.store.clusters().first { $0.label == n }).id) }
        func size(_ n: String) throws -> Int { try sb.store.clusters().first { $0.label == n }?.memberIDs.count ?? 0 }

        // The library as it stands on the disk.
        let top = try await w.ok(1, "library", ["folder": Int(sb.root.id)])
        #expect((top["folders"] as? [[String: Any]])?.compactMap { $0["name"] as? String } == ["Old"] && (top["files"] as? [Any])?.count == 3)
        #expect(((top["folders"] as? [[String: Any]])?.first?["files"] as? Int) == 2)
        #expect((try await w.ok(2, "library", ["folder": Int(sb.root.id), "in": ["Old", "Deep"]])["files"] as? [Any])?.count == 1)
        #expect(try await w.ok(3, "place", ["folder": Int(sb.root.id), "in": ["Old"]])["path"] as? String == sb.dir.path + "/Old")
        #expect(try await w.ask(4, "place", ["folder": Int(sb.root.id), "in": [".."]])["error"] != nil)

        // Files go to another collection, and back again.
        var r = try await w.ok(5, "moveTo", ["files": [Int(try sb.id("kiln.txt"))], "collection": try book("Boats")])
        #expect(try size("Boats") == 3 && size("Pottery") == 2)
        _ = try await w.ok(6, "takeBack", ["before": try #require(r["before"] as? Int)])
        #expect(try size("Boats") == 2 && size("Pottery") == 3)
        r = try await w.ok(7, "merge", ["collection": try book("Boats"), "into": try book("Pottery")])
        #expect(try size("Pottery") == 5 && size("Boats") == 0)
        _ = try await w.ok(8, "takeBack", ["before": try #require(r["before"] as? Int)])
        _ = try await w.ok(9, "newCollection", ["files": [Int(try sb.id("clay.txt")), Int(try sb.id("glaze.txt"))], "name": "Orchard"])
        #expect(try size("Orchard") == 2)

        // Chapters of one's own.
        _ = try await w.ok(10, "newChapter", ["collection": try book("Boats"), "path": [String](), "name": "Repairs", "files": [Int(try sb.id("Old/boat.txt"))]])
        let c = try #require(try await w.ok(11, "contents", ["collection": try book("Boats")])["chapters"] as? [[String: Any]])
        #expect(c.contains { $0["title"] as? String == "Repairs" && $0["total"] as? Int == 1 && $0["own"] as? Bool == true })

        for (i, q) in ["questions", "graph", "numbers", "settings", "usual", "names"].enumerated() { _ = try await w.ok(20 + i, q) }
        for (i, q) in ["copies", "canvas", "gather"].enumerated() { _ = try await w.ok(30 + i, q, ["collection": try book("Boats")]) }
        _ = try await w.ok(40, "about", ["file": Int(try sb.id("clay.txt"))])

        // Other names, and the old ones back.
        let named = try await w.ok(41, "renameFiles", ["names": [["file": Int(try sb.id("clay.txt")), "name": "Clay order"]]])
        #expect(named["renamed"] as? Int == 1 && sb.tree().contains("Clay order.txt"))
        let change = try #require((named["changes"] as? [Int])?.first)
        #expect((try await w.ok(42, "change", ["change": change])["files"] as? [Any])?.count == 1)
        _ = try await w.ok(43, "undo", ["change": change])
        #expect(sb.tree().contains("clay.txt"))

        // What is left out is said, and kept.
        #expect(try await w.ok(44, "leaveOut", ["folders": [sb.dir.path + "/Old"], "types": [".DMG", "zip"]])["types"] as? [String] == ["dmg", "zip"])
        #expect(try await w.ok(45, "set", ["key": "code", "on": false])["code"] as? Bool == false)
    }

    /// On Windows Swift's library ends the whole program at a file of 2 to 4 GB. These hold nothing, so they take no time to make.
    @Test func veryLargeFilesAreMetLikeAnyOther() throws {
        let dir = tempDir(), sizes: [String: Int64] = ["letter.txt": 5, "film.mp4": 3 << 30, "disc.iso": 5 << 30]
        defer { try? FileManager.default.removeItem(at: dir) }
        for (n, size) in sizes {
            write("hello", dir.appendingPathComponent(n))
            if size > 5 { let h = try FileHandle(forWritingTo: dir.appendingPathComponent(n)); try h.truncate(atOffset: UInt64(size)); try h.close() }
        }
        let s = makeStore(), root = try #require(try s.root(try s.addRoot(path: dir.path)))
        let r = try Scanner(store: s).scan(root: root)
        #expect(r.added == 3 && r.unreadableFolders == 0)
        let known = try s.knownFiles(sizes.keys.map { URL(fileURLWithPath: root.path).appendingPathComponent($0).standardizedFileURL.path })
        #expect(Set(known.values.map(\.size)) == Set(sizes.values))
        #expect(try Scanner(store: s).scan(root: root).unchanged == 3)
    }

    #if os(Windows)
    @Test func whatWindowsSaysOfAFile() throws {
        let dir = tempDir(), at = dir.appendingPathComponent("letter.txt")
        write("hello", at)
        let f = try #require(WindowsRules.facts(at.path)), a = try FileManager.default.attributesOfItem(atPath: at.path)
        #expect(!f.isFolder && !f.isLink && f.size == 5)
        #expect(abs(f.changed - ((a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)) < 0.001)       // or every file of a library would count as changed
        #expect(WindowsRules.facts(dir.path)?.isFolder == true && WindowsRules.facts(dir.path + "/none.txt") == nil)
        #expect(WindowsRules.disk(at.path) != nil && WindowsRules.disk(at.path) == WindowsRules.disk(dir.path))
        // The folder as a whole says the same of each.
        write("मसाला", dir.appendingPathComponent("मसाला डोसा.txt")); write("x", dir.appendingPathComponent("more/note.md"))
        let all = try #require(WindowsRules.folder(dir.path))
        #expect(Set(all.map(\.name)) == ["letter.txt", "मसाला डोसा.txt", "more"])
        for one in all {
            let f = try #require(WindowsRules.facts(dir.path + "/" + one.name))
            #expect(one.facts.isFolder == f.isFolder && one.facts.born == f.born && (f.isFolder || (one.facts.size == f.size && one.facts.changed == f.changed)))
        }
        #expect(WindowsRules.folder(dir.path + "/none") == nil)
    }
    @Test func theRecycleBinAndBack() throws {
        let sb = try Sandbox(["letter.txt", "bill.txt"]), op = FileOperator(store: sb.store)
        let r = try op.trash(fileIDs: [try sb.id("letter.txt")])
        #expect(r.trashed == 1 && r.problems.isEmpty && sb.tree() == ["bill.txt"])
        let entry = try #require(try sb.store.journal(txID: r.txID).first)
        #expect(entry.dst.contains("$Recycle.Bin/S-1-") && entry.dst.contains("/$R"))
        #expect(op.canPutBack(entry))
        #expect(try op.rollback(txID: r.txID).restored == 1 && sb.tree() == ["bill.txt", "letter.txt"])
        #expect(try String(contentsOfFile: sb.dir.path + "/letter.txt", encoding: .utf8) == "content of letter.txt")
    }
    @Test func aFolderTellsWhenSomethingChanges() async throws {
        let dir = tempDir(), heard = DispatchSemaphore(value: 0)
        WindowsRules.watch(dir.path) { heard.signal() }
        try await Task.sleep(nanoseconds: 500_000_000)
        write("new", dir.appendingPathComponent("In/new.txt"))
        let told = await withCheckedContinuation { c in DispatchQueue.global().async { c.resume(returning: heard.wait(timeout: .now() + 10) == .success) } }
        #expect(told)
    }
    #endif

    @Test func whatCannotBeDoneIsSaidInWords() async throws {
        let w = Window(makeStore())
        for (what, more) in [("add", ["path": "/no/such/folder"]), ("collection", ["collection": 99]), ("file", ["file": 99]), ("file", [:]), ("plan", ["folder": 9]), ("move", ["plan": 9]),
                             ("search", ["text": "  "]), ("fly", [:]), ("makeDispatch", ["name": "x", "in": "/tmp", "files": [["file": 99]]])] as [(String, [String: Any])] {
            let said = try await w.ask(1, what, more)
            #expect((said["error"] as? String)?.isEmpty == false && said["ok"] == nil, "\(what)")
        }
        await w.service.handle("not json")
        #expect(w.heard.all.last?["event"] as? String == "unread")
    }
}

@Suite struct WindowsRulesTests {
    @Test func names() {
        for (raw, good) in [("CON", "_CON"), ("nul.txt", "_nul.txt"), ("com1.tar.gz", "_com1.tar.gz"), ("Console", "Console"), ("Com10", "Com10"), ("Trip.", "Trip"), ("Trip . ", "Trip"), ("aux ", "_aux"), ("Riya's notes.pdf", "Riya's notes.pdf")] {
            #expect(WindowsRules.name(raw) == good)
        }
    }
    @Test func aWholeDrive() {
        #expect(RootFolder(id: 1, path: "D:/").name == "D:" && RootFolder(id: 1, path: "C:/Users/riya/Papers").name == "Papers")
        #expect(PathSafety.inside("D:/") == "D:/" && PathSafety.inside("D:/Papers") == "D:/Papers/")
        #expect(WindowsRules.isOfWindows("C:/Windows") && WindowsRules.isOfWindows("c:/program files (x86)") && !WindowsRules.isOfWindows("C:/Users") && !WindowsRules.isOfWindows("C:/Users/Windows"))
    }
    @Test func paths() {
        for (raw, good) in [("C:\\Users\\riya\\Downloads\\", "C:/Users/riya/Downloads"), ("c:/Users//riya", "C:/Users/riya"), ("C:\\", "C:/"), ("\\\\nas\\papers\\", "//nas/papers"), ("\\\\?\\C:\\Long\\a.txt", "C:/Long/a.txt"), ("\\\\?\\UNC\\nas\\papers", "//nas/papers")] {
            #expect(WindowsRules.path(raw) == good)
        }
        #expect(!WindowsRules.tooLong("C:/" + String(repeating: "a", count: 256)) && WindowsRules.tooLong("C:/" + String(repeating: "a", count: 257)))
        #expect(WindowsRules.tooLong("C:/" + String(repeating: "a", count: 245), folder: true))
    }
    @Test func whereADownloadCameFrom() {
        let stamp = "[ZoneTransfer]\r\nZoneId=3\r\nReferrerUrl=https://mail.google.com/\r\nHostUrl=https://mail-attachment.googleusercontent.com/a?b=c\r\n"
        #expect(WindowsRules.addresses(inStamp: stamp) == ["https://mail.google.com/", "https://mail-attachment.googleusercontent.com/a?b=c"])
        #expect(SourceTag.name(fromURLs: WindowsRules.addresses(inStamp: stamp)) == "Gmail")
        #expect(WindowsRules.addresses(inStamp: "[ZoneTransfer]\nZoneId=3\nHostUrl=about:internet").isEmpty)
    }
}
