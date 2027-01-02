import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct AIError: Error, CustomStringConvertible {
    public let message: String
    public init(_ m: String) { message = m }
    public var description: String { message }
}

/// A model Sheaf offers to download. Sizes are the download sizes Ollama reports.
public struct ModelChoice: Identifiable, Hashable, Sendable {
    public let name: String
    public let title: String
    public let size: String
    public let licence: String
    public let note: String
    public var id: String { name }
}

/// The two sizes of writing model Sheaf offers, both from IBM's Granite family (Apache-2.0).
/// The writing model names collections and files; it does not decide which files belong together.
public enum ModelTier: String, CaseIterable, Identifiable, Sendable {
    case bigger, light
    public var id: String { rawValue }
    public var model: String {
        switch self {
        case .bigger: return "granite4.1:3b"
        case .light: return "hf.co/ibm-granite/granite-3.3-2b-instruct-GGUF:Q3_K_M"
        }
    }
    public var label: String { self == .bigger ? "Bigger (Recommended)" : "Light (Quicker)" }
    public var size: String { self == .bigger ? "2.1 GB" : "1.25 GB" }
    public var note: String {
        self == .bigger ? "More specific collection names. A little slower and uses more memory."
                        : "Smaller and faster. Collection names are more general."
    }
}

/// Talks to a local Ollama server over loopback HTTP. The host is fixed to 127.0.0.1. The only other
/// network access in the app is OllamaInstaller, which runs only when the person chooses Install Ollama. Model downloads are
/// requested from Ollama, which fetches them from its own registry.
public final class OllamaClient: @unchecked Sendable {
    public static let defaultEmbedModel = "embeddinggemma-2:270m-q8_0-text"
    public static let preferredChatModels = [ModelTier.bigger.model, ModelTier.light.model, "granite3.3:2b", "llama3.2:3b", "phi3.5", "phi4-mini", "qwen2.5:3b", "gemma3:4b", "llama3.2"]

    /// The reasoning model offered first when nothing is installed.
    public static let recommendedChatModel = ModelTier.bigger.model
    public static let embedChoice = ModelChoice(name: "embeddinggemma-2:270m-q8_0-text", title: "EmbeddingGemma 2", size: "303 MB", licence: "Apache 2.0",
                                                note: "Understands more ways of saying the same thing, for search and grouping. Reading takes minutes instead of seconds.")
    /// The same search model with sight: it reads text exactly as `defaultEmbedModel` does (the vectors are
    /// identical) and also turns a picture into a vector that can be compared with a written search.
    public static let pictureModel = "embeddinggemma-2:440m-q8_0-text-vision"
    public static let pictureChoice = ModelChoice(name: pictureModel, title: "EmbeddingGemma 2 with photos", size: "671 MB", licence: "Apache 2.0",
                                                  note: "Finds photos by what they show, and does the work of the search model too.")
    /// Models whose text vectors can stand in for one another: moving between them needs no re-reading.
    static let sameVectors = [pictureModel: defaultEmbedModel]
    /// Embedding models offered in Settings. The first is the default.
    public static let embedChoices: [ModelChoice] = [
        embedChoice,
        ModelChoice(name: "nomic-embed-text", title: "Nomic Embed Text", size: "274 MB", licence: "Apache-2.0",
                    note: "About the same size; a close second in our search test."),
    ]
    /// Reasoning models that fit an 8 GB Mac and were measured on the Sheaf benchmark.
    public static let chatChoices: [ModelChoice] = [
        ModelChoice(name: ModelTier.bigger.model, title: "Granite 4.1 3B", size: ModelTier.bigger.size, licence: "Apache-2.0", note: ModelTier.bigger.note),
        ModelChoice(name: "hf.co/ibm-granite/granite-3.3-2b-instruct-GGUF:Q3_K_M", title: "Granite 3.3 2B (compact)", size: "1.25 GB", licence: "Apache-2.0",
                    note: "Names your collections and files. Same names as the full model in our 62-file test, with 300 MB less to download and less memory."),
        ModelChoice(name: "granite3.3:2b", title: "Granite 3.3 2B", size: "1.5 GB", licence: "Apache-2.0", note: "The full-size version of the default."),
        ModelChoice(name: "llama3.2:3b", title: "Llama 3.2 3B", size: "2.0 GB", licence: "Llama 3.2 Community License", note: "A little slower, same grouping quality."),
        ModelChoice(name: "phi3.5", title: "Phi-3.5 Mini", size: "2.2 GB", licence: "MIT", note: "Slower in our benchmark, same grouping quality."),
        ModelChoice(name: "qwen3.5:4b", title: "Qwen 3.5 4B", size: "3.3 GB", licence: "Apache-2.0", note: "Can also look at photos, so they become searchable by what is in them."),
    ]

