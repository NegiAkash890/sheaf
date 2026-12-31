import SwiftUI
import SheafCore

struct ModelsView: View {
    @EnvironmentObject var state: AppState
    @AppStorage("onboarded") private var onboarded = true

    var chatChoices: [String] { state.installedModels.filter { !$0.contains("embed") } }
    /// The two forms of the default model are one choice: whichever is doing the work is the one listed.
    var embedChoices: [String] {
        let other = state.embedModel == OllamaClient.pictureModel ? OllamaClient.defaultEmbedModel : OllamaClient.pictureModel
        return (WordReader.shared == nil ? [] : [WordReader.name]) + state.installedModels.filter { $0.contains("embed") && !OllamaClient.has(other, in: [$0]) }
    }
    @State private var other = ""
    /// One model of the person's own choosing, on top of the two Sheaf needs.
    @AppStorage("customModel") private var customModel = ""

    /// Only the models Sheaf needs and does not have yet. Nothing else is offered.
    var missingRequired: [ModelChoice] {
        state.readsByItself ? [] : [OllamaClient.embedChoices[0]].filter { !OllamaClient.has($0.name, in: state.installedModels) && !state.pictureModelInstalled }
    }
    var customInstalled: Bool { OllamaClient.has(customModel, in: state.installedModels) }

    @ViewBuilder var customModelRow: some View {
        if customModel.isEmpty {
            HStack {
                SheafField(prompt: "Any Ollama model name, e.g. qwen2.5:3b", text: $other, icon: nil)
                Button("Add") { add(other.trimmingCharacters(in: .whitespaces)); other = "" }
                    .buttonStyle(.sheafSecondary).controlSize(.small)
                    .disabled(other.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } else {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(customModel).fontWeight(.medium)
                    Text(customInstalled ? (customModel.contains("embed") ? "Installed. Choose it as the search model above." : "Installed and used for writing.")
                         : (state.pulls[customModel] != nil ? "Downloading" : "Not downloaded yet."))
                        .font(.note).foregroundStyle(Theme.soft)
                }
                Spacer()
                if let entry = state.pulls[customModel] {
                    if let f = entry { ProgressView(value: f).progressViewStyle(.sheafBar).frame(width: 90) } else { ProgressView().controlSize(.small) }
                } else if !customInstalled {
                    Button("Download") { add(customModel) }.buttonStyle(.sheafSecondary).controlSize(.small)
                }
                Button("Replace") { customModel = "" }.buttonStyle(.sheafLink)
                    .help("Free the slot to add a different model. The downloaded model stays in Ollama until you remove it there.")
            }
        }
    }

    func add(_ name: String) {
        guard !name.isEmpty else { return }
        customModel = name
        // An embedding model is only installed; switching the search model means reading every file again, so that stays the person's choice.
        state.download([name], useChat: name.contains("embed") ? nil : name)
    }

