import SwiftUI
import UniformTypeIdentifiers
import SheafCore

/// One row of the Library: a file, or a folder holding files and folders, as they are on disk.
struct LibraryNode: Identifiable {
    let id: Int64                  // a file's id; folders get negative ids
    let name: String
    let path: String
    let file: FileRecord?
    var children: [LibraryNode]?
    let size: Int64
    let mtime: Double
    let fileCount: Int
    var isFolder: Bool { file == nil }
    var kindForSorting: String { file?.kindForSorting ?? " folder" }

    /// Files laid out in their real folders. With several folders added and none chosen, each added
    /// folder is a top-level row; otherwise the rows are the chosen folder's contents.
    static func tree(_ files: [FileRecord], roots: [RootFolder], showRoots: Bool,
                     sort: [KeyPathComparator<LibraryNode>]) -> [LibraryNode] {
        final class Dir {
            let name: String, path: String
            var files: [FileRecord] = []
            var subs: [String: Dir] = [:]
            init(_ name: String, _ path: String) { self.name = name; self.path = path }
        }
        let rootPath = Dictionary(roots.map { ($0.id, $0.path) }, uniquingKeysWith: { a, _ in a })
        var tops: [Int64: Dir] = [:]
        for f in files {
            guard let rp = rootPath[f.rootID] else { continue }
            let top = tops[f.rootID] ?? Dir((rp as NSString).lastPathComponent, rp)
            tops[f.rootID] = top
            let rel = f.path.hasPrefix(rp + "/") ? String(f.path.dropFirst(rp.count + 1)) : f.name
            var dir = top
            for part in rel.split(separator: "/").dropLast().map(String.init) {
                let sub = dir.subs[part] ?? Dir(part, dir.path + "/" + part)
                dir.subs[part] = sub
                dir = sub
            }
            dir.files.append(f)
        }
        func node(_ d: Dir) -> LibraryNode {
            let kids = order(d.subs.values.map(node)) + order(d.files.map(leaf))
            // The same folder keeps the same id from one redraw to the next, so it stays open.
            let id = LibraryNode.folderID(d.path)
            return LibraryNode(id: id, name: d.name, path: d.path, file: nil, children: kids,
                               size: kids.reduce(0) { $0 + $1.size }, mtime: kids.map(\.mtime).max() ?? 0,
                               fileCount: kids.reduce(0) { $0 + $1.fileCount })
        }
        func leaf(_ f: FileRecord) -> LibraryNode {
            LibraryNode(id: f.id, name: f.name, path: f.path, file: f, children: nil, size: f.size, mtime: f.mtime, fileCount: 1)
        }
        func order(_ list: [LibraryNode]) -> [LibraryNode] { list.sorted(using: sort) }
        let built = tops.keys.sorted().compactMap { tops[$0] }.map(node)
        if showRoots { return order(built) }
        // One folder: its contents are the top level (folders first, as in Finder).
        return built.flatMap { $0.children ?? [] }
    }

    /// A stable negative id for a folder path (FNV-1a), so folder rows never clash with file ids.
    static func folderID(_ path: String) -> Int64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in path.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return -Int64(h >> 2) - 1
    }

    static func flat(_ files: [FileRecord], sort: [KeyPathComparator<LibraryNode>]) -> [LibraryNode] {
        files.map { LibraryNode(id: $0.id, name: $0.name, path: $0.path, file: $0, children: nil, size: $0.size, mtime: $0.mtime, fileCount: 1) }
            .sorted(using: sort)
    }

    /// Files in the order they appear, top to bottom, with every folder open.
    static func fileOrder(_ nodes: [LibraryNode]) -> [Int64] {
        nodes.flatMap { $0.file != nil ? [$0.id] : fileOrder($0.children ?? []) }
    }
}

struct LibraryView: View {
    @EnvironmentObject var state: AppState
    @Remembered("library.filter") private var filter = ""
    /// Click a column title to sort by it; click again to reverse.
    @Remembered("library.sort") private var sortOrder = [KeyPathComparator(\LibraryNode.name, comparator: .localizedStandard)]
    /// "folders" (outline), "list" (one flat list) or "grid" (big icons, folders open like Finder).
    @AppStorage("libraryLayout") private var layout = "folders"
    var asFolders: Bool { true }
    /// A folder opened by double-clicking it, as in Finder. Nil shows the top level.
    private var openFolder: String? {
        get { state.openFolder }
        nonmutating set { state.openFolder = newValue }
    }
    private var cache: NodeCache { state.nodeCache }

