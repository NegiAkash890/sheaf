import Foundation

/// Produces a plain-language explanation of how two files relate, using only what
/// Sheaf already knows about them (summaries, shared names, measured similarity).
public final class Explainer: @unchecked Sendable {
    let store: Store
    let ai: OllamaClient
    public init(store: Store, ai: OllamaClient) { self.store = store; self.ai = ai }

    public func explainPair(_ x: Int64, _ y: Int64) async throws -> String {
        let indexer = Indexer(store: store, ai: ai)
        _ = try? await indexer.deepen(fileID: x)
        _ = try? await indexer.deepen(fileID: y)
        guard let a = try store.file(x), let b = try store.file(y) else { throw AIError("File not found") }
        let rels = try store.relationships(fileID: x).filter { $0.other(x) == y }
        let ea = Set(try store.entities(fileID: x).map { $0.name }), eb = Set(try store.entities(fileID: y).map { $0.name })
        let shared = ea.intersection(eb).sorted()
        let sim = rels.first { $0.kind == "semantic" }?.weight
        let user = """
        File A: “\(a.name)” — \(a.docType ?? "file"). \(a.summary ?? "")
        File B: “\(b.name)” — \(b.docType ?? "file"). \(b.summary ?? "")
        Names found in both: \(shared.isEmpty ? "none" : shared.joined(separator: ", "))
        Measured similarity of meaning: \(sim.map { "\(Int(($0 * 100).rounded()))%" } ?? "below the relationship threshold")
        """
        let j = try await ai.generateJSON(
            system: "Explain in one or two plain sentences how these two files relate to each other. Use only the facts given; if the link is weak, say so. Reply in JSON.",
            user: user,
            schema: ["type": "object", "properties": ["explanation": ["type": "string"]], "required": ["explanation"]],
            maxTokens: 160)
        let text = ((j["explanation"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw AIError("The model gave no explanation") }
        if let r = rels.first(where: { $0.kind == "semantic" }) ?? rels.first {
            try store.setExplanation(relationshipID: r.id, text)
        }
        return text
    }
}
