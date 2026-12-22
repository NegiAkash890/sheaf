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
        VStack(alignment: .leading, spacing: Gap.panel) {
            PageHeader("People", detail: "Everyone and everywhere named inside your files")
            HStack(alignment: .top, spacing: Gap.section) {
                nameList.frame(width: mode == .grid ? 320 : 280)
                detail.frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .pageMargins()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .navigationTitle("People")
        .toolbar { ToolbarItem(placement: .automatic) { ViewModePicker(mode: $mode) } }
        .task(id: "\(state.files.count)-\(state.graphRevision)") {
            names = await state.confidentNames()
            loaded = true
            if chosen == nil || names.names[chosen ?? -1] == nil { chosen = entries.first?.id }
        }
        // Picking a tab opens its first name, unless a name of that kind was the reason for the switch.
        .onChange(of: kind) { _, k in if chosen.flatMap({ names.types[$0] }) != k { chosen = entries.first?.id } }
        .onAppear {
            if !loaded, let c = state.cachedConfidentNames() { names = c; loaded = true }
            if let asked = state.peopleChosen { chosen = asked; state.peopleChosen = nil }
            if chosen == nil { chosen = entries.first?.id }
        }
    }

    /// The three kinds, a filter, and the names themselves.
    var nameList: some View {
        VStack(alignment: .leading, spacing: Gap.inside) {
            Picker("", selection: Binding(get: { kind }, set: { kind = $0 })) {
                ForEach(Self.kinds, id: \.id) { Label($0.label, systemImage: $0.icon).tag($0.id) }
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.large)
            TextField("Filter names", text: $filter).textFieldStyle(.roundedBorder).controlSize(.large)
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
                        }
                    }
                } else {
                List(entries, id: \.id, selection: $chosen) { e in
                    HStack { Text(e.name).font(.line).lineLimit(1); Spacer(); Text("\(e.count)").font(.note).foregroundStyle(.secondary).monospacedDigit() }
                        .frame(height: 28)
                        .tag(e.id)
                }
                .listStyle(.sidebar).scrollContentBackground(.hidden)
                .padding(.horizontal, -Gap.small)      // the list insets its rows; this puts them back on the margin
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder var detail: some View {
        if let id = chosen, let name = names.names[id], let ids = names.files[id] {
            let files = ids.compactMap { state.allFiles[$0] }.sorted { max($0.ctime, $0.mtime) > max($1.ctime, $1.mtime) }
            let together = alongside(id, files: Set(ids))
            let groups = collections(of: Set(ids))
            VStack(alignment: .leading, spacing: Gap.inside) {
                VStack(alignment: .leading, spacing: Gap.hair) {
                    Text(name).font(.blockTitle).foregroundStyle(Theme.ink).textSelection(.enabled).accessibilityAddTraits(.isHeader)
                    Text(files.count == 1 ? "1 file mentions this \(kindWord(id))" : "\(files.count) files mention this \(kindWord(id))")
                        .font(.line).foregroundStyle(.secondary)
                }
                if !groups.isEmpty {
                    FlowLayout(spacing: Gap.small) {
                        ForEach(groups.prefix(6), id: \.id) { g in
                            NameChip(text: g.label.isEmpty ? "Naming" : g.label, count: g.count, dot: state.groupColor(g.id)) { state.showGroup(g.id) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !together.isEmpty {
                    HStack(spacing: Gap.small) {
                        Text("Often with").font(.line).foregroundStyle(.secondary)
                        ForEach(together.prefix(3), id: \.id) { t in
                            Button(t.name) { chosen = t.id; kind = names.types[t.id] ?? kind }.buttonStyle(.sheafLink).font(.lineStrong).lineLimit(1)
                        }
                    }
                }
                if mode == .grid {
                    ScrollView {
                        LazyVGrid(columns: gridColumns, spacing: 12) {
                            ForEach(files) { f in
                                FileCard(file: f, detail: [f.docType, f.source.map { "from \($0)" }].compactMap { $0 }.joined(separator: " · "))
                            }
                        }
                    }
                } else {
                    FilePanel(files: files)
                }
            }
        } else if !loaded {
            Color.clear
        } else {
            ContentUnavailableView("Pick a name", systemImage: "person.crop.rectangle.stack",
                                   description: Text("See every file that mentions them, across all your folders."))
        }
    }

    func kindWord(_ id: Int64) -> String {
        ["person": "person", "organisation": "organisation", "place": "place"][names.types[id] ?? ""] ?? "name"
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