    var group: Cluster? { state.libraryGroup.flatMap { g in state.clusters.first { $0.id == g } } }
    var shownFiles: [FileRecord] {
        var list = state.files.filter { !$0.missing }
        if let g = group { let ids = Set(g.memberIDs); list = list.filter { ids.contains($0.id) } }
        if !filter.isEmpty { list = list.filter { $0.name.localizedCaseInsensitiveContains(filter) } }
        return list
    }
    /// Folders are shown unless a filter or a group narrows the list, where a flat list is easier to read.
    var showsFolders: Bool { asFolders && filter.isEmpty && group == nil }
    var nodes: [LibraryNode] {
        let key = "\(state.filesRevision)|\(state.clustersRevision)|\(filter)|\(group?.id ?? -2)|\(asFolders)|\(openFolder ?? "")|\(state.selectedRoot ?? -2)|\(state.roots.count)|\(String(describing: sortOrder))"
        if cache.key == key { return cache.value }
        let value = computeNodes()
        cache.key = key; cache.value = value
        return value
    }

    private func computeNodes() -> [LibraryNode] {
        guard showsFolders else { return LibraryNode.flat(shownFiles, sort: sortOrder) }
        let tree = LibraryNode.tree(shownFiles, roots: state.roots, showRoots: state.selectedRoot == nil && state.roots.count > 1, sort: sortOrder)
        if let open = openFolder, let n = Self.find(open, in: tree) { return n.children ?? [] }
        return tree
    }
    static func find(_ path: String, in nodes: [LibraryNode]) -> LibraryNode? {
        for n in nodes where n.isFolder {
            if n.path == path { return n }
            if let hit = find(path, in: n.children ?? []) { return hit }
        }
        return nil
    }
    /// The trail from the shown top level down to the opened folder, for the path bar.
    var trail: [(name: String, path: String?)] {
        guard showsFolders, let open = openFolder else { return [] }
        let base = state.roots.first { open == $0.path || open.hasPrefix($0.path + "/") }
        guard let base else { return [] }
        var out: [(String, String?)] = [(base.name, nil)]
        var path = base.path
        for part in open.dropFirst(base.path.count + 1).split(separator: "/") {
            path += "/" + part
            out.append((String(part), path))
        }
        return out
    }

    func relativeFolder(_ f: FileRecord) -> String? {
        guard let root = state.roots.first(where: { $0.id == f.rootID }) else { return nil }
        let dir = (f.path as NSString).deletingLastPathComponent
        guard dir.hasPrefix(root.path + "/") else { return nil }
        return String(dir.dropFirst(root.path.count + 1))
    }

