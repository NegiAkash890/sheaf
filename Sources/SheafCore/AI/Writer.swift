import Foundation

/// Who writes the names: the model that comes with macOS, or one that is downloaded.
public enum Writer: String, CaseIterable, Identifiable, Sendable {
    case apple, bigger, light
    public var id: String { rawValue }
    public var tier: ModelTier? { ModelTier(rawValue: rawValue) }
    public var model: String { tier?.model ?? AppleModel.name }

    /// What setup starts from when nobody has chosen yet. Apple's model needs no download, so a new library uses it wherever macOS
    /// has it, or is about to. A model that was chosen before is never swapped for another.
    public static func suggested(apple: AppleModel.State, chosen: String?, light: Bool) -> Writer {
        let tier: Writer = light ? .light : .bigger
        switch apple {
        case .ready, .gettingReady: return chosen == nil || chosen == AppleModel.name ? .apple : tier
        case .turnedOff, .notOnThisMac, .needsNewerMacOS: return tier
        }
    }

    /// "2.6 GB", "0.5 GB".
    public static func size(_ mb: Double) -> String { String(format: "%.1f GB", max(0.1, mb / 1000)) }
}
