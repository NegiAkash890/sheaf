import Foundation
#if canImport(FoundationModels) && !PORTABLE
import FoundationModels
#endif

/// The language model that comes with macOS (Apple Intelligence), as a writing model Sheaf can use instead of a downloaded one.
/// It runs on this Mac and needs macOS 26 or later. Search still uses Sheaf's own model, because Apple's makes no vectors.
public enum AppleModel {
    /// Stands where the name of an Ollama model would.
    public static let name = "apple-intelligence"
    public static let title = "Apple Intelligence"

    public enum State: Equatable, Sendable {
        case ready, turnedOff, gettingReady, notOnThisMac, needsNewerMacOS
        /// What to tell someone who would like to use it. Empty when there is nothing to do.
        public var advice: String {
            switch self {
            case .ready: return ""
            case .turnedOff: return "Turn on Apple Intelligence in System Settings to use it."
            case .gettingReady: return "macOS is still getting it ready. Try again later."
            case .notOnThisMac: return "This Mac does not support Apple Intelligence."
            case .needsNewerMacOS: return "Needs macOS 26 or later."
            }
        }
    }

    public static var state: State {
        #if DEBUG
        // To look at setup as it is on another Mac: SHEAF_APPLE_STATE=ready, off, waiting, none or old.
        switch ProcessInfo.processInfo.environment["SHEAF_APPLE_STATE"] {
        case "ready": return .ready
        case "off": return .turnedOff
        case "waiting": return .gettingReady
        case "none": return .notOnThisMac
        case "old": return .needsNewerMacOS
        default: break
        }
        #endif
        #if canImport(FoundationModels) && !PORTABLE
        guard #available(macOS 26.0, *) else { return .needsNewerMacOS }
        switch SystemLanguageModel.default.availability {
        case .available: return .ready
        case .unavailable(.appleIntelligenceNotEnabled): return .turnedOff
        case .unavailable(.modelNotReady): return .gettingReady
        default: return .notOnThisMac
        }
        #elseif PORTABLE
        return WindowModel.shared.isReady ? .ready : .notOnThisMac
        #else
        return .needsNewerMacOS
        #endif
    }

    static func json(system: String, user: String, schema: [String: Any], maxTokens: Int,
                     shots: [(user: String, assistant: String)]) async throws -> [String: Any] {
        #if canImport(FoundationModels) && !PORTABLE
        guard #available(macOS 26.0, *), state == .ready else { throw AIError("Apple Intelligence is not ready. \(state.advice)") }
        let instructions = ([system] + shots.map { "Example.\nInput:\n\($0.user)\nAnswer:\n\($0.assistant)" }).joined(separator: "\n\n")
        let answer: String
        do {
            var made = 0
            let shape = try GenerationSchema(root: dynamic(schema, named: &made), dependencies: [])
            answer = try await LanguageModelSession(instructions: instructions)
                .respond(to: user, schema: shape, options: options(maxTokens)).content.jsonString
        } catch { throw plain(error) }
        guard let parsed = (try? JSONSerialization.jsonObject(with: Data(answer.utf8))) as? [String: Any] else {
            throw AIError("Apple Intelligence returned output that is not valid JSON")
        }
        return parsed
        #elseif PORTABLE
        let instructions = ([system] + shots.map { "Example.\nInput:\n\($0.user)\nAnswer:\n\($0.assistant)" }).joined(separator: "\n\n")
        let answer = try await WindowModel.shared.write(system: instructions, user: user, schema: schema, most: maxTokens)
        guard let parsed = WindowModel.object(in: answer) else { throw AIError("The model in Windows returned output that is not valid JSON") }
        return parsed
        #else
        throw AIError("Apple Intelligence is not ready. \(state.advice)")
        #endif
    }

