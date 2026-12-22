import SwiftUI
import SheafCore

/// The file tree is a view of the library, independent of the move plan.
struct LifeBrowser: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [LifeEntry] = []
    @State private var path: [String] = []
    @State private var query = ""
    @State private var loading = true
    @State private var failed = false
    @State private var editing = false
    @State private var title = ""
    @State private var labels: [String: String] = [:]
    private let key = "lifeBrowserLabels.v1"

    private func label(_ parts: [String]) -> String {
        labels[parts.joined(separator: "\u{1F}")] ?? parts.last ?? "All areas"
    }

    private func rename(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = path.joined(separator: "\u{1F}")
        labels[id] = clean.isEmpty ? nil : String(clean.prefix(64))
        if let data = try? JSONEncoder().encode(labels) {
            state.store.setSetting(key, String(decoding: data, as: UTF8.self))
        }
    }

    private func load() async {
        // While files are read the library changes every second. What is shown stays, and is refreshed once reading is done.
        if state.busy && !entries.isEmpty { return }
        loading = entries.isEmpty
        failed = false
        let db = state.store, files = state.files, groups = state.clusters
        if let raw = db.setting(key), let saved = try? JSONDecoder().decode([String: String].self, from: Data(raw.utf8)) { labels = saved }
        let task = Task.detached(priority: .userInitiated) { try db.lifeEntries(files: files, collections: groups) }
        do {
            let result = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
            guard !Task.isCancelled else { return }
            entries = result
            while !path.isEmpty && !entries.contains(where: { $0.path.starts(with: path) }) { path.removeLast() }
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
        }
        loading = false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Life areas").font(.title2.bold()).foregroundStyle(Theme.ink)
                Spacer()
                TextField("Find files or topics", text: $query).textFieldStyle(.roundedBorder).frame(width: 230)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(state.busy ? "Files are being read. This view updates when reading finishes" : "Browse by subject without changing your collections or moving files").foregroundStyle(.secondary)
            HStack {
                Button { if !path.isEmpty { path.removeLast() } } label: { Image(systemName: "chevron.left") }
                    .disabled(path.isEmpty).help("Go back")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        Button("All areas") { path = [] }
                        ForEach(path.indices, id: \.self) { i in
                            Text("›").foregroundStyle(.secondary)
                            let prefix = Array(path.prefix(i + 1))
                            Button(label(prefix)) { path = prefix }
                        }
                    }.buttonStyle(.plain).foregroundStyle(Theme.accent)
                }
                if !path.isEmpty {
                    Button("Rename") { title = label(path); editing = true }
                        .help("Change the name in this view for current and future files")
                }
            }
            Divider()
            if loading {
                ProgressView("Looking through your files").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if failed {
                ContentUnavailableView("Couldn’t read the library", systemImage: "book.closed")
            } else {
                contents
            }
        }
        .padding(24).frame(width: 760, height: 530).background(Theme.page)
        .task(id: state.busy ? "reading" : "\(state.filesRevision)-\(state.clustersRevision)") { await load() }
        .alert("Name in Life areas", isPresented: $editing) {
            TextField("Name", text: $title)
            Button("Cancel", role: .cancel) {}
            Button("Use original") { rename("") }
            Button("Save") { rename(title) }
        } message: { Text("This also applies to new files on this path") }
    }

    @ViewBuilder private var contents: some View {
        let matches = entries.filter { entry in
            guard entry.path.starts(with: path) else { return false }
            if query.isEmpty || entry.name.localizedCaseInsensitiveContains(query) { return true }
            return entry.path.indices.contains { label(Array(entry.path.prefix($0 + 1))).localizedCaseInsensitiveContains(query) }
        }
        let folders = Dictionary(grouping: matches.filter { $0.path.count > path.count }) { $0.path[path.count] }
        let keys = folders.keys.sorted { label(path + [$0]).localizedStandardCompare(label(path + [$1])) == .orderedAscending }
        let files = matches.filter { $0.path.count == path.count || !query.isEmpty }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if matches.isEmpty {
            ContentUnavailableView(query.isEmpty ? "No files here yet" : "No matches", systemImage: "books.vertical")
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    if query.isEmpty {
                        ForEach(keys, id: \.self) { key in
                            Button {
                                path.append(key)
                            } label: {
                                HStack {
                                    Image(systemName: "book.closed").foregroundStyle(Theme.accent)
                                    Text(label(path + [key])).font(.headline).foregroundStyle(Theme.ink)
                                    Spacer()
                                    Text("\(folders[key]?.count ?? 0)").foregroundStyle(.secondary)
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                }.padding(.vertical, 11).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Divider()
                        }
                    }
                    ForEach(files) { file in
                        Button {
                            state.selectedFileID = file.id
                            state.showInspector = true
                            dismiss()
                        } label: {
                            HStack {
                                Image(systemName: "doc").foregroundStyle(Theme.accent)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(file.name).lineLimit(1).truncationMode(.middle)
                                    if !query.isEmpty {
                                        Text(file.path.indices.map { label(Array(file.path.prefix($0 + 1))) }.joined(separator: " › ")).font(.caption).foregroundStyle(.secondary)
                                    } else if let group = file.collection {
                                        Text(group).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Text("Details").foregroundStyle(Theme.accent)
                            }.padding(.vertical, 9).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Divider()
                    }
                }.padding(.trailing, 10)
            }.id(path)
        }
    }
}
