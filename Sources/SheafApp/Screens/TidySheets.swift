import SwiftUI
import SheafCore

/// What could be put in order inside one collection: files saved twice, and files whose names say nothing.
struct Tidy: Equatable {
    var copies: [CopySet] = []
    var unnamed: [Int64] = []
}

/// Files to give better names, and the collection they are in.
struct NamingStart: Identifiable {
    let id = UUID()
    var files: [Int64]
    var label = ""
}

extension AppState {
    /// Looks for copies and empty names in a collection, in the background.
    func loadTidy(_ id: Int64) async {
        guard let c = clusters.first(where: { $0.id == id }) else { return }
        let files = c.memberIDs.compactMap { allFiles[$0] }.filter { !$0.missing }, store = self.store
        let found = await Task.detached(priority: .utility) { Tidy(copies: store.copies(among: files), unnamed: ClearerNames.waiting(files).map(\.id)) }.value
        guard !Task.isCancelled, tidy[id] != found else { return }
        withAnimation(Motion.standard) { tidy[id] = found }
    }
    func nameFiles(_ ids: [Int64], in c: Cluster? = nil) {
        let known = ids.filter { allFiles[$0]?.missing == false }
        guard !known.isEmpty else { return }
        let home = c ?? (Set(known.compactMap { cluster(of: $0)?.id }).count == 1 ? cluster(of: known[0]) : nil)
        naming = NamingStart(files: known, label: home?.label ?? "")
    }
}

/// Two quiet lines under the heading of a book, only when there is something to do.
struct TidyLines: View {
    @EnvironmentObject var state: AppState
    let collection: Cluster

    private func copiesText(_ sets: [CopySet]) -> String {
        let spare = sets.reduce(0) { $0 + $1.spare.count }, near = sets.filter { !$0.exact }.reduce(0) { $0 + $1.files.count - $1.spare.count }
        var parts: [String] = []
        if spare > 0 { parts.append(spare == 1 ? "1 file is an extra copy" : "\(spare) files are extra copies") }
        if near > 0 { parts.append("\(near) are nearly the same") }
        return spare == 0 ? "\(near) files are nearly the same" : parts.joined(separator: ", ")
    }

    var body: some View {
        let t = state.tidy[collection.id] ?? Tidy()
        if !t.copies.isEmpty || t.unnamed.count > 1 {
            VStack(alignment: .leading, spacing: 0) {
                if !t.copies.isEmpty { line("doc.on.doc", copiesText(t.copies), "Look at Them") { state.copying = collection } }
                if t.unnamed.count > 1 {
                    let example = t.unnamed.first.flatMap { state.allFiles[$0]?.name } ?? ""
                    line("pencil", "\(t.unnamed.count) files have names like “\(example)”", "Name Them") { state.nameFiles(t.unnamed, in: collection) }
                }
            }
        }
    }

    private func line(_ icon: String, _ text: String, _ action: String, _ run: @escaping () -> Void) -> some View {
        HStack(spacing: Gap.item) {
            SheafIcons.sized(icon, 16).foregroundStyle(Theme.ink).accessibilityHidden(true)
            Text(text).font(.line).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
            Button(action, action: run).buttonStyle(.sheafLink).font(.lineStrong).fixedSize()
            Spacer(minLength: 0)
        }
        .frame(minHeight: 30)
    }
}

