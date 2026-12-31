import SwiftUI
import AppKit
import SheafCore

/// What a dispatch opens with: words, or files that are already picked.
struct DispatchStart: Identifiable {
    let id = UUID()
    var text = ""
    var files: [Int64] = []
}

extension AppState {
    /// Copies of the papers for something, in one folder to send.
    func dispatch(_ text: String = "", files: [Int64] = []) { dispatching = DispatchStart(text: text, files: files) }

    /// Makes the folder. It is not read by Sheaf, or every copy would turn up in the collections as well.
    func makeDispatch(_ items: [DispatchFolder.Item], name: String, in parent: URL) async throws -> URL {
        let store = self.store
        let made = try await Task.detached(priority: .userInitiated) {
            try DispatchFolder.make(items, name: name, in: parent) { store.leftOutFolders.append($0) }
        }.value
        let path = made.standardizedFileURL.path
        offerUndo("Made “\(made.lastPathComponent)” with \(items.count) \(items.count == 1 ? "copy" : "copies")", action: "Move to Trash") { [weak self] in
            do {
                if FileManager.default.fileExists(atPath: path) { try FileManager.default.trashItem(at: made, resultingItemURL: nil) }
                store.leftOutFolders.removeAll { $0 == path }
            } catch { self?.alert = "“\(made.lastPathComponent)” could not be moved to the Trash. \(error.localizedDescription)" }
        }
        return made
    }
}

