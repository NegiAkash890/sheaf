import SwiftUI
import SheafCore

/// First run: welcome and the privacy promise, the local AI, a folder, then Sheaf reading it
/// while the user watches the first results appear. Each step can be skipped, and the whole
/// flow can be run again from Settings.
struct OnboardingView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var activity = Activity.shared
    @AppStorage("onboarded") private var onboarded = false
    @State private var step: Step

    init(start: Step = .welcome) { _step = State(initialValue: start) }

    /// No slide tour here: trying Sheaf happens hands-on, in the sample window (the real screens on
    /// invented files), offered while your own files are read and at the end of setup.
    enum Step: Int, CaseIterable { case welcome, models, wishes, folder, reading, done }
    @State private var draft: [String] = ["", "", ""]

    var embedReady: Bool { OllamaClient.has(state.embedModel, in: state.installedModels) }
    var chatReady: Bool { OllamaClient.has(state.chatModel, in: state.installedModels) }
    var modelsReady: Bool { state.ollamaRunning && embedReady && chatReady }
    var downloading: Bool { !state.pulls.isEmpty }

    func finish() { onboarded = true; state.setupDismissed = true }

    var body: some View {
        VStack(spacing: 0) {
            // Scrolls when a step has more to show than fits (Reading, once the first results and the
            // space you can clear appear), so the buttons below always stay on screen.
            ScrollView {
                Group {
                    switch step {
                    case .welcome: welcome
                    case .models: models
                    case .wishes: WishesStep(draft: $draft)
                    case .folder: folder
                    case .reading: reading
                    case .done: done
                    }
                }
                .id(step)
                .transition(.opacity)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(28)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: .infinity)
            Divider()
            footer.padding(.horizontal, 20).padding(.vertical, 12)
        }
        .frame(width: 600, height: 500)
        .focusEffectDisabled()
        .tint(Theme.accent)
        .onAppear {
            if !state.wishes.isEmpty { draft = Array((state.wishes + ["", "", ""]).prefix(3)) }
            // Opened again later only because a model is missing: go straight to that step.
            if onboarded && !modelsReady { step = .models }
        }
    }

    // MARK: Footer: where you are, Back, Skip, Continue

    var footer: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.self) { s in
                    Capsule().fill(s == step ? Theme.accent : Color.secondary.opacity(0.3))
                        .frame(width: s == step ? 18 : 7, height: 7)
                }
            }
            .animation(.easeOut(duration: 0.2), value: step)
            if state.settingUp && step != .models {
                HStack(spacing: 8) {
                    // The last step has two buttons on the right: the bar steps aside so the label stays on one line.
                    ProgressView(value: state.setupFraction ?? 0).progressViewStyle(.sheafBar).frame(width: 44)
                    Text("AI \(Int(((state.setupFraction ?? 0) * 100).rounded()))%").font(.caption).foregroundStyle(.secondary)
                        .monospacedDigit().lineLimit(1).fixedSize()
                }
                .padding(.leading, 10)
            }
            Spacer(minLength: 12)
            if step == .done && SampleLibrary.available {
                OpenSampleButton().buttonStyle(.sheafLink)
                    .help("Try every screen on invented files while yours are read")
            } else if step != .done {
                // Not focusable: the focus ring otherwise lands on Skip Setup first, and stays drawn where
                // the button was when the footer changes.
                Button("Skip Setup") { finish() }.buttonStyle(.sheafLink).focusable(false).help("You can run this again from Settings")
            }
            if step != .welcome && step != .done {
                Button("Back") { go(-1) }.buttonStyle(.sheafSecondary)
            }
            Button(primaryTitle) { primary() }
                .buttonStyle(.sheafPrimary)
                .lineLimit(1).fixedSize()   // never wraps, whatever else the footer holds
                .keyboardShortcut(.defaultAction)
                .disabled(primaryDisabled)
        }
    }

    var primaryTitle: String {
        switch step {
        case .welcome: return "Get Started"
        case .models: return modelsReady ? "Continue" : (state.settingUp ? "Continue While It Downloads" : "Continue")
        case .wishes, .folder: return "Continue"
        case .reading: return state.busy ? "Continue in the Background" : "Continue"
        case .done: return "Start Using Sheaf"
        }
    }
    var primaryDisabled: Bool {
        switch step {
        case .folder: return state.roots.isEmpty
        default: return false
        }
    }
    func primary() {
        if step == .done { finish() }
        else { go(1) }
    }
    func go(_ d: Int) {
        if step == .wishes && d > 0 {
            state.wishes = draft.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if !state.wishes.isEmpty { Notifier.requestAuthorization() }
        }
        let next = Step(rawValue: step.rawValue + d) ?? step
        withAnimation(.easeOut(duration: 0.2)) { step = next }
    }

    // MARK: 1. Welcome

    var welcome: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
            Text("Welcome to Sheaf").font(.largeTitle.weight(.semibold))
            Text("Sheaf reads your folders and finds what belongs together: trips, bills, projects, photos. Then it can sort them into folders, if you want.")
                .font(.title3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 10) {
                promise("lock.shield", "Your files never leave this Mac.", "The AI runs here. No account, no cloud, no tracking.")
                promise("hand.raised", "Nothing moves until you say so.", "Sheaf only reads. Every change waits for your approval.")
                promise("arrow.uturn.backward", "Everything can be undone.", "Moves, merges and deletions can all be put back.")
            }
            .padding(.top, 4)
        }
    }

    func promise(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            SIcon(icon).font(.title3).foregroundStyle(Theme.accent).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: 2. The local AI

    var models: some View {
        VStack(alignment: .leading, spacing: 16) {
            header("Set up the local AI", modelsReady ? "Sheaf's AI is on this Mac and works offline." : "Sheaf runs its AI on this Mac. One download of about \(state.wantedTier == .bigger ? "2.4" : "1.6") GB, then it works offline.")
            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    if modelsReady {
                        Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else if state.settingUp {
                        SetupProgressBar()
                        Text("You can keep going. This runs in the background.").font(.caption).foregroundStyle(.secondary)
                    } else {
                        TierPicker()
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Ollama and two models").fontWeight(.medium)
                                Text("The only time Sheaf uses the internet.").font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(state.setupError == nil ? "Set Up" : "Try Again") { state.startSetup() }.buttonStyle(.sheafPrimary)
                        }
                        if let e = state.setupError { Text(e).font(.callout).foregroundStyle(.orange) }
                    }
                }
                .padding(4)
            }
        }
    }

    // MARK: 3. A folder

    var folder: some View {
        VStack(alignment: .leading, spacing: 16) {
            header("Pick a folder to start with", "Sheaf only reads it. You can add more folders later.")
            HStack(spacing: 12) {
                folderCard("Downloads", "arrow.down.circle", "~/Downloads")
                folderCard("Desktop", "menubar.dock.rectangle", "~/Desktop")
                folderCard("Documents", "doc", "~/Documents")
            }
            if let d = state.deniedFolder {
                HStack(alignment: .top, spacing: 8) {
                    SIcon("exclamationmark.triangle.fill").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("macOS didn't let Sheaf read \((d as NSString).lastPathComponent), so it wasn't added.").font(.callout)
                        Text("To allow it later, turn Sheaf on under Privacy & Security › Files and Folders. Or choose the folder yourself below.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Button("Open Privacy Settings") { state.openFolderPrivacySettings() }.buttonStyle(.sheafLink).font(.caption)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.08)))
            }
            Button("Choose Another Folder") { state.addFolder() }
            if !state.roots.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(state.roots) { r in
                        Label(r.path, systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.callout).lineLimit(1).truncationMode(.middle)
                    }
                }
            }
        }
    }

    func folderCard(_ name: String, _ icon: String, _ path: String) -> some View {
        let full = (path as NSString).expandingTildeInPath
        let added = state.roots.contains { $0.path == full }
        let denied = state.deniedFolder == full
        return Button { if !added { state.addProtectedFolder(path: full) } } label: {
            VStack(spacing: 8) {
                SIcon(added ? "checkmark.circle.fill" : (denied ? "exclamationmark.triangle.fill" : icon)).font(.system(size: 26))
                    .foregroundStyle(added ? Color.green : (denied ? Color.orange : Theme.accent))
                Text(name).fontWeight(.medium)
                Text(added ? "Added" : (denied ? "Not allowed" : "Add")).font(.caption).foregroundStyle(denied ? Color.orange : Color.secondary)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 16)
            .background(RoundedRectangle(cornerRadius: 10).fill(added ? Color.green.opacity(0.08) : Color.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(added ? Color.green.opacity(0.5) : Color.primary.opacity(0.1)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(full)
    }

    /// What the folder holds. Needs no AI, so it can be shown while the models download.
    func glimpse(_ files: [FileRecord]) -> some View {
        let groups = Dictionary(grouping: files, by: OverviewView.kind)
        let big = groups.map { (kind: $0.key, bytes: $0.value.reduce(Int64(0)) { $0 + $1.size }, count: $0.value.count) }.max { $0.bytes < $1.bytes }
        var line = "\(files.count) files so far."
        if let b = big, b.bytes >= 1_000_000_000 {
            line = "\(ByteCountFormatter.string(fromByteCount: b.bytes, countStyle: .file)) of this folder is \(b.kind.rawValue.lowercased()) (\(b.count) files)."
        } else if let d = groups[.documents], !d.isEmpty {
            line = "\(d.count) of your \(files.count) files are documents."
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text("A first look, while the AI downloads").font(.headline)
            Text(line).font(.callout).foregroundStyle(.secondary)
            KindBreakdown(files: files, ringSize: 92)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 4. Reading, with the first results as they appear

    var reading: some View {
        let files = state.files.filter { !$0.missing }
        let saved = files.filter { $0.status == .indexed }.count
        let read = state.busy ? min(files.count, max(saved, state.liveRead)) : saved
        let photos = files.filter { TextExtractor.isImage(path: $0.path, uti: $0.uti) }.count
        let firstGroups = state.clusters.filter { !$0.label.isEmpty }.prefix(4)
        return VStack(alignment: .leading, spacing: 16) {
            header("Reading your files", modelsReady ? "This happens on this Mac. You can keep going while it works."
                   : "Sheaf is reading your files now, so you can already search exact words. Search by meaning starts when the models finish downloading.")
            HStack(spacing: 12) {
                stat("\(files.count)", files.count == 1 ? "file found" : "files found")
                stat("\(read)", "read")
                stat("\(photos)", photos == 1 ? "photo" : "photos")
                stat("\(state.clusters.count)", state.clusters.count == 1 ? "collection" : "collections")
            }
            if !modelsReady && !files.isEmpty { glimpse(files); ReadAheadLine(); QuickWinsCard() }
            if !modelsReady && !state.settingUp {
                Button("Set Up the Local AI") { state.startSetup() }.buttonStyle(.sheafPrimary)
            }
            if let p = state.progress, state.busy {
                ProgressView(value: p).progressViewStyle(.sheafBar)
                Text(state.status).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            } else if state.busy {
                ProgressView().progressViewStyle(.sheafBar)
                Text(state.status).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if state.busy && SampleLibrary.available {
                // The real screens, on invented files, while yours are read.
                OpenSampleButton().buttonStyle(.sheafLink).font(.callout)
            }
            if files.isEmpty && !state.busy {
                // Nothing found: most often macOS was not allowed to let Sheaf look inside.
                HStack(alignment: .top, spacing: 8) {
                    SIcon("exclamationmark.triangle.fill").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(state.roots.isEmpty ? "No folder has been added yet." : "No files found in \(state.scopeName) yet.").font(.callout)
                        Text("If macOS asked for permission and the answer was Don't Allow, Sheaf can't see inside the folder. Allow it under Privacy & Security › Files and Folders, or go back and choose another folder.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button("Open Privacy Settings") { state.openFolderPrivacySettings() }.buttonStyle(.sheafLink)
                            Button("Look Again") { state.scan() }.buttonStyle(.sheafLink)
                        }
                        .font(.caption)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.08)))
            }
            if !firstGroups.isEmpty {
                Text("Found so far").font(.subheadline.weight(.semibold))
                FlowLayout(spacing: 6) {
                    ForEach(Array(firstGroups)) { c in
                        GroupPill(label: c.label, color: state.groupColor(c.id))
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(state.groupColor(c.id).opacity(0.12), in: Capsule())
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.3), value: state.clusters.count)
        // Keeps things moving with nothing to press: finds the files if no scan has run yet, and
        // starts reading as soon as the models are ready and nothing else is running.
        .task(id: step) {
            var scanned = false
            while step == .reading && !Task.isCancelled {
                if !state.busy {
                    let here = state.files.filter { !$0.missing }
                    if here.isEmpty && !scanned && !state.roots.isEmpty {
                        scanned = true
                        state.scan()
                    } else if modelsReady && here.contains(where: { $0.status == .pending }) {
                        state.understand()
                    }
                }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }

    func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title.weight(.semibold)).monospacedDigit().contentTransition(.numericText())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.04)))
    }

    // MARK: 5. Three things to try

    var done: some View {
        VStack(alignment: .leading, spacing: 16) {
            header("You're set", "Three things to try first:")
            WishlistCard()
            tip("magnifyingglass", "Search a person, place, thing or idea", "Type what a file is about, like “flight ticket” or “rent agreement”.") {
                finish(); state.section = .search
            }
            tip("point.3.connected.trianglepath.dotted", "See how files connect", "The Graph shows your collections and why files relate.") {
                finish(); state.graphPath = []; state.section = .graph
            }
            tip("folder.badge.gearshape", "Tidy up", "Turn collections into folders. You approve every move and can undo it.") {
                finish(); state.section = .organise
            }
            Label("Press \(state.quickShortcutLabel) anywhere on your Mac to search without opening Sheaf.", systemImage: "keyboard").font(.callout).foregroundStyle(.secondary)
        }
    }

    func tip(_ icon: String, _ title: String, _ detail: String, _ open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(spacing: 12) {
                SIcon(icon).font(.title3).foregroundStyle(Theme.accent).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.semibold)
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                SIcon("chevron.right").foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.04)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Helpers

    func header(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.title2.weight(.semibold))
            Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    func check(_ ok: Bool) -> some View {
        SIcon(ok ? "checkmark.circle.fill" : "circle.dashed").font(.title3).foregroundStyle(ok ? Color.green : Color.secondary)
    }
}
