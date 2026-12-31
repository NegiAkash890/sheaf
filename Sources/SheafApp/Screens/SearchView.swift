import SwiftUI
import AppKit
import SheafCore

extension FoundBy {
    /// On a result, and on the tab that shows only those results.
    var label: String { switch self { case .text: "Text"; case .meaning: "Meaning"; case .photo: "Photo" } }
    var title: String { self == .photo ? "Photos" : label }
    var help: String {
        switch self {
        case .text: "Words you typed are in the file or its name"
        case .meaning: "The file is about what you typed, whatever words it uses"
        case .photo: "The picture shows what you typed"
        }
    }
}

struct SearchView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
          band
          HSplitView {
            VStack(spacing: 0) {
                let mention = CollectionMention.parse(state.hitsQuery, in: state.clusters)
                let kinds = QueryFilters.parse(mention?.rest ?? state.hitsQuery).filters
                // Set aside when nothing of that kind fitted; the line below says so.
                let beyond = state.hits.first?.beyondKind == true && state.scope == nil
                let understood = beyond ? [] : kinds
                if beyond {
                    Text("No \(kinds.map { $0.label }.joined(separator: " or ")) match, so these are from every kind of file.")
                        .font(.note).foregroundStyle(Theme.soft).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Gap.page).padding(.top, Gap.item)
                }
                if (!understood.isEmpty || mention != nil) && state.scope == nil {
                    // What Sheaf took as a filter rather than as words to find; ✕ takes it back out.
                    HStack(spacing: 6) {
                        Text("Showing").font(.note).foregroundStyle(Theme.soft)
                        if let mention {
                            HStack(spacing: 4) {
                                SmallBook(cloth: state.cloth(mention.id), size: 14)
                                Text("In \(mention.label)").font(.noteStrong)
                                if !mention.rest.isEmpty {
                                    Button { state.query = mention.rest; state.runSearch() } label: { SIcon("xmark").font(.noteStrong) }
                                        .buttonStyle(.plain).help("Search every collection")
                                }
                            }
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Theme.sage)
                        }
                        ForEach(understood) { f in
                            HStack(spacing: 4) {
                                Text(f.label).font(.noteStrong)
                                Button {
                                    state.query = state.query.replacingOccurrences(of: f.words, with: " ", options: .caseInsensitive)
                                        .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
                                    state.runSearch()
                                } label: { SIcon("xmark").font(.noteStrong) }
                                .buttonStyle(.plain).help("Remove this filter")
                            }
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Theme.sage)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, Gap.page).padding(.top, Gap.item)
                }
                // The title already says what is shown ("Files that mention NGO"); this only offers the way back.
                if state.scope != nil, !state.query.trimmingCharacters(in: .whitespaces).isEmpty {
                    HStack {
                        Button("Back to Results for “\(state.query)”") { state.runSearch() }
                            .buttonStyle(.sheafSecondary).controlSize(.small)
                        Spacer()
                    }
                    .padding(.horizontal, Gap.page).padding(.top, Gap.item)
                }
                if state.hits.first?.wordsOnly == true && !state.searching {
                    Label(state.settingUp ? "Matching exact words for now. Search by meaning starts when the AI finishes downloading."
                          : state.searchReady ? "Matching exact words while your files are being read. Search again afterwards to search by meaning too."
                          : "Matching exact words only. Set up the local AI in Settings to also search by meaning.", systemImage: "textformat.abc")
                        .font(.note).foregroundStyle(Theme.soft)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Gap.page).padding(.top, Gap.item)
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
                    }.readable()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    let ways = state.foundWays
                    if ways.count > 1 {
                        HStack {
                            SheafTabs(options: [(FoundBy?.none, "All \(state.visibleHits.count)")] + ways.map { (Optional($0.way), "\($0.way.title) \($0.count)") }, selection: $state.foundBy)
                                .fixedSize(horizontal: true, vertical: false)
                                .help("Text: the words you typed are in the file or its name. Meaning: it is about what you typed. Photos: the picture shows it.")
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, Gap.page).padding(.top, Gap.item)
                    }
                    // Every row of a list is measured before the first is drawn, so a long answer comes in parts: the next part when
                    // the end of this one comes into sight.
                    let all = state.listedHits, key = state.hitsQuery + "|" + (state.scope ?? "") + "|" + (state.foundBy?.rawValue ?? "")
                    let room = roomFor.key == key ? roomFor.rows : 24, words = self.words
                    List(selection: $state.selectedFileID) {
                      ForEach(all.prefix(room)) { h in
                        HStack(alignment: .top, spacing: Gap.inside) {
                            FileIcon(path: h.file.path, size: 40)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: Gap.small) {
                                    Text(h.file.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength: Gap.small)
                                    if let p = h.page {
                                        Button("Page \(p)") { state.openHit(h) }.buttonStyle(.sheafLink).font(.noteStrong)
                                            .help(h.file.ext.lowercased() == "pdf" ? "Open at page \(p) with the words highlighted" : "Open")
                                    }
                                }
                                Text(marked(h.passage.replacingOccurrences(of: "\n", with: " "), words: words)).font(.line).lineLimit(2)
                                HStack(spacing: Gap.small) {
                                    ForEach(FoundBy.allCases.filter { h.foundBy.contains($0) }, id: \.self) { w in
                                        Text(w.label).font(.noteStrong).foregroundStyle(Theme.ink).fixedSize()
                                            .padding(.horizontal, 6).padding(.vertical, 1).background(Theme.sage)
                                            .help(w.help)
                                    }
                                    Text(h.why + " · in " + ((h.file.path as NSString).deletingLastPathComponent as NSString).lastPathComponent)
                                        .font(.note).foregroundStyle(Theme.soft).lineLimit(1)
                                }
                            }
                        }
                        .padding(.vertical, 10)
                        .contentShape(Rectangle()).previewOnHover(h.file.id).fileCard(h.file.id)
                        .listRowInsets(EdgeInsets(top: 0, leading: Gap.inside, bottom: 0, trailing: Gap.inside))
                        .listRowSeparatorTint(Theme.hairline)
                        .tag(h.file.id)
                      }
                      if room < all.count {
                        Color.clear.frame(height: 1).listRowSeparator(.hidden).onAppear { roomFor = (key, room + 40) }.id(room)
                      } else if state.hiddenHitCount > 0 {
                        // The ranking cuts off where files stop looking relevant; this lets the person go further.
                        HStack {
                            Spacer()
                            Button("Show \(min(20, state.hiddenHitCount)) More") { state.moreShown += 20 }
                            if state.hiddenHitCount > 20 {
                                Button("Show All \(state.hiddenHitCount)") { state.moreShown += state.hiddenHitCount }
                            }
                            Text("less close matches").font(.note).foregroundStyle(Theme.soft)
                            Spacer()
                        }
                        .buttonStyle(.sheafLink).padding(.vertical, 6)
                      }
                    }
                    .listStyle(.plain).scrollContentBackground(.hidden).listKeepsPlace("search-" + key).padding(.horizontal, Gap.item)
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
            .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
            if state.showInspector, let f = state.selectedFile {
                FileDetailView(file: f).frame(minWidth: 280, idealWidth: 340, maxWidth: 680)   // drag the divider to widen
            }
          }
        }
        .navigationTitle("Search")
    }

    /// How many of the results are in the list so far, and of which search.
    @Remembered("search.rows") private var roomFor: (key: String, rows: Int) = ("", 24)

    /// The words that were searched for, to mark in what was found. Short joining words are left alone.
    var words: [String] {
        guard state.scope == nil else { return [] }
        let small: Set<String> = ["the", "and", "for", "with", "from", "that", "this", "does", "when", "what", "where", "who", "are", "was", "how", "did", "has", "have", "about"]
        let asked = CollectionMention.parse(state.hitsQuery, in: state.clusters)?.rest ?? state.hitsQuery
        return asked.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 2 && !small.contains($0.lowercased()) }
    }

    /// What was searched for, and the collections and names that match it.
    var band: some View {
        InkHeader(state.scope ?? (state.searched && !state.hitsQuery.isEmpty ? "“\(state.hitsQuery)”" : "Search"),
                  detail: state.searched && state.things.isEmpty && !state.hits.isEmpty ? "\(state.hits.count) \(state.hits.count == 1 ? "file" : "files")" : "",
                  below: {
            if !state.things.isEmpty {
                FlowLayout(spacing: Gap.inside) {
                    ForEach(state.things) { t in
                        if t.kind == .group {
                            BookName(label: t.name, cloth: state.cloth(t.refID), count: t.fileCount, onInk: true) { state.show(t) }
                        } else {
                            SealName(name: t.name, type: t.detail, count: t.fileCount, onInk: true, size: 24) { state.show(t) }
                        }
                    }
                }
                .padding(.top, Gap.small)
            }
        }, actions: { if state.searching { ProgressView().controlSize(.small) } })
    }
}