/// Say what it is for, look over what was found, and get a folder with copies.
struct DispatchSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    let start: DispatchStart

    @State private var text = ""
    @State private var request = DispatchRequest()
    @State private var finds: [DispatchFind] = []
    @State private var picked: [String: Set<Int64>] = [:]
    /// Files chosen by hand, under the paper they are for. "" holds the ones for none in particular.
    @State private var own: [String: [URL]] = [:]
    @State private var wide: Set<String> = []
    @State private var name = ""
    /// The name was typed here, so a new search leaves it.
    @State private var named = false
    @State private var looking = false
    @State private var making = false
    @State private var problem = ""
    @State private var made: URL?
    @State private var finder: DispatchFinder?
    @State private var dates: [Int64: RadarItem] = [:]
    @AppStorage("dispatchPlace") private var place = ""
    @AppStorage("dispatchNames") private var renames = true
    @FocusState private var typing: Bool

    private var parent: URL {
        if !place.isEmpty, FileManager.default.fileExists(atPath: place) { return URL(fileURLWithPath: place, isDirectory: true) }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    }
    /// Files that came with the sheet are in no need of their own.
    private var given: [FileRecord] { start.files.compactMap { state.allFiles[$0] }.filter { !$0.missing } }

    /// Everything that goes in, each file once.
    private var items: [DispatchFolder.Item] {
        var out: [DispatchFolder.Item] = [], seen = Set<String>()
        func add(_ path: String, _ name: String?) { if seen.insert(path).inserted { out.append(.init(path: path, name: renames ? name : nil)) } }
        for f in given where picked["", default: []].contains(f.id) { add(f.path, nil) }
        for d in finds {
            let title = d.need.namesCopies ? d.need.title : nil
            for f in d.files where picked[d.id, default: []].contains(f.id) { add(f.path, title) }
            for u in own[d.id] ?? [] { add(u.path, title) }
        }
        for u in own[""] ?? [] { add(u.path, nil) }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let made { DispatchDone(url: made, missing: finds.filter { d in picked[d.id, default: []].isEmpty && (own[d.id] ?? []).isEmpty }.map(\.need.title)) { dismiss() } } else { asking }
        }
        .padding(Gap.panel)
        .frame(width: 720, height: 600, alignment: .topLeading)
        .background(Theme.page).tint(Theme.accent)
        .onAppear {
            text = start.text
            picked[""] = Set(start.files)
            if !start.files.isEmpty, name.isEmpty { name = "Dispatch" }
            typing = true
        }
        .task {
            let items = await state.radar()
            // The date nearest to now is the one that matters: a passport's expiry, not its issue.
            for i in items where i.label == "Expires" || i.label == "Ends" { if dates[i.fileID].map({ i.date > $0.date }) ?? true { dates[i.fileID] = i } }
        }
        .task(id: text) { await look() }
    }

    private func look() async {
        // While someone types, wait for the word to be finished.
        if text != start.text || finder != nil { try? await Task.sleep(for: .milliseconds(350)) }
        guard !Task.isCancelled else { return }
        let books = state.clusters.filter { !$0.label.isEmpty }.map { (id: $0.id, label: $0.label) }
        let r = DispatchRequest.read(text, collections: books)
        guard r != request else { return }
        looking = true
        let f = finder ?? DispatchFinder(store: state.store, ai: state.ai)
        finder = f
        let found = await Task.detached(priority: .userInitiated) { await f.find(r) }.value
        guard !Task.isCancelled else { return }
        // A paper that was there before keeps the ticks it was given.
        let before = Set(finds.map(\.id))
        for d in found where !before.contains(d.id) || picked[d.id] == nil { picked[d.id] = d.picked }
        for old in before.subtracting(found.map(\.id)) { picked[old] = nil }
        request = r; finds = found; looking = false; problem = ""
        if !named, !r.name.isEmpty { name = r.name }
    }

    // MARK: Asking

    private var asking: some View {
        VStack(alignment: .leading, spacing: Gap.inside) {
            VStack(alignment: .leading, spacing: Gap.hair) {
                Text("Dispatch").font(.system(size: 22, weight: .semibold)).tracking(-0.3).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Text("Say what it is for. Copies of the right papers go in one folder. Your files stay where they are.").font(.line).foregroundStyle(Theme.soft)
            }
            SheafField(prompt: "Visa application, or passport, Form 16, last 3 payslips", text: $text).focused($typing)
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            footer
        }
    }

    @ViewBuilder private var content: some View {
        if finds.isEmpty, given.isEmpty, (own[""] ?? []).isEmpty {
            if looking { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
            else {
                VStack(alignment: .leading, spacing: Gap.item) {
                    Text("Try one of these").font(.lineStrong).foregroundStyle(Theme.ink)
                    FlowLayout(spacing: Gap.small) {
                        ForEach(DispatchRequest.occasions, id: \.self) { o in Button(o) { text = o }.buttonStyle(.sheafSecondary) }
                    }
                    Text("Or write your own list, with commas. The name of a collection works too.").font(.line).foregroundStyle(Theme.soft)
                }
                .padding(.top, Gap.small)
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Gap.inside) {
                    if request.isUsual { Text("The usual papers for this. Check what yours asks for.").font(.line).foregroundStyle(Theme.soft) }
                    if !given.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            title("Picked by you", count: picked["", default: []].count)
                            ForEach(given) { f in row(f, "") }
                        }
                    }
                    ForEach(finds) { d in section(d) }
                    if let more = own[""], !more.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            title("Added by you", count: more.count)
                            ForEach(more, id: \.self) { ownRow($0, "") }
                        }
                    }
                }
                .padding(.trailing, Gap.item).padding(.bottom, Gap.small)
            }
        }
    }

    private func title(_ t: String, count: Int, need: String? = nil, unsure: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: Gap.small) {
                Text(t).font(.lineStrong).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                if count > 0 { Text("\(count)").font(.line).monospacedDigit().foregroundStyle(Theme.soft) }
                if unsure { Text("Is it one of these?").font(.noteStrong).foregroundStyle(Theme.markText).padding(.horizontal, 6).padding(.vertical, 1).background(Theme.mark).environment(\.colorScheme, .light) }
                Spacer(minLength: 0)
                if let need { Button("Choose a File") { choose(for: need) }.buttonStyle(.sheafLink).font(.note) }
            }
            Rule()
        }
    }

    @ViewBuilder private func section(_ d: DispatchFind) -> some View {
        let mine = own[d.id] ?? [], on = picked[d.id, default: []]
        if d.files.isEmpty && mine.isEmpty {
            // What is missing is as useful to know as what was found.
            HStack(spacing: Gap.item) {
                Text(d.need.title).font(.lineStrong)
                Text("Not found").font(.line)
                Spacer(minLength: Gap.small)
                Button("Choose a File") { choose(for: d.id) }.buttonStyle(.plain).font(.lineStrong).underline()
            }
            .foregroundStyle(Theme.markText)
            .padding(.horizontal, Gap.item).frame(minHeight: 44).background(Theme.mark)
            .environment(\.colorScheme, .light)
        } else {
            // The ticked ones, or the likeliest when none is. The rest one click away.
            let first = d.files.filter { on.contains($0.id) }, shown = wide.contains(d.id) ? d.files : (first.isEmpty ? Array(d.files.prefix(2)) : first)
            VStack(alignment: .leading, spacing: 0) {
                title(d.need.title, count: on.count + mine.count, need: d.id, unsure: on.isEmpty && mine.isEmpty && d.picked.isEmpty)
                ForEach(shown) { f in row(f, d.id) }
                ForEach(mine, id: \.self) { ownRow($0, d.id) }
                if d.files.count > shown.count {
                    Button("\(d.files.count - shown.count) more like this") { wide.insert(d.id) }.buttonStyle(.sheafLink).font(.note).padding(.top, 6)
                }
            }
        }
    }

    private func row(_ f: FileRecord, _ need: String) -> some View {
        let on = picked[need, default: []].contains(f.id)
        return HStack(spacing: Gap.item) {
            Button { if on { picked[need]?.remove(f.id) } else { picked[need, default: []].insert(f.id) } } label: {
                HStack(spacing: Gap.item) {
                    SheafIcons.sized(on ? "checkmark.circle.fill" : "circle", 19).foregroundStyle(on ? Theme.accent : Theme.soft)
                    FileIcon(path: f.path, size: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(f.name).font(.line).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                        Text(whereItIs(f)).font(.note).foregroundStyle(Theme.soft).lineLimit(1)
                    }
                    Spacer(minLength: Gap.small)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).focusEffectDisabled()
            .accessibilityLabel(f.name).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            if let d = dates[f.id], d.daysLeft() < 180 {
                Text(d.daysLeft() < 0 ? "Expired \(d.when)" : "Expires \(d.when)").font(.noteStrong).foregroundStyle(d.daysLeft() < 0 ? Theme.rustText : Theme.ink).fixedSize()
            }
            Button("Open") { state.openFile(f.id) }.buttonStyle(.sheafLink).font(.note).help("Look at it before it goes in")
        }
        .frame(height: 44)
    }

    private func ownRow(_ u: URL, _ need: String) -> some View {
        HStack(spacing: Gap.item) {
            SheafIcons.sized("checkmark.circle.fill", 19).foregroundStyle(Theme.accent)
            FileIcon(path: u.path, size: 24)
            Text(u.lastPathComponent).font(.line).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: Gap.small)
            Button("Take Out") { own[need]?.removeAll { $0 == u } }.buttonStyle(.sheafLink).font(.note)
        }
        .frame(height: 44)
    }

    private func whereItIs(_ f: FileRecord) -> String {
        let folder = FolderTrail.tidy((f.path as NSString).deletingLastPathComponent).components(separatedBy: " › ").suffix(2).joined(separator: " › ")
        return folder + ", " + Date(timeIntervalSince1970: max(f.ctime, f.mtime)).formatted(.dateTime.day().month().year())
    }

    private func choose(for need: String) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false; panel.canChooseFiles = true; panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        own[need] = (own[need] ?? []) + panel.urls.filter { !(own[need] ?? []).contains($0) }
    }

    private var footer: some View {
        let n = items.count
        return VStack(alignment: .leading, spacing: Gap.item) {
            Rule(strong: true)
            HStack(alignment: .firstTextBaseline, spacing: Gap.inside) {
                SheafField(prompt: "Name of the folder", text: Binding(get: { name }, set: { name = $0; named = true }), icon: "folder").frame(width: 250)
                Button { choosePlace() } label: { Text("In \(parent.lastPathComponent)").lineLimit(1) }.buttonStyle(.sheafLink).font(.line).help("Choose where the folder is made")
                Toggle("Name copies after what they are", isOn: $renames).toggleStyle(.checkbox).font(.line)
                    .help("Passport.pdf, Payslip 1.pdf. Your own files keep their names.")
                Spacer(minLength: 0)
            }
            HStack(spacing: Gap.small) {
                if !problem.isEmpty { Text(problem).font(.note).foregroundStyle(Theme.rustText).fixedSize(horizontal: false, vertical: true) }
                else { Button("Add Files") { choose(for: "") }.buttonStyle(.sheafLink).font(.lineStrong) }
                Spacer(minLength: Gap.small)
                Button("Cancel") { dismiss() }.buttonStyle(.sheafSecondary).keyboardShortcut(.cancelAction)
                Button(n == 0 ? "Make Folder" : "Make Folder with \(n) \(n == 1 ? "Copy" : "Copies")") { make() }
                    .buttonStyle(.sheafPrimary).disabled(n == 0 || making || looking || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func choosePlace() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.directoryURL = parent; panel.prompt = "Choose"
        if panel.runModal() == .OK, let u = panel.url { place = u.path }
    }

    private func make() {
        let list = items, to = parent
        making = true; problem = ""
        Task {
            do { made = try await state.makeDispatch(list, name: name, in: to) }
            catch { problem = (error as? AIError)?.message ?? error.localizedDescription }
            making = false
        }
    }
}

/// The folder, with what is in it and what is still to be found.
struct DispatchDone: View {
    let url: URL
    let missing: [String]
    let close: () -> Void
    private var copies: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: Gap.inside) {
            HStack(spacing: Gap.inside) {
                FolderIcon(path: url.path, size: 64)
                VStack(alignment: .leading, spacing: Gap.hair) {
                    Text(url.lastPathComponent).font(.system(size: 22, weight: .semibold)).tracking(-0.3).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader)
                    Text("\(copies.count) \(copies.count == 1 ? "copy" : "copies") in \(url.deletingLastPathComponent().lastPathComponent)").font(.line).foregroundStyle(Theme.soft)
                }
            }
            if !missing.isEmpty {
                Text("Still missing: \(missing.joined(separator: ", "))").font(.line).fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(Theme.markText).padding(Gap.item).frame(maxWidth: .infinity, alignment: .leading).background(Theme.mark)
                    .environment(\.colorScheme, .light)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(copies, id: \.self) { u in
                        HStack(spacing: Gap.item) {
                            FileIcon(path: u.path, size: 24)
                            Text(u.lastPathComponent).font(.line).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                        }
                        .frame(height: 40)
                        Rule()
                    }
                }
                .padding(.trailing, Gap.item)
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: Gap.small) {
                Spacer(minLength: 0)
                ShareLink(items: copies) { Text("Share") }.buttonStyle(.sheafSecondary)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.buttonStyle(.sheafSecondary)
                Button("Done", action: close).buttonStyle(.sheafPrimary).keyboardShortcut(.defaultAction)
            }
        }
    }
}
