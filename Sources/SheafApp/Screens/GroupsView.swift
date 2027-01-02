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
    @State private var renaming: Cluster?
    @State private var stamping: Int64?
    @State private var dropTarget: Int64?
    /// The book that is open (-1 is "Not in a collection"). Nil shows the whole bookcase.
    private var opened: Int64? {
        get { state.openBook }
        nonmutating set { state.openBook = newValue }
    }
    @State private var lifeAreas = false
    @State private var chapterName: ChapterName?
    /// Chapters that are folded away, and the one files are held over.
    @Remembered("groups.closed") private var closed: Set<String> = []
    @State private var chapterTarget: String?
    @Remembered("groups.filter") private var groupFilter = ""
    private var cache: GroupsCache { state.groupsCache }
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
        var q = groupFilter.trimmingCharacters(in: .whitespaces)
        if q.hasPrefix("@") { q = String(q.dropFirst()) }      // "@goa" works here as it does in search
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

    static let looseID: Int64 = -1
    /// How wide the shelf is, so its books can be as big as the room allows.
    @State private var shelfRoom: CGFloat = 0
    /// The leftmost book on the shelf, so the arrows know what is out of sight.
    @Remembered("groups.firstBook") private var firstBook: Int64? = nil
    /// Books on the open shelf share the whole width between them. When they would get too small, as many as fit whole are
    /// shown and the arrows at the ends turn to the rest.
    var shelfPlan: (width: CGFloat, visible: Int) {
        let n = max(1, shelfIDs.count), room = shelfRoom - Gap.page * 2, least: CGFloat = 140, most: CGFloat = 190
        func width(_ k: Int) -> CGFloat { (room - Gap.item * CGFloat(k - 1)) / CGFloat(k) / Book.outer(1) }
        guard room > 200 else { return (least, n) }
        if width(n) >= least { return (min(width(n), most), n) }
        let k = max(1, Int((room + Gap.item) / (Book.outer(least) + Gap.item)))
        return (min(width(k), most), k)
    }
    var shelfIDs: [Int64] { shownClusters.map(\.id) + (loose.isEmpty || !groupFilter.isEmpty ? [] : [Self.looseID]) }

    /// Few enough collections to stand on one shelf: the first one is open from the start.
    var few: Bool { state.clusters.count <= 8 }
    var openCluster: Cluster? { opened.flatMap { id in state.clusters.first { $0.id == id } } }

    /// Opens a book, or the first one when there are only a few and nothing is open.
    func settle() {
        state.quietly {
            // One that is only out of sight, because another folder is being shown, is back in a moment.
            if let id = opened, id != Self.looseID, openCluster == nil, !state.allClusters.contains(where: { $0.id == id }) { opened = nil }
            if opened == Self.looseID, loose.isEmpty { opened = nil }
            if opened == nil, few { opened = shownClusters.first?.id ?? (loose.isEmpty ? nil : Self.looseID) }
        }
    }

    var loose: [FileRecord] {
        let key = "\(state.filesRevision)|\(state.clustersRevision)"
        if cache.looseKey == key { return cache.looseFiles }
        let value = computeLoose()
        cache.looseKey = key; cache.looseFiles = value
        return value
    }

    private func computeLoose() -> [FileRecord] {
        state.files.filter { $0.status == .indexed && state.cluster(of: $0.id) == nil }.sorted { $0.name < $1.name }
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
        VStack(spacing: 0) {
            InkHeader("Collections", detail: summary) {
                HStack(spacing: 20) {
                    Button { lifeAreas = true } label: {
                        Text("Life Areas").font(.lineStrong).lineLimit(1).fixedSize().foregroundStyle(.white).frame(height: 34)
                            .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.55)).frame(height: 1.5) }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                        .help("Browse by study, work, home and more")
                    SheafField(prompt: "Filter collections or files", text: $groupFilter, onInk: true).frame(width: 214)
                    Menu {
                        Picker("Sort", selection: $groupSort) { ForEach(GroupSort.allCases, id: \.rawValue) { Text($0.rawValue).tag($0.rawValue) } }
                            .pickerStyle(.inline).labelsHidden()
                    } label: { InkMenuLabel(text: groupSort) }
                        .plainMenu().help("Order of the collections")
                    HighlightMenu()
                }
            }
            HSplitView {
                VStack(spacing: 0) {
                    if !picked.isEmpty { selectionBar }
                    if state.clusters.isEmpty && state.stillWorking {
                        WhileYouWait(coming: "Your collections appear here once the files are read.")
                    } else if state.clusters.isEmpty && loose.isEmpty {
                        ContentUnavailableView {
                            Label("No collections yet", systemImage: "square.stack.3d.up")
                        } description: {
                            Text("Collections appear once your files are read.")
                        }.readable()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let id = opened, id == Self.looseID || openCluster != nil {
                        shelf(id)
                        page(id)
                    } else {
                        bookcase
                    }
                }
                .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                if state.showInspector, let f = state.selectedFile {
                    FileDetailView(file: f).frame(minWidth: 280, idealWidth: 340, maxWidth: 680)   // drag the divider to widen
                }
            }
        }
        .onAppear { focus(); settle() }
        .onChange(of: opened, initial: true) { _, id in
            if id == nil { state.bookGrids = [] }
            if let id, id != Self.looseID { state.finish(.collection) }
        }
        .onChange(of: state.focusGroup) { _, _ in focus() }
        .onChange(of: state.clustersRevision) { _, _ in settle() }
        .onChange(of: picked, initial: true) { _, p in Moving.shared.chosen = Array(p) }
        .onChange(of: tray.done) { _, _ in picked = [] }
        .onChange(of: tray.merge) { _, m in
            guard let m else { return }
            tray.merge = nil
            // The question opens once the drag is over.
            Ask.later { merging = MergeRequest(from: m.from, to: m.to) }
        }
        .navigationTitle("Collections")
        .sheet(isPresented: $lifeAreas) { LifeBrowser().environmentObject(state) }
        .sheet(item: $merging) { m in
            MergeSheet(from: m.from, to: m.to).environmentObject(state)
        }
        .sheet(isPresented: $naming) { CollectionNameDialog(collection: nil, files: Array(picked)) { picked = [] }.environmentObject(state) }
        .sheet(item: $renaming) { c in CollectionNameDialog(collection: c).environmentObject(state) }
    }

    @State private var combineFrom: Int64?
    @ObservedObject private var tray = TrayNews.shared

    var summary: String {
        let n = state.clusters.count
        if !groupFilter.isEmpty { return "\(shownClusters.count) of \(n) collections" }
        return "\(n) \(n == 1 ? "collection" : "collections"), \(state.placedCount) files"
    }

    // MARK: Books

    /// One collection as a book: click to open it, drop a file or another book on it, drag it onto another to merge them.
    func book(_ c: Cluster, width: CGFloat) -> some View {
        let lit = !highlight.isOn || c.memberIDs.contains { state.allFiles[$0].map(highlight.matches) ?? false }
        let on = opened == c.id
        // A tappable shape rather than a button: a button would keep the mouse, and the book could not be dragged.
        return LiftingBook(label: c.label, count: c.memberIDs.count, cloth: state.cloth(c.id), logo: width >= 100 ? state.coverStamp(c.label) : nil, width: width, on: on)
        .overlay(alignment: .topTrailing) { if let d = state.doubts[c.id] { DoubtTag(doubt: d).offset(x: width * 0.03, y: -width * 0.05).transition(.opacity) } }
        .onTapGesture { opened = c.id }
        .accessibilityAction { opened = c.id }
        .opacity(lit ? 1 : 0.3)
        .overlay { if dropTarget == c.id { RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.accent, lineWidth: 3).padding(-4) } }
        .dropDestination(for: String.self) { items, _ in drop(items, on: c.id) } isTargeted: { dropTarget = $0 ? c.id : (dropTarget == c.id ? nil : dropTarget) }
        .carried({ "group:\(c.id)" }) { Book(label: c.label, count: c.memberIDs.count, cloth: state.cloth(c.id), width: 74) }
        .popover(isPresented: Binding(get: { stamping == c.id }, set: { if !$0 { stamping = nil } }), arrowEdge: .bottom) { LogoPicker(collection: c) { stamping = nil } }
        .rightClickCard { done in bookCard(c, done: done) }
        .help(c.description.isEmpty ? "Drag onto another collection to merge them" : c.description)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    func looseBook(width: CGFloat) -> some View {
        LooseSheets(count: loose.count, width: width).offset(y: opened == Self.looseID ? -6 : 0).contentShape(Rectangle())
            .onTapGesture { opened = Self.looseID }
            .accessibilityAction { opened = Self.looseID }.accessibilityAddTraits(.isButton)
            .overlay { if dropTarget == Self.looseID { RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.accent, lineWidth: 3).padding(-4) } }
            .dropDestination(for: String.self) { items, _ in drop(items, on: nil) } isTargeted: { dropTarget = $0 ? Self.looseID : (dropTarget == Self.looseID ? nil : dropTarget) }
            .carried({ "group:-1" }) { LooseSheets(count: loose.count, width: 74) }
            .help("Files Sheaf found no company for. Drop files here to take them out of a collection.")
    }

    func bookCard(_ c: Cluster, done: @escaping () -> Void) -> BookCard {
        BookCard(collection: c, actions: [StampAction("Change Logo", "tag", off: c.label.isEmpty) { stamping = c.id }] + state.bookActions(c, here: .groups), done: done)
    }

    /// What only Collections offers for files. One stamp opens the list of collections, instead of a submenu of all of them.
    func fileActions(_ ids: [Int64], _ group: Int64?) -> [StampAction] {
        var out = [StampAction("New Collection", "plus.square.on.square") { picked = Set(ids); naming = true }]
        if group != nil { out.append(StampAction("Take Out", "minus.circle") { state.move(ids, toGroup: nil); picked = [] }) }
        out.append(StampAction("Let Sheaf Decide", "wand.and.stars") { state.letSheafDecide(ids) })
        return out
    }

    /// Every collection, standing on as many shelves as it takes.
    var bookcase: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 216), spacing: 0, alignment: .bottomLeading)], alignment: .leading, spacing: Gap.page) {
                ForEach(shownClusters) { c in onShelf(book(c, width: 152)) }
                if !loose.isEmpty && groupFilter.isEmpty { onShelf(looseBook(width: 152)) }
            }
            .padding(.horizontal, Gap.page).padding(.top, Gap.page).padding(.bottom, Gap.section)
            .keepsPlace("groups")
        }
    }

    /// The board under a book. Cells touch, so the boards of a row read as one shelf.
    func onShelf<V: View>(_ v: V) -> some View {
        v.padding(.horizontal, 4).frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.accent).frame(height: 3).offset(y: 3) }
    }

    /// The books in one row, the open one pulled out a little. No scroll bar: a paper tag at each end says how many more
    /// there are and turns to them. Swiping works too.
    func shelf(_ id: Int64) -> some View {
        let plan = shelfPlan, ids = shelfIDs
        let first = firstBook.flatMap { ids.firstIndex(of: $0) } ?? 0
        let before = first, after = max(0, ids.count - first - plan.visible)
        return ScrollView(.horizontal) {
            Group {
                // A long shelf makes only the books in sight.
                if ids.count > 24 { LazyHStack(alignment: .bottom, spacing: Gap.item) { onTheShelf(ids, plan.width) } }
                else { HStack(alignment: .bottom, spacing: Gap.item) { onTheShelf(ids, plan.width) } }
            }
            .scrollTargetLayout()
            .padding(.top, Gap.panel)
        }
        .contentMargins(.horizontal, Gap.page, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $firstBook, anchor: .leading)
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.accent).frame(height: 3).padding(.horizontal, Gap.page).offset(y: 3) }
        .overlay(alignment: .leading) { if before > 0 { ShelfTag(count: before, forward: false) { turn(-1) } } }
        .overlay(alignment: .trailing) { if after > 0 { ShelfTag(count: after, forward: true) { turn(1) } } }
        .onAppear { bring(id, animated: false) }
        .onChange(of: id) { _, new in bring(new, animated: true) }
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { g in
            Color.clear.onAppear { shelfRoom = g.size.width }.onChange(of: g.size.width) { _, w in shelfRoom = w }
        })
        .padding(.bottom, 3)
    }

    @ViewBuilder private func onTheShelf(_ ids: [Int64], _ width: CGFloat) -> some View {
        ForEach(shownClusters) { c in book(c, width: width).id(c.id) }
        if ids.last == Self.looseID { looseBook(width: width).id(Self.looseID) }
    }

    /// Turns to the next or previous shelf-full.
    func turn(_ d: Int) {
        let ids = shelfIDs, seen = shelfPlan.visible
        guard !ids.isEmpty else { return }
        let now = firstBook.flatMap { ids.firstIndex(of: $0) } ?? 0
        withAnimation(Motion.standard) { firstBook = ids[max(0, min(ids.count - seen, now + d * seen))] }
    }

    /// Makes sure the open book is in sight, moving the shelf only when it is not.
    func bring(_ id: Int64, animated: Bool) {
        let ids = shelfIDs, seen = shelfPlan.visible
        guard ids.count > seen, let i = ids.firstIndex(of: id) else { return }
        let now = firstBook.flatMap { ids.firstIndex(of: $0) } ?? 0
        guard i < now || i >= now + seen else { return }
        let to = ids[max(0, min(ids.count - seen, i - seen / 2))]
        if animated { withAnimation(Motion.standard) { firstBook = to } } else { firstBook = to }
    }

    // MARK: The open book

    @ViewBuilder func page(_ id: Int64) -> some View {
        let c = openCluster
        let all = c.map { $0.memberIDs.compactMap { state.allFiles[$0] }.filter { !$0.missing } } ?? loose
        let shown = highlight.hideOthers ? all.filter(highlight.matches) : all
        let ids = Set(all.map(\.id))
        let allPicked = !ids.isEmpty && ids.isSubset(of: picked)
        let lines = c.flatMap { state.contents[$0.id] }.flatMap { divided($0, c) ? $0 : nil }, onPage = parts(shown, lines, c)
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: Gap.inside) {
                if !few { Button { state.stepUp { $0.openBook = nil } } label: { Label("All collections", systemImage: "chevron.left") }.buttonStyle(.sheafLink).font(.lineStrong) }
                heading(id, c, ids: ids, allPicked: allPicked)
                if let c { TidyLines(collection: c) }
                if let c, let lines {
                    chapters(c, lines, shown: shown)
                } else {
                    grid(shown, c)
                }
                if let c {
                    let more = state.suggestions.filter { $0.clusterID == c.id }
                    if !more.isEmpty {
                        VStack(alignment: .leading, spacing: Gap.small) {
                            Text(more.count == 1 ? "Does this one belong here too?" : "Do these belong here too?").font(.lineStrong)
                            Text("They resemble the files you put in this collection yourself.").font(.note)
                            ForEach(more) { s in suggestionRow(s) }
                        }
                        .foregroundStyle(Theme.markText)
                        .padding(Gap.inside).frame(maxWidth: 720, alignment: .leading)
                        .background(Theme.mark)
                        .environment(\.colorScheme, .light)
                    }
                }
            }
            .padding(.horizontal, Gap.page).padding(.vertical, Gap.panel)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(GeometryReader { g in Color.clear.onChange(of: g.size.width, initial: true) { _, w in state.bookColumns = max(1, Int((w - Gap.page) / (Self.fileWidth + Gap.page))) } })
            .keepsPlace("book-\(id)")
        }
        // The arrow keys in Quick Look go through the files as they stand here, and the page follows.
        .onChange(of: onPage, initial: true) { _, p in state.bookGrids = p }
        .onChange(of: state.selectedFileID) { _, f in if let f, state.previewURL != nil { proxy.scrollTo(f) } }
        }
        .id(id)
        .task(id: "tidy|\(id)|\(c?.memberIDs.hashValue ?? 0)|\(state.busy ? -1 : state.filesRevision)") { if id != Self.looseID { await state.loadTidy(id) } }
        .task(id: "\(id)|\(c?.hashValue ?? 0)|\(state.chaptersRevision)|\(state.graphRevision)|\(state.busy ? -1 : state.filesRevision)") { if id != Self.looseID { await state.loadContents(id) } }
        .sheet(item: $chapterName) { n in chapterDialog(n) }
        .dropDestination(for: String.self) { items, _ in drop(items, on: c?.id) }
    }

    /// The least room a file is given. As many stand side by side as fit.
    static let fileWidth: CGFloat = 330

    /// Whether the book is shown in chapters.
    private func divided(_ lines: [ChapterLine], _ c: Cluster?) -> Bool { lines.count > 1 || (lines.first?.asks == true && c.map { state.doubts[$0.id] == nil } ?? false) }

    /// The files on the page, part by part, without what is folded away.
    private func parts(_ shown: [FileRecord], _ lines: [ChapterLine]?, _ c: Cluster?) -> [[Int64]] {
        guard let lines, let c else { return [shown.map(\.id)] }
        let there = Set(shown.map(\.id)), hidden = foldedAway(c, lines)
        return lines.filter { !Self.isInside($0, hidden) && (!hidden.contains($0.path) || $0.leftOver) }.map { $0.files.filter(there.contains) }.filter { !$0.isEmpty }
    }
    private func foldedAway(_ c: Cluster, _ lines: [ChapterLine]) -> [[String]] {
        lines.filter { !$0.path.isEmpty && !$0.leftOver && closed.contains("\(c.id)|" + $0.id) }.map(\.path)
    }

    func grid(_ files: [FileRecord], _ c: Cluster?, chapter: [String]? = nil) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.fileWidth), spacing: Gap.page, alignment: .top)], alignment: .leading, spacing: 0) {
            ForEach(files) { f in row(f, group: c?.id, loose: c?.weakIDs.contains(f.id) ?? false, chapter: chapter) }
        }
    }

    // MARK: Chapters

    /// The book divided into chapters, and those into smaller ones. One question at a time: the next part worth dividing.
    @ViewBuilder func chapters(_ c: Cluster, _ lines: [ChapterLine], shown: [FileRecord]) -> some View {
        let byID = Dictionary(shown.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ask = state.doubts[c.id] == nil ? lines.first { $0.asks } : nil
        let hidden = foldedAway(c, lines)
        ForEach(lines) { line in
            if !Self.isInside(line, hidden), line.depth > 0 || line.id == ask?.id || !line.files.isEmpty {
                VStack(alignment: .leading, spacing: Gap.small) {
                    if line.depth > 0 { chapterTitle(c, line) }
                    if line.id == ask?.id { divideSlip(c, line) }
                    if !hidden.contains(line.path) || line.leftOver { grid(line.files.compactMap { byID[$0] }, c, chapter: line.path) }
                }
                .padding(.leading, CGFloat(max(0, line.depth - 1)) * Gap.panel)
            }
        }
    }

    /// Whether a line is in a chapter that is folded away.
    static func isInside(_ line: ChapterLine, _ folded: [[String]]) -> Bool {
        folded.contains { shut in
            guard line.path.starts(with: shut) else { return false }
            return line.path.count > shut.count || line.leftOver
        }
    }

    func chapterActions(_ c: Cluster, _ line: ChapterLine) -> [StampAction] {
        guard !line.leftOver else { return [] }
        var out = [StampAction("Rename", "pencil") { chapterName = ChapterName(collection: c, path: line.path, rename: true) },
                   StampAction("New Chapter Inside", "folder.badge.plus") { chapterName = ChapterName(collection: c, path: line.path, rename: false) }]
        if state.isOwnChapter(line.path, of: c) { out.append(StampAction("Remove Chapter", "xmark.circle") { state.removeChapter(line.path, of: c) }) }
        return out
    }

    func chapterTitle(_ c: Cluster, _ line: ChapterLine) -> some View {
        let key = "\(c.id)|" + line.id, shut = closed.contains(key)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: Gap.small) {
                Text(line.title).font(line.depth == 1 ? .blockTitle : .system(size: 16, weight: .semibold)).foregroundStyle(line.leftOver ? Theme.soft : Theme.ink)
                    .onTapGesture(count: 2) { if !line.leftOver { chapterName = ChapterName(collection: c, path: line.path, rename: true) } }
                    .help(line.leftOver ? "These files do not say where they go. Drag them to a chapter." : "Double-click to rename")
                    .accessibilityAddTraits(.isHeader)
                Text("\(line.total)").font(.line).monospacedDigit().foregroundStyle(Theme.soft)
                Spacer(minLength: Gap.small)
                if !line.leftOver {
                    if line.by != nil || line.divided || !line.choices.isEmpty { divideMenu(c, line) }
                    Button { withAnimation(Motion.standard) { if shut { closed.remove(key) } else { closed.insert(key) } } } label: {
                        SheafIcons.sized("chevron.down", 14).rotationEffect(.degrees(shut ? -90 : 0)).frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(Theme.soft).help(shut ? "Open" : "Fold away").accessibilityLabel(shut ? "Open \(line.title)" : "Fold \(line.title) away")
                }
            }
            Rule(strong: line.depth == 1)
        }
        .padding(.top, line.depth == 1 ? Gap.inside : Gap.hair)
        .background(chapterTarget == key ? Theme.sage : .clear)
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { items, _ in drop(items, in: line.path, of: c) } isTargeted: { on in
            chapterTarget = on && !line.leftOver ? key : (chapterTarget == key ? nil : chapterTarget)
        }
        .rightClickCard { done in
            StampSheet(actions: chapterActions(c, line), done: done).background(Theme.page)
        }
    }

    func divideMenu(_ c: Cluster, _ line: ChapterLine, boxed: Bool = false) -> some View {
        Menu {
            ForEach(line.choices) { choice in Button(choice.facet.title) { state.divide(c, line.path, by: choice.facet) } }
            if line.by != nil || line.divided { Button("Put Back Together") { state.divide(c, line.path, by: nil) } }
        } label: {
            if boxed { MenuBox(title: line.by?.title ?? "Divide") }
            else { HStack(spacing: 5) { Text(line.by?.title ?? "Divide").font(.lineStrong).lineLimit(1); SheafIcons.sized("chevron.down", 12) }.foregroundStyle(Theme.link).contentShape(Rectangle()) }
        }
            .plainMenu().help(line.by == nil ? "Divide this into smaller chapters" : "How this part is divided")
    }

    /// The question: how to divide this part, with what each answer would give.
    func divideSlip(_ c: Cluster, _ line: ChapterLine) -> some View {
        VStack(alignment: .leading, spacing: Gap.item) {
            Text(line.path.isEmpty ? "How should this book be divided?" : "And inside \(line.title)?").font(.lineStrong)
            HStack(alignment: .top, spacing: Gap.small) {
                ForEach(line.choices.prefix(3)) { choice in
                    Button { state.divide(c, line.path, by: choice.facet) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(choice.facet.title).font(.lineStrong).foregroundStyle(Theme.ink)
                            Text(choice.parts.prefix(3).map { "\($0.name) \($0.count)" }.joined(separator: ", ") + (choice.parts.count > 3 ? " and \(choice.parts.count - 3) more" : ""))
                                .font(.note).foregroundStyle(Theme.soft).lineLimit(2).multilineTextAlignment(.leading)
                        }
                        .padding(Gap.item).frame(maxWidth: 240, alignment: .topLeading).frame(minHeight: 72, alignment: .topLeading)
                        .background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 4)).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: Gap.inside) {
                Button("Make My Own Chapters") { chapterName = ChapterName(collection: c, path: line.path, rename: false) }
                Button("Leave It Whole") { state.leaveWhole(c, line.path) }
            }
            .buttonStyle(.plain).font(.lineStrong).underline()
        }
        .foregroundStyle(Theme.markText)
        .padding(Gap.inside).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.mark).environment(\.colorScheme, .light)
    }

    struct ChapterName: Identifiable { let collection: Cluster, path: [String], rename: Bool; var id: String { "\(rename)|" + ChapterBook.key(path) } }

    func chapterDialog(_ n: ChapterName) -> some View {
        let ids = Array(picked).filter(Set(n.collection.memberIDs).contains)
        return NameDialog(n.rename ? "Rename chapter" : "New chapter",
                          message: n.rename || ids.isEmpty ? "" : "The \(ids.count) selected \(ids.count == 1 ? "file goes" : "files go") into it.",
                          prompt: "Chapter name", start: n.rename ? state.chapterTitle(n.path, of: n.collection) : "", confirm: n.rename ? "Rename" : "Create",
                          art: { _ in Book(label: n.collection.label, count: n.collection.memberIDs.count, cloth: state.cloth(n.collection.id), width: 116) }) { name in
            if n.rename { state.renameChapter(n.path, to: name, of: n.collection) }
            else { state.addChapter(name, in: n.path, of: n.collection, with: ids); picked = [] }
        }
    }

    func drop(_ items: [String], in path: [String], of c: Cluster) -> Bool {
        guard !items.contains(where: { $0.hasPrefix("group:") }) else { return drop(items, on: c.id) }
        let ids = items.flatMap { $0.split(separator: ",") }.compactMap { Int64($0) }
        guard !ids.isEmpty else { return false }
        state.put(ids, in: path, of: c)
        picked = []
        return true
    }

    func combineList(_ id: Int64) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Merge with").font(.blockTitle).foregroundStyle(Theme.ink).padding(.horizontal, Gap.small).padding(.bottom, Gap.small)
                CollectionList(except: id) { combineFrom = nil; merging = MergeRequest(from: id, to: $0) }
                PickRow(name: "Not in a collection") { SheafIcons.sized("doc", 20).foregroundStyle(Theme.ink).frame(width: 21) } action: { combineFrom = nil; merging = MergeRequest(from: id, to: -1) }
            }
            .padding(Gap.inside)
        }
        .frame(width: 320, height: 380)
        .background(Theme.page)
    }

    /// The open collection's name on a tab of its cloth, its tools beside it, and one plain sentence under the line.
    /// The longer reasoning is there on hover. The tools go below when the file details leave no room.
    func heading(_ id: Int64, _ c: Cluster?, ids: Set<Int64>, allPicked: Bool) -> some View {
        let line = c.map { $0.description.isEmpty ? $0.rationale.replacingOccurrences(of: "You created this group.", with: "You made this collection.") : $0.description } ?? "Drop files here to take them out of a collection."
        return VStack(alignment: .leading, spacing: Gap.item) {
            // The tools stay beside the name, whatever its length: a long name is cut short, and then the tools fold into a menu.
            VStack(alignment: .leading, spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    titleRow(id, c, ids: ids, allPicked: allPicked, short: false, name: nil)
                    titleRow(id, c, ids: ids, allPicked: allPicked, short: false, name: 300)
                    titleRow(id, c, ids: ids, allPicked: allPicked, short: true, name: 120)
                }
                clothLine(c)
            }
            .popover(isPresented: Binding(get: { combineFrom == id }, set: { if !$0 { combineFrom = nil } }), arrowEdge: .bottom) { combineList(id) }
            if let c, let d = state.doubts[c.id] {
                DoubtSlip(collection: c, doubt: d, next: state.doubtful.first { $0.id != c.id }) { renaming = c } go: { opened = $0 }
            }
            if !line.isEmpty { Text(line).font(.line).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true).help(c?.rationale ?? "") }
        }
    }

    @ViewBuilder func nameTab(_ c: Cluster?) -> some View {
        if let c {
            ClothTab(name: c.label.isEmpty ? "Name?" : c.label, cloth: state.cloth(c.id), collection: c, big: true, renameHelp: "Rename this collection") { renaming = c }
                .rightClickCard { done in bookCard(c, done: done) }
                .accessibilityElement(children: .contain).accessibilityAddTraits(.isHeader)
        } else {
            Text("Not in a collection").font(.bigTitle).tracking(-0.3).foregroundStyle(Theme.ink).padding(.bottom, Gap.small).accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder func clothLine(_ c: Cluster?) -> some View {
        if let c { ClothFill(index: state.cloth(c.id)).frame(height: 4) } else { Rule(strong: true) }
    }

    /// The name and its tools on one line. `name` is the least room a name that does not fit is given; nil asks for all of it.
    func titleRow(_ id: Int64, _ c: Cluster?, ids: Set<Int64>, allPicked: Bool, short: Bool, name: CGFloat?) -> some View {
        HStack(alignment: .bottom, spacing: Gap.inside) {
            if let name { nameTab(c).frame(minWidth: name, idealWidth: name, maxWidth: .infinity, alignment: .leading) } else { nameTab(c).fixedSize(); Spacer(minLength: 0) }
            toolRow(id, c, ids: ids, allPicked: allPicked, short: short).fixedSize().padding(.bottom, Gap.small)
        }
    }

    /// Every tool in a row, or the two that matter most and a menu when there is no room.
    @ViewBuilder func toolRow(_ id: Int64, _ c: Cluster?, ids: Set<Int64>, allPicked: Bool, short: Bool) -> some View {
        let pickAll: () -> Void = { if allPicked { picked.subtract(ids) } else { picked.formUnion(ids) } }
        HStack(spacing: Gap.small) {
            // How the whole book is divided. Each chapter has the same on its own line.
            if let c, let top = state.contents[c.id]?.first, top.by != nil || top.divided || !top.choices.isEmpty { divideMenu(c, top, boxed: true) }
            if short {
                Menu {
                    Button(allPicked ? "Deselect All" : "Select All", action: pickAll)
                    Button("Merge") { combineFrom = id }
                    if let c, !c.label.isEmpty { Button("New Chapter") { chapterName = ChapterName(collection: c, path: [], rename: false) } }
                } label: { MenuBox(title: "More") }.plainMenu()
            } else {
                Button(allPicked ? "Deselect All" : "Select All", action: pickAll).buttonStyle(.sheafSecondary)
                Button("Merge") { combineFrom = id }.buttonStyle(.sheafSecondary).help("Combine with another collection, or move files between them")
                if let c {
                    Button("New Chapter") { chapterName = ChapterName(collection: c, path: [], rename: false) }.buttonStyle(.sheafSecondary).disabled(c.label.isEmpty)
                        .help("Divide this collection. Selected files go into the new chapter, and you can drag others to it.")
                }
            }
            if let c {
                Button("Make a Folder") { state.gather(c.id) }.buttonStyle(.sheafPrimary).disabled(c.label.isEmpty || !state.canPlan)
                    .help(state.canPlan ? "Gather these files into one folder. You review the moves before anything happens." : "Ready as soon as Sheaf is done with your files")
            }
        }
    }

    /// Opens the collection another screen asked for.
    func focus() {
        guard let g = state.focusGroup else { return }
        groupFilter = ""
        if opened != g { opened = g }
        state.focusGroup = nil
    }

    func suggestionRow(_ s: GroupSuggestion) -> some View {
        HStack(spacing: 6) {
            SIcon("sparkle").foregroundStyle(Theme.soft).frame(width: 16)
            if let f = state.allFiles[s.fileID] {
                FileIcon(path: f.path, size: 16)
                Button(f.name) { state.selectedFileID = f.id }.buttonStyle(.plain).lineLimit(1).previewOnHover(f.id)
            }
            Spacer()
            Button("Add") { state.accept(s) }.buttonStyle(.sheafPrimary).controlSize(.small)
            Button("Not This One") { state.dismiss(s) }.controlSize(.small).buttonStyle(.sheafLink)
        }
        .padding(.vertical, 1)
    }

    var selectionBar: some View {
        HStack(spacing: Gap.hair) {
            Text(picked.count == 1 ? "1 file" : "\(picked.count) files").font(.lineStrong).foregroundStyle(Theme.ink).monospacedDigit().padding(.trailing, Gap.item)
            // The list of collections has their books and a filter, and opens for one file or for fifty.
            Button { Moving.shared.ask(Array(picked)) } label: { Label("Move", systemImage: "arrow.right.circle") }
                .help("Move the selected files into another collection (M)")
            Button { naming = true } label: { Label("New Collection", systemImage: "plus.square.on.square") }
                .help("Make a new collection from the selected files")
            Button { state.move(Array(picked), toGroup: nil); picked = [] } label: { Label("Take Out", systemImage: "minus.circle") }
                .help("Take the selected files out of their collections")
            Button { let ids = Array(picked); picked = []; state.askToTrash(ids) } label: { Label("Trash", systemImage: "trash") }
                .help("Move the selected files to the Trash. You can put them back.")
            Spacer()
            Button { picked = [] } label: { SIcon("xmark") }.help("Clear the selection").accessibilityLabel("Clear the selection")
        }
        .buttonStyle(.sheafStrip)
        .labelStyle(.titleAndIcon)
        .padding(.horizontal, Gap.page - 10).padding(.vertical, 7)
        .background(Theme.sage)
    }

    func row(_ f: FileRecord, group: Int64?, loose: Bool = false, chapter: [String]? = nil) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: Gap.item) {
                Button { tick(f) } label: {
                    SheafIcons.sized(picked.contains(f.id) ? "checkmark.circle.fill" : "circle", 19)
                        .foregroundStyle(picked.contains(f.id) ? Theme.link : Theme.soft)
                        .frame(width: 24, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(picked.contains(f.id) ? "Deselect file" : "Select file")
                HoverRow { hover in Button { click(f) } label: {
                    HStack(spacing: Gap.item) {
                        FileIcon(path: f.path, size: 26)
                        Text(f.name).font(.lineStrong).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: Gap.hair)
                        if hover || state.selectedFileID == f.id { Color.clear.frame(width: 44, height: 1) }     // room for Move
                        else if loose {
                            Text("Loose fit").font(.note).foregroundStyle(Theme.markText)
                                .padding(.horizontal, 7).padding(.vertical, 3).background(Theme.mark)
                                .help("Linked to only a few files here. Drag it to a better collection, or leave it.")
                        } else if let t = f.shownType, !["image", "photo", "document", "file", "text", "other"].contains(t.lowercased()) { Text(t).font(.note).foregroundStyle(Theme.soft).lineLimit(1) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .simultaneousGesture(TapGesture(count: 2).onEnded { state.openFile(f.id) })
                .overlay(alignment: .trailing) {
                    if hover || state.selectedFileID == f.id {
                        Button("Move") { Moving.shared.ask(picked.contains(f.id) ? Array(picked) : [f.id]) }
                            .buttonStyle(.sheafLink).font(.lineStrong).help("Move to another collection (M)")
                    }
                } }
            }
            .frame(height: 42).padding(.horizontal, Gap.hair)
            .background(state.selectedFileID == f.id ? Theme.sage.opacity(0.6) : .clear)
            Rule()
        }
        .opacity(highlight.matches(f) ? 1 : 0.15)
        .previewOnHover(f.id)
        .carried({ payload(f) }) { CarriedFiles(path: f.path, name: f.name, count: picked.contains(f.id) ? picked.count : 1) }
        .dropDestination(for: String.self) { items, _ in
            if let chapter, let c = openCluster { return drop(items, in: chapter, of: c) }
            return drop(items, on: group)
        }
        .rightClickCard { done in
            let ids = picked.contains(f.id) ? Array(picked) : [f.id]
            FileCard(ids: ids, more: fileActions(ids, group), done: done)
        }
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
            shelf
            relatedness
            SheafTabs(options: [(value: Mode.all, title: targetIsLoose ? "Take all out" : (sourceIsLoose ? "Add all" : "Merge all")),
                                (value: Mode.some, title: "Move some files"), (value: Mode.new, title: "New collection from both")], selection: $mode)

            switch mode {
            case .all: allPane
            case .some: somePane
            case .new: newPane
            }

            Text("Files stay where they are on disk. Undo reverses it.")
                .font(.note).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.sheafSecondary)
                Button(actionTitle) { apply(); dismiss() }.buttonStyle(.sheafPrimary)
                    .keyboardShortcut(.defaultAction).disabled(!canApply)
            }
        }
        .padding(Gap.panel)
        .frame(width: mode == .all ? 540 : 620)
        .background(Theme.page)
        .onAppear {
            onRight = Set(targetFiles)
            if !sourceIsLoose && !targetIsLoose {
                let ins = state.graphInsights()
                link = ins.groupLinks.first { ($0.a == from && $0.b == to) || ($0.a == to && $0.b == from) }
            }
            linkChecked = true
        }
    }

    /// The two books, and the one they become when everything is combined.
    var shelf: some View {
        func sign(_ icon: String, _ says: String) -> some View {
            SheafIcons.sized(icon, 22).foregroundStyle(Theme.ink).frame(height: Book.height(96)).accessibilityLabel(says)
        }
        return HStack(alignment: .bottom, spacing: Gap.inside) {
            cover(from)
            switch mode {
            case .some:
                sign("arrow.left.arrow.right", "and")
                cover(to)
            case .all:
                sign(sourceIsLoose || targetIsLoose ? "arrow.right" : "plus", "into")
                cover(to)
                if !sourceIsLoose && !targetIsLoose {
                    sign("arrow.right", "becomes")
                    Book(label: mergedName.isEmpty ? "Name" : mergedName, count: Set(sourceFiles + targetFiles).count, cloth: state.cloth(to),
                         logo: state.hasChosenStamp(label(to)) ? state.stamp(label(to)) : state.coverStamp(mergedName), width: 96)
                }
            case .new:
                cover(to)
                sign("arrow.right", "make")
                Book(label: newName.trimmingCharacters(in: .whitespaces).isEmpty ? "Name" : newName, count: picked.count, cloth: state.nextCloth, logo: state.coverStamp(newName), width: 96)
            }
        }
        .padding(.vertical, Gap.panel).frame(maxWidth: .infinity).background(Theme.board)
    }

    @ViewBuilder func cover(_ id: Int64) -> some View {
        if id == Self.loose { LooseSheets(count: members(id).count, width: 96) }
        else { Book(label: label(id), count: members(id).count, cloth: state.cloth(id), width: 96) }
    }

    /// Whether the two groups have anything in common, so an unlikely merge is flagged before it happens.
    @ViewBuilder var relatedness: some View {
        if linkChecked && !sourceIsLoose && !targetIsLoose {
            let n = link?.links ?? 0
            HStack(alignment: .top, spacing: 6) {
                SIcon(n >= 3 ? "checkmark.circle.fill" : (n > 0 ? "circle.lefthalf.filled" : "exclamationmark.triangle.fill"))
                    .foregroundStyle(n >= 3 ? Theme.link : (n > 0 ? Theme.soft : Theme.rustText))
                Text(n >= 3 ? "Closely related: \(n) pairs of files are similar in meaning."
                     : n > 0 ? "Loosely related: \(n == 1 ? "1 pair" : "\(n) pairs") of files are similar."
                     : "Sheaf sees nothing in common between these collections. Combining them makes a mixed collection; moving some files may fit better.")
                    .font(.note).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Combine all

    @ViewBuilder var allPane: some View {
        if targetIsLoose {
            Text("All \(sourceFiles.count) files leave “\(label(from))”, which goes away. Sheaf won't put them back in a collection on its own.")
                .font(.note).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(sourceIsLoose ? "All \(sourceFiles.count) loose files join “\(label(to))”."
                     : "One collection of \(Set(sourceFiles + targetFiles).count) files. Name it:")
                    .font(.note).foregroundStyle(Theme.soft)
                if !sourceIsLoose {
                Picker("", selection: $nameChoice) {
                    Text("Keep “\(label(to))”").tag(NameChoice.target)
                    if !sourceIsLoose { Text("Use “\(label(from))”").tag(NameChoice.source) }
                    if !sourceIsLoose && bothName.count <= 48 { Text("“\(bothName)”").tag(NameChoice.both) }
                    Text("Another name").tag(NameChoice.custom)
                }
                .pickerStyle(.radioGroup).labelsHidden()
                if nameChoice == .custom {
                    SheafField(prompt: "Collection name", text: $customName, icon: nil)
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
            Text("Click a file to send it to the other side.").font(.note).foregroundStyle(Theme.soft)
            HStack(alignment: .top, spacing: 10) {
                column(from, files: leftEnds, toRight: true)
                column(to, files: rightEnds, toRight: false)
            }
            .frame(height: 260)
            HStack(spacing: 12) {
                if !movedRight.isEmpty { Text("\(movedRight.count) → \(label(to))").font(.note) }
                if !movedLeft.isEmpty { Text("\(movedLeft.count) → \(label(from))").font(.note) }
                Spacer()
                Button("Reset") { onRight = Set(targetFiles) }.buttonStyle(.sheafLink).font(.note)
                    .disabled(movedLeft.isEmpty && movedRight.isEmpty)
            }
            if !sourceIsLoose && leftEnds.isEmpty { warning("“\(label(from))” will have no files left and goes away.") }
            if !targetIsLoose && rightEnds.isEmpty { warning("“\(label(to))” will have no files left and goes away.") }
        }
    }

    func column(_ id: Int64, files: [Int64], toRight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                SmallBook(color: tint(id), size: 16)
                Text(label(id)).font(.noteStrong).lineLimit(1)
                Spacer()
                Text("\(files.count)").font(.note).foregroundStyle(Theme.soft).monospacedDigit()
            }
            List(files, id: \.self) { fid in
                let f = state.allFiles[fid]
                let moved = toRight ? targetFiles.contains(fid) : sourceFiles.contains(fid)
                Button {
                    if toRight { onRight.insert(fid) } else { onRight.remove(fid) }
                } label: {
                    HStack(spacing: 6) {
                        if !toRight { SIcon("arrow.left").font(.note).foregroundStyle(Theme.soft) }
                        if let f { FileIcon(path: f.path, size: 16) }
                        Text(f?.name ?? "").lineLimit(1).truncationMode(.middle)
                            .fontWeight(moved ? .semibold : .regular)
                        Spacer(minLength: 0)
                        if toRight { SIcon("arrow.right").font(.note).foregroundStyle(Theme.soft) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(moved ? "Moved here. Click to send it back." : "Send to the other side")
            }
            .modifier(PaperList())
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: A new group from both

    var newPane: some View {
        let all = sourceFiles + targetFiles.filter { !sourceFiles.contains($0) }
        return VStack(alignment: .leading, spacing: 8) {
            SheafField(prompt: "Name of the new collection", text: $newName, icon: nil)
            if taken(newName, besides: []) { warning("A collection called “\(newName.trimmingCharacters(in: .whitespaces))” already exists.") }
            Text("Tick the files for the new collection. The rest stay where they are.").font(.note).foregroundStyle(Theme.soft)
            List(all, id: \.self) { fid in
                let f = state.allFiles[fid]
                Toggle(isOn: Binding(get: { picked.contains(fid) }, set: { if $0 { picked.insert(fid) } else { picked.remove(fid) } })) {
                    HStack(spacing: 6) {
                        if let f { FileIcon(path: f.path, size: 16) }
                        Text(f?.name ?? "").lineLimit(1).truncationMode(.middle)
                        Spacer()
                        SmallBook(color: tint(sourceFiles.contains(fid) ? from : to), size: 15)
                            .help("Now in “\(label(sourceFiles.contains(fid) ? from : to))”")
                    }
                }
            }
            .frame(height: 220)
            .modifier(PaperList())
            let emptied = [from, to].filter { $0 != Self.loose && !members($0).isEmpty && members($0).allSatisfy { picked.contains($0) } }
            ForEach(emptied, id: \.self) { g in warning("“\(label(g))” will have no files left and goes away.") }
        }
    }

    func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").font(.note).foregroundStyle(Theme.rustText)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Doing it

    var actionTitle: String {
        switch mode {
        case .all: return targetIsLoose ? "Take \(sourceFiles.count) Files Out" : (sourceIsLoose ? "Add \(sourceFiles.count) Files" : "Merge")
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
                state.regroup("Took all files out of “\(a)”") { try $0.removeFromGroups(fileIDs: ids) }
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

/// A list on a sheet of paper, instead of the system's bordered box.
struct PaperList: ViewModifier {
    func body(content: Content) -> some View {
        content.listStyle(.plain).scrollContentBackground(.hidden).background(Theme.card).overlay(Rectangle().strokeBorder(Theme.hairline))
    }
}

/// Remembers the sorted group list and the loose files between redraws, until the data changes.
final class GroupsCache {
    var shownKey = ""; var shown: [Cluster] = []
    var looseKey = ""; var looseFiles: [FileRecord] = []
}

/// A book that lifts under the pointer and stays lifted while it is open.
private struct LiftingBook: View {
    let label: String, count: Int, cloth: Int, logo: BookStamp?
    let width: CGFloat
    let on: Bool
    @State private var hover = false
    var body: some View {
        Book(label: label, count: count, cloth: cloth, logo: logo, width: width, lifted: hover || on)
            .contentShape(Rectangle()).onHover { hover = $0 }
    }
}

/// A yellow slip that sticks out of a book Sheaf has a question about. Yellow is always a question for you.
private struct DoubtTag: View {
    let doubt: CollectionDoubt
    var body: some View {
        let ask = doubt == .together ? "Together?" : "Name?"
        Text(ask).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.markText)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(Theme.mark).clipShape(RoundedRectangle(cornerRadius: 2))
            .help(doubt == .together ? "These files may not belong together" : "Sheaf is not sure about this name")
            .allowsHitTesting(false)
    }
}

/// The question itself, under the name of the open book, with the answers beside it.
private struct DoubtSlip: View {
    @EnvironmentObject var state: AppState
    let collection: Cluster
    let doubt: CollectionDoubt
    let next: Cluster?
    let write: () -> Void
    let go: (Int64) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: Gap.item) {
            HStack(alignment: .firstTextBaseline) {
                Text(doubt == .together ? "Do these files belong together?" : "What would you call this?").font(.lineStrong)
                Spacer(minLength: Gap.item)
                if let next { Button("Next Question") { go(next.id) }.buttonStyle(.plain).font(.lineStrong).underline() }
            }
            // Names can be long: they go on to a second line rather than being cut.
            FlowLayout(spacing: Gap.small) {
                switch doubt {
                case .together:
                    Button("They Do") { state.settleDoubt(collection) }.buttonStyle(.sheafSecondary)
                    Button("Take Them Apart") { state.move(collection.memberIDs, toGroup: nil) }.buttonStyle(.sheafSecondary)
                        .help("The files stay where they are. You can undo it.")
                case .name(let ideas):
                    ForEach(ideas, id: \.self) { idea in Button(idea) { state.renameGroup(collection.id, to: idea) }.buttonStyle(.sheafSecondary) }
                    Button("Write a Name") { write() }.buttonStyle(.sheafSecondary)
                    Button("Keep This One") { state.settleDoubt(collection) }.buttonStyle(.sheafSecondary)
                }
            }
            .lineLimit(1)
        }
        .foregroundStyle(Theme.markText)
        .padding(Gap.inside).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.mark).environment(\.colorScheme, .light)
        .transition(.opacity)
    }
}

/// A paper tag at the end of the shelf: how many books are out of sight that way. Click to turn to them.
private struct ShelfTag: View {
    let count: Int
    let forward: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                SheafIcons.sized(forward ? "chevron.right" : "chevron.left", 16)
                Text("\(count)").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                Text("more").font(.system(size: 10))
            }
            .foregroundStyle(Theme.markText)
            .frame(width: 34, height: 62)
            .background(UnevenRoundedRectangle(topLeadingRadius: forward ? 4 : 0, bottomLeadingRadius: forward ? 4 : 0, bottomTrailingRadius: forward ? 0 : 4, topTrailingRadius: forward ? 0 : 4)
                .fill(hover ? Theme.mark : Theme.cream).shadow(color: Theme.deep.opacity(0.25), radius: 3, y: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled().onHover { hover = $0 }
        .help(forward ? "\(count) more" : "\(count) before these")
        .accessibilityLabel(forward ? "Show \(count) more collections" : "Show \(count) earlier collections")
    }
}
