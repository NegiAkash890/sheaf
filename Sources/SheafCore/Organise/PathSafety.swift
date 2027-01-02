import Foundation

public enum PathSafety {
    /// What the path of everything in a folder begins with. A whole drive ends in a stroke already: "D:/".
    static func inside(_ folder: String) -> String { folder.hasSuffix("/") ? folder : folder + "/" }

    /// Makes a model-suggested name safe to use as a single path component.
    public static func sanitizeComponent(_ raw: String) -> String {
        var s = raw.precomposedStringWithCanonicalMapping
        s = s.components(separatedBy: CharacterSet(charactersIn: "/\\:\u{0}\n\r\t*?\"<>|")).joined(separator: " ")
        s = s.components(separatedBy: .controlCharacters).joined()
        s = s.replacingOccurrences(of: " {2,}", with: " ", options: .regularExpression)
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        if s.count > 80 { s = String(s.prefix(80)).trimmingCharacters(in: CharacterSet(charactersIn: " .")) }
        #if PORTABLE
        return WindowsRules.name(s)
        #else
        return s
        #endif
    }

    /// Whether a moved file keeps the name it already has, or that name with a number ("report.pdf", "report 2.pdf"). Such a
    /// name is on disk already, however long or odd it is, so the rules for names Sheaf makes up do not apply to it.
    static func keepsName(_ name: String, of original: String) -> Bool {
        if name == original { return true }
        let stem = (original as NSString).deletingPathExtension, ext = (original as NSString).pathExtension
        guard (name as NSString).pathExtension == ext else { return false }
        let new = (name as NSString).deletingPathExtension
        guard new.hasPrefix(stem + " ") else { return false }
        let number = new.dropFirst(stem.count + 1)
        return !number.isEmpty && number.count <= 4 && number.allSatisfy { ("0"..."9").contains($0) }
    }

    /// "KyotoTripNotes" or "kyoto_trip_notes" -> "Kyoto Trip Notes". Names that already contain spaces are left alone.
    /// Puts back spaces a model glued out: "Riya_Kapoor_Resume2024" -> "Riya Kapoor Resume 2024",
    /// "DessertRecipes" -> "Dessert Recipes", "V2Ideas" -> "V2 Ideas". Short brand-style words
    /// ("IndiGo", "iPhone", "YouTube") are left alone.
    public static func spaced(_ raw: String) -> String {
        let s = raw.replacingOccurrences(of: "_+", with: " ", options: .regularExpression)
        return s.split(separator: " ", omittingEmptySubsequences: true).map { w -> String in
            var t = String(w)
            if t.count >= 10 { t = t.replacingOccurrences(of: "([a-z]{2,})([A-Z][a-z]{2,})", with: "$1 $2", options: .regularExpression)
                                  .replacingOccurrences(of: "([a-z]{2,})([A-Z][a-z]{2,})", with: "$1 $2", options: .regularExpression) }
            t = t.replacingOccurrences(of: "([A-Za-z]{3,})([0-9]{4})\\b", with: "$1 $2", options: .regularExpression)   // Resume2024
            t = t.replacingOccurrences(of: "([0-9])([A-Z][a-z]{2,})", with: "$1 $2", options: .regularExpression)     // V2Ideas
            return t
        }.joined(separator: " ")
    }
}
