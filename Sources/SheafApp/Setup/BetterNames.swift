import SwiftUI
import SheafCore

extension Writer {
    var title: String { self == .apple ? AppleModel.title : self == .bigger ? "Granite" : "Granite Light" }
    var about: String {
        switch self {
        case .apple: return "The AI that comes with macOS."
        case .bigger: return "An open AI from IBM. More specific names."
        case .light: return "Its smaller sibling. Quicker, with simpler names."
        }
    }
}

// MARK: The writing model, chosen after the first books

extension AppState {
    /// A writing model is on this Mac and can be used now.
    var canWriteNames: Bool { OllamaClient.has(chatModel, in: installedModels) }
    func has(_ w: Writer) -> Bool { w == .apple ? appleState == .ready : OllamaClient.has(w.model, in: installedModels) }

    /// The names there are came from words in the files, and nobody has said that is fine.
    var offersBetterNames: Bool {
        aiChecked && searchReady && !canWriteNames && !waitingForApple && fetching == nil && !isSample && !clusters.isEmpty && store.setting("betterNames") != "no"
    }
    func keepPlainNames() { store.setSetting("betterNames", "no"); objectWillChange.send() }

    /// What Ollama itself adds to the first download, in MB.
    var ollamaMB: Double { ollamaRunning || findOllamaBinary() != nil ? 0 : 185 }

    /// The writing model being downloaded.
    var fetching: Writer? { Writer.allCases.first { $0 != .apple && pulls[$0.model] != nil } }

    /// Puts a writing model to work, fetching it first when it is not here. Books with plain names get theirs as soon as it is ready.
    func use(_ w: Writer) {
        store.setSetting("betterNames", "yes")
        writer = w
        if has(w) { setChatModel(w.model); resumeNaming() }
        else if w != .apple { fetch([w], thenUse: w) }
        objectWillChange.send()
    }

    /// Downloads writing models. Starts Ollama first: Apple's model works without it, so it may not be running.
    func fetch(_ list: [Writer], thenUse w: Writer?) {
        let wanted = list.filter { $0 != .apple && !has($0) }.map(\.model)
        Task {
            if !ollamaRunning {
                if findOllamaBinary() == nil, let e = await installOllamaNow() { pullError = e; return }
                startOllama()
                for _ in 0..<20 where !ollamaRunning { try? await Task.sleep(for: .seconds(1)); await refreshAI(reconcile: false) }
            }
            guard ollamaRunning else { pullError = "Ollama did not start. Try again."; return }
            download(wanted, useChat: w?.model)
        }
    }

    /// The two to compare: Apple's where the Mac has it, and Granite in the size that is here, or the bigger one.
    var rivals: (Writer, Writer) {
        guard appleState == .ready else { return (.bigger, .light) }
        return (.apple, has(.light) && !has(.bigger) ? .light : .bigger)
    }
}

/// Better names: pick who writes them, or let two of them name a few of your files and see whose you like.
/// Nothing here renames a file. Sheaf suggests names, and Organise asks before it uses them.
struct BetterNames: View {
    @EnvironmentObject var state: AppState
    enum Page: Equatable { case choose, waiting, pick, result }

    @State private var page: Page
    @State private var choices: [NameChoice]
    @State private var picks: [Int64: Writer]
    @State private var at = 0
    @State private var progress = 0.0
    @State private var work: Task<Void, Never>?
    @State private var problem: String?
    let done: () -> Void

