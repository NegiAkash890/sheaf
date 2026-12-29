import SwiftUI
import SheafCore

/// One model in a list: what it is, and Download / progress / Installed.
struct ModelRow: View {
    @EnvironmentObject var state: AppState
    let model: ModelChoice
    var useWhenDone = false

    var installed: Bool { OllamaClient.has(model.name, in: state.installedModels) }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(model.title).fontWeight(.medium)
                    Text("\(model.size) · \(model.licence)").font(.caption).foregroundStyle(.secondary)
                }
                Text(model.note).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if let p = state.pulls[model.name] {
                if let p { ProgressView(value: p).progressViewStyle(.sheafBar).frame(width: 90); Text("\(Int(p * 100))%").font(.caption).monospacedDigit().frame(width: 34, alignment: .trailing) }
                else { ProgressView().controlSize(.small) }
            } else if installed {
                Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent).font(.callout)
            } else {
                Button("Download") { state.download([model.name], useChat: useWhenDone ? model.name : nil) }.buttonStyle(.sheafSecondary).controlSize(.small)
            }
        }
    }
}

/// Bigger (Recommended) or Light (Quicker). In setup it records the choice; in Settings it switches now,
/// downloading the size first if it is not on this Mac.
struct TierPicker: View {
    @EnvironmentObject var state: AppState
    var immediate = false

    func selected(_ t: ModelTier) -> Bool { immediate ? state.chatTier == t : state.wantedTier == t }

