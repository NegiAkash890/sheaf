import AppKit
import SwiftUI
import SheafCore

/// Developer aid: `Sheaf --snapshot <dir>` renders the app's own window to PNG files
/// and exits. It captures only Sheaf's window contents, never the screen.
@MainActor
enum Snapshotter {
    /// Scrolls every screen, goes somewhere else and comes back, and writes down where the list is then. Numbers only, no names.
    static func checkPlaces(_ state: AppState, to file: URL) async {
        var out: [String] = []
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        /// The list with the most below its edge.
        func list() -> NSScrollView? {
            guard let root = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain })?.contentView else { return nil }
            var all: [NSScrollView] = []
            func walk(_ v: NSView) { if let sv = v as? NSScrollView, !sv.isHiddenOrHasHiddenAncestor, sv.bounds.width > 250 { all.append(sv) }; v.subviews.forEach(walk) }
            walk(root)
            return all.max { ($0.documentView?.frame.height ?? 0) - $0.bounds.height < ($1.documentView?.frame.height ?? 0) - $1.bounds.height }
        }
        func y() -> Int { Int(list()?.contentView.bounds.origin.y ?? -1) }
        func scroll(_ to: CGFloat) async {
            guard let sv = list(), let doc = sv.documentView else { return }
            for _ in 0..<6 {
                let most = doc.frame.height + sv.contentInsets.bottom - sv.contentView.bounds.height
                sv.contentView.scroll(to: CGPoint(x: 0, y: min(to, max(0, most)))); sv.reflectScrolledClipView(sv.contentView)
                await wait(0.12)
            }
        }
        func check(_ name: String, to: CGFloat = 640, away: () -> Void, back: () -> Void) async {
            await wait(1.2); await scroll(to)
            let was = y(), room = Int((list()?.documentView?.frame.height ?? 0) - (list()?.bounds.height ?? 0))
            away(); await wait(1.2); back(); await wait(1.6)
            let now = y()
            out.append("\(abs(now - was) <= 1 ? "kept" : "LOST")  \(name): \(was) before, \(now) after (can scroll \(room))")
        }
        let books = state.clusters.sorted { $0.memberIDs.count > $1.memberIDs.count }
        state.section = .groups
        if let c = books.first {
            await check("Collections, a book opened and closed", away: { state.openBook = c.id }, back: { state.stepUp { $0.openBook = nil } })
            await check("Collections, Back from a book", to: 1500, away: { state.openBook = c.id }, back: { state.goBack() })
            await check("Collections, to Library and here again", to: 900, away: { state.section = .library }, back: { state.section = .groups })
            state.openBook = c.id
            await check("Inside a book, to Radar and Back", to: 420, away: { state.section = .radar }, back: { state.goBack() })
            state.stepUp { $0.openBook = nil }; await wait(1); state.openBook = c.id; await wait(1.6)
            out.append("\(y() <= 0 ? "top " : "NOT AT THE TOP")  Inside a book, opened anew: \(y())")
        }
        // The library both ways. The way the person looks at it is put back at the end.
        let ways = UserDefaults.standard, asWas = ways.string(forKey: "libraryLayout")
        state.section = .library
        ways.set("folders", forKey: "libraryLayout"); await wait(1.5)
        if let tree = list()?.documentView as? NSOutlineView {
            for r in [0, 1, 2] where r < tree.numberOfRows { tree.expandItem(tree.item(atRow: r)) }
            await wait(0.5)
            let rows = tree.numberOfRows
            await check("Library as a list", to: 300, away: { state.section = .people }, back: { state.section = .library })
            let now = (list()?.documentView as? NSOutlineView)?.numberOfRows ?? -1
            out.append("\(now == rows ? "kept" : "LOST")  Library, open folders: \(rows) rows before, \(now) after")
        } else { out.append("Library as a list is a \(list().map { String(describing: type(of: $0.documentView!)) } ?? "nothing")") }
        ways.set("grid", forKey: "libraryLayout")
        await check("Library as cards", to: 300, away: { state.section = .people }, back: { state.section = .library })
        if let big = Dictionary(grouping: state.files.filter { !$0.missing }, by: { ($0.path as NSString).deletingLastPathComponent }).max(by: { $0.value.count < $1.value.count })?.key,
           !state.roots.contains(where: { $0.path == big }) {
            let top = y()
            state.openFolder = big; await wait(1.5)
            out.append("\(y() <= 0 ? "top " : "NOT AT THE TOP")  A folder opened anew: \(y())")
            await check("Inside a folder, to Radar and Back", to: 260, away: { state.section = .radar }, back: { state.goBack() })
            state.goBack(); await wait(1.5)
            out.append("\(abs(y() - top) <= 1 ? "kept" : "LOST")  Library after a folder, Back: \(top) before, \(y()) after")
        }
        if let asWas { ways.set(asWas, forKey: "libraryLayout") } else { ways.removeObject(forKey: "libraryLayout") }
        if let c = books.first { state.openCanvas = c.id; state.section = .canvas; await wait(3); await check("Canvas", to: 350, away: { state.section = .graph }, back: { state.section = .canvas }) }
        for s in [Section.people, .radar, .history, .overview, .settings, .organise] {
            state.section = s
            if s == .organise { for _ in 0..<40 where state.planOps.isEmpty { await wait(0.5) } }
            if s == .settings { LeftOff.shared.values["settings.advanced"] = true; state.section = .overview; await wait(0.5); state.section = .settings }
            await check(s.rawValue, to: 350, away: { state.section = .graph }, back: { state.section = s })
        }
        if let w = books.first(where: { $0.label.count > 3 })?.label.split(separator: " ").first {
            state.query = String(w); state.section = .search; state.runSearch()
            await check("Search", to: 350, away: { state.section = .history }, back: { state.goBack() })
        }
        try? out.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    static func runIfRequested(state: AppState) {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--snapshot"), i + 1 < a.count else { return }
        let dir = URL(fileURLWithPath: a[i + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        UserDefaults.standard.set(true, forKey: "onboarded")
        if ProcessInfo.processInfo.environment["SHEAF_SHOT_CLEAN"] != nil { UserDefaults.standard.set(true, forKey: "hideNextSteps") }
        if ProcessInfo.processInfo.environment["SHEAF_SHOT_SITE"] != nil { UserDefaults.standard.set(99, forKey: "graphHintStep") }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) { w.setContentSize(NSSize(width: Double(ProcessInfo.processInfo.environment["SHEAF_SHOT_WIDTH"] ?? "") ?? 1280, height: Double(ProcessInfo.processInfo.environment["SHEAF_SHOT_HEIGHT"] ?? "") ?? 800)); // Keep the whole window on the screen (the picture is of the window only).
                if let sc = NSScreen.main { var f = w.frame; let v = sc.visibleFrame; f.size.width = min(f.width, v.width); f.size.height = min(f.height, v.height); f.origin = NSPoint(x: v.minX, y: v.maxY - f.height); w.setFrame(f, display: true) }
                // It looks like the real app, so a stray click would change what is photographed.
                w.ignoresMouseEvents = true
                // The check of the lists runs behind whatever the person is doing.
                if ProcessInfo.processInfo.environment["SHEAF_SHOT_PLACES"] != nil { w.orderBack(nil) } else { NSApp.activate(ignoringOtherApps: true); w.orderFrontRegardless(); w.makeKey() } }
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if ProcessInfo.processInfo.environment["SHEAF_SHOT_LAYOUT"] != nil {
                // A file picked on one screen shows its details on the next: check the list still fits beside them.
                state.selectedFileID = state.files.first(where: { $0.status == .indexed })?.id ?? state.files.first?.id
                state.showInspector = true
                for s in [Section.groups, .library, .search, .graph, .groups] {
                    state.section = s
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    capture(to: dir.appendingPathComponent("layout-\(String(describing: s).lowercased())-\(s == .groups ? "a" : "b").png"))
                }
                NSApp.terminate(nil); return
            }
            if ProcessInfo.processInfo.environment["SHEAF_SHOT_MOVE"] != nil {
                // The places a file can go: while it is held, and when M was pressed. In a collection, then in Organise.
                @MainActor func shot(_ name: String) async {
                    try? await Task.sleep(nanoseconds: 1_600_000_000)
                    capture(to: dir.appendingPathComponent("move-\(name).png"))
                }
                let big = state.clusters.max { $0.memberIDs.count < $1.memberIDs.count }
                state.section = .groups
                if let big { state.openBook = big.id }
                await shot("0-collection")
                // A long name keeps its tools beside it, with the file details open and closed.
                if let big {
                    state.renameGroup(big.id, to: "city_cycling_challenge_7_0_problem_statements"); await shot("0-long")
                    state.selectedFileID = big.memberIDs.first; state.showInspector = true; await shot("0-long-details")
                    state.selectedFileID = nil
                }
                Moving.shared.show(big?.memberIDs.prefix(1).map(String.init).joined()); await shot("1-held")
                Moving.shared.show(big.map { "group:\($0.id)" }); await shot("2-book")
                Moving.shared.show(nil)
                Moving.shared.ask(Array(big?.memberIDs.prefix(3) ?? [])); await shot("3-asked")
                Moving.shared.close()
                state.section = .organise
                for _ in 0..<60 where state.planOps.isEmpty { try? await Task.sleep(nanoseconds: 500_000_000) }
                if let op = state.planOps.first {
                    state.selectedFileID = op.fileID
                    await shot("4-organise")
                    Moving.shared.show(String(op.id)); await shot("5-organise-held")
                    Moving.shared.show(nil); Moving.shared.ask([op.id]); await shot("6-organise-asked")
                }
                NSApp.terminate(nil); return
            }
            if ProcessInfo.processInfo.environment["SHEAF_SHOT_PLACES"] != nil {
                await checkPlaces(state, to: dir.appendingPathComponent("places.txt"))
                NSApp.terminate(nil); return
            }
            if let asked = ProcessInfo.processInfo.environment["SHEAF_SHOT_DISPATCH"] {
                // Dispatch before anything is typed, with one request, and with its folder made.
                @MainActor func shot(_ name: String, _ view: some View, light: Bool = false) async {
                    if light { NSApp.appearance = NSAppearance(named: .aqua) }
                    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 600), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
                    QuickPanel.dress(w)
                    w.contentView = QuickPanel.content(view.environmentObject(state).progressViewStyle(.sheafRing)); w.center(); w.orderFront(nil)
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    capture(window: w, to: dir.appendingPathComponent("dispatch-\(name).png"))
                    w.orderOut(nil)
                }
                await shot("1-empty", DispatchSheet(start: DispatchStart()))
                await shot("2-asked", DispatchSheet(start: DispatchStart(text: asked)))
                await shot("3-light", DispatchSheet(start: DispatchStart(text: asked)), light: true)
                await shot("4-files", DispatchSheet(start: DispatchStart(files: Array(state.files.prefix(3).map(\.id)))))
                if let made = try? DispatchFolder.make(state.files.prefix(4).map { .init(path: $0.path) }, name: "Visa Application", in: dir) {
                    await shot("5-made", DispatchDone(url: made, missing: ["Travel Insurance"]) {}.padding(Gap.panel).frame(width: 720, height: 600).background(Theme.page))
                }
                NSApp.terminate(nil); return
            }
            if let tag = ProcessInfo.processInfo.environment["SHEAF_SHOT_SETUP"] {
                // The two setup screens that depend on the Mac, as they are with nothing downloaded (see SHEAF_APPLE_STATE), then Settings.
                for step in [OnboardingView.Step.found, .gathering] {
                    state.installedModels = []; state.ollamaRunning = false
                    let h = QuickPanel.content(OnboardingView(start: step).environmentObject(state).progressViewStyle(.sheafRing))
                    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 840, height: 480), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
                    QuickPanel.dress(w)
                    w.contentView = h; w.center(); w.orderFront(nil)
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    capture(window: w, to: dir.appendingPathComponent("setup-\(tag)-\(step.rawValue).png"))
                    w.orderOut(nil)
                }
                // Better names: who can write them, a comparison half way, and what came of it. The files and names are made up.
                let made: [(String, String, String)] = [("DSC_0412.JPG", "Garden Club Picnic Photo", "Picnic In The Garden"), ("scan0031.pdf", "Rent Receipt June 2026", "Lakeview House Receipt"),
                                                        ("Untitled 3.txt", "Pottery Class Shopping List", "Clay And Glaze List"), ("doc-final-2.pdf", "Bicycle Service Invoice", "Service Invoice")]
                let choices = made.enumerated().compactMap { i, m in NameChoice(id: Int64(9001 + i), fileName: m.0, (.apple, m.1), (.bigger, m.2)) }
                let picks = Dictionary(uniqueKeysWithValues: choices.map { ($0.id, $0.id == 9002 ? Writer.bigger : .apple) })
                for (tag2, view) in [("choose", BetterNames {}), ("pick", BetterNames(page: .pick, choices: choices) {}), ("result", BetterNames(page: .result, choices: choices, picks: picks) {})] {
                    let h = QuickPanel.content(view.padding(Gap.page).frame(width: 560, height: 440).background(Theme.page).tint(Theme.accent).environmentObject(state).progressViewStyle(.sheafRing))
                    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 440), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
                    QuickPanel.dress(w)
                    w.contentView = h; w.center(); w.orderFront(nil)
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    capture(window: w, to: dir.appendingPathComponent("names-\(tag)-\(tag2).png"))
                    w.orderOut(nil)
                }
                state.section = .settings
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                state.installedModels = [state.chatModel, state.embedModel]; state.ollamaRunning = true
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                capture(to: dir.appendingPathComponent("setup-\(tag)-settings.png"))
                NSApp.terminate(nil); return
            }
            if let only = ProcessInfo.processInfo.environment["SHEAF_SHOT_ONLY"], let s = Section(rawValue: only) {
                // One screen only, then the same screen with its first item picked.
                state.section = s
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                capture(to: dir.appendingPathComponent("\(String(describing: s).lowercased()).png"))
                NotificationCenter.default.post(name: .sheafShotPickFirst, object: nil)
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                capture(to: dir.appendingPathComponent("\(String(describing: s).lowercased())-picked.png"))
                NotificationCenter.default.post(name: .sheafShotOpenFirst, object: nil)
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                for w in NSApp.windows.compactMap({ $0.attachedSheet }) { capture(window: w, to: dir.appendingPathComponent("\(String(describing: s).lowercased())-reader.png")) }
                NSApp.terminate(nil); return
            }
            for s in Section.allCases {
                state.section = s
                NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain })?.makeKey()
                if ProcessInfo.processInfo.environment["SHEAF_SHOT_SITE"] != nil { NSApp.keyWindow?.makeFirstResponder(nil) }
                if s == .graph { state.selectedFileID = nil; state.graphPath = [] }
                await state.prepareForSnapshot(s)
                try? await Task.sleep(nanoseconds: s == .graph || s == .overview ? 5_000_000_000 : 1_500_000_000)
                capture(to: dir.appendingPathComponent("\(String(describing: s).lowercased()).png"))
                if s == .graph {
                    // The same screen focused on the most connected file.
                    var degree: [Int64: Int] = [:]
                    for r in state.relationships { degree[r.a, default: 0] += 1; degree[r.b, default: 0] += 1 }
                    if let top = degree.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key {
                        if let big = state.clusters.max(by: { $0.memberIDs.count < $1.memberIDs.count }) {
                            state.graphPath = [.group(big.id)]
                            try? await Task.sleep(nanoseconds: 1_500_000_000)
                            capture(to: dir.appendingPathComponent("graph-group.png"))
                            state.graphPath = [.group(big.id), .files(big.id)]
                            try? await Task.sleep(nanoseconds: 1_500_000_000)
                            capture(to: dir.appendingPathComponent("graph-files.png"))
                        }
                        state.graphPath = [.file(top)]
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        capture(to: dir.appendingPathComponent("graph-focus.png"))
                        if let name = state.graphNames().files.max(by: { $0.value.count < $1.value.count })?.key {
                            state.graphPath = [.name(name)]
                            try? await Task.sleep(nanoseconds: 1_500_000_000)
                            capture(to: dir.appendingPathComponent("graph-name.png"))
                        }
                        state.graphPath = []
                    }
                }
            }
            if ProcessInfo.processInfo.environment["SHEAF_SHOT_SITE"] != nil {
                // Overview again, now that the window has settled (the first pass can catch it mid-resize).
                state.section = .library
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                state.section = .overview
                await state.prepareForSnapshot(.overview)
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if state.section != .overview { state.section = .overview; try? await Task.sleep(nanoseconds: 2_000_000_000) }
                capture(to: dir.appendingPathComponent("overview.png"))
            }
            // The progress panel, shown with a made-up step so it can be checked.
            state.section = .overview
            state.busy = true; state.status = "Reading 12 of 41: IMG_4831.jpg"; state.progress = 0.05
            try? await Task.sleep(nanoseconds: 400_000_000)
            state.progress = 0.3
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            capture(to: dir.appendingPathComponent("progress.png"))
            state.status = "Naming collections: 5 of 6"; state.progress = 0.9
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            capture(to: dir.appendingPathComponent("progress-late.png"))
            // An empty screen while Sheaf works: a fact instead of nothing.
            let shelf = state.clusters
            state.clusters = []; state.section = .groups
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            capture(to: dir.appendingPathComponent("working-collections.png"))
            state.clusters = shelf; state.section = .overview
            state.busy = false; state.progress = nil
            // The menu bar panel and its icon, rendered in a plain window so they can be checked.
            state.query = "flight ticket"; state.runSearch()
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            // The two right-click cards, each in a plain window.
            if let c = state.clusters.first(where: { !$0.label.isEmpty }), let f = c.memberIDs.first {
                for (name, card) in [("card-collection", AnyView(BookCard(collection: c, actions: state.bookActions(c, here: .overview), done: {}))),
                                     ("card-file", AnyView(FileCard(ids: [f], done: {})))] {
                    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 336, height: 260), styleMask: [.borderless], backing: .buffered, defer: false)
                    w.isReleasedWhenClosed = false
                    w.contentView = NSHostingView(rootView: card.environmentObject(state))
                    w.orderFrontRegardless()
                    try? await Task.sleep(nanoseconds: 900_000_000)
                    capture(window: w, to: dir.appendingPathComponent("\(name).png"))
                    w.close()
                }
            }
            // Each step of the first-run flow, in its own plain window.
            let noModels = ProcessInfo.processInfo.environment["SHEAF_SHOT_NOMODELS"] != nil
            for step in OnboardingView.Step.allCases {
                if noModels { state.installedModels = []; state.ollamaRunning = true }
                let h = QuickPanel.content(OnboardingView(start: step).environmentObject(state).progressViewStyle(.sheafRing))
                let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 840, height: 480), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
                QuickPanel.dress(w)
                w.contentView = h; w.center(); w.orderFront(nil)
                try? await Task.sleep(nanoseconds: step == .gathering ? 1_300_000_000 : 3_000_000_000)
                if let img = windowServerImage(w) {
                    try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("onboarding-\(step.rawValue).png"))
                }
                w.orderOut(nil)
            }
            if noModels { NSApp.terminate(nil); return }
            // The merge sheet in each of its modes, for two related groups and for the loose files.
            if state.clusters.count >= 2 {
                let pairs: [(String, Int64, Int64)] = [("groups", state.clusters[1].id, state.clusters[0].id),
                                                      ("unrelated", state.clusters[state.clusters.count - 1].id, state.clusters[0].id),
                                                      ("loose", -1, state.clusters[0].id),
                                                      ("ungroup", state.clusters[1].id, -1)]
                for (tag, a, b) in pairs {
                    for mode in MergeSheet.Mode.allCases where !(tag != "groups" && mode != .all) || tag == "loose" {
                        let h = QuickPanel.content(MergeSheet(from: a, to: b, start: mode).environmentObject(state).tint(Theme.accent))
                        let w = NSWindow(contentRect: NSRect(origin: .zero, size: h.fittingSize), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
                        QuickPanel.dress(w)
                        w.contentView = h; w.center(); w.orderFront(nil)
                        try? await Task.sleep(nanoseconds: 900_000_000)
                        w.setContentSize(h.fittingSize)
                        try? await Task.sleep(nanoseconds: 300_000_000)
                        if let img = windowServerImage(w) {
                            try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("merge-\(tag)-\(mode).png"))
                        }
                        w.orderOut(nil)
                    }
                }
            }
            // The pop-ups, each in a window of its own.
            @MainActor func popup<V: View>(_ name: String, _ view: V) async {
                let h = QuickPanel.content(view.environmentObject(state).tint(Theme.accent))
                let w = NSWindow(contentRect: NSRect(origin: .zero, size: h.fittingSize), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
                QuickPanel.dress(w)
                w.contentView = h; w.center(); w.orderFront(nil)
                try? await Task.sleep(nanoseconds: 900_000_000)
                if let img = windowServerImage(w) {
                    try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
                }
                w.orderOut(nil)
            }
            if let c = state.clusters.first {
                await popup("logo-picker", LogoPicker(collection: c) {})
                await popup("life-areas", LifeBrowser())
                await popup("popup-rename", CollectionNameDialog(collection: c))
                let some = c.memberIDs.prefix(5).compactMap { state.allFiles[$0] }
                if some.count > 4 {
                    await popup("popup-copies", CopiesSheet(collection: c, sets: [CopySet(files: Array(some[0..<3]), spare: [some[1].id, some[2].id]), CopySet(files: Array(some[3..<5]), spare: [])]))
                    await popup("popup-names", NamingSheet(start: NamingStart(files: some.map(\.id), label: c.label),
                                                           ideas: some.enumerated().map { NameIdea(id: $1.id, oldName: "Screenshot 2026-12-30 at 11.0\($0).31.png", name: ($1.name as NSString).deletingPathExtension, told: $0 != 3) }))
                }
                await popup("popup-new", CollectionNameDialog(collection: nil, files: Array(c.memberIDs.prefix(3))))
                let files = c.memberIDs.prefix(2).compactMap { state.allFiles[$0]?.path }
                await popup("popup-trash", SheafDialog("Move 2 files to the Trash?", message: "You can put them back with Put Back, from History, or from the Trash in Finder. Sheaf never deletes files outright.",
                                                       confirm: "Move to Trash", onConfirm: {}) { DialogArt.files(files).picture } extra: { EmptyView() })
                await popup("popup-message", SheafDialog("That didn’t work", message: "Something went wrong, so every change was undone. Nothing was moved.",
                                                         confirm: "OK", cancel: nil, onConfirm: {}) { DialogArt.sprig.picture } extra: { EmptyView() })
            }
            let host = QuickPanel.fitted(MenuBarPanel().environmentObject(state).environmentObject(state.typing).tint(Theme.accent).focusEffectDisabled())
            let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 420), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
            QuickPanel.dress(panel)
            panel.contentView = host
            panel.center(); panel.orderFront(nil)
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if let img = windowServerImage(panel) {
                try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("menubar-panel.png"))
            }
            // The same panel at rest, while reading, and the wide one the shortcut opens.
            state.query = ""
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if let img = windowServerImage(panel) { try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("menubar-rest.png")) }
            state.busy = true; state.status = "Reading 41 of 64: rent receipts.csv"; state.progress = 0.64
            try? await Task.sleep(nanoseconds: 900_000_000)
            if let img = windowServerImage(panel) { try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("menubar-reading.png")) }
            state.busy = false; state.progress = nil
            panel.orderOut(nil)
            state.query = "rent agreement"; state.runSearch()
            let wideHost = QuickPanel.fitted(MenuBarPanel(onDismiss: {}).environmentObject(state).environmentObject(state.typing).tint(Theme.accent).focusEffectDisabled())
            let widePanel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 440), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
            QuickPanel.dress(widePanel)
            widePanel.contentView = wideHost; widePanel.center(); widePanel.orderFront(nil)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if let img = windowServerImage(widePanel) { try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("quick-panel.png")) }
            state.query = ""
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if let img = windowServerImage(widePanel) { try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("quick-panel-rest.png")) }
            for (name, words) in [("quick-panel-at", "@"), ("quick-panel-actions", ">"), ("quick-panel-people", "> people "), ("quick-panel-open", "> open rent"), ("quick-panel-tips", "?"), ("quick-panel-at-goa", "@Goa Trip Planning hotel"), ("quick-panel-plain", "I want to search for pdfs")] {
                state.query = words
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if let img = windowServerImage(widePanel) { try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png")) }
            }
            state.query = ""
            let big = NSImage(size: NSSize(width: 144, height: 144), flipped: false) { r in
                NSColor.white.setFill(); r.fill()
                Theme.menuBarIcon.draw(in: r.insetBy(dx: 18, dy: 18)); return true
            }
            if let tiff = big.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("menubar-icon.png"))
            }
            NSApp.terminate(nil)
        }
    }

    /// Captures this app's own window through the window server (so translucent
    /// materials render properly). Falls back to an in-process render.
    static func windowServerImage(_ w: NSWindow) -> CGImage? {
        typealias Fn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let sym = dlsym(dlopen(nil, RTLD_NOW), "CGWindowListCreateImage") else { return nil }
        let fn = unsafeBitCast(sym, to: Fn.self)
        // options: this window only (1<<3); image: ignore framing (1<<0) | best resolution (1<<3)
        return fn(.null, 1 << 3, UInt32(w.windowNumber), (1 << 0) | (1 << 3))?.takeRetainedValue()
    }

    static func capture(window w: NSWindow, to url: URL) {
        if let img = windowServerImage(w), img.width > 200 {
            try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: url); return
        }
        guard let view = w.contentView?.superview ?? w.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
    static func capture(to url: URL) {
        if let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }), let img = windowServerImage(w), img.width > 200 {
            let rep = NSBitmapImageRep(cgImage: img)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
            return
        }
        guard let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }),
              let view = w.contentView?.superview ?? w.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

