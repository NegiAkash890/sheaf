import SwiftUI
import SheafCore

/// Turns groups into real folders. Groups are what Sheaf thinks belongs together and never
/// touch the disk; this screen is the only place files are moved, and only after approval.
struct OrganiseView: View {
    @EnvironmentObject var state: AppState
    struct FolderRef: Identifiable { let id: String }
    @State private var renaming: FolderRef?
    @State private var clashInfo: Int64?
    @State private var dropTarget: String?
    /// The rows that go together when one of them is dragged or sent: ⌘ and ⇧ click add to them.
    @Remembered("organise.picked") private var picked: Set<Int64> = []
    @ObservedObject private var tray = TrayNews.shared
    @State private var renamingOp: PlanOp?
    @Remembered("organise.selected") private var selectedOp: Int64? = nil
    @State private var comparing: CompareItem?
    @FocusState private var listFocused: Bool

    /// The plan sorted into folders once per change, not on every redraw: hovering or scrolling used to
    /// re-sort hundreds of moves for every row and heading, which froze scrolling.
    struct Layout { var proposed: [PlanOp] = []; var folders: [String] = []; var byFolder: [String: [PlanOp]] = [:]; var existing: [String: Bool] = [:]; var clashes: [Int64: PlanClash] = [:]
        /// Lookups, worked out once per plan so scrolling and selecting only draw what is visible.
        var byID: [Int64: PlanOp] = [:]; var firstID: Int64?
        /// Files that only loosely fit where the plan would put them.
        var loose = Set<Int64>()
        /// The collection most files of a folder come from. The folder takes its cloth.
        var home: [String: Int64] = [:] }
    @State private var drawn: Layout?
    private var layout: Layout { drawn ?? state.planLayout.flatMap { $0.key == state.planKey ? $0.layout : nil } ?? Layout() }
    @State private var plannedFolders: [PlanFolder] = []
    func rebuildLayout() {
        let p = state.planOps.filter { $0.status == "proposed" }
        // A tick changes its row and the count, nothing else: which file goes where is as it was.
        if p.count == layout.proposed.count, !p.isEmpty, state.planFolders == plannedFolders,
           zip(p, layout.proposed).allSatisfy({ $0.id == $1.id && $0.dst == $1.dst && $0.src == $1.src }) {
            if layout.proposed == p { return keep(layout) }
            var l = layout
            l.proposed = p
            l.byFolder = Dictionary(grouping: p) { ($0.dst as NSString).deletingLastPathComponent }
            l.byID = Dictionary(p.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            return keep(l)
        }
        plannedFolders = state.planFolders
        let known = Dictionary(plannedFolders.map { ($0.folder, $0.existing) }, uniquingKeysWith: { a, _ in a })
        let by = Dictionary(grouping: p) { ($0.dst as NSString).deletingLastPathComponent }
        var ex: [String: Bool] = [:]
        for f in by.keys { ex[f] = known[f] ?? FileManager.default.fileExists(atPath: f) }
        var l = Layout(proposed: p, folders: by.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }, byFolder: by, existing: ex,
                        clashes: state.store.planClashes(p))
        l.byID = Dictionary(p.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        l.loose = Set(state.clusters.flatMap(\.weakIDs))
        l.firstID = p.first(where: { l.clashes[$0.id] != nil })?.id ?? l.folders.first.flatMap { l.byFolder[$0]?.first?.id }
        // Counted from the files, in one pass, and not by going through every collection for every folder.
        var of: [Int64: [Int]] = [:]
        for (i, c) in state.clusters.enumerated() { for f in c.memberIDs { of[f, default: []].append(i) } }
        for (folder, ops) in by {
            var shared: [Int: Int] = [:]
            for f in Set(ops.map(\.fileID)) { for i in of[f] ?? [] { shared[i, default: 0] += 1 } }
            if let most = shared.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) { l.home[folder] = state.clusters[most.key].id }
        }
        keep(l)
    }
    private func keep(_ l: Layout) {
        drawn = l
        state.planLayout = (state.planKey, l)
        state.organiseOrder = l.folders.flatMap { l.byFolder[$0] ?? [] }.map(\.fileID)
    }
    /// Which names are taken depends on the folders on disk, which may have changed since the list was last drawn.
    private func checkClashes() {
        let ops = layout.proposed, store = state.store, revision = state.planRevision
        guard !ops.isEmpty else { return }
        Task {
            let now = await Task.detached(priority: .userInitiated) { store.planClashes(ops) }.value
            guard revision == state.planRevision, var l = drawn, l.clashes != now else { return }
            l.clashes = now
            keep(l)
        }
    }
    var proposed: [PlanOp] { layout.proposed }
    var approvedCount: Int { proposed.filter { $0.approved }.count }
    var byFolder: [String: [PlanOp]] { layout.byFolder }
    var folders: [String] { layout.folders }
    var fromElsewhere: Bool { guard let r = state.organiseRoot else { return false }; return proposed.contains { !$0.src.hasPrefix(r.path + "/") } }

