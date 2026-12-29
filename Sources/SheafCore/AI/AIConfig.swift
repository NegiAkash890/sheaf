import Foundation

public enum AIConfig {
    /// Builds a client from saved settings, falling back to the first suitable installed model.
    public static func makeClient(store: Store) async -> OllamaClient {
        let c = OllamaClient()
        let installed = (try? await c.installedModels()) ?? []
        if let m = store.setting("embedModel"), OllamaClient.has(m, in: installed) { c.embedModel = m }
        // Only when it was chosen, and while macOS has it ready; otherwise a downloaded model does the writing.
        if store.setting("chatModel") == AppleModel.name, AppleModel.state == .ready { c.chatModel = AppleModel.name }
        else if let m = store.setting("chatModel"), OllamaClient.has(m, in: installed) { c.chatModel = m }
        else if let m = OllamaClient.preferredChatModels.first(where: { OllamaClient.has($0, in: installed) }) { c.chatModel = m }
        else if let m = installed.first(where: { !$0.contains("embed") }) { c.chatModel = m }
        // The default embedding model may not be installed yet on a Mac set up with an older one.
        // Keep working with what is there; the default is picked up as soon as it is installed.
        if !OllamaClient.has(c.embedModel, in: installed),
           let m = [OllamaClient.defaultEmbedModel, OllamaClient.pictureModel, "nomic-embed-text"].first(where: { OllamaClient.has($0, in: installed) }) { c.embedModel = m }
        // Explicit overrides, used by the benchmark scripts.
        let env = ProcessInfo.processInfo.environment
        if let m = env["SHEAF_CHAT_MODEL"], !m.isEmpty { c.chatModel = m }
        if let m = env["SHEAF_EMBED_MODEL"], !m.isEmpty { c.embedModel = m }
        // Photos found by what they show. The picture model then reads text too, so only one search model is in memory.
        if store.setting("describeImages") != "0", OllamaClient.has(OllamaClient.pictureModel, in: installed),
           OllamaClient.vectorsTag(c.embedModel) == OllamaClient.vectorsTag(OllamaClient.pictureModel) {
            c.pictureModel = OllamaClient.pictureModel
            c.embedModel = OllamaClient.pictureModel
        }
        // Which installed models can see images, and which think before answering.
        var seeing: [String] = []
        for m in installed where !m.contains("embed") {
            let caps = await c.capabilities(of: m)
            if caps.contains("vision") { seeing.append(m) }
            if caps.contains("thinking") { c.thinkingModels.insert(m); c.thinkingModels.insert(m.replacingOccurrences(of: ":latest", with: "")) }
        }
        c.visionModels = seeing
        if store.setting("describeImages") != "0" {
            if let m = store.setting("visionModel"), OllamaClient.has(m, in: seeing) { c.visionModel = m }
            else if OllamaClient.has(c.chatModel, in: seeing) { c.visionModel = c.chatModel }      // one model for both: no swapping
            else { c.visionModel = seeing.first }
        }
        return c
    }

    /// A client that writes with one particular model, to compare two of them. Saved settings stay as they are.
    public static func client(for writer: Writer, store: Store) async -> OllamaClient {
        let c = await makeClient(store: store)
        c.chatModel = writer.model
        return c
    }

    /// Vectors made by different embedding models cannot be compared, even when they have the same
    /// length. If the model in use is not the one that made the stored vectors, every file is queued
    /// to be read again. Returns how many files were queued. Does nothing while the model is not installed.
    @discardableResult
    public static func reconcileVectors(store: Store, client: OllamaClient) async -> Int {
        let installed = (try? await client.installedModels()) ?? []
        guard OllamaClient.has(client.embedModel, in: installed) else { return 0 }
        let current = OllamaClient.vectorsTag(client.embedModel)
        // Stores from before this setting existed were built with the explicit choice, or with Nomic.
        let recorded = (store.setting("vectorsModel") ?? store.setting("embedModel") ?? "nomic-embed-text").replacingOccurrences(of: ":latest", with: "")
        guard recorded != current else { return 0 }
        let queued = ((try? store.counts().indexed) ?? 0) > 0 ? ((try? store.markAllPending()) ?? 0) : 0
        store.setSetting("vectorsModel", current)
        return queued
    }
}
