import SwiftUI
import AppKit
import SheafCore

/// Groups, editable by hand: drag a file (or a selection) onto another group, or use the
/// selection bar to move several at once. Moves made here are remembered and survive
/// automatic regrouping.
struct GroupsView: View {
    @ObservedObject var highlight = HighlightState.shared
    @EnvironmentObject var state: AppState
    @State private var picked: Set<Int64> = []
    @State private var naming = false
    @State private var newName = ""
    @State private var renaming: Cluster?
    @State private var dropTarget: Int64?
    /// Groups start collapsed; this holds the ones the user has opened (-1 is "Not in a collection").
    @State private var expanded: Set<Int64> = []
    @State private var groupFilter = ""
    /// The group header under the pointer: its buttons show only there, to keep the list calm.
    @State private var cache = GroupsCache()
    @AppStorage("visitedGroups") private var visitedGroups = false
    /// A group dropped on another: what to do is asked in a sheet.
    @State private var merging: MergeRequest?
    struct MergeRequest: Identifiable { let from: Int64; let to: Int64; var id: String { "\(from)-\(to)" } }
    @AppStorage("groupSort") private var groupSort = GroupSort.largest.rawValue

    enum GroupSort: String, CaseIterable {
        case largest = "Largest first", smallest = "Smallest first", name = "Name", recent = "Recently changed", space = "Most space"
    }

    /// The groups in the chosen order, narrowed by the filter.
    var shownClusters: [Cluster] {
        let key = "\(state.filesRevision)|\(state.clustersRevision)|\(groupFilter)|\(groupSort)"
        if cache.shownKey == key { return cache.shown }
        let value = computeShown()
        cache.shownKey = key; cache.shown = value
        return value
    }

