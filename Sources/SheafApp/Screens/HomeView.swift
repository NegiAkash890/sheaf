import SwiftUI
import SheafCore

/// Home: find something, make folders, or open a collection, a date or a person.
struct HomeView: View {
    @EnvironmentObject var state: AppState
    @State private var dates: [RadarItem] = []
    @State private var people: [(id: Int64, name: String, count: Int)] = []
    /// The charts and totals that used to open first. One click away for whoever wants them.
    @State private var showNumbers = false

    var body: some View {
        Group {
            if state.roots.isEmpty {
                ContentUnavailableView {
                    Label("No folders yet", systemImage: "folder.badge.plus")
                } description: {
                    Text("Add a folder to begin.")
                } actions: {
                    Button("Add Folder") { state.addFolder() }.buttonStyle(.sheafPrimary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if showNumbers {
                VStack(alignment: .leading, spacing: 0) {
                    Button("Back to Home") { showNumbers = false }.buttonStyle(.sheafLink).font(.lineStrong)
                        .padding(.horizontal, Gap.panel).padding(.top, Gap.inside)
                    OverviewView()
                }
            } else {
                page
            }
        }
        .navigationTitle("Home")
        .task(id: "\(state.files.count)-\(state.graphRevision)") {
            let store = state.store
            dates = await Task.detached(priority: .userInitiated) { store.radar() }.value
            let names = await state.confidentNames()
            guard !Task.isCancelled else { return }
            people = names.files
                .filter { names.types[$0.key] == "person" }
                .compactMap { id, files in names.names[id].map { (id: id, name: $0, count: files.count) } }
                .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
        }
    }

    var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Gap.section) {
                VStack(alignment: .leading, spacing: Gap.inside) {
                    Text("What are you looking for?").font(.pageTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                    HomeSearchField(state: state)
                }
                WishlistCard()
                nextStep
                HStack(alignment: .top, spacing: Gap.section) {
                    collections.frame(maxWidth: .infinity, alignment: .topLeading)
                    if !dates.isEmpty || !people.isEmpty {
                        VStack(alignment: .leading, spacing: Gap.section) {
                            if !dates.isEmpty { radar }
                            if !people.isEmpty { names }
                        }
                        .frame(width: 264, alignment: .topLeading)
                    }
                }
                Button("Your files in numbers") { showNumbers = true }.buttonStyle(.sheafLink).font(.line)
            }
            .pageMargins(bottom: Gap.page)
            .frame(maxWidth: 1120, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: What to do next

    var toMove: Int { state.planOps.filter { $0.status == "proposed" }.count }
    var movedBefore: Bool { state.transactions.contains { $0.moveCount > 0 && $0.state == "applied" } }

    @ViewBuilder var nextStep: some View {
        if !state.clusters.isEmpty {
            let n = state.clusters.count
            DeepPanel(movedBefore ? "Put new files into your folders" : (n == 1 ? "Turn this collection into a folder" : "Turn these \(n) collections into folders"),
                      detail: (toMove > 0 ? "\(toMove) \(toMove == 1 ? "file" : "files") would move. " : "") + "Nothing moves until you say so.") {
                Button(movedBefore ? "See the moves" : "Make folders") { state.makeFolders() }.buttonStyle(.sheafLight)
            }
        } else if state.busy {
            DeepPanel("Sheaf is reading your files", detail: "Collections appear here as files are read.") { EmptyView() }
        } else if state.pendingCount > 0 {
            DeepPanel(state.pendingCount == 1 ? "1 file to read" : "\(state.pendingCount) files to read", detail: "Reading happens on this Mac. Nothing moves.") {
                Button("Read files") { state.understand() }.buttonStyle(.sheafLight)
            }
        }
    }

    // MARK: Collections

    var collections: some View {
        let all = state.clusters.sorted { ($0.memberIDs.count, $1.label) > ($1.memberIDs.count, $0.label) }
        return VStack(alignment: .leading, spacing: Gap.inside) {
            BlockHeader(title: "Collections", link: all.count > 6 ? "See all \(all.count)" : (all.isEmpty ? nil : "Open Graph")) {
                if all.count > 6 { state.showAllCollections() } else { state.graphPath = []; state.section = .graph }
            }
            if all.isEmpty {
                Text("Files that belong together are gathered here once they are read.").font(.line).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 168), spacing: Gap.inside)], spacing: Gap.inside) {
                    ForEach(all.prefix(6)) { c in
                        HomeCollectionCard(collection: c, files: c.memberIDs.compactMap { state.allFiles[$0] }.filter { !$0.missing },
                                       tint: state.groupColor(c.id), revision: state.filesRevision) { state.showGroup(c.id) }
                    }
                }
            }
        }
    }

