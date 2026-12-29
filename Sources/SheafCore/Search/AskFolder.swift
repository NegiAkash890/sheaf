import Foundation

/// "Ask your folder": finds the passages that answer a question (the same search as everywhere else),
/// then has the local writing model answer from those passages only, saying which files it used.
public struct FolderAnswer {
    public var text: String
    public var sources: [SearchHit]
}

public final class FolderAsker: @unchecked Sendable {
    let store: Store
    let ai: OllamaClient
    public init(store: Store, ai: OllamaClient) { self.store = store; self.ai = ai }

    static let system = """
    You answer questions about the user's own files. Use ONLY the numbered excerpts. \
    Answer in one to three short sentences and put the number of each excerpt you used in square brackets, like [1]. \
    Give exact figures and dates as written. If the excerpts do not contain the answer, say so plainly and do not guess.
    """

    public func ask(_ question: String) async throws -> FolderAnswer {
        let hits = try await SemanticSearch(store: store, ai: ai).search(question, limit: 12, pictures: false)   // answers come from text
        let top = Array(hits.filter { !$0.weak && !$0.passage.isEmpty }.prefix(5))
        guard !top.isEmpty else {
            return FolderAnswer(text: "I could not find anything in your files about that.", sources: [])
        }
        // A small model will happily answer from an unrelated passage. Only go on when the question's own
        // key words (by their first five letters, so "expire" meets "expires") turn up in the excerpts.
        let asked = Self.keyWords(question)
        let haystack = top.map { ($0.file.name + " " + $0.passage).lowercased() }.joined(separator: " ")
        if !asked.isEmpty {
            let found = asked.filter { haystack.contains($0) }
            guard asked.count - found.count <= (asked.count >= 4 ? 1 : 0) else {
                return FolderAnswer(text: "I could not find that in your files. The closest files are below, in case one of them helps.", sources: Array(top.prefix(2)))
            }
        }
        var context = ""
        for (i, h) in top.enumerated() {
            let text = String(h.passage.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).prefix(650))
            context += "[\(i + 1)] \(h.file.name): \(text)\n\n"
        }
        let reply = try await ai.generateText(system: Self.system, user: "Excerpts:\n\(context)\nQuestion: \(question)", maxTokens: 220)
        // Files the answer points to, in the order it cites them; with no citation, the best two.
        let re = try! NSRegularExpression(pattern: "\\[(\\d)\\]")
        let cited = re.matches(in: reply, range: NSRange(reply.startIndex..., in: reply)).compactMap { m in
            Range(m.range(at: 1), in: reply).flatMap { Int(reply[$0]) }
        }
        var order: [Int] = []
        for c in cited where (1...top.count).contains(c) && !order.contains(c) { order.append(c) }
        // Every number in the answer must be in the excerpts; otherwise it was made up.
        let said = reply.replacingOccurrences(of: "\\[\\d\\]", with: "", options: .regularExpression)
        let digits = (try! NSRegularExpression(pattern: "\\d[\\d,.]*\\d|\\d")).matches(in: said, range: NSRange(said.startIndex..., in: said))
            .compactMap { Range($0.range, in: said).map { String(said[$0]) } }
        let source = context.replacingOccurrences(of: ",", with: "")
        if digits.contains(where: { !source.contains($0.replacingOccurrences(of: ",", with: "")) }) {
            return FolderAnswer(text: "I could not find a reliable answer in your files. The closest files are below.", sources: Array(top.prefix(2)))
        }
        let used = order.isEmpty ? Array(top.prefix(2)) : order.map { top[$0 - 1] }
        let clean = said.replacingOccurrences(of: "  +", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        return FolderAnswer(text: clean, sources: used)
    }

    static let stop: Set<String> = ["what", "when", "where", "which", "who", "whom", "how", "much", "many", "does", "did", "was", "were", "the", "and", "for", "with", "about", "from", "that", "this", "have", "has", "had", "last", "first", "next", "latest", "my", "our", "your", "are", "is", "tell", "give", "show", "find", "any", "all", "total", "amount", "date", "there", "their", "them", "then", "than", "into", "over", "under"]
    static func keyWords(_ q: String) -> [String] {
        q.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            .filter { $0.count > 3 && !stop.contains($0) }.map { String($0.prefix(5)) }
    }
}
