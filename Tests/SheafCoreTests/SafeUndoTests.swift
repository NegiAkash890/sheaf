import Foundation
import Testing
#if os(Windows)
import WinSDK
#endif
@testable import SheafCore

/// Undo and the Trash when something else happened to the files meanwhile. A file that is not surely the one Sheaf moved is left alone.
@Suite struct SafeUndoTests {
    private let fm = FileManager.default
    private func text(_ p: String) -> String? { try? String(contentsOfFile: p, encoding: .utf8) }
    private func moved(_ files: [String], _ moves: [(String, String)]) throws -> (Sandbox, FileOperator, Int64) {
        let sb = try Sandbox(files), op = FileOperator(store: sb.store)
        return (sb, op, try op.apply(planID: try sb.plan(moves)).txID)
    }
    /// A Trash of its own for a test.
    private func bin(_ op: FileOperator) -> URL {
        let b = tempDir()
        op.trashFolder = b
        op.trashItem = { url in let to = b.appendingPathComponent(url.lastPathComponent); try FileManager.default.moveItem(at: url, to: to); return to }
        return b
    }

    @Test func nothingInAFolderSheafMadeIsDeleted() throws {
        let (sb, op, tx) = try moved(["a.txt"], [("a.txt", "G/a.txt")])
        write("mine", sb.dir.appendingPathComponent("G/.DS_Store/letter.txt"))
        #expect(try op.rollback(txID: tx).restored == 1)
        #expect(text(sb.dir.path + "/G/.DS_Store/letter.txt") == "mine")
        // Finder's own note, a plain file, still does not keep an empty folder.
        let (two, op2, tx2) = try moved(["a.txt"], [("a.txt", "G/a.txt")])
        write("x", two.dir.appendingPathComponent("G/.DS_Store"))
        _ = try op2.rollback(txID: tx2)
        #expect(!fm.fileExists(atPath: two.dir.path + "/G"))
        // And not when there is something beside it.
        let (three, op3, tx3) = try moved(["a.txt"], [("a.txt", "G/a.txt")])
        write("x", three.dir.appendingPathComponent("G/.DS_Store")); write("y", three.dir.appendingPathComponent("G/y.txt"))
        _ = try op3.rollback(txID: tx3)
        #expect(text(three.dir.path + "/G/y.txt") == "y")
    }

    @Test func undoDoesNotFollowALinkOutOfTheFolder() throws {
        let (sb, op, tx) = try moved(["In/a.txt", "b.txt"], [("In/a.txt", "G/a.txt"), ("b.txt", "G/b.txt")]), outside = tempDir().path
        try fm.removeItem(atPath: sb.dir.path + "/In")
        try fm.createSymbolicLink(atPath: sb.dir.path + "/In", withDestinationPath: outside)
        let entry = try #require(try sb.store.journal(txID: tx).first { $0.src.hasSuffix("/In/a.txt") })
        #expect(!op.canPutBack(entry))
        #expect(try op.putBack(txID: tx, entryID: entry.id) == false)
        let r = try op.rollback(txID: tx)
        #expect(r.restored == 1 && r.problems.count == 1)
        #expect(try fm.contentsOfDirectory(atPath: outside).isEmpty)
        #expect(text(sb.dir.path + "/G/a.txt") == "content of In/a.txt")
        #expect(try sb.store.transaction(tx)?.state == "rolled_back_partial")
        // A real folder again: undone after all.
        try fm.removeItem(atPath: sb.dir.path + "/In")
        #expect(try op.rollback(txID: tx).problems.isEmpty && text(sb.dir.path + "/In/a.txt") == "content of In/a.txt")
    }

    @Test func aFolderTakenOutOfSheafCanStillBeUndone() throws {
        let (sb, op, tx) = try moved(["In/a.txt"], [("In/a.txt", "G/a.txt")])
        try sb.store.removeRoot(sb.root.id)
        let r = try op.rollback(txID: tx)
        #expect(r.restored == 1 && r.problems.isEmpty && sb.tree() == ["In", "In/a.txt"])
    }

