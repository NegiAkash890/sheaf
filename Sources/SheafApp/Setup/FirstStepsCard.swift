import SheafCore
import SwiftUI

/// The guide on the Overview: one small step at a time, each with what it gives you. It is ticked by doing the step.
struct FirstStepsCard: View {
    @EnvironmentObject var state: AppState

    private struct Page { let title: String; let gives: String; var action: String?; var run: () -> Void = {} }

    /// A good collection to open first: named, and small enough to see what ties it together.
    private var suggested: Cluster? {
        let named = state.clusters.filter { !$0.label.isEmpty }
        return FirstSteps.easyToOrganise(named, paths: state.allFiles.mapValues(\.path), limit: 1).first ?? named.max { $0.memberIDs.count < $1.memberIDs.count }
    }

    private var page: Page {
        switch state.firstSteps.next {
        case .folder:
            return Page(title: "Add a folder", gives: "See what is in it, and which extra copies take up space.", action: "Add Folder") { state.addFolder() }
        case .find:
            return Page(title: "Find a file you need", gives: "Type its name, a word inside it, or what it is about.", action: "Search") { state.searchTick &+= 1 }
        case .collection:
            if let c = suggested {
                return Page(title: "Open a collection", gives: "Files that belong together, wherever you keep them.", action: "Open “\(c.label)”") { state.showGroup(c.id) }
            }
            if state.busy || state.settingUp {
                return Page(title: "Open a collection", gives: "Sheaf is still reading. Your first one will be here when it is ready.")
            }
            if !state.searchReady {
                return Page(title: "Open a collection", gives: "Sheaf needs the AI to see what belongs together. It is one download.", action: "Get the AI") { state.startSetup() }
            }
            return Page(title: "Open a collection", gives: "Let Sheaf read your files and gather what belongs together.", action: "Read My Files") { state.understand() }
        case .fix:
            return Page(title: "Put one thing right", gives: "Rename a collection, or move a file to where it belongs. Sheaf remembers it.", action: "Open Collections") { state.section = .groups }
        case .organise:
            return Page(title: "Make one tidy folder", gives: "Pick one collection. You check every move first, and can put it all back.", action: "Pick One") { state.section = .organise }
        case nil:
            return Page(title: "You know your way around", gives: "Whenever you like, Sheaf can organise a whole folder and suggest clearer file names.", action: "Organise") { state.section = .organise }
        }
    }

    /// What came of the step just done.
    private var cameOfIt: String? {
        switch state.lastStep {
        case .find: return "You found a file."
        case .collection: return "You opened a collection."
        case .fix: return "Sheaf will remember that."
        case .organise: return "You made a tidy folder. History can put it back."
        case .folder, nil: return nil
        }
    }

    var body: some View {
        let p = page, done = state.firstSteps.count, all = FirstStep.allCases.count
        VStack(alignment: .leading, spacing: Gap.item) {
            HStack(spacing: 5) {
                ForEach(Array(FirstStep.allCases.enumerated()), id: \.offset) { _, s in
                    Rectangle().fill(state.firstSteps.done.contains(s) ? Theme.accent : Theme.hairline).frame(width: 34, height: 4)
                }
                Text("\(done) of \(all)").font(.note).monospacedDigit().foregroundStyle(Theme.soft).padding(.leading, 5)
                if let cameOfIt {
                    HStack(spacing: 5) { SIcon("checkmark").font(.noteStrong); Text(cameOfIt).font(.noteStrong) }
                        .foregroundStyle(Theme.link).padding(.leading, Gap.small)
                }
                Spacer(minLength: 0)
                Button { state.closeGuide() } label: { SIcon("xmark") }.buttonStyle(.plain).foregroundStyle(Theme.soft).focusEffectDisabled()
                    .help("Close this guide and show everything").accessibilityLabel("Close this guide")
            }
            .accessibilityElement(children: .contain)
            HStack(alignment: .center, spacing: Gap.panel) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(p.title).font(.blockTitle).foregroundStyle(Theme.ink)
                    Text(p.gives).font(.line).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Gap.small)
                if let a = p.action { Button(a, action: p.run).buttonStyle(.sheafPrimary).lineLimit(1).frame(maxWidth: 300, alignment: .trailing) }
            }
        }
        .padding(Gap.panel).frame(maxWidth: .infinity, alignment: .leading).background(Theme.board)
        .animation(Motion.standard, value: state.firstSteps)
    }
}

