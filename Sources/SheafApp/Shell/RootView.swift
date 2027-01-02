import SwiftUI
import QuickLook
import SheafCore

struct RootView: View {
    @EnvironmentObject var state: AppState
    /// True for a few seconds after a real read has finished, while the tied sheaf is shown.
    @State private var gathered = false
    @State private var workBegan = Date.distantPast
    @Environment(\.openWindow) private var openWindow
    /// The sidebar can shrink to a rail of icons instead of disappearing.
    @AppStorage("compactSidebar") private var compactSidebar = false
    /// False until the first-run flow is finished or skipped; Settings can set it back.
    @AppStorage("onboarded") private var onboarded = false

    @Namespace private var sidebarPill
    /// The collections you made or named, for the shelf in the sidebar.
    @State private var mine: [Cluster] = []
    @State private var allMine = false
    @Environment(\.colorScheme) private var look

    var body: some View {
        // One flat window: the sidebar runs edge to edge from the top to the bottom, and meets the page in a straight line.
        HStack(spacing: 0) {
            sidebar.frame(width: compactSidebar ? 84 : 212)   // 84: room around the window buttons
            VStack(spacing: 0) {
                topBar.zIndex(1)      // the list under the search field lies over the page
                if let tx = state.interrupted.first {
                    Banner(icon: "exclamationmark.triangle.fill", tint: Theme.rustText,
                           text: "Organising stopped partway. Some files were moved and some were not.",
                           action: "Put Everything Back") { state.rollback(tx) }
                }
                if state.crashToReport != nil && !state.isSample {
                    HStack(spacing: 10) {
                        SIcon("exclamationmark.bubble.fill").foregroundStyle(Theme.rustText)
                        Text("Sheaf quit unexpectedly last time. Reporting it helps fix it.").font(.note)
                        Spacer()
                        Button("Report") { state.reportingProblem = true }.buttonStyle(.sheafSecondary).controlSize(.small)
                        Button("Dismiss") { ProblemReport.markSeen(state.crashToReport); state.crashToReport = nil }
                            .buttonStyle(.sheafLink).controlSize(.small)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Theme.mark.opacity(0.35))
                }
                if let n = state.undoNote {
                    HStack(spacing: 10) {
                        SIcon("arrow.uturn.backward.circle.fill").foregroundStyle(Theme.link)
                        Text(n.text).font(.note).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button(n.action) { state.runUndo() }.buttonStyle(.sheafSecondary).controlSize(.small)
                        Button { state.undoNote = nil } label: { SIcon("xmark") }.buttonStyle(.plain).foregroundStyle(Theme.soft)
                            .help("Dismiss. It stays in History, where it can still be undone.")
                    }
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Theme.accent.opacity(0.1))
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
                if state.shortcutTip {
                    HStack(spacing: 10) {
                        SIcon("checkmark.circle.fill").foregroundStyle(Theme.link)
                        Text("Found it. Next time, press \(state.quickShortcutLabel) in any app to search from there.").font(.note)
                        Spacer()
                        Button("Try It") { state.shortcutTip = false; QuickPanel.shared.toggle(state: state) }.buttonStyle(.sheafSecondary).controlSize(.small)
                        Button { state.shortcutTip = false } label: { SIcon("xmark") }.buttonStyle(.plain).foregroundStyle(Theme.soft)
                            .help("Dismiss").accessibilityLabel("Dismiss")
                    }
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Theme.accent.opacity(0.1))
                }
                Group {
                    switch state.section {
                    case .overview: OverviewView()
                    case .library: LibraryView()
                    case .search: SearchView()
                    case .groups: GroupsView()
                    case .graph: GraphView()
                    case .canvas: CanvasView()
                    case .ask: AskView()
                    case .people: PeopleView()
                    case .radar: RadarView()
                    case .organise: OrganiseView()
                    case .history: HistoryView()
                    case .settings: ModelsView()
                    }
                }
                .id(state.section)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
                .overlay(alignment: .bottomTrailing) {
                    if onboarded && (state.busy || gathered || state.settingUp || state.fetching != nil || (state.setupError != nil && !state.searchReady)) {
                        VStack(alignment: .trailing, spacing: 8) {
                            if !state.busy && (state.settingUp || state.fetching != nil || (state.setupError != nil && !state.searchReady)) { SetupPill() }
                            if state.busy || gathered { ProgressPanel(done: gathered && !state.busy) }
                        }
                        .padding(14).transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.easeOut(duration: 0.2), value: state.busy || gathered)
                .overlay { MoveTrayHost() }
                .onChange(of: state.busy) { _, busy in
                    if busy { workBegan = Date(); gathered = false; return }
                    // A real read ends with the sheaf tied for a moment. A quick check, or one you stopped, just goes away.
                    guard Date().timeIntervalSince(workBegan) > 8, !state.stopped, !state.clusters.isEmpty else { return }
                    gathered = true
                    Task { try? await Task.sleep(for: .seconds(5)); if !state.busy { gathered = false } }
                }
                .animation(.easeOut(duration: 0.2), value: state.undoNote?.id)
                Rule()
                HStack(spacing: 8) {
                    // While files are being read, the card just above says how far it is; once is enough.
                    if !state.busy && !gathered { StatusLine() }
                    Spacer()
                    HStack(spacing: 6) {
                        if [Section.library, .search, .groups, .people, .organise].contains(state.section) { ShortcutHint(guide: .preview) }
                        if [Section.groups, .organise].contains(state.section) { ShortcutHint(guide: .move) }
                        ShortcutHint(guide: .search)
                        if state.quickPanelShortcut && !state.shortcutTaken { ShortcutHint(guide: .panel) }
                        ShortcutHint(guide: .collection)
                        ShortcutHint(guide: .jump)
                        ShortcutHint(guide: .tips)
                    }
                    .fixedSize()
                    .font(.note).foregroundStyle(Theme.soft)
                }
                .padding(.horizontal, Gap.page).padding(.vertical, 7)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.page)
        }
        .ignoresSafeArea(.container, edges: .top)   // the window has no title bar of its own to keep clear of
        // Leaving the results clears the search, so the field never shows a stale word.
        .onChange(of: state.section) { _, s in if s != .search && !state.query.isEmpty { state.query = "" } }
        .background(WindowTweaks().frame(width: 0, height: 0))
        .tint(Theme.accent)
        .progressViewStyle(.sheafRing)
        .quickLookPreview($state.previewURL)
        .task { if state.aiChecked { await state.refreshAI() } }       // at launch AppState asks by itself
        .task(id: onboarded) { if onboarded { try? await Task.sleep(for: .seconds(5)); Updater.shared.askOnce() } }
        .sheet(isPresented: $state.choosingNames) { BetterNamesSheet().environmentObject(state).progressViewStyle(.sheafRing) }
        .sheet(item: $state.dispatching) { DispatchSheet(start: $0).environmentObject(state).progressViewStyle(.sheafRing) }
        .sheet(item: $state.copying) { CopiesSheet(collection: $0).environmentObject(state).progressViewStyle(.sheafRing) }
        .sheet(item: $state.naming) { NamingSheet(start: $0).environmentObject(state).progressViewStyle(.sheafRing) }
        .sheet(item: $state.pdfJump) { PDFJumpView(jump: $0).environmentObject(state) }
        .background {
            Button("Undo Last Collection Change") { if let id = state.undoableEditID { state.undoEdit(id) } }
                .keyboardShortcut("z", modifiers: .command).opacity(0).frame(width: 0, height: 0)
                .disabled(state.undoableEditID == nil)
        }
        .sheet(isPresented: $state.reportingProblem, onDismiss: { state.crashToReport = ProblemReport.newCrash() }) {
            ReportProblemSheet(crash: state.crashToReport ?? ProblemReport.crashReports().first.flatMap {
                Date().timeIntervalSince(ProblemReport.modified($0)) < 7 * 86_400 ? $0 : nil }).environmentObject(state)
        }
        .sheet(isPresented: Binding(get: { !onboarded || (state.needsSetup && !state.setupDismissed) },
                                    set: { if !$0 { state.setupDismissed = true; onboarded = true } })) {
            OnboardingView().environmentObject(state).tint(Theme.accent).progressViewStyle(.sheafRing)
        }
        // Space (Quick Look) is handled in AppState with a key monitor, so it works whichever control has focus.
        .onAppear {
            state.openMainWindow = { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
            if !state.isSample { MenuBarItem.shared.sync(state: state) }
        }
        .onChange(of: state.alert) { _, message in
            guard let message else { return }
            state.alert = nil
            Ask.later { Ask.run(message.contains("were left where they are") ? "Some files stayed where they are" : "That didn’t work", message, confirm: "OK", cancel: nil, art: .sprig) }
        }
    }

    /// The screens, on the ink sidebar. Which folder they show is chosen
    /// from the folder menu in the toolbar, so the sidebar only ever has one thing selected.
    var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The logo is the way home: it opens the Overview (also ⌘1), which has no row of its own.
            Button { state.section = .overview } label: {
                HStack(spacing: 10) {
                    Image(nsImage: Theme.menuBarIcon).resizable().interpolation(.high).frame(width: 26, height: 26)
                    if !compactSidebar { Text("Sheaf").font(.system(size: 18, weight: .semibold)).foregroundStyle(state.section == .overview ? Theme.markText : Theme.ink) }
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .frame(maxWidth: compactSidebar ? nil : .infinity, alignment: .leading)
                .background { if state.section == .overview { PaperTab(toEdge: !compactSidebar) } }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("1", modifiers: .command)
            .help("Overview (⌘1)")
            .accessibilityLabel("Overview")
            .frame(maxWidth: .infinity, alignment: compactSidebar ? .center : .leading)
            .padding(.leading, compactSidebar ? 0 : 10).padding(.top, TopBar.height).padding(.bottom, 12)
            VStack(spacing: 3) {
                let screens = Section.allCases.filter { $0 != .settings && $0 != .search && $0 != .overview && $0 != .ask }
                // Organise appears once a collection has been opened. The others keep their numbers either way.
                ForEach(Array(screens.enumerated()).filter { $0.element != .organise || state.offersOrganise || state.section == .organise }, id: \.element) { i, s in
                    // ⌘1 is the Overview, so these go from ⌘2 to ⌘9 in the order they stand.
                    SidebarRow(section: s, selected: state.section == s, compact: compactSidebar, badge: badge(s), pill: sidebarPill, key: i + 2, toEdge: true) { state.section = s }
                        .keyboardShortcut(KeyEquivalent(Character("\(min(i + 2, 9))")), modifiers: .command)
                }
            }
            .padding(.leading, 10).padding(.trailing, compactSidebar ? 10 : 0)
            Spacer(minLength: Gap.small)
            if !compactSidebar {
                // As much of the shelf as the window has room for.
                Group {
                    if allMine, mine.count > 3 {
                        ScrollView(.vertical, showsIndicators: false) { shelf(mine.count) }.frame(maxHeight: CGFloat(mine.count + 3) * 30)
                    } else {
                        ViewThatFits(in: .vertical) {
                            shelf(5)
                            shelf(3)
                            Color.clear.frame(height: 0)
                        }
                    }
                }
                .padding(.leading, 10).padding(.trailing, 14)
            }
            sidebarFooter
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(WindowHandle())
        // Sage linen, sewn down its right side. The open screen is a paper tab that runs over the stitches into the page.
        .background(alignment: .trailing) {
            Path { p in p.move(to: CGPoint(x: 1, y: 0)); p.addLine(to: CGPoint(x: 1, y: 4000)) }
                .stroke(Theme.cream.opacity(look == .dark ? 0.35 : 0.95), style: StrokeStyle(lineWidth: 1.6, dash: [6, 5]))
                .frame(width: 2).padding(.trailing, 7).allowsHitTesting(false)
        }
        .background { ZStack { ClothFill(index: 0); Theme.sidebar.opacity(look == .dark ? 0.9 : 0.72) }.allowsHitTesting(false) }
        .clipped()
        .task(id: "\(state.clustersRevision)-\(state.graphRevision)") { mine = state.store.madeByHand(state.clusters).sorted { $0.memberIDs.count > $1.memberIDs.count } }
        .animation(Motion.spring, value: state.section)
    }

    func sidebarHeading(_ t: String) -> some View {
        Text(t).font(.noteStrong).foregroundStyle(Theme.ink.opacity(0.65)).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.bottom, Gap.hair).accessibilityAddTraits(.isHeader)
    }

    /// The collections you made or named yourself, one click away. Ones Sheaf only suggested stay in Collections.
    @ViewBuilder func shelf(_ n: Int) -> some View {
        let books = mine.prefix(n)
        VStack(alignment: .leading, spacing: 0) {
            sidebarHeading("Your shelf")
            if books.isEmpty {
                Text("Collections you make or rename stand here.").font(.note).foregroundStyle(Theme.soft)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 12).padding(.trailing, 12)
            } else {
                ForEach(books) { c in
                    SidebarLine(help: "Open \(c.label)") { state.showGroup(c.id) } content: {
                        SmallBook(cloth: state.cloth(c.id), size: 19).frame(width: 20)
                        Text(c.label).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: Gap.hair)
                        Text("\(c.memberIDs.count)").font(.note).monospacedDigit().opacity(0.7)
                    }
                }
                // None of them is ever gone without a word: what there is no room for is one click away.
                if allMine ? mine.count > 3 : mine.count > n {
                    Button(allMine ? "Show Less" : "\(mine.count - n) More") { withAnimation(Motion.spring) { allMine.toggle() } }
                        .buttonStyle(.plain).font(.note).foregroundStyle(Theme.soft)
                        .padding(.horizontal, 12).padding(.vertical, 5).contentShape(Rectangle())
                        .help(allMine ? "Show fewer of your collections" : "Show all of your collections")
                }
            }
        }
    }

    var sidebarFooter: some View {
        let layout = compactSidebar ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            SidebarRow(section: .settings, selected: state.section == .settings, compact: compactSidebar, badge: 0, pill: sidebarPill) { state.section = .settings }
            CollapseButton(compact: compactSidebar) { withAnimation(.easeInOut(duration: 0.2)) { compactSidebar.toggle() } }
            .keyboardShortcut("s", modifiers: [.command, .control])
        }
        .font(.note)
        .padding(.horizontal, 10).padding(.vertical, 10)
    }

    /// The dark green strip along the top: back and forward, which folder is shown, new files, and the search.
    var topBar: some View {
        HStack(spacing: Gap.hair) {
            barButton("chevron.left", "Back", help: "Back (⌘[)", off: state.steps.back.isEmpty) { state.goBack() }
                .keyboardShortcut("[", modifiers: .command)
            barButton("chevron.right", "Forward", help: "Forward (⌘])", off: state.steps.forward.isEmpty) { state.goForward() }
                .keyboardShortcut("]", modifiers: .command)
            if !state.roots.isEmpty { folderMenu.padding(.leading, Gap.small) }
            if state.isSample { Text("Demo").font(.note).foregroundStyle(Theme.onInk).padding(.leading, Gap.small) }
            Spacer(minLength: Gap.inside)
            barButton("shippingbox", "Dispatch", help: "Copies of the papers for something, in one folder (⇧⌘D)", off: state.files.isEmpty) { state.dispatch() }
            // Always just the icon. A small dot means there are new files; the count is in the tooltip and the status bar.
            barButton("arrow.clockwise", "Check for Changes",
                      help: state.pendingCount > 0 ? "Read \(state.pendingCount) new files" : "Check for new or changed files",
                      off: state.busy || state.roots.isEmpty) { state.understand() }
                .overlay(alignment: .topTrailing) {
                    if state.pendingCount > 0 { Circle().fill(Theme.mark).frame(width: 7, height: 7).offset(x: -3, y: 3).allowsHitTesting(false) }
                }
            TopSearch(state: state, typing: state.typing, look: look).padding(.leading, Gap.small)
        }
        .padding(.leading, Gap.page - 8).padding(.trailing, Gap.page)
        .frame(height: TopBar.height)
        .frame(maxWidth: .infinity)
        .background(WindowHandle())
        .background(Theme.deep)
        .environment(\.colorScheme, .dark)
    }

    func barButton(_ icon: String, _ name: String, help: String, off: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            SheafIcons.sized(icon, 17).foregroundStyle(.white.opacity(off ? 0.35 : 1)).frame(width: 32, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(off).help(help).accessibilityLabel(name)
    }

    /// Which folder every screen shows, and where folders are added or removed.
    var folderMenu: some View {
        let current = state.selectedRoot.flatMap { id in state.roots.first { $0.id == id } }
        let title = current?.name ?? (state.roots.count == 1 ? state.roots[0].name : (state.roots.isEmpty ? "No Folder" : "All Folders"))
        return Menu {
            if state.roots.count > 1 {
                Toggle(isOn: Binding(get: { state.selectedRoot == nil }, set: { if $0 { state.selectFolder(nil) } })) {
                    Label("All Folders", systemImage: "tray.full")
                }
                Divider()
            }
            ForEach(state.roots) { r in
                Toggle(isOn: Binding(get: { state.selectedRoot == r.id || (state.roots.count == 1) }, set: { if $0 { state.selectFolder(state.roots.count == 1 ? nil : r.id) } })) {
                    Text(state.offlineRoots.contains(r.id) ? "\(r.name) (not connected)" : r.name)
                }
                .help(r.path)
            }
            Divider()
            Button("Add Folder") { state.addFolder() }
            if !state.roots.isEmpty {
                Menu("Remove from Sheaf") {
                    ForEach(state.roots) { r in Button(r.name) { state.askToRemove(r) } }
                }
            }
        } label: {
            Text(title).font(.lineStrong).foregroundStyle(.white)
        }
        .menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize()
        .foregroundStyle(.white).tint(.white)
        .environment(\.colorScheme, .dark)
        .focusEffectDisabled()
        .help("Choose which folder Sheaf shows. Your files stay where they are.")
    }

    func badge(_ s: Section) -> Int {
        switch s {
        case .groups: return state.clusters.count
        case .organise: return state.planOps.filter { $0.status == "proposed" }.count
        default: return 0
        }
    }
}