    /// Models, grouping and speed: things most people never need to touch.
    @ViewBuilder var advanced: some View {
        VStack(alignment: .leading, spacing: Gap.small) { Text("Who writes the names"); AppleModelRow(); TierPicker(immediate: true) }.padding(.vertical, 10)
        Rule()
        SettingRow("Search model") {
            Picker("", selection: Binding(get: { state.embedModel }, set: { state.setEmbedModel($0) })) {
                if !embedChoices.contains(where: { $0.hasPrefix(state.embedModel) }) { Text("\(state.embedModel) (not installed)").tag(state.embedModel) }
                ForEach(embedChoices, id: \.self) { Text(WordReader.isBuiltIn($0) ? "Built in" : $0).tag($0.replacingOccurrences(of: ":latest", with: "")) }
            }.labelsHidden().fixedSize().disabled(state.busy || state.settingUp)
        }
        if state.readsByItself, embedChoices.count == 1 {
            SettingRow("A bigger search model") {
                Button("Get It, \(Writer.size(AppState.sizeMB(of: OllamaClient.defaultEmbedModel) + state.ollamaMB))") { state.startSetup(reader: OllamaClient.defaultEmbedModel) }
                    .disabled(state.busy || state.settingUp)
                    .help("It understands more ways of saying the same thing. Reading a folder then takes minutes instead of seconds.")
            }
        }
        SettingRow("Writing model") {
            Picker("", selection: Binding(get: { state.chatModel }, set: { state.setChatModel($0) })) {
                if !chatChoices.contains(state.chatModel) { Text("\(state.chatModel) (not installed)").tag(state.chatModel) }
                ForEach(chatChoices, id: \.self) { Text($0 == AppleModel.name ? AppleModel.title : $0).tag($0) }
            }.labelsHidden().fixedSize()
        }
        if state.visionModels.count > 1, let current = state.visionModel {
            SettingRow("Photo model") {
                Picker("", selection: Binding(get: { current }, set: { state.setVisionModel($0) })) {
                    ForEach(state.visionModels, id: \.self) { Text($0).tag($0) }
                }.labelsHidden().fixedSize()
            }
        }
        if state.ollamaRunning {
            ForEach(missingRequired) { m in ModelRow(model: m).padding(.vertical, 10); Rule() }
            customModelRow.padding(.vertical, 10)
            Rule()
        }
        if let e = state.pullError { Text(e).foregroundStyle(Theme.rustText).padding(.vertical, 10) }
        SettingRow("Collections") {
            Picker("", selection: Binding(get: { state.collectionDetail }, set: { state.collectionDetail = $0 })) {
                Text("Fewer, larger").tag("broad")
                Text("More, smaller").tag("detailed")
            }.labelsHidden().fixedSize()
        }
        SettingRow("Sort the collections again") {
            Button("Regroup") { state.regroup() }
                .disabled(state.busy || !state.files.contains(where: { $0.status == .indexed }))
        }
        SettingRow("Find out who names your files best") {
            Button("Compare") { state.choosingNames = true }.help("Two AIs name a few of your files, and you pick the names you like.")
        }
        SettingRow("Name the collections again") {
            Button("Name Again") { state.nameAgain() }.disabled(state.busy || state.clusters.isEmpty)
                .help("New names from the AI chosen above. Names you typed stay.")
        }
        if let t = state.spareWriter {
            SettingRow("Granite is not needed now") { Button("Remove It, \(t.size)") { state.removeSpareWriter() } }
        }
        SettingSwitch("Summarise every file (slower)", isOn: Binding(get: { state.summariseEverything }, set: { state.summariseEverything = $0 }))
        SettingSwitch("Look inside software projects", isOn: Binding(get: { state.lookInsideProjects }, set: { state.lookInsideProjects = $0 }))
        SettingRow("Database") { Text(ProcessInfo.processInfo.environment["SHEAF_DB"] ?? Store.defaultPath()).font(.note).foregroundStyle(Theme.soft).textSelection(.enabled).lineLimit(1).truncationMode(.middle) }
    }

    /// Finding photos by what they show: an optional download first, then a switch.
    @ViewBuilder var photoSearch: some View {
        if state.pictureModelInstalled || !state.visionModels.isEmpty {
            SettingSwitch("Search photos by what is in them", isOn: Binding(get: { state.describePhotos }, set: { state.describePhotos = $0 }))
        }
        if !state.pictureModelInstalled && (state.canSearchPhotos || state.readsByItself) {
            SettingRow(state.visionModels.isEmpty ? "Search photos by what is in them" : "Find photos by how they look") {
                if let p = state.pulls[OllamaClient.pictureModel] {
                    if let p { ProgressView(value: p).progressViewStyle(.sheafBar).frame(width: 90); Text("\(Int(p * 100))%").font(.note).monospacedDigit() }
                    else { ProgressView().controlSize(.small) }
                } else {
                    Button("Get It, \(Writer.size(AppState.sizeMB(of: OllamaClient.pictureModel) + state.ollamaMB))") { state.getPhotoSearch() }
                        .disabled(!(state.ollamaRunning || state.readsByItself) || state.settingUp || state.busy)
                        .help("One download. Then “a dog on the beach” finds the photo, whatever its name. Photos never leave this Mac.")
                }
            }
        }
        if let p = state.photoProgress, p.total > 0 {
            SettingRow("Looking at your photos") { Text("\(p.done) of \(p.total)").font(.note).monospacedDigit().foregroundStyle(Theme.soft) }
        } else if state.photosWaiting > 0 {
            SettingRow("\(state.photosWaiting) \(state.photosWaiting == 1 ? "photo" : "photos") not looked at yet") { Button("Look Now") { state.readPhotos() }.disabled(state.busy) }
        } else if state.oldSearchModelIsSpare {
            SettingRow("The earlier search model is not needed now") {
                Button("Remove It, \(OllamaClient.embedChoice.size)") { state.removeOldSearchModel() }
                    .help("Removes \(OllamaClient.defaultEmbedModel) from Ollama. Keep it if another app uses it.")
            }
        }
    }