    var body: some View {
        let rows = nodes
        VStack(spacing: 0) {
          if !state.roots.isEmpty { band } else { InkHeader("Library") }
          HSplitView {
            Group {
                if state.roots.isEmpty {
                    ContentUnavailableView {
                        Label("No folders yet", systemImage: "folder.badge.plus")
                    } description: {
                        Text("Add a folder to start.")
                    } actions: {
                        Button("Add Folder") { state.addFolder() }.buttonStyle(.sheafPrimary)
                    }.readable()
                } else {
                  VStack(spacing: 0) {
                    if group != nil || !trail.isEmpty { pathBar }
                    if layout == "grid" {
                        libraryGrid(rows)
                    } else {
                    Table(rows, children: \.children, selection: $state.selectedFileID, sortOrder: $sortOrder) {
                        TableColumn("Name", value: \.name, comparator: .localizedStandard) { n in
                            HStack(spacing: 7) {
                                if n.isFolder {
                                    FolderIcon(path: n.path, size: 20)
                                } else {
                                    FileIcon(path: n.path, size: 20)
                                }
                                Text(n.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                                if n.isFolder {
                                    Text("\(n.fileCount)").font(.note).foregroundStyle(Theme.soft).monospacedDigit()
                                } else if !showsFolders, let f = n.file, let rel = relativeFolder(f) {
                                    Text(rel).font(.note).foregroundStyle(Theme.soft).lineLimit(1).truncationMode(.head)
                                }
                                Spacer(minLength: 0)
                                if let f = n.file { StatusBadge(file: f) }
                            }
                            .contentShape(Rectangle())
                            .modifier(HoverPreview(id: n.file?.id))
                        }.width(min: 130, ideal: 220)
                        TableColumn("Collection") { n in
                            if let f = n.file, let c = state.cluster(of: f.id) {
                                GroupPill(label: c.label, color: state.groupColor(c.id))
                            } else if n.file != nil { Text("None").foregroundStyle(Theme.soft) }
                        }.width(min: 70, ideal: 130)
                        TableColumn("Kind", value: \.kindForSorting) { n in
                            if let f = n.file {
                                Text(f.kindLabel).lineLimit(1)
                            } else {
                                Text("Folder").foregroundStyle(Theme.soft)
                            }
                        }.width(min: 64, ideal: 100)
                        TableColumn("Size", value: \.size) { n in
                            Text(ByteCountFormatter.string(fromByteCount: n.size, countStyle: .file)).monospacedDigit()
                                .foregroundStyle(n.isFolder ? Theme.soft : .primary)
                        }.width(min: 56, ideal: 70, max: 90)
                        TableColumn("Modified", value: \.mtime) { n in
                            Text(Date(timeIntervalSince1970: n.mtime), format: .dateTime.day().month().year())
                                .foregroundStyle(n.isFolder ? Theme.soft : .primary)
                        }.width(min: 70, ideal: 96, max: 110)
                    }
                    // Double-click opens a file, or opens a folder in place; right-click offers the rest.
                    .contextMenu(forSelectionType: Int64.self) { ids in
                        let files = ids.filter { $0 >= 0 }
                        if files.isEmpty {
                            let folders = ids.compactMap { id in folderPath(id, in: rows) }
                            Button("Open") { openFolder = folders.first }.disabled(folders.count != 1)
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(folders.map { URL(fileURLWithPath: $0) }) }
                                .disabled(folders.isEmpty)
                        } else {
                            FileMenu(ids: Array(files))
                        }
                    } primaryAction: { ids in
                        for id in ids {
                            if let f = state.allFiles[id] { NSWorkspace.shared.open(URL(fileURLWithPath: f.path)) }
                            else if let p = folderPath(id, in: rows) { openFolder = p; state.selectedFileID = nil; break }
                        }
                    }
                    .onDeleteCommand { if let id = state.selectedFileID, id >= 0 { state.askToTrash([id]) } }
                    .scrollContentBackground(.hidden)
                    .alternatingRowBackgrounds(.disabled)
                    .listKeepsPlace("library-" + spot, folders: showsFolders ? "\(state.filesRevision)|\(String(describing: sortOrder))" : nil)
                    .padding(.horizontal, Gap.item)
                    }
                  }
                }
            }
            .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
            if state.showInspector, let f = state.selectedFile {
                FileDetailView(file: f).frame(minWidth: 280, idealWidth: 340, maxWidth: 680)   // drag the divider to widen
            }
          }
        }
        .navigationTitle("Library")
        .onChange(of: LibraryNode.fileOrder(rows), initial: true) { _, ids in state.libraryOrder = ids }
    }

    /// The list on show: the top level, an open folder, or one collection.
    private var spot: String { state.libraryGroup.map { "book-\($0)" } ?? openFolder ?? "" }

    /// The same head as Collections: the name, a line about it, the filter, and how to lay the files out.
    var band: some View {
        InkHeader("Library", detail: filter.isEmpty ? "\(state.files.filter { !$0.missing }.count) files, as they sit on your Mac" : "\(shownFiles.count) matching “\(filter)”") {
            HStack(spacing: 20) {
                SheafField(prompt: "Filter by name", text: $filter, onInk: true).frame(width: 214)
                SheafTabs(options: [(value: "folders", title: "List"), (value: "grid", title: "Cards")], selection: $layout, onInk: true)
            }
        }
    }