struct Banner: View {
    let icon: String
    let tint: Color
    let text: String
    var action: String?
    var run: (() -> Void)?
    var body: some View {
        HStack(spacing: 10) {
            SIcon(icon).foregroundStyle(tint)
            Text(text).font(.note)
            Spacer()
            if let action, let run { Button(action, action: run).buttonStyle(.sheafSecondary).controlSize(.small) }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(tint.opacity(0.12))
    }
}

/// Small rounded tag.
struct Chip: View {
    let text: String
    var tint: Color = .secondary
    var body: some View {
        Text(text).font(.note).lineLimit(1)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(tint.opacity(0.15), in: Capsule())
    }
}

/// Wrapping row of chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 5
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 300
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > w, x > 0 { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
        return CGSize(width: w, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
    }
}


/// What Sheaf is doing right now, step by step, with time left and a Stop button.
struct ProgressPanel: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var activity = Activity.shared
    /// Folded down to a small pill so it stays out of the way; click it to open again.
    @AppStorage("progressMinimised") private var minimised = false

    static let steps: [(title: String, prefixes: [String])] = [
        ("Looking for files", ["Scanning"]),
        ("Getting ready", ["Getting ready"]),
        ("Reading files", ["Reading", "Looking at"]),
        ("Finding connections", ["Finding connections"]),
        ("Naming collections", ["Naming collection", "Sorting into", "Finishing", "Thinking of clearer names"]),
    ]

