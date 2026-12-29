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
        let place = fm.temporaryDirectory.appendingPathComponent("sheaf-look-\(getpid())", isDirectory: true)
        let db = SampleLibrary.prepare(in: place)
        guard fm.fileExists(atPath: db) else { print("no sample library"); exit(1) }
        // For this run only: nothing is written to the settings.
        UserDefaults.standard.setVolatileDomain(["onboarded": true, "hideNextSteps": true, "graphHintStep": 99, "compactSidebar": false], forName: UserDefaults.argumentDomain)
        setenv("SHEAF_DB", db, 1); setenv("SHEAF_SHOT_SAMPLE", "1", 1)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            if ProcessInfo.processInfo.environment["SHEAF_LOOK_README"] != nil { await readme(AppState(), to: dir) } else { await draw(AppState(), to: dir) }
            try? fm.removeItem(at: place)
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

    /// The pictures of the README: whole windows of the sample library, and three steps of setup.
    private static func readme(_ state: AppState, to dir: URL) async {
        for _ in 0..<50 where state.files.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(3))
        state.showInspector = true
        // The sample has no dates to come, and its copies are minutes old. Both are made up here, for the pictures.
        _ = try? state.store.db.run("UPDATE files SET ctime=ctime-3000000, mtime=mtime-3000000")
        for (file, line) in [("Untitled 3.txt", "Passport expires 14 Mar 2027."), ("Re_ geyser.txt", "Warranty expires 30 Jun 2027."),
                             ("car service.txt", "Insurance policy renews 5 Dec 2026."), ("book notes.txt", "Library card expires 10 Nov 2026.")] {
            _ = try? state.store.db.run("UPDATE chunks SET text=text||' '||? WHERE id=(SELECT max(c.id) FROM chunks c JOIN files f ON f.id=c.file_id WHERE f.name=?)", [.text(line), .text(file)])
        }
        state.reload()
        func window(_ name: String, wait: Double = 3) async {
            await picture(RootView().environmentObject(state).tint(Theme.accent).focusEffectDisabled().frame(width: 1280, height: 800),
                          size: NSSize(width: 1280, height: 800), dark: false, wait: wait, to: dir.appendingPathComponent("\(name).png"))
        }
        let rental = state.clusters.first { $0.label.contains("Rental") }
        for (section, name) in [(Section.overview, "overview"), (.groups, "collections"), (.people, "people"), (.organise, "organise"), (.graph, "graph"), (.library, "library"), (.radar, "radar")] {
            state.selectedFileID = nil
            state.section = section
            if section == .groups, let rental { state.openBook = rental.id }
            await window(name, wait: section == .graph || section == .organise ? 6 : 3)
        }
        if let rental { state.openCanvas = rental.id; state.section = .canvas; await window("canvas", wait: 6) }
        state.section = .search; state.query = "when does my flight leave"; state.runSearch()
        await window("search", wait: 6)
        // Setup, as it is on a Mac that has the small model and is about to finish.
        state.query = ""
        state.installedModels = [state.embedModel]; state.ollamaRunning = true
        UserDefaults.standard.setVolatileDomain(["onboarded": false], forName: UserDefaults.argumentDomain)
        for (step, name) in [(OnboardingView.Step.folder, "start-folder"), (.found, "start-found"), (.gathering, "start-gather"), (.books, "start-books")] {
            if step == .gathering { state.busy = true; state.status = "Naming collections: 5 of 6"; state.progress = 0.8 }
            await picture(OnboardingView(start: step).environmentObject(state).progressViewStyle(.sheafRing), size: NSSize(width: 840, height: 480), dark: false,
                          wait: 6, to: dir.appendingPathComponent("\(name).png"))
            state.busy = false; state.progress = nil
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
