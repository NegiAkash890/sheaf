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
    @State private var filter = ""
    /// Click a column title to sort by it; click again to reverse.
    @State private var sortOrder = [KeyPathComparator(\LibraryNode.name, comparator: .localizedStandard)]
    /// "folders" (outline), "list" (one flat list) or "grid" (big icons, folders open like Finder).
    @AppStorage("libraryLayout") private var layout = "folders"
    var asFolders: Bool { true }
    /// A folder opened by double-clicking it, as in Finder. Nil shows the top level.
    @State private var openFolder: String?
    @State private var cache = NodeCache()

    var group: Cluster? { state.libraryGroup.flatMap { g in state.clusters.first { $0.id == g } } }
    var shownFiles: [FileRecord] {
        var list = state.files.filter { !$0.missing }
        if let g = group { let ids = Set(g.memberIDs); list = list.filter { ids.contains($0.id) } }
        if !filter.isEmpty {
            let old = state.store.pastNames(containing: filter)      // a renamed file still answers to its old name
            list = list.filter { $0.name.localizedCaseInsensitiveContains(filter) || old[$0.id] != nil }
        }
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
        HSplitView {
            Group {
                if state.roots.isEmpty {
                    ContentUnavailableView {
                        Label("No folders yet", systemImage: "folder.badge.plus")
                    } description: {
                        Text("Add a folder to start.")
                    } actions: {
                        Button("Add Folder") { state.addFolder() }.buttonStyle(.sheafPrimary)
                    }
                } else {
                  VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        if let g = group {
                            GroupPill(label: g.label, color: state.groupColor(g.id)).font(.headline)
                            Text("\(shownFiles.count) files").font(.callout).foregroundStyle(.secondary)
                            Button("Open in Collections") { state.showGroup(g.id) }.buttonStyle(.sheafLink)
                            Button("Show All Files") { state.libraryGroup = nil }.buttonStyle(.sheafLink)
                        } else if !trail.isEmpty {
                            Button { openFolder = nil } label: { SIcon("chevron.left") }
                                .buttonStyle(.borderless).help("Back to the top level")
                            ForEach(Array(trail.enumerated()), id: \.offset) { i, step in
                                if i > 0 { SIcon("chevron.right").font(.caption2).foregroundStyle(.tertiary) }
                                if i == trail.count - 1 {
                                    Text(step.name).font(.callout.weight(.medium))
                                } else {
                                    Button(step.name) { openFolder = step.path }.buttonStyle(.sheafLink)
                                }
                            }
                        } else {
                            Text(filter.isEmpty ? "\(shownFiles.count) files" : "\(shownFiles.count) matching").font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        TextField("Filter by name", text: $filter).textFieldStyle(.roundedBorder).frame(width: 180)
                        Picker("", selection: $layout) {
                            SheafIcons.sized("list.bullet", 15).tag("folders")
                            SheafIcons.sized("square.grid.2x2", 15).tag("grid")
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                        .help("A list or big icons")
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    Divider()
                    if layout == "grid" {
                        libraryGrid(rows)
                    } else {
                    Table(rows, children: \.children, selection: $state.selectedFileID, sortOrder: $sortOrder) {
                        TableColumn("Name", value: \.name, comparator: .localizedStandard) { n in
                            HStack(spacing: 7) {
                                if n.isFolder {
                                    SIcon("folder.fill").foregroundStyle(Theme.accent.opacity(0.7)).frame(width: 18)
                                } else {
                                    FileIcon(path: n.path)
                                }
                                Text(n.name).lineLimit(1).truncationMode(.middle)
                                if n.isFolder {
                                    Text("\(n.fileCount)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                                } else if !showsFolders, let f = n.file, let rel = relativeFolder(f) {
                                    Text(rel).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                                }
                                Spacer(minLength: 0)
                                if let f = n.file { StatusBadge(file: f) }
                            }
                            .contentShape(Rectangle())
                            .modifier(HoverPreview(id: n.file?.id))
                        }.width(min: 130, ideal: 220)
                        TableColumn("Collection") { n in
                            if let f = n.file, let i = state.clusters.firstIndex(where: { $0.memberIDs.contains(f.id) }) {
                                GroupPill(label: state.clusters[i].label, color: state.groupColor(state.clusters[i].id))
                            } else if n.file != nil { Text("—").foregroundStyle(.secondary) }
                        }.width(min: 70, ideal: 130)
                        TableColumn("Kind", value: \.kindForSorting) { n in
                            if let f = n.file {
                                Text(f.kindLabel).lineLimit(1)
                            } else {
                                Text("Folder").foregroundStyle(.secondary)
                            }
                        }.width(min: 64, ideal: 100)
                        TableColumn("Size", value: \.size) { n in
                            Text(ByteCountFormatter.string(fromByteCount: n.size, countStyle: .file)).monospacedDigit()
                                .foregroundStyle(n.isFolder ? .secondary : .primary)
                        }.width(min: 56, ideal: 70, max: 90)
                        TableColumn("Modified", value: \.mtime) { n in
                            Text(Date(timeIntervalSince1970: n.mtime), format: .dateTime.day().month().year())
                                .foregroundStyle(n.isFolder ? .secondary : .primary)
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
                    }
                  }
                }
            }
            .frame(minWidth: 400)
            if state.showInspector, let f = state.selectedFile {
                FileDetailView(file: f).frame(minWidth: 280, idealWidth: 340, maxWidth: 680)   // drag the divider to widen
            }
        }
        .navigationTitle("All files")
        .onChange(of: state.selectedRoot) { openFolder = nil }
        .onChange(of: LibraryNode.fileOrder(rows), initial: true) { _, ids in state.libraryOrder = ids }
    }

    /// Big icons: folders open on click, files select on click and open on double-click.
    func libraryGrid(_ rows: [LibraryNode]) -> some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 118, maximum: 160), spacing: 12)], spacing: 12) {
                ForEach(rows) { n in tile(n) }
            }.padding(14)
        }
        .onDeleteCommand { if let id = state.selectedFileID, id >= 0 { state.askToTrash([id]) } }
    }

    func tile(_ n: LibraryNode) -> some View {
        let selected = !n.isFolder && state.selectedFileID == n.id
        return VStack(spacing: 6) {
            if n.isFolder {
                Image(systemName: "folder.fill").resizable().scaledToFit().frame(width: 66, height: 60)
                    .foregroundStyle(Theme.accent.opacity(0.75)).frame(height: 76)
            } else {
                FileIcon(path: n.path, size: 68).frame(height: 76)
            }
            Text(n.name).font(.callout).lineLimit(2).multilineTextAlignment(.center).truncationMode(.middle)
            Text(n.isFolder ? "\(n.fileCount) file\(n.fileCount == 1 ? "" : "s")" : ByteCountFormatter.string(fromByteCount: n.size, countStyle: .file))
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity).padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(selected ? 0.12 : 0.05)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(selected ? Theme.accent : .clear, lineWidth: 2))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture(count: 2) {
            if n.isFolder { openFolder = n.path } else { NSWorkspace.shared.open(URL(fileURLWithPath: n.path)) }
        }
        .onTapGesture {
            if n.isFolder { openFolder = n.path; state.selectedFileID = nil } else { state.selectedFileID = n.id }
        }
        .contextMenu {
            if n.isFolder {
                Button("Open") { openFolder = n.path }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: n.path)]) }
            } else { FileMenu(ids: [n.id]) }
        }
        .modifier(HoverPreview(id: n.file?.id))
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
            SIcon("clock").font(.caption).foregroundStyle(.tertiary).help("Not read yet. Click Check for Changes.")
        case .failed:
            SIcon("exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange).help("Could not be read. " + (file.error ?? ""))
        }
    }
}

