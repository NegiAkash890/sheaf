import Foundation

/// Whether a file's own name already says what the file is. "Garden_Club_Newsletter.pdf" does, "DSC_0001.JPG" and
/// "scan (3).pdf" do not. A clear name is left alone: whoever wrote it knew what the file was, and shown both, people keep it.
public enum ClearNames {
    /// Words that come from a camera, an app or a habit and say nothing about the file.
    static let filler: Set<String> = ["img", "image", "images", "dsc", "dscn", "dscf", "pxl", "vid", "mov", "mvimg", "photo", "photos", "pic", "picture", "screenshot", "screenshots",
        "screen", "shot", "scan", "scanned", "camscanner", "untitled", "unnamed", "document", "documents", "doc", "docs", "new", "copy", "final", "export", "download", "downloads", "file",
        "files", "old", "draft", "version", "ver", "rev", "the", "and", "for", "with", "from", "whatsapp", "signal", "telegram", "video", "audio", "recording", "attachment", "output", "temp", "tmp",
        "test", "latest", "updated", "edited", "compressed", "resized", "converted", "page", "pages", "part", "pdf", "html", "of", "at", "to", "in", "on", "am", "pm", "wa", "no", "me", "my", "asdf"]
    /// What kind of paper it is, or when: it helps another word but says too little by itself ("Receipt March").
    static let weak: Set<String> = ["note", "notes", "list", "report", "plan", "letter", "form", "sheet", "summary", "details", "detail", "receipt", "receipts", "invoice", "bill", "statement",
        "certificate", "cert", "data", "table", "text", "info", "recipe", "recipes", "card", "ticket", "tickets", "eticket", "information", "mr", "mrs", "ms", "dr", "mar", "jan", "feb", "apr", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec",
        "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]

    /// `people` are words of people's names: "Riya Kapoor.pdf" says whose it is, not what it is.
    public static func isClear(_ fileName: String, people: Set<String> = []) -> Bool {
        let stem = (fileName as NSString).deletingPathExtension
        // A name in another script is still offered in English letters, as before.
        guard NameGrounding.mostlyLatin(stem) else { return false }
        var telling = Set<String>(), helping = Set<String>()
        // "ProjectPlan" is two words; "WhatsApp" is one, and it is filler.
        let parts = stem.split(whereSeparator: { !$0.isLetter }).filter { !filler.contains($0.lowercased()) }.flatMap {
            $0.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression).split(separator: " ").map(String.init)
        }
        for part in parts {
            let w = part.lowercased(), shouted = part.count <= 6 && part.allSatisfy(\.isUppercase)
            guard part.count >= (shouted ? 2 : 3), !filler.contains(w), shouted || w.contains(where: { "aeiouy".contains($0) }) else { continue }
            if weak.contains(w) || people.contains(w) { helping.insert(w) } else { telling.insert(w) }
        }
        return !telling.isEmpty && telling.count + helping.count >= 2
    }
}

extension Store {
    /// Every word of every person's name in the library, in small letters.
    public func personWords() -> Set<String> {
        guard let names = try? entityNames(), let types = try? entityTypes() else { return [] }
        return Set(types.filter { $0.value == "person" }.compactMap { names[$0.key] }
            .flatMap { Store.normalizeEntity($0).split(separator: " ").map(String.init) }.filter { $0.count >= 3 })
    }
    /// Files whose suggested name came from the writing model, not from a recipe or from the person.
    func namedByModel() -> Set<Int64> {
        Set(((try? db.query("SELECT id FROM files WHERE name_source='model'")) ?? []).compactMap { $0["id"].int })
    }
}
