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

    @State private var columns: NavigationSplitViewVisibility = .all
    @Namespace private var sidebarPill

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            // The screens, with the system's own sidebar selection. Which folder they show is chosen
            // from the folder menu in the toolbar, so the sidebar only ever has one thing selected.
            sidebar
            .toolbar(removing: .sidebarToggle)
            .navigationSplitViewColumnWidth(compactSidebar ? 92 : 220)   // 92: room around the window buttons
        } detail: {
            VStack(spacing: 0) {
                // The dark green carries on under the toolbar, whatever is below it.
                Theme.deep.frame(height: 1).background(Theme.deep, ignoresSafeAreaEdges: .top)
                if let tx = state.interrupted.first {
                    Banner(icon: "exclamationmark.triangle.fill", tint: Theme.rustText,
                           text: "Sheaf closed while organising files last time. Some files were moved and some were not.",
                           action: "Put everything back") { state.rollback(tx) }
                }
                if state.crashToReport != nil && !state.isSample {
                    HStack(spacing: 10) {
                        SIcon("exclamationmark.bubble.fill").foregroundStyle(Theme.rustText)
                        Text("Sheaf quit unexpectedly last time. Reporting it helps fix it.").font(.callout)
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
                        SIcon("arrow.uturn.backward.circle.fill").foregroundStyle(Theme.accent)
                        Text(n.text).font(.callout).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button(n.action) { state.runUndo() }.buttonStyle(.sheafSecondary).controlSize(.small)
                        Button { state.undoNote = nil } label: { SIcon("xmark") }.buttonStyle(.plain).foregroundStyle(.secondary)
                            .help("Dismiss. It stays in History, where it can still be undone.")
                    }
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Theme.accent.opacity(0.1))
                    .transition(.move(edge: .top).combined(with: .opacity))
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
                    if onboarded && (state.busy || gathered || state.settingUp || (state.setupError != nil && !state.modelsReady)) {
                        VStack(alignment: .trailing, spacing: 8) {
                            if !state.busy && (state.settingUp || (state.setupError != nil && !state.modelsReady)) { SetupPill() }
                            if state.busy || gathered { ProgressPanel(done: gathered && !state.busy) }
                        }
                        .padding(14).transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.easeOut(duration: 0.2), value: state.busy || gathered)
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
                    StatusLine()
                    Spacer()
                    HStack(spacing: 14) {
                        if [Section.library, .search, .groups, .people, .organise].contains(state.section) {
                            KeyHint(key: "Space", label: "Preview")
                        }
                        KeyHint(key: "⌘F", label: "Search")
                        if state.quickPanelShortcut && !state.shortcutTaken {
                            KeyHint(key: state.quickShortcutLabel, label: "Quick panel")
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, Gap.page).padding(.vertical, 7)
            }
            .background(Theme.page.ignoresSafeArea())
            .toolbarBackground(.hidden, for: .windowToolbar)
            .toolbarColorScheme(.dark, for: .windowToolbar)
            .toolbar {
                // No glass behind these on macOS 26: in light mode it is pale, and white arrows vanish on it.
                if #available(macOS 26, *) {
                    ToolbarItemGroup(placement: .navigation) { backAndForward }.sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItemGroup(placement: .navigation) { backAndForward }
                }
                // The screen's name, and beside it which folder it shows, as plain text rather than a button.
                if #available(macOS 26, *) {
                    ToolbarItem(placement: .navigation) { titleBlock }.sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .navigation) { titleBlock }
                }
                // Push refresh and search to the right edge.
                if #available(macOS 26, *) { ToolbarSpacer(.flexible) }
                if #available(macOS 26, *) {
                    ToolbarItem(placement: .primaryAction) { refreshButton }.sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .primaryAction) { refreshButton }
                }
            }
        }
        // One real search field, the system's own, at the right of the toolbar on every screen.
        .modifier(ToolbarSearch(state: state))
        .modifier(HideSystemTitle())
        // Leaving the results clears the search, so the field never shows a stale word.
        .onChange(of: state.section) { _, s in if s != .search && !state.query.isEmpty { state.query = "" } }
        .background(WindowTweaks().frame(width: 0, height: 0))
        .tint(Theme.accent)
        // Belt and braces: if the sidebar is ever hidden anyway, bring it straight back.
        .onChange(of: columns) { _, v in if v != .all { columns = .all } }
        .progressViewStyle(.sheafRing)
        .quickLookPreview($state.previewURL)
        .task { await state.refreshAI() }
        .task(id: onboarded) { if onboarded { try? await Task.sleep(for: .seconds(5)); Updater.shared.askOnce() } }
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

    /// The screens, as soft rounded rows on the sage sidebar. Which folder they show is chosen
    /// from the folder menu in the toolbar, so the sidebar only ever has one thing selected.
    var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The logo is the way home: it opens the Overview (also ⌘1), which has no row of its own.
            Button { state.section = .overview } label: {
                HStack(spacing: 10) {
                    Image(nsImage: Theme.menuBarIcon).resizable().interpolation(.high).frame(width: 26, height: 26)
                    if !compactSidebar { Text("Sheaf").font(.system(size: 18, weight: .semibold)).foregroundStyle(state.section == .overview ? Color.white : Theme.ink) }
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .frame(maxWidth: compactSidebar ? nil : .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 5)
                    .fill(state.section == .overview ? Theme.deep : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("1", modifiers: .command)
            .help("Overview (⌘1)")
            .accessibilityLabel("Overview")
            .frame(maxWidth: .infinity, alignment: compactSidebar ? .center : .leading)
            .padding(.horizontal, compactSidebar ? 0 : 10).padding(.top, 4).padding(.bottom, 12)
            VStack(spacing: 3) {
                ForEach(Section.allCases.filter { $0 != .settings && $0 != .search && $0 != .overview && $0 != .ask }) { s in
                    SidebarRow(section: s, selected: state.section == s, compact: compactSidebar, badge: badge(s), pill: sidebarPill) { state.section = s }
                }
            }
            .padding(.horizontal, 10)
            Spacer(minLength: 0)
            sidebarFooter
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.sidebar.ignoresSafeArea())
        .animation(Motion.spring, value: state.section)
    }

    var sidebarFooter: some View {
        let layout = compactSidebar ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            SidebarRow(section: .settings, selected: state.section == .settings, compact: compactSidebar, badge: 0, pill: sidebarPill) { state.section = .settings }
            Button { withAnimation(.easeInOut(duration: 0.2)) { compactSidebar.toggle() } } label: {
                SIcon(compactSidebar ? "sidebar.right" : "sidebar.left")
                    .padding(5).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .help(compactSidebar ? "Show names in the sidebar" : "Shrink the sidebar to icons")
            .keyboardShortcut("s", modifiers: [.command, .control])
        }
        .font(.callout)
        .padding(.horizontal, 10).padding(.vertical, 10)
    }

    @ViewBuilder var backAndForward: some View {
        Button { state.goBack() } label: { Label { Text("Back") } icon: { SheafIcons.sized("chevron.left", 17).foregroundStyle(.white.opacity(state.backStack.isEmpty ? 0.35 : 1)) } }
            .disabled(state.backStack.isEmpty)
            .help("Back (⌘[)")
            .keyboardShortcut("[", modifiers: .command)
        Button { state.goForward() } label: { Label { Text("Forward") } icon: { SheafIcons.sized("chevron.right", 17).foregroundStyle(.white.opacity(state.forwardStack.isEmpty ? 0.35 : 1)) } }
            .disabled(state.forwardStack.isEmpty)
            .help("Forward (⌘])")
            .keyboardShortcut("]", modifiers: .command)
    }

    /// Just an icon until there is something new to read; then it says how many files.
    var refreshButton: some View {
        Button { state.understand() } label: {
            // Always just the icon. A small dot means there are new files; the count is in the tooltip and the status bar.
            Label { Text("Check for Changes") } icon: { SheafIcons.sized("arrow.clockwise", 17).foregroundStyle(.white.opacity(state.busy || state.roots.isEmpty ? 0.35 : 1)) }.labelStyle(.iconOnly)
                .overlay(alignment: .topTrailing) {
                    if state.pendingCount > 0 { Circle().fill(Theme.mark).frame(width: 7, height: 7).offset(x: 4, y: -3) }
                }
        }
        .disabled(state.busy || state.roots.isEmpty)
        .help(state.pendingCount > 0 ? "Read \(state.pendingCount) new files" : "Check for new or changed files")
    }

    var titleBlock: some View {
        // The screen's own name is in the band below; up here is only which folder it shows.
        Group { if !state.roots.isEmpty { folderMenu } }
            .padding(.leading, 6)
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
                    Text(r.name)
                }
                .help(r.path)
            }
            Divider()
            Button("Add Folder") { state.addFolder() }
            if !state.roots.isEmpty {
                Menu("Remove from Sheaf") {
                    ForEach(state.roots) { r in Button(r.name) { state.removeRoot(r.id) } }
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
            Text(text).font(.callout)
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
        Text(text).font(.caption).lineLimit(1)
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
        ("Starting the AI", ["Checking local models"]),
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
                    if let p = state.progress { Text("\(Int((p * 100).rounded()))%").font(.line).monospacedDigit().foregroundStyle(.secondary) }
                }
                SheafIcons.sized("chevron.up", 14).foregroundStyle(.secondary).padding(.trailing, 14)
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
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Fold this away").accessibilityLabel("Fold this away")
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(ProgressPanel.steps.enumerated()), id: \.offset) { i, s in stepLine(i, s.title) }
                }
                Spacer(minLength: 0)
                if done {
                    let n = state.clusters.count
                    Text("\(n) \(n == 1 ? "collection" : "collections") from \(state.files.filter { !$0.missing }.count) files").font(.note).foregroundStyle(.secondary).monospacedDigit()
                } else {
                    if let d = detail, d.range(of: "^\\d+ of \\d+$", options: .regularExpression) == nil {
                        Text(d).font(.note).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    HStack {
                        Text(count ?? state.progress.map { "\(Int(($0 * 100).rounded()))%" } ?? "").monospacedDigit()
                        Spacer(minLength: Gap.small)
                        if let s = state.secondsLeft { Text(timeLeft(s)) }
                    }
                    .font(.note).foregroundStyle(.secondary)
                    if state.resumedRun {
                        Text("Picking up where it stopped. Nothing is read twice.").font(.note).foregroundStyle(Theme.accent).fixedSize(horizontal: false, vertical: true)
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
                if past { SheafIcons.sized("checkmark", 14).foregroundStyle(Theme.accent) }
                else if now { Circle().fill(Theme.accent).frame(width: 9, height: 9) }
                else { Circle().strokeBorder(Theme.accent.opacity(0.45), lineWidth: 1.5).frame(width: 9, height: 9) }
            }
            .frame(width: 16, height: 18)
            Text(i == 1 && state.settingUp ? "Downloading the AI · \(Int(((state.setupFraction ?? 0) * 100).rounded()))%" : title)
                .font(now ? .lineStrong : .line).foregroundStyle(now ? Theme.ink : Color.secondary).lineLimit(1)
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


/// One screen in the sidebar: an icon and a name on a soft rounded row, with a green wash when selected.
struct SidebarRow: View {
    let section: Section
    let selected: Bool
    let compact: Bool
    let badge: Int
    let pill: Namespace.ID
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
                        Text("\(badge)").font(.caption.weight(.medium)).monospacedDigit()
                            .foregroundStyle(selected ? Color.white : .secondary)
                    }
                }
            }
            .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.8))
            .padding(.horizontal, compact ? 0 : 12).padding(.vertical, compact ? 0 : 8)
            .frame(width: compact ? 44 : nil, height: compact ? 40 : nil)
            .frame(maxWidth: .infinity, alignment: compact ? .center : .leading)
            .background {
                // The highlight slides from row to row instead of jumping.
                ZStack {
                    if selected {
                        RoundedRectangle(cornerRadius: 5).fill(Theme.deep).matchedGeometryEffect(id: "sidebarPill", in: pill)
                    } else if hover {
                        RoundedRectangle(cornerRadius: 5).fill(Theme.sage.opacity(0.7))
                    }
                }
                .frame(width: compact ? 44 : nil, height: compact ? 40 : nil)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hover = $0 }
        .help(section.rawValue + (badge > 0 ? " (\(badge))" : ""))
    }
}