    /// The collection the list is narrowed to, or the trail down to the open folder.
    var pathBar: some View {
        HStack(spacing: Gap.small) {
            if let g = group {
                HStack(spacing: Gap.small) {
                    Button { state.showGroup(g.id) } label: { SmallBook(cloth: state.cloth(g.id), size: 18).contentShape(Rectangle()) }
                        .buttonStyle(.plain).help("Open this collection").accessibilityLabel("Open \(g.label)")
                    EditableName(collection: g, font: .lineStrong).foregroundStyle(Theme.ink)
                    Text("\(shownFiles.count)").monospacedDigit().foregroundStyle(Theme.soft)
                }
                .rightClickCard { done in BookCard(collection: g, actions: state.bookActions(g, here: .library), done: done) }
                Button("Show All Files") { state.stepUp { $0.libraryGroup = nil } }.buttonStyle(.sheafLink)
            } else {
                Button { state.stepUp { $0.openFolder = nil } } label: { SIcon("chevron.left") }
                    .buttonStyle(.borderless).help("Back to the top level")
                ForEach(Array(trail.enumerated()), id: \.offset) { i, step in
                    if i > 0 { SIcon("chevron.right").font(.note).foregroundStyle(Theme.soft) }
                    if i == trail.count - 1 {
                        Text(step.name).font(.lineStrong).foregroundStyle(Theme.ink)
                    } else {
                        Button(step.name) { state.stepUp { $0.openFolder = step.path } }.buttonStyle(.sheafLink)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .font(.line)
        .padding(.horizontal, Gap.page).padding(.vertical, 10)
    }

    /// Folders as a row of card folders, then the files as index cards in columns.
    /// Folders open on click; files select on click and open on double-click.
    func libraryGrid(_ rows: [LibraryNode]) -> some View {
        let folders = rows.filter(\.isFolder), files = rows.filter { !$0.isFolder }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: Gap.page) {
                if !folders.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: Gap.item)], alignment: .leading, spacing: Gap.item) { ForEach(folders) { drawer($0) } }
                }
                if !files.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: Gap.page)], alignment: .leading, spacing: 0) { ForEach(files) { card($0) } }
                }
            }
            .padding(.horizontal, Gap.page).padding(.vertical, Gap.panel)
            .keepsPlace("library-" + spot)
        }
        .onDeleteCommand { if let id = state.selectedFileID, id >= 0 { state.askToTrash([id]) } }
    }

    /// A folder on the green table.
    func drawer(_ n: LibraryNode) -> some View {
        Button { openFolder = n.path; state.selectedFileID = nil } label: {
            HStack(spacing: Gap.item) {
                FolderIcon(path: n.path, size: 46)
                VStack(alignment: .leading, spacing: 1) {
                    Text(n.name).font(.lineStrong).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                    Text("\(n.fileCount) \(n.fileCount == 1 ? "file" : "files")").font(.note).foregroundStyle(Theme.soft).monospacedDigit()
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Gap.item).frame(height: 66)
            .background(Theme.board).contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .help(n.name)
        .rightClickCard { done in
            StampSheet(actions: [StampAction("Open", "arrow.right.circle") { openFolder = n.path },
                                 StampAction("Show in Finder", "folder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: n.path)]) }],
                       done: done).background(Theme.page)
        }
    }

    func card(_ n: LibraryNode) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: Gap.item) {
                FileIcon(path: n.path, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(n.name).font(.lineStrong).lineLimit(1).truncationMode(.middle)
                    Text(ByteCountFormatter.string(fromByteCount: n.size, countStyle: .file)).font(.note).foregroundStyle(Theme.soft).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Gap.small).frame(height: 54)
            .background(state.selectedFileID == n.id ? Theme.sage.opacity(0.7) : .clear)
            Rule()
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { NSWorkspace.shared.open(URL(fileURLWithPath: n.path)) }
        .onTapGesture { state.selectedFileID = n.id }
        .fileCard(n.id)
        .help(n.name)
        .modifier(HoverPreview(id: n.file?.id))
        .accessibilityElement(children: .combine).accessibilityAddTraits(state.selectedFileID == n.id ? [.isButton, .isSelected] : .isButton)
    }

    func folderPath(_ id: Int64, in nodes: [LibraryNode]) -> String? {
        for n in nodes {
            if n.id == id { return n.isFolder ? n.path : nil }
            if let p = folderPath(id, in: n.children ?? []) { return p }
        }
        return nil
    }
}

/// Space previews the file under the pointer; folders have nothing to preview.
struct HoverPreview: ViewModifier {
    let id: Int64?
    func body(content: Content) -> some View {
        if let id { content.previewOnHover(id) } else { content }
    }
}

struct StatusBadge: View {
    let file: FileRecord
    var body: some View {
        switch file.status {
        case .indexed:
            EmptyView()
        case .pending:
            SIcon("clock").font(.note).foregroundStyle(Theme.soft).help("Not read yet. Click Check for Changes.")
        case .failed:
            SIcon("exclamationmark.triangle.fill").font(.note).foregroundStyle(Theme.rustText).help("Could not be read. " + (file.error ?? ""))
        }
    }
}

/// One file, beside the list: what it is, what you can do with it, and where it belongs. The rest is under More.
struct FileDetailView: View {
    @EnvironmentObject var state: AppState
    let file: FileRecord

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Gap.inside) {
                HStack(alignment: .top, spacing: Gap.item) {
                    FileIcon(path: file.path, size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(foldable).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(3).truncationMode(.middle)
                            .help(file.name).accessibilityLabel(file.name)
                        Text(facts).font(.note).foregroundStyle(Theme.soft).monospacedDigit().lineLimit(1)
                    }
                    Spacer(minLength: Gap.hair)
                    // Closes this file only: the next one you click shows its details again.
                    Button { state.selectedFileID = nil } label: { SIcon("xmark").frame(width: 24, height: 24).contentShape(Rectangle()) }
                        .buttonStyle(.plain).foregroundStyle(Theme.soft)
                        .help("Close").accessibilityLabel("Close details")
                }
                // In a narrow panel the pictures go below the button.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Gap.item) { openButton; tools }
                    VStack(alignment: .leading, spacing: Gap.small) { openButton; tools.padding(.leading, -7) }
                }
                if let e = file.error { Text(e).font(.line).foregroundStyle(Theme.rustText) }
                DetailExtras(file: file)
            }
            .padding(Gap.panel)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.page)
    }

    private var openButton: some View { Button("Open") { state.openFile(file.id) }.buttonStyle(.sheafPrimary) }
    /// What the right-click card offers too, as pictures with their names on hover.
    private var tools: some View {
        HStack(spacing: 0) {
            ForEach(FileMenu.actions(state, [file.id]).filter { !["Open", "Show Collection"].contains($0.title) }) { a in
                Button(action: a.run) { SheafIcons.sized(a.icon, 18).frame(width: 32, height: 32).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(a.rust ? Theme.rustText : Theme.ink).help(a.title).accessibilityLabel(a.title)
            }
        }
        .fixedSize()
    }
    /// "Offer letter, 210 KB"
    private var facts: String { [file.kindLabel, ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file)].joined(separator: ", ") }
    /// The name, able to go to the next line after "_", "-" and "." and not in the middle of a word.
    private var foldable: String { file.name.replacingOccurrences(of: "([_.-])", with: "$1\u{200B}", options: .regularExpression) }
}

