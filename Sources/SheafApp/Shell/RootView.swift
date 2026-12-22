import SwiftUI
import QuickLook
import SheafCore

struct RootView: View {
    @EnvironmentObject var state: AppState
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
            .navigationSplitViewColumnWidth(compactSidebar ? 92 : 232)   // 92: room around the window buttons
        } detail: {
            VStack(spacing: 0) {
                if let tx = state.interrupted.first {
                    Banner(icon: "exclamationmark.triangle.fill", tint: .orange,
                           text: "Sheaf closed while organising files last time. Some files were moved and some were not.",
                           action: "Put everything back") { state.rollback(tx) }
                }
                if state.crashToReport != nil && !state.isSample {
                    HStack(spacing: 10) {
                        SIcon("exclamationmark.bubble.fill").foregroundStyle(.orange)
                        Text("Sheaf quit unexpectedly last time. Reporting it helps fix it.").font(.callout)
                        Spacer()
                        Button("Report") { state.reportingProblem = true }.buttonStyle(.sheafSecondary).controlSize(.small)
                        Button("Dismiss") { ProblemReport.markSeen(state.crashToReport); state.crashToReport = nil }
                            .buttonStyle(.sheafLink).controlSize(.small)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.orange.opacity(0.08))
                }
                if let n = state.undoNote {
                    HStack(spacing: 10) {
                        SIcon("arrow.uturn.backward.circle.fill").foregroundStyle(Theme.accent)
                        Text(n.text).font(.callout).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button(n.action) { state.runUndo() }
                        Button { state.undoNote = nil } label: { SIcon("xmark") }.buttonStyle(.plain).foregroundStyle(.secondary)
                            .help("Dismiss. You can still undo it later from Undo a change.")
                    }
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Theme.accent.opacity(0.1))
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
                Group {
                    switch state.section {
                    case .overview: HomeView()
                    case .library: LibraryView()
                    case .search: SearchView()
                    case .groups:
                        if let id = state.collectionID, state.clusters.contains(where: { $0.id == id }) {
                            CollectionPage(id: id).id(id)
                        } else {
                            GroupsView()
                        }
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
                    if onboarded && (state.busy || state.settingUp || (state.setupError != nil && !state.modelsReady)) {
                        VStack(alignment: .trailing, spacing: 8) {
                            if !state.busy && (state.settingUp || (state.setupError != nil && !state.modelsReady)) { SetupPill() }
                            if state.busy { ProgressPanel() }
                        }
                        .padding(14).transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.easeOut(duration: 0.2), value: state.busy)
                .animation(.easeOut(duration: 0.2), value: state.undoNote?.id)
                Divider()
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
                .padding(.horizontal, 12).padding(.vertical, 6)
            }
            .background(Theme.page.ignoresSafeArea())
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button { state.goBack() } label: { Label { Text("Back") } icon: { SheafIcons.solid("chevron.left", 17) } }
                        .disabled(state.backStack.isEmpty)
                        .help("Back (⌘[)")
                        .keyboardShortcut("[", modifiers: .command)
                    Button { state.goForward() } label: { Label { Text("Forward") } icon: { SheafIcons.solid("chevron.right", 17) } }
                        .disabled(state.forwardStack.isEmpty)
                        .help("Forward (⌘])")
                        .keyboardShortcut("]", modifiers: .command)
                }
                // The screen's name, and beside it which folder it shows, as plain text rather than a button.
                if #available(macOS 26, *) {
                    ToolbarItem(placement: .navigation) { titleBlock }.sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .navigation) { titleBlock }
                }
                // Push refresh and search to the right edge.
                if #available(macOS 26, *) { ToolbarSpacer(.flexible) }
                ToolbarItem(placement: .primaryAction) { refreshButton }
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
            OnboardingView().environmentObject(state).tint(Theme.accent)
        }
        // Space (Quick Look) is handled in AppState with a key monitor, so it works whichever control has focus.
        .onAppear {
            state.openMainWindow = { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
            if !state.isSample { MenuBarItem.shared.sync(state: state) }
        }
        .alert("Sheaf", isPresented: Binding(get: { state.alert != nil }, set: { if !$0 { state.alert = nil } })) {
            Button("OK") { state.alert = nil }
        } message: { Text(state.alert ?? "") }
    }

    /// The screens, as soft rounded rows on the sage sidebar. Which folder they show is chosen
    /// from the folder menu in the toolbar, so the sidebar only ever has one thing selected.
    var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The logo is the way home: it opens the Overview (also ⌘1), which has no row of its own.
            Button { state.section = .overview } label: {
                HStack(spacing: 10) {
                    Image(nsImage: Theme.menuBarIcon).resizable().interpolation(.high).frame(width: 26, height: 26)
                    if !compactSidebar { Text("Sheaf").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.ink) }
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .frame(maxWidth: compactSidebar ? nil : .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(state.section == .overview ? Theme.sage : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("1", modifiers: .command)
            .help("Home (⌘1)")
            .accessibilityLabel("Home")
            .frame(maxWidth: .infinity, alignment: compactSidebar ? .center : .leading)
            .padding(.horizontal, compactSidebar ? 0 : 10).padding(.top, 4).padding(.bottom, 12)
            VStack(spacing: Gap.hair) {
                ForEach(Section.sidebar) { s in
                    SidebarRow(section: s, selected: state.section == s, compact: compactSidebar, badge: 0, pill: sidebarPill) { state.section = s }
                }
                if compactSidebar {
                    SidebarRow(section: .groups, selected: state.section == .groups, compact: true, badge: 0, pill: sidebarPill) { state.showAllCollections() }
                }
            }
            .padding(.horizontal, 10)
            if compactSidebar { Spacer(minLength: 0) } else { sidebarCollections }
            sidebarFooter
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.sidebar.ignoresSafeArea())
        .animation(Motion.spring, value: state.section)
    }

    /// Every collection by name, largest first. The heading opens the list where they are merged and sorted by hand.
    @ViewBuilder var sidebarCollections: some View {
        if state.clusters.isEmpty {
            Spacer(minLength: 0)
        } else {
            let all = state.clusters.sorted { ($0.memberIDs.count, $1.label) > ($1.memberIDs.count, $0.label) }
            let open = state.section == .groups ? state.collectionID : nil
            HStack {
                Text("Collections").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Button("Edit") { state.showAllCollections() }.buttonStyle(.sheafLink).font(.note)
                    .help("See all collections in one list, to rename, merge and move files between them")
            }
            .padding(.horizontal, 22).padding(.top, Gap.inside).padding(.bottom, Gap.hair)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(all) { c in
                        SidebarCollection(label: c.label, count: c.memberIDs.count, color: state.groupColor(c.id), selected: open == c.id) { state.showGroup(c.id) }
                    }
                }
                .padding(.horizontal, 10).padding(.bottom, Gap.small)
            }
            .frame(maxHeight: .infinity)
        }
    }

    var sidebarFooter: some View {
        VStack(spacing: Gap.hair) {
            SidebarRow(section: .history, selected: state.section == .history, compact: compactSidebar, badge: 0, pill: sidebarPill) { state.section = .history }
            settingsRow
        }
        .padding(.horizontal, 10).padding(.vertical, 10)
    }

    var settingsRow: some View {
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
    }

    /// Just an icon until there is something new to read; then it says how many files.
    var refreshButton: some View {
        Button { state.understand() } label: {
            // Always just the icon. A small dot means there are new files; the count is in the tooltip and the status bar.
            Label { Text("Check for Changes") } icon: { SheafIcons.solid("arrow.clockwise", 17) }.labelStyle(.iconOnly)
                .overlay(alignment: .topTrailing) {
                    if state.pendingCount > 0 { Circle().fill(Theme.accent).frame(width: 7, height: 7).offset(x: 4, y: -3) }
                }
        }
        .disabled(state.busy || state.roots.isEmpty)
        .help(state.pendingCount > 0 ? "Read \(state.pendingCount) new files" : "Check for new or changed files")
    }

    var titleBlock: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if titleInToolbar { Text(state.section == .groups ? "Collections" : state.section.title).font(.system(size: 15, weight: .semibold)).fixedSize() }
            if state.section != .settings && !state.roots.isEmpty { folderMenu }
        }
        .padding(.leading, 6)
    }

    /// Most screens carry their own large title; the rest are named here.
    var titleInToolbar: Bool {
        switch state.section {
        case .library, .canvas, .history, .settings, .ask: return true
        case .groups: return state.collectionID == nil
        default: return false
        }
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
            Text(title).font(.system(size: 13))
        }
        .menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize()
        .foregroundStyle(.secondary).tint(.secondary)
        .focusEffectDisabled()
        .help("Choose which folder Sheaf shows. Your files stay where they are.")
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
            if let action, let run { Button(action, action: run) }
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
        ("Starting the local models", ["Checking local models"]),
        ("Reading files", ["Reading", "Looking at"]),
        ("Finding connections", ["Finding connections"]),
        ("Naming collections", ["Naming collection", "Finishing", "Thinking of clearer names"]),
    ]

    var current: Int? { ProgressPanel.steps.firstIndex { s in s.prefixes.contains { state.status.hasPrefix($0) } } }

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
            HStack(spacing: 8) {
                if let ping {
                    SIcon("checkmark.circle.fill").foregroundStyle(.green)
                    Text(ping.text)
                } else if let p = state.progress {
                    ProgressView(value: p).progressViewStyle(.circular).controlSize(.small)
                    Text("\(current.map { ProgressPanel.steps[$0].title } ?? "Working") · \(Int((p * 100).rounded()))%")
                } else {
                    ProgressView().controlSize(.small)
                    Text(current.map { ProgressPanel.steps[$0].title } ?? "Working")
                }
                SIcon("chevron.up").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
            .font(.callout)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(0.1)))
            .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .help("Show progress")
    }

    var panel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Working on this Mac").font(.headline)
                Spacer()
                if state.progress != nil { Button("Stop") { state.cancel() }.controlSize(.small) }
                Button { withAnimation(.easeOut(duration: 0.2)) { minimised = true } } label: {
                    SIcon("minus").font(.system(size: 14, weight: .semibold)).frame(width: 26, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Minimise")
            }
            if let ping {
                Label(ping.text, systemImage: "checkmark.circle.fill").font(.caption.weight(.medium)).foregroundStyle(.green)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(ProgressPanel.steps.enumerated()), id: \.offset) { i, s in
                    let done = (current ?? -1) > i, now = current == i
                    HStack(spacing: 8) {
                        Circle()
                            .fill(done ? Color.green : (now ? Theme.accent : Color.secondary.opacity(0.3)))
                            .frame(width: 7, height: 7)
                        // While the models still download, the second step says so, with the percentage: one card
                        // instead of a card and a pill on top of each other.
                        Text(i == 1 && state.settingUp ? "Downloading the AI models · \(Int(((state.setupFraction ?? 0) * 100).rounded()))%" : s.title)
                            .font(.callout.weight(now ? .semibold : .regular))
                            .foregroundStyle(now ? Color.primary : Color.secondary)
                        // What a finished step makes ready, one click away, while the rest carries on.
                        if let u = unlock(i), done || (now && i == 4) {
                            Spacer(minLength: 4)
                            Button(u.title) { u.go() }.buttonStyle(.sheafLink).font(.caption)
                                .scaleEffect(ping?.step == i ? 1.08 : 1).animation(.spring(duration: 0.35), value: ping?.step)
                        }
                    }
                }
            }
            if let p = state.progress {
                ProgressView(value: p).progressViewStyle(.sheafBar)
                HStack {
                    Text("\(Int((p * 100).rounded()))%" + (count.map { " · \($0)" } ?? "")).monospacedDigit()
                    Spacer()
                    if let s = state.secondsLeft { Text(timeLeft(s)) }
                }
                .font(.caption).foregroundStyle(.secondary)
            } else {
                ProgressView().progressViewStyle(.sheafBar)
            }
            if let d = detail, d.range(of: "^\\d+ of \\d+$", options: .regularExpression) == nil {
                Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            if state.resumedRun {
                Label("Picking up where it stopped. Everything already done is kept.", systemImage: "arrow.uturn.forward.circle.fill")
                    .font(.caption).foregroundStyle(Theme.accent).fixedSize(horizontal: false, vertical: true)
            }
            // A long first read (or a model download) is a good moment to see what Sheaf does.
            if ((state.secondsLeft ?? 0) > 60 || state.settingUp) && !state.isSample && SampleLibrary.available {
                OpenSampleButton().buttonStyle(.sheafLink).font(.caption)
            }
        }
        .padding(14)
        .frame(width: 290)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1)))
        .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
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
                    .accessibilityLabel(section.title)
                if !compact {
                    Text(section.title).font(.system(size: 15, weight: selected ? .semibold : .regular))
                    Spacer(minLength: 0)
                    if badge > 0 {
                        Text("\(badge)").font(.caption.weight(.medium)).monospacedDigit()
                            .foregroundStyle(selected ? Theme.ink : .secondary)
                    }
                }
            }
            .foregroundStyle(selected ? Theme.ink : Color.primary.opacity(0.8))
            .padding(.horizontal, compact ? 0 : 12).padding(.vertical, compact ? 0 : 8)
            .frame(width: compact ? 44 : nil, height: compact ? 40 : nil)
            .frame(maxWidth: .infinity, alignment: compact ? .center : .leading)
            .background {
                // The highlight slides from row to row instead of jumping.
                ZStack {
                    if selected {
                        RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.sage).matchedGeometryEffect(id: "sidebarPill", in: pill)
                    } else if hover {
                        RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.sage.opacity(0.45))
                    }
                }
                .frame(width: compact ? 44 : nil, height: compact ? 40 : nil)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hover = $0 }
        .help(section.title + (badge > 0 ? " (\(badge))" : ""))
    }
}

/// One collection in the sidebar: its colour, name and size.
struct SidebarCollection: View {
    let label: String
    let count: Int
    let color: Color
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Circle().fill(color).frame(width: 8, height: 8).frame(width: 24)
                Text(label.isEmpty ? "Naming" : label).font(.system(size: 14, weight: selected ? .semibold : .regular)).lineLimit(1)
                Spacer(minLength: 0)
                Text("\(count)").font(.note).monospacedDigit().foregroundStyle(selected ? Theme.ink : .secondary)
            }
            .foregroundStyle(selected ? Theme.ink : Color.primary.opacity(0.8))
            .padding(.horizontal, 12).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Theme.sage : (hover ? Theme.sage.opacity(0.45) : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hover = $0 }
        .help(label)
        .accessibilityLabel("\(label), \(count) files")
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
            .searchable(text: $state.query, placement: .toolbar, prompt: "Search")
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
