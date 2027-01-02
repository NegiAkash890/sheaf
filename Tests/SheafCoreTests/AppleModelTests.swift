import Foundation
import Testing
@testable import SheafCore

@Test func fieldsAreWrittenInTheOrderTheyWereAskedFor() {
    let schema: [String: Any] = ["type": "object", "required": ["group", "label", "description"],
        "properties": ["description": ["type": "string"], "note": ["type": "string"], "label": ["type": "string"], "group": ["type": "integer"]]]
    #expect(AppleModel.order(of: schema) == ["group", "label", "description", "note"])
    #expect(AppleModel.order(of: ["type": "object"]).isEmpty)
}

@Test func appleIntelligenceSaysWhatIsMissing() {
    #expect(AppleModel.State.ready.advice.isEmpty)
    for s in [AppleModel.State.turnedOff, .gettingReady, .notOnThisMac, .needsNewerMacOS] { #expect(!s.advice.isEmpty) }
}

@Test func appleIntelligenceIsUsedOnlyWhenChosen() async throws {
    let store = try Store(path: FileManager.default.temporaryDirectory.appendingPathComponent("apple-\(UUID().uuidString).sqlite").path)
    #expect(await AIConfig.makeClient(store: store).chatModel != AppleModel.name)
    store.setSetting("chatModel", AppleModel.name)
    #expect((await AIConfig.makeClient(store: store).chatModel == AppleModel.name) == (AppleModel.state == .ready))
}

#if canImport(FoundationModels) && !PORTABLE
import FoundationModels

@Test func everyKindOfAnswerSheafAsksForFitsApplesForm() throws {
    guard #available(macOS 26.0, *) else { return }
    let schema: [String: Any] = ["type": "object", "required": ["items", "is_match"], "properties": [
        "items": ["type": "array", "items": ["type": "object", "required": ["name", "kind"], "properties": [
            "name": ["type": "string"], "kind": ["type": "string", "enum": ["person", "place", "thing", "none"]], "year": ["type": "integer"]]]],
        "is_match": ["type": "boolean"]]]
    var made = 0
    _ = try GenerationSchema(root: AppleModel.dynamic(schema, named: &made), dependencies: [])
    #expect(made == 3)
}

/// Runs only on a Mac where Apple Intelligence is turned on.
@Test(.enabled(if: AppleModel.state == .ready)) func appleIntelligenceNamesACollection() async throws {
    let j = try await OllamaClient(chatModel: AppleModel.name).generateJSON(
        system: "You name groups of related files. Reply in JSON.",
        user: "Files: “sourdough.txt”: Flour, water, salt. “dosa.txt”: Rice and lentils, soak overnight. Give the group a folder name of 1 to 3 words.",
        schema: ["type": "object", "required": ["label"], "properties": ["label": ["type": "string"]]], maxTokens: 60)
    #expect(((j["label"] as? String) ?? "").isEmpty == false)
}
#endif
