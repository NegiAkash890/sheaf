import SwiftUI
import AppKit
import SheafCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // Layout saved by earlier builds could restore a sidebar as wide as the window.
        // Forget saved split and window layout once per layout revision.
        let d = UserDefaults.standard
        // In Sheaf the scroll ribbon shows only while scrolling, whatever the Mac's own setting is.
        d.set("WhenScrolling", forKey: "AppleShowScrollBars")
        if d.integer(forKey: "layoutRevision") < 2 {
            for k in d.dictionaryRepresentation().keys where k.hasPrefix("NSSplitView") || k.hasPrefix("NSWindow Frame") || k.contains("NavigationSplitView") {
                d.removeObject(forKey: k)
            }
            d.set(2, forKey: "layoutRevision")
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        // For checking both looks without changing the whole Mac: SHEAF_APPEARANCE=light or dark.
        switch ProcessInfo.processInfo.environment["SHEAF_APPEARANCE"] {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        NSApp.activate(ignoringOtherApps: true)
    }
    // Closing the window leaves Sheaf in the menu bar when its icon is shown there.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        UserDefaults.standard.object(forKey: "showMenuBarIcon") as? Bool == false
    }
}

@main @MainActor
enum Start {
    static func main() {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--look"), i + 1 < a.count { LookBook.run(to: a[i + 1]) }
        SheafApp.main()
    }
}

struct SheafApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var state = AppState()
    @AppStorage("showMenuBarIcon") private var showMenuBarIcon = true

    var body: some Scene {
        Window("Sheaf", id: "main") {
            RootView()
                .environmentObject(state)
                .focusEffectDisabled()   // no blue focus rings anywhere: Sheaf is used with the pointer and shortcuts
                .frame(minWidth: 1120, minHeight: 640)
                .onAppear { state.didAppear() }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates") { Updater.shared.check() }.disabled(!Updater.shared.isConfigured)
            }
            CommandGroup(replacing: .textEditing) {
                Button("Find") { state.searchTick &+= 1 }.keyboardShortcut("f", modifiers: .command)
            }
            CommandGroup(after: .sidebar) {
                Button(state.showInspector ? "Hide Details" : "Show Details") { state.toggleInspector() }
                    .keyboardShortcut("i", modifiers: [.command, .option])
            }
            CommandGroup(replacing: .help) {
                OpenSampleButton()
                Button("Report a Problem") { state.reportingProblem = true }
                Button("Sheaf on GitHub") { NSWorkspace.shared.open(URL(string: ProblemReport.repo)!) }
            }
            CommandGroup(replacing: .newItem) {
                Button("Add Folder") { state.addFolder() }.keyboardShortcut("o")
                Button("Dispatch") { state.dispatch() }.keyboardShortcut("d", modifiers: [.command, .shift]).disabled(state.files.isEmpty)
                Button("Rescan Everything") { state.rescanEverything() }.keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }

        Window("Sheaf Demo", id: "sample") { SampleWindow() }
            .windowStyle(.hiddenTitleBar)
            .defaultSize(width: 1180, height: 760)
    }
}