    /// `relaxed` is Apple's own setting for rewording text a person already has: fewer everyday papers are turned down.
    static func text(system: String, user: String, maxTokens: Int, relaxed: Bool = false) async throws -> String {
        #if canImport(FoundationModels) && !PORTABLE
        guard #available(macOS 26.0, *), state == .ready else { throw AIError("Apple Intelligence is not ready. \(state.advice)") }
        do {
            let model = relaxed ? SystemLanguageModel(guardrails: .permissiveContentTransformations) : .default
            return try await LanguageModelSession(model: model, instructions: system).respond(to: user, options: options(maxTokens)).content
        }
        catch { throw plain(error) }
        #elseif PORTABLE
        return try await WindowModel.shared.write(system: system, user: user, schema: nil, most: maxTokens)
        #else
        throw AIError("Apple Intelligence is not ready. \(state.advice)")
        #endif
    }

    /// The fields of an object in the order they are to be written: the required ones as listed, then any others by name.
    /// A Swift dictionary has no order of its own, and a name is better when it is written before its explanation every time.
    static func order(of schema: [String: Any]) -> [String] {
        let all = (schema["properties"] as? [String: Any])?.keys.sorted() ?? []
        let first = ((schema["required"] as? [String]) ?? []).filter(all.contains)
        return first + all.filter { !first.contains($0) }
    }

    #if canImport(FoundationModels) && !PORTABLE
    @available(macOS 26.0, *)
    private static func options(_ maxTokens: Int) -> GenerationOptions {
        GenerationOptions(sampling: .greedy, maximumResponseTokens: maxTokens)
    }

    /// Turns the kind of JSON schema Sheaf sends to Ollama into Apple's form. Every object and choice needs a name of its own.
    @available(macOS 26.0, *)
    static func dynamic(_ schema: [String: Any], named made: inout Int) -> DynamicGenerationSchema {
        if let choices = schema["enum"] as? [String] {
            made += 1
            return DynamicGenerationSchema(name: "Choice\(made)", description: nil, anyOf: choices)
        }
        switch schema["type"] as? String {
        case "object":
            made += 1
            let name = "Item\(made)", fields = (schema["properties"] as? [String: Any]) ?? [:]
            let required = Set((schema["required"] as? [String]) ?? [])
            var properties: [DynamicGenerationSchema.Property] = []
            for key in order(of: schema) {
                let inner = dynamic((fields[key] as? [String: Any]) ?? [:], named: &made)
                properties.append(DynamicGenerationSchema.Property(name: key, description: nil, schema: inner, isOptional: !required.contains(key)))
            }
            return DynamicGenerationSchema(name: name, description: nil, properties: properties)
        case "array":
            return DynamicGenerationSchema(arrayOf: dynamic((schema["items"] as? [String: Any]) ?? [:], named: &made))
        case "integer": return DynamicGenerationSchema(type: Int.self)
        case "number": return DynamicGenerationSchema(type: Double.self)
        case "boolean": return DynamicGenerationSchema(type: Bool.self)
        default: return DynamicGenerationSchema(type: String.self)
        }
    }

    #endif
    static let declined = "Apple Intelligence declined to read this text"
    static let otherLanguage = "Apple Intelligence does not know this language yet"
    static let tooLong = "The text was too long for Apple Intelligence"
    /// Trouble with this one text. Asking the same again gives the same answer, unlike when the model is busy or not ready.
    static func isAboutTheText(_ error: Error) -> Bool {
        guard let e = error as? AIError else { return false }
        return [declined, otherLanguage, tooLong].contains(e.message)
    }
    #if canImport(FoundationModels) && !PORTABLE

    /// Apple's own reasons in words that say what happened to this one request.
    @available(macOS 26.0, *)
    private static func plain(_ error: Error) -> Error {
        guard let e = error as? LanguageModelSession.GenerationError else { return error }
        switch e {
        case .guardrailViolation, .refusal: return AIError(declined)
        case .unsupportedLanguageOrLocale: return AIError(otherLanguage)
        case .exceededContextWindowSize: return AIError(tooLong)
        case .rateLimited: return AIError("Apple Intelligence is busy. Try again in a moment")
        case .assetsUnavailable: return AIError("Apple Intelligence is not ready yet")
        default: return AIError("Apple Intelligence could not answer: \(e.localizedDescription)")
        }
    }
    #endif
}
