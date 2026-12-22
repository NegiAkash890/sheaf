import SwiftUI
import SheafCore

/// One collection: its files, who it mentions, and the button that makes it a real folder.
struct CollectionPage: View {
    @EnvironmentObject var state: AppState
    let id: Int64
    @State private var insights: GraphInsights?
    @State private var mentions: [(id: Int64, name: String, type: String)] = []
    @State private var renaming = false
    @State private var newName = ""
    @AppStorage("visitedGroups") private var visitedGroups = false

    var collection: Cluster? { state.clusters.first { $0.id == id } }

    var body: some View {
        HSplitView {
            Group {
                if let c = collection { page(c) } else { Color.clear }
            }
            .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if state.showInspector, let f = state.selectedFile {
                FileDetailView(file: f).frame(minWidth: 280, idealWidth: 320, maxWidth: 680)   // drag the divider to widen
            }
        }
        .navigationTitle(collection?.label ?? "Collection")
        .onAppear { if !state.isSample { visitedGroups = true } }
        .task(id: "\(state.files.count)-\(state.graphRevision)-\(collection?.memberIDs.count ?? 0)") {
            let bundle = await state.graphBundle()
            let names = await state.confidentNames()
            guard !Task.isCancelled else { return }
            insights = bundle.insights
            let mine = Set(collection?.memberIDs ?? [])
            // A name says something about the collection once two of its files share it.
            let shared = names.files.compactMap { nid, files -> (id: Int64, name: String, type: String, count: Int)? in
                let n = files.filter { mine.contains($0) }.count
                guard n >= 2, let name = names.names[nid] else { return nil }
                return (nid, name, names.types[nid] ?? "", n)
            }
            mentions = shared.sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }.prefix(4).map { ($0.id, $0.name, $0.type) }
        }
        .alert("Rename Collection", isPresented: $renaming) {
            TextField("Collection name", text: $newName)
            Button("Rename") { state.renameGroup(id, to: newName) }
            Button("Cancel", role: .cancel) {}
        }
    }

    func page(_ c: Cluster) -> some View {
        let files = c.memberIDs.compactMap { state.allFiles[$0] }.filter { !$0.missing }
        let suggested = state.suggestions.filter { $0.clusterID == c.id }.count
        let loose = Dictionary(uniqueKeysWithValues: c.weakIDs.map { ($0, "Loose fit") })
        return VStack(alignment: .leading, spacing: Gap.panel) {
            VStack(alignment: .leading, spacing: Gap.inside) {
                PageHeader(c.label.isEmpty ? "Naming" : c.label, detail: about(c, files.count))
                // The buttons get a row of their own: a long name keeps the full width, also beside the file details.
                HStack(spacing: Gap.small) {
                    Button("Make this a folder") { state.gather(c.id) }.buttonStyle(.sheafPrimary).disabled(c.label.isEmpty || state.busy)
                        .help("See the moves first. Nothing moves until you say so.")
                    Button("Show in Graph") { state.showInGraph(group: c.id) }.buttonStyle(.sheafSecondary)
                    Button("Rename") { newName = c.label; renaming = true }.buttonStyle(.sheafSecondary)
                    if suggested > 0 {
                        Button(suggested == 1 ? "1 suggested file" : "\(suggested) suggested files") { state.showAllCollections(expanding: c.id) }
                            .buttonStyle(.sheafLink).font(.lineStrong).padding(.leading, Gap.small)
                            .help("Files that resemble the ones you put in this collection")
                    }
                }
                .controlSize(.large)
                if !mentions.isEmpty {
                    HStack(spacing: Gap.small) {
                        Text("Mentions").font(.line).foregroundStyle(.secondary)
                        ForEach(mentions, id: \.id) { m in NameChip(text: m.name) { state.openName(m.id, type: m.type) } }
                    }
                }
            }
            VStack(alignment: .leading, spacing: Gap.inside) {
                question(c)
                FilePanel(files: files, tags: loose, group: c.id)
            }
            Spacer(minLength: 0)
        }
        .pageMargins()
    }

    func about(_ c: Cluster, _ n: Int) -> String {
        let size = n == 1 ? "1 file" : "\(n) files"
        return c.description.isEmpty ? size : "\(size). \(c.description)"
    }

    /// At most one question at a time: first a file that fits another collection better, then one that hardly fits here.
    @ViewBuilder func question(_ c: Cluster) -> some View {
        if let m = insights?.misplaced.first(where: { $0.from == c.id }), let f = state.allFiles[m.fileID],
           let other = state.clusters.first(where: { $0.id == m.to })?.label, !other.isEmpty {
            Question(file: f.name, text: " looks closer to \(other).", yes: "Move it",
                     onYes: { state.move([f.id], toGroup: m.to) },
                     onNo: { state.keepInGroup(fileID: f.id, notInto: other) })
        } else if let f = c.memberIDs.first(where: { c.weakIDs.contains($0) }).flatMap({ state.allFiles[$0] }) {
            Question(file: f.name, text: " is a loose fit. Does it belong here?", yes: "Take it out",
                     onYes: { state.move([f.id], toGroup: nil) },
                     // Putting it where it already is records it as yours, so it stays and is not asked about again.
                     onNo: { state.regroup("Kept \(f.name) in “\(c.label)”") { try $0.move(fileIDs: [f.id], toCluster: c.id) } })
        }
    }
}

/// A question about one file, with two plain answers.
struct Question: View {
    let file: String
    let text: String
    let yes: String
    let onYes: () -> Void
    let onNo: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        HStack(spacing: Gap.inside) {
            (Text(file).font(.lineStrong) + Text(text).font(.line)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: Gap.small) {
                Button(yes, action: onYes).buttonStyle(.sheafSecondary)
                Button("Keep it", action: onNo).buttonStyle(.sheafSecondary)
            }
            .controlSize(.large).fixedSize()
        }
        .padding(.horizontal, Gap.inside).padding(.vertical, Gap.item)
        .background(shape.fill(Theme.ask))
        .overlay(shape.stroke(Theme.askEdge))
    }
}