    @Remembered("settings.advanced") private var advancedOpen = false
    @State private var editingLeftOut = false

    var body: some View {
        page.sheet(isPresented: $editingLeftOut) { LeftOutView(folders: state.store.leftOutFolders, types: state.store.leftOutTypes).environmentObject(state) }
    }

    private var page: some View {
        ScrollView {
            HStack(alignment: .top, spacing: Gap.section) {
                VStack(alignment: .leading, spacing: Gap.page) {
                    VStack(alignment: .leading, spacing: Gap.hair) {
                        Text("Settings").font(.pageTitle).tracking(-0.8).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                        Text("Your files never leave this Mac.").font(.line).foregroundStyle(Theme.soft)
                    }
                    // Only shown when something needs attention.
                    if state.needsOllama, !state.ollamaRunning {
                        HStack {
                            Text("Sheaf’s models are not running").font(.lineStrong)
                            Spacer()
                            Button("Start") { state.startOllama() }.buttonStyle(.sheafPrimary)
                        }
                        .foregroundStyle(Theme.markText).padding(Gap.inside).background(Theme.mark)
                    }
                    if state.offersApple, let t = state.chatTier {
                        HStack(spacing: Gap.inside) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Your Mac can name your files by itself").font(.lineStrong)
                                Text("Apple Intelligence can take over from Granite, which frees \(t.size).").font(.note)
                            }
                            Spacer()
                            Button("Keep Granite") { state.answerAppleOffer(false) }.buttonStyle(.plain).font(.noteStrong).underline()
                            Button("Use It") { state.answerAppleOffer(true) }.buttonStyle(.sheafPrimary)
                        }
                        .foregroundStyle(Theme.markText).padding(Gap.inside).background(Theme.mark)
                    }
                    SettingBlock("Reading") {
                        SettingSwitch("Read new files automatically", isOn: Binding(get: { state.watchFolders }, set: { state.watchFolders = $0 }))
                        SettingSwitch("Leave code, databases and logs alone", isOn: Binding(get: { state.skipCodeFiles }, set: { state.skipCodeFiles = $0; state.recheckFolders() }))
                        SettingRow("Leave out folders and file types") {
                            Text(state.leftOutSummary).font(.note).foregroundStyle(Theme.soft).lineLimit(1)
                            Button(state.leftOutSummary.isEmpty ? "Choose" : "Edit") { editingLeftOut = true }
                        }
                        photoSearch
                        if state.undescribedPhotos > 0 && !state.visionModels.isEmpty && !state.pictureModelInstalled {
                            SettingRow("\(state.undescribedPhotos) photos not described yet") { Button("Describe Them") { state.queueUndescribedPhotos() } }
                        }
                        SettingRow("Read everything again") { Button("Rescan") { state.rescanEverything() }.disabled(state.busy || state.roots.isEmpty) }
                    }
                    SettingBlock("Shortcuts") {
                        SettingSwitch("Show Sheaf in the menu bar", isOn: Binding(
                            get: { UserDefaults.standard.object(forKey: "showMenuBarIcon") as? Bool ?? true },
                            set: { UserDefaults.standard.set($0, forKey: "showMenuBarIcon"); state.objectWillChange.send(); MenuBarItem.shared.sync(state: state) }))
                        SettingSwitch("Quick panel from any app", isOn: Binding(get: { state.quickPanelShortcut }, set: { state.quickPanelShortcut = $0 }))
                        if state.quickPanelShortcut { ShortcutRecorder().padding(.vertical, 9); Rule() }
                    }
                    LearnedSettings()
                    UpdateSettings()
                    SettingBlock("Help") {
                        SettingRow("Replay the welcome") { Button("Show") { onboarded = false } }
                        SettingRow("Something wrong?") { Button("Report a Problem") { state.reportingProblem = true } }
                        if let url = SupportLinks.buyMeACoffee {
                            SettingRow("Sheaf is free") { Link("Buy Me a Coffee", destination: url) }
                        }
                    }
                    SettingBlock("Advanced") {
                        Button { withAnimation(Motion.quick) { advancedOpen.toggle() } } label: {
                            HStack {
                                Text("Models, collection size and database").foregroundStyle(Theme.soft)
                                Spacer()
                                SheafIcons.sized("chevron.down", 16).rotationEffect(.degrees(advancedOpen ? 180 : 0))
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Rule()
                        if advancedOpen { advanced }
                    }
                }
                .frame(maxWidth: 680, alignment: .leading)
                LookPicture(name: "sprig").frame(width: 188, height: 210)
                Spacer(minLength: 0)
            }
            .font(.line)
            .padding(.horizontal, Gap.page).padding(.top, Gap.panel).padding(.bottom, Gap.section)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .keepsPlace("settings")
        }
        .navigationTitle("Settings")
        .task { await state.refreshAI() }
    }
}