    #if os(Windows)
    @Test func aFileThatIsOpenElsewhereIsLeftAndTheRestIsMoved() throws {
        let sb = try Sandbox(["letter.txt", "bill.txt"]), op = FileOperator(store: sb.store)
        // As Word holds a document: others may read it, and nothing else.
        let h = (sb.dir.path + "/letter.txt").withCString(encodedAs: UTF16.self) { CreateFileW($0, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ), nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil) }
        let r = try op.apply(planID: try sb.plan([("letter.txt", "G/letter.txt"), ("bill.txt", "G/bill.txt")]))
        #expect(r.moved == 1 && r.skipped.map(\.reason) == ["It is open in another program"])
        #expect(text(sb.dir.path + "/letter.txt") == "content of letter.txt" && text(sb.dir.path + "/G/bill.txt") == "content of bill.txt")
        CloseHandle(h)
        #expect(try op.rollback(txID: r.txID).problems.isEmpty && sb.tree() == ["bill.txt", "letter.txt"])
    }
    @Test func nothingIsMovedOverAnotherFile() throws {
        let sb = try Sandbox(["a.txt", "b.txt"])
        #expect(throws: (any Error).self) { try WindowsRules.move(sb.dir.path + "/a.txt", sb.dir.path + "/b.txt") }
        #expect(text(sb.dir.path + "/a.txt") == "content of a.txt" && text(sb.dir.path + "/b.txt") == "content of b.txt")
    }
    #endif

    @Test func anotherFileInItsNewPlaceStaysThere() throws {
        let (sb, op, tx) = try moved(["a.txt"], [("a.txt", "G/a.txt")]), new = sb.dir.path + "/G/a.txt"
        try fm.moveItem(atPath: new, toPath: sb.dir.path + "/elsewhere.txt")
        untilTheOldFileIsForgotten()
        write("another letter altogether, of another length", URL(fileURLWithPath: new))
        let r = try op.rollback(txID: tx)
        #expect(r.restored == 0 && r.problems.count == 1)
        #expect(text(new)?.hasPrefix("another letter") == true && !fm.fileExists(atPath: sb.dir.path + "/a.txt"))
    }

    @Test func aFileThatWasEditedSinceStillGoesBack() throws {
        let (sb, op, tx) = try moved(["a.txt", "b.txt"], [("a.txt", "G/a.txt"), ("b.txt", "G/b.txt")]), a = URL(fileURLWithPath: sb.dir.path + "/G/a.txt")
        // Written to in place, as a text editor may.
        let h = try FileHandle(forWritingTo: a); h.seekToEndOfFile(); h.write(Data(" and more".utf8)); try h.close()
        // Saved the way Mac apps save: a new file takes the old one's place and keeps the day it was made.
        let b = URL(fileURLWithPath: sb.dir.path + "/G/b.txt"), draft = tempDir().appendingPathComponent("b.txt")
        write("a longer version of b", draft)
        #if os(Windows)
        try fm.removeItem(at: b); try fm.moveItem(at: draft, to: b)
        #else
        _ = try fm.replaceItemAt(b, withItemAt: draft)
        #endif
        let r = try op.rollback(txID: tx)
        #expect(r.restored == 2 && r.problems.isEmpty)
        #expect(text(sb.dir.path + "/a.txt") == "content of a.txt and more" && text(sb.dir.path + "/b.txt") == "a longer version of b")
    }

    @Test func onlyTheFileThatWasShownGoesToTheTrash() throws {
        let sb = try Sandbox(["a.txt"]), op = FileOperator(store: sb.store), b = bin(op), id = try sb.id("a.txt")
        let shown = try #require(try sb.store.file(id))
        write("something new, that nobody said may go", sb.dir.appendingPathComponent("a.txt"))
        // Sheaf has not read it again yet.
        var r = try op.trash(fileIDs: [id], seen: [shown])
        #expect(r.trashed == 0 && r.problems.count == 1)
        // It has, but the person still looks at the old question.
        _ = try Scanner(store: sb.store).scan(root: sb.root)
        r = try op.trash(fileIDs: [id], seen: [shown])
        #expect(r.trashed == 0 && r.problems.count == 1)
        #expect(try fm.contentsOfDirectory(atPath: b.path).isEmpty)
        // Asked again.
        let again = try #require(try sb.store.file(id))
        #expect(try op.trash(fileIDs: [id], seen: [again]).trashed == 1)
    }

    @Test func whatNobodyCanTellIsNotCountedAsUndone() throws {
        let sb = try Sandbox(["a.txt"]), op = FileOperator(store: sb.store), a = sb.dir.path + "/a.txt", b = sb.dir.path + "/b.txt"
        func start(_ mark: String?) throws -> Int64 {
            let tx = try sb.store.beginTransaction(planID: 0)
            _ = try sb.store.appendJournal(txID: tx, seq: 1, op: "move", fileID: try sb.id("a.txt"), src: a, dst: b, mark: mark)
            return tx
        }
        // Stopped before anything moved: nothing to undo, and no fuss.
        var tx = try start(FileMark.at(a)?.text)
        #expect(try op.recoverInterrupted() == [tx])
        var r = try op.rollback(txID: tx)
        #expect(r.restored == 0 && r.problems.isEmpty && fm.fileExists(atPath: a))
        #expect(try sb.store.transaction(tx)?.moveCount == 0)
        // Stopped right after the move, and then something else took the old place.
        for mark in [FileMark.at(a)?.text, nil] {
            tx = try start(mark)
            try fm.moveItem(atPath: a, toPath: b)
            write("in the way", URL(fileURLWithPath: a))
            _ = try op.recoverInterrupted()
            r = try op.rollback(txID: tx)
            #expect(r.restored == 0 && r.problems.count == 1)
            #expect(try sb.store.transaction(tx)?.state == "rolled_back_partial")
            #expect(text(a) == "in the way" && text(b) == "content of a.txt")
            try fm.removeItem(atPath: a)
            if mark == nil { break }
            #expect(try op.rollback(txID: tx).problems.isEmpty)
            #expect(text(a) == "content of a.txt")
        }
        // Gone from both places.
        let (two, op2) = { ($0, FileOperator(store: $0.store)) }(try Sandbox(["a.txt"]))
        tx = try two.store.beginTransaction(planID: 0)
        _ = try two.store.appendJournal(txID: tx, seq: 1, op: "move", fileID: 1, src: two.dir.path + "/a.txt", dst: two.dir.path + "/b.txt", mark: FileMark.at(two.dir.path + "/a.txt")?.text)
        try fm.removeItem(atPath: two.dir.path + "/a.txt")
        #expect(try op2.rollback(txID: tx).problems.count == 1)
    }

    @Test func anOldNumberDoesNotReachANewFile() throws {
        let (sb, op, tx) = try moved(["a.txt"], [("a.txt", "G/a.txt")]), old = try sb.store.files()[0].id
        try sb.store.removeRoot(sb.root.id)
        let other = tempDir()
        write("a letter", other.appendingPathComponent("letter.txt"))
        let root = try #require(try sb.store.root(try sb.store.addRoot(path: other.path)))
        _ = try Scanner(store: sb.store).scan(root: root)
        let letter = try sb.store.files()[0]
        #expect(letter.id == old)                                   // the number was given out again
        #expect(try op.rollback(txID: tx).restored == 1)
        #expect(try sb.store.files().map(\.path) == [letter.path])  // and its record is as it was
    }

    @Test func theTrashIsSearchedForTheVeryFile() throws {
        let sb = try Sandbox(["a.txt"]), op = FileOperator(store: sb.store), b = bin(op), a = sb.dir.path + "/a.txt"
        let was = try fm.attributesOfItem(atPath: a)[.modificationDate] as! Date
        let tx = try sb.store.beginTransaction(planID: 0)
        _ = try sb.store.appendJournal(txID: tx, seq: 1, op: "trash", fileID: try sb.id("a.txt"), src: a, dst: "", mark: FileMark.at(a)?.text)
        try fm.removeItem(atPath: a)
        // The same name, size and date, and another file.
        write("CONTENT OF a.txt", b.appendingPathComponent("a.txt"))
        try fm.setAttributes([.modificationDate: was], ofItemAtPath: b.path + "/a.txt")
        let r = try op.rollback(txID: tx)
        #expect(r.restored == 0 && r.problems.count == 1 && !fm.fileExists(atPath: a))
        #expect(text(b.path + "/a.txt") == "CONTENT OF a.txt")
    }

    @Test func twoCopiesOfSheafDoNotGetInEachOthersWay() throws {
        let sb = try Sandbox(["a.txt"]), op = FileOperator(store: sb.store), b = bin(op)
        let second = FileOperator(store: try Store(path: sb.store.path))
        op.trashItem = { url in
            #expect(try second.recoverInterrupted().isEmpty)        // the change is being made, not cut short
            let to = b.appendingPathComponent(url.lastPathComponent); try FileManager.default.moveItem(at: url, to: to); return to
        }
        let r = try op.trash(fileIDs: [try sb.id("a.txt")])
        #expect(try sb.store.transaction(r.txID)?.state == "applied")
        #expect(try second.rollback(txID: r.txID).restored == 1)    // and the other one can undo it afterwards
        let lock = try #require(MoveLock(library: sb.store.path, wait: 0))
        #expect(MoveLock(library: sb.store.path, wait: 0.05) == nil)
        lock.release()
        #expect(MoveLock(library: sb.store.path, wait: 0).map { $0.release() } != nil)
    }

    // MARK: The rest of the same review

    @Test func modelsThatRunElsewhereAreNeverUsed() async {
        func m(_ name: String, size: Int = 2_000_000_000, _ more: [String: Any] = [:]) -> [String: Any] { more.merging(["name": name, "size": size]) { a, _ in a } }
        #expect(OllamaClient.isLocal(m("granite4.1:3b")) && OllamaClient.isLocal(m("hf.co/ibm-granite/granite-3.3-2b-instruct-GGUF:Q3_K_M")) && OllamaClient.isLocal(m("cloud-names:7b")))
        for gone in [m("big-model:120b-cloud"), m("big-model:cloud"), m("mine:latest", size: 384), m("mine:latest", ["remote_host": "https://ollama.com:443"]), m("mine:latest", ["remote_model": "big-model:120b"]), ["name": "no-size:1b"]] {
            #expect(!OllamaClient.isLocal(gone))
        }
        let ai = OllamaClient(chatModel: "big-model:120b-cloud")
        do { _ = try await ai.generateText(system: "s", user: "u"); Issue.record("it was asked") } catch { #expect("\(error)".contains("not on this Mac")) }
    }

    @Test func digitsOfOtherScriptsDoNotStopSheaf() {
        for t in ["Payslip March 20२६", "20२६-March", "०१/०३/२०२६", "01/0३/2026", "वेतन मार्च २०२६", "20२६"] { _ = PaperMonth.of(t) }
        #expect(PaperMonth.of("०१/०३/२०२६") == nil && PaperMonth.of("March 2026") == 2026 * 12 + 3)
    }

    @Test func aDamagedReaderIsTurnedDown() throws {
        func file(_ kind: String, _ first: UInt32) throws -> URL {
            var d = Data(kind.utf8)
            for v in [first] + [UInt32](repeating: .max, count: 40) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
            let u = tempDir().appendingPathComponent("r.bin"); try d.write(to: u); return u
        }
        let small = try file("SHLM", 1), words = try file("SHWR", 2)
        #expect(SmallModel(url: small) == nil && WordReader(url: words) == nil)
    }

    @Test func aModelCanBeChosenWhileAnotherAnswers() async {
        let ai = OllamaClient()
        await withTaskGroup(of: Void.self) { g in
            for i in 0..<8 { g.addTask { for k in 0..<2000 { if i % 2 == 0 { ai.chatModel = "a model with a long enough name, number \(k)" } else { _ = ai.chatModel.count } } } }
        }
        #expect(ai.chatModel.hasPrefix("a model"))
    }
}