    /// Everything is read and sorted: the sheaf is tied, and stays a moment before the card goes.
    var done = false

    static func step(_ status: String) -> Int? { steps.firstIndex { s in s.prefixes.contains { status.hasPrefix($0) } } }
    var current: Int? { ProgressPanel.step(state.status) }

    /// How far the whole job has got, from 0 to 1. Each step counts its own files from nought, so the steps are laid end to end;
    /// reading takes nearly all the time. Nil when the status says nothing about it, as while stopping.
    static func gathered(_ status: String, _ progress: Double?) -> Double? {
        let p = min(1, max(0, progress ?? 0))
        switch step(status) {
        case 0?: return 0
        case 1?: return 0.02
        case 2?: return 0.05 + 0.75 * p
        case 3?: return 0.80 + 0.10 * p
        case 4?: return 0.90 + 0.09 * p
        default: return nil
        }
    }
    private var gatheredSoFar: Double? { done ? 1 : ProgressPanel.gathered(state.status, state.progress) }

    var detail: String? {
        guard let r = state.status.range(of: ": ") else { return nil }
        return String(state.status[r.upperBound...])
    }

    /// "35 of 188", taken from the status line, shown beside the percentage.
    var count: String? {
        guard let r = state.status.range(of: "\\d+ of \\d+", options: .regularExpression) else { return nil }
        return String(state.status[r])
    }