extension FileRecord {
    /// What a file is, for sorting: files without a description sort last.
    var kindForSorting: String { kindLabel.lowercased() }
    /// What the file is: Sheaf's own reading when it has one, otherwise what macOS calls it.
    var kindLabel: String {
        let key = "\(docType ?? "")|\(ext)|\(uti ?? "")"
        if let hit = KindCache.shared.get(key) { return hit }
        let value = computeKindLabel()
        KindCache.shared.set(key, value)
        return value
    }
    private func computeKindLabel() -> String {
        let generic: Set<String> = ["text", "document", "file", "other", "unknown", "image", "photo"]
        if let d = docType, !d.isEmpty, !generic.contains(d.lowercased()) { return d.prefix(1).uppercased() + d.dropFirst() }
        let system = UTType(filenameExtension: ext)?.localizedDescription ?? uti.flatMap { UTType($0)?.localizedDescription }
        if let t = system, !t.isEmpty { return t.prefix(1).uppercased() + t.dropFirst() }
        return ext.isEmpty ? "Document" : ext.uppercased() + " file"
    }
}

/// What can be done with one or more files, the same on every screen: a card of stamps, or this menu in a table.
struct FileMenu: View {
    @EnvironmentObject var state: AppState
    let ids: [Int64]
    var body: some View {
        ForEach(Self.actions(state, ids)) { a in
            if a.rust { Divider() }
            Button(action: a.run) { Label { Text(a.title) } icon: { SheafIcons.sized(a.icon, 15) } }.disabled(a.off)
        }
        .labelStyle(.titleAndIcon)
    }

