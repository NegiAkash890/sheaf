import SwiftUI
import SheafCore

struct ModelsView: View {
    @EnvironmentObject var state: AppState
    @AppStorage("onboarded") private var onboarded = true

    var chatChoices: [String] { state.installedModels.filter { !$0.contains("embed") } }
    var embedChoices: [String] { state.installedModels.filter { $0.contains("embed") } }
    @State private var other = ""
    /// One model of the person's own choosing, on top of the two Sheaf needs.
    @AppStorage("customModel") private var customModel = ""

    /// Only the models Sheaf needs and does not have yet. Nothing else is offered.
    var missingRequired: [ModelChoice] {
        [OllamaClient.embedChoices[0]].filter { !OllamaClient.has($0.name, in: state.installedModels) }
    }
    var customInstalled: Bool { OllamaClient.has(customModel, in: state.installedModels) }

    @ViewBuilder var customModelRow: some View {
        if customModel.isEmpty {
            HStack {
                TextField("Your own model", text: $other, prompt: Text("Any Ollama model name, e.g. qwen2.5:3b")).textFieldStyle(.roundedBorder)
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
                        .font(.callout).foregroundStyle(.secondary)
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
        LabeledContent("Writing model size") { TierPicker(immediate: true) }
        Picker("Search model", selection: Binding(get: { state.embedModel }, set: { state.setEmbedModel($0) })) {
            if !embedChoices.contains(where: { $0.hasPrefix(state.embedModel) }) { Text("\(state.embedModel) (not installed)").tag(state.embedModel) }
            ForEach(embedChoices, id: \.self) { Text($0).tag($0.replacingOccurrences(of: ":latest", with: "")) }
        }
        Picker("Writing model", selection: Binding(get: { state.chatModel }, set: { state.setChatModel($0) })) {
            if !chatChoices.contains(state.chatModel) { Text("\(state.chatModel) (not installed)").tag(state.chatModel) }
            ForEach(chatChoices, id: \.self) { Text($0).tag($0) }
        }
        if state.visionModels.count > 1, let current = state.visionModel {
            Picker("Photo model", selection: Binding(get: { current }, set: { state.setVisionModel($0) })) {
                ForEach(state.visionModels, id: \.self) { Text($0).tag($0) }
            }
        }
        if state.ollamaRunning {
            ForEach(missingRequired) { m in ModelRow(model: m) }
            customModelRow
        }
        if let e = state.pullError { Text(e).font(.callout).foregroundStyle(.orange) }
        Picker("Collections", selection: Binding(get: { state.collectionDetail }, set: { state.collectionDetail = $0 })) {
            Text("Fewer, larger").tag("broad")
            Text("More, smaller").tag("detailed")
        }
        HStack { Text("Sort the collections again"); Spacer()
            Button("Regroup") { state.regroup() }.disabled(state.busy || state.files.isEmpty) }
        Toggle("Summarise every file (slower)", isOn: Binding(get: { state.summariseEverything }, set: { state.summariseEverything = $0 }))
        Toggle("Look inside software projects", isOn: Binding(get: { state.lookInsideProjects }, set: { state.lookInsideProjects = $0 }))
        LabeledContent("Database") { Text(ProcessInfo.processInfo.environment["SHEAF_DB"] ?? Store.defaultPath()).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(1).truncationMode(.middle) }
    }

    @State private var advancedOpen = false

    var body: some View {
        Form {
            // Only shown when something needs attention.
            if !state.ollamaRunning {
                SwiftUI.Section {
                    HStack {
                        Label("Sheaf's models are not running", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Spacer()
                        Button("Start") { state.startOllama() }.buttonStyle(.sheafPrimary).controlSize(.small)
                    }
                }
            }
            SwiftUI.Section("Reading") {
                Toggle("Read new files automatically", isOn: Binding(get: { state.watchFolders }, set: { state.watchFolders = $0 }))
                Toggle("Leave code files alone", isOn: Binding(get: { state.skipCodeFiles }, set: { state.skipCodeFiles = $0; state.understand() }))
                Toggle("Search photos by what is in them", isOn: Binding(get: { state.describePhotos }, set: { state.describePhotos = $0 }))
                    .disabled(state.visionModels.isEmpty)
                if state.undescribedPhotos > 0 && !state.visionModels.isEmpty {
                    HStack {
                        Text("\(state.undescribedPhotos) photos not described yet").foregroundStyle(.secondary)
                        Spacer()
                        Button("Describe Them") { state.queueUndescribedPhotos() }
                    }
                }
                HStack { Text("Read everything again"); Spacer()
                    Button("Rescan") { state.rescanEverything() }.disabled(state.busy || state.roots.isEmpty) }
            }
            SwiftUI.Section("Shortcuts") {
                Toggle("Show Sheaf in the menu bar", isOn: Binding(
                    get: { UserDefaults.standard.object(forKey: "showMenuBarIcon") as? Bool ?? true },
                    set: { UserDefaults.standard.set($0, forKey: "showMenuBarIcon"); state.objectWillChange.send(); MenuBarItem.shared.sync(state: state) }))
                Toggle("Quick panel from any app", isOn: Binding(get: { state.quickPanelShortcut }, set: { state.quickPanelShortcut = $0 }))
                if state.quickPanelShortcut { ShortcutRecorder() }
            }
            UpdateSettings()
            SwiftUI.Section("Help") {
                HStack { Text("Replay the welcome"); Spacer(); Button("Show") { onboarded = false } }
                HStack { Text("Something wrong?"); Spacer(); Button("Report a Problem") { state.reportingProblem = true } }
                if let url = SupportLinks.buyMeACoffee {
                    HStack { Text("Sheaf is free"); Spacer(); Link("Buy Me a Coffee", destination: url).buttonStyle(.sheafSecondary) }
                }
            }
            SwiftUI.Section {
                DisclosureGroup("Advanced", isExpanded: $advancedOpen) { advanced }
            } footer: {
                Text("Your files never leave this Mac.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .task { await state.refreshAI() }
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