    func timeLeft(_ s: Double) -> String {
        if s < 50 { return "under a minute left" }
        let m = Int((s / 60).rounded())
        return m == 1 ? "1 minute left" : "\(m) minutes left"
    }

    /// The screen a step makes ready: reading done → Search, connections → Graph, naming → Collections.
    func unlock(_ i: Int) -> (title: String, go: () -> Void)? {
        switch i {
        case 2: return ("Try Search", { state.section = .search })
        case 3: return ("Open Graph", { state.graphPath = []; state.section = .graph })
        case 4: return ("See Collections", { state.section = .groups })
        default: return nil
        }
    }
    /// A short "ready" note when a step finishes (shown on the card and the folded pill for 6 seconds).
    @State private var ping: (step: Int, text: String)?
    func pinged(_ old: Int?, _ new: Int?) {
        guard let o = old, let n = new, n > o, !state.isSample else { return }
        let text: String? = o == 2 ? "Your files are read: search works now" : (o == 3 ? "Connections found: the Graph is ready" : nil)
        guard let text else { return }
        withAnimation(Motion.spring) { ping = (o, text) }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if ping?.step == o { withAnimation(Motion.spring) { ping = nil } }
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            if minimised { pill } else { panel }
        }
        .onChange(of: current) { old, new in pinged(old, new) }
    }

    var pill: some View {
        Button { withAnimation(.easeOut(duration: 0.2)) { minimised = false } } label: {
            HStack(spacing: 11) {
                GatheringSheaf(target: gatheredSoFar, small: true).frame(width: 40, height: 46)
                if done {
                    Text("All gathered").font(.lineStrong).foregroundStyle(Theme.ink)
                } else if let ping {
                    Text(ping.text).font(.lineStrong).foregroundStyle(Theme.ink)
                } else {
                    Text(current.map { ProgressPanel.steps[$0].title } ?? "Working").font(.lineStrong).foregroundStyle(Theme.ink)
                    if let p = state.progress { Text("\(Int((p * 100).rounded()))%").font(.line).monospacedDigit().foregroundStyle(Theme.soft) }
                }
                SheafIcons.sized("chevron.up", 14).foregroundStyle(Theme.soft).padding(.trailing, 14)
            }
            .modifier(FloatingCard())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .help("Show progress")
    }

    var panel: some View {
        HStack(spacing: 0) {
            GatheringSheaf(target: gatheredSoFar).frame(width: 150).frame(maxHeight: .infinity)
            VStack(alignment: .leading, spacing: Gap.item) {
                HStack(spacing: Gap.small) {
                    Text(done ? "All gathered" : "Reading your files").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                    Spacer(minLength: 0)
                    if !done, state.progress != nil { Button("Stop") { state.cancel() }.buttonStyle(.sheafSecondary).controlSize(.small) }
                    Button { withAnimation(.easeOut(duration: 0.2)) { minimised = true } } label: { SheafIcons.sized("minus", 15).frame(width: 24, height: 24).contentShape(Rectangle()) }
                        .buttonStyle(.plain).foregroundStyle(Theme.soft).help("Fold this away").accessibilityLabel("Fold this away")
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(ProgressPanel.steps.enumerated()), id: \.offset) { i, s in stepLine(i, s.title) }
                }
                Spacer(minLength: 0)
                if done {
                    let n = state.clusters.count
                    Text("\(n) \(n == 1 ? "collection" : "collections") from \(state.files.filter { !$0.missing }.count) files").font(.note).foregroundStyle(Theme.soft).monospacedDigit()
                } else {
                    if let d = detail, d.range(of: "^\\d+ of \\d+$", options: .regularExpression) == nil {
                        Text(d).font(.note).foregroundStyle(Theme.soft).lineLimit(1).truncationMode(.middle)
                    }
                    HStack {
                        Text(count ?? state.progress.map { "\(Int(($0 * 100).rounded()))%" } ?? "").monospacedDigit()
                        Spacer(minLength: Gap.small)
                        if let s = state.secondsLeft { Text(timeLeft(s)) }
                    }
                    .font(.note).foregroundStyle(Theme.soft)
                    if state.resumedRun {
                        Text("Picking up where it stopped. Nothing is read twice.").font(.note).foregroundStyle(Theme.link).fixedSize(horizontal: false, vertical: true)
                    }
                    // A long first read (or a model download) is a good moment to see what Sheaf does.
                    if ((state.secondsLeft ?? 0) > 60 || state.settingUp) && !state.isSample && SampleLibrary.available {
                        OpenSampleButton().buttonStyle(.sheafLink).font(.noteStrong)
                    }
                }
            }
            .padding(Gap.inside)
            .frame(width: 290, alignment: .topLeading).frame(minHeight: 236, alignment: .topLeading)
        }
        .fixedSize()
        .modifier(FloatingCard())
    }

    /// A step: ticked once done, a green dot while it runs, an empty ring until then. What it makes ready is one click away.
    func stepLine(_ i: Int, _ title: String) -> some View {
        let past = done || (current ?? -1) > i, now = !done && current == i
        return HStack(spacing: Gap.small) {
            Group {
                if past { SheafIcons.sized("checkmark", 14).foregroundStyle(Theme.link) }
                else if now { Circle().fill(Theme.accent).frame(width: 9, height: 9) }
                else { Circle().strokeBorder(Theme.accent.opacity(0.45), lineWidth: 1.5).frame(width: 9, height: 9) }
            }
            .frame(width: 16, height: 18)
            Text(i == 1 && state.settingUp ? "Downloading the AI · \(Int(((state.setupFraction ?? 0) * 100).rounded()))%" : title)
                .font(now ? .lineStrong : .line).foregroundStyle(now ? Theme.ink : Theme.soft).lineLimit(1)
            Spacer(minLength: Gap.hair)
            if let u = unlock(i), past || (now && i == 4) {
                Button(u.title) { u.go() }.buttonStyle(.sheafLink).font(.noteStrong).fixedSize()
                    .scaleEffect(ping?.step == i ? 1.08 : 1).animation(Motion.spring, value: ping?.step)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(past ? "done" : (now ? "in progress" : "to do"))
    }
}

/// The paper a floating card is on.
struct FloatingCard: ViewModifier {
    func body(content: Content) -> some View {
        content.background(Theme.page).clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.ink.opacity(0.14)))
            .shadow(color: Theme.deep.opacity(0.22), radius: 14, y: 6)
    }
}


