import AppKit
import SwiftUI
import SheafCore

/// Developer aid: `Sheaf --look <dir>` draws screens and panels of the sample library to PNG files, at the narrowest sizes they are
/// used at, in light and in dark. Nothing appears on the screen, and the person's own library is not opened.
@MainActor
enum LookBook {
    static func run(to path: String) -> Never {
        let dir = URL(fileURLWithPath: path, isDirectory: true), fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let db = fm.temporaryDirectory.appendingPathComponent("sheaf-look-\(getpid()).sqlite").path
        let sample = ProcessInfo.processInfo.environment["SHEAF_SAMPLE_DIR"] ?? "Resources/Sample"
        guard (try? fm.copyItem(atPath: sample + "/sample.sqlite", toPath: db)) != nil else { print("no sample library at \(sample)"); exit(1) }
        setenv("SHEAF_DB", db, 1); setenv("SHEAF_SHOT_SAMPLE", "1", 1)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            await draw(AppState(), to: dir)
            for ext in ["", "-wal", "-shm"] { try? fm.removeItem(atPath: db + ext) }
            exit(0)
        }
        app.run()
        exit(0)
    }

    private static func draw(_ state: AppState, to dir: URL) async {
        for _ in 0..<50 where state.files.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(1))
        state.showInspector = true
        let books = state.clusters.filter { !$0.label.isEmpty }.sorted { $0.memberIDs.count > $1.memberIDs.count }
        guard let book = books.first, let file = book.memberIDs.compactMap({ state.allFiles[$0] }).max(by: { $0.name.count < $1.name.count }) else { print("the sample is empty"); return }
        // A name with nothing to break at, as phones and programs give them.
        var awkward = file; awkward.name = "garden_club_picnic_empty_state_final_v2.webp"

        for dark in [false, true] {
            let mode = dark ? "dark" : "light"
            func shot<V: View>(_ name: String, _ w: CGFloat, _ h: CGFloat, wait: Double = 0.9, @ViewBuilder _ view: () -> V) async {
                await picture(view().environmentObject(state).tint(Theme.accent).focusEffectDisabled().frame(width: w, height: h).background(Theme.page),
                              size: NSSize(width: w, height: h), dark: dark, wait: wait, to: dir.appendingPathComponent("\(name)-\(mode).png"))
            }
            for w in [280, 340] as [CGFloat] { await shot("details-\(Int(w))", w, 620) { FileDetailView(file: awkward) } }
            await shot("card-file", 336, 330) { FileCard(ids: [file.id], done: {}) }
            await shot("card-collection", 336, 250) { BookCard(collection: book, actions: state.bookActions(book, here: .overview), done: {}) }
            // 900 is what the smallest window leaves beside the sidebar.
            state.selectedFileID = nil
            state.section = .groups; state.openBook = nil
            await shot("collections", 900, 700, wait: 2) { GroupsView() }
            state.openBook = book.id
            await shot("collection-open", 900, 760, wait: 2.5) { GroupsView() }
            if let two = books.first(where: { b in Set(b.memberIDs.compactMap { state.allFiles[$0]?.ext }).count >= 3 }) { state.openBook = two.id; state.divide(two, [], by: .type); state.selectedFileID = nil
                await shot("collection-divided", 1000, 900, wait: 2.5) { GroupsView() }
                state.divide(two, [], by: nil) }
            state.openBook = book.id
            state.divide(book, [], by: .type)
            state.selectedFileID = file.id
            await shot("collection-chapters", 900, 900, wait: 2.5) { GroupsView() }
            state.divide(book, [], by: nil)
            state.selectedFileID = file.id
            state.section = .library
            await shot("library", 900, 640, wait: 1.5) { LibraryView() }
            state.section = .people
            await shot("people", 900, 640, wait: 2.5) { PeopleView() }
            state.section = .radar
            await shot("radar", 900, 640, wait: 2) { RadarView() }
            state.section = .organise
            await shot("organise", 900, 640, wait: 2.5) { OrganiseView() }
            state.section = .overview
            await shot("overview", 900, 900, wait: 2.5) { OverviewView() }
            state.section = .settings
            await shot("life-areas", 760, 530, wait: 2) { LifeBrowser() }
        }
    }

    private static func picture<V: View>(_ view: V, size: NSSize, dark: Bool, wait: Double, to url: URL) async {
        let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        w.contentView = host
        w.orderBack(nil)            // far off every screen: only a window in the window list gets its views going
        try? await Task.sleep(for: .seconds(wait))
        host.layoutSubtreeIfNeeded()
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
        w.orderOut(nil); w.close()
    }
}
