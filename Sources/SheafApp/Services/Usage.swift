import SwiftUI
import NaturalLanguage
import SheafCore

/// Counts kept only on this Mac (UserDefaults), never sent anywhere: files opened from a search, and
/// what kind of thing each successful search was about. Cleared from the Overview.
@MainActor
final class UsageTracker: ObservableObject {
    static let shared = UsageTracker()
    struct Stats: Codable { var found = 0; var searched: [String: Int] = [:]; var since = Date() }
    @Published private(set) var stats: Stats
    private let key = "sheafUsage"
    private init() {
        stats = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Stats.self, from: $0) } ?? Stats()
    }
    /// A file was opened from the results of `query`: one file found, and one search of that kind.
    func found(query: String) {
        stats.found += 1
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { stats.searched[Self.kind(of: q), default: 0] += 1 }
        save()
    }
    func clear() { stats = Stats(); save() }
    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(stats), forKey: key) }

    /// person, place, thing or idea: names by Apple's on-device recogniser; kinds of file and
    /// organisations are things; anything else is an idea.
    static func kind(of q: String) -> String {
        if !QueryFilters.parse(q).isEmpty { return "thing" }
        let tagger = NLTagger(tagSchemes: [.nameType]); tagger.string = q
        var kind = "idea"
        tagger.enumerateTags(in: q.startIndex..<q.endIndex, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, _ in
            switch tag { case .personalName?: kind = "person"; return false
            case .placeName?: kind = "place"; return false
            case .organizationName?: kind = "thing"; return false
            default: return true }
        }
        if kind == "idea", QueryParts.parse(q).names.count > 0 { kind = "person" }
        return kind
    }
}

/// One kind of file lit up across Collections and the Graph; the rest dim, or hide.
@MainActor
final class HighlightState: ObservableObject {
    static let shared = HighlightState()
    @Published var kind: String?            // label, e.g. "Images"; nil = everything as usual
    @Published var hideOthers = false
    var exts: Set<String> { QueryFilters.fileKinds.first { $0.label == kind }?.exts ?? [] }
    var isOn: Bool { kind != nil }
    func matches(_ f: FileRecord) -> Bool { !isOn || exts.contains(f.ext.lowercased()) }
}

struct HighlightMenu: View {
    @ObservedObject var h = HighlightState.shared
    var body: some View {
        Menu {
            Button("All files") { h.kind = nil }
            Divider()
            ForEach(QueryFilters.fileKinds, id: \.label) { k in
                Button { h.kind = k.label } label: { if h.kind == k.label { Label(k.label, systemImage: "checkmark") } else { Text(k.label) } }
            }
            Divider()
            Toggle("Hide Others", isOn: $h.hideOthers).disabled(!h.isOn)
        } label: {
            Label { Text(h.kind.map { "Highlight: \($0)" } ?? "Highlight") } icon: {
                SheafIcons.solid(h.isOn ? "highlighter" : "line.3.horizontal.decrease.circle", 17)
            }
        }
        .help("Light up one kind of file, such as images or PDFs; the rest dim or hide")
    }
}