/// The paper the open screen's name is on, with a green edge. In the open sidebar it runs into the page beside it.
struct PaperTab: View {
    var toEdge = true
    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3, bottomTrailingRadius: toEdge ? 0 : 3, topTrailingRadius: toEdge ? 0 : 3)
        shape.fill(Theme.cream)
            .overlay(alignment: .leading) { Rectangle().fill(Theme.accent).frame(width: 4) }
            .clipShape(shape)
            .shadow(color: Theme.deep.opacity(0.2), radius: 2.5, y: 1.5)
    }
}

/// A small clickable line low in the sidebar: a book on the shelf or a shortcut.
struct SidebarLine<Content: View>: View {
    let help: String
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) { content }
                .font(.system(size: 13)).foregroundStyle(Color.primary.opacity(0.8))
                .padding(.horizontal, 12).frame(height: 28).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 3).fill(hover ? Theme.ink.opacity(0.08) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled().onHover { hover = $0 }.help(help)
    }
}

/// Folds the sidebar down to its icons and back. The same size and weight as the icons above it; the arrow shows which way it goes.
struct CollapseButton: View {
    let compact: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            SheafIcons.sized(compact ? "sidebar.right" : "sidebar.left", compact ? 20 : 19)
                .foregroundStyle(Color.primary.opacity(hover ? 1 : 0.8))
                .frame(width: compact ? 44 : 36, height: compact ? 40 : 36)
                .background(RoundedRectangle(cornerRadius: 3).fill(Theme.ink.opacity(hover ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled().onHover { hover = $0 }
        .help(compact ? "Show names in the sidebar (⌃⌘S)" : "Shrink the sidebar to icons (⌃⌘S)")
        .accessibilityLabel(compact ? "Show names in the sidebar" : "Shrink the sidebar to icons")
    }
}

/// One screen in the sidebar: an icon and a name. The open one stands on a cream label, like the names on the books.
struct SidebarRow: View {
    let section: Section
    let selected: Bool
    let compact: Bool
    let badge: Int
    let pill: Namespace.ID
    var key: Int? = nil
    var toEdge = false
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                SIcon(section.icon).font(.system(size: compact ? 20 : 18)).frame(width: compact ? 28 : 24)
                    .accessibilityLabel(section.rawValue)
                if !compact {
                    Text(section.rawValue).font(.system(size: 14, weight: selected ? .semibold : .regular))
                    Spacer(minLength: 0)
                    if badge > 0 {
                        Text("\(badge)").font(.noteStrong).monospacedDigit()
                            .foregroundStyle(selected ? Theme.markText : Theme.soft)
                    }
                }
            }
            .foregroundStyle(selected ? Theme.markText : Color.primary.opacity(0.8))
            .padding(.leading, compact ? 0 : 12).padding(.trailing, compact ? 0 : (toEdge ? 22 : 12)).padding(.vertical, compact ? 0 : 8)
            .frame(width: compact ? 44 : nil, height: compact ? 40 : nil)
            .frame(maxWidth: .infinity, alignment: compact ? .center : .leading)
            .background {
                // The highlight slides from row to row instead of jumping.
                ZStack {
                    if selected {
                        PaperTab(toEdge: toEdge && !compact).matchedGeometryEffect(id: "sidebarPill", in: pill)
                    } else if hover {
                        RoundedRectangle(cornerRadius: 3).fill(Theme.ink.opacity(0.08)).padding(.trailing, toEdge && !compact ? 12 : 0)
                    }
                }
                .frame(width: compact ? 44 : nil, height: compact ? 40 : nil)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hover = $0 }
        .help(section.rawValue + (badge > 0 ? " (\(badge))" : "") + (key.map { ", ⌘\($0)" } ?? ""))
    }
}