    // MARK: Radar and People

    /// The last date that passed, if it was recent, then the next ones.
    var soon: [RadarItem] {
        let now = Date()
        let passed = dates.filter { (-60..<0).contains($0.daysLeft(from: now)) }.suffix(1)
        return Array(passed) + dates.filter { $0.daysLeft(from: now) >= 0 }.prefix(3 - passed.count)
    }

    var radar: some View {
        VStack(alignment: .leading, spacing: Gap.small) {
            BlockHeader(title: "Radar", link: dates.count > 3 ? "See all \(dates.count)" : "Open") { state.section = .radar }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(soon) { item in
                    let days = item.daysLeft()
                    HoverRowButton { state.selectedFileID = item.fileID; state.section = .radar } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(item.headline).font(.lineStrong).lineLimit(2)
                            Text(RadarItem.when(days)).font(.note).foregroundStyle(days < 0 ? Theme.late : .secondary)
                        }
                    }
                }
            }
        }
    }

    var names: some View {
        VStack(alignment: .leading, spacing: Gap.inside) {
            BlockHeader(title: "People", link: "See all") { state.peopleKind = "person"; state.section = .people }
            FlowLayout(spacing: Gap.small) {
                ForEach(people.prefix(6), id: \.id) { p in
                    NameChip(text: p.name, count: p.count) { state.openName(p.id, type: "person") }
                }
            }
        }
    }
}

extension RadarItem {
    /// "in 82 days", "today", "17 days ago".
    static func when(_ days: Int) -> String {
        switch days {
        case 0: return "today"
        case 1: return "tomorrow"
        case -1: return "yesterday"
        case ..<0: return "\(-days) days ago"
        default: return "in \(days) days"
        }
    }
}

/// The large search field on Home. It fills the same query as the toolbar's, so both lead to the same results.
struct HomeSearchField: View {
    @ObservedObject var state: AppState
    @FocusState private var focused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        HStack(spacing: Gap.item) {
            SIcon("magnifyingglass").font(.system(size: 17)).foregroundStyle(Theme.accent)
            TextField("Describe it: the flat rent agreement", text: $state.query)
                .textFieldStyle(.plain).font(.line).focused($focused)
                .onSubmit {
                    guard !state.query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                    state.runSearch(); state.section = .search
                }
                .accessibilityLabel("Search your files")
        }
        .padding(.horizontal, Gap.inside).frame(height: 52)
        .background(shape.fill(Theme.card))
        .overlay(shape.stroke(focused ? Theme.accent : Theme.edge, lineWidth: focused ? 2 : 1))
        .contentShape(shape)
        .onTapGesture { focused = true }
    }
}

/// One collection on Home: what kinds of files it holds, its name and its size.
struct HomeCollectionCard: View {
    let collection: Cluster
    let files: [FileRecord]
    let tint: Color
    let revision: Int
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        let (photos, kinds) = GlimpseCache.parts(files, revision: revision)
        let shownPhotos = photos.prefix(kinds.isEmpty ? 3 : 1)
        Button(action: open) {
            VStack(alignment: .leading, spacing: Gap.inside) {
                HStack(spacing: Gap.hair) {
                    ForEach(shownPhotos) { f in FileIcon(path: f.path, size: 40) }
                    ForEach(kinds.prefix(3 - shownPhotos.count), id: \.self) { e in KindTile(ext: e, tint: tint) }
                }
                .frame(height: 40)
                VStack(alignment: .leading, spacing: 0) {
                    Text(collection.label.isEmpty ? "Naming" : collection.label).font(.lineStrong).lineLimit(1).truncationMode(.tail)
                    Text(files.count == 1 ? "1 file" : "\(files.count) files").font(.note).foregroundStyle(.secondary)
                }
            }
            .padding(Gap.inside)
            .frame(maxWidth: .infinity, alignment: .leading)
            .whitePanel()
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(hovering ? Theme.accent.opacity(0.6) : .clear))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(collection.label)
    }
}

/// A row that takes a soft background under the pointer. Its text stays on the page margin; the background reaches past it.
struct HoverRowButton<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let label: Content
    @State private var hovering = false

    init(action: @escaping () -> Void, @ViewBuilder label: () -> Content) { self.action = action; self.label = label() }

    var body: some View {
        Button(action: action) {
            label
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, Gap.small).padding(.horizontal, Gap.item)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? Theme.sage.opacity(0.5) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .padding(.horizontal, -Gap.item)
    }
}