struct FileDetailView: View {
    @EnvironmentObject var state: AppState
    let file: FileRecord
    @State private var pastNames: [String] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    FileIcon(path: file.path, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.name).font(.title3).bold().textSelection(.enabled)
                        if !pastNames.isEmpty {
                            Text("Was " + pastNames.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                                .textSelection(.enabled).help("Searching for an old name still finds this file")
                        }
                    }
                    Spacer(minLength: 4)
                    Button { state.toggleInspector() } label: { SIcon("xmark") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .help("Hide details (⌥⌘I, or View ▸ Show Details to bring them back)")
                }
                Text(file.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                HStack(spacing: 8) {
                    Button("Open") { NSWorkspace.shared.open(URL(fileURLWithPath: file.path)) }
                        .buttonStyle(.sheafPrimary).controlSize(.small)
                    ControlGroup {
                        Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)]) } label: {
                            Label("Show in Finder", systemImage: "folder")
                        }
                        .help("Show in Finder")
                        Button { state.showInGraph(file: file.id) } label: {
                            Label("Show in Graph", systemImage: "point.3.connected.trianglepath.dotted")
                        }
                        .help("See what relates to this file, and why")
                        if file.status == .indexed {
                            Button { state.findSimilar(to: file.id) } label: { Label("Find Similar", systemImage: "square.stack.3d.up") }
                                .help("Find files with similar content")
                        }
                        Button { state.askToTrash([file.id]) } label: { Label("Move to Trash", systemImage: "trash") }
                            .help("Move to the Trash. You can put it back.")
                    }
                    .labelStyle(.iconOnly)
                    .fixedSize()
                }
                Divider()
                LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                LabeledContent("Kind", value: file.uti.flatMap { UTType($0)?.localizedDescription } ?? (file.ext.isEmpty ? "Unknown" : file.ext.uppercased() + " file"))
                if let e = file.error { Text(e).font(.callout).foregroundStyle(.orange) }
                DetailExtras(file: file)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(.background)
        .task(id: "\(file.id)|\(file.path)") { pastNames = state.store.pastNames(fileID: file.id) }
    }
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

/// The right-click menu for one or more files, the same on every screen.
struct FileMenu: View {
    @EnvironmentObject var state: AppState
    let ids: [Int64]
    var files: [FileRecord] { ids.compactMap { state.allFiles[$0] } }
    var body: some View {
        Button(files.count > 1 ? "Open \(files.count) Files" : "Open") {
            for f in files { NSWorkspace.shared.open(URL(fileURLWithPath: f.path)) }
        }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(files.map { URL(fileURLWithPath: $0.path) }) }
        Button("Quick Look") { if let f = files.first { state.selectedFileID = f.id; state.hoveredFileID = f.id; state.togglePreview() } }
        if files.count == 1, let f = files.first {
            Divider()
            Button("Show in Graph") { state.showInGraph(file: f.id) }
            if f.status == .indexed { Button("Find Similar") { state.findSimilar(to: f.id) } }
            if let g = state.cluster(of: f.id) { Button("Show Collection “\(g.label)”") { state.showGroup(g.id) } }
        }
        Divider()
        Button(files.count > 1 ? "Move \(files.count) Files to Trash" : "Move to Trash") { state.askToTrash(ids) }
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
