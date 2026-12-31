import Foundation
import UniformTypeIdentifiers
import SheafCore

/// The six kinds the Overview sorts files into.
enum FileKind: String, CaseIterable, Sendable {
    case documents = "Documents", images = "Images", data = "Spreadsheets and data",
         media = "Audio and video", archives = "Archives and installers", other = "Other"

    /// The cloth each kind of file is shown in.
    var cloth: Int {
        switch self { case .documents: 0; case .images: 4; case .data: 2; case .media: 5; case .archives: 1; case .other: 8 }
    }

    private static let lock = NSLock()
    private static var known: [String: FileKind] = [:]
    /// Asking the system about a type is slow, and there are only a few dozen of them.
    static func of(_ f: FileRecord) -> FileKind {
        let key = (f.uti ?? "") + "|" + f.ext
        lock.lock()
        let hit = known[key]
        lock.unlock()
        if let hit { return hit }
        let k = lookUp(f)
        lock.lock(); known[key] = k; lock.unlock()
        return k
    }

    private static func lookUp(_ f: FileRecord) -> FileKind {
        let t = f.uti.flatMap { UTType($0) } ?? UTType(filenameExtension: f.ext) ?? .data
        if t.conforms(to: .image) { return .images }
        if t.conforms(to: .audiovisualContent) || t.conforms(to: .audio) { return .media }
        if t.conforms(to: .archive) || t.conforms(to: .diskImage) || t.identifier.contains("installer") || ["pkg", "dmg", "zip", "rar", "7z"].contains(f.ext.lowercased()) { return .archives }
        if t.conforms(to: .commaSeparatedText) || t.conforms(to: .spreadsheet) || t.conforms(to: .json) || ["xlsx", "xls", "numbers", "csv", "tsv"].contains(f.ext.lowercased()) { return .data }
        if t.conforms(to: .pdf) || t.conforms(to: .text) || t.conforms(to: .presentation) || t.conforms(to: .rtf)
            || ["doc", "docx", "pages", "key", "pptx", "odt", "md"].contains(f.ext.lowercased()) { return .documents }
        return .other
    }
}