extension Notification.Name {
    static let sheafShotPickFirst = Notification.Name("sheafShotPickFirst")
    static let sheafShotOpenFirst = Notification.Name("sheafShotOpenFirst")
}

extension AppState {
    func prepareForSnapshot(_ s: Section) async {
        let site = ProcessInfo.processInfo.environment["SHEAF_SHOT_SITE"] != nil
        let demo = allFiles.values.filter { $0.status == .indexed }.sorted { $0.id < $1.id }
        switch s {
        case .overview:
            selectedFileID = nil
            if site { query = "" }
        case .graph, .canvas:
            selectedFileID = nil
            if site { query = "" }
        case .library, .groups:
            selectedFileID = demo.first { cluster(of: $0.id) != nil }?.id ?? demo.first?.id
            if site, s == .groups, let c = clusters.first(where: { $0.label.contains("Rental") }) { focusGroup = c.id }
            if site {
                // For the website: an empty search box and a file with a written summary.
                query = ""
                if let f = demo.first(where: { $0.name.hasPrefix("Cover letter Northwind") }) {
                    selectedFileID = f.id
                    deepen(f.id)
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    for _ in 0..<120 where deepening.contains(f.id) { try? await Task.sleep(nanoseconds: 1_000_000_000) }
                    selectedFileID = nil; selectedFileID = f.id
                } else {
                    // No row picked: the list stays at the top, with the folders in view.
                    selectedFileID = nil
                }
            }
        case .search:
            selectedFileID = nil
            query = CommandLine.arguments.last.flatMap { $0.hasPrefix("q=") ? String($0.dropFirst(2)) : nil } ?? "when does my flight leave"
            runSearch()
            try? await Task.sleep(nanoseconds: 2_500_000_000)
        case .organise:
            if site { query = "" }
            // Clearer names ask the model about every file (minutes); site shots show the plan as it stands.
            if !site { renameEnabled = true }
            propose()
            if site { for _ in 0..<180 where planOps.isEmpty { try? await Task.sleep(nanoseconds: 1_000_000_000) } }
        case .history, .settings, .ask, .people, .radar:
            // Only the model list is needed for these screens. A full refresh can start re-reading the
            // whole library for a changed embedding model, which held the run here until it was killed.
            let done = SnapshotFlag()
            Task { await self.refreshAI(reconcile: false); done.set = true }
            for _ in 0..<60 where !done.set { try? await Task.sleep(nanoseconds: 100_000_000) }
        }
    }
}

@MainActor private final class SnapshotFlag { var set = false }
