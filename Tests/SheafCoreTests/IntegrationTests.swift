import Foundation
import Testing
@testable import SheafCore

/// End-to-end tests with REAL local inference. They run only when an Ollama server
/// with the default models is reachable, and are skipped otherwise (for example on CI).
enum Local {
    static let ready: Bool = {
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        Task.detached {
            let c = OllamaClient()
            if let models = try? await c.installedModels() {
                ok = OllamaClient.has(c.embedModel, in: models)
                    && OllamaClient.preferredChatModels.contains { OllamaClient.has($0, in: models) }
            }
            sem.signal()
        }
        sem.wait()
        return ok
    }()
}

@Suite(.enabled(if: Local.ready, "needs a local Ollama server with nomic-embed-text and a small chat model"), .serialized)
struct RealModelTests {
    @Test func embeddingsCaptureMeaning() async throws {
        let ai = OllamaClient()
        let v = try await ai.embed(["Boarding pass for a flight from Delhi to Tokyo",
                                    "Airline e-ticket receipt, Narita arrival",
                                    "Recipe for banana bread with walnuts"], kind: .document)
        #expect(v.count == 3 && v[0].count > 100)
        #expect(abs(VectorMath.dot(v[0], v[0]) - 1) < 1e-3)
        #expect(VectorMath.dot(v[0], v[1]) > VectorMath.dot(v[0], v[2]))
    }

    @Test func pipelineUnderstandsGroupsAndFindsFiles() async throws {
        let dir = tempDir()
        let docs: [String: String] = [
            "a1.txt": "Flight itinerary. Passenger Akira Rao. Japan Airlines JL740 from Delhi to Tokyo Narita on 11 March, return from Haneda on 17 March.",
            "x9.txt": "Packing list for the Japan trip in March: passport, JR Pass exchange order, yen in cash, adapter for Japanese plugs, walking shoes for Kyoto temples.",
            "n3.txt": "Tokyo and Kyoto day by day: Senso-ji, teamLab Planets, Shinkansen to Kyoto, Fushimi Inari, Arashiyama, then fly home from Haneda.",
            "q7.txt": "Sprint planning notes for the Lumen habit tracker app. Dev Malhotra takes streak freeze logic, Sana Iqbal builds the weekly review screen.",
            "z2.txt": "Bug report for the Lumen app: the streak resets after a timezone change. Assigned to Dev Malhotra. Fix: store check-ins in UTC.",
            "k5.txt": "Product requirements for Lumen, a habit tracking app for students: streak freeze, weekly review, offline sync. Engineering lead Dev Malhotra.",
        ]
        for (n, t) in docs { write(t, dir.appendingPathComponent(n)) }
        let store = makeStore()
        let root = try store.root(try store.addRoot(path: dir.path))!
        _ = try Scanner(store: store).scan(root: root)
        let ai = await AIConfig.makeClient(store: store)

        let s = await Indexer(store: store, ai: ai).indexPending()
        #expect(s.indexed == 6 && s.failed == 0)
        let files = try store.files()
        // Fast pass: everything is read and embedded, nothing is summarised yet.
        #expect(files.allSatisfy { $0.status == .indexed && !$0.deep })

        try RelationshipEngine(store: store).update(fileIDs: s.touched)
        let clusters = try await ClusterEngine(store: store, ai: ai).recluster()
        let id = { (n: String) in files.first { $0.name == n }!.id }
        let groupOf = { (n: String) in clusters.first { $0.memberIDs.contains(id(n)) }?.id }
        #expect(groupOf("a1.txt") != nil && groupOf("a1.txt") == groupOf("n3.txt"))
        #expect(groupOf("q7.txt") != nil && groupOf("q7.txt") == groupOf("z2.txt"))
        #expect(groupOf("a1.txt") != groupOf("q7.txt"))
        #expect(clusters.allSatisfy { !$0.label.isEmpty && !$0.rationale.isEmpty })
        // Grouping and naming needed no per-file summaries at all.
        #expect(try store.deepCount() == 0)
        // Any other file is summarised on demand, without changing its vector or relationships.
        let late = try store.files().first { !$0.deep }!
        let edgesBefore = try store.relationships(fileID: late.id).count
        #expect(try await Indexer(store: store, ai: ai).deepen(fileID: late.id))
        #expect((try store.file(late.id)?.summary ?? "").count > 10)
        #expect(try store.relationships(fileID: late.id).count == edgesBefore)

        let hits = try await SemanticSearch(store: store, ai: ai).search("why does the streak reset")
        #expect(hits.first?.file.name == "z2.txt")

        // Incremental: nothing pending now; one edited file is the only thing re-read.
        #expect(try store.pendingFiles().isEmpty)
        write(docs["x9.txt"]! + " Also bring the pocket wifi confirmation.", dir.appendingPathComponent("x9.txt"))
        #expect(try Scanner(store: store).scan(root: root).changed == 1)
        #expect(try store.pendingFiles().map { $0.name } == ["x9.txt"])

        // Plan from the discovered groups, apply, then undo back to the original layout.
        _ = await Indexer(store: store, ai: ai).indexPending()
        await Organizer(store: store).prepareNames(rootID: root.id, ai: ai)
        let pid = try Organizer(store: store).propose(rootID: root.id, rename: true)
        #expect(try store.planOps(pid).contains { ($0.dst as NSString).lastPathComponent != ($0.src as NSString).lastPathComponent })
        let ops = try store.planOps(pid)
        #expect(ops.count >= 4)
        let before = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        let op = FileOperator(store: store)
        let r = try op.apply(planID: pid)
        #expect(r.moved == ops.count)
        #expect(try op.rollback(txID: r.txID).restored == ops.count)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0 != ".DS_Store" }.sorted() == before)
    }
}
