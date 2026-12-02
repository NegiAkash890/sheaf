import Foundation

/// How a folder is written under a file in the Organise preview: short, readable, and never used as a real path.
public enum FolderTrail {
    /// "archives/[03] Reference Docs/[99] Archived" becomes "archives › Reference Docs › Archived".
    /// Only bracketed or parenthesised sort numbers ("[03] ", "(12) ") are dropped, and only when a name remains.
    public static func tidy(_ dir: String) -> String {
        let parts = dir.split(separator: "/").map { String($0) }.filter { $0 != "." }
        let cleaned = parts.map { part -> String in
            guard let r = part.range(of: #"^[\[(]\d{1,3}[\])]\s*"#, options: .regularExpression) else { return part }
            let rest = String(part[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            return rest.isEmpty ? part : rest
        }
        return cleaned.joined(separator: " › ")
    }
}
