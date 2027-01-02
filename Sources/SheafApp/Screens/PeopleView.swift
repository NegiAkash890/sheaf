import SwiftUI
import SheafCore

/// Everything about one person, place or organisation: the files that mention them, the names that
/// turn up alongside, and the collections they sit in. Names are read from the files on this Mac.
struct PeopleView: View {
    @EnvironmentObject var state: AppState
    @State private var names = GraphNames()
    /// False until the names have been worked out once, so "No names yet" is never shown while they load.
    @State private var loaded = false
    var kind: String { get { state.peopleKind } nonmutating set { state.peopleKind = newValue } }
    @Remembered("people.filter") private var filter = ""
    private var chosen: Int64? {
        get { state.openName }
        nonmutating set { state.openName = newValue }
    }
    /// The first name, when none is picked. Not a step for Back.
    private func pickFirst() { state.quietly { chosen = entries.first?.id } }
    /// The line that mentions the chosen name, for each file where it is written out.
    @State private var lines: [Int64: MentionLine] = [:]
    /// The books that show all their files, each as the name and the collection.
    @Remembered("people.open") private var openGroups: Set<[Int64]> = []

    static let kinds: [(id: String, label: String, icon: String)] = [
        ("person", "People", "person.2"), ("organisation", "Organisations", "building.2"), ("place", "Places", "mappin.and.ellipse")]