    var body: some View {
        VStack(spacing: 8) {
            ForEach(ModelTier.allCases) { t in
                let busy = state.pulls[t.model] != nil
                Button {
                    if immediate { state.chooseTier(t) } else { state.wantedTier = t }
                } label: {
                    HStack(spacing: 10) {
                        SIcon(selected(t) ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(selected(t) ? Theme.accent : .secondary).font(.title3)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(t.label).fontWeight(.medium)
                                Text(t.size).font(.caption).foregroundStyle(.secondary)
                            }
                            Text(t.note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        if let entry = state.pulls[t.model] {
                            if let f = entry { ProgressView(value: f).progressViewStyle(.sheafBar).frame(width: 80) } else { ProgressView().controlSize(.small) }
                        } else if immediate, OllamaClient.has(t.model, in: state.installedModels) {
                            SIcon("checkmark.circle.fill").foregroundStyle(Theme.accent)
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 5).stroke(selected(t) ? Theme.accent : Color.secondary.opacity(0.25), lineWidth: selected(t) ? 1.5 : 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(state.settingUp || (busy && immediate))
            }
        }
    }
}

/// Apple's own model as the writing model, on Macs that can have it. Nothing to download.
struct AppleModelRow: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        let now = state.appleState, chosen = state.chatModel == AppleModel.name
        if now != .needsNewerMacOS && now != .notOnThisMac {
            Button { state.setChatModel(AppleModel.name) } label: {
                HStack(spacing: 10) {
                    SIcon(chosen ? "largecircle.fill.circle" : "circle").foregroundStyle(chosen ? Theme.accent : .secondary).font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(AppleModel.title).fontWeight(.medium)
                            Text("No download").font(.caption).foregroundStyle(.secondary)
                        }
                        Text(now == .ready ? "The model that comes with macOS. Quick, and nothing extra in memory from Sheaf." : now.advice)
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 5).stroke(chosen ? Theme.accent : Color.secondary.opacity(0.25), lineWidth: chosen ? 1.5 : 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(now != .ready || state.settingUp)
        }
    }
}

/// First-run setup: the local model server, then the two models Sheaf needs.
struct SetupView: View {
    @EnvironmentObject var state: AppState
    @State private var choice = OllamaClient.recommendedChatModel

    var embedReady: Bool { OllamaClient.has(state.embedModel, in: state.installedModels) }
    var chatReady: Bool { OllamaClient.has(choice, in: state.installedModels) }
    var downloading: Bool { !state.pulls.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Set up Sheaf").font(.title2).bold()
                Text("Models run on this Mac. One download, then Sheaf works offline.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            GroupBox {
                HStack(spacing: 10) {
                    SIcon(state.ollamaRunning ? "checkmark.circle.fill" : "1.circle").foregroundStyle(state.ollamaRunning ? Theme.accent : Color.secondary).font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ollama, the local model runner").fontWeight(.medium)
                        Text(state.ollamaRunning ? "Running on this Mac." : "Free and open source. Choose Install Ollama, or install it yourself and choose Check Again.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !state.ollamaRunning {
                        Button("Install Ollama") { state.installOllama() }.disabled({ if case .working = state.ollamaInstall { return true } else { return false } }())
                        Button("Start") { state.startOllama() }
                        Button("Check Again") { Task { await state.refreshAI() } }
                    }
                }
                .padding(4)
            }

            if !state.ollamaRunning {
                VStack(alignment: .leading, spacing: 6) {
                    switch state.ollamaInstall {
                    case .working(let message, let fraction):
                        if let f = fraction { ProgressView(value: f).progressViewStyle(.sheafBar) } else { ProgressView().controlSize(.small) }
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    case .failed(let error):
                        Text(error).font(.callout).foregroundStyle(Theme.rustText)
                    case .idle:
                        EmptyView()
                    }
                    if let n = state.setupNote { Text(n).font(.callout).foregroundStyle(.secondary) }
                    Text("Install Ollama downloads about 185 MB once from github.com/ollama/ollama and keeps it inside Sheaf. This is the only time Sheaf uses the internet. Prefer Terminal? Run  brew install ollama.")
                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        SIcon(embedReady && chatReady ? "checkmark.circle.fill" : "2.circle")
                            .foregroundStyle(embedReady && chatReady ? Theme.accent : Color.secondary).font(.title3)
                        Text("Models").fontWeight(.medium)
                    }
                    ModelRow(model: state.embedModel == OllamaClient.pictureModel ? OllamaClient.pictureChoice : OllamaClient.embedChoice)
                    Divider()
                    Text("Writing model").font(.callout).foregroundStyle(.secondary)
                    Picker("", selection: $choice) {
                        ForEach(OllamaClient.chatChoices) { m in
                            let ready = OllamaClient.has(m.name, in: state.installedModels)
                            Text("\(m.title)  ·  \(m.size)\(m.name == OllamaClient.recommendedChatModel ? "  ·  Recommended" : "")\(ready ? "  ·  Installed" : "")").tag(m.name)
                        }
                    }
                    .pickerStyle(.radioGroup).labelsHidden().disabled(downloading)
                    if let m = OllamaClient.chatChoices.first(where: { $0.name == choice }) {
                        Text("\(m.note) Licence: \(m.licence).").font(.callout).foregroundStyle(.secondary)
                        if let p = state.pulls[m.name] {
                            HStack { if let p { ProgressView(value: p).progressViewStyle(.sheafBar); Text("\(Int(p * 100))%").font(.caption).monospacedDigit() } else { ProgressView().controlSize(.small); Text("Starting").font(.caption) } }
                        }
                    }
                    if let e = state.pullError { Text(e).font(.callout).foregroundStyle(Theme.rustText) }
                }
                .padding(4)
            }
            .disabled(!state.ollamaRunning)
            .opacity(state.ollamaRunning ? 1 : 0.5)

            HStack {
                Text("Downloads are done by Ollama. Your files never leave this Mac.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Not Now") { state.setupDismissed = true }
                if embedReady && chatReady {
                    Button("Done") { state.setChatModel(choice); state.setupDismissed = true }.buttonStyle(.sheafPrimary)
                } else {
                    Button(downloading ? "Downloading" : "Download") {
                        state.download([state.embedModel, choice].filter { !OllamaClient.has($0, in: state.installedModels) }, useChat: choice)
                    }
                    .buttonStyle(.sheafPrimary).disabled(!state.ollamaRunning || downloading)
                }
            }
        }
        .padding(22)
        .frame(width: 560)
    }
}
