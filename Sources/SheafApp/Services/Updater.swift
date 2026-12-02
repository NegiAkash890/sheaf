import Foundation
import SwiftUI
#if canImport(Sparkle)
import Sparkle
#endif

/// Optional, never forced. Sparkle only starts when the app bundle carries an update
/// feed URL and an EdDSA public key (set at release time). Development builds and
/// builds without those keys never contact any server.
@MainActor
final class Updater {
    static let shared = Updater()

    var isConfigured: Bool {
        #if canImport(Sparkle)
        let info = Bundle.main.infoDictionary ?? [:]
        return (info["SUFeedURL"] as? String)?.isEmpty == false && (info["SUPublicEDKey"] as? String)?.isEmpty == false
        #else
        return false
        #endif
    }

    #if canImport(Sparkle)
    private var controller: SPUStandardUpdaterController?
    private init() {
        guard isConfigured else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    }
    func check() { controller?.checkForUpdates(nil) }
    /// One short question, once. Sparkle's own prompt is switched off so this is the only one people see.
    func askOnce() {
        guard controller != nil, !UserDefaults.standard.bool(forKey: "updateAsked") else { return }
        UserDefaults.standard.set(true, forKey: "updateAsked")
        let a = NSAlert()
        a.messageText = "Check for updates automatically?"
        a.informativeText = "You can change this in Settings."
        a.addButton(withTitle: "Check Automatically")
        a.addButton(withTitle: "Not Now")
        if a.runModal() == .alertFirstButtonReturn { automaticallyChecks = true }
    }
    var automaticallyChecks: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
    }
    #else
    private init() {}
    func check() {}
    func askOnce() {}
    var automaticallyChecks: Bool { get { false } set {} }
    #endif
}

/// Settings row for updates. Shown only when this build carries an update feed, so development
/// builds never offer something that cannot work.
struct UpdateSettings: View {
    @State private var automatic = Updater.shared.automaticallyChecks
    var body: some View {
        if Updater.shared.isConfigured {
            SwiftUI.Section("Updates") {
                Toggle("Check for updates automatically", isOn: Binding(get: { automatic }, set: { automatic = $0; Updater.shared.automaticallyChecks = $0 }))
                HStack { Text("Look for one now"); Spacer(); Button("Check Now") { Updater.shared.check() } }
            }
        }
    }
}
