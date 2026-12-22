import SwiftUI
import SheafCore

/// Turns groups into real folders. Groups are what Sheaf thinks belongs together and never
/// touch the disk; this screen is the only place files are moved, and only after approval.
struct OrganiseView: View {
    @EnvironmentObject var state: AppState
    @State private var confirm = false
    @State private var renaming: String?
    @State private var newName = ""
    @State private var clashInfo: Int64?
    @State private var dropTarget: String?
    @State private var sending: Int64?
    @State private var renamingOp: Int64?
    @State private var opName = ""
    @State private var selectedOp: Int64?
    @State private var comparing: CompareItem?
    /// "Suggest clearer file names" was switched since the list was made.
    @State private var namesChanged = false
    @FocusState private var listFocused: Bool

    /// The plan sorted into folders once per change, not on every redraw: hovering or scrolling used to
    /// re-sort hundreds of moves for every row and heading, which froze scrolling.
    struct Layout { var proposed: [PlanOp] = []; var folders: [String] = []; var byFolder: [String: [PlanOp]] = [:]; var existing: [String: Bool] = [:]; var clashes: [Int64: PlanClash] = [:]
        /// Row text and lookups, worked out once per plan so scrolling and selecting only draw what is visible.
        var captions: [Int64: String] = [:]; var byID: [Int64: PlanOp] = [:]; var firstID: Int64? }
    @State private var layout = Layout()
    func rebuildLayout() {
        let p = state.planOps.filter { $0.status == "proposed" }
        let by = Dictionary(grouping: p) { ($0.dst as NSString).deletingLastPathComponent }
        var ex: [String: Bool] = [:]
        for f in by.keys { ex[f] = meta(f)?.existing ?? FileManager.default.fileExists(atPath: f) }
        layout = Layout(proposed: p, folders: by.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }, byFolder: by, existing: ex,
                        clashes: state.store.planClashes(p))
        var caps = layout.captions
        for op in p where caps[op.id] == nil { caps[op.id] = caption(op) }   // depends on the source and reason only, so toggling reuses it
        layout.captions = caps
        layout.byID = Dictionary(p.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        state.organiseOrder = layout.folders.flatMap { layout.byFolder[$0] ?? [] }.map(\.fileID)
        layout.firstID = p.first(where: { layout.clashes[$0.id] != nil })?.id ?? layout.folders.first.flatMap { layout.byFolder[$0]?.first?.id }
    }
    var proposed: [PlanOp] { layout.proposed }
    var approvedCount: Int { proposed.filter { $0.approved }.count }
    var byFolder: [String: [PlanOp]] { layout.byFolder }
    var folders: [String] { layout.folders }
    /// What stays put, said before anything moves.
    var looseNote: String {
        let grouped = Set(state.clusters.flatMap(\.memberIDs))
        let n = state.files.filter { $0.status == .indexed && !$0.missing && !grouped.contains($0.id) }.count
        return n == 0 ? "" : (n == 1 ? "1 file is in no collection and stays where it is." : "\(n) files are in no collection and stay where they are.")
    }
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
            VStack(alignment: .leading, spacing: Gap.inside) {
                if let tx = state.lastApplied {
                    let n = state.transactions.first { $0.id == tx }?.moveCount ?? 0
                    DeepPanel(n == 1 ? "1 file is in its folder" : (n > 0 ? "\(n) files are in their folders" : "Your files are in their folders"),
                              detail: "Search still finds them by their old names.") {
                        HStack(spacing: Gap.small) {
                            Button("Undo everything") { state.rollback(tx) }.buttonStyle(.plain).font(.lineStrong).foregroundStyle(.white)
                                .padding(.horizontal, Gap.inside).frame(height: 40).contentShape(Rectangle())
                            if let r = state.organiseRoot {
                                Button("Open in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: r.path)) }.buttonStyle(.sheafLight)
                            }
                        }
                    }
                }
                PageHeader(folders.count == 1 ? "Turn a collection into a folder" : "Turn collections into folders",
                           detail: "The same collections, now as folders in \(state.organiseRoot?.name ?? "Finder"). Nothing moves until you say so.")
                HStack(spacing: Gap.inside) {
                    Toggle("Suggest clearer file names", isOn: $state.renameEnabled).toggleStyle(.checkbox).font(.line)
                        .onChange(of: state.renameEnabled) { _, _ in namesChanged.toggle() }
                    Spacer(minLength: 0)
                    clashMenu
                    Button(namesChanged ? "Update the names" : "Start over") { namesChanged = false; state.propose() }.buttonStyle(.sheafSecondary)
                        .disabled(state.clusters.isEmpty || state.organiseRoot == nil || state.busy)
                        .help("Make the list again from every collection. Your changes here are dropped.")
                }
            }
            .padding(.horizontal, Gap.page).padding(.top, Gap.panel).padding(.bottom, Gap.inside)
            Divider()
            if proposed.isEmpty {
                ContentUnavailableView {
                    Label(state.planID == nil ? "Nothing to show yet" : "Nothing to move", systemImage: "folder.badge.gearshape")
                } description: {
                    Text(state.busy ? "Sheaf is still reading. The folders appear as soon as your collections do."
                         : state.clusters.isEmpty ? "Folders are made from collections, and there are none yet."
                         : state.planID == nil ? "Choose Start over to see the folders your \(state.clusters.count) collections would make."
                         : "Every file in a collection is already in its folder.")
                }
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
                                header(folder).padding(.horizontal, Gap.page).padding(.top, Gap.panel).padding(.bottom, Gap.small)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Theme.page)
                            }
                        }
                    }
                    .padding(.bottom, 12)
                }
                .focusable().focused($listFocused)
                .onKeyPress(.downArrow) { step(1) }
                .onKeyPress(.upArrow) { step(-1) }
                .onChange(of: selectedOp) { _, id in if let id { proxy.scrollTo(id) } }
                }
                Divider()
                HStack(spacing: Gap.small) {
                    Text(looseNote).font(.line).foregroundStyle(.secondary).lineLimit(2)
                    Spacer(minLength: Gap.inside)
                    Button("Not now") { state.discardPlan(); state.section = .overview }.buttonStyle(.sheafSecondary)
                    Button(approvedCount == 1 ? "Move 1 file" : "Move \(approvedCount) files") { confirm = true }
                        .buttonStyle(.sheafPrimary).disabled(approvedCount == 0)
                }
                .controlSize(.large)
                .padding(.horizontal, Gap.page).padding(.vertical, Gap.item)
            }
        }
        .navigationTitle("Make folders")
        .sheet(isPresented: Binding(get: { sending != nil }, set: { if !$0 { sending = nil } })) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Send to folder").font(.headline)
                List(folders, id: \.self) { f in
                    Button { if let id = sending { state.retarget([id], to: f) }; sending = nil } label: {
                        Label(FolderTrail.tidy(rel(f)), systemImage: "folder").frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                .frame(width: 360, height: 300)
                HStack { Spacer(); Button("Cancel", role: .cancel) { sending = nil } }
            }
            .padding(16)
        }
        .sheet(item: $comparing) { item in
            CompareSheet(item: item) { resolve(item, $0) }
        }
        .onAppear { state.freshenPlan(); rebuildLayout(); listFocused = true }
        // Quick Look's arrow keys move the file selection too; keep the highlighted row in step with it.
        .onChange(of: state.selectedFileID) { _, f in
            if let f, let op = layout.proposed.first(where: { $0.fileID == f }) { selectedOp = op.id }
        }
        .onChange(of: state.planOps) { _, _ in rebuildLayout() }
        .onChange(of: state.planFolders) { _, _ in rebuildLayout() }
        .onChange(of: state.busy) { _, busy in if !busy { state.freshenPlan() } }
        .confirmationDialog("Move \(approvedCount) files into \(Set(proposed.filter { $0.approved }.map { ($0.dst as NSString).deletingLastPathComponent }).count) folders?",
                            isPresented: $confirm) {
            Button("Move Files") { state.applyPlan() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text((fromElsewhere ? "Some files come from other folders you added to Sheaf and will move into “\(state.organiseRoot?.name ?? "")”. "
                  : "Files stay inside “\(state.organiseRoot?.name ?? "")”. ")
                 + "Nothing is deleted or overwritten, and you can undo the whole change.")
        }
        .alert("Rename Folder", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Folder name", text: $newName)
            Button("Rename") { if let f = renaming { state.renamePlanFolder(f, to: newName) }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: { Text("The collection takes the same name.") }
        .alert("Rename File", isPresented: Binding(get: { renamingOp != nil }, set: { if !$0 { renamingOp = nil } })) {
            TextField("File name", text: $opName)
            Button("Rename") { if let id = renamingOp { state.renameOp(id, to: opName) }; renamingOp = nil }
            Button("Cancel", role: .cancel) { renamingOp = nil }
        } message: { Text("Sheaf learns from how you name things.") }
        .alert(state.styleOffer.map { "Name the other \($0.others) \($0.kindPlural) this way?" } ?? "",
               isPresented: Binding(get: { state.styleOffer != nil }, set: { if !$0 { state.styleOffer = nil } })) {
            Button("Name Them All") { if let o = state.styleOffer { state.adoptStyle(o) } }
            Button("Just This One", role: .cancel) { state.styleOffer = nil }
        } message: { Text(state.styleOffer?.sample.map { "For example: \($0)" } ?? "") }
    }

    /// Files that would share a name, and what to do with all of them at once.
    @ViewBuilder var clashMenu: some View {
        if !layout.clashes.isEmpty {
            let n = layout.clashes.count, same = layout.clashes.values.filter(\.identical).count
            Menu {
                if same > 0 {
                    Button("Leave the \(same) exact \(same == 1 ? "copy" : "copies") where \(same == 1 ? "it is" : "they are")") {
                        state.setApproved(layout.clashes.values.filter(\.identical).compactMap { layout.byID[$0.opID] }, false)
                    }
                }
                Button("Select all numbered files") { state.setApproved(layout.clashes.keys.compactMap { layout.byID[$0] }, true) }
                Button("Leave all numbered files where they are") { state.setApproved(layout.clashes.keys.compactMap { layout.byID[$0] }, false) }
            } label: {
                HStack(spacing: Gap.hair) {
                    Text("\(n) with the same name").font(.note.weight(.medium))
                    SheafIcons.sized("chevron.down", 10)
                }
                .foregroundStyle(.orange).padding(.horizontal, Gap.item).padding(.vertical, Gap.hair)
                .background(Capsule().fill(Color.orange.opacity(0.16)))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Files that would share a name. Click to choose what to do.")
        }
    }

    func header(_ folder: String) -> some View {
        let existing = layout.existing[folder] ?? true
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(FolderTrail.tidy(rel(folder))).font(.blockTitle).foregroundStyle(Theme.ink)
            Button { newName = (folder as NSString).lastPathComponent; renaming = folder } label: { SIcon("pencil") }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Rename this folder").accessibilityLabel("Rename folder")
            Text("\(byFolder[folder]?.count ?? 0) \(byFolder[folder]?.count == 1 ? "file" : "files"), \(existing ? "into your folder" : "new folder")").font(.note).foregroundStyle(.secondary)
            Spacer()
            let ops = byFolder[folder] ?? []
            let all = !ops.isEmpty && ops.allSatisfy { $0.approved }
            Button(all ? "Untick all" : "Tick all") { state.setApproved(ops, !all) }
                .buttonStyle(.sheafLink).font(.note).help("Tick or untick every file in this folder")
        }
        .padding(.vertical, 2)
        .background(dropTarget == folder ? Theme.accent.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 5))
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

    func select(_ op: PlanOp) { selectedOp = op.id; state.selectedFileID = op.fileID; listFocused = true }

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
                .font(.callout.weight(.medium)).lineLimit(2)
            Button("Compare side by side") { clashInfo = nil; compare(op) }
            Button(op.approved ? "Leave where it is" : "Move it after all") { state.setApproved(op, !op.approved); clashInfo = nil }
            Button("Rename") { clashInfo = nil; opName = ((op.dst as NSString).lastPathComponent as NSString).deletingPathExtension; renamingOp = op.id }
        }
        .buttonStyle(.link)
        .padding(12).frame(width: 260, alignment: .leading)
    }

    func row(_ op: PlanOp, folder: String) -> some View {
        let oldName = (op.src as NSString).lastPathComponent, newName = (op.dst as NSString).lastPathComponent
        return HStack(spacing: 14) {
            Toggle("", isOn: Binding(get: { op.approved }, set: { state.setApproved(op, $0) })).labelsHidden()
            VStack(alignment: .leading, spacing: 0) {
                Text(newName).font(.lineStrong).strikethrough(!op.approved)
                    .foregroundStyle(op.approved ? .primary : .secondary).lineLimit(1).truncationMode(.middle)
                Text((oldName != newName ? "Was \(oldName), in " : "From ") + fromFolder(op))
                    .font(.note).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if selectedOp == op.id {
                HStack(spacing: 8) {
                    if layout.clashes[op.id] != nil { Button("Compare") { compare(op) }.buttonStyle(.sheafSecondary).controlSize(.small) }
                    Menu {
                        Button("Preview") { state.togglePreview() }
                        Button("Rename") { opName = ((op.dst as NSString).lastPathComponent as NSString).deletingPathExtension; renamingOp = op.id }
                        Button("Send to Folder") { sending = op.id }
                    } label: { Text("More") }
                    .menuStyle(.borderlessButton).fixedSize().font(.system(size: 12))
                }
            }
            if let c = layout.clashes[op.id] {
                Button { clashInfo = op.id } label: {
                    HStack(spacing: 4) {
                        Text(c.identical ? "Exact copy" : "Same name").font(.system(size: 12, weight: .medium))
                        SIcon("chevron.down").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(.orange).padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Capsule().fill(Color.orange.opacity(0.16)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { if $0 { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
                .popover(isPresented: Binding(get: { clashInfo == op.id }, set: { if !$0 { clashInfo = nil } }), arrowEdge: .leading) {
                    clashPopover(c, op: op)
                }
            }
        }
        .padding(.vertical, Gap.small).padding(.horizontal, Gap.page)
        .background(selectedOp == op.id ? Theme.accent.opacity(0.14) : .clear)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { select(op); state.togglePreview() }
        .onTapGesture { select(op) }
        .help(layout.captions[op.id] ?? place(op.src))
        .previewOnHover(op.fileID)
        .draggable(String(op.id))
        .dropDestination(for: String.self) { items, _ in drop(items, on: folder) }
        // Two plain items per row. The folder list lives in one shared sheet: building a submenu of every
        // folder for each of hundreds of rows made scrolling stutter.
        .contextMenu {
            Button("Rename") { opName = ((op.dst as NSString).lastPathComponent as NSString).deletingPathExtension; renamingOp = op.id }
            Button("Send to Folder") { sending = op.id }
            Button("Show in All files") { state.selectedFileID = op.fileID; state.section = .library }
        }
    }
}

/// Keeps hover inside one row, so moving the pointer redraws that row and not the whole list.
struct HoverRow<Content: View>: View {
    @State private var hover = false
    @ViewBuilder let content: (Bool) -> Content
    var body: some View { content(hover).onHover { hover = $0 } }
}
