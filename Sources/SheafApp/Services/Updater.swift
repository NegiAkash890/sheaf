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
    /// Not on the first day: someone who just met Sheaf has files to look at first.
    func askOnce() {
        let day = "firstOpened", now = Date().timeIntervalSince1970
        if UserDefaults.standard.double(forKey: day) == 0 { UserDefaults.standard.set(now, forKey: day) }
        guard now - UserDefaults.standard.double(forKey: day) > 86_400 else { return }
        guard controller != nil, !UserDefaults.standard.bool(forKey: "updateAsked") else { return }
        UserDefaults.standard.set(true, forKey: "updateAsked")
        Ask.later { [weak self] in
            Ask.run("Check for updates automatically?", "Sheaf looks for a new version now and then. You can change this in Settings.",
                       confirm: "Check Automatically", cancel: "Not Now", art: .wheat) { self?.automaticallyChecks = true }
        }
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
            SettingBlock("Updates") {
                SettingSwitch("Check for updates automatically", isOn: Binding(get: { automatic }, set: { automatic = $0; Updater.shared.automaticallyChecks = $0 }))
                SettingRow("Look for one now") { Button("Check Now") { Updater.shared.check() } }
            }
        }
    }
}