    @MainActor static func actions(_ state: AppState, _ ids: [Int64], more: [StampAction] = []) -> [StampAction] {
        let files = ids.compactMap { state.allFiles[$0] }
        var out = [
            StampAction("Open", "arrow.up.forward.square") { for f in files { NSWorkspace.shared.open(URL(fileURLWithPath: f.path)) } },
            StampAction("Quick Look", "doc.text.magnifyingglass") { if let f = files.first { state.selectedFileID = f.id; state.hoveredFileID = f.id; state.togglePreview() } },
            StampAction("Show in Finder", "folder") { NSWorkspace.shared.activateFileViewerSelecting(files.map { URL(fileURLWithPath: $0.path) }) },
        ]
        // In Organise a name belongs to the plan, and is changed there.
        if state.section != .organise { out.append(StampAction("Rename", "pencil", off: files.isEmpty) { state.nameFiles(ids) }) }
        if files.count == 1, let f = files.first {
            out.append(StampAction("Show in Graph", "point.3.connected.trianglepath.dotted") { state.showInGraph(file: f.id) })
            if f.status == .indexed { out.append(StampAction("Find Similar", "text.magnifyingglass") { state.findSimilar(to: f.id) }) }
            if more.isEmpty, let g = state.cluster(of: f.id), !g.label.isEmpty {
                out.append(StampAction("Show Collection", state.stamp(g.label).icon) { state.showGroup(g.id) })
            }
        }
        out += more
        if state.section != .organise, files.contains(where: { $0.status == .indexed }), state.clusters.count > 1 {
            out.append(StampAction("Move to Collection", "arrow.right.circle") { Moving.shared.ask(ids) })
        }
        out.append(StampAction("Dispatch", "shippingbox", off: files.isEmpty) { state.dispatch(files: ids) })
        out.append(StampAction("Move to Trash", "trash", off: files.isEmpty, rust: true) { state.askToTrash(ids) })
        return out
    }
}

/// What to do next with the file you clicked, under its row. For screens with no room for the details beside the list.
struct RowActions: View {
    @EnvironmentObject var state: AppState
    let id: Int64
    var leading: CGFloat = 0
    var body: some View {
        HStack(spacing: Gap.inside) {
            Button("Open") { state.openFile(id) }
            Button("Quick Look") { state.selectedFileID = id; state.hoveredFileID = id; state.togglePreview() }
            Button("Details") { state.selectedFileID = id; state.section = .library }.help("Show it in Library, with everything Sheaf knows about it")
            Spacer(minLength: 0)
        }
        .buttonStyle(.sheafLink).font(.lineStrong)
        .padding(.leading, leading).padding(.vertical, Gap.small)
        .background(Theme.sage.opacity(0.6))
    }
}

/// The file list built for the Library, kept until the files, filter or order change.
final class NodeCache { var key = ""; var value: [LibraryNode] = [] }

/// File kinds ("PDF document") looked up once per kind, not once per row.
final class KindCache: @unchecked Sendable {
    static let shared = KindCache()
    private let lock = NSLock()
    private var map: [String: String] = [:]
    func get(_ k: String) -> String? { lock.lock(); defer { lock.unlock() }; return map[k] }
    func set(_ k: String, _ v: String) { lock.lock(); map[k] = v; lock.unlock() }
}