    private func computeShown() -> [Cluster] {
        var list = state.clusters
        let q = groupFilter.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            list = list.filter { c in c.label.localizedCaseInsensitiveContains(q)
                || c.memberIDs.contains { state.allFiles[$0]?.name.localizedCaseInsensitiveContains(q) ?? false } }
        }
        func newest(_ c: Cluster) -> Double { c.memberIDs.compactMap { state.allFiles[$0]?.mtime }.max() ?? 0 }
        func bytes(_ c: Cluster) -> Int64 { c.memberIDs.compactMap { state.allFiles[$0]?.size }.reduce(0, +) }
        switch GroupSort(rawValue: groupSort) ?? .largest {
        case .largest: return list.sorted { ($0.memberIDs.count, $1.label) > ($1.memberIDs.count, $0.label) }
        case .smallest: return list.sorted { ($0.memberIDs.count, $0.label) < ($1.memberIDs.count, $1.label) }
        case .name: return list.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        case .recent: return list.sorted { (newest($0), $1.label) > (newest($1), $0.label) }
        case .space: return list.sorted { (bytes($0), $1.label) > (bytes($1), $0.label) }
        }
    }

    func toggle(_ id: Int64) { withAnimation(Motion.quick) { if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) } } }
    func chevron(_ id: Int64) -> some View {
        Button { toggle(id) } label: {
            SIcon("chevron.right")
                .font(.caption.weight(.semibold)).frame(width: 14).contentShape(Rectangle())
                .rotationEffect(.degrees(expanded.contains(id) ? 90 : 0))
        }
        .buttonStyle(.plain).foregroundStyle(.secondary)
        .accessibilityLabel(expanded.contains(id) ? "Collapse collection" : "Expand collection")
    }

    var loose: [FileRecord] {
        let key = "\(state.filesRevision)|\(state.clustersRevision)"
        if cache.looseKey == key { return cache.looseFiles }
        let value = computeLoose()
        cache.looseKey = key; cache.looseFiles = value
        return value
    }

    private func computeLoose() -> [FileRecord] {
        let grouped = Set(state.clusters.flatMap { $0.memberIDs })
        return state.files.filter { $0.status == .indexed && !grouped.contains($0.id) }.sorted { $0.name < $1.name }
    }

    func tick(_ f: FileRecord) { if picked.contains(f.id) { picked.remove(f.id) } else { picked.insert(f.id) } }

    /// Clicking a name shows its details; ⌘ or ⇧ click ticks it as well. Ticks are only
    /// ever changed by the tick circle or those modifier clicks, so several can be chosen.
    func click(_ f: FileRecord) {
        if !NSEvent.modifierFlags.intersection([.command, .shift]).isEmpty { tick(f) }
        state.selectedFileID = f.id
    }

    /// What a drag carries: the whole selection when the dragged file is part of it.
    func payload(_ f: FileRecord) -> String {
        (picked.contains(f.id) ? Array(picked) : [f.id]).map(String.init).joined(separator: ",")
    }

    func drop(_ items: [String], on group: Int64?) -> Bool {
        // A whole group dropped on another group: ask whether to merge or pick files.
        // "Not in a collection" takes part as -1, so it can be dropped on a group or receive one.
        if let g = items.first(where: { $0.hasPrefix("group:") }), let from = Int64(g.dropFirst(6)) {
            let to = group ?? -1
            guard to != from else { return false }
            if from == -1 && loose.isEmpty { return false }
            merging = MergeRequest(from: from, to: to)
            return true
        }
        let ids = items.flatMap { $0.split(separator: ",") }.compactMap { Int64($0) }
        guard !ids.isEmpty else { return false }
        state.move(ids, toGroup: group)
        picked = []
        return true
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                if !picked.isEmpty { selectionBar }
                if state.clusters.isEmpty && loose.isEmpty {
                    ContentUnavailableView {
                        Label("No collections yet", systemImage: "square.stack.3d.up")
                    } description: {
                        Text("Collections appear once your files are read.")
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    let count = Text(groupFilter.isEmpty ? "\(state.clusters.count) collections" : "\(shownClusters.count) of \(state.clusters.count) collections")
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                    let filterField = TextField("Filter collections or files", text: $groupFilter).textFieldStyle(.roundedBorder)
                    let sortMenu = Picker("Sort", selection: $groupSort) {
                        ForEach(GroupSort.allCases, id: \.rawValue) { Text($0.rawValue).tag($0.rawValue) }
                    }
                    .pickerStyle(.menu).fixedSize()
                    .help("Order of the collections")
                    let allOpen = !state.clusters.isEmpty && Set(state.clusters.map { $0.id }).isSubset(of: expanded)
                    let toggleAll = Button(allOpen ? "Collapse All" : "Expand All") {
                        expanded = allOpen ? [] : Set(state.clusters.map { $0.id } + [-1])
                    }
                    .buttonStyle(.sheafLink).font(.callout).lineLimit(1).fixedSize()
                    // One row when there is room; two when the file details are open beside the list.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { count; Spacer(minLength: 8); filterField.frame(width: 180); sortMenu; toggleAll }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 10) { count; Spacer(minLength: 8); sortMenu; toggleAll }
                            filterField.frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    Divider()
                    let facts = rowFacts()
                    let suggestedCounts = Dictionary(grouping: state.suggestions, by: \.clusterID).mapValues(\.count)
                    ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(shownClusters) { c in
                                CollectionHeaderRow(d: rowData(c, facts: facts, suggested: suggestedCounts[c.id] ?? 0), a: rowActions(c))
                                    .equatable()
                                    .help("Drag onto another collection to merge them")
                                    .id(c.id)
                                if expanded.contains(c.id) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        // One plain sentence; the longer reasoning is there on hover.
                                        let line = c.description.isEmpty ? c.rationale : c.description
                                        if !line.isEmpty {
                                            Text(line).font(.callout).foregroundStyle(.secondary)
                                                .help(c.rationale.isEmpty || c.description.isEmpty ? "" : c.rationale)
                                        }
                                        ForEach(c.memberIDs.compactMap { state.allFiles[$0] }.filter { !highlight.hideOthers || highlight.matches($0) }) { f in row(f, group: c.id, loose: c.weakIDs.contains(f.id)) }
                                        let more = (suggestedCounts[c.id] ?? 0) == 0 ? [] : state.suggestions.filter { $0.clusterID == c.id }
                                        if !more.isEmpty {
                                            Text("Might belong here, going by what you added yourself").font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                                            ForEach(more) { s in suggestionRow(s) }
                                        }
                                    }
                                    .padding(.leading, 22).padding(.vertical, 6)
                                    .transition(.opacity)
                                }
                                Divider()
                            }
                            HStack { chevron(-1)
                                TagButton(text: "Not in a collection", icon: "circle.dashed", tint: .gray, font: .callout.weight(.semibold)) { expanded.formSymmetricDifference([-1]) }
                                Text("\(loose.count) files").font(.caption).foregroundStyle(.secondary); Spacer()
                                if !expanded.contains(-1) { glimpse(loose.map(\.id)) } }
                                .padding(.vertical, 8)
                                .background(dropTarget == -1 ? Theme.accent.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 5))
                                .dropDestination(for: String.self) { items, _ in drop(items, on: nil) } isTargeted: { dropTarget = $0 ? -1 : (dropTarget == -1 ? nil : dropTarget) }
                                .draggable("group:-1") {
                                    Label("Not in a collection", systemImage: "circle.dashed")
                                        .padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                                }
                            if expanded.contains(-1) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Not in any group. Drop files here to take them out of a group.").font(.callout).foregroundStyle(.secondary)
                                    ForEach(loose.filter { !highlight.hideOthers || highlight.matches($0) }) { f in row(f, group: nil) }
                                }
                                .padding(.leading, 22).padding(.vertical, 6)
                            }
                        }
                        .padding(.horizontal, 14)
                    }
                    .onAppear { focus(proxy) }
                    .onChange(of: state.focusGroup) { _, _ in focus(proxy) }
                    }
                }
            }
            .frame(minWidth: 420)
            if state.showInspector, let f = state.selectedFile {
                FileDetailView(file: f).frame(minWidth: 280, idealWidth: 340, maxWidth: 680)   // drag the divider to widen
            }
        }
        .navigationTitle("Collections")
        .toolbar { ToolbarItem(placement: .automatic) { HighlightMenu() } }
        .onAppear { if !state.isSample && !state.clusters.isEmpty { visitedGroups = true } }   // the sample window does not tick your own steps
        .sheet(item: $moving) { m in moveList(m) }
        .sheet(item: $merging) { m in
            MergeSheet(from: m.from, to: m.to).environmentObject(state)
        }
        .alert("New Collection", isPresented: $naming) {
            TextField("Collection name", text: $newName)
            Button("Create") { state.newGroup(named: newName, with: Array(picked)); picked = [] }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The \(picked.count) selected file\(picked.count == 1 ? "" : "s") will move into it.") }
        .alert("Rename Collection", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Collection name", text: $newName)
            Button("Rename") { if let c = renaming { state.renameGroup(c.id, to: newName) }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    /// What a collection holds, at a glance. Photos show as a few overlapping pictures; everything else
    /// as one badge per kind of file (PDF, Word, text...), so the row says "a mix of these" without a wall of icons.
    @State private var combineFrom: Int64?
    struct MoveRequest: Identifiable { let ids: [Int64]; let from: Int64?; var id: String { ids.map(String.init).joined(separator: ",") } }
    @State private var moving: MoveRequest?

    /// Colours and glimpses for every collection, worked out once per change to the files or collections.
    func rowFacts() -> GroupsCache {
        let key = "\(state.filesRevision)|\(state.clustersRevision)"
        if cache.glimpseKey == key { return cache }
        var g: [Int64: CollectionGlimpse] = [:]
        for c in state.clusters {
            let files = c.memberIDs.compactMap { state.allFiles[$0] }.filter { !$0.missing }
            let (photos, kinds) = GlimpseCache.parts(files, revision: state.filesRevision)
            g[c.id] = CollectionGlimpse(photos: photos.prefix(4).map(\.path), kinds: Array(kinds.prefix(photos.isEmpty ? 4 : 2)),
                                        exts: files.map { $0.ext.lowercased() })
        }
        var colors: [Int64: Color] = [:]
        for (i, c) in state.allClusters.enumerated() { colors[c.id] = Palette.color(i) }
        cache.glimpses = g; cache.colors = colors; cache.glimpseKey = key
        return cache
    }

    func rowData(_ c: Cluster, facts: GroupsCache, suggested: Int) -> CollectionRowData {
        let g = facts.glimpses[c.id] ?? CollectionGlimpse()
        let lit: Int? = highlight.isOn ? { let e = highlight.exts; return g.exts.filter { e.contains($0) }.count }() : nil
        return CollectionRowData(
            id: c.id, label: c.label, tint: facts.colors[c.id] ?? Palette.color(0), count: c.memberIDs.count, suggested: suggested,
            photos: g.photos, kinds: g.kinds, lit: lit, litKind: (highlight.kind ?? "").lowercased(),
            expanded: expanded.contains(c.id), selected: state.libraryGroup == c.id, picking: !picked.isEmpty,
            allPicked: !picked.isEmpty && !c.memberIDs.isEmpty && Set(c.memberIDs).isSubset(of: picked),
            dropTargeted: dropTarget == c.id, combineOpen: combineFrom == c.id)
    }

    func rowActions(_ c: Cluster) -> CollectionRowActions {
        CollectionRowActions(
            toggle: { toggle(c.id) },
            open: { state.showInLibrary(group: c.id) },
            rename: { newName = c.label; renaming = c },
            showSuggested: { expanded.insert(c.id) },
            setCombineOpen: { combineFrom = $0 ? c.id : (combineFrom == c.id ? nil : combineFrom) },
            combineList: { AnyView(combineList(c.id)) },
            showInGraph: { state.showInGraph(group: c.id) },
            gather: { state.gather(c.id) },
            pickAll: {
                if Set(c.memberIDs).isSubset(of: picked) { picked.subtract(c.memberIDs) } else { picked.formUnion(c.memberIDs) }
            },
            drop: { drop($0, on: c.id) },
            targeted: { dropTarget = $0 ? c.id : (dropTarget == c.id ? nil : dropTarget) })
    }

    func moveList(_ m: MoveRequest) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(m.ids.count == 1 ? "Move to" : "Move \(m.ids.count) files to").font(.headline).padding(14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(state.clusters.filter { $0.id != m.from }) { o in
                        Button { state.move(m.ids, toGroup: o.id); picked = []; moving = nil } label: {
                            GroupPill(label: o.label, color: state.groupColor(o.id))
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
            }
            Divider()
            HStack { Spacer(); Button("Cancel") { moving = nil }.keyboardShortcut(.cancelAction) }.padding(12)
        }
        .frame(width: 320, height: 420)
    }

    func combineList(_ id: Int64) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Text("Combine with").font(.caption).foregroundStyle(.secondary).padding(.bottom, 4)
                ForEach(state.clusters.filter { $0.id != id }) { o in
                    Button { combineFrom = nil; merging = MergeRequest(from: id, to: o.id) } label: {
                        GroupPill(label: o.label, color: state.groupColor(o.id)).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).padding(.vertical, 3)
                }
                Divider().padding(.vertical, 4)
                Button("Not in a collection") { combineFrom = nil; merging = MergeRequest(from: id, to: -1) }.buttonStyle(.plain)
            }
            .padding(12)
        }
        .frame(width: 260, height: 340)
    }

    func glimpse(_ ids: [Int64]) -> some View {
        let files = ids.compactMap { state.allFiles[$0] }.filter { !$0.missing }
        let (photos, kinds) = GlimpseCache.parts(files, revision: state.filesRevision)
        let lit = files.filter { highlight.matches($0) }.count
        return HStack(spacing: 8) {
            if highlight.isOn {
                Text("\(lit) \((highlight.kind ?? "").lowercased())")
                    .font(.caption.weight(.semibold)).monospacedDigit()
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background((lit > 0 ? Theme.accent : Color.secondary).opacity(0.16), in: Capsule())
            }
            if !photos.isEmpty {
                HStack(spacing: -9) {
                    ForEach(Array(photos.prefix(4).enumerated()), id: \.element.id) { i, f in
                        FileIcon(path: f.path, size: 26)
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.page, lineWidth: 2))
                            .zIndex(Double(4 - i)).help(f.name)
                    }
                }
            }
            ForEach(kinds.prefix(photos.isEmpty ? 4 : 2), id: \.self) { e in
                TypeBadge(ext: e, size: 15).frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.card))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.primary.opacity(0.08)))
                    .help(e.isEmpty ? "Other files" : e.uppercased())
            }
        }
        .padding(.trailing, 6)
        .opacity(highlight.isOn && lit == 0 ? 0.35 : 1)
    }

    /// Opens the group another screen asked for and brings it into view.
    func focus(_ proxy: ScrollViewProxy) {
        guard let g = state.focusGroup else { return }
        expanded = [g]
        state.focusGroup = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { withAnimation { proxy.scrollTo(g, anchor: .top) } }
    }

    func suggestionRow(_ s: GroupSuggestion) -> some View {
        HStack(spacing: 6) {
            SIcon("sparkle").foregroundStyle(.secondary).frame(width: 16)
            if let f = state.allFiles[s.fileID] {
                FileIcon(path: f.path, size: 16)
                Button(f.name) { state.selectedFileID = f.id }.buttonStyle(.plain).lineLimit(1).previewOnHover(f.id)
            }
            Spacer()
            Button("Add") { state.accept(s) }.buttonStyle(.sheafPrimary).controlSize(.small)
            Button("Not this one") { state.dismiss(s) }.controlSize(.small).buttonStyle(.sheafLink)
        }
        .padding(.vertical, 1)
    }

    var selectionBar: some View {
        HStack(spacing: 14) {
            Text("\(picked.count) selected").font(.callout.weight(.semibold))
            Menu {
                ForEach(state.clusters) { c in
                    Button(c.label.isEmpty ? "Unnamed collection" : c.label) { state.move(Array(picked), toGroup: c.id); picked = [] }
                }
            } label: { Label("Move to", systemImage: "arrow.right.circle") }
                .menuStyle(.borderlessButton).fixedSize()
                .help("Move the selected files into another collection")
            Button { newName = ""; naming = true } label: { Label("New Collection", systemImage: "plus.square.on.square") }
                .help("Make a new collection from the selected files")
            Button { state.move(Array(picked), toGroup: nil); picked = [] } label: { Label("Ungroup", systemImage: "minus.circle") }
                .help("Take the selected files out of their collections")
            Button { let ids = Array(picked); picked = []; state.askToTrash(ids) } label: { Label("Trash", systemImage: "trash") }
                .help("Move the selected files to the Trash. You can put them back.")
            Spacer()
            Button { picked = [] } label: { SIcon("xmark.circle.fill").foregroundStyle(.secondary) }
                .help("Clear the selection")
        }
        .buttonStyle(.borderless)
        .labelStyle(.titleAndIcon)
        .font(.callout)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Theme.accent.opacity(0.12))
    }

    func row(_ f: FileRecord, group: Int64?, loose: Bool = false) -> some View {
        HStack(spacing: 6) {
          Button { tick(f) } label: {
                SIcon(picked.contains(f.id) ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(picked.contains(f.id) ? Theme.accent : Color.secondary.opacity(0.5))
                    .frame(width: 20, height: 18).contentShape(Rectangle())
          }
          .buttonStyle(.plain).accessibilityLabel(picked.contains(f.id) ? "Deselect file" : "Select file")
          Button { click(f) } label: {
            HStack(spacing: 6) {
                FileIcon(path: f.path, size: 16)
                Text(f.name).lineLimit(1)
                if let t = f.docType { Text(t).foregroundStyle(.secondary).lineLimit(1) }
                Spacer()
                if loose {
                    Text("Loose fit").font(.caption2).foregroundStyle(.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .overlay(Capsule().strokeBorder(.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [2, 2])))
                        .help("Linked to only a few files here. Drag it to a better collection, or leave it.")
                }
            }
            .padding(.vertical, 1)
            .contentShape(Rectangle())
            .fontWeight(state.selectedFileID == f.id ? .semibold : .regular)
          }
          .buttonStyle(.plain)
          .simultaneousGesture(TapGesture(count: 2).onEnded { state.openFile(f.id) })
        }
        .opacity(highlight.matches(f) ? 1 : 0.15)
        .previewOnHover(f.id)
        .draggable(payload(f))
        .dropDestination(for: String.self) { items, _ in drop(items, on: group) }
        .contextMenu {
            let ids = picked.contains(f.id) ? Array(picked) : [f.id]
            // One item that opens the list of collections, instead of a submenu of every collection on every row.
            Button(ids.count == 1 ? "Move to Collection" : "Move \(ids.count) Files to Collection") { moving = MoveRequest(ids: ids, from: group) }
            Button("New Collection from Selection") { picked = Set(ids); newName = ""; naming = true }
            if group != nil { Button("Remove from Collection") { state.move(ids, toGroup: nil); picked = [] } }
            Divider()
            Button("Let Sheaf Decide Again") { state.letSheafDecide(ids) }
        }
    }
}