/// Organise, before a first collection has been organised: one collection, not a whole folder.
struct FirstFolder: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        let picks = state.easyToOrganise
        VStack(alignment: .leading, spacing: Gap.panel) {
            VStack(alignment: .leading, spacing: 4) {
                Text(picks.isEmpty ? "Start with one collection" : picks.count == 1 ? "Start with this one" : "Start with one of these").font(.blockTitle).foregroundStyle(Theme.ink)
                Text("Its files go into one folder. You see every move first, and nothing happens until you say so.").font(.line).foregroundStyle(Theme.soft)
            }
            if picks.isEmpty {
                Text("Open a collection you know well and choose Make a folder.").font(.line)
                Button("Open Collections") { state.section = .groups }.buttonStyle(.sheafPrimary)
            } else {
                HStack(alignment: .top, spacing: Gap.section) {
                    ForEach(picks) { c in
                        VStack(alignment: .leading, spacing: Gap.item) {
                            Book(label: c.label, count: c.memberIDs.count, cloth: state.cloth(c.id), logo: state.coverStamp(c.label), width: 132)
                            Button("Make a Folder") { state.gather(c.id) }.buttonStyle(.sheafPrimary).disabled(!state.canPlan)
                                .accessibilityLabel("Make a folder for \(c.label)")
                        }
                    }
                }
                Button("Choose Another Collection") { state.section = .groups }.buttonStyle(.sheafLink).font(.lineStrong)
            }
            Spacer(minLength: 0)
        }
        .padding(Gap.page).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Search while the AI is still on its way: file names at once, then the words inside whatever has been read so far.
struct FindNow: View {
    @EnvironmentObject var state: AppState
    @State private var typed = ""
    @State private var hits: [FileRecord] = []
    @State private var looked = ""
    @State private var opened: String?
    @State private var promised = false

    private var words: String { typed.trimmingCharacters(in: .whitespaces) }

    static func byName(_ words: String, in files: [FileRecord]) -> [FileRecord] {
        let fold: (String) -> String = { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let parts = fold(words).split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard !parts.isEmpty else { return [] }
        return files.filter { f in !f.missing && { n in parts.allSatisfy(n.contains) }(fold(f.name)) }.sorted { ($0.mtime, $1.id) > ($1.mtime, $0.id) }
    }

    private func open(_ f: FileRecord) {
        opened = f.name
        state.learnPick(f.id, query: words); state.found(); state.openFile(f.id)
    }
    private func promise() {
        state.wishes = Array(([words] + state.wishes.filter { $0.lowercased() != words.lowercased() }).prefix(3))
        Notifier.requestAuthorization()
        promised = true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(opened == nil ? "Need a file now? Find it here" : "That is how you find things in Sheaf").font(.system(size: 15, weight: .semibold))
            TextField("", text: $typed, prompt: Text("passport, rent agreement, resume").foregroundStyle(Theme.markText.opacity(0.55)))
                .textFieldStyle(.plain).font(.line).padding(.vertical, 6)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.markText).frame(height: 1.5) }
                .accessibilityLabel("Find a file").onSubmit { if let f = hits.first { open(f) } }
            if words.isEmpty {
                Text((ProgressPanel.step(state.status) ?? 4) < 3 ? "Names work already. The words inside follow as files are read." : "By its name, or by the words inside it.").font(.note)
            } else if !hits.isEmpty {
                ForEach(hits) { f in
                    Button { open(f) } label: {
                        HStack(spacing: Gap.small) {
                            PageIcon(ext: f.ext, size: 18)
                            Text(f.name).font(.line).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: Gap.small)
                            Text("Open").font(.noteStrong).underline()
                        }
                        .frame(height: 21).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Open \(f.name)")
                }
            } else if looked == words {
                HStack(spacing: Gap.small) {
                    Text(promised ? "Sheaf will tell you when it turns up." : "Nothing yet. It may still turn up as files are read.").font(.note)
                    Spacer(minLength: 0)
                    if !promised { Button("Tell Me", action: promise).buttonStyle(.sheafPrimary).controlSize(.small) }
                }
            }
        }
        .foregroundStyle(Theme.markText).padding(Gap.inside).background(Theme.mark)
        .environment(\.colorScheme, .light)
        .task(id: "\(words)|\(state.readAheadProgress?.done ?? 0)") {
            let w = words
            if looked != w { promised = false; opened = nil }
            guard !w.isEmpty else { hits = []; looked = ""; return }
            hits = Array(Self.byName(w, in: state.files).prefix(3))
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, hits.count < 3 else { looked = w; return }
            let more = (try? await SemanticSearch(store: state.store, ai: state.ai).search(w, limit: 6, patience: 0.6, pictures: false)) ?? []
            guard !Task.isCancelled else { return }
            let have = Set(hits.map(\.id))
            hits = Array((hits + more.map(\.file).filter { !have.contains($0.id) }).prefix(3)); looked = w
        }
    }
}