/// A key and what it does, for the hints in the bottom bar.
/// The status text in the bottom bar, redrawn on its own as it changes.
struct StatusLine: View {
    @ObservedObject private var activity = Activity.shared
    var body: some View {
        Text(activity.status).font(.note).foregroundStyle(Theme.soft).lineLimit(1).truncationMode(.middle)
    }
}

struct KeyHint: View {
    let key: String, label: String
    var body: some View {
        HStack(spacing: 5) {
            Text(key).font(.caption.monospaced())
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.14)))
            Text(label)
        }
    }
}

enum TopBar { static let height: CGFloat = 52 }

/// The search field at the right of the top strip. Return runs the search and shows the results; ⌘F puts the cursor in it.
struct TopSearch: View {
    @ObservedObject var state: AppState
    @ObservedObject var typing: Typing
    /// The strip is always dark; the list under it is on paper, light or dark like the rest.
    let look: ColorScheme
    @FocusState private var focused: Bool
    @State private var chosen = 0
    private var picks: [QuickOffer] { focused ? Array(state.offers(for: state.query).prefix(8)) : [] }

    private func pick(_ o: QuickOffer) {
        chosen = 0
        switch o.act {
        case .fill(let words):
            state.query = words
            if o.cluster != nil { state.runSearch(); state.section = .search }
        case .open(let s): state.query = ""; focused = false; state.section = s
        case .run(let act): state.query = ""; focused = false; act(state)
        }
    }
    private func step(_ d: Int) -> KeyPress.Result {
        let n = picks.count
        guard n > 0 else { return .ignored }
        chosen = (min(chosen, n - 1) + d + n) % n
        return .handled
    }