/// A key and what it does, for the hints in the bottom bar.
/// The status text in the bottom bar, redrawn on its own as it changes.
struct StatusLine: View {
    @ObservedObject private var activity = Activity.shared
    var body: some View {
        Text(activity.status).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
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

/// The toolbar search field. Return runs the search and shows the results; ⌘F puts the cursor in it.
struct ToolbarSearch: ViewModifier {
    @ObservedObject var state: AppState
    @FocusState private var focused: Bool
    func body(content: Content) -> some View {
        let base = content
            .searchable(text: $state.query, placement: .toolbar, prompt: "A person, place, thing or idea")
            .onSubmit(of: .search) {
                guard !state.query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                state.runSearch(); state.section = .search
            }
        let calm = base.onAppear {
            // The window gives the field the cursor when it opens; take it back so Space still previews.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                if let w = NSApp.keyWindow, w.firstResponder is NSText { w.makeFirstResponder(nil) }
            }
        }
        if #available(macOS 15, *) {
            calm.searchFocused($focused)
                .onChange(of: state.searchTick) { _, _ in focused = false; DispatchQueue.main.async { focused = true } }
        } else {
            calm
        }
    }
}

/// Sheaf draws its own title (with the folder beside it), so the system's is hidden where that is possible.
struct HideSystemTitle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) { content.toolbar(removing: .title) } else { content }
    }
}