    var entries: [(id: Int64, name: String, count: Int)] {
        names.files.compactMap { id, files -> (Int64, String, Int)? in
            guard names.types[id] == kind, let n = names.names[id] else { return nil }
            if !filter.isEmpty, !n.localizedCaseInsensitiveContains(filter) { return nil }
            return (id, n, files.count)
        }
        .sorted { $0.2 != $1.2 ? $0.2 > $1.2 : $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
        .map { (id: $0.0, name: $0.1, count: $0.2) }
    }

    /// Opens on the name that was asked for from the quick panel or the search field.
    func takeFocus() {
        guard let id = state.focusName, names.names[id] != nil else { return }
        filter = ""
        state.quietly { chosen = id }
        DispatchQueue.main.async { state.focusName = nil }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("People").font(.bigTitle).tracking(-0.3).foregroundStyle(Theme.ink).padding(.bottom, Gap.item).accessibilityAddTraits(.isHeader)
                SheafTabs(options: Self.kinds.map { (value: $0.id, title: $0.label) }, selection: Binding(get: { kind }, set: { kind = $0 }))
                SheafField(prompt: "Filter names", text: $filter).padding(.vertical, Gap.item)
                if !loaded {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if names.files.isEmpty && state.stillWorking {
                    Color.clear          // the other side says what is going on
                } else if entries.isEmpty {
                    ContentUnavailableView(names.files.isEmpty ? "No names yet" : "No matches", systemImage: "person.crop.circle.badge.questionmark",
                                           description: Text(names.files.isEmpty ? "Names appear once Sheaf has read your files." : "Try another spelling.")).readable()
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 2) { ForEach(entries, id: \.id) { e in nameRow(e).id(e.id) } }.padding(.bottom, Gap.inside).keepsPlace("people-" + kind)
                        }
                        .focusable().focusEffectDisabled()
                        .onKeyPress(.downArrow) { step(1, proxy) }
                        .onKeyPress(.upArrow) { step(-1, proxy) }
                    }
                }
            }
            .padding(.horizontal, Gap.inside).padding(.top, Gap.panel)
            .frame(width: 304).frame(maxHeight: .infinity, alignment: .top)
            Rectangle().fill(Theme.hairline).frame(width: 1)
            detail.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .navigationTitle("People")
        .task(id: state.namesKey) {
            names = await state.confidentNames()
            loaded = true
            takeFocus()
            if chosen == nil || names.names[chosen ?? -1] == nil { pickFirst() }
        }
        .task(id: "\(chosen ?? 0)-\(loaded)-\(state.namesRevision)") {
            lines = [:]
            guard let id = chosen, let name = names.names[id], let files = names.files[id] else { return }
            let store = state.store
            let found = await Task.detached(priority: .userInitiated) { store.mentionLines(of: name, in: files) }.value
            if !Task.isCancelled { lines = found }
        }
        .onChange(of: kind) { _, k in if names.types[chosen ?? -1] != k { pickFirst() } }
        .onChange(of: state.focusName) { _, _ in takeFocus() }     // after the line above, so the name asked for wins
        .onAppear {
            if !loaded, let c = state.cachedConfidentNames() { names = c; loaded = true }
            takeFocus()
            if chosen == nil { pickFirst() }
        }
    }

    func step(_ d: Int, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        let all = entries
        guard !all.isEmpty else { return .ignored }
        let i = all.firstIndex { $0.id == chosen } ?? (d > 0 ? -1 : all.count)
        let next = all[min(max(i + d, 0), all.count - 1)].id
        chosen = next; proxy.scrollTo(next)
        return .handled
    }

    func nameRow(_ e: (id: Int64, name: String, count: Int)) -> some View {
        let on = chosen == e.id
        return Button { chosen = e.id } label: {
            HStack(spacing: 10) {
                Seal(name: e.name, type: names.types[e.id] ?? kind, size: 26)
                Text(e.name).font(.system(size: 14, weight: on ? .semibold : .medium)).lineLimit(1)
                Spacer(minLength: Gap.small)
                Text("\(e.count)").font(.line).monospacedDigit().opacity(on ? 1 : 0.65)
            }
            .foregroundStyle(on ? Color.white : Theme.ink)
            .padding(.horizontal, 10).frame(height: 38)
            .background(RoundedRectangle(cornerRadius: 5).fill(on ? Theme.deep : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    struct Part: Identifiable { let id: Int64; let group: Cluster?; let files: [FileRecord] }

    /// The files that mention the name, under the collection each one is in; files in none come last.
    func byCollection(_ files: [FileRecord]) -> [Part] {
        var home: [Int64: Int64] = [:]
        for c in state.clusters { for f in c.memberIDs where home[f] == nil { home[f] = c.id } }
        let g = Dictionary(grouping: files) { home[$0.id] ?? 0 }
        var out: [Part] = []
        for c in state.clusters { if let list = g[c.id] { out.append(Part(id: c.id, group: c, files: list)) } }
        out.sort { $0.files.count > $1.files.count }
        if let rest = g[0] { out.append(Part(id: 0, group: nil, files: rest)) }
        return out
    }

    @ViewBuilder var detail: some View {
        if let id = chosen, let name = names.names[id], let ids = names.files[id] {
            let files = ids.compactMap { state.allFiles[$0] }.sorted { max($0.ctime, $0.mtime) > max($1.ctime, $1.mtime) }
            let together = alongside(id, files: Set(ids))
            let type = names.types[id] ?? kind
            let order = byCollection(files).flatMap { p in openGroups.contains([id, p.group?.id ?? 0]) ? p.files : Array(p.files.prefix(6)) }.map(\.id)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Gap.page) {
                    HStack(spacing: Gap.inside) {
                        Seal(name: name, type: type, size: 76)
                        VStack(alignment: .leading, spacing: Gap.hair) {
                            Text(name).font(.pageTitle).tracking(-0.8).foregroundStyle(Theme.ink).textSelection(.enabled).lineLimit(2).minimumScaleFactor(0.7)
                                .accessibilityAddTraits(.isHeader)
                            HStack(spacing: 6) {
                                Text("In \(files.count) \(files.count == 1 ? "file" : "files")" + (together.isEmpty ? "" : ", often with")).foregroundStyle(Theme.soft)
                                ForEach(together.prefix(3), id: \.id) { t in
                                    Button(t.name) { kind = names.types[t.id] ?? kind; chosen = t.id }.buttonStyle(.sheafLink).fontWeight(.semibold)
                                }
                            }
                            .font(.line).lineLimit(1)
                        }
                    }
                    ForEach(byCollection(files)) { part in section(part.group, part.files) }
                }
                .padding(Gap.page)
                .frame(maxWidth: 1100, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .keepsPlace("name-\(id)")
            }
            .onChange(of: order, initial: true) { _, o in state.shownOrder[.people] = o }
            .id(id)
        } else if !loaded {
            Color.clear
        } else if names.files.isEmpty && state.stillWorking {
            WhileYouWait(coming: "People, organisations and places appear here as your files are read.")
        } else {
            ContentUnavailableView("Pick a name", systemImage: "person.crop.rectangle.stack",
                                   description: Text("See every file that mentions them, across all your folders.")).readable()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// One collection as a book, with its files and the words that mention the name beside it.
    func section(_ c: Cluster?, _ files: [FileRecord]) -> some View {
        let key = [chosen ?? 0, c?.id ?? 0]
        let shown = openGroups.contains(key) ? files : Array(files.prefix(6))
        return HStack(alignment: .top, spacing: Gap.panel) {
            if let c {
                ShelfBook(cluster: c, cloth: state.cloth(c.id), width: 92) { state.showGroup(c.id) }
            } else {
                LooseSheets(count: files.count, width: 92)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(shown) { f in mention(f); Rule() }
                if files.count > shown.count {
                    Button("Show \(files.count - shown.count) More") { openGroups.insert(key) }.buttonStyle(.sheafLink).font(.lineStrong).padding(.top, Gap.item)
                }
            }
        }
    }

    func mention(_ f: FileRecord) -> some View {
        VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: Gap.item) {
            FileIcon(path: f.path, size: 26)
            Text(f.name).font(.lineStrong).lineLimit(1).truncationMode(.middle).frame(width: 210, alignment: .leading)
            Group {
                if let m = lines[f.id] { Text(marked(m)) }
                else { Text([f.shownType, f.source.map { "from \($0)" }].compactMap { $0 }.joined(separator: " · ")) }
            }
            .font(.system(size: 13)).foregroundStyle(Theme.soft).lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7).padding(.horizontal, Gap.small).frame(minHeight: 42)
        .background(state.selectedFileID == f.id ? Theme.sage.opacity(0.6) : .clear)
        if state.selectedFileID == f.id { RowActions(id: f.id, leading: 26 + Gap.item + Gap.small) }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { state.openFile(f.id) }
        .onTapGesture { state.selectedFileID = f.id }
        .previewOnHover(f.id)
        .fileCard(f.id)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }

    /// Other names found in the same files, most shared first.
    func alongside(_ id: Int64, files: Set<Int64>) -> [(id: Int64, name: String)] {
        var score: [Int64: Int] = [:]
        for (other, fs) in names.files where other != id {
            let n = fs.reduce(0) { $0 + (files.contains($1) ? 1 : 0) }
            if n >= 2 { score[other] = n }
        }
        return score.sorted { $0.value > $1.value }.prefix(8).compactMap { kv in names.names[kv.key].map { (id: kv.key, name: $0) } }
    }
}