/// The files of a collection that are there more than once. Exact copies come ticked; what is only nearly the same is for the person to say.
struct CopiesSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    let collection: Cluster
    @State private var sets: [CopySet]?
    @State private var going: Set<Int64> = []

    init(collection: Cluster, sets: [CopySet]? = nil) {
        self.collection = collection
        _sets = State(initialValue: sets)
        _going = State(initialValue: Set((sets ?? []).flatMap(\.spare)))
    }

    var body: some View {
        let sets = sets ?? [], bytes = sets.flatMap(\.files).filter { going.contains($0.id) }.reduce(0) { $0 + $1.size }
        VStack(alignment: .leading, spacing: Gap.inside) {
            VStack(alignment: .leading, spacing: Gap.hair) {
                Text(collection.label.isEmpty ? "Copies" : "Copies in \(collection.label)").font(.system(size: 22, weight: .semibold)).tracking(-0.3).foregroundStyle(Theme.ink)
                    .lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader)
                Text("Tick what can go to the Trash. One of each always stays.").font(.line).foregroundStyle(Theme.soft)
            }
            Group {
                if self.sets == nil { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
                else if sets.isEmpty { Text("Every file is here once.").font(.line).foregroundStyle(Theme.soft).frame(maxWidth: .infinity, maxHeight: .infinity) }
                else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: Gap.panel) { ForEach(sets) { s in part(s) } }.padding(.trailing, Gap.item).padding(.bottom, Gap.small)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Rule(strong: true)
            HStack(spacing: Gap.small) {
                if !sets.isEmpty {
                    Button("Keep Them All") { state.store.keepCopies(sets); state.tidy[collection.id]?.copies = []; dismiss() }.buttonStyle(.sheafLink).font(.lineStrong)
                        .help("Sheaf does not mention these again")
                }
                Spacer(minLength: Gap.small)
                if bytes > 0 { Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)).font(.note).foregroundStyle(Theme.soft) }
                Button(sets.isEmpty ? "Close" : "Cancel") { dismiss() }.buttonStyle(.sheafSecondary).keyboardShortcut(.cancelAction)
                if !sets.isEmpty {
                    Button(going.isEmpty ? "Move to Trash" : "Move \(going.count) to Trash") {
                        let ids = sets.flatMap(\.files).map(\.id).filter(going.contains)
                        dismiss()
                        // The question opens once this sheet has gone.
                        Ask.later { state.askToTrash(ids) }
                    }
                    .buttonStyle(.sheafPrimary).disabled(going.isEmpty)
                }
            }
        }
        .padding(Gap.panel)
        .frame(width: 660, height: 560)
        .background(Theme.page)
        .task {
            guard self.sets == nil else { return }
            await state.loadTidy(collection.id)
            let found = state.tidy[collection.id]?.copies ?? []
            self.sets = found; going = Set(found.flatMap(\.spare))
        }
    }

    private func part(_ s: CopySet) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Gap.small) {
                Text(s.exact ? "The same file, \(s.files.count) times" : "Nearly the same").font(.lineStrong).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                if !s.exact {
                    Text("Which one?").font(.noteStrong).foregroundStyle(Theme.markText).padding(.horizontal, 6).padding(.vertical, 1).background(Theme.mark).environment(\.colorScheme, .light)
                }
                Spacer(minLength: 0)
            }
            .padding(.bottom, 6)
            Rule()
            ForEach(s.files) { f in row(f, s); Rule() }
        }
    }

    private func row(_ f: FileRecord, _ s: CopySet) -> some View {
        let off = going.contains(f.id), others = s.files.map(\.id).filter { $0 != f.id }
        let last = !off && others.allSatisfy(going.contains)          // the only one that stays
        return HStack(spacing: Gap.item) {
            Button { if off { going.remove(f.id) } else if !last { going.insert(f.id) } } label: {
                SheafIcons.sized(off ? "checkmark.circle.fill" : "circle", 19).foregroundStyle(off ? Theme.link : Theme.soft).opacity(last ? 0.35 : 1)
                    .frame(width: 24, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain).focusEffectDisabled().accessibilityLabel(off ? "Keep \(f.name)" : "Trash \(f.name)")
            .help(last ? "One of them stays" : off ? "Goes to the Trash" : "Stays")
            FileThumbnail(path: f.path, size: CGSize(width: 56, height: 42), whole: true).overlay(Rectangle().strokeBorder(Theme.hairline))
            VStack(alignment: .leading, spacing: 1) {
                Text(f.name).font(.line).foregroundStyle(off ? Theme.soft : Theme.ink).strikethrough(off).lineLimit(1).truncationMode(.middle)
                Text(about(f)).font(.note).foregroundStyle(Theme.soft).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: Gap.small)
            if last { Text("Stays").font(.noteStrong).foregroundStyle(Theme.link) }
            else { Button("Keep Only This") { going.remove(f.id); going.formUnion(others) }.buttonStyle(.sheafLink).font(.note).fixedSize() }
            Button("Open") { state.openFile(f.id) }.buttonStyle(.sheafLink).font(.note)
        }
        .padding(.vertical, 7)
    }

    private func about(_ f: FileRecord) -> String {
        let folder = FolderTrail.tidy((f.path as NSString).deletingLastPathComponent).components(separatedBy: " › ").suffix(2).joined(separator: " › ")
        return [folder, Date(timeIntervalSince1970: f.mtime).formatted(.dateTime.day().month().year()), ByteCountFormatter.string(fromByteCount: f.size, countStyle: .file)].joined(separator: " · ")
    }
}