/// What Sheaf has learned from corrections, one line each, and a way to forget any of it.
struct LearnedSettings: View {
    @EnvironmentObject var state: AppState
    @State private var lessons: [Lesson] = []
    @State private var count = (recent: 0, before: 0)
    @State private var all = false

    var body: some View {
        SettingBlock("Learned") {
            if lessons.isEmpty {
                Text("Nothing yet. Move a file, rename one or open a search result a couple of times, and Sheaf remembers. It stays on this Mac.")
                    .foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true).padding(.vertical, 11)
                Rule()
            }
            ForEach(all ? lessons : Array(lessons.prefix(6))) { l in
                SettingRow(l.text) { Button("Forget") { try? state.store.forget(l); load() } }
            }
            if lessons.count > 6 {
                Button(all ? "Show fewer" : "Show all \(lessons.count)") { all.toggle() }.buttonStyle(.sheafLink).font(.lineStrong).padding(.vertical, 11)
            }
            if count.recent + count.before > 0 {
                SettingRow("Files you moved by hand") {
                    Text("\(count.recent) in the last 30 days, \(count.before) in the 30 before").font(.note).foregroundStyle(Theme.soft).monospacedDigit()
                }
            }
            if !lessons.isEmpty {
                SettingRow("Start again") {
                    Button("Forget Everything") {
                        Ask.run("Forget everything Sheaf has learned?", "Your files, collections and the files you placed by hand stay as they are.", confirm: "Forget", art: .sprig) {
                            try? state.store.forgetEverythingLearned(); load()
                        }
                    }
                }
            }
        }
        .task(id: state.clustersRevision) { load() }
    }

    private func load() {
        let store = state.store
        Task {
            let (l, c) = await Task.detached(priority: .userInitiated) { (store.lessons(), store.corrections()) }.value
            lessons = l; count = c
        }
    }
}

/// A group of settings: its name on the left, its rows on the right.
struct SettingBlock<Rows: View>: View {
    let title: String
    let rows: Rows
    init(_ title: String, @ViewBuilder rows: () -> Rows) { self.title = title; self.rows = rows() }
    var body: some View {
        HStack(alignment: .top, spacing: Gap.inside) {
            Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink).frame(width: 118, alignment: .leading).padding(.top, 11)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0) { rows }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// One setting with whatever changes it on the right.
struct SettingRow<Control: View>: View {
    let title: String
    let control: Control
    init(_ title: String, @ViewBuilder control: () -> Control) { self.title = title; self.control = control() }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Gap.inside) { Text(title); Spacer(minLength: Gap.small); control.buttonStyle(.sheafSecondary) }.frame(minHeight: 44)
            Rule()
        }
    }
}

struct SettingSwitch: View {
    let title: String
    @Binding var isOn: Bool
    init(_ title: String, isOn: Binding<Bool>) { self.title = title; self._isOn = isOn }
    var body: some View {
        SettingRow(title) { Toggle(title, isOn: $isOn).toggleStyle(.switch).labelsHidden() }
    }
}

/// Where people can support Sheaf. One place to change; opened in the browser, never inside the app,
/// and nothing about the person or their files goes with it.
enum SupportLinks {
    static let buyMeACoffeePage = "REPLACE_WITH_PAGE_NAME"
    static var buyMeACoffee: URL? {
        buyMeACoffeePage.hasPrefix("REPLACE") ? nil : URL(string: "https://buymeacoffee.com/" + buyMeACoffeePage)
    }
}