    func rel(_ path: String) -> String {
        guard let r = state.organiseRoot, path.hasPrefix(r.path + "/") else { return place(path) }
        return String(path.dropFirst(r.path.count + 1))
    }
    /// Where the file is now, written for people: "archives › Reference Docs › Archived".
    func fromFolder(_ op: PlanOp) -> String {
        let dir = (rel(op.src) as NSString).deletingLastPathComponent
        let trail = FolderTrail.tidy(dir).components(separatedBy: " › ").suffix(2).joined(separator: " › ")
        return trail.isEmpty ? "the top level" : trail
    }
    func meta(_ folder: String) -> PlanFolder? { state.planFolders.first { $0.folder == folder } }

    func drop(_ items: [String], on folder: String) -> Bool {
        let ids = items.flatMap { $0.split(separator: ",") }.compactMap { Int64($0) }
        guard !ids.isEmpty else { return false }
        state.retarget(ids, to: folder)
        return true
    }

    var body: some View {
        VStack(spacing: 0) {
            if let tx = state.lastApplied {
                Banner(icon: "checkmark.circle.fill", tint: Theme.accent, text: "Files were organised. You can put everything back exactly as it was.",
                       action: "Undo") { state.rollback(tx) }
            }
            InkHeader(state.offersWholeFolder ? state.organiseRoot.map { "Organise “\($0.name)”" } ?? "Organise" : "Organise", detail: "Nothing moves until you approve. Every move can be undone.") {
              HStack(spacing: Gap.inside) {
                if !layout.clashes.isEmpty {
                    let n = layout.clashes.count, same = layout.clashes.values.filter(\.identical).count
                    Menu {
                        if same > 0 {
                            Button("Leave the \(same) Exact \(same == 1 ? "Copy" : "Copies") Where \(same == 1 ? "It Is" : "They Are")") {
                                state.setApproved(layout.clashes.values.filter(\.identical).compactMap { layout.byID[$0.opID] }, false)
                            }
                        }
                        Button("Select All Numbered Files") { state.setApproved(layout.clashes.keys.compactMap { layout.byID[$0] }, true) }
                        Button("Leave All Numbered Files Where They Are") { state.setApproved(layout.clashes.keys.compactMap { layout.byID[$0] }, false) }
                    } label: {
                        HStack(spacing: 6) {
                            Text("\(n) with the same name").font(.lineStrong)
                            SheafIcons.sized("chevron.down", 12)
                        }
                        .foregroundStyle(Theme.markText).padding(.horizontal, Gap.item).frame(height: 34).background(Theme.mark)
                    }
                    .plainMenu()
                    .help("Files that would share a name. Click to choose what to do.")
                }
                if state.offersWholeFolder {
                Toggle("Suggest clearer file names", isOn: $state.renameEnabled).toggleStyle(.checkbox).font(.line).foregroundStyle(.white).fixedSize()
                Button(state.planID == nil ? "Propose a Plan" : "Propose Again") { state.propose() }
                    .buttonStyle(.sheafInk).fixedSize()
                    .disabled(state.clusters.isEmpty || state.organiseRoot == nil || state.busy)
                }
              }
            }
            if proposed.isEmpty && !state.offersWholeFolder && !state.clusters.isEmpty {
                FirstFolder()
            } else if proposed.isEmpty && state.clusters.isEmpty && state.stillWorking {
                WhileYouWait(coming: "The plan is ready as soon as your collections are.")
            } else if proposed.isEmpty {
                ContentUnavailableView {
                    Label(state.planID == nil ? "No plan yet" : "Nothing to move", systemImage: "folder.badge.gearshape")
                } description: {
                    Text(state.busy ? "Sheaf is still reading. The plan is ready as soon as your collections are."
                         : state.clusters.isEmpty ? "Understand your files first. Collections are needed before Sheaf can propose a structure."
                         : state.planID == nil ? "Choose Propose a Plan to preview a folder structure built from your \(state.clusters.count) collections."
                         : "Every grouped file is already where the plan would put it. Nothing to do.")
                }.readable()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                ScrollView {
                    // Lazy: only the rows on screen are built, so long plans scroll smoothly.
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        ForEach(folders, id: \.self) { folder in
                            SwiftUI.Section {
                                ForEach(byFolder[folder] ?? []) { op in row(op, folder: folder) }
                            } header: {
                                header(folder).padding(.horizontal, Gap.page).padding(.top, Gap.panel)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Theme.page)
                            }
                        }
                    }
                    .padding(.bottom, 12)
                    .keepsPlace("organise")
                }
                .focusable().focused($listFocused)
                .onKeyPress(.downArrow) { step(1) }
                .onKeyPress(.upArrow) { step(-1) }
                .onChange(of: selectedOp) { _, id in if let id { proxy.scrollTo(id) } }
                }
                HStack(spacing: Gap.small) {
                    Button("Select All") { state.setApproved(proposed, true) }.buttonStyle(.sheafSecondary)
                    Button("Select None") { state.setApproved(proposed, false) }.buttonStyle(.sheafSecondary)
                    if picked.count > 1 {
                        Button("Change Folder of \(picked.count)") { Moving.shared.ask(Array(picked)) }.buttonStyle(.sheafSecondary).help("Send them to another folder (M)")
                    } else {
                        Text("Pick up a file and every folder comes to you.").font(.line).lineLimit(1).padding(.leading, Gap.small)
                    }
                    Spacer(minLength: Gap.small)
                    Button("Discard Plan") { state.discardPlan() }.buttonStyle(.sheafSecondary)
                    Button("Move \(approvedCount) Files") { confirmMove() }
                        .buttonStyle(.sheafPrimary).disabled(approvedCount == 0)
                }
                .padding(.horizontal, Gap.page).padding(.vertical, Gap.item)
                .background(Theme.board)
            }
        }
        .navigationTitle("Organise")
        .sheet(item: $comparing) { item in
            CompareSheet(item: item) { resolve(item, $0) }
        }
        .onAppear {
            state.proposeIfMissing()
            let again = state.planLayout?.key == state.planKey
            if again { plannedFolders = state.planFolders }
            rebuildLayout(); listFocused = true
            picked.formIntersection(layout.byID.keys)
            if again { checkClashes() }
        }
        // Quick Look's arrow keys move the file selection too; keep the highlighted row in step with it.
        .onChange(of: state.selectedFileID) { _, f in
            if let f, let op = layout.proposed.first(where: { $0.fileID == f }) { selectedOp = op.id }
        }
        .onChange(of: state.planOps) { _, _ in rebuildLayout(); picked.formIntersection(layout.byID.keys) }
        .onChange(of: picked, initial: true) { _, p in Moving.shared.chosen = Array(p) }
        .onChange(of: tray.done) { _, _ in picked = selectedOp.map { [$0] } ?? [] }
        .onChange(of: state.planFolders) { _, _ in rebuildLayout() }
        .onChange(of: state.busy) { _, busy in if !busy { state.proposeIfMissing() } }
        .sheet(item: $renaming) { r in
            NameDialog("Rename folder", message: "The collection takes the same name.", prompt: "Folder name", start: (r.id as NSString).lastPathComponent, confirm: "Rename", art: { _ in FolderIcon(path: r.id, size: 118) }) { state.renamePlanFolder(r.id, to: $0) }
        }
        .sheet(item: $renamingOp) { op in
            NameDialog("Rename file", message: "Sheaf learns from how you name things.", prompt: "File name",
                       start: ((op.dst as NSString).lastPathComponent as NSString).deletingPathExtension, confirm: "Rename", art: { _ in FileIcon(path: op.src, size: 112) }) { state.renameOp(op.id, to: $0) }
        }
        .onChange(of: state.styleOffer) { _, offer in
            guard let offer else { return }
            state.styleOffer = nil
            Ask.later {
                Ask.run("Name the other \(offer.others) \(offer.kindPlural) this way?", offer.sample.map { "For example: \($0)" } ?? "",
                           confirm: "Name Them All", cancel: "Just This One", art: .files([offer.sample ?? "file"])) { state.adoptStyle(offer) }
            }
        }
    }

    /// Asks once more, then moves. Everything it does can be undone from History.
    func confirmMove() {
        let moving = proposed.filter { $0.approved }, places = Set(moving.map { ($0.dst as NSString).deletingLastPathComponent })
        let root = state.organiseRoot?.name ?? ""
        let reviewed = state.planOps, plan = state.planID
        Ask.run("Move \(moving.count) \(moving.count == 1 ? "file" : "files") into \(places.count) \(places.count == 1 ? "folder" : "folders")?",
                   (fromElsewhere ? "Some files come from other folders you added to Sheaf and will move into “\(root)”. " : "Files stay inside “\(root)”. ")
                   + "Nothing is deleted or overwritten, and you can undo the whole change from History.",
                   confirm: "Move Files", art: .folder(places.count == 1 ? (places.first ?? "") : (state.organiseRoot?.path ?? ""))) {
            guard plan == state.planID, reviewed == state.planOps else {
                state.alert = "The plan changed. Please review it again"
                return
            }
            state.applyPlan()
        }
    }

    /// A folder's divider: its name lettered on a cloth tab, standing on a line of the same cloth.
    func header(_ folder: String) -> some View {
        let existing = layout.existing[folder] ?? true
        let c = layout.home[folder].map { state.cloth($0) } ?? 0, ops = byFolder[folder] ?? []
        let all = !ops.isEmpty && ops.allSatisfy { $0.approved }
        return VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: Gap.inside) {
                ClothTab(name: FolderTrail.tidy(rel(folder)), cloth: c, renameHelp: "Rename this folder") {
                    renaming = FolderRef(id: folder)
                }
                Text("\(existing ? "Existing folder" : "New folder"), \(ops.count) \(ops.count == 1 ? "file" : "files")")
                    .font(.line).foregroundStyle(Theme.soft).lineLimit(1).fixedSize().padding(.bottom, 9)
                Spacer(minLength: Gap.small)
                Button(all ? "Leave These" : "Move These") { state.setApproved(ops, !all) }
                    .buttonStyle(.sheafLink).font(.lineStrong).fixedSize().padding(.bottom, 9)
                    .help("Approve or deselect every file in this folder")
            }
            ClothFill(index: c).frame(height: 4)
        }
        .background(dropTarget == folder ? Theme.sage : .clear)
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { items, _ in drop(items, on: folder) } isTargeted: { dropTarget = $0 ? folder : (dropTarget == folder ? nil : dropTarget) }
    }

    /// Two lines per file: its new name, then why it is going there and where it is now. Everything else is in the detail panel.
    func caption(_ op: PlanOp) -> String {
        let from = "from " + fromFolder(op)
        return op.brief.isEmpty ? from : op.brief + " · " + from
    }

    /// Opens the numbered file next to whatever holds its name, so you can pick which one you want.
    func compare(_ op: PlanOp) {
        guard let c = layout.clashes[op.id] else { return }
        let other: String
        switch c.takenBy { case .plan(let p): other = p; case .folder(let p): other = p }
        var otherOp: Int64?
        if case .plan = c.takenBy { otherOp = layout.proposed.first { $0.src == other }?.id }
        comparing = CompareItem(opID: op.id, rightOpID: otherOp, left: URL(fileURLWithPath: op.src), leftPlace: place(op.src),
                                right: URL(fileURLWithPath: other), rightPlace: place(other), identical: c.identical)
    }

    /// Applies the pick: the file you keep is moved, the other stays exactly where it is. Nothing is deleted.
    func resolve(_ item: CompareItem, _ choice: CompareChoice) {
        guard let mine = layout.byID[item.opID] else { return }
        let theirs = item.rightOpID.flatMap { layout.byID[$0] }
        switch choice {
        case .left:  state.setApproved(mine, true);  if let t = theirs { state.setApproved(t, false) }
        case .right: state.setApproved(mine, false); if let t = theirs { state.setApproved(t, true) }
        case .both:  state.setApproved(mine, true);  if let t = theirs { state.setApproved(t, true) }
        }
    }

    /// Where a file is, written for people: "Downloads › archives › Reference Docs". Never "~/".
    func place(_ path: String) -> String {
        let dir = (path as NSString).deletingLastPathComponent
        if let r = state.organiseRoot, dir == r.path || dir.hasPrefix(r.path + "/") {
            let rest = String(dir.dropFirst(r.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return ([r.name] + (rest.isEmpty ? [] : [FolderTrail.tidy(rest)])).joined(separator: " › ")
        }
        let home = NSHomeDirectory()
        return FolderTrail.tidy(dir.hasPrefix(home) ? String(dir.dropFirst(home.count)) : dir)
    }

    func select(_ op: PlanOp) { selectedOp = op.id; picked = [op.id]; state.selectedFileID = op.fileID; listFocused = true }
    /// A click picks one row. With ⌘ held it adds or removes a row, and with ⇧ every row up to it.
    func click(_ op: PlanOp) {
        let keys = NSEvent.modifierFlags
        if keys.contains(.shift), let from = selectedOp {
            let ids = folders.flatMap { byFolder[$0] ?? [] }.map(\.id)
            guard let a = ids.firstIndex(of: from), let b = ids.firstIndex(of: op.id) else { return select(op) }
            picked.formUnion(ids[min(a, b)...max(a, b)])
        } else if keys.contains(.command) {
            if picked.remove(op.id) == nil { picked.insert(op.id); if selectedOp == nil { selectedOp = op.id; state.selectedFileID = op.fileID } }
            else if selectedOp == op.id { selectedOp = nil }
        } else { select(op) }
    }
    /// Every picked row, when this is one of them.
    func together(_ op: PlanOp) -> [Int64] { picked.contains(op.id) ? Array(picked) : [op.id] }

    /// Up and down arrows move through the rows in the order shown. With Quick Look open the preview follows.
    func step(_ d: Int) -> KeyPress.Result {
        let ops = folders.flatMap { byFolder[$0] ?? [] }
        guard !ops.isEmpty else { return .ignored }
        let i = selectedOp.flatMap { id in ops.firstIndex { $0.id == id } }
        let n = min(max((i ?? (d > 0 ? -1 : ops.count)) + d, 0), ops.count - 1)
        let op = ops[n]
        select(op)
        state.hoveredFileID = nil
        if state.previewURL != nil, FileManager.default.fileExists(atPath: op.src) { state.previewURL = URL(fileURLWithPath: op.src) }
        return .handled
    }

    /// The numbered tag in one line, and what you can do about it.
    func clashPopover(_ c: PlanClash, op: PlanOp) -> some View {
        let other: String = { switch c.takenBy { case .plan(let p): return p; case .folder(let p): return p } }()
        return VStack(alignment: .leading, spacing: 8) {
            Text(c.identical ? "Exact copy of \((other as NSString).lastPathComponent)" : "Same name as \((other as NSString).lastPathComponent)")
                .font(.lineStrong).foregroundStyle(Theme.ink).lineLimit(2)
            Button("Compare Side by Side") { clashInfo = nil; compare(op) }
            Button(op.approved ? "Leave where it is" : "Move it after all") { state.setApproved(op, !op.approved); clashInfo = nil }
            Button("Rename") { clashInfo = nil; renamingOp = op }
        }
        .buttonStyle(.sheafLink).font(.lineStrong)
        .padding(Gap.inside).frame(width: 280, alignment: .leading)
        .background(Theme.page)
    }

    func row(_ op: PlanOp, folder: String) -> some View {
        let oldName = (op.src as NSString).lastPathComponent, newName = (op.dst as NSString).lastPathComponent
        return VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: Gap.item) {
            Toggle("", isOn: Binding(get: { op.approved }, set: { state.setApproved(op, $0) })).labelsHidden()
            FileIcon(path: op.src, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(newName).font(.system(size: 14, weight: .semibold)).strikethrough(!op.approved && !layout.loose.contains(op.fileID))
                    .foregroundStyle(op.approved ? .primary : Theme.soft).lineLimit(1).truncationMode(.middle)
                Text((selectedOp == op.id && oldName != newName ? "was \(oldName)  ·  " : "") + "from " + fromFolder(op))
                    .font(.system(size: 12)).foregroundStyle(Theme.soft).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if selectedOp == op.id {
                HStack(spacing: 8) {
                    Button("Change Folder") { Moving.shared.ask(together(op)) }.buttonStyle(.sheafSecondary).controlSize(.small).help("Send it to another folder (M)")
                    if layout.clashes[op.id] != nil { Button("Compare") { compare(op) }.buttonStyle(.sheafSecondary).controlSize(.small) }
                    Menu {
                        Button("Preview") { state.togglePreview() }
                        Button("Rename") { renamingOp = op }
                    } label: { Text("More") }
                    .menuStyle(.borderlessButton).fixedSize().font(.system(size: 12))
                }
            }
            if layout.loose.contains(op.fileID) {
                Text("Loose fit").font(.noteStrong).foregroundStyle(Theme.markText).padding(.horizontal, 10).padding(.vertical, 5).background(Theme.mark)
                    .help(op.approved ? "Linked to only a few files here. Take the tick off to leave it where it is." : "Linked to only a few files here, so it stays where it is unless you tick it.")
            }
            if let c = layout.clashes[op.id] {
                Button { clashInfo = op.id } label: {
                    HStack(spacing: 4) {
                        Text(c.identical ? "Exact copy" : "Same name").font(.noteStrong)
                        SIcon("chevron.down").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(Theme.markText).padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Theme.mark)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { if $0 { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
                .popover(isPresented: Binding(get: { clashInfo == op.id }, set: { if !$0 { clashInfo = nil } }), arrowEdge: .leading) {
                    clashPopover(c, op: op)
                }
            }
        }
        .padding(.vertical, 7).padding(.horizontal, Gap.small)
        .background(selectedOp == op.id || picked.contains(op.id) ? Theme.sage.opacity(0.6) : .clear)
        if selectedOp == op.id { RowActions(id: op.fileID, leading: Gap.small) }
        }
        .overlay(alignment: .bottom) { Rule().padding(.horizontal, Gap.small) }       // in line with the tab above and the buttons below
        .padding(.horizontal, Gap.page - Gap.small)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { select(op); state.togglePreview() }
        .onTapGesture { click(op) }
        .help(caption(op))
        .previewOnHover(op.fileID)
        .carried({ together(op).map(String.init).joined(separator: ",") }) { CarriedFiles(path: op.src, name: newName, count: together(op).count) }
        .dropDestination(for: String.self) { items, _ in drop(items, on: folder) }
        .rightClickCard { done in
            StampSheet(actions: [StampAction("Rename", "pencil") { renamingOp = op },
                                 StampAction("Change Folder", "arrow.right.circle") { Moving.shared.ask(together(op)) },
                                 StampAction("Show in Library", "square.grid.2x2") { state.selectedFileID = op.fileID; state.section = .library }],
                       done: done).background(Theme.page)
        }
    }
}

/// Keeps hover inside one row, so moving the pointer redraws that row and not the whole list.
struct HoverRow<Content: View>: View {
    @State private var hover = false
    @ViewBuilder let content: (Bool) -> Content
    var body: some View { content(hover).onHover { hover = $0 } }
}