/// Better names for a few files, each one there to be changed. They are renamed where they are, and History knows the old names.
struct NamingSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    let start: NamingStart
    @State private var ideas: [NameIdea] = []
    @State private var on: Set<Int64> = []
    @State private var done = 0
    @State private var working = true

    init(start: NamingStart, ideas: [NameIdea] = []) {
        self.start = start
        _ideas = State(initialValue: ideas); _on = State(initialValue: Set(ideas.filter(\.told).map(\.id))); _working = State(initialValue: ideas.isEmpty)
    }

    private var chosen: [NameIdea] { ideas.filter { on.contains($0.id) && !$0.name.trimmingCharacters(in: .whitespaces).isEmpty } }

    var body: some View {
        let n = chosen.count
        VStack(alignment: .leading, spacing: Gap.inside) {
            VStack(alignment: .leading, spacing: Gap.hair) {
                Text(start.files.count == 1 ? "Rename" : "Name \(start.files.count) files").font(.system(size: 22, weight: .semibold)).tracking(-0.3).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Text("Click a name to change it. Files stay in their folders, and History puts the old names back.").font(.line).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
            }
            Group {
                if working {
                    VStack(spacing: Gap.item) {
                        ProgressView().controlSize(.small)
                        Text(start.files.count == 1 ? "Reading it" : "Reading \(min(done + 1, start.files.count)) of \(start.files.count)").font(.line).foregroundStyle(Theme.soft).monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView { LazyVStack(spacing: 0) { ForEach($ideas) { $i in row($i); Rule() } }.padding(.trailing, Gap.item) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Rule(strong: true)
            HStack(spacing: Gap.small) {
                if ideas.count > 1 {
                    Button(on.count == ideas.count ? "Deselect All" : "Select All") { on = on.count == ideas.count ? [] : Set(ideas.map(\.id)) }.buttonStyle(.sheafLink).font(.lineStrong)
                }
                Spacer(minLength: Gap.small)
                Button("Cancel") { dismiss() }.buttonStyle(.sheafSecondary).keyboardShortcut(.cancelAction)
                Button(n < 2 ? "Rename" : "Rename \(n) Files") { state.renameFiles(chosen.map { ($0.id, $0.name) }); dismiss() }.buttonStyle(.sheafPrimary).disabled(n == 0 || working)
            }
        }
        .padding(Gap.panel)
        .frame(width: 660, height: start.files.count == 1 ? 260 : 560)
        .background(Theme.page)
        .task {
            guard working else { return }
            let files = start.files.compactMap { state.allFiles[$0] }, names = ClearerNames(store: state.store)
            let found = await names.ideas(for: files, label: start.label, ai: state.writerReady ? state.ai : nil,
                                          progress: { d, _ in Task { @MainActor in done = d } }, isCancelled: { Task.isCancelled })
            guard !Task.isCancelled else { return }
            // A file somebody named, and Sheaf has nothing better for: its own name is where to start from.
            ideas = found.map { i in
                var i = i
                if !i.told, !ClearerNames.saysNothing(i.oldName) { i.name = (i.oldName as NSString).deletingPathExtension }
                return i
            }
            on = Set(ideas.filter(\.told).map(\.id)); working = false
        }
    }

    private func row(_ i: Binding<NameIdea>) -> some View {
        let id = i.wrappedValue.id, ticked = on.contains(id), path = state.allFiles[id]?.path ?? ""
        return HStack(spacing: Gap.item) {
            Button { if ticked { on.remove(id) } else { on.insert(id) } } label: {
                SheafIcons.sized(ticked ? "checkmark.circle.fill" : "circle", 19).foregroundStyle(ticked ? Theme.link : Theme.soft).frame(width: 24, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain).focusEffectDisabled().accessibilityLabel(ticked ? "Leave this name" : "Use this name")
            Button { state.openFile(id) } label: { FileThumbnail(path: path, size: CGSize(width: 72, height: 50), whole: true).overlay(Rectangle().strokeBorder(Theme.hairline)) }
                .buttonStyle(.plain).focusEffectDisabled().help("Open it")
            VStack(alignment: .leading, spacing: 2) {
                TextField("Name", text: Binding(get: { i.wrappedValue.name }, set: { if $0 != i.wrappedValue.name { i.wrappedValue.name = $0; on.insert(id) } }))
                    .textFieldStyle(.plain).font(.lineStrong).foregroundStyle(Theme.ink).opacity(ticked ? 1 : 0.6)
                Text(i.wrappedValue.oldName).font(.note).foregroundStyle(Theme.soft).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
    }
}
