import SwiftUI
import AppKit
import SheafCore

struct SearchView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text(state.scope ?? (state.searched && !state.hitsQuery.isEmpty ? "Results for “\(state.hitsQuery)”" : "Search")).font(.pageTitle).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                    if state.searching { ProgressView().controlSize(.small) }
                    Spacer()
                }
                .padding(.horizontal, Gap.page).padding(.top, Gap.panel).padding(.bottom, Gap.inside)
                if !state.things.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("See everything for").font(.note).foregroundStyle(.secondary)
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
                    .padding(.horizontal, Gap.page).padding(.bottom, Gap.inside)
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
                    .padding(.horizontal, Gap.page).padding(.bottom, Gap.small)
                }
                // The title already says what is shown ("Files that mention NGO"); this only offers the way back.
                if state.scope != nil, !state.query.trimmingCharacters(in: .whitespaces).isEmpty {
                    HStack {
                        Button("Back to Results for “\(state.query)”") { state.runSearch() }
                            .buttonStyle(.sheafSecondary).controlSize(.small)
                        Spacer()
                    }
                    .padding(.horizontal, Gap.page).padding(.bottom, Gap.small)
                }
                Divider()
                if state.hits.first?.wordsOnly == true {
                    Label(state.settingUp ? "Matching exact words for now. Search by meaning starts when the AI finishes downloading."
                          : "Matching exact words only. Set up the local AI in Settings to also search by meaning.", systemImage: "textformat.abc")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Gap.page).padding(.vertical, Gap.small)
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
                        HitRow(hit: h, words: state.scope == nil ? state.hitsQuery : "",
                               best: state.scope == nil && !h.weak && h.file.id == state.visibleHits.first?.file.id) { state.openHit(h) }
                        .listRowInsets(EdgeInsets(top: Gap.small, leading: Gap.page - Gap.small, bottom: Gap.small, trailing: Gap.page - Gap.small))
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
                    .listStyle(.plain).scrollContentBackground(.hidden)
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

/// One result. The first strong one is larger and carries its own buttons, since it is usually the file being looked for.
struct HitRow: View {
    let hit: SearchHit
    let words: String
    let best: Bool
    let open: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: best ? Gap.panel : Gap.item) {
            FileIcon(path: hit.file.path, size: best ? 96 : 28)
            VStack(alignment: .leading, spacing: Gap.hair) {
                HStack(spacing: Gap.small) {
                    Text(hit.file.name).font(best ? .blockTitle : .lineStrong).foregroundStyle(best ? Theme.ink : .primary).lineLimit(1).truncationMode(.middle)
                    if let t = hit.file.docType { Text(t).font(.note).foregroundStyle(.secondary) }
                    Spacer(minLength: 0)
                    if let p = hit.page, !best {
                        Button("Page \(p)", action: open).buttonStyle(.sheafLink).font(.note).help(pageHelp(p))
                    }
                }
                Text(marked).font(.line).lineLimit(best ? 4 : 2)
                Text(place).font(.note).foregroundStyle(.secondary).lineLimit(1)
                if best {
                    HStack(spacing: Gap.small) {
                        Button(hit.page.map { "Open at page \($0)" } ?? "Open", action: open).buttonStyle(.sheafPrimary)
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: hit.file.path)]) }.buttonStyle(.sheafSecondary)
                    }
                    .padding(.top, Gap.small)
                }
            }
        }
        .padding(.vertical, best ? Gap.item : 0)
    }

    func pageHelp(_ p: Int) -> String {
        hit.file.ext.lowercased() == "pdf" ? "Open at page \(p) with the words highlighted" : "Open"
    }

    var place: String {
        hit.why + " · in " + ((hit.file.path as NSString).deletingLastPathComponent as NSString).lastPathComponent
    }

    /// The passage with the searched words marked, whole words only.
    var marked: AttributedString {
        let text = hit.passage.replacingOccurrences(of: "\n", with: " ")
        var out = AttributedString(text)
        let small: Set<String> = ["the", "a", "an", "of", "in", "for", "to", "my", "and", "on", "is", "with", "from", "about"]
        for w in words.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init) where w.count > 1 && !small.contains(w) {
            var from = text.startIndex
            while let r = text.range(of: "\\b" + NSRegularExpression.escapedPattern(for: w), options: [.regularExpression, .caseInsensitive], range: from..<text.endIndex) {
                if let a = Range(r, in: out) { out[a].swiftUI.backgroundColor = Theme.mark }
                from = r.upperBound
            }
        }
        return out
    }
}
