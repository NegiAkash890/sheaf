import SwiftUI
import SheafCore

/// First run, in four screens: pick a folder, see what is in it, watch it gather, open the first book.
/// Something useful is on screen before anything big is downloaded, and the one question waits until there is
/// waiting to do. It can be left at any point, and run again from Settings.
struct OnboardingView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var activity = Activity.shared
    @AppStorage("onboarded") private var onboarded = false
    @Environment(\.openWindow) private var openWindow
    @State private var step: Step

    init(start: Step = .folder) { _step = State(initialValue: start) }

    enum Step: Int, CaseIterable { case folder, found, gathering, books }

    var embedReady: Bool { OllamaClient.has(state.embedModel, in: state.installedModels) }
    /// The writing model setup will use is on this Mac, or macOS is getting it: that is no reason to wait with reading.
    var chatReady: Bool { OllamaClient.has(state.plannedChat, in: state.installedModels) || state.waitingForApple }
    var modelsReady: Bool { state.ollamaRunning && embedReady && chatReady }

    var files: [FileRecord] { state.files.filter { !$0.missing } }
    var named: [Cluster] { state.clusters.filter { !$0.label.isEmpty }.sorted { ($0.memberIDs.count, $1.label) > ($1.memberIDs.count, $0.label) } }
    /// Read, sorted and named: nothing is left to wait for.
    var gathered: Bool { modelsReady && !state.busy && !named.isEmpty && !files.contains { $0.status == .pending } }

    func finish() { onboarded = true; state.setupDismissed = true }
    func go(_ s: Step) { withAnimation(Motion.standard) { step = s } }

    /// How far the sheaf beside the page has come together, over all four screens.
    var progress: Double {
        switch step {
        case .folder: return 0
        case .found: return 0.06
        case .books: return 1
        case .gathering:
            if gathered { return 1 }
            if !modelsReady { return 0.08 + 0.14 * (state.setupFraction ?? 0) }
            return 0.22 + 0.76 * (state.busy ? (ProgressPanel.gathered(state.status, state.progress) ?? 0) : 0)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            GatheringSheaf(target: progress).frame(width: 280)
            VStack(alignment: .leading, spacing: 0) {
                switch step {
                case .folder: folder
                case .found: found
                case .gathering: gathering
                case .books: books
                }
            }
            .id(step).transition(.opacity)
            .padding(.horizontal, 36).padding(.vertical, Gap.page)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 840, height: 480)
        .background(Theme.page)
        .focusEffectDisabled()
        .tint(Theme.accent)
        .onAppear {
            // Opened again later only because the AI is missing: go straight to it.
            if onboarded && !modelsReady && !state.roots.isEmpty { step = .found }
        }
    }

    // MARK: 1. Pick a folder

    var folder: some View {
        VStack(alignment: .leading, spacing: 0) {
            header("Which folder is the messiest?", "Sheaf reads it and gathers what belongs together. It only looks. Nothing moves until you say so.")
            HStack(spacing: Gap.item) {
                drawer("Downloads"); drawer("Desktop"); drawer("Documents")
            }
            .padding(.top, Gap.panel)
            if let d = state.deniedFolder { denied(d).padding(.top, Gap.item) }
            HStack(spacing: Gap.panel) {
                Button("Another folder") { state.addFolder() }
                if SampleLibrary.available { Button("Try a sample folder first") { openWindow(id: "sample") } }
            }
            .buttonStyle(.sheafLink).font(.lineStrong).padding(.top, Gap.inside)
            Spacer(minLength: Gap.item)
            HStack(spacing: Gap.small) {
                SheafIcons.sized("lock.shield", 16)
                Text("Your files never leave this Mac. No account.")
                Spacer(minLength: Gap.small)
                if state.roots.isEmpty { Button("Not now") { finish() }.buttonStyle(.sheafLink) }
                else { Button("Continue") { go(.found) }.buttonStyle(.sheafPrimary).keyboardShortcut(.defaultAction) }
            }
            .font(.line).foregroundStyle(.secondary)
        }
        // Choosing a folder is the answer; there is no second button to press.
        .onChange(of: state.roots.count) { old, new in if new > old { go(.found) } }
    }

    func drawer(_ name: String) -> some View {
        let path = ("~/" + name as NSString).expandingTildeInPath
        let added = state.roots.contains { $0.path == path }
        return Button { if added { go(.found) } else { state.addProtectedFolder(path: path) } } label: {
            DrawerFace(name: name, path: path, added: added)
        }
        .buttonStyle(.plain)
        .help(path)
    }

    func denied(_ path: String) -> some View {
        VStack(alignment: .leading, spacing: Gap.hair) {
            Text("macOS didn’t let Sheaf open \((path as NSString).lastPathComponent)").font(.lineStrong)
            Text("Turn Sheaf on under Privacy & Security › Files and Folders, or choose another folder.").font(.note).fixedSize(horizontal: false, vertical: true)
            Button("Open Privacy Settings") { state.openFolderPrivacySettings() }.buttonStyle(.plain).font(.noteStrong).underline()
        }
        .foregroundStyle(Theme.markText).padding(Gap.item).frame(maxWidth: .infinity, alignment: .leading).background(Theme.mark)
    }

    // MARK: 2. What is in it. None of this needs the AI.

    var found: some View {
        let all = files, kinds = Dictionary(grouping: all, by: OverviewView.kind)
        let photos = all.filter { TextExtractor.isImage(path: $0.path, uti: $0.uti) }.count
        let copies = state.quickWins.map { $0.duplicates.reduce(0) { $0 + $1.extras.count } }
        let sees = state.wantsPhotoSearch
        let offersPhotos = photos > 0 && !embedReady && state.canSearchPhotos
        let size = Writer.size(state.toDownload(state.writer, photos: offersPhotos && sees))
        return VStack(alignment: .leading, spacing: 0) {
            if all.isEmpty {
                header(state.busy ? "Looking in \(state.scopeName)" : "No files found in \(state.scopeName)",
                       state.busy ? "This takes a moment." : "It may be empty, or macOS may not have let Sheaf look inside.")
                if state.busy { ProgressView().progressViewStyle(.sheafBar).padding(.top, Gap.panel) }
                Spacer(minLength: Gap.item)
                HStack { Spacer(); if !state.busy { Button("Choose Another Folder") { go(.folder) }.buttonStyle(.sheafPrimary) } }
            } else {
                header("\(all.count) \(all.count == 1 ? "file" : "files") in \(state.scopeName)", "Here is what you have. You can search the words in them already.")
                HStack(alignment: .top, spacing: 18) {
                    number("\(kinds[.documents]?.count ?? 0)", "documents")
                    number("\(photos)", photos == 1 ? "photo" : "photos")
                    if let copies { number("\(copies)", copies == 1 ? "exact copy" : "exact copies") } else { number("…", "exact copies") }
                }
                .padding(.top, Gap.panel)
                HStack(spacing: Gap.inside) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(modelsReady ? "Now let Sheaf gather them" : "Now let Sheaf read them").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                        Text(aboutAI(size))
                            .font(.line).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Button(modelsReady ? "Gather" : "Get the AI") {
                        if !modelsReady { if !state.settingUp { state.startSetup() } }
                        else if state.chatModel != state.plannedChat { state.setChatModel(state.plannedChat) }
                        go(.gathering)
                    }
                    .buttonStyle(.sheafPrimary).fixedSize().keyboardShortcut(.defaultAction)
                }
                .padding(Gap.inside).background(Theme.board).padding(.top, Gap.panel)
                if offersPhotos && !state.settingUp {
                    Toggle("Also find photos by what they show, 0.4 GB more", isOn: Binding(get: { state.wantsPhotoSearch }, set: { state.wantsPhotoSearch = $0 }))
                        .toggleStyle(.checkbox).font(.line).padding(.top, Gap.item)
                        .help("“A dog on the beach” finds the photo, whatever its name. You can add this later in Settings.")
                }
                HStack(spacing: Gap.panel) {
                  if !state.settingUp { writerMenu(photos: offersPhotos && sees) }
                  if let q = state.quickWins, !q.isEmpty {
                    Button("Free \(ByteCountFormatter.string(fromByteCount: q.reclaimableBytes, countStyle: .file)) now") { state.trashQuickWins() }
                        .help("Move extra copies and old installers to the Trash. One copy of each stays, and you can put everything back.")
                  }
                }
                .buttonStyle(.sheafLink).font(.lineStrong).padding(.top, Gap.item)
                Spacer(minLength: Gap.item)
                HStack {
                    if !modelsReady { Text("Without it you can still search by word and clear out copies.") }
                    Spacer(minLength: Gap.small)
                    Button("Not now") { finish() }.buttonStyle(.sheafLink)
                }
                .font(.line).foregroundStyle(.secondary)
            }
        }
        .task { if files.isEmpty && !state.busy && !state.roots.isEmpty { state.scan() } }
        // Turned on in System Settings meanwhile: the smaller download shows by itself.
        .task { while !Task.isCancelled { state.checkApple(); try? await Task.sleep(for: .seconds(2)) } }
        .task(id: files.count) { if !files.isEmpty { state.findQuickWins() } }
    }

    /// What is still to come, in one or two short sentences.
    func aboutAI(_ size: String) -> String {
        let apple = state.writer == .apple
        if modelsReady {
            if state.waitingForApple { return "Search is ready. Names come once macOS has Apple Intelligence ready." }
            return apple ? "Apple Intelligence writes the names. It all works offline." : "The AI is on this Mac and works offline."
        }
        if !apple {
            return state.appleState == .turnedOff ? "The AI is a \(size) download, once. With Apple Intelligence on, it is \(Writer.size(state.toDownload(.apple, photos: state.wantsPhotoSearch && !embedReady && state.canSearchPhotos)))."
                : "The AI is a \(size) download, once. Then it works offline."
        }
        switch state.appleState {
        case .gettingReady: return "\(size) to download, once. macOS is still getting Apple Intelligence ready, so names come a little later."
        default: return "Your Mac already has most of it. \(size) to go, once. Then it works offline."
        }
    }

    /// Who writes the names, and the way to choose another.
    @ViewBuilder func writerMenu(photos: Bool) -> some View {
        if state.appleState == .turnedOff {
            Button("Turn on Apple Intelligence") { state.openAppleIntelligenceSettings() }
                .help("Opens System Settings. Come back here when it is on.")
        }
        Menu {
            ForEach(Writer.allCases) { w in
                if w != .apple || state.appleCanWrite {
                    Button { state.writer = w } label: {
                        let mb = state.toDownload(w, photos: photos), name = w == .apple ? AppleModel.title : (w == .bigger ? "Granite" : "Granite Light")
                        Text((state.writer == w ? "✓ " : "") + name + (mb > 0 ? ", \(Writer.size(mb)) in all" : ", nothing to download"))
                    }
                }
            }
        } label: { Text("Use another AI").font(.lineStrong) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(Theme.accent)
            .help("The AI that writes the names of your books. You can change it later in Settings.")
    }

    // MARK: 3. Watch it gather

    var gathering: some View {
        let shelf = Array(named.prefix(5))
        return VStack(alignment: .leading, spacing: 0) {
            header("Gathering your files", waiting)
            if let e = state.setupError {
                HStack {
                    Text(e).font(.line).foregroundStyle(Theme.rustText).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Gap.small)
                    Button("Try Again") { state.startSetup() }.buttonStyle(.sheafPrimary)
                }
                .padding(.top, Gap.inside)
            }
            HStack(alignment: .top, spacing: Gap.small) {
                ForEach(shelf) { c in
                    Book(label: c.label, count: c.memberIDs.count, cloth: state.cloth(c.id), width: 78).transition(.move(edge: .top).combined(with: .opacity))
                }
                // Where the next book will stand.
                if shelf.count < 5 {
                    RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.accent.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                        .frame(width: 78, height: Book.height(78)).accessibilityHidden(true)
                }
            }
            .animation(Motion.spring, value: shelf.count)
            .padding(.top, Gap.panel)
            if let w = writtenBy { Text(w).font(.note).foregroundStyle(.secondary).padding(.top, Gap.item) }
            FindNow().padding(.top, Gap.panel)
            Spacer(minLength: Gap.item)
            HStack(spacing: Gap.panel) {
                if SampleLibrary.available { Button("Look round a sample meanwhile") { openWindow(id: "sample") }.buttonStyle(.sheafLink).font(.lineStrong) }
                Spacer(minLength: Gap.small)
                Button("Carry On in Sheaf") { finish() }.buttonStyle(.sheafSecondary).help("This keeps going in the background")
            }
        }
        .task {
            // Nothing to press: reading starts as soon as the AI is ready, and the last screen comes by itself.
            var asked = false
            while !Task.isCancelled {
                // Asked once, and nothing is left to read: move on even if no book came of it.
                if asked, !state.busy, !files.contains(where: { $0.status == .pending }) { go(.books); return }
                if gathered { try? await Task.sleep(for: .seconds(1.6)); if !Task.isCancelled { go(.books) }; return }
                if !state.busy, modelsReady, state.setupError == nil { asked = true; state.understand() }
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }

    /// One line on what is happening now.
    var waiting: String {
        let total = files.count
        if gathered { return "All \(total) read and sorted." }
        if !modelsReady {
            guard state.settingUp, let f = state.setupFraction else { return "Getting the AI ready." }
            return "Downloading the AI, \(Int((f * 100).rounded()))%. Reading starts by itself."
        }
        switch ProgressPanel.step(state.status) {
        case 2?: return "\(min(total, max(files.filter { $0.status == .indexed }.count, state.liveRead))) of \(total) read. You can keep using your Mac."
        case 3?: return "All \(total) read. Finding what belongs together."
        case 4?: return "All \(total) read. Naming your books."
        default: return "Getting started."
        }
    }
    /// Shown under the books while names are being written.
    var writtenBy: String? { modelsReady && state.chatModel == AppleModel.name && ProgressPanel.step(state.status) == 4 ? "Named by Apple Intelligence, on this Mac." : nil }

    // MARK: 4. The first book

    @ViewBuilder var books: some View {
        let all = named
        VStack(alignment: .leading, spacing: 0) {
            if let c = all.first {
                let inside = c.memberIDs.compactMap { state.allFiles[$0]?.name }
                header(all.count == 1 ? "Your first book" : "Your first \(all.count) books", "\(files.count) loose files, gathered." + (all.count == 1 ? "" : " Here is the biggest one."))
                HStack(alignment: .center, spacing: Gap.panel) {
                    Book(label: c.label, count: c.memberIDs.count, cloth: state.cloth(c.id), logo: state.coverStamp(c.label), width: 124)
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(Array(inside.prefix(3).enumerated()), id: \.offset) { _, n in Text(n).lineLimit(1).truncationMode(.middle) }
                        if inside.count > 3 { Text("and \(inside.count - 3) more").foregroundStyle(.secondary) }
                    }
                    .font(.system(size: 15))
                }
                .padding(.top, Gap.panel)
                if let w = state.wishResults.first(where: { $0.fileName != nil }) {
                    Text("Sheaf also found your \(w.query): \(w.fileName ?? "")").font(.line).foregroundStyle(Theme.markText).lineLimit(1).truncationMode(.middle)
                        .padding(.horizontal, Gap.item).padding(.vertical, Gap.small).background(Theme.mark).padding(.top, Gap.inside)
                }
                Spacer(minLength: Gap.item)
                HStack(spacing: Gap.small) {
                    Text("Nothing on your Mac has moved.").font(.line).foregroundStyle(.secondary)
                    Spacer(minLength: Gap.small)
                    Button("Show Me Everything") { finish(); state.section = .overview }.buttonStyle(.sheafSecondary)
                    Button("Open This Book") { finish(); state.showGroup(c.id) }.buttonStyle(.sheafPrimary).keyboardShortcut(.defaultAction)
                }
            } else {
                header("Your files are read", "Nothing here belongs together strongly enough to make a book yet. You can search everything.")
                Spacer(minLength: Gap.item)
                HStack { Spacer(); Button("Start Using Sheaf") { finish() }.buttonStyle(.sheafPrimary).keyboardShortcut(.defaultAction) }
            }
        }
    }

    // MARK: Parts

    func header(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: Gap.small) {
            Text(title).font(.system(size: 30, weight: .semibold)).tracking(-0.7).foregroundStyle(Theme.ink)
                .lineLimit(2).minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Text(detail).font(.system(size: 15)).lineSpacing(2).foregroundStyle(.secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        }
    }

    func number(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Rule(strong: true).padding(.bottom, Gap.hair)
            Text(value).font(.system(size: 28, weight: .semibold)).tracking(-0.5).foregroundStyle(Theme.ink).monospacedDigit().contentTransition(.numericText())
            Text(label).font(.note).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(Motion.quick, value: value)
    }
}

/// A folder to pick on the first screen. It lifts a little under the pointer.
private struct DrawerFace: View {
    let name: String, path: String, added: Bool
    @State private var hover = false
    var body: some View {
        VStack(spacing: 10) {
            FolderIcon(path: path, size: 78).offset(y: hover ? -4 : 0).animation(Motion.quick, value: hover)
            HStack(spacing: 5) {
                if added { SheafIcons.sized("checkmark", 14).foregroundStyle(Theme.accent) }
                Text(name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
            }
        }
        .frame(maxWidth: .infinity).frame(height: 126)
        .background(Theme.board)
        .overlay { if hover || added { Rectangle().strokeBorder(Theme.accent, lineWidth: 2) } }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(added ? "\(name), added" : "Read \(name)")
    }
}