    var body: some View {
        HStack(spacing: Gap.small) {
            SheafIcons.sized("magnifyingglass", 15).foregroundStyle(Color.white).accessibilityHidden(true)
            TextField("", text: $typing.query, prompt: Text("A person, place, thing or idea").foregroundStyle(Theme.onInk))
                .textFieldStyle(.plain).font(.line).foregroundStyle(Color.white).tint(Color.white)
                .focused($focused)
                .accessibilityLabel("Search")
                .onKeyPress(.downArrow) { step(1) }
                .onKeyPress(.upArrow) { step(-1) }
                .onKeyPress(.tab) {
                    let list = picks
                    guard !list.isEmpty else { return .ignored }
                    let o = list[min(chosen, list.count - 1)]
                    if let more = o.more { state.query = more; chosen = 0 } else { pick(o) }
                    return .handled
                }
                .onSubmit {
                    let list = picks
                    if !list.isEmpty { pick(list[min(chosen, list.count - 1)]); return }
                    guard !state.query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                    if state.openMention(state.query) { focused = false; return }
                    state.runSearch(); state.section = .search
                }
                .onExitCommand { state.query = ""; focused = false }
            if !state.query.isEmpty {
                Button { state.query = "" } label: { SheafIcons.sized("xmark", 13).foregroundStyle(Theme.onInk).frame(width: 20, height: 20).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help("Clear").accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, Gap.small + 2).frame(width: 288, height: 32)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(focused ? 0.2 : 0.12)))
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .overlay(alignment: .topTrailing) {
            let list = picks
            if !list.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, o in
                        OfferRow(offer: o, cloth: o.cluster.map { state.cloth($0.id) } ?? 0, on: i == min(chosen, list.count - 1)) { pick(o) }
                    }
                }
                .padding(Gap.hair).frame(width: 340)
                .modifier(FloatingCard())
                .environment(\.colorScheme, look)
                .offset(y: 38)
            }
        }
        .onChange(of: state.query) { _, _ in chosen = 0 }
        .onChange(of: focused) { _, on in if on { state.warmSearch() } }
        // With the results in view they follow what is typed, a moment after a pause.
        .task(id: typing.query) {
            guard focused, state.section == .search, state.hitsQuery != typing.query.trimmingCharacters(in: .whitespaces), picks.isEmpty,
                  typing.query.trimmingCharacters(in: .whitespaces).count >= 2 else { return }
            try? await Task.sleep(for: .milliseconds(state.readsByItself ? 60 : 180))
            if !Task.isCancelled { state.runSearch() }
        }
        .task(id: focused && [">", "@"].contains(state.query.prefix(1))) { if focused, [">", "@"].contains(state.query.prefix(1)) { await state.prepareOffers() } }
        .onChange(of: state.searchTick) { _, _ in
            focused = false
            DispatchQueue.main.async { focused = true }
            // Taking the cursor selects what is there. After "@", ">" or "?" the next letter must follow, not replace it.
            if let c = state.query.first, "@>?".contains(c) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    if let t = NSApp.keyWindow?.firstResponder as? NSTextView { t.setSelectedRange(NSRange(location: (t.string as NSString).length, length: 0)) }
                }
            }
        }
        .onAppear {
            // The window gives the field the cursor when it opens; take it back so Space still previews.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                if let w = NSApp.keyWindow, w.firstResponder is NSText { w.makeFirstResponder(nil) }
            }
        }
    }
}
