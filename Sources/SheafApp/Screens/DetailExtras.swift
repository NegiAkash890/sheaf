import SwiftUI
import SheafCore

/// What Sheaf understood about a file, and why it relates to others.
struct DetailExtras: View {
    @EnvironmentObject var state: AppState
    let file: FileRecord
    @State private var explaining: Int64?

    var body: some View {
        if file.status == .indexed {
            VStack(alignment: .leading, spacing: 12) {
                Divider()
                if !file.deep && file.extractMethod != "metadata" {
                    HStack(spacing: 8) {
                        if state.deepening.contains(file.id) { ProgressView().controlSize(.small); Text("Writing a summary") }
                        else if state.busy { Text("A summary will be written when the current run finishes.") }
                        else { Button("Summarise this file") { state.deepen(file.id) }.buttonStyle(.sheafSecondary).controlSize(.small) }
                    }
                    .font(.callout).foregroundStyle(.secondary)
                }
                if let t = file.docType, !t.isEmpty { Text(t).font(.headline) }
                if let src = file.source {
                    Label("Downloaded from \(src)", systemImage: "arrow.down.circle").font(.caption).foregroundStyle(.secondary)
                }
                if let s = file.summary, !s.isEmpty { Text(s).textSelection(.enabled) }
                if file.extractMethod == "metadata" {
                    Label("Nothing readable inside, so Sheaf knows this file by its name only.", systemImage: "info.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !file.topics.isEmpty {
                    Text(file.topics.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
                let ents = state.entities(of: file.id)
                if !ents.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Names found (click one to see every file that mentions it)").font(.caption).foregroundStyle(.secondary)
                        FlowLayout(spacing: 5) {
                            ForEach(ents) { e in
                                TagButton(text: e.name, icon: nameIcon(e.type), selected: state.activeThing == "name-\(e.id)",
                                          help: "Every file that mentions \(e.name)") { state.show(entity: e) }
                            }
                        }
                    }
                }
                if let c = state.cluster(of: file.id) {
                    Divider()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Collection").font(.caption).foregroundStyle(.secondary)
                        BookName(label: c.label, cloth: state.cloth(c.id), count: c.memberIDs.count) { state.showGroup(c.id) }
                    }
                    if let why = state.membershipReason(file.id) {
                        Text(why).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                let related = state.related(to: file.id)
                if !related.isEmpty {
                    Divider()
                    Text("Related files").font(.headline)
                    ForEach(related.prefix(8)) { r in
                        VStack(alignment: .leading, spacing: 3) {
                            Button(r.file.name) { state.selectedFileID = r.file.id }
                                .buttonStyle(.sheafLink).lineLimit(1)
                                .simultaneousGesture(TapGesture(count: 2).onEnded { state.openFile(r.file.id) })
                            ForEach(r.relationships) { rel in
                                Text(rel.explanation).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                            if explaining == r.file.id {
                                ProgressView().controlSize(.small)
                            } else {
                                Button("Explain in more detail") {
                                    explaining = r.file.id
                                    Task { await state.explain(file.id, r.file.id); explaining = nil }
                                }.buttonStyle(.sheafLink).font(.caption)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .task(id: file.id) { state.deepen(file.id) }     // opening a file is the cue to summarise it
        } else if file.status == .failed {
            Button("Try again") { state.retry(file.id) }.buttonStyle(.sheafSecondary).controlSize(.small)
        }
    }
}
