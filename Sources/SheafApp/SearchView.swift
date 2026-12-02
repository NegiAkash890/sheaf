import SwiftUI
import AppKit
import SheafCore

struct SearchView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text(state.scope ?? (state.searched && !state.hitsQuery.isEmpty ? "Results for “\(state.hitsQuery)”" : "Search")).font(.title3.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    if state.searching { ProgressView().controlSize(.small) }
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
                if !state.things.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Collections and names").font(.caption).foregroundStyle(.secondary)
                        FlowLayout(spacing: 6) {
                            ForEach(state.things) { t in
                                TagButton(text: t.name, icon: t.kind == .group ? "square.stack.3d.up" : nameIcon(t.detail), count: t.fileCount,
                                          tint: t.kind == .group ? state.groupColor(t.refID) : Theme.accent,
                                          selected: state.activeThing == t.id,
                                          help: t.kind == .group ? "Show the files in this collection" : "Show every file that mentions \(t.name)") {
                                    state.show(t)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.bottom, 10)
                }
                let understood = QueryFilters.parse(state.hitsQuery).filters
                if !understood.isEmpty && state.scope == nil {
                    // What Sheaf took as a filter rather than as words to find; ✕ takes it back out.
                    HStack(spacing: 6) {
                        Text("Showing").font(.caption).foregroundStyle(.secondary)
                        ForEach(understood) { f in
                            HStack(spacing: 4) {
                                Text(f.label).font(.caption.weight(.medium))
                                Button {
                                    state.query = state.query.replacingOccurrences(of: f.words, with: " ", options: .caseInsensitive)
                                        .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
                                    state.runSearch()
                                } label: { SIcon("xmark").font(.caption2.weight(.bold)) }
                                .buttonStyle(.plain).help("Remove this filter")
                            }
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Theme.accent.opacity(0.14), in: Capsule())
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 12).padding(.bottom, 8)
                }
                // The title already says what is shown ("Files that mention NGO"); this only offers the way back.
                if state.scope != nil, !state.query.trimmingCharacters(in: .whitespaces).isEmpty {
                    HStack {
                        Button("Back to Results for “\(state.query)”") { state.runSearch() }
                            .buttonStyle(.sheafSecondary).controlSize(.small)
                        Spacer()
                    }
                    .padding(.horizontal, 12).padding(.bottom, 8)
                }
                Divider()
                if state.hits.first?.wordsOnly == true {
                    Label(state.settingUp ? "Matching exact words for now. Search by meaning starts when the AI finishes downloading."
                          : "Matching exact words only. Set up the local AI in Settings to also search by meaning.", systemImage: "textformat.abc")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                }
                if state.visibleHits.isEmpty {
                    ContentUnavailableView {
                        Label(state.searched ? "Nothing close enough" : "Search a person, place, thing or idea", systemImage: "text.magnifyingglass")
                    } description: {
                        Text(state.searched
                             ? (state.hits.isEmpty ? "No understood file matches that. Try other words, or understand more files first."
                                : "No file is clearly about that. Try more words, like “meeting notes with Riya”.")
                             : "Describe it in your own words, like “the clause about pets in the lease” or “photos from the Japan trip”. Exact names, invoice numbers and error codes work too, like INV-2043, and words in quotes are found exactly. Everything stays on this Mac.")
                    } actions: {
                        if state.searched && !state.hits.isEmpty {
                            Button("Show \(min(20, state.hits.count)) Loosely Related Files") { state.moreShown += 20 }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(selection: $state.selectedFileID) {
                      ForEach(state.visibleHits) { h in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                FileIcon(path: h.file.path, size: 16)
                                Text(h.file.name).font(.headline).lineLimit(1)
                                if let t = h.file.docType { Text(t).font(.caption).foregroundStyle(.secondary) }
                                Spacer()
                                if let p = h.page {
                                    Button { state.openHit(h) } label: { Label("Page \(p)", systemImage: "doc.text.magnifyingglass") }
                                        .buttonStyle(.sheafLink).font(.caption)
                                        .help(h.file.ext.lowercased() == "pdf" ? "Open at page \(p) with the words highlighted" : "Open")
                                }
                            }
                            Text(h.passage.replacingOccurrences(of: "\n", with: " ")).font(.callout).lineLimit(2).foregroundStyle(.secondary)
                            Text(h.why + " · in " + ((h.file.path as NSString).deletingLastPathComponent as NSString).lastPathComponent)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle()).previewOnHover(h.file.id)
                        .tag(h.file.id)
                      }
                      if state.hiddenHitCount > 0 {
                        // The ranking cuts off where files stop looking relevant; this lets the person go further.
                        HStack {
                            Spacer()
                            Button("Show \(min(20, state.hiddenHitCount)) more") { state.moreShown += 20 }
                            if state.hiddenHitCount > 20 {
                                Button("Show all \(state.hiddenHitCount)") { state.moreShown += state.hiddenHitCount }
                            }
                            Text("less close matches").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                        }
                        .buttonStyle(.sheafLink).padding(.vertical, 6)
                      }
                    }
                    .contextMenu(forSelectionType: Int64.self) { ids in
                        FileMenu(ids: Array(ids))
                    } primaryAction: { ids in
                        for id in ids {
                            if let h = state.hits.first(where: { $0.file.id == id }) { state.openHit(h) } else { state.openFile(id) }
                        }
                    }
                    .onDeleteCommand { if let id = state.selectedFileID { state.askToTrash([id]) } }
                }
            }
            .frame(minWidth: 400)
            if state.showInspector, let f = state.selectedFile {
                FileDetailView(file: f).frame(minWidth: 280, idealWidth: 340, maxWidth: 680)   // drag the divider to widen
            }
        }
        .navigationTitle("Search")
    }
}
