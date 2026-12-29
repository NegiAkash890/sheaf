import SwiftUI
import SheafCore

/// What Sheaf understood about a file: what it says, the collection it is in, who is in it, and what goes with it. Three of each
/// at most. How Sheaf got there, and everything else it knows, is one click further.
struct DetailExtras: View {
    @EnvironmentObject var state: AppState
    let file: FileRecord
    @State private var more = false
    @State private var wholeSummary = false

    var body: some View {
        if file.status == .failed {
            Button("Try Again") { state.retry(file.id) }.buttonStyle(.sheafSecondary).controlSize(.small)
        } else if file.status == .indexed {
            let people = state.entities(of: file.id), related = state.related(to: file.id)
            VStack(alignment: .leading, spacing: Gap.inside) {
                summary
                if let c = state.cluster(of: file.id) {
                    BookName(label: c.label, cloth: state.cloth(c.id)) { state.showGroup(c.id) }
                }
                if !people.isEmpty { names(Array(people.prefix(more ? 40 : 3)), hidden: more ? 0 : people.count - 3) }
                if !related.isEmpty {
                    VStack(alignment: .leading, spacing: Gap.small) {
                        Text("Goes with").font(.noteStrong).foregroundStyle(Theme.soft)
                        ForEach(related.prefix(more ? 6 : 3)) { r in
                            Button { state.selectedFileID = r.file.id } label: {
                                HStack(spacing: Gap.small) {
                                    FileIcon(path: r.file.path, size: 20)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(r.file.name).font(.line).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                                        if more, let why = Self.short(r) { Text(why).font(.note).foregroundStyle(Theme.soft).lineLimit(2) }
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help(r.relationships.first?.explanation ?? "")
                            .simultaneousGesture(TapGesture(count: 2).onEnded { state.openFile(r.file.id) })
                        }
                    }
                }
                if more { rest }
                Button(more ? "Less" : "More") { withAnimation(Motion.standard) { more.toggle() } }.buttonStyle(.sheafLink).font(.lineStrong)
            }
            .task(id: file.id) { wholeSummary = false; more = false; state.deepen(file.id) }     // opening a file is the cue to summarise it
        }
    }

    @ViewBuilder private var summary: some View {
        if let s = file.summary, !s.isEmpty {
            Text(s).font(.line).lineSpacing(2).lineLimit(wholeSummary || more ? nil : 3).textSelection(.enabled)
                .contentShape(Rectangle()).onTapGesture { wholeSummary = true }
        } else if state.deepening.contains(file.id) {
            HStack(spacing: Gap.small) { ProgressView().controlSize(.small); Text("Writing a summary") }.font(.line).foregroundStyle(Theme.soft)
        } else if file.extractMethod == "metadata" {
            Text("Nothing to read inside. Sheaf knows it by its name.").font(.line).foregroundStyle(Theme.soft)
        }
    }

    private func names(_ list: [Entity], hidden: Int) -> some View {
        FlowLayout(spacing: 5) {
            ForEach(list) { e in
                TagButton(text: e.name, icon: nameIcon(e.type), selected: state.activeThing == "name-\(e.id)",
                          help: "Every file that mentions \(e.name)") { state.show(entity: e) }
            }
            if hidden > 0 { Button("\(hidden) More") { withAnimation(Motion.standard) { more = true } }.buttonStyle(.sheafLink).font(.note).padding(.vertical, 4) }
        }
    }

    /// "Both mention Riya Kapoor" says more than how alike they are, so it comes first.
    private static func short(_ r: RelatedFile) -> String? {
        if let named = r.relationships.first(where: { $0.kind != "semantic" }) { return named.explanation }
        return r.relationships.first.map { "\(Int(($0.weight * 100).rounded()))% alike" }
    }

    /// For when you want to know exactly.
    private var rest: some View {
        VStack(alignment: .leading, spacing: Gap.item) {
            if let why = state.membershipReason(file.id) { fact("Why it is here", why) }
            if !file.topics.isEmpty { fact("About", file.topics.joined(separator: ", ")) }
            if let src = file.source { fact("Downloaded from", src) }
            fact("Changed", Date(timeIntervalSince1970: file.mtime).formatted(.dateTime.day().month().year()))
            fact("Where", FolderTrail.tidy(((file.path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath.replacingOccurrences(of: "~/", with: "")))
        }
    }
    private func fact(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.noteStrong).foregroundStyle(Theme.soft)
            Text(text).font(.line).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}