    public let baseURL = URL(string: "http://127.0.0.1:11434")!
    /// Settings can change these while a question is being answered, so every look at them and every change goes through one lock.
    private struct Chosen { var embed: String, chat: String, picture: String? = nil, vision: String? = nil, thinking = Set<String>(), seeing: [String] = [] }
    private let lock = NSLock()
    private var chosen: Chosen
    private func look<T>(_ k: KeyPath<Chosen, T>) -> T { lock.lock(); defer { lock.unlock() }; return chosen[keyPath: k] }
    private func set<T>(_ k: WritableKeyPath<Chosen, T>, _ v: T) { lock.lock(); defer { lock.unlock() }; chosen[keyPath: k] = v }
    public var embedModel: String { get { look(\.embed) } set { set(\.embed, newValue) } }
    /// Whether files are read by Sheaf itself, with no model server.
    public var readsByItself: Bool { WordReader.isBuiltIn(embedModel) }
    public var chatModel: String { get { look(\.chat) } set { set(\.chat, newValue) } }
    /// Set when photos can be found by what they show: the picture model is installed, photo search is on,
    /// and the search model in use shares its vectors.
    public var pictureModel: String? { get { look(\.picture) } set { set(\.picture, newValue) } }
    /// A model that can look at images, if one is installed and photo descriptions are on.
    public var visionModel: String? { get { look(\.vision) } set { set(\.vision, newValue) } }
    /// Models that "think" before answering are told not to: Sheaf wants the answer only.
    public var thinkingModels: Set<String> { get { look(\.thinking) } set { set(\.thinking, newValue) } }
    /// Every installed model that can look at images.
    public var visionModels: [String] { get { look(\.seeing) } set { set(\.seeing, newValue) } }
    /// How long Ollama keeps a model in memory after use. Short, to respect 8 GB machines.
    public var keepAlive = "3m"
    /// The writing model is the big one (about 2.3 GB), and it is only needed in bursts: it is let go 15 seconds
    /// after its last call, so memory comes back soon after naming ends. SHEAF_CHAT_KEEPALIVE overrides it (benchmarks).
    public var chatKeepAlive = ProcessInfo.processInfo.environment["SHEAF_CHAT_KEEPALIVE"] ?? "15s"
    private let session: URLSession

