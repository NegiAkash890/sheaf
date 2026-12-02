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
    @State private var filter = ""
    @State private var chosen: Int64?
    @AppStorage("viewMode.people") private var mode: ViewMode = .list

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

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                Picker("", selection: Binding(get: { kind }, set: { kind = $0 })) {
                    ForEach(Self.kinds, id: \.id) { Label($0.label, systemImage: $0.icon).tag($0.id) }
                }
                .pickerStyle(.segmented).labelsHidden().padding(10)
                TextField("Filter names", text: $filter).textFieldStyle(.roundedBorder).padding(.horizontal, 10).padding(.bottom, 8)
                Divider()
                if !loaded {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if entries.isEmpty {
                    ContentUnavailableView(names.files.isEmpty ? "No names yet" : "No matches", systemImage: "person.crop.circle.badge.questionmark",
                                           description: Text(names.files.isEmpty ? "Names appear once Sheaf has read your files." : "Try another spelling."))
                } else {
                    if mode == .grid {
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 150), spacing: 10)], spacing: 10) {
                                ForEach(entries, id: \.id) { e in nameTile(e) }
                            }.padding(10)
                        }
                    } else {
                    List(entries, id: \.id, selection: $chosen) { e in
                        HStack { Text(e.name).lineLimit(1); Spacer(); Text("\(e.count)").foregroundStyle(.secondary).monospacedDigit() }
                            .tag(e.id)
                    }
                    }
                }
            }
            .frame(minWidth: 230, idealWidth: mode == .grid ? 330 : 270, maxWidth: 420, maxHeight: .infinity, alignment: .top)
            detail.frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("People")
        .toolbar { ToolbarItem(placement: .automatic) { ViewModePicker(mode: $mode) } }
        .task(id: "\(state.files.count)-\(state.graphRevision)") {
            names = await state.confidentNames()
            loaded = true
            if chosen == nil || names.names[chosen ?? -1] == nil { chosen = entries.first?.id }
        }
        .onChange(of: kind) { _, _ in chosen = entries.first?.id }
        .onAppear {
            if !loaded, let c = state.cachedConfidentNames() { names = c; loaded = true }
            if chosen == nil { chosen = entries.first?.id }
        }
    }

    @ViewBuilder var detail: some View {
        if let id = chosen, let name = names.names[id], let ids = names.files[id] {
            let files = ids.compactMap { state.allFiles[$0] }.sorted { max($0.ctime, $0.mtime) > max($1.ctime, $1.mtime) }
            let together = alongside(id, files: Set(ids))
            let groups = collections(of: Set(ids))
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(name).font(.title.weight(.semibold)).textSelection(.enabled)
                    Text("\(files.count) file\(files.count == 1 ? "" : "s") mention this \(["person": "person", "organisation": "organisation", "place": "place"][names.types[id] ?? ""] ?? "name")")
                        .foregroundStyle(.secondary)
                    if !groups.isEmpty {
                        FlowRow(items: groups.prefix(6).map { ($0.label, "\($0.count)") }) { label in
                            if let g = groups.first(where: { $0.label == label }) { state.showGroup(g.id) }
                        }
                    }
                    if !together.isEmpty {
                        HStack(spacing: 6) {
                            Text("Often with").font(.caption).foregroundStyle(.secondary)
                            ForEach(together.prefix(6), id: \.id) { t in
                                Button(t.name) { kind = names.types[t.id] ?? kind; chosen = t.id }.buttonStyle(.sheafLink).font(.callout)
                            }
                        }
                    }
                }
                .padding(16)
                Divider()
                if mode == .grid {
                    ScrollView {
                        LazyVGrid(columns: gridColumns, spacing: 12) {
                            ForEach(files) { f in
                                FileCard(file: f, detail: [f.docType, f.source.map { "from \($0)" }].compactMap { $0 }.joined(separator: " · "))
                            }
                        }.padding(14)
                    }
                } else {
                List(files, selection: $state.selectedFileID) { f in
                    HStack(spacing: 10) {
                        FileIcon(path: f.path, size: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.name).lineLimit(1).truncationMode(.middle)
                            Text([f.docType, f.source.map { "from \($0)" }].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Text(Date(timeIntervalSince1970: max(f.ctime, f.mtime)), format: .dateTime.day().month(.abbreviated).year())
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(f.id)
                }
                }
            }
        } else if !loaded {
            Color.clear
        } else {
            ContentUnavailableView("Pick a name", systemImage: "person.crop.rectangle.stack",
                                   description: Text("See every file that mentions them, across all your folders."))
        }
    }

    /// A name as a folder-style tile: a folder with the kind's icon on it, the name, and how many files mention it.
    func nameTile(_ e: (id: Int64, name: String, count: Int)) -> some View {
        let icon = Self.kinds.first { $0.id == kind }?.icon ?? "person"
        let selected = chosen == e.id
        return Button { chosen = e.id } label: {
            VStack(spacing: 6) {
                ZStack {
                    Image(systemName: "folder.fill").resizable().scaledToFit().frame(width: 54, height: 46)
                        .foregroundStyle(Theme.accent.opacity(selected ? 0.95 : 0.65))
                    SIcon(icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).offset(y: 3)
                }
                Text(e.name).font(.callout).lineLimit(2).multilineTextAlignment(.center).truncationMode(.tail)
                Text("\(e.count) file\(e.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 10).padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(selected ? 0.12 : 0.05)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(selected ? Theme.accent : .clear, lineWidth: 2))
        }.buttonStyle(.plain)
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

    /// Collections that hold these files, with how many.
    func collections(of ids: Set<Int64>) -> [(id: Int64, label: String, count: Int)] {
        state.clusters.compactMap { c in
            let n = c.memberIDs.reduce(0) { $0 + (ids.contains($1) ? 1 : 0) }
            return n > 0 ? (c.id, c.label, n) : nil
        }.sorted { $0.count > $1.count }
    }
}

/// A wrapping row of small tappable labels with a count.
struct FlowRow: View {
    let items: [(String, String)]
    let tap: (String) -> Void
    var body: some View {
        HStack(spacing: 6) {
            ForEach(items, id: \.0) { item in
                Button { tap(item.0) } label: {
                    HStack(spacing: 4) { Text(item.0).lineLimit(1); Text(item.1).foregroundStyle(.secondary) }
                        .font(.caption).padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                }.buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }
}