    init(page: Page = .choose, choices: [NameChoice] = [], picks: [Int64: Writer] = [:], done: @escaping () -> Void) {
        _page = State(initialValue: page); _choices = State(initialValue: choices); _picks = State(initialValue: picks); self.done = done
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch page {
            case .choose: choose
            case .waiting: waiting
            case .pick: pick
            case .result: result
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onDisappear { work?.cancel() }
    }

    func header(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: Gap.small) {
            Text(title).font(.system(size: 28, weight: .semibold)).tracking(-0.6).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Text(detail).font(.system(size: 15)).lineSpacing(2).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Choose

    var choose: some View {
        let (a, b) = state.rivals
        let missing = [a, b].filter { !state.has($0) }
        let mb = missing.reduce(missing.contains { $0 != .apple } ? state.ollamaMB : 0) { $0 + AppState.sizeMB(of: $1.model) }
        return VStack(alignment: .leading, spacing: 0) {
            header(state.canWriteNames ? "Who should write your names?" : "Make the names better",
                   state.canWriteNames ? "Pick an AI, or compare two on your own files." : "So far Sheaf names them by itself. An AI writes clearer ones, on this Mac.")
            VStack(spacing: 0) {
                Rule()
                if state.appleState != .notOnThisMac && state.appleState != .needsNewerMacOS { row(.apple); Rule() }
                row(.bigger); Rule()
                row(.light); Rule()
            }
            .padding(.top, Gap.inside)
            if let problem = problem ?? state.pullError { Text(problem).font(.note).foregroundStyle(Theme.rustText).fixedSize(horizontal: false, vertical: true).padding(.top, Gap.small) }
            Spacer(minLength: Gap.item)
            HStack(spacing: Gap.small) {
                Button(missing.isEmpty ? "Compare Two on My Files" : "Compare Two on My Files, \(Writer.size(mb))") { compare() }
                    .buttonStyle(.sheafSecondary).disabled(state.busy || state.fetching != nil)
                    .help("\(a.title) and \(b.title) each name a few of your files. You pick the names you like, without seeing who wrote them.")
                Spacer(minLength: Gap.small)
                Button(state.canWriteNames ? "Done" : "Not Now") { if !state.canWriteNames && state.fetching == nil { state.keepPlainNames() }; done() }.buttonStyle(.sheafLink).font(.lineStrong)
            }
        }
        .task { while !Task.isCancelled { state.checkApple(); try? await Task.sleep(for: .seconds(2)) } }
    }

    func row(_ w: Writer) -> some View {
        let used = state.canWriteNames && OllamaClient.has(w.model, in: [state.chatModel])
        return HStack(spacing: Gap.inside) {
            VStack(alignment: .leading, spacing: 2) {
                Text(w.title).font(.lineStrong).foregroundStyle(Theme.ink)
                Text(w == .apple && state.appleState != .ready ? state.appleState.advice : w.about).font(.note).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Gap.small)
            if let p = state.pulls[w.model] {
                if let p { ProgressView(value: p).progressViewStyle(.sheafBar).frame(width: 90); Text("\(Int(p * 100))%").font(.note).monospacedDigit() }
                else { ProgressView().controlSize(.small) }
            } else if used {
                HStack(spacing: 5) { SheafIcons.sized("checkmark", 14); Text("In use").font(.noteStrong) }.foregroundStyle(Theme.link)
            } else if w == .apple && state.appleState == .turnedOff {
                Button("Turn On") { state.openAppleIntelligenceSettings() }.buttonStyle(.sheafSecondary).controlSize(.small)
            } else if w != .apple || state.appleState == .ready {
                Text(state.has(w) ? "On this Mac" : Writer.size(AppState.sizeMB(of: w.model) + state.ollamaMB)).font(.note).foregroundStyle(Theme.soft)
                Button(state.has(w) ? "Use" : "Get") { state.use(w); if state.has(w) { done() } }.buttonStyle(.sheafPrimary).controlSize(.small)
                    .disabled(state.busy || state.fetching != nil)
            }
        }
        .frame(minHeight: 50)
        .accessibilityElement(children: .contain)
    }

    // MARK: Two of them write

    func compare() {
        problem = nil; state.pullError = nil; page = .waiting; progress = 0
        let (a, b) = state.rivals
        work = Task {
            let missing = [a, b].filter { !state.has($0) }
            if !missing.isEmpty {
                state.fetch(missing, thenUse: nil)
                try? await Task.sleep(for: .seconds(1))
                while !Task.isCancelled, missing.contains(where: { !state.has($0) }) {
                    if let e = state.pullError { problem = e; page = .choose; return }
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            // The books may be getting their names at this moment; one thing at a time on a small Mac.
            while !Task.isCancelled, state.busy { try? await Task.sleep(for: .seconds(1)) }
            guard !Task.isCancelled else { return }
            let store = state.store, stop = work
            let one = await AIConfig.client(for: a, store: store), two = await AIConfig.client(for: b, store: store)
            let found = await Task.detached(priority: .userInitiated) {
                await NameComparison(store: store).run((a, one), (b, two), progress: { p in Task { @MainActor in progress = p } }, isCancelled: { stop?.isCancelled ?? false })
            }.value
            guard !Task.isCancelled else { return }
            if found.count < 2 {
                problem = "Your file names are clear already, or these two agree. There is nothing to compare."
                page = .choose
            } else { choices = found; picks = [:]; at = 0; page = .pick }
        }
    }

    var waiting: some View {
        let pull: Double? = state.fetching.flatMap { state.pulls[$0.model] ?? nil }
        return VStack(alignment: .leading, spacing: 0) {
            header(state.fetching.map { "Getting \($0.title)" } ?? "Naming a few of your files", state.fetching != nil ? "The comparison starts by itself." : "\(state.rivals.0.title) first, then \(state.rivals.1.title). About a minute.")
        ProgressView(value: state.fetching != nil ? pull ?? 0 : progress).progressViewStyle(.sheafBar).padding(.top, Gap.panel)
        Spacer(minLength: Gap.item)
        HStack { Spacer(); Button("Stop") { work?.cancel(); page = .choose }.buttonStyle(.sheafLink).font(.lineStrong) }
        }
    }

    // MARK: You pick

    @ViewBuilder var pick: some View {
        if at < choices.count {
            let c = choices[at]
            header("Which name is better?", "\(at + 1) of \(choices.count). Who wrote which comes at the end.")
            HStack(spacing: Gap.item) {
                FileIcon(path: state.allFiles[c.id]?.path ?? c.fileName, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Now").font(.note).foregroundStyle(Theme.soft)
                    Text(c.fileName).font(.line).lineLimit(1).truncationMode(.middle)
                }
            }
            .padding(.top, Gap.panel)
            VStack(spacing: Gap.small) {
                option(c, c.first).keyboardShortcut("1", modifiers: [])
                option(c, c.second).keyboardShortcut("2", modifiers: [])
            }
            .padding(.top, Gap.inside)
            Spacer(minLength: Gap.item)
            HStack {
                if at > 0 { Button("Back") { at -= 1 }.buttonStyle(.sheafLink).font(.lineStrong) }
                Spacer()
                Button("No Difference") { picks[c.id] = nil; next() }.buttonStyle(.sheafLink).font(.lineStrong)
            }
        }
    }

    func option(_ c: NameChoice, _ o: (writer: Writer, name: String)) -> some View {
        Button { picks[c.id] = o.writer; next() } label: {
            Text(o.name).font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(Gap.inside).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.board)
                .overlay { if picks[c.id] == o.writer { Rectangle().strokeBorder(Theme.accent, lineWidth: 2) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    func next() {
        guard at + 1 >= choices.count else { withAnimation(Motion.quick) { at += 1 }; return }
        // The names picked here are the ones Organise will suggest for these files.
        for c in choices { if let w = picks[c.id], let n = c.name(by: w) { state.keepName(n, for: c.id) } }
        withAnimation(Motion.quick) { page = .result }
    }

    // MARK: What came of it

    /// Who to keep when it came out even: the one in use, or the one that needs no download.
    private var evenOut: Writer {
        let (a, b) = state.rivals
        return state.canWriteNames && OllamaClient.has(b.model, in: [state.chatModel]) ? b : a
    }

    var result: some View {
        let best = NameChoice.winner(Array(picks.values)), keep = best ?? evenOut
        let count = picks.values.filter { $0 == keep }.count
        return VStack(alignment: .leading, spacing: 0) {
        header(best.map { "You like \($0.title)" } ?? "It came out even",
               best != nil ? "You picked its name for \(count) of \(choices.count) files." : "\(keep.title) is the easier one to keep.")
        VStack(spacing: 0) {
            Rule()
            ForEach(choices) { c in
                HStack(spacing: Gap.item) {
                    Text(picks[c.id].flatMap(c.name(by:)) ?? c.fileName).font(.line).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: Gap.small)
                    Text(picks[c.id]?.title ?? "No difference").font(.note).foregroundStyle(Theme.soft)
                }
                .frame(minHeight: 30)
                Rule()
            }
        }
        .padding(.top, Gap.inside)
        Text("No file was renamed. Sheaf suggests these names when you organise.").font(.note).foregroundStyle(Theme.soft).padding(.top, Gap.small)
        Spacer(minLength: Gap.item)
        HStack(spacing: Gap.small) {
            Spacer(minLength: Gap.small)
            Button("Choose Another") { page = .choose }.buttonStyle(.sheafSecondary)
            Button("Use \(keep.title)") { state.use(keep); done() }.buttonStyle(.sheafPrimary).keyboardShortcut(.defaultAction)
        }
        }
    }
}

/// The same, as a sheet over the main window.
struct BetterNamesSheet: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        BetterNames { state.choosingNames = false }
            .padding(Gap.page).frame(width: 560, height: 440).background(Theme.page).focusEffectDisabled().tint(Theme.accent)
    }
}