struct FileLink: View {
    @EnvironmentObject var state: AppState
    let file: FileRecord
    var body: some View {
        Button { state.selectedFileID = file.id } label: {
            HStack(spacing: 6) {
                FileIcon(path: file.path, size: 16)
                Text(file.name).lineLimit(1)
                if let t = file.docType { Text(t).foregroundStyle(.secondary).lineLimit(1) }
                Spacer()
            }
            .contentShape(Rectangle())
            .fontWeight(state.selectedFileID == file.id ? .semibold : .regular)
        }
        .buttonStyle(.plain)
    }
}


/// Asked when one group is dropped on another: merge them all, or pick which files to move.
/// What to do when one group is dropped on another. Handles every combination:
/// combine all (under either name, both, or a new one), move files either way between the two,
/// or make a third group from files of both. "Not in a collection" (-1) can be either side.
/// The whole change is one step with one Undo, and nothing on disk moves.
struct MergeSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    let from: Int64
    let to: Int64

    init(from: Int64, to: Int64, start: Mode = .all) {
        self.from = from; self.to = to
        _mode = State(initialValue: start)
    }

    enum Mode: Hashable, CaseIterable { case all, some, new }
    enum NameChoice: Hashable { case target, source, both, custom }

    @State private var mode = Mode.all
    @State private var nameChoice = NameChoice.target
    @State private var customName = ""
    /// For "Move files": the files that end up on the right-hand side (the group dropped on).
    @State private var onRight: Set<Int64> = []
    /// For "New collection": the files picked from both sides.
    @State private var picked: Set<Int64> = []
    @State private var newName = ""
    @State private var link: GraphInsights.GroupLink?
    @State private var linkChecked = false

    static let loose: Int64 = -1
    var sourceIsLoose: Bool { from == Self.loose }
    var targetIsLoose: Bool { to == Self.loose }

    func cluster(_ id: Int64) -> Cluster? { state.clusters.first { $0.id == id } }
    func label(_ id: Int64) -> String {
        if id == Self.loose { return "Not in a collection" }
        let l = cluster(id)?.label ?? ""
        return l.isEmpty ? "Unnamed collection" : l
    }
    func members(_ id: Int64) -> [Int64] {
        if id == Self.loose {
            let grouped = Set(state.clusters.flatMap(\.memberIDs))
            return state.files.filter { !$0.missing && !grouped.contains($0.id) }.map(\.id)
        }
        return cluster(id)?.memberIDs ?? []
    }
    var sourceFiles: [Int64] { members(from) }
    var targetFiles: [Int64] { members(to) }
    func tint(_ id: Int64) -> Color { id == Self.loose ? .gray : state.groupColor(id) }

    // MARK: Names

    var bothName: String { "\(label(to)) & \(label(from))" }
    var mergedName: String {
        switch nameChoice {
        case .target: return label(to)
        case .source: return label(from)
        case .both: return bothName
        case .custom: return customName.trimmingCharacters(in: .whitespaces)
        }
    }
    /// A name already used by a group that is not part of this change.
    func taken(_ name: String, besides: Set<Int64>) -> Bool {
        let n = name.trimmingCharacters(in: .whitespaces).lowercased()
        return state.clusters.contains { !besides.contains($0.id) && $0.label.lowercased() == n }
    }

    // MARK: Body

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                TagButton(text: label(from), icon: from == Self.loose ? "circle.dashed" : "circle.fill", count: sourceFiles.count, tint: tint(from), font: .callout.weight(.semibold)) {}
                    .allowsHitTesting(false)
                SIcon("arrow.right").foregroundStyle(.secondary)
                TagButton(text: label(to), icon: to == Self.loose ? "circle.dashed" : "circle.fill", count: targetFiles.count, tint: tint(to), font: .callout.weight(.semibold)) {}
                    .allowsHitTesting(false)
            }
            relatedness
            Picker("", selection: $mode) {
                Text(targetIsLoose ? "Ungroup all" : (sourceIsLoose ? "Add all" : "Combine all")).tag(Mode.all)
                Text("Move some files").tag(Mode.some)
                if !sourceIsLoose || !targetIsLoose { Text("New collection from both").tag(Mode.new) }
            }
            .pickerStyle(.segmented).labelsHidden()

            switch mode {
            case .all: allPane
            case .some: somePane
            case .new: newPane
            }

            Text("Files stay where they are on disk. Undo reverses it.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(actionTitle) { apply(); dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(!canApply)
            }
        }
        .padding(20)
        .frame(width: mode == .all ? 540 : 620)
        .onAppear {
            onRight = Set(targetFiles)
            if !sourceIsLoose && !targetIsLoose {
                let ins = state.graphInsights()
                link = ins.groupLinks.first { ($0.a == from && $0.b == to) || ($0.a == to && $0.b == from) }
            }
            linkChecked = true
        }
    }

    /// Whether the two groups have anything in common, so an unlikely merge is flagged before it happens.
    @ViewBuilder var relatedness: some View {
        if linkChecked && !sourceIsLoose && !targetIsLoose {
            let n = link?.links ?? 0
            HStack(alignment: .top, spacing: 6) {
                SIcon(n >= 3 ? "checkmark.circle.fill" : (n > 0 ? "circle.lefthalf.filled" : "exclamationmark.triangle.fill"))
                    .foregroundStyle(n >= 3 ? .green : (n > 0 ? .secondary : .orange))
                Text(n >= 3 ? "Closely related: \(n) pairs of files are similar in meaning."
                     : n > 0 ? "Loosely related: \(n == 1 ? "1 pair" : "\(n) pairs") of files are similar."
                     : "Sheaf sees nothing in common between these collections. Combining them makes a mixed collection; moving some files may fit better.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Combine all

    @ViewBuilder var allPane: some View {
        if targetIsLoose {
            Text("All \(sourceFiles.count) files leave “\(label(from))”, which goes away. Sheaf won't put them back in a collection on its own.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(sourceIsLoose ? "All \(sourceFiles.count) loose files join “\(label(to))”."
                     : "One collection of \(Set(sourceFiles + targetFiles).count) files. Name it:")
                    .font(.callout).foregroundStyle(.secondary)
                if !sourceIsLoose {
                Picker("", selection: $nameChoice) {
                    Text("Keep “\(label(to))”").tag(NameChoice.target)
                    if !sourceIsLoose { Text("Use “\(label(from))”").tag(NameChoice.source) }
                    if !sourceIsLoose && bothName.count <= 48 { Text("“\(bothName)”").tag(NameChoice.both) }
                    Text("Another name").tag(NameChoice.custom)
                }
                .pickerStyle(.radioGroup).labelsHidden()
                if nameChoice == .custom {
                    TextField("Collection name", text: $customName).textFieldStyle(.roundedBorder)
                }
                if nameChoice != .target, taken(mergedName, besides: [from, to]) {
                    warning("Another collection is already called “\(mergedName)”. Pick a different name.")
                }
                }
            }
        }
    }

    // MARK: Move some files, either way

    var somePane: some View {
        let movedRight = sourceFiles.filter { onRight.contains($0) }
        let movedLeft = targetFiles.filter { !onRight.contains($0) }
        let leftEnds = (sourceFiles + targetFiles).filter { !onRight.contains($0) }
        let rightEnds = (sourceFiles + targetFiles).filter { onRight.contains($0) }
        return VStack(alignment: .leading, spacing: 8) {
            Text("Click a file to send it to the other side.").font(.callout).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 10) {
                column(from, files: leftEnds, toRight: true)
                column(to, files: rightEnds, toRight: false)
            }
            .frame(height: 260)
            HStack(spacing: 12) {
                if !movedRight.isEmpty { Text("\(movedRight.count) → \(label(to))").font(.caption) }
                if !movedLeft.isEmpty { Text("\(movedLeft.count) → \(label(from))").font(.caption) }
                Spacer()
                Button("Reset") { onRight = Set(targetFiles) }.buttonStyle(.sheafLink).font(.caption)
                    .disabled(movedLeft.isEmpty && movedRight.isEmpty)
            }
            if !sourceIsLoose && leftEnds.isEmpty { warning("“\(label(from))” will have no files left and goes away.") }
            if !targetIsLoose && rightEnds.isEmpty { warning("“\(label(to))” will have no files left and goes away.") }
        }
    }

    func column(_ id: Int64, files: [Int64], toRight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Circle().fill(tint(id)).frame(width: 8, height: 8)
                Text(label(id)).font(.caption.weight(.semibold)).lineLimit(1)
                Spacer()
                Text("\(files.count)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            List(files, id: \.self) { fid in
                let f = state.allFiles[fid]
                let moved = toRight ? targetFiles.contains(fid) : sourceFiles.contains(fid)
                Button {
                    if toRight { onRight.insert(fid) } else { onRight.remove(fid) }
                } label: {
                    HStack(spacing: 6) {
                        if !toRight { SIcon("arrow.left").font(.caption2).foregroundStyle(.secondary) }
                        if let f { FileIcon(path: f.path, size: 16) }
                        Text(f?.name ?? "").lineLimit(1).truncationMode(.middle)
                            .fontWeight(moved ? .semibold : .regular)
                        Spacer(minLength: 0)
                        if toRight { SIcon("arrow.right").font(.caption2).foregroundStyle(.secondary) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(moved ? "Moved here. Click to send it back." : "Send to the other side")
            }
            .listStyle(.bordered(alternatesRowBackgrounds: false))
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: A new group from both

    var newPane: some View {
        let all = sourceFiles + targetFiles.filter { !sourceFiles.contains($0) }
        return VStack(alignment: .leading, spacing: 8) {
            TextField("Name of the new collection", text: $newName).textFieldStyle(.roundedBorder)
            if taken(newName, besides: []) { warning("A collection called “\(newName.trimmingCharacters(in: .whitespaces))” already exists.") }
            Text("Tick the files for the new group. The rest stay where they are.").font(.callout).foregroundStyle(.secondary)
            List(all, id: \.self) { fid in
                let f = state.allFiles[fid]
                Toggle(isOn: Binding(get: { picked.contains(fid) }, set: { if $0 { picked.insert(fid) } else { picked.remove(fid) } })) {
                    HStack(spacing: 6) {
                        if let f { FileIcon(path: f.path, size: 16) }
                        Text(f?.name ?? "").lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Circle().fill(tint(sourceFiles.contains(fid) ? from : to)).frame(width: 7, height: 7)
                            .help("Now in “\(label(sourceFiles.contains(fid) ? from : to))”")
                    }
                }
            }
            .frame(height: 220)
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            let emptied = [from, to].filter { $0 != Self.loose && !members($0).isEmpty && members($0).allSatisfy { picked.contains($0) } }
            ForEach(emptied, id: \.self) { g in warning("“\(label(g))” will have no files left and goes away.") }
        }
    }

    func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Doing it

    var actionTitle: String {
        switch mode {
        case .all: return targetIsLoose ? "Ungroup \(sourceFiles.count) Files" : (sourceIsLoose ? "Add \(sourceFiles.count) Files" : "Combine")
        case .some:
            let n = sourceFiles.filter { onRight.contains($0) }.count + targetFiles.filter { !onRight.contains($0) }.count
            return n == 0 ? "Move Files" : (n == 1 ? "Move 1 File" : "Move \(n) Files")
        case .new: return "Make Collection"
        }
    }

    var canApply: Bool {
        switch mode {
        case .all:
            if targetIsLoose || sourceIsLoose { return !sourceFiles.isEmpty }
            return !mergedName.isEmpty && (nameChoice == .target || !taken(mergedName, besides: [from, to]))
        case .some:
            return sourceFiles.contains { onRight.contains($0) } || targetFiles.contains { !onRight.contains($0) }
        case .new:
            let n = newName.trimmingCharacters(in: .whitespaces)
            return !n.isEmpty && !picked.isEmpty && !taken(n, besides: [])
        }
    }

    func apply() {
        let a = label(from), b = label(to)
        switch mode {
        case .all:
            if targetIsLoose {
                let ids = sourceFiles
                state.regroup("Ungrouped “\(a)”") { try $0.removeFromGroups(fileIDs: ids) }
            } else if sourceIsLoose {
                let ids = sourceFiles
                state.regroup("Added \(ids.count) loose files to “\(b)”") { try $0.move(fileIDs: ids, toCluster: to) }
            } else {
                let name = mergedName
                let rename = nameChoice != .target
                let note = [cluster(to)?.description ?? "", cluster(from)?.description ?? ""].filter { !$0.isEmpty }
                state.regroup("Combined “\(a)” and “\(b)”") { store in
                    try store.mergeCluster(from, into: to)
                    if rename { try store.renameCluster(to, to: name) }
                    try store.setClusterNote(to, description: note.first ?? "",
                                             rationale: "You combined “\(b)” and “\(a)”." + (note.count > 1 ? " " + note[1] : ""))
                }
            }
        case .some:
            let right = sourceFiles.filter { onRight.contains($0) }
            let left = targetFiles.filter { !onRight.contains($0) }
            state.regroup("Moved files between “\(a)” and “\(b)”") { store in
                if !right.isEmpty { if targetIsLoose { try store.removeFromGroups(fileIDs: right) } else { try store.move(fileIDs: right, toCluster: to) } }
                if !left.isEmpty { if sourceIsLoose { try store.removeFromGroups(fileIDs: left) } else { try store.move(fileIDs: left, toCluster: from) } }
            }
        case .new:
            let ids = Array(picked), name = newName.trimmingCharacters(in: .whitespaces)
            state.regroup("Made the collection “\(name)”") { _ = try $0.createGroup(label: name, fileIDs: ids) }
        }
    }
}

/// Remembers the sorted group list and the loose files between redraws, until the data changes.
final class GroupsCache {
    var shownKey = ""; var shown: [Cluster] = []
    var glimpseKey = ""; var glimpses: [Int64: CollectionGlimpse] = [:]; var colors: [Int64: Color] = [:]
    var looseKey = ""; var looseFiles: [FileRecord] = []
}

/// Tracks the pointer for one row on its own, so hovering a row redraws only that row,
/// not the whole screen. A row that moved or went away starts clean.
struct HoverScope<Content: View>: View {
    let reset: Int
    @ViewBuilder let content: (Bool) -> Content
    @State private var hovering = false
    var body: some View {
        content(hovering)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onChange(of: reset) { _, _ in hovering = false }
    }
}

/// Which files in a collection are photos and which file types the rest are, worked out once per file list
/// instead of on every redraw of every row while scrolling.
@MainActor
enum GlimpseCache {
    private static var revision = -1
    private static var isPhoto: [String: Bool] = [:]
    static func parts(_ files: [FileRecord], revision rev: Int) -> ([FileRecord], [String]) {
        if rev != revision { revision = rev; isPhoto.removeAll(keepingCapacity: true) }
        var photos: [FileRecord] = [], kinds: [String] = []
        for f in files {
            let ext = (f.path as NSString).pathExtension.lowercased()
            let photo = isPhoto[ext] ?? { let p = TextExtractor.isImage(path: f.path, uti: nil); isPhoto[ext] = p; return p }()
            if photo { photos.append(f) } else if !kinds.contains(ext) { kinds.append(ext) }
        }
        return (photos, kinds)
    }
}