    public init(embedModel: String = OllamaClient.defaultEmbedModel, chatModel: String = OllamaClient.recommendedChatModel) {
        chosen = Chosen(embed: embedModel, chat: chatModel)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]            // straight to this Mac, never by way of a proxy
        cfg.timeoutIntervalForRequest = 300
        cfg.timeoutIntervalForResource = 600
        session = URLSession(configuration: cfg)
    }

    /// What is meant for this Mac is never sent on: an answer that points elsewhere is not followed.
    private final class NoDetours: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        static let shared = NoDetours()
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    #if PORTABLE
    /// An answer that is read line by line while it comes in. Apple's URLSession does that by itself; the one on Windows hands over pieces.
    private final class Lines: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        let lines: AsyncThrowingStream<String, Error>
        private let out: AsyncThrowingStream<String, Error>.Continuation
        private let lock = NSLock()
        private var rest = Data(), begun: CheckedContinuation<URLResponse, Error>?
        private override init() { (lines, out) = AsyncThrowingStream.makeStream(of: String.self); super.init() }

        static func of(_ req: URLRequest, _ cfg: URLSessionConfiguration) async throws -> (Lines, URLResponse) {
            let l = Lines(), session = URLSession(configuration: cfg, delegate: l, delegateQueue: nil), task = session.dataTask(with: req)
            l.out.onTermination = { _ in task.cancel(); session.finishTasksAndInvalidate() }
            let resp = try await withCheckedThrowingContinuation { (c: CheckedContinuation<URLResponse, Error>) in
                l.lock.withLock { l.begun = c }
                task.resume()
            }
            return (l, resp)
        }
        private func answer(_ r: Result<URLResponse, Error>) { lock.withLock { let c = begun; begun = nil; return c }?.resume(with: r) }

        func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            answer(.success(response)); completionHandler(.allow)
        }
        func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            rest.append(data)
            while let end = rest.firstIndex(of: 10) {
                out.yield(String(decoding: rest[rest.startIndex..<end], as: UTF8.self))
                rest = Data(rest[rest.index(after: end)...])
            }
        }
        func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            answer(.failure(error ?? URLError(.badServerResponse)))         // does nothing once the answer has begun
            if !rest.isEmpty { out.yield(String(decoding: rest, as: UTF8.self)) }
            out.finish(throwing: error)
        }
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }
    #endif

    /// Ollama can also pass questions on to its own servers: a "cloud" model looks installed but answers from there. Sheaf never uses
    /// one. They are known by where Ollama says they run, by their name, and by their size, as there is nothing of them on the disk.
    static func isLocal(_ m: [String: Any]) -> Bool {
        guard let name = m["name"] as? String, !namedCloud(name) else { return false }
        for k in ["remote_host", "remote_model"] where !((m[k] as? String) ?? "").isEmpty { return false }
        return ((m["size"] as? NSNumber)?.int64Value ?? 0) > 1_000_000
    }
    static func namedCloud(_ name: String) -> Bool {
        let tag = name.lowercased().split(separator: ":").dropFirst().last.map(String.init) ?? ""
        return tag == "cloud" || tag.hasSuffix("-cloud")
    }
    /// Models that Ollama listed as running elsewhere, whatever they are called.
    private final class Elsewhere: @unchecked Sendable {
        private let lock = NSLock(); private var names = Set<String>()
        func note(_ s: Set<String>) { lock.lock(); names = s; lock.unlock() }
        func has(_ m: String) -> Bool { lock.lock(); defer { lock.unlock() }; return names.contains(m) || names.contains(m + ":latest") }
    }
    private static let elsewhere = Elsewhere()

    /// Where nothing listens, Swift's network library on Windows waits five minutes before it says so. So Sheaf knocks first.
    private static func mustAnswer(_ url: URL) throws {
        #if os(Windows)
        guard WindowsRules.somebodyListens(port: UInt16(url.port ?? 80)) else { throw AIError("Ollama is not reachable on 127.0.0.1:11434") }
        #endif
    }

    private func request(_ path: String, body: [String: Any]?, method: String = "POST") async throws -> [String: Any] {
        // The last gate before anything from a file is sent: whatever chose the model, it has to be one on this Mac.
        if let m = body?["model"] as? String, method == "POST", path != "api/show", OllamaClient.namedCloud(m) || OllamaClient.elsewhere.has(m) {
            throw AIError("\(m) runs on Ollama’s servers, not on this Mac, so Sheaf does not use it. Choose another model in Settings.")
        }
        var req = URLRequest(url: baseURL.appendingPathComponent(path))
        if let body {
            req.httpMethod = method
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        try OllamaClient.mustAnswer(baseURL)
        let (data, resp): (Data, URLResponse)
        do { (data, resp) = try await session.data(for: req, delegate: NoDetours.shared) }
        catch { throw AIError("Ollama is not reachable on 127.0.0.1:11434 (\(error.localizedDescription))") }
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw AIError("Ollama error: \(obj["error"] as? String ?? "HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)")")
        }
        return obj
    }

    public func isRunning() async -> Bool { (try? await request("api/version", body: nil)) != nil }

    public func installedModels() async throws -> [String] {
        let obj = try await request("api/tags", body: nil)
        let models = (obj["models"] as? [[String: Any]]) ?? []
        OllamaClient.elsewhere.note(Set(models.filter { !OllamaClient.isLocal($0) }.compactMap { $0["name"] as? String }))
        let all = models.filter(OllamaClient.isLocal).compactMap { $0["name"] as? String }.sorted()
        #if DEBUG
        // To see Sheaf as someone without a writing model does: SHEAF_HIDE_WRITERS=1. One that is asked for shows up again.
        if ProcessInfo.processInfo.environment["SHEAF_HIDE_WRITERS"] == "1" {
            return all.filter { $0.contains("embed") || OllamaClient.has($0, in: OllamaClient.askedFor.names) }
        }
        #endif
        return all
    }
    #if DEBUG
    final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [String] = []
        var names: [String] { lock.lock(); defer { lock.unlock() }; return list }
        func add(_ m: String) { lock.lock(); defer { lock.unlock() }; list.append(m) }
    }
    static let askedFor = Asked()
    #endif

    /// Asks Ollama to download a model and reports progress (0...1, nil while unknown).
    /// Ollama resumes a partial download if this is called again.
    public func pull(_ model: String, progress: @escaping @Sendable (Double?, String) -> Void) async throws {
        #if DEBUG
        OllamaClient.askedFor.add(model)
        #endif
        try OllamaClient.mustAnswer(baseURL)
        var req = URLRequest(url: baseURL.appendingPathComponent("api/pull"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "stream": true])
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 600            // a stalled connection, not the whole download
        cfg.timeoutIntervalForResource = 6 * 3600
        cfg.connectionProxyDictionary = [:]
        #if !PORTABLE
        let (bytes, resp): (URLSession.AsyncBytes, URLResponse)
        #else
        let (bytes, resp): (Lines, URLResponse)
        #endif
        do {
            #if !PORTABLE
            (bytes, resp) = try await URLSession(configuration: cfg).bytes(for: req, delegate: NoDetours.shared)
            #else
            (bytes, resp) = try await Lines.of(req, cfg)
            #endif
        } catch { throw AIError("Ollama is not reachable on 127.0.0.1:11434 (\(error.localizedDescription))") }
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw AIError("Ollama could not start the download of \(model)") }
        var totals: [String: Double] = [:], done: [String: Double] = [:]
        var finished = false
        for try await line in bytes.lines {
            guard let obj = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { continue }
            if let e = obj["error"] as? String { throw AIError("Download of \(model) failed: \(e)") }
            let status = obj["status"] as? String ?? ""
            if status == "success" { finished = true }
            if let d = obj["digest"] as? String, let t = (obj["total"] as? NSNumber)?.doubleValue, t > 0 {
                totals[d] = t; done[d] = (obj["completed"] as? NSNumber)?.doubleValue ?? 0
            }
            let all = totals.values.reduce(0, +)
            progress(all > 0 ? min(1, done.values.reduce(0, +) / all) : nil, status)
        }
        guard finished else { throw AIError("Download of \(model) stopped before it finished. Try again; it continues where it left off.") }
    }

    /// What a model can do, as Ollama reports it ("completion", "vision", "thinking"...).
    public func capabilities(of model: String) async -> [String] {
        ((try? await request("api/show", body: ["model": model]))?["capabilities"] as? [String]) ?? []
    }

    /// One or two plain sentences about what a picture shows, from the local vision model.
    public func describeImage(jpeg: Data) async throws -> String {
        guard let model = visionModel else { throw AIError("No vision model is installed") }
        var body: [String: Any] = [
            "model": model, "stream": false, "keep_alive": keepAlive,
            "options": ["temperature": 0, "num_ctx": OllamaClient.smallContext, "num_predict": 90, "seed": 7],
            "messages": [["role": "user",
                          "content": "Describe this picture in one or two short plain sentences: who or what is in it, what is happening, and the setting. Mention any occasion that is clearly visible. No preamble.",
                          "images": [jpeg.base64EncodedString()]]],
        ]
        if thinkingModels.contains(model) { body["think"] = false }
        let obj = try await request("api/chat", body: body)
        let text = ((obj["message"] as? [String: Any])?["content"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 8 else { throw AIError("The vision model returned no description") }
        return String(text.prefix(600))
    }

    public static func has(_ model: String, in installed: [String]) -> Bool {
        installed.contains { $0 == model || $0 == model + ":latest" || $0.hasPrefix(model + ":") }
    }

    public enum EmbedKind { case document, query, clustering }
    /// Tag for the grouping vectors: the model, and the format of what is sent for grouping.
    public static func clusterTag(_ model: String) -> String { "cluster:" + vectorsTag(model) + "@1" }

    /// Retrieval embedding models are trained with a fixed wrapper around the text, and
    /// work noticeably worse without it. Each family has its own, from its model card.
    /// Unknown models get the text as is.
    /// Bumped whenever what is sent to the embedding model changes, so stored vectors get rebuilt.
    public static let embedFormat = 1
    /// Records which model, and which input format, made a set of stored vectors.
    /// Tag for picture vectors: the model, and the format of what it is shown.
    public static func pictureTag(_ model: String) -> String { model + "@448" }
    public static func vectorsTag(_ model: String) -> String {
        let name = model.replacingOccurrences(of: ":latest", with: "")
        return (sameVectors[name] ?? name) + (embedFormat > 1 ? "@\(embedFormat)" : "")
    }

    public static func embedPrompt(_ text: String, model: String, kind: EmbedKind, title: String? = nil) -> String {
        let m = model.lowercased()
        // Grouping asks what a file is about; each family's own clustering instruction, from its model card.
        if kind == .clustering {
            if m.contains("embeddinggemma") { return "task: clustering | query: " + text }
            if m.contains("nomic") { return "clustering: " + text }
            if m.contains("qwen3-embedding") { return "Instruct: Identify the topic or theme of the given document\nQuery: " + text }
            return text
        }
        // Benchmark switch: reproduce the old behaviour, where only nomic got a prefix, to measure the fix.
        if ProcessInfo.processInfo.environment["SHEAF_LEGACY_EMBED_PROMPTS"] == "1", !m.contains("nomic") { return text }
        // Models without a title slot get the title as a first line.
        let titled = title.map { $0 + "\n" + text } ?? text
        if m.contains("nomic") {
            return kind == .document ? "search_document: " + titled : "search_query: " + text
        }
        if m.contains("embeddinggemma") {
            return kind == .document ? "title: \(title ?? "none") | text: " + text : "task: search result | query: " + text
        }
        if m.contains("snowflake-arctic-embed") {
            // Trained with an instruction on the query side only; documents go in plain.
            return kind == .document ? titled : "Represent this sentence for searching relevant passages: " + text
        }
        if m.contains("qwen3-embedding") {
            // Only the query side carries the instruction; documents are embedded plain.
            return kind == .document ? titled
                : "Instruct: Given a search query, retrieve relevant passages that answer the query\nQuery: " + text
        }
        return kind == .document ? titled : text
    }

    /// Returns one L2-normalised vector per input.
    public func embed(_ texts: [String], kind: EmbedKind, titles: [String?]? = nil) async throws -> [[Float]] {
        guard !texts.isEmpty else { return [] }
        if readsByItself {
            guard let reader = WordReader.shared else { throw AIError("Sheaf’s own reader is missing. Install Sheaf again.") }
            return reader.read(texts, titles: titles)
        }
        let obj = try await request("api/embed", body: [
            "model": embedModel, "input": texts.enumerated().map { i, t in
                OllamaClient.embedPrompt(t, model: embedModel, kind: kind, title: titles.flatMap { i < $0.count ? $0[i] : nil }) },
            "truncate": true, "keep_alive": keepAlive,
        ])
        guard let raw = obj["embeddings"] as? [[Any]], raw.count == texts.count else {
            throw AIError("Embedding model returned an unexpected response")
        }
        return raw.map { VectorMath.normalize($0.map { Float(($0 as? NSNumber)?.doubleValue ?? 0) }) }
    }

    /// The vector of a picture, L2-normalised, in the same space as written searches.
    public func embed(picture jpeg: Data) async throws -> [Float] {
        guard let model = pictureModel else { throw AIError("No picture model is installed") }
        let obj = try await request("api/embed", body: ["model": model, "input": [["image": jpeg.base64EncodedString()]], "keep_alive": keepAlive])
        guard let raw = (obj["embeddings"] as? [[Any]])?.first, !raw.isEmpty else { throw AIError("The picture model returned an unexpected response") }
        return VectorMath.normalize(raw.map { Float(($0 as? NSNumber)?.doubleValue ?? 0) })
    }

    /// Vectors for short phrases, comparable with those of pictures.
    func embed(phrases: [String], model: String) async throws -> [[Float]] {
        let input = phrases.map { OllamaClient.embedPrompt($0, model: model, kind: .query) }
        let obj = try await request("api/embed", body: ["model": model, "input": input, "keep_alive": keepAlive])
        guard let raw = obj["embeddings"] as? [[Any]], raw.count == phrases.count else { throw AIError("The picture model returned an unexpected response") }
        return raw.map { VectorMath.normalize($0.map { Float(($0 as? NSNumber)?.doubleValue ?? 0) }) }
    }

    /// Removes a model from this Mac through Ollama.
    public func delete(_ model: String) async throws { _ = try await request("api/delete", body: ["model": model], method: "DELETE") }

    /// Asks the reasoning model for output constrained to a JSON schema.
    /// `shots` are worked examples sent as earlier chat turns: (what the user sent, the JSON the model should answer with).
    public func generateJSON(system: String, user: String, schema: [String: Any], maxTokens: Int = 500,
                             shots: [(user: String, assistant: String)] = []) async throws -> [String: Any] {
        let chatModel = self.chatModel          // one and the same for the whole answer
        if chatModel == AppleModel.name { return try await AppleModel.json(system: system, user: user, schema: schema, maxTokens: maxTokens, shots: shots) }
        var turns: [[String: Any]] = [["role": "system", "content": system]]
        for shot in shots { turns.append(["role": "user", "content": shot.user]); turns.append(["role": "assistant", "content": shot.assistant]) }
        turns.append(["role": "user", "content": user])
        var body: [String: Any] = [
            "model": chatModel,
            "stream": false,
            "format": schema,
            "keep_alive": chatKeepAlive,
            "options": ["temperature": 0, "num_ctx": OllamaClient.smallContext, "num_predict": maxTokens, "seed": 7],
            "messages": turns,
        ]
        if thinkingModels.contains(chatModel) { body["think"] = false }
        let obj = try await request("api/chat", body: body)
        guard let content = (obj["message"] as? [String: Any])?["content"] as? String,
              let data = content.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIError("Reasoning model returned output that is not valid JSON")
        }
        return parsed
    }

    /// The context used for short calls. Ollama loads a model again whenever this size changes, so calls share
    /// it wherever they fit.
    static let smallContext = 2048

    /// The smallest shared context that surely holds a prompt and its reply. The estimate leans high: digits and
    /// punctuation count one token each, other scripts one per byte, and a word one per three letters.
    static func contextSize(for prompt: String, reply: Int) -> Int {
        var tokens = 80, letters = 0      // 80: the chat template around the messages
        func endWord() { tokens += (letters + 2) / 3; letters = 0 }
        for u in prompt.unicodeScalars {
            if u.isASCII, u.properties.isAlphabetic { letters += 1; continue }
            endWord()
            if u == " " { continue }
            tokens += u.isASCII ? 1 : String(u).utf8.count
        }
        endWord()
        return tokens + reply <= smallContext ? smallContext : 4096
    }

    /// A plain written answer (no JSON), for questions about the person's files. It carries several passages,
    /// so it gets a longer context when they need one.
    public func generateText(system: String, user: String, maxTokens: Int = 220) async throws -> String {
        let chatModel = self.chatModel          // one and the same for the whole answer
        if chatModel == AppleModel.name { return try await AppleModel.text(system: system, user: user, maxTokens: maxTokens) }
        var body: [String: Any] = [
            "model": chatModel,
            "stream": false,
            "keep_alive": chatKeepAlive,
            "options": ["temperature": 0, "num_ctx": OllamaClient.contextSize(for: system + user, reply: maxTokens), "num_predict": maxTokens, "seed": 7],
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
        ]
        if thinkingModels.contains(chatModel) { body["think"] = false }
        let obj = try await request("api/chat", body: body)
        guard let content = (obj["message"] as? [String: Any])?["content"] as? String else { throw AIError("The writing model gave no answer") }
        return content
    }
}
