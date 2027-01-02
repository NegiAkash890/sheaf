import SwiftUI
import AppKit
import SheafCore
import QuickLookUI

enum Section: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case library = "Library"
    case search = "Search"
    case ask = "Ask"   // parked: built, switched off in the sidebar until it is ready to ship
    case groups = "Collections"
    case people = "People"
    case graph = "Graph"
    case canvas = "Canvas"
    case radar = "Radar"
    case organise = "Organise"
    case history = "History"
    case settings = "Settings"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .library: return "folder"
        case .search: return "magnifyingglass"
        case .groups: return "square.stack.3d.up"
        case .graph: return "point.3.connected.trianglepath.dotted"
        case .canvas: return "rectangle.connected.to.line.below"
        case .ask: return "text.bubble"
        case .people: return "person.2"
        case .radar: return "calendar.badge.clock"
        case .organise: return "folder.badge.gearshape"
        case .history: return "clock.arrow.circlepath"
        case .settings: return "gearshape"
        }
    }
    /// Each screen's colour, as in System Settings: easier to find at a glance.
    var tint: Color {
        switch self {
        case .overview: return .blue
        case .library: return .cyan
        case .search: return .indigo
        case .groups: return .orange
        case .graph: return .purple
        case .canvas: return .mint
        case .ask: return .teal
        case .people: return .pink
        case .radar: return .red
        case .organise: return .green
        case .history: return .brown
        case .settings: return .gray
        }
    }
}

struct RelatedFile: Identifiable {
    var id: Int64 { file.id }
    var file: FileRecord
    var relationships: [Relationship]
    var strength: Double
}

@MainActor
/// The status line and progress. They change many times a second while Sheaf reads, so they live apart from
/// AppState: only the status bar and the progress panel watch them, and the screens are not redrawn for each file.
final class Activity: ObservableObject {
    static let shared = Activity()
    @Published var status = "Add a folder to begin."
    @Published var progress: Double?
    @Published var liveRead = 0
}

@MainActor
final class AppState: ObservableObject {
    /// The main app's state, for small helpers (row hover) that must not observe all of it. Not the sample window's.
    static weak var current: AppState?
    let store: Store
    private(set) var ai = OllamaClient()

    /// Which tab the People screen opens on: person, organisation or place.
    @Published var peopleKind = "person" {
        didSet { if oldValue != peopleKind { navChanged(place { $0.peopleKind = oldValue }) } }
    }
    /// Who People shows, which book is open in Collections (-1 is "Not in a collection") and which folder in Library. They are kept
    /// here, not in the screens, so Back returns to them.
    @Published var openName: Int64? { didSet { if oldValue != openName { startsAtTop(openName.map { "name-\($0)" }); navChanged(place { $0.openName = oldValue }) } } }
    @Published var openBook: Int64? { didSet { if oldValue != openBook { startsAtTop(openBook.map { "book-\($0)" }); navChanged(place { $0.openBook = oldValue }) } } }
    /// The collection on the Canvas. It stays when you leave, so the Canvas is as you left it.
    @Published var openCanvas: Int64? { didSet { if oldValue != openCanvas { navChanged(place { $0.openCanvas = oldValue }) } } }
    @Published var openFolder: String? { didSet { if oldValue != openFolder { startsAtTop(openFolder.map { "library-" + $0 }); navChanged(place { $0.openFolder = oldValue }) } } }
    /// Who People should open on, when they were asked for by name.
    @Published var focusName: Int64?
    /// What ">" can jump to. See prepareOffers.
    @Published var quickNames = GraphNames()
    @Published var quickDates: [RadarItem] = []
    @Published var section: Section = .overview {
        didSet {
            guard oldValue != section else { return }
            hoveredFileID = nil      // rows of the screen we left never report the pointer leaving
            navChanged(place { $0.section = oldValue; $0.query = oldValue == .search ? query : "" })
            guard !navigating else { return }
            // Switching screens closes the file details, unless the switch is to show that file
            // (it was picked a moment ago, as "Show in Library" does).
            if Date().timeIntervalSince(selectionChangedAt) > 0.3 { selectedFileID = nil }
            // Leaving the Graph starts it from the top next time; Back still returns to where it was.
            if oldValue == .graph { graphPath = [] }
            if oldValue == .groups { openBook = nil }
            if oldValue == .library { openFolder = nil }
            if oldValue == .people { openName = nil }
        }
    }
    private var selectionChangedAt = Date.distantPast

    // MARK: Back and forward, as in a browser

    struct NavPlace: Equatable {
        var section: Section
        var graphPath: [GraphPlace]
        var libraryGroup: Int64?
        /// What was searched for, when the place is the search results, so Back and Forward bring it back.
        var query = ""
        var peopleKind = "person"
        var openName: Int64?
        var openBook: Int64?
        var openFolder: String?
        var openCanvas: Int64?
        /// The added folder that is shown, or nil for all of them.
        var root: Int64?
    }
    @Published private(set) var steps = StepHistory<NavPlace>()
    private var navBefore: NavPlace?
    private var navigating = false
    var navCurrent: NavPlace {
        NavPlace(section: section, graphPath: graphPath, libraryGroup: libraryGroup, query: section == .search ? query : "",
                 peopleKind: peopleKind, openName: openName, openBook: openBook, openFolder: openFolder,
                 openCanvas: openCanvas, root: selectedRoot)
    }
    /// Where we are, except for what has just changed.
    private func place(_ before: (inout NavPlace) -> Void) -> NavPlace { var p = navCurrent; before(&p); return p }
    /// For what a screen picks by itself, such as the first name in People: not a step to go back over.
    func quietly(_ work: () -> Void) { let was = navigating; navigating = true; work(); navigating = was }

    /// Sorting again makes new rows for the same collections. Whatever is open, and every place Back leads to, follows them.
    private func followBooks(from old: [Cluster]) {
        let now = Dictionary(clusters.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let gone = Dictionary(old.filter { now[$0.id] == nil }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        guard !gone.isEmpty, !clusters.isEmpty else { return }
        var known: [Int64: Int64] = [:]
        func new(_ id: Int64) -> Int64 {
            guard let c = gone[id] else { return id }
            if let k = known[id] { return k }
            let to = Cluster.successor(of: c, in: clusters)?.id ?? id
            known[id] = to
            return to
        }
        func moved(_ p: NavPlace) -> NavPlace {
            var p = p
            p.openBook = p.openBook.map(new); p.libraryGroup = p.libraryGroup.map(new); p.openCanvas = p.openCanvas.map(new)
            p.graphPath = p.graphPath.map { g in
                switch g {
                case .group(let id): return .group(new(id))
                case .files(let id): return .files(new(id))
                default: return g
                }
            }
            return p
        }
        let here = moved(navCurrent)
        quietly {
            if openBook != here.openBook { openBook = here.openBook }
            if openCanvas != here.openCanvas { openCanvas = here.openCanvas }
            if libraryGroup != here.libraryGroup { libraryGroup = here.libraryGroup }
            if graphPath != here.graphPath { graphPath = here.graphPath }
        }
        steps.update(moved)
        for (old, to) in known where old != to { for k in ["book-", "library-book-", "canvas-"] { LeftOff.shared.rename(k + "\(old)", to: k + "\(to)") } }
        navBefore = navBefore.map(moved)
    }

    /// What is opened anew starts at the top; on the way back it is where it was left.
    private func startsAtTop(_ key: String?) { if !navigating, let key { LeftOff.shared.forget(key) } }

    /// Several changes made together (say, a group and the screen it opens) count as one step.
    private func navChanged(_ before: NavPlace) {
        guard !navigating, navBefore == nil else { return }
        navBefore = before
        DispatchQueue.main.async { [weak self] in
            guard let self, let b = self.navBefore else { return }
            self.navBefore = nil
            self.steps.went(from: b, to: self.navCurrent)
        }
    }

    func goBack() { if let p = steps.goBack(from: navCurrent, fix: stillThere) { apply(p) } }
    func goForward() { if let p = steps.goForward(from: navCurrent, fix: stillThere) { apply(p) } }

    /// A step up inside a screen ("All collections", the arrow in the Graph). When that is where you came from it is the same as
    /// Back, so Forward returns, and Back does not lead in again.
    func stepUp(_ change: (inout NavPlace) -> Void) {
        var up = navCurrent
        change(&up)
        if steps.back.last == up { goBack(); return }
        navChanged(navCurrent)
        apply(up)
    }

    /// A place without the collections and files that are gone since.
    private func stillThere(_ p: NavPlace) -> NavPlace {
        guard !allClusters.isEmpty || !clusters.isEmpty else { return p }
        let known = Set(allClusters.map(\.id)).union(clusters.map(\.id)).union([GraphView.looseID])
        var p = p
        if let id = p.openBook, !known.contains(id) { p.openBook = nil }
        if let id = p.openCanvas, !known.contains(id) { p.openCanvas = nil }
        if let id = p.libraryGroup, !known.contains(id) { p.libraryGroup = nil }
        if let r = p.root, !roots.contains(where: { $0.id == r }) { p.root = nil }
        p.graphPath.removeAll {
            switch $0 {
            case .group(let id), .files(let id): return !known.contains(id)
            case .file(let id): return allFiles[id] == nil
            case .name: return false
            }
        }
        return p
    }

    private func apply(_ p: NavPlace) {
        navigating = true
        let elsewhere = p.root != selectedRoot
        if elsewhere { selectedRoot = p.root; highlightedGroup = nil }
        if elsewhere || p.section != section { selectedFileID = nil }      // details belong to the screen we leave
        libraryGroup = p.libraryGroup
        graphPath = p.graphPath
        peopleKind = p.peopleKind; openName = p.openName; openBook = p.openBook; openFolder = p.openFolder; openCanvas = p.openCanvas
        if p.section == .graph, case .file(let id)? = p.graphPath.last { selectedFileID = id }
        if p.section == .search, !p.query.isEmpty { query = p.query }
        section = p.section
        navigating = false
        if elsewhere { reload() }
        if p.section == .search, !p.query.isEmpty { runSearch() }
    }
    @Published var roots: [RootFolder] = []
    /// Counts changes to the file and group lists, so screens can reuse work that has not gone stale.
    private(set) var filesRevision = 0
    private(set) var clustersRevision = 0
    @Published var files: [FileRecord] = [] { didSet { filesRevision &+= 1 } }
    @Published var allFiles: [Int64: FileRecord] = [:] { didSet { everyRevision &+= 1 } }
    private var everyRevision = 0
    private let glanceKept = Kept<Int, Glance>(), waitingKept = Kept<Int, Int>()
    /// Counts and short lists of the files on screen.
    var glance: Glance { glanceKept.get(filesRevision) { Glance(files) } }

    /// Where each file on screen is, by collection: asked for every row of every list.
    private let homesKept = Kept<Int, [Int64: Int]>(), looseKept = Kept<[Int], Int>()
    private var homes: [Int64: Int] {
        homesKept.get(clustersRevision) {
            var out: [Int64: Int] = [:]
            for (i, c) in clusters.enumerated() { for f in c.memberIDs where out[f] == nil { out[f] = i } }
            return out
        }
    }
    /// Files in the collections on screen.
    var placedCount: Int { homes.count }
    /// Files that were read and are in no collection.
    var looseCount: Int {
        looseKept.get([filesRevision, clustersRevision]) { let h = homes; return glance.read.reduce(0) { $0 + (h[$1.id] == nil ? 1 : 0) } }
    }
    /// The collections that are easiest to make a first folder of.
    var easyToOrganise: [Cluster] {
        easyKept.get([everyRevision, clustersRevision]) { FirstSteps.easyToOrganise(clusters, paths: allFiles.mapValues(\.path)) }
    }
    private let easyKept = Kept<[Int], [Cluster]>()
    /// Lists the screens have worked out. Kept here, because a screen forgets everything when another is opened.
    let groupsCache = GroupsCache(), nodeCache = NodeCache(), offersKept = Kept<String, [QuickOffer]>()
    @Published var selectedRoot: Int64?
    /// The "Report a Problem" sheet, and a crash from last time waiting to be reported or dismissed.
    @Published var reportingProblem = false
    @Published var crashToReport: URL? = ProblemReport.newCrash()
    @Published var selectedFileID: Int64? { didSet { if selectedFileID != nil { selectionChangedAt = Date() } } }
    /// The status line. Kept in `Activity`, not here, so its many updates redraw only the views that show it.
    var status: String {
        get { Activity.shared.status }
        set {
            let oldValue = Activity.shared.status
            guard newValue != oldValue else { return }
            Activity.shared.status = newValue
            statusChanged(from: oldValue)
        }
    }
    private func statusChanged(from oldValue: String) {
        do {
            // A one-off message ("Undone: …", "Moved 3 files") goes back to the summary after a while,
            // so an old message is not mistaken for the current state.
            guard !busy, status != oldValue else { return }
            let shown = status
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let self, !self.busy, self.status == shown else { return }
                let line = self.summaryLine()
                if line != shown { self.status = line }
            }
        }
    }
    @Published var busy = false {
        didSet {
            guard oldValue, !busy, newsWaiting else { return }
            newsWaiting = false
            if !cancelFlag { readNews() }
        }
    }
    /// The last run was cut short (quit, crash, sleep, Stop) and this one carries on from it.
    @Published var resumedRun = false
    /// Files read so far in the current reading pass, before they are saved in a batch.
    var liveRead: Int {
        get { Activity.shared.liveRead }
        set { if Activity.shared.liveRead != newValue { Activity.shared.liveRead = newValue } }
    }
    var progress: Double? {
        get { Activity.shared.progress }
        set {
            let oldValue = Activity.shared.progress
            guard newValue != oldValue else { return }
            Activity.shared.progress = newValue
            if oldValue == nil || (newValue ?? 0) < (oldValue ?? 0) { progressSince = Date() }
        }
    }
    /// When the current step's progress started, for the time-left estimate.
    var progressSince = Date()

    /// Seconds left in the current step, once enough of it is done to tell.
    var secondsLeft: Double? {
        guard busy, let p = progress, p > 0.04, p < 1 else { return nil }
        return Date().timeIntervalSince(progressSince) * (1 - p) / p
    }
    @Published var alert: String?
    /// A short message shown inside the setup screens, where a normal alert would be hidden behind the sheet.
    @Published var setupNote: String?
    enum OllamaInstall: Equatable { case idle, working(String, Double?), failed(String) }
    @Published var ollamaInstall: OllamaInstall = .idle
    /// First-run setup (Ollama, then both models) running in the background.
    @Published var settingUp = false
    @Published var setupError: String?
    var setupPlan: [(name: String, mb: Double)] = []
    var ollamaStepDone = false

    @Published var clusters: [Cluster] = [] { didSet { clustersRevision &+= 1; followBooks(from: oldValue); lookForDoubts() } }
    private(set) var allClusters: [Cluster] = []
    /// The group picked out in the graph, if any.
    @Published var highlightedGroup: Int64?
    @Published var showInspector = UserDefaults.standard.object(forKey: "showDetails") as? Bool ?? true
    @Published var previewURL: URL?
    /// Bumped by Find (⌘F) so the search field opens and takes the cursor, from any screen.
    @Published var searchTick = 0
    @Published var relationships: [Relationship] = [] { didSet { tiesRevision &+= 1 } }
    private var tiesRevision = 0

    @Published var ollamaRunning = false
    @Published var installedModels: [String] = []
    @Published var chatModel = ""
    /// The model that looks at photos (nil when none is installed or descriptions are off).
    @Published var visionModel: String?
    @Published var visionModels: [String] = []
    @Published var undescribedPhotos = 0
    /// Photos the picture model has not looked at yet, and how far it has got while it is looking.
    @Published var photosWaiting = 0
    @Published var photoProgress: (done: Int, total: Int)?
    private var photoTask: Task<Void, Never>?
    private var stopPhotos = Flag()
    /// True once the model server has been asked what is installed.
    @Published var aiChecked = false
    @Published var setupDismissed = false
    /// Whether Apple's model can write names on this Mac.
    @Published var appleState = AppleModel.state
    /// The sheet that offers better names is open.
    @Published var choosingNames = false
    /// Models being downloaded, with progress 0...1 (nil while Ollama has not reported a size yet).
    @Published var pulls: [String: Double?] = [:]
    @Published var pullError: String?
    @Published var embedModel = ""

    /// What is typed in the search fields. See Typing.
    let typing = Typing()
    var query: String {
        get { typing.query }
        set { if typing.query != newValue { typing.query = newValue } }
    }
    @Published var hits: [SearchHit] = [] { didSet { moreShown = 0 } }
    /// How many of the weaker matches "Show more" has revealed.
    @Published var moreShown = 0
    /// Strong matches first, then as many weaker ones as have been asked for.
    var visibleHits: [SearchHit] { hits.filter { !$0.weak } + hits.filter { $0.weak }.prefix(moreShown) }
    /// Less close matches not shown yet, on the tab that is open.
    var hiddenHitCount: Int { max(0, hits.filter { $0.weak && (foundBy == nil || $0.foundBy.contains(foundBy!)) }.count - moreShown) }
    /// The Search screen can show only what was found one way: by text, by meaning, or by what a photo shows.
    @Published var foundBy: FoundBy?
    /// The ways the results on show were found, with how many files each. Fewer than two leave nothing to choose.
    var foundWays: [(way: FoundBy, count: Int)] {
        FoundBy.allCases.map { w in (w, listed(w).count) }.filter { $0.1 > 0 }
    }
    var listedHits: [SearchHit] { foundBy.map(listed) ?? visibleHits }
    private func listed(_ way: FoundBy) -> [SearchHit] {
        let mine = hits.filter { $0.foundBy.contains(way) }
        return mine.filter { !$0.weak } + mine.filter { $0.weak }.prefix(moreShown)
    }
    @Published var searching = false
    @Published var searched = false
    /// The words the current results were found for, so a stale list is never opened by mistake.
    @Published var hitsQuery = ""
    private var searchWork: Task<([SearchHit], [Thing]), Error>?
    private var searchRun = 0
    private var runningSearch = ""
    /// Names and groups related to the current search, and the one being browsed (if any).
    @Published var things: [Thing] = []
    @Published var scope: String?

    @Published var planID: Int64?
    @Published var planOps: [PlanOp] = [] { didSet { planRevision &+= 1 } }
    @Published var planFolders: [PlanFolder] = [] { didSet { planRevision &+= 1 } }
    private(set) var planRevision = 0
    /// The plan sorted into folders, as the Organise screen last drew it. A screen forgets everything when another is opened.
    var planLayout: (key: [Int], layout: OrganiseView.Layout)?
    var planKey: [Int] { [planRevision, clustersRevision] }
    /// Files Sheaf thinks belong in groups the user has shaped by hand.
    @Published var suggestions: [GroupSuggestion] = []
    /// Set to open Dispatch.
    @Published var dispatching: DispatchStart?
    /// The collection whose copies are looked through, and the files that are given names.
    @Published var copying: Cluster?
    @Published var naming: NamingStart?
    /// What could be put in order in the collections that were opened.
    @Published var tidy: [Int64: Tidy] = [:]
    /// A group that Groups should open and scroll to.
    @Published var focusGroup: Int64?
    /// When set, Library lists only this group's files.
    @Published var libraryGroup: Int64? {
        didSet { if oldValue != libraryGroup { startsAtTop(libraryGroup.map { "library-book-\($0)" }); navChanged(place { $0.libraryGroup = oldValue }) } }
    }
    /// The file under the pointer, so Space can preview it without a click first.
    var hoveredFileID: Int64?
    @Published var renameEnabled = false
    @Published var transactions: [FileTransaction] = []
    @Published var lastApplied: Int64?
    @Published var interrupted: [Int64] = []
    @Published var deepening: Set<Int64> = []

    /// A sample library: a disposable copy of invented files, for trying Sheaf on real screens while your
    /// own files are read. It never watches folders, never counts towards your usage, and is reset each time.
    let isSample: Bool

    init(sample: Bool = false) {
        // Website screenshots of the sample library run as a sample too (SHEAF_SHOT_SAMPLE with SHEAF_DB),
        // so nothing is re-read and nothing is watched.
        let shotSample = ProcessInfo.processInfo.environment["SHEAF_SHOT_SAMPLE"] != nil
        isSample = sample || shotSample
        let path = sample ? SampleLibrary.prepare() : (ProcessInfo.processInfo.environment["SHEAF_DB"] ?? Store.defaultPath())
        store = AppState.openStore(path)
        renameEnabled = store.setting("renameEnabled") == "1"
        firstSteps = isSample ? FirstSteps(done: Set(FirstStep.allCases), established: true) : store.firstSteps()
        interrupted = (sample || shotSample) ? [] : ((try? FileOperator(store: store).recoverInterrupted()) ?? [])
        if !isSample {
            watcher = FolderWatcher { [weak self] paths, more in
                guard let self else { return }
                let news = self.ownChanges.news(paths, under: self.roots.map(\.path))
                guard more || !news.isEmpty else { return }
                self.foldersChanged(more ? nil : news)
            }
            // A drive that comes back is looked at again, and one that leaves is shown as not connected.
            for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
                NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.drivesChanged() }
                }
            }
            applyShortcut()
        }
        // Read here and now, so the first thing the window shows is your books. A very large library follows a moment later.
        roots = (try? store.roots()) ?? []
        if store.fileCount() < 20_000 { firstLook() }
        reload()
        if !isSample {
            // Back from System Settings, perhaps with Apple Intelligence turned on; or macOS has finished getting it.
            NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkApple() }
            }
            Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in Task { @MainActor in if self?.waitingForApple == true { self?.checkApple() } } }.tolerance = 30
            NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.restSoon() }
            }
        }
        // Diagnostics: SHEAF_SECTION=Graph opens straight on one screen so each can be profiled alone.
        if let name = ProcessInfo.processInfo.environment["SHEAF_SECTION"], let sec = Section(rawValue: name) { section = sec }
        // SHEAF_AUTOSWITCH=Collections,Organise,Graph keeps flipping between screens, for repeatable profiling.
        if let list = ProcessInfo.processInfo.environment["SHEAF_AUTOSWITCH"] {
            let secs = list.split(separator: ",").compactMap { Section(rawValue: String($0)) }
            if !secs.isEmpty {
                var i = 0
                Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
                    Task { @MainActor in i += 1; self?.section = secs[i % secs.count] }
                }
            }
        }
        // Known without asking anyone, so nothing has to wait for the model server to answer.
        if AIConfig.readsByItself(store: store) { ai.embedModel = WordReader.name; embedModel = WordReader.name }
        followFolders()
        // What came, went or changed while Sheaf was closed. The look itself is a fraction of a second, and runs aside.
        if !isSample, watchFolders, !roots.isEmpty { foldersChanged(after: 1) }
        checkOldNames()
        makeRoom()
        Task {
            await refreshAI()
            // The writing model that was chosen needs its server. Nothing else starts it when Sheaf reads by itself.
            if !isSample, readsByItself, needsOllama, !ollamaRunning, findOllamaBinary() != nil {
                startOllama()
                for _ in 0..<15 where !ollamaRunning { try? await Task.sleep(for: .seconds(1)); await refreshAI(reconcile: false) }
            }
            guard !isSample, !dropProgramFiles() else { return }
            resumeNaming(); readPhotos()
        }
    }

    /// What was organised with an earlier version, or changed while Sheaf was closed, is shown the way it stands in its folder.
    private func followFolders() {
        guard !isSample else { return }
        let store = self.store
        Task {
            guard await Task.detached(priority: .userInitiated, operation: { (try? store.followKeptFolders()) ?? false }).value else { return }
            graphRevision += 1; chaptersRevision += 1
            reload()
        }
    }

    /// A minute after Sheaf was last in front, it gives back the memory that only makes the next thing quick.
    private func restSoon() {
        resting?.cancel()
        resting = Task {
            try? await Task.sleep(for: .seconds(60), tolerance: .seconds(15))
            guard !Task.isCancelled, !NSApp.isActive, !busy, !scanning, !changingFiles else { return }
            await rest()
        }
    }
    func rest() async {
        let store = self.store
        QuickLookThumbs.shared.rest()
        await Task.detached(priority: .utility) {
            store.forgetVectors(); SemanticSearch.rest(store); WordReader.shared?.rest()
            malloc_zone_pressure_relief(nil, 0)
        }.value
        warmedAt = .distantPast
    }
    private var resting: Task<Void, Never>?

    /// Makes the library smaller, while Sheaf is open but nobody is looking at it: vectors of an earlier version first, then the room
    /// that is left over in the file.
    private func makeRoom() {
        guard !isSample else { return }
        let store = self.store
        Task {
            try? await Task.sleep(for: .seconds(20))
            await Task.detached(priority: .background) { store.packOldVectors() }.value
            let own = ProcessInfo.processInfo.environment["SHEAF_DB"] == nil
            if own, !files.isEmpty { UserDefaults.standard.set(true, forKey: "libraryHadFiles") }
            for _ in 0..<240 {
                if !NSApp.isActive, !busy, !changingFiles, !scanning {
                    await Task.detached(priority: .background) { store.giveBackSpace() }.value
                    // Once a week, whether the library is whole. Damage deep inside shows itself only when that page is needed.
                    if own, await Task.detached(priority: .background, operation: { store.isDamaged(every: 7) }).value {
                        UserDefaults.standard.set(true, forKey: "libraryDamaged")
                        alert = "Sheaf found damage in its library. Your files are fine. Quit Sheaf and open it again, and it offers to start a fresh one."
                    }
                    return
                }
                try? await Task.sleep(for: .seconds(30), tolerance: .seconds(15))
            }
        }
    }

    /// Looks over the names in the library when there are new ones since last time. It used to hold up the window.
    private func checkOldNames() {
        guard !isSample else { return }
        let store = self.store
        Task {
            let n = await Task.detached(priority: .utility) { store.correctEntityTypesIfNeeded() }.value
            if n > 0 { namesRevision += 1; graphRevision += 1 }
        }
    }

    /// Once after an update: databases, logs and build files read by an earlier version leave the library, and the
    /// collections they were in are made again. True when that has been started.
    private func dropProgramFiles() -> Bool {
        guard store.setting("programFilesDropped") == nil, skipCodeFiles else { return false }
        let any = files.contains { DocKind.machineExtensions.contains($0.ext) }
        // Nobody asked for this run, so without the AI it waits for the next time Sheaf opens.
        guard !any || searchReady else { return false }
        store.setSetting("programFilesDropped", "1")
        if any { recheckFolders() }
        return any
    }

    /// Opens the library. When it cannot be opened, says so and offers what can be done, instead of closing without a word.
    private static func openStore(_ path: String) -> Store {
        while true {
            let problem: String
            // The names in it are checked once the window is there.
            // A library that was found damaged while Sheaf was open, or that lost all it had: an empty file would open as a new library.
            let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value
            let d = UserDefaults.standard, own = ProcessInfo.processInfo.environment["SHEAF_DB"] == nil
            let blank = own && size == 0 && d.bool(forKey: "libraryHadFiles")
            if blank || (own && d.bool(forKey: "libraryDamaged")) { d.set(false, forKey: "libraryDamaged"); problem = blank ? "The library is empty." : "A check found damage in it." }
            else { do { return try Store(path: path, correctNames: false) } catch { problem = "\(error)" } }
            let a = NSAlert()
            a.messageText = "Sheaf could not open its library"
            a.informativeText = "Your files are fine. Another copy of Sheaf may be open, or the library may be damaged. Starting fresh keeps the old library beside the new one and reads your folders again.\n\n\(problem)"
            a.addButton(withTitle: "Try Again")
            a.addButton(withTitle: "Quit")
            a.addButton(withTitle: "Start Fresh")
            switch a.runModal() {
            case .alertFirstButtonReturn: continue
            case .alertThirdButtonReturn:
                UserDefaults.standard.set(false, forKey: "libraryHadFiles")
                let stamp = Int(Date().timeIntervalSince1970)
                for ext in ["", "-wal", "-shm"] { try? FileManager.default.moveItem(atPath: path + ext, toPath: "\(path).old-\(stamp)\(ext)") }
            default: exit(0)
            }
        }
    }

    // MARK: Watching folders

    private var watcher: FolderWatcher?
    private var pendingRescan: DispatchWorkItem?
    /// What Sheaf moved or put back itself is known already: it must not start a run over the whole folder.
    private var ownChanges = OwnChanges()
    /// Files the folder watcher found since the last notice. Zero when the run was started by hand.
    var watchedNew = 0

    /// On by default: new and changed files are noticed and read without being asked.
    var watchFolders: Bool {
        get { store.setting("watchFolders") != "0" }
        set { store.setSetting("watchFolders", newValue ? "1" : "0"); objectWillChange.send(); reload() }
    }

    private func drivesChanged() {
        guard store.offlineRoots() != offlineRoots else { return }
        // The event stream does not follow a folder that was away when it was started.
        watcher?.stop()
        refusedRoots = []
        reload()
        foldersChanged()
    }

    /// What changed since the last look, and whether only a look at the whole folder will do.
    private var changedPaths = Set<String>(), wholeLook = false

    /// Something changed on disk. Wait a moment for the burst of changes to settle, then look at what changed (read-only) and
    /// read whatever is new. Without paths the whole folder is looked at.
    private func foldersChanged(_ paths: [String]? = nil, after wait: Double = 0.25) {
        if let paths { changedPaths.formUnion(paths) } else { wholeLook = true }
        pendingRescan?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.watchFolders else { return }
            // Try again after the current run.
            guard !self.busy, !self.changingFiles, !self.scanning else { self.foldersChanged([], after: 1.5); return }
            let list = Array(self.changedPaths), whole = self.wholeLook || list.isEmpty
            self.changedPaths = []; self.wholeLook = false
            if whole { self.scan { self.readNews() } } else { self.look(at: list) }
        }
        pendingRescan = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    /// A look at a few changed files. It takes a moment, so nothing on screen says it is going on.
    private func look(at paths: [String]) {
        scanning = true
        let store = self.store
        Task {
            let (seen, moved) = await Task.detached(priority: .userInitiated) { () -> (ScanSummary?, Bool) in
                let s = Scanner.scanChanged(store: store, paths: paths)
                return (s, s != nil && ((try? store.followKeptFolders()) ?? false))
            }.value
            if moved { graphRevision += 1; chaptersRevision += 1 }
            scanning = false
            guard let s = seen else { foldersChanged(after: 0); return }          // waits while something else is going on
            if !s.growing.isEmpty { foldersChanged(s.growing, after: 2) }       // still being written
            guard s.added + s.changed + s.removed + s.followed + s.returned > 0 else { return }
            reload()
            readNews()
        }
    }

    /// Reads what a look at the folders found.
    private var newsWaiting = false
    private func readNews() {
        let store = self.store
        Task { @MainActor in
            // Counted in the library itself: the lists on screen are refreshed a moment later.
            let ready = await Task.detached(priority: .userInitiated) { store.readable((try? store.pendingFiles()) ?? []).count }.value
            guard ready > 0 else { return }
            await refreshAI()
            // Nobody asked for this run, so a model that is not there is no reason for a message.
            guard searchReady else { readAhead(); return }
            // These may have come too late for the list that is being read now. They are next.
            guard !busy else { newsWaiting = true; return }
            watchedNew = ready
            runIndex()
        }
    }

    // MARK: Editing groups by hand

    // MARK: Undo

    /// The last change that can be undone, shown in a bar at the top with an Undo button (⌘Z).
    struct UndoNote: Identifiable {
        let id = UUID()
        let text: String
        let action: String
        let undo: () -> Void
        var date = Date()
        var undone = false
    }
    /// Shown at the top for 4 seconds; every note also goes into History, where it can still be undone.
    @Published var undoNote: UndoNote?
    /// Collection edits made this session, newest first (History). Undo restores the groups as they were
    /// before that edit, so only the newest edit not yet undone can be undone directly.
    @Published var editLog: [UndoNote] = []

    func offerUndo(_ text: String, action: String = "Undo", _ undo: @escaping () -> Void) {
        let note = UndoNote(text: text, action: action, undo: undo)
        undoNote = note
        editLog.insert(note, at: 0)
        if editLog.count > 50 { editLog.removeLast() }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if self.undoNote?.id == note.id { self.undoNote = nil }
        }
    }

    func runUndo() {
        guard let n = undoNote else { return }
        undoNote = nil
        undoEdit(n.id)
    }

    /// The newest edit not yet undone: the only one Undo can safely reverse.
    var undoableEditID: UUID? { editLog.first { !$0.undone }?.id }
    func undoEdit(_ id: UUID) {
        guard id == undoableEditID, let i = editLog.firstIndex(where: { $0.id == id }) else { return }
        editLog[i].undone = true
        if undoNote?.id == id { undoNote = nil }
        editLog[i].undo()
    }

    /// Every hand edit of groups goes through here: the groups are saved first, so it can be undone.
    private func groupChange(_ text: String, _ change: () throws -> Void) {
        let snap = try? store.takeGroupSnapshot()
        do {
            try change()
            discardStalePlan(); graphRevision += 1; reload()
            finish(.fix)
            if let snap {
                offerUndo(text) { [weak self] in
                    guard let self else { return }
                    do { try self.store.restoreGroupSnapshot(snap); self.discardStalePlan(); self.graphRevision += 1; self.chaptersRevision += 1; self.reload(); self.status = "Undone: " + text }
                    catch { self.alert = "\(error)" }
                }
            }
        } catch { alert = "\(error)" }
    }

    func groupName(_ id: Int64?) -> String {
        guard let id else { return "no collection" }
        let l = allClusters.first { $0.id == id }?.label ?? ""
        return l.isEmpty ? "a collection" : "“\(l)”"
    }

    func move(_ files: [Int64], toGroup id: Int64?) {
        // Let go over the collection they are in already, or taken out of none: nothing to change.
        let ids = files.filter { f in id == nil ? allClusters.contains { $0.memberIDs.contains(f) } : !(allClusters.first { $0.id == id }?.memberIDs.contains(f) ?? false) }
        guard !ids.isEmpty else { return }
        let what = ids.count == 1 ? (allFiles[ids[0]]?.name ?? "1 file") : "\(ids.count) files"
        groupChange(id == nil ? "Took \(what) out of their collection" : "Moved \(what) to \(groupName(id))") {
            if let id { try store.move(fileIDs: ids, toCluster: id) } else { try store.removeFromGroups(fileIDs: ids) }
            try store.recordCorrection(files: ids.count)
        }
    }

    /// Combines two groups. Nothing on disk changes.
    func mergeGroup(_ source: Int64, into target: Int64, name: String?) {
        let text = "Merged \(groupName(source)) into \(groupName(target))"
        groupChange(text) { try store.mergeCluster(source, into: target, name: name) }
    }

    /// Several group changes as one step, undone together.
    func regroup(_ text: String, _ change: (Store) throws -> Void) {
        groupChange(text) { try change(store) }
    }

    func newGroup(named name: String, with ids: [Int64]) {
        guard !ids.isEmpty else { return }
        groupChange("Made the collection “\(name)”") { try store.createGroup(label: name, fileIDs: ids) }
    }

    /// What Sheaf is not sure about, by collection. Worked out as each gets its name, so the question is there right away.
    @Published private(set) var doubts: [Int64: CollectionDoubt] = [:]
    private var doubtsSeen: [String: CollectionDoubt?] = [:]
    private var doubtsTask: Task<Void, Never>?

    private func doubtKey(_ c: Cluster) -> String { "\(c.label)|\(c.memberIDs.sorted().map(String.init).joined(separator: ","))" }

    private func lookForDoubts() {
        guard doubtsTask == nil else { return }         // looks again by itself when it is done
        let list = clusters.filter { !$0.label.isEmpty }
        let open = list.filter { doubtsSeen[doubtKey($0)] == nil }
        guard !open.isEmpty else { showDoubts(); return }
        let store = self.store, ai = self.ai, used = Set(list.map { $0.label.lowercased() })
        doubtsTask = Task { @MainActor in
            let found = await Task.detached(priority: .utility) { () -> [CollectionDoubt?] in
                let engine = ClusterEngine(store: store, ai: ai)
                return open.map { engine.doubt(about: $0, used: used) }
            }.value
            for (c, d) in zip(open, found) { doubtsSeen[doubtKey(c)] = .some(d) }
            doubtsTask = nil
            lookForDoubts()
        }
    }
    private func showDoubts() {
        var now: [Int64: CollectionDoubt] = [:]
        for c in clusters where !c.label.isEmpty { if let d = doubtsSeen[doubtKey(c)] ?? nil { now[c.id] = d } }
        if now != doubts { withAnimation(Motion.standard) { doubts = now } }
        if doubtsSeen.count > clusters.count * 4 + 200 {
            let keys = Set(clusters.map(doubtKey)); doubtsSeen = doubtsSeen.filter { keys.contains($0.key) }
        }
    }
    /// The collections with a question, the ones that may not belong together first, then by size.
    var doubtful: [Cluster] {
        clusters.filter { doubts[$0.id] != nil }.sorted {
            let x = doubts[$0.id] == .together, y = doubts[$1.id] == .together
            return x != y ? x : ($0.memberIDs.count, $1.id) > ($1.memberIDs.count, $0.id)
        }
    }
    /// The person answered: the name is right, or the files do belong together.
    func settleDoubt(_ c: Cluster) {
        if doubts[c.id] == .together { store.keepTogether(c.label) } else { store.keepName(c.label) }
        doubtsSeen[doubtKey(c)] = nil
        lookForDoubts()
    }

    // MARK: Chapters

    /// The contents page of the open collection, by collection. Nil until it is worked out.
    @Published private(set) var contents: [Int64: [ChapterLine]] = [:]
    @Published private(set) var chaptersRevision = 0

    /// Works out what each file says about itself, and from that the chapters. Off the main thread: it reads first pages.
    func loadContents(_ id: Int64) async {
        guard let c = clusters.first(where: { $0.id == id }), !c.label.isEmpty else { return }
        let files = c.memberIDs.compactMap { allFiles[$0] }.filter { !$0.missing }, store = self.store
        let lines = await Task.detached(priority: .userInitiated) {
            Chapters.contents(files.map(\.id), facts: store.facts(of: files), book: store.arrangedBook(c.label, files: files))
        }.value
        guard !Task.isCancelled, contents[id] != lines else { return }
        withAnimation(Motion.standard) { contents = contents.filter { k, _ in clusters.contains { $0.id == k } }; contents[id] = lines }
    }

    /// Every change to the inside of a collection goes through here, so each can be undone.
    private func changeChapters(_ c: Cluster, _ text: String, joining: [Int64] = [], _ edit: (inout ChapterBook) -> Void) {
        let before = store.chapterBook(c.label)
        // The change is made to what is on screen, also where Sheaf divided it by itself.
        var book = store.arrangedBook(c.label, files: c.memberIDs.compactMap { allFiles[$0] })
        let was = book
        edit(&book)
        guard book != was || !joining.isEmpty else { return }
        // Taken before anything changes, so one Undo takes all of it back: the chapters, the files that joined, and the keeping.
        let snap = try? store.takeGroupSnapshot()
        if !joining.isEmpty { try? store.move(fileIDs: joining, toCluster: c.id); graphRevision += 1 }
        store.saveChapterBook(book, for: c.label)
        try? store.keepArranged(c, before: before, now: book)
        reload()
        chaptersRevision += 1
        discardStalePlan()
        offerUndo(text) { [weak self] in
            guard let self else { return }
            if let snap { try? store.restoreGroupSnapshot(snap) } else { store.saveChapterBook(before, for: c.label) }
            graphRevision += 1; chaptersRevision += 1; discardStalePlan(); reload()
        }
    }
    func divide(_ c: Cluster, _ path: [String], by facet: Facet?) {
        changeChapters(c, facet == nil ? "Put \(path.last ?? c.label) back together" : "Divided \(path.last ?? c.label)") {
            $0.divide(path, by: facet)
        }
    }
    /// The answer "leave it": it is not asked again.
    func leaveWhole(_ c: Cluster, _ path: [String]) {
        var book = store.chapterBook(c.label)
        book.plan.change(path) { $0.settled = true }
        store.saveChapterBook(book, for: c.label)
        chaptersRevision += 1
    }
    /// Files dropped on a chapter. One from another collection joins this one first.
    func put(_ ids: [Int64], in path: [String], of c: Cluster) {
        let mine = Set(c.memberIDs), strangers = ids.filter { !mine.contains($0) }
        changeChapters(c, ids.count == 1 ? "Moved 1 file to \(path.last ?? c.label)" : "Moved \(ids.count) files to \(path.last ?? c.label)", joining: strangers) { b in
            for id in ids { b.placed[id] = path }
        }
    }
    func addChapter(_ name: String, in path: [String], of c: Cluster, with ids: [Int64] = []) {
        let name = PathSafety.sanitizeComponent(name)
        guard !name.isEmpty else { return }
        changeChapters(c, "Made the chapter \(name)") { b in
            let new = path + [name]
            if !b.own.contains(new) { b.own.append(new) }
            for id in ids { b.placed[id] = new }
        }
    }
    func renameChapter(_ path: [String], to name: String, of c: Cluster) {
        let name = PathSafety.sanitizeComponent(name)
        guard !name.isEmpty, !path.isEmpty else { return }
        changeChapters(c, "Renamed a chapter to \(name)") { $0.titles[ChapterBook.key(path)] = name == path.last ? nil : name }
    }
    func isOwnChapter(_ path: [String], of c: Cluster) -> Bool { !path.isEmpty && store.chapterBook(c.label).own.contains(path) }
    func chapterTitle(_ path: [String], of c: Cluster) -> String { store.chapterBook(c.label).title(path) }
    /// Only one the person made: its files go back to where they would be without it.
    func removeChapter(_ path: [String], of c: Cluster) {
        changeChapters(c, "Removed the chapter \(path.last ?? "")") { b in
            b.own.removeAll { $0.starts(with: path) }
            b.placed = b.placed.filter { !$0.value.starts(with: path) }
        }
    }

    /// What the card of a collection offers, leaving out the screen it is on.
    func bookActions(_ c: Cluster, here: Section) -> [StampAction] {
        var out: [StampAction] = []
        if here != .groups { out.append(StampAction("Open Collection", "square.stack.3d.up") { self.showGroup(c.id) }) }
        if here != .library { out.append(StampAction("Show in Library", "square.grid.2x2") { self.showInLibrary(group: c.id) }) }
        if here != .graph { out.append(StampAction("Show in Graph", "point.3.connected.trianglepath.dotted") { self.showInGraph(group: c.id) }) }
        out.append(StampAction("Make a Folder", "folder.badge.plus", off: c.label.isEmpty || !canPlan) { self.gather(c.id) })
        out.append(StampAction("Name Files", "pencil", off: c.memberIDs.isEmpty) { [self] in
            let files = c.memberIDs.compactMap { allFiles[$0] }, waiting = ClearerNames.waiting(files)
            nameFiles((waiting.isEmpty ? files : waiting).map(\.id), in: c)
        })
        out.append(StampAction("Find Copies", "doc.on.doc", off: c.memberIDs.count < 2) { self.copying = c })
        out.append(StampAction("Dispatch", "shippingbox", off: c.memberIDs.isEmpty) { self.dispatch(c.label, files: c.label.isEmpty ? c.memberIDs : []) })
        return out
    }

    func renameGroup(_ id: Int64, to name: String) {
        groupChange("Renamed \(groupName(id)) to “\(name)”") { try store.renameCluster(id, to: name) }
    }

    /// Bumped when something the Graph shows changes without changing groups or relationships.
    @Published var graphRevision = 0
    /// Goes up now and then while files are being read, so People and Radar fill in as Sheaf goes.
    @Published private(set) var readMark = 0
    private var readMarkAt = (files: 0, date: Date.distantPast)

    /// Where the Graph is: empty for the overview of all groups, then each step taken.
    @Published var graphPath: [GraphPlace] = [] {
        didSet { if oldValue != graphPath { startsAtTop(LeftOff.graph(graphPath)); navChanged(place { $0.graphPath = oldValue }) } }
    }
    /// The files the Graph is listing, in order, so arrow keys in Quick Look follow it.
    var graphOrder: [Int64] = []

    /// Opens the Graph centred on one file.
    func showInGraph(file id: Int64) { graphPath = [.file(id)]; selectedFileID = id; section = .graph }
    /// Opens the Graph inside one group.
    func showInGraph(group id: Int64) { graphPath = [.group(id)]; section = .graph }

    /// Names (people, places, organisations) found in the files on screen, and which files mention each.
    func graphNames() -> GraphNames {
        let scope = Set(files.filter { !$0.missing }.map(\.id))
        var byName: [Int64: [Int64]] = [:]
        let types = (try? store.entityTypes()) ?? [:]
        // Only real names: words the rules set aside ("Departs", "LTD") stay out, as on the Overview.
        let kinds: Set<String> = ["person", "place", "organisation"]
        for (e, fs) in (try? store.entityIndex()) ?? [:] where kinds.contains(types[e] ?? "") {
            let here = Array(fs).filter { scope.contains($0) }
            if !here.isEmpty { byName[e] = here }
        }
        return GraphNames(names: (try? store.entityNames()) ?? [:], types: types, files: byName)
    }

    /// Opens Search on every file that mentions a name.
    func showName(_ id: Int64) {
        if let e = try? store.entity(id) { show(entity: e) }
    }

    private var namesCache: (key: String, names: GraphNames)?
    /// Goes up when the names in the files may be others than before: something was read, checked, or came back.
    @Published private(set) var namesRevision = 0
    /// Moving files between collections changes no names, so the list is not worked out again for it.
    var namesKey: String { "\(files.count)-\(namesRevision)-\(readMark)" }
    /// Only the names that are certain (see NameChecker), for the People screen. Worked out in the background and kept.
    /// The checked names if they are already worked out for the current files, without waiting.
    func cachedConfidentNames() -> GraphNames? {
        guard let c = namesCache, c.key == namesKey else { return nil }
        return c.names
    }

    func confidentNames() async -> GraphNames {
        let key = namesKey
        if let c = namesCache, c.key == key { return c.names }
        let raw = await graphBundle().names
        let store = self.store
        let result: GraphNames = await Task.detached(priority: .userInitiated) {
            let cands = raw.files.compactMap { id, fs -> NameChecker.Candidate? in
                guard let n = raw.names[id], let t = raw.types[id] else { return nil }
                return NameChecker.Candidate(id: id, name: n, type: t, files: fs)
            }
            var out = GraphNames()
            for c in NameChecker.confident(cands, store: store) { out.names[c.id] = c.name; out.types[c.id] = c.type; out.files[c.id] = c.files }
            return out
        }.value
        namesCache = (key, result)
        return result
    }

    typealias GraphBundle = (insights: GraphInsights, names: GraphNames, bubbles: [Int64: BubbleLayout.Bubble])
    private var graphCache: (key: String, bundle: GraphBundle)?

    /// Insights, names and bubble layout for the folder on screen, worked out off the main thread and
    /// kept until something changes, so moving between Overview, Collections and Graph is instant the second time.
    private var graphKey: String {
        "\(relationships.count)-\(files.count)-\(clusters.map { "\($0.id):\($0.memberIDs.count)" }.joined(separator: ","))-\(selectedRoot ?? 0)-\(graphRevision)-\(readMark)"
    }
    /// The ready bundle if nothing changed since it was made, so a screen can fill in on its first frame.
    func graphBundleIfCached() -> GraphBundle? { graphCache.flatMap { $0.key == graphKey ? $0.bundle : nil } }

    func graphBundle() async -> GraphBundle {
        // The ties are read a moment after the lists. One look at both is enough.
        while tiesBehind, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(15)) }
        let key = graphKey
        if let c = graphCache, c.key == key { return c.bundle }
        let store = self.store, rel = relationships, cl = clusters, fs = files, looseID = GraphView.looseID
        let bundle: GraphBundle = await Task.detached(priority: .userInitiated) {
            let scope = Set(fs.filter { $0.status == .indexed && !$0.missing }.map(\.id))
            let pinned = Set(((try? store.pins()) ?? [:]).keys)
            let g = GraphInsights(relationships: rel, clusters: cl, scope: scope, pinned: pinned,
                                  dismissed: store.dismissedSuggestions().union(store.leftOutOfCollections()))
            let all = Set(fs.filter { !$0.missing }.map(\.id))
            var byName: [Int64: [Int64]] = [:]
            let types = (try? store.entityTypes()) ?? [:]
            let kinds: Set<String> = ["person", "place", "organisation"]
            for (e, ids) in (try? store.entityIndex()) ?? [:] where kinds.contains(types[e] ?? "") {
                let here = Array(ids).filter { all.contains($0) }
                if !here.isEmpty { byName[e] = here }
            }
            let names = GraphNames(names: (try? store.entityNames()) ?? [:], types: types, files: byName)
            var sizes = cl.compactMap { c -> (id: Int64, size: Int)? in
                let n = g.groupSize[c.id] ?? 0; return n > 0 ? (c.id, n) : nil }
            let loose = g.scope.filter { g.groupOf[$0] == nil }.count
            if loose > 0 { sizes.append((looseID, loose)) }
            return (g, names, BubbleLayout.compute(groups: sizes, links: g.groupLinks))
        }.value
        graphCache = (key, bundle)
        return bundle
    }

    /// The numbers on the Overview, read off the main thread and kept while nothing they count has changed.
    private var metricsKept: (key: String, value: LibraryMetrics)?
    var metricsKey: String { "\(files.count)-\(clusters.count)-\(graphRevision)-\(transactions.count)-\(historyRevision)-\(readMark)-\(busy)" }
    /// The last ones, even when newer ones are on their way: better than a row of zeros.
    var metricsIfKnown: LibraryMetrics? { metricsKept?.value }
    func metrics() async -> LibraryMetrics {
        let key = metricsKey, store = self.store
        if let m = metricsKept, m.key == key { return m.value }
        let m = await Task.detached(priority: .userInitiated) { store.metrics() }.value
        metricsKept = (key, m)
        return m
    }

    /// The dates Radar found, kept until something is read or a new day begins.
    private var radarKept: (key: String, items: [RadarItem])?
    var radarKey: String { "\(namesKey)-\(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)" }
    var radarIfKnown: [RadarItem]? { radarKept.flatMap { $0.key == radarKey ? $0.items : nil } }
    func radar() async -> [RadarItem] {
        let key = radarKey, store = self.store
        if let r = radarKept, r.key == key { return r.items }
        let items = await Task.detached(priority: .userInitiated) { store.radar() }.value
        radarKept = (key, items)
        return items
    }

    /// What the Graph shows for the folder on screen.
    func graphInsights() -> GraphInsights {
        let scope = Set(files.filter { $0.status == .indexed && !$0.missing }.map(\.id))
        let pinned = Set(((try? store.pins()) ?? [:]).keys)
        return GraphInsights(relationships: relationships, clusters: clusters, scope: scope, pinned: pinned,
                             dismissed: store.dismissedSuggestions().union(store.leftOutOfCollections()))
    }

    /// The user says a file stays where it is: stop suggesting it belongs in another group.
    func keepInGroup(fileID: Int64, notInto label: String) {
        try? store.dismissSuggestion(fileID: fileID, label: label)
        graphRevision += 1
        reload()
    }

    func accept(_ s: GroupSuggestion) { move([s.fileID], toGroup: s.clusterID) }
    func dismiss(_ s: GroupSuggestion) { try? store.dismissSuggestion(fileID: s.fileID, label: s.label); reload() }

    /// Opens Groups with one group expanded and in view.
    func showGroup(_ id: Int64) { focusGroup = id; openBook = id; section = .groups }

    /// Opens Library showing just one group's files.
    func showInLibrary(group id: Int64) { libraryGroup = id; selectedFileID = nil; section = .library }

    /// Proposes moving every file of one group, wherever it is, into a single folder.
    /// It is only a proposal: it opens in Organise for approval like any other plan.
    func gather(_ groupID: Int64) {
        guard let root = organiseRoot else { return }
        guard canPlan else { alert = "Sheaf is still busy with your files. Try again when it is done."; return }
        if let p = planID { try? store.setPlanStatus(p, "discarded") }
        makePlan(root: root.id, rename: false, onlyGroup: groupID)
    }
    /// A plan can be made now: not while files are read or moved, or another plan is on its way.
    var canPlan: Bool { !busy && !changingFiles && !proposing }

    func renamePlanFolder(_ folder: String, to name: String) {
        guard let pid = planID else { return }
        do { try store.renamePlanFolder(planID: pid, folder: folder, to: name); reload() } catch { alert = "\(error)" }
    }

    /// Sends proposed moves to another folder of the plan, or a new one. One step, with one Undo.
    func retarget(_ opIDs: [Int64], to folder: String) {
        let wanted = Set(opIDs)
        let ops = planOps.filter { wanted.contains($0.id) && ($0.dst as NSString).deletingLastPathComponent != folder }
        guard !ops.isEmpty, let plan = planID else { return }
        let what = ops.count == 1 ? (ops[0].dst as NSString).lastPathComponent : "\(ops.count) files"
        let text = "\(what) will go to “\(FolderTrail.tidy((folder as NSString).lastPathComponent))”"
        let snap = try? store.takeGroupSnapshot()
        do {
            let before = try store.retarget(opIDs: ops.map(\.id), toFolder: folder)
            graphRevision += 1; chaptersRevision += 1; reload()
            guard let snap else { return }
            offerUndo(text) { [weak self] in
                guard let self else { return }
                guard self.planID == plan else { self.alert = "The plan has changed since then, so this can’t be undone"; return }
                do {
                    try self.store.putBack(before, snapshot: snap)
                    self.graphRevision += 1; self.chaptersRevision += 1; self.reload(); self.status = "Undone: " + text
                } catch { self.alert = "\(error)" }
            }
        } catch { alert = "\(error)" }
    }

    /// Offered after you rename a paper whose kind has a naming recipe: name the others that way too?
    @Published var styleOffer: NameLearning.Offer?
    private var styleOfferFile: Int64?

    /// Renames one proposed move, and learns from it (see NameLearning).
    func renameOp(_ opID: Int64, to raw: String) {
        guard let op = planOps.first(where: { $0.id == opID }) else { return }
        do {
            try store.renamePlanOp(opID: opID, to: raw)
            styleOffer = try NameLearning.learn(store: store, fileID: op.fileID, newName: raw)
            styleOfferFile = op.fileID
            reload()
        } catch { alert = "\(error)" }
    }

    func adoptStyle(_ offer: NameLearning.Offer) {
        do {
            let changed = try NameLearning.adopt(store: store, offer)
            if let plan = planID { try store.refreshPlanNames(planID: plan, fileIDs: changed.subtracting(styleOfferFile.map { [$0] } ?? [])) }
            status = "\(changed.count) \(offer.kindPlural) now follow your naming."
            reload()
        } catch { alert = "\(error)" }
        styleOffer = nil
    }

    func letSheafDecide(_ ids: [Int64]) {
        try? store.unpin(fileIDs: ids)
        status = "These files will be regrouped automatically at the next check."
    }

    /// A proposed plan is built from the groups, so it is out of date once they change.
    private func discardStalePlan() {
        if planID != nil, planOps.contains(where: { $0.status == "proposed" }) { discardPlan() }
    }

    func didAppear() {
        if !isSample { AppState.current = self }
        installPreviewKeys()
        // Work out the People list in the background shortly after launch, so the first visit is instant.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, !self.files.isEmpty else { return }
            _ = await self.confidentNames()
        }
        Snapshotter.runIfRequested(state: self)
    }

    // MARK: Quick Look with arrow keys

    /// The Library's rows in the order they are shown (it filters locally).
    var libraryOrder: [Int64] = []
    /// Organise rows in the order they are shown, so the arrow keys in Quick Look follow the list on screen.
    var organiseOrder: [Int64] = []
    /// The same for People and Radar.
    var shownOrder: [Section: [Int64]] = [:]
    /// The open book as it is laid out: its parts from top to bottom, and how many files stand side by side.
    var bookGrids: [[Int64]] = []
    var bookColumns = 1
    private var previewKeyMonitor: Any?
    private var scrollMonitor: Any?

    /// The files of the current screen, in the order it lists them.
    var listOrder: [Int64] {
        switch section {
        case .search: return hits.map(\.file.id)
        case .library where !libraryOrder.isEmpty: return libraryOrder
        case .organise where !organiseOrder.isEmpty: return organiseOrder
        case .graph where !graphOrder.isEmpty: return graphOrder
        case .groups: return bookGrids.flatMap { $0 }
        case .library, .organise, .graph: return files.map(\.id)
        // Any other list would lead to a file that is nowhere on the screen.
        default: return shownOrder[section] ?? []
        }
    }

    /// While Quick Look is open, the arrow keys move to the previous or next file on screen and the preview follows, as in Finder.
    /// In a book, where files stand side by side, they go the way they point. Returns false when there is no preview.
    func stepPreview(_ key: GridSteps.Key) -> Bool {
        guard let url = previewURL else { return false }
        let inBook = section == .groups, grids = inBook ? bookGrids : [listOrder], order = grids.flatMap { $0 }
        // At either end, and for a file that is not in the list, the preview stays where it is.
        guard let now = order.first(where: { allFiles[$0]?.path == url.path }) ?? selectedFileID.flatMap({ order.contains($0) ? $0 : nil }),
              let to = GridSteps.next(from: now, key, in: grids, columns: inBook ? bookColumns : 1), let f = allFiles[to] else { return true }
        selectedFileID = f.id
        hoveredFileID = nil
        if FileManager.default.fileExists(atPath: f.path) { previewURL = URL(fileURLWithPath: f.path) }
        return true
    }

    private func installPreviewKeys() {
        guard previewKeyMonitor == nil else { return }
        // Rows that scroll away under a still pointer never say "pointer left", so forget the hover on scroll.
        // The next pointer move over a row sets it again.
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            MainActor.assumeIsolated { self?.hoveredFileID = nil }
            return event
        }
        previewKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return event }
            // M: send the chosen file somewhere else, unless a letter is being typed or a question is open.
            if event.charactersIgnoringModifiers == "m", !((event.window?.firstResponder as? NSTextView)?.isEditable ?? false),
               let w = event.window, w.canBecomeMain, w.attachedSheet == nil, w.sheetParent == nil {
                return MainActor.assumeIsolated { Moving.shared.askForChosen(self) } ? nil : event
            }
            let step: GridSteps.Key
            switch event.keyCode {
            case 49:                // space: Quick Look, unless a text field is being typed in
                if event.modifierFlags.contains(.shift) { return event }
                if let tv = event.window?.firstResponder as? NSTextView, tv.isEditable { return event }
                MainActor.assumeIsolated { self.togglePreview() }
                return nil
            case 123: step = .left
            case 124: step = .right
            case 125: step = .down
            case 126: step = .up
            default: return event
            }
            let handled = MainActor.assumeIsolated { self.stepPreview(step) }
            return handled ? nil : event
        }
    }

    // MARK: Data

    /// The lists every screen is made of, read and prepared in one go, away from the main thread. Its types are written out:
    /// older compilers give up on working them out for themselves in one long expression.
    private struct Snapshot: Sendable {
        let roots: [RootFolder], root: Int64?
        let allFiles: [Int64: FileRecord], files: [FileRecord], glance: Glance
        let allClusters: [Cluster], clusters: [Cluster]
        let transactions: [FileTransaction], planOps: [PlanOp]?, planFolders: [PlanFolder]?, offline: Set<Int64>
        let stamps: [String: BookStamp], cloths: [Int64: Int]
        /// The same as what is on screen already.
        let sameFiles: Bool, sameClusters: Bool

        init(store: Store, plan: Int64?, root wanted: Int64?, cloths n: Int, shown: (files: [FileRecord], all: Int, clusters: [Cluster])) {
            let folders: [RootFolder] = (try? store.roots()) ?? []
            let root: Int64? = folders.contains { $0.id == wanted } ? wanted : nil
            let everything: [FileRecord] = (try? store.files()) ?? []
            let mine: [FileRecord] = root == nil ? everything : everything.filter { $0.rootID == root }
            let every: [Cluster] = (try? store.clusters()) ?? []
            let books: [Cluster]
            if root == nil { books = every } else {
                // A folder is selected: every screen shows only what belongs to that folder.
                let inScope = Set(mine.map(\.id))
                books = every.compactMap { c in
                    var c = c; c.memberIDs = c.memberIDs.filter(inScope.contains); return c.memberIDs.isEmpty ? nil : c
                }
            }
            let kept = store.cloths(for: every.map(\.label), outOf: n)
            cloths = Dictionary(every.enumerated().map { i, c in (c.id, kept[c.label.lowercased()] ?? i % n) }, uniquingKeysWith: { a, _ in a })
            stamps = store.stamps()
            roots = folders; self.root = root
            allFiles = Dictionary(everything.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            sameFiles = root == nil && shown.all == everything.count && shown.files == mine
            files = mine
            glance = Glance(mine)
            allClusters = every; clusters = books
            sameClusters = shown.clusters == books
            transactions = (try? store.transactions()) ?? []
            planOps = plan.flatMap { try? store.planOps($0) }
            planFolders = plan.flatMap { try? store.planFolders($0) }
            offline = store.offlineRoots()
        }
    }

    /// What joins the files. There is much more of it, and only a few screens show it, so it is read after the lists.
    private struct Ties: Sendable {
        let relationships: [Relationship], ofFile: [Int64: [Int32]], suggestions: [GroupSuggestion]
        init(store: Store, inScope: Set<Int64>?) {
            var all: [Relationship] = (try? store.allRelationships()) ?? []
            if let inScope { all = all.filter { inScope.contains($0.a) && inScope.contains($0.b) } }
            relationships = all
            ofFile = Ties.index(all)
            let s: [GroupSuggestion] = (try? store.suggestions()) ?? []
            suggestions = inScope.map { i in s.filter { i.contains($0.fileID) } } ?? s
        }
        static func index(_ all: [Relationship]) -> [Int64: [Int32]] {
            var out: [Int64: [Int32]] = [:]
            for (i, r) in all.enumerated() { out[r.a, default: []].append(Int32(i)); out[r.b, default: []].append(Int32(i)) }
            return out
        }
    }

    private var reloadTicket = 0
    /// The lists on screen are newer than the ties.
    private var tiesBehind = false
    private let tiesKept = Kept<Int, [Int64: [Int32]]>()

    /// The first look at the library, before the window opens.
    private func firstLook() {
        apply(Snapshot(store: store, plan: nil, root: nil, cloths: Look.cloths.count, shown: ([], -1, [])), ownFiles: false, ownClusters: false)
    }

    /// Reads everything the screens need on a background thread, then applies it in one go on the
    /// main thread. A newer call supersedes an older one still in flight, so a burst of reloads costs one.
    func reload() {
        reloadTicket += 1
        let ticket = reloadTicket
        let store = self.store, pid = planID, root = selectedRoot, n = Look.cloths.count
        let shown = (files: files, all: allFiles.count, clusters: clusters), was = [filesRevision, everyRevision, clustersRevision]
        tiesBehind = true
        Task {
            let snap = await Task.detached(priority: .userInitiated) { Snapshot(store: store, plan: pid, root: root, cloths: n, shown: shown) }.value
            guard ticket == reloadTicket else { return }          // a newer reload is coming
            guard selectedRoot == root else { reload(); return }
            // Lists that did not change stay as they are, so what the screens worked out from them stands.
            apply(snap, ownFiles: snap.sameFiles && was[0] == filesRevision && was[1] == everyRevision,
                  ownClusters: snap.sameClusters && was[2] == clustersRevision)
            let scope = snap.root == nil ? nil : Set(snap.files.map(\.id))
            let ties = await Task.detached(priority: .userInitiated) { Ties(store: store, inScope: scope) }.value
            guard ticket == reloadTicket else { return }
            if relationships != ties.relationships { relationships = ties.relationships }
            tiesKept.put(tiesRevision, ties.ofFile)
            if suggestions != ties.suggestions { suggestions = ties.suggestions }
            tiesBehind = false
            if !busy { _ = await graphBundle() }           // ready before the Graph or Overview is opened
        }
    }

    private func apply(_ s: Snapshot, ownFiles: Bool, ownClusters: Bool) {
        objectWillChange.send()         // small things read straight from the library are shown again too
        if roots != s.roots { roots = s.roots }
        let offline = s.offline.union(refusedRoots)
        if offlineRoots != offline { offlineRoots = offline }
        if selectedRoot != s.root { selectedRoot = s.root }
        if !ownFiles { allFiles = s.allFiles; files = s.files }
        glanceKept.put(filesRevision, s.glance)
        allClusters = s.allClusters
        if stamps != s.stamps { stamps = s.stamps }
        clothOf = s.cloths
        if !ownClusters { clusters = s.clusters }
        if let h = highlightedGroup, !clusters.contains(where: { $0.id == h }) { highlightedGroup = nil }
        if let g = libraryGroup, !clusters.contains(where: { $0.id == g }) { quietly { libraryGroup = nil } }
        if transactions != s.transactions { transactions = s.transactions }
        if !roots.isEmpty { finish(.folder) }
        watcher?.watch(watchFolders ? roots.map { $0.path } : [])
        let ops = planID == nil ? planOps : s.planOps ?? [], folders = planID == nil ? [] : s.planFolders ?? []
        if planOps != ops { planOps = ops }
        if planFolders != folders { planFolders = folders }
        if !busy { status = summaryLine() }
        // One without a name is named at once, whatever left it that way. Tried once each, so it cannot go round in circles.
        let blank = Set(s.allClusters.filter { $0.label.isEmpty }.map(\.id))
        if !busy, aiChecked, !isSample, !blank.isSubset(of: triedToName) { triedToName.formUnion(blank); resumeNaming() }
    }
    private var triedToName = Set<Int64>()

    private var lastClusterRefresh = Date.distantPast
    /// Naming progress: re-read the collections at most twice a second, off the main thread.
    func refreshClustersThrottled(force: Bool = false) {
        guard force || Date().timeIntervalSince(lastClusterRefresh) > 0.5 else { return }
        lastClusterRefresh = Date()
        let store = self.store
        Task {
            var c = await Task.detached { (try? store.clusters()) ?? [] }.value
            // With one folder chosen, only its collections are shown, also while they are being named.
            if let root = self.selectedRoot {
                c = c.compactMap { c in
                    var c = c
                    c.memberIDs = c.memberIDs.filter { self.allFiles[$0]?.rootID == root }
                    return c.memberIDs.isEmpty ? nil : c
                }
            }
            if self.clusters != c { self.clusters = c }
        }
    }

    func summaryLine() -> String {
        guard !roots.isEmpty, let c = try? store.counts() else { return "Add a folder to begin." }
        var parts: [String] = []
        let offline = roots.filter { offlineRoots.contains($0.id) }
        if offline.count == 1 { parts.append("“\(offline[0].name)” is not connected") }
        if offline.count > 1 { parts.append("\(offline.count) folders are not connected") }
        if closedFolders > 0 { parts.append("\(closedFolders) \(closedFolders == 1 ? "folder" : "folders") could not be opened") }
        if onlyInCloud > 0 { parts.append("\(onlyInCloud) \(onlyInCloud == 1 ? "file is" : "files are") only in the cloud") }
        if c.pending > 0 { parts.append("\(c.pending) waiting to be read") }
        if c.pending > 0, let w = try? store.waitingInCollections(), !w.ready.isEmpty { parts.append("Collections will update when reading finishes") }
        if c.failed > 0 { parts.append("\(c.failed) could not be read") }
        if !clusters.isEmpty { parts.append("\(clusters.count) \(clusters.count == 1 ? "collection" : "collections")") }
        return parts.isEmpty ? "Ready" : parts.joined(separator: " · ")
    }

    var selectedFile: FileRecord? { selectedFileID.flatMap { allFiles[$0] } }
    var pendingCount: Int { waitingKept.get(everyRevision) { allFiles.values.reduce(0) { $0 + ($1.status == .pending ? 1 : 0) } } }

    func cluster(of id: Int64) -> Cluster? { homes[id].flatMap { clusters.indices.contains($0) ? clusters[$0] : nil } }
    func entities(of id: Int64) -> [Entity] { namesOfKept.get("\(id)-\(namesRevision)-\(everyRevision)") { (try? store.entities(fileID: id)) ?? [] } }
    private let namesOfKept = Kept<String, [Entity]>(), relatedKept = Kept<[Int], [RelatedFile]>()
    /// What goes with a file, the strongest first.
    func related(to id: Int64) -> [RelatedFile] {
        relatedKept.get([Int(id), tiesRevision, everyRevision]) {
            let ties = tiesKept.get(tiesRevision) { Ties.index(relationships) }
            var by: [Int64: [Relationship]] = [:]
            for i in ties[id] ?? [] { let r = relationships[Int(i)]; by[r.other(id), default: []].append(r) }
            return by.compactMap { (o, rs) in
                allFiles[o].map { RelatedFile(file: $0, relationships: rs.sorted { $0.kind > $1.kind }, strength: rs.reduce(0) { $0 + $1.weight }) }
            }.sorted { ($0.strength, $1.id) > ($1.strength, $0.id) }
        }
    }
    func membershipReason(_ id: Int64) -> String? {
        guard let c = cluster(of: id) else { return nil }
        if store.inKeptFolder(id) { return "You organised it into this collection's folder, so it stays here." }
        if (try? store.pins()[id]) != nil { return "You put it here, so Sheaf leaves it here." }
        if let label = cluster(of: id)?.label, let why = store.taughtReason(fileID: id, label: label) { return why }
        return try? ClusterEngine.explainMembership(fileID: id, cluster: c, store: store)
    }

    // MARK: Folders

    func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Add Folder"
        panel.message = "Sheaf only reads this folder. Nothing is moved or renamed until you approve a plan."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        addFolder(path: url.path)
    }

    func addFolder(path: String) {
        guard let id = try? store.addRoot(path: path) else { return }
        // With more than one folder, every screen shows all of them; counts never cover just the newest.
        selectedRoot = ((try? store.roots().count) ?? 1) > 1 ? nil : id
        scan()
    }

    /// A folder macOS would not let Sheaf read (the user said Don't Allow), shown in onboarding.
    @Published var deniedFolder: String?

    /// Adds a well-known folder such as Desktop or Documents. macOS asks the user first; the folder
    /// is only added if they allow it. The question blocks, so it is asked off the main thread.
    func addProtectedFolder(path: String) {
        deniedFolder = nil
        Task.detached {
            let allowed = (try? FileManager.default.contentsOfDirectory(atPath: path)) != nil
            await MainActor.run {
                if allowed { self.addFolder(path: path) } else { self.deniedFolder = path }
            }
        }
    }

    // MARK: First steps

    /// The small things a new person does first (see FirstSteps). Ticked by doing them.
    @Published private(set) var firstSteps = FirstSteps()
    /// The step ticked last while the app has been open, so the guide can say what came of it.
    @Published private(set) var lastStep: FirstStep?
    /// Shown once, right after the first file was found by searching: the keys that do the same from any app.
    @Published var shortcutTip = false

    /// Closing the guide says "I will find my own way", so nothing is held back after that.
    var guideClosed: Bool { UserDefaults.standard.bool(forKey: "hideNextSteps") }
    var offersOrganise: Bool { firstSteps.offersOrganise || guideClosed || planOps.contains { $0.status == "proposed" } }
    var offersWholeFolder: Bool { firstSteps.offersWholeFolder || guideClosed }

    func closeGuide() { UserDefaults.standard.set(true, forKey: "hideNextSteps"); objectWillChange.send() }

    func finish(_ step: FirstStep) {
        guard !isSample, !firstSteps.done.contains(step), store.finish(step) else { return }
        firstSteps = store.firstSteps(); lastStep = step
    }

    /// A file was found by searching and opened. Pass true when it was from the quick panel, where the shortcut is known already.
    func found(fromPanel: Bool = false) {
        guard !isSample, !firstSteps.done.contains(.find) else { return }
        finish(.find)
        if !fromPanel && quickPanelShortcut && !shortcutTaken { shortcutTip = true }
    }

    /// Opens a file in its own app. Used by double-click wherever a file is listed.
    func openFile(_ id: Int64) {
        if let f = allFiles[id] { NSWorkspace.shared.open(URL(fileURLWithPath: f.path)) }
    }

    /// Opens Privacy & Security › Files and Folders, where access can be given later.
    func openFolderPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Chooses which folder the lists show. Selecting a folder always brings the Library forward
    /// unless the current screen is itself folder-scoped.
    /// Chooses which folder every screen shows. The current screen stays where it is.
    func selectFolder(_ id: Int64?) {
        guard id != selectedRoot else { return }
        navChanged(navCurrent)
        selectedRoot = id
        selectedFileID = nil
        highlightedGroup = nil
        quietly { libraryGroup = nil; openFolder = nil; openBook = nil }
        reload()
    }

    /// The logos people chose, by lower-case collection name.
    @Published private(set) var stamps: [String: BookStamp] = [:]
    /// The logo on a collection's cover: the chosen one, or the one its name suggests.
    func stamp(_ label: String) -> BookStamp { stamps[label.lowercased()] ?? BookStamp.forName(label) }
    /// What the big books in Collections carry. Other screens keep their books plain, and a name that suggests nothing gets
    /// no logo at all, so a shelf is not covered in the same mark.
    func coverStamp(_ label: String) -> BookStamp? {
        if let chosen = stamps[label.lowercased()] { return chosen }
        let guess = BookStamp.forName(label)
        return guess == .wheat ? nil : guess
    }
    func hasChosenStamp(_ label: String) -> Bool { stamps[label.lowercased()] != nil }
    /// Nil lets Sheaf choose again.
    func setStamp(_ stamp: BookStamp?, for label: String) { store.setStamp(stamp, for: label); stamps = store.stamps(); graphRevision += 1 }

    /// Which cloth a collection is bound in, the same on every screen.
    func cloth(_ id: Int64) -> Int { clothOf[id] ?? 0 }
    private var clothOf: [Int64: Int] = [:]
    /// The cloth the next new collection would take: the one used least.
    var nextCloth: Int {
        var used = [Int](repeating: 0, count: Look.cloths.count)
        for c in allClusters { used[cloth(c.id) % used.count] += 1 }
        return used.indices.min { used[$0] < used[$1] } ?? 0
    }

    /// The same colour for a group on every screen, whichever folder is selected.
    func groupColor(_ id: Int64) -> Color {
        Palette.color(cloth(id))
    }

    var scopeName: String { roots.first { $0.id == selectedRoot }?.name ?? (roots.count == 1 ? roots[0].name : "All folders") }

    // MARK: Panels, preview, quick panel

    /// Brings the main window forward; set by whichever scene is on screen.
    var openMainWindow: (() -> Void)?

    func toggleInspector() { showInspector.toggle(); UserDefaults.standard.set(showInspector, forKey: "showDetails") }

    /// Space bar: Quick Look for the selected file, like Finder.
    func togglePreview() {
        if previewURL != nil {
            // The binding can say "open" after the panel was closed some other way. Then this press should open it again.
            let showing = QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible
            previewURL = nil
            if showing { return }
            DispatchQueue.main.async { [weak self] in self?.openPreview() }
            return
        }
        openPreview()
    }

    private func openPreview() {
        // The file under the pointer wins, so no click is needed first; otherwise the selection.
        let file = hoveredFileID.flatMap { allFiles[$0] } ?? selectedFile
        if let f = file, FileManager.default.fileExists(atPath: f.path) { previewURL = URL(fileURLWithPath: f.path) }
    }

    var quickPanelShortcut: Bool {
        get { UserDefaults.standard.object(forKey: "quickPanelShortcut") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "quickPanelShortcut"); objectWillChange.send(); applyShortcut() }
    }
    /// Carbon modifier bits: command 256, shift 512, option 2048, control 4096.
    var quickShortcutCode: Int { UserDefaults.standard.object(forKey: "quickShortcutCode") as? Int ?? 49 }
    var quickShortcutMods: Int { UserDefaults.standard.object(forKey: "quickShortcutMods") as? Int ?? (4096 | 2048) }
    var quickShortcutLabel: String { UserDefaults.standard.string(forKey: "quickShortcutLabel") ?? "⌃⌥Space" }
    /// Set when the saved shortcut could not be registered because another app already uses it.
    @Published var shortcutTaken = false
    /// Bumped each time the quick panel opens, so it can put the cursor back in its search field.
    @Published var quickPanelTick = 0

    func applyShortcut() {
        HotKey.shared.handler = { [weak self] in if let self { QuickPanel.shared.toggle(state: self) } }
        if quickPanelShortcut {
            shortcutTaken = HotKey.shared.register(code: UInt32(quickShortcutCode), modifiers: UInt32(quickShortcutMods)) != noErr
        } else { HotKey.shared.unregister(); shortcutTaken = false }
    }

    /// Tries a new shortcut. Keeps the old one and returns false if another app owns the new one.
    func setQuickShortcut(code: Int, mods: Int, label: String) -> Bool {
        let old = (quickShortcutCode, quickShortcutMods, quickShortcutLabel)
        let d = UserDefaults.standard
        if HotKey.shared.register(code: UInt32(code), modifiers: UInt32(mods)) == noErr {
            d.set(code, forKey: "quickShortcutCode"); d.set(mods, forKey: "quickShortcutMods"); d.set(label, forKey: "quickShortcutLabel")
            shortcutTaken = false; objectWillChange.send(); return true
        }
        HotKey.shared.register(code: UInt32(old.0), modifiers: UInt32(old.1))
        return false
    }
    func resetQuickShortcut() { _ = setQuickShortcut(code: 49, mods: 4096 | 2048, label: "⌃⌥Space") }

    var lookInsideProjects: Bool {
        get { store.setting("lookInsideProjects") == "1" }
        set { store.setSetting("lookInsideProjects", newValue ? "1" : "0"); objectWillChange.send() }
    }
    /// On by default: code and configuration files stay out of the library, so they are never grouped or moved.
    var skipCodeFiles: Bool {
        get { store.setting("skipCodeFiles") != "0" }
        set { store.setSetting("skipCodeFiles", newValue ? "1" : "0"); objectWillChange.send() }
    }
    /// Saves what is left out, then looks at the folders again, once whatever is running has finished. Nothing on disk is touched.
    func leaveOut(folders: [String], types: [String]) {
        guard Set(folders) != Set(store.leftOutFolders) || Set(types) != Set(store.leftOutTypes) else { return }
        store.leftOutFolders = folders
        store.leftOutTypes = types
        objectWillChange.send()
        Task {
            while busy { try? await Task.sleep(for: .seconds(1)) }
            recheckFolders()
        }
    }

    /// Looks at the folders again after what is left out has changed. Files that go are simply taken away: the collections are
    /// not made again. Files that come back return to where they were. Only new files, or ones with no place, are sorted.
    func recheckFolders() {
        guard !busy else { return }
        let store = self.store, before = (try? store.clusters()) ?? [], seen = Set(((try? store.files()) ?? []).map(\.id))
        scan { [weak self] in
            guard let self else { return }
            let back = ((try? store.files()) ?? []).filter { !seen.contains($0.id) }
            var placed = (try? store.placedFiles()) ?? []
            let known = store.looseWhenLeftOut, gone = seen.subtracting(((try? store.files()) ?? []).map(\.id))
            store.looseWhenLeftOut = known.union(gone.subtracting(placed))
            placed.formUnion(known)
            // One away for so long that what it said was forgotten has to be read again.
            let sort = back.contains { !placed.contains($0.id) || $0.status == .pending }
            self.busy = true
            Task {
                await Task.detached {
                    // Their links were dropped when they went.
                    let known = back.filter { $0.status == .indexed }.map(\.id)
                    if !known.isEmpty { try? RelationshipEngine(store: store).update(fileIDs: known) }
                    if !sort { _ = try? ClusterEngine(store: store, ai: OllamaClient()).nameAfterLeaving(since: before) }
                }.value
                self.busy = false
                if sort { self.runIndex(); return }
                self.graphRevision += 1
                self.reload()
                self.resumeNaming()
                self.readPhotos()
            }
        }
    }
    /// "5 folders, 2 file types", or empty when nothing is.
    var leftOutSummary: String {
        let f = store.leftOutFolders.count, t = store.leftOutTypes.count
        return [f == 0 ? nil : "\(f) \(f == 1 ? "folder" : "folders")", t == 0 ? nil : "\(t) \(t == 1 ? "file type" : "file types")"].compactMap { $0 }.joined(separator: ", ")
    }

    var skippedFolderCount: Int { store.skippedFolders().count }

    /// Asks first, and says which collections of the person's own lose files by it.
    func askToRemove(_ root: RootFolder) {
        let own = (try? store.ownCollections(with: root.id)) ?? []
        let some = own.prefix(3).map { "“\($0)”" }.joined(separator: ", ") + (own.count > 3 ? " and \(own.count - 3) more" : "")
        let lost = own.isEmpty ? "" : " Collections you made lose these files: \(some). Adding the folder again does not bring them back."
        Ask.run("Remove \(root.name) from Sheaf?", "Its files stay where they are. Sheaf only stops reading them." + lost, confirm: "Remove", art: .folder(root.path)) { [weak self] in self?.removeRoot(root.id) }
    }
    func removeRoot(_ id: Int64) {
        try? store.removeRoot(id)
        reload()
    }

    /// Added folders that cannot be read now, such as one on a drive that is not connected. Shown quietly beside their names.
    @Published var offlineRoots: Set<Int64> = []
    /// Folders inside the added ones that the last scan could not open.
    private var closedFolders = 0
    /// Files the last scan met whose content is only in iCloud or a similar service. Reading them would download them.
    private var onlyInCloud = 0
    /// Added folders the last scan could not read. macOS can refuse a folder that looks readable.
    private var refusedRoots: Set<Int64> = []

    func scan(reread: Bool = false, then: (() -> Void)? = nil) {
        guard !busy else { return }
        // Files are on the move just now, or being looked at: look a moment later, or one could be caught halfway.
        guard !changingFiles, !scanning else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.scan(reread: reread, then: then) }
            return
        }
        busy = true
        scanning = true
        status = "Scanning"
        let store = self.store
        Task.detached {
            // A folder that is not connected keeps its files as they are, and the others are scanned all the same.
            let total = Scanner.scanAll(store: store)
            if reread { _ = try? store.markReadablePending() }
            let moved = (try? store.followKeptFolders()) ?? false
            await MainActor.run {
                self.busy = false
                self.scanning = false
                self.closedFolders = total.unreadableFolders
                self.onlyInCloud = total.onlyInCloud
                self.refusedRoots = Set(total.offlineRoots)
                if moved { self.graphRevision += 1; self.chaptersRevision += 1 }
                self.reload()
                if total.added + total.changed + total.removed > 0 {
                    self.status += " · scan found \(total.added) new, \(total.changed) changed, \(total.removed) removed"
                }
                then?()
            }
        }
    }

    // MARK: AI

    func refreshAI(reconcile: Bool = true) async {
        func set<T: Equatable>(_ at: ReferenceWritableKeyPath<AppState, T>, _ v: T) { if self[keyPath: at] != v { self[keyPath: at] = v } }
        let client = await AIConfig.makeClient(store: store)
        ai = client
        set(\.ollamaRunning, await client.isRunning())
        set(\.installedModels, AppState.withApple((try? await client.installedModels()) ?? []))
        set(\.appleState, AppleModel.state)
        set(\.chatModel, client.chatModel)
        set(\.embedModel, client.embedModel)
        set(\.visionModel, client.visionModel)
        set(\.visionModels, client.visionModels)
        let library = store, looks = client.visionModel != nil, tag = client.pictureModel.map(OllamaClient.pictureTag)
        let (undescribed, waiting) = await Task.detached(priority: .userInitiated) {
            (looks ? ((try? library.undescribedImages().count) ?? 0) : 0, tag.map { (try? library.photosWithoutVector(tag: $0).count) ?? 0 } ?? 0)
        }.value
        set(\.undescribedPhotos, undescribed)
        set(\.photosWaiting, waiting)
        // Another reader than the one that made the vectors in the library: they are made again, from the text that is there.
        if reconcile, !isSample, Indexer.isStale(store, for: client), client.readsByItself || OllamaClient.has(client.embedModel, in: installedModels) {
            if ((try? store.counts().indexed) ?? 0) == 0 { store.setSetting("vectorsModel", OllamaClient.vectorsTag(client.embedModel)) } else { remakeVectors() }
        }
        set(\.aiChecked, true)
    }

    /// Files are read by Sheaf itself: nothing to install, start or download.
    var readsByItself: Bool { WordReader.isBuiltIn(embedModel) }
    /// Something Sheaf uses needs the model server: the search model, or a writing model that was chosen and downloaded.
    var needsOllama: Bool { !readsByItself || (store.setting("chatModel").map { $0 != AppleModel.name } ?? false) }
    /// A writing model is here and can be asked now.
    var writerReady: Bool { canWriteNames && (ollamaRunning || chatModel == AppleModel.name) }

    /// Another reader was chosen: what it makes of every passage takes the place of what the last one did, then the collections are sorted anew.
    private func remakeVectors() {
        guard !busy, !changingFiles else { return }
        busy = true; progress = 0; status = "Reading your files the new way"
        _cancel.value = false
        let store = self.store, ai = self.ai
        Task {
            let done = await Task.detached(priority: .userInitiated) { () -> Bool in
                let n = try? await Indexer(store: store, ai: ai).remakeVectors(progress: { d, t in
                    Task { @MainActor in if self.busy, self.timeToTell("remake") { self.progress = t == 0 ? nil : Double(d) / Double(t) } }
                }, isCancelled: { self.cancelFlag })
                guard n != nil, !self.cancelFlag else { return false }
                try? RelationshipEngine(store: store).rebuildAll()
                return true
            }.value
            busy = false; progress = nil
            graphRevision += 1
            if done { runIndex() } else { reload() }
        }
    }

    /// Progress is told for every file and every piece of a download. A few times a second is all anyone can see.
    private var toldAt: [String: Date] = [:]
    private func timeToTell(_ what: String) -> Bool {
        let now = Date()
        if let t = toldAt[what], now.timeIntervalSince(t) < 0.25 { return false }
        toldAt[what] = now
        return true
    }

    var describePhotos: Bool {
        get { store.setting("describeImages") != "0" }
        set {
            store.setSetting("describeImages", newValue ? "1" : "0"); objectWillChange.send()
            if !newValue { stopPhotos.value = true }
            Task { await refreshAI(); readPhotos() }
        }
    }

    // MARK: Photos found by what they show

    var pictureModelInstalled: Bool { OllamaClient.has(OllamaClient.pictureModel, in: installedModels) }
    /// Offered only next to the search model it shares its vectors with.
    var canSearchPhotos: Bool { OllamaClient.vectorsTag(embedModel) == OllamaClient.vectorsTag(OllamaClient.pictureModel) }
    /// Fetch the search model that also sees photos. Yes when the folder has pictures, unless it was unticked during setup.
    var wantsPhotoSearch: Bool {
        get { store.setting("wantsPhotoSearch").map { $0 == "1" } ?? files.contains { !$0.missing && TextExtractor.isImage(path: $0.path, uti: $0.uti) } }
        set { store.setSetting("wantsPhotoSearch", newValue ? "1" : "0"); objectWillChange.send() }
    }
    func getPhotoSearch() {
        store.setSetting("describeImages", "1")
        if readsByItself { startSetup(reader: OllamaClient.pictureModel) } else { download([OllamaClient.pictureModel]) }
    }
    /// The search model without sight, once the one with sight does its work.
    var oldSearchModelIsSpare: Bool { ai.pictureModel != nil && OllamaClient.has(OllamaClient.defaultEmbedModel, in: installedModels) }
    func removeOldSearchModel() {
        guard oldSearchModelIsSpare else { return }
        Task {
            do { try await ai.delete(OllamaClient.defaultEmbedModel) } catch { pullError = "\(error)" }
            await refreshAI()
        }
    }

    /// Looks at photos in the background when nothing else is running. Reading files comes first: it stops this
    /// after the photo in hand, and it carries on when the reading is done.
    /// With Sheaf's own reader, a picture model that is on this Mac describes the photos after everything has been read.
    private func describePhotosAside() {
        guard photoTask == nil, !busy, !isSample, ollamaRunning, readsByItself, describePhotos, ai.visionModel != nil else { return }
        let store = self.store, ai = self.ai, stop = Flag()
        stopPhotos = stop
        photoTask = Task { @MainActor in
            let n = await Task.detached(priority: .utility) {
                await Indexer(store: store, ai: ai).describePhotos(progress: { done, total in
                    Task { @MainActor in if self.photoTask != nil, self.timeToTell("photos") { self.photoProgress = (done, total) } }
                }, isCancelled: { stop.value })
            }.value
            photoTask = nil; photoProgress = nil
            if n > 0 { reload() }
        }
    }

    func readPhotos() {
        guard photoTask == nil, !busy, !isSample, ollamaRunning, ai.pictureModel != nil else { describePhotosAside(); return }
        guard photosWaiting > 0 else { sortPhotos(); return }
        let store = self.store, ai = self.ai, stop = Flag()
        stopPhotos = stop
        photoTask = Task { @MainActor in
            await Task.detached(priority: .utility) {
                await Indexer(store: store, ai: ai).readPictures(progress: { done, total in
                    Task { @MainActor in if self.photoTask != nil, self.timeToTell("photos") { self.photoProgress = (done, total) } }
                }, isCancelled: { stop.value })
            }.value
            photoTask = nil; photoProgress = nil
            await refreshAI(reconcile: false)
            if stop.value { readPhotos() } else { sortPhotos() }
        }
    }

    /// Puts photos into collections by what they show, once they have all been looked at. Document collections stay as they are.
    /// Waits while the user is looking over a plan, because the plan was made from the collections as they are now.
    func sortPhotos() {
        guard photoTask == nil, !busy, !changingFiles, !isSample, !planOps.contains(where: { $0.status == "proposed" }) else { return }
        let engine = ClusterEngine(store: store, ai: ai)
        guard engine.photosNeedSorting else { return }
        photoTask = Task { @MainActor in
            let moved = await Task.detached(priority: .utility) { (try? await engine.groupPhotos()) ?? 0 }.value
            photoTask = nil
            if moved > 0 { graphRevision += 1; reload() }
        }
    }
    func setVisionModel(_ m: String) { store.setSetting("visionModel", m); Task { await refreshAI() } }

    /// Queues photos that were read before a vision model was available, so the next
    /// read describes them. Nothing on disk changes.
    func queueUndescribedPhotos() {
        for id in (try? store.undescribedImages()) ?? [] { try? store.requeue(fileID: id) }
        undescribedPhotos = 0
        reload()
    }

    /// First-run setup is needed while the server or the search model is missing. Collections have plain names without a writing model.
    var needsSetup: Bool { aiChecked && !searchReady }

    // MARK: Who writes the names

    /// The writing model setup will use. Apple's when macOS has it and nothing else was chosen before.
    var writer: Writer {
        get {
            if let w = store.setting("writer").flatMap(Writer.init(rawValue:)), w != .apple || appleCanWrite { return w }
            return Writer.suggested(apple: appleState, chosen: store.setting("chatModel"), light: wantedTier == .light)
        }
        set {
            store.setSetting("writer", newValue.rawValue)
            if let t = newValue.tier { wantedTier = t }
            objectWillChange.send()
        }
    }
    /// Apple's model is here or on its way.
    var appleCanWrite: Bool { appleState == .ready || appleState == .gettingReady }
    /// Apple's model is the choice and macOS is still fetching it. Search works meanwhile; names come when it is ready.
    var waitingForApple: Bool { writer == .apple && appleState == .gettingReady && !OllamaClient.has(chatModel, in: installedModels) }
    /// The model setup would use as things are now.
    var plannedChat: String {
        guard writer != .apple else { return AppleModel.name }
        // A writing model already on this Mac is kept; otherwise the size chosen in setup is fetched.
        let here = !chatModel.isEmpty && chatModel != AppleModel.name && OllamaClient.has(chatModel, in: installedModels)
        let picked = store.setting("writer").flatMap(Writer.init(rawValue:))
        return here && (picked == nil || picked == .apple) ? chatModel : writer.model
    }
    /// What setup still has to download, in MB: Ollama and the search model. A writing model is offered afterwards.
    func setupMB(photos: Bool) -> Double {
        if readsByItself { return 0 }
        var mb = ollamaRunning || findOllamaBinary() != nil ? 0 : 185.0
        if !OllamaClient.has(embedModel.isEmpty ? OllamaClient.defaultEmbedModel : embedModel, in: installedModels) {
            mb += AppState.sizeMB(of: photos ? OllamaClient.pictureModel : OllamaClient.defaultEmbedModel)
        }
        return mb
    }
    /// Turned on in System Settings, or finished downloading, while Sheaf was open.
    func checkApple() {
        let now = AppleModel.state
        guard now != appleState else { return }
        appleState = now
        Task {
            if now == .ready, writer == .apple { store.setSetting("chatModel", AppleModel.name) }
            await refreshAI(reconcile: false)
            if now == .ready, writer == .apple { resumeNaming() }
        }
    }
    func openAppleIntelligenceSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension") { NSWorkspace.shared.open(u) }
    }

    /// Offered once to people who set Sheaf up before it could use Apple's model.
    var offersApple: Bool { aiChecked && appleState == .ready && chatTier != nil && OllamaClient.has(chatModel, in: installedModels) && store.setting("appleOffer") != "no" && !isSample }
    func answerAppleOffer(_ yes: Bool) {
        store.setSetting("appleOffer", "no")
        if yes { writer = .apple; setChatModel(AppleModel.name) }
        objectWillChange.send()
    }
    /// A downloaded writing model that Sheaf fetched and no longer needs.
    var spareWriter: ModelTier? {
        chatModel == AppleModel.name && appleState == .ready ? ModelTier.allCases.first { OllamaClient.has($0.model, in: installedModels) } : nil
    }
    func removeSpareWriter() {
        guard let t = spareWriter else { return }
        Ask.run("Remove Granite from this Mac?", "It frees \(t.size). Apple Intelligence keeps writing the names. You can download Granite again in Settings. Keep it if another app uses it.",
                confirm: "Remove", art: .sprig) { [weak self] in
            guard let self else { return }
            Task { do { try await self.ai.delete(t.model) } catch { self.pullError = "\(error)" }; await self.refreshAI(reconcile: false) }
        }
    }
    /// Gives every collection a new name with the writing model in use. Names typed by hand stay.
    func nameAgain() {
        guard !busy else { return }
        _ = try? ClusterEngine(store: store, ai: ai).dropGivenNames()
        reload(); resumeNaming()
    }

    /// Downloads models through Ollama, at the same time. The last reasoning model in the
    /// list becomes the one Sheaf uses.
    func download(_ models: [String], useChat: String? = nil) {
        let wanted = models.filter { pulls[$0] == nil }
        guard !wanted.isEmpty else { return }
        pullError = nil
        Task {
            await pullInParallel(wanted)
            if let c = useChat, OllamaClient.has(c, in: installedModels) { setChatModel(c) }
            await refreshAI()
            // Books with plain names get better ones from a writing model that has just arrived.
            if useChat != nil { resumeNaming() }
            readPhotos()
        }
    }

    /// Enough to read files and search them: the writing model only names collections, later.
    var searchReady: Bool { readsByItself || (ollamaRunning && OllamaClient.has(embedModel, in: installedModels)) }

    /// Apple's model counts as installed when macOS has it ready: nothing has to be downloaded.
    private static func withApple(_ list: [String]) -> [String] { AppleModel.state == .ready ? list + [AppleModel.name] : list }
    func setChatModel(_ m: String) {
        // The choice made here is the one setup starts from next time.
        if m == AppleModel.name { store.setSetting("writer", Writer.apple.rawValue) }
        else if let w = Writer.allCases.first(where: { $0 != .apple && OllamaClient.has($0.model, in: [m]) }) { store.setSetting("writer", w.rawValue) }
        else { store.setSetting("writer", "own") }
        store.setSetting("chatModel", m); ai.chatModel = m; chatModel = m
    }

    /// Which size of writing model the person wants. Remembered so setup and Settings agree, even before it is downloaded.
    var wantedTier: ModelTier {
        get { ModelTier(rawValue: store.setting("wantedTier") ?? "") ?? .bigger }
        set { store.setSetting("wantedTier", newValue.rawValue); objectWillChange.send() }
    }
    /// The size in use now; nil when the person chose their own model.
    var chatTier: ModelTier? { ModelTier.allCases.first { OllamaClient.has($0.model, in: [chatModel]) } }

    /// Switches to a size, downloading it first when it is not on this Mac yet.
    func chooseTier(_ t: ModelTier) {
        wantedTier = t
        if OllamaClient.has(t.model, in: installedModels) { setChatModel(t.model) }
        else if let w = Writer.allCases.first(where: { $0.tier == t }) { fetch([w], thenUse: w) }
    }

    func setEmbedModel(_ m: String) {
        guard m != embedModel else { return }
        Indexer.choose(m, in: store)
        Task { await refreshAI() }          // makes the vectors again when the two do not read alike
    }

    /// Installs Ollama inside Sheaf's own folder. Returns an error message, or nil when it worked.
    func installOllamaNow() async -> String? {
        ollamaInstall = .working("Starting", nil)
        do {
            _ = try await OllamaInstaller().install { message, fraction in
                Task { @MainActor in if case .working = self.ollamaInstall { self.ollamaInstall = .working(message, fraction) } }
            }
            ollamaInstall = .idle
            return nil
        } catch {
            ollamaInstall = .failed(error.localizedDescription)
            return error.localizedDescription
        }
    }

    /// For the Settings screens: install Ollama only, then start it.
    func installOllama() {
        if case .working = ollamaInstall { return }
        setupNote = nil
        Task {
            if await installOllamaNow() == nil {
                startOllama()
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                await refreshAI()
            }
        }
    }

    /// The search model being fetched to take over from Sheaf's own reader, kept so that Try Again goes on with it.
    private var setupReader: String?

    // MARK: First-run setup in the background

    static func sizeMB(of model: String) -> Double {
        let all = OllamaClient.embedChoices + [OllamaClient.pictureChoice] + OllamaClient.chatChoices
        guard let size = all.first(where: { $0.name == model })?.size else { return 800 }
        let number = Double(size.filter { "0123456789.".contains($0) }) ?? 800
        return size.uppercased().contains("GB") ? number * 1000 : number
    }

    func findOllamaBinary() -> String? {
        ["/opt/homebrew/bin/ollama", "/usr/local/bin/ollama", "/Applications/Ollama.app/Contents/Resources/ollama", OllamaInstaller.binary]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// 0...1 across everything setup is fetching, weighted by download size. Nil when nothing is running.
    /// Never goes backwards: unpacking Ollama after its download reports from zero again.
    private var setupHighWater = 0.0
    var setupFraction: Double? {
        guard settingUp, !setupPlan.isEmpty else { setupHighWater = 0; return nil }
        let f = rawSetupFraction
        setupHighWater = max(setupHighWater, f)
        return setupHighWater
    }
    private var rawSetupFraction: Double {
        let total = setupPlan.reduce(0) { $0 + $1.mb }
        var done = 0.0
        for item in setupPlan {
            if item.name == "ollama" {
                if ollamaStepDone { done += item.mb }
                else if case .working(_, let f) = ollamaInstall { done += item.mb * (f ?? 0) }
            } else if let entry = pulls[item.name] {
                done += item.mb * (entry ?? 0)
            } else if OllamaClient.has(item.name, in: installedModels) {
                done += item.mb
            }
        }
        return min(1, done / total)
    }

    /// One short phrase for what setup is doing now.
    var setupLabel: String {
        if case .working = ollamaInstall { return "Installing Ollama" }
        if !pulls.isEmpty { return "Downloading the AI models" }
        return "Starting the AI"
    }

    /// Installs Ollama if needed, starts it, then downloads the search model: enough to read, search and gather. Safe to call again after a failure.
    /// `reader` fetches a search model for someone whose files Sheaf reads itself, and changes to it once it is here.
    func startSetup(reader: String? = nil) {
        guard !settingUp else { return }
        let wanted = reader ?? setupReader
        guard wanted != nil || !readsByItself else {
            if OllamaClient.has(plannedChat, in: installedModels) { setChatModel(plannedChat) }
            if !isSample, !roots.isEmpty, !busy { understand() }
            return
        }
        setupReader = wanted
        settingUp = true
        setupError = nil; pullError = nil; setupNote = nil
        Task {
            await refreshAI()
            // With photo search chosen, one model is fetched for text and photos instead of the plain one.
            let plain = wanted ?? (embedModel.isEmpty ? OllamaClient.defaultEmbedModel : embedModel)
            let embed = wanted == nil && wantsPhotoSearch && canSearchPhotos && !OllamaClient.has(plain, in: installedModels) ? OllamaClient.pictureModel : plain
            let chat = plannedChat
            let needOllama = !ollamaRunning && findOllamaBinary() == nil
            var plan: [(name: String, mb: Double)] = []
            if needOllama { plan.append(("ollama", 185)) }
            if !OllamaClient.has(embed, in: installedModels) { plan.append((embed, AppState.sizeMB(of: embed))) }
            setupPlan = plan
            ollamaStepDone = !needOllama
            if !ollamaRunning {
                if needOllama {
                    if let e = await installOllamaNow() { setupError = e; settingUp = false; return }
                    ollamaStepDone = true
                }
                startOllama()
                var up = false
                for _ in 0..<30 {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    await refreshAI()
                    if ollamaRunning { up = true; break }
                }
                guard up else { setupError = "Ollama did not start. Try again."; settingUp = false; return }
            }
            if chat == AppleModel.name { setChatModel(chat) }
            if !OllamaClient.has(embed, in: installedModels) { await pullInParallel([embed]) }
            if OllamaClient.has(chat, in: installedModels) { setChatModel(chat) }
            if let wanted, OllamaClient.has(wanted, in: installedModels) { Indexer.choose(wanted, in: store); setupReader = nil }
            await refreshAI()
            if !searchReady || setupReader != nil { setupError = pullError ?? "A model did not finish downloading. Try again." }
            settingUp = false
            // Setup promised "Sheaf reads your folders": once the models are here, start reading the
            // folders chosen in setup instead of waiting for a click on Read Files.
            if searchReady, !isSample, !roots.isEmpty, !busy, files.contains(where: { $0.status == .pending && !$0.missing }) {
                understand()
            }
        }
    }

    /// Each model is put to work the moment it is on this Mac: the search model starts reading the chosen
    /// folders, the writing model names whatever collections are waiting. Neither waits for the other.
    func modelArrived(_ m: String) {
        guard !isSample, OllamaClient.has(m, in: installedModels), ollamaRunning else { return }
        if readsByItself, m.contains("embed") { return }          // the change to it comes at the end of its setup
        if m == embedModel || OllamaClient.has(embedModel, in: [m]) || (m == OllamaClient.pictureModel && !OllamaClient.has(embedModel, in: installedModels)) {
            if !busy, !roots.isEmpty, files.contains(where: { $0.status == .pending && !$0.missing }) { understand() }
        } else if OllamaClient.has(plannedChat, in: [m]) {
            setChatModel(plannedChat)
            if !busy { resumeNaming() }
        }
    }

    /// Downloads models at the same time and keeps each one's progress.
    func pullInParallel(_ models: [String]) async {
        let client = ai
        for m in models { pulls[m] = .some(nil) }
        await withTaskGroup(of: Void.self) { group in
            for m in models {
                group.addTask { @MainActor in
                    do {
                        try await client.pull(m) { fraction, _ in
                            Task { @MainActor in if self.pulls[m] != nil, self.timeToTell(m) { self.pulls[m] = .some(fraction) } }
                        }
                    } catch { self.pullError = "\(error)" }
                    self.pulls[m] = nil
                    if let list = try? await client.installedModels(), !list.isEmpty { self.installedModels = AppState.withApple(list) }
                    self.modelArrived(m)
                }
            }
        }
    }

    func startOllama() {
        let candidates = ["/opt/homebrew/bin/ollama", "/usr/local/bin/ollama", "/Applications/Ollama.app/Contents/Resources/ollama", OllamaInstaller.binary]
        guard let bin = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            alert = "Ollama was not found. Install it from ollama.com, then reopen Sheaf."
            setupNote = "Ollama is not installed yet. Choose Get Ollama, install it, then choose Start It."
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["serve"]
        // Memory on an 8 GB Mac: two requests at once (renaming is about 2x quicker than one, and a third adds no speed),
        // flash attention, and an 8-bit attention cache, which halves what each loaded model holds.
        var env = ProcessInfo.processInfo.environment
        env["OLLAMA_NUM_PARALLEL"] = "2"; env["OLLAMA_MAX_LOADED_MODELS"] = "2"
        env["OLLAMA_FLASH_ATTENTION"] = "1"; env["OLLAMA_KV_CACHE_TYPE"] = "q8_0"
        p.environment = env
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            await refreshAI()
        }
    }

    /// Asks first, then reads every file again with the current models and rebuilds relationships
    /// and groups. Files on disk are never touched. Photos that were already described keep their
    /// description, so this does not repeat the slow part.
    func rescanEverything() {
        guard !busy, !roots.isEmpty else { return }
        let n = (try? store.counts().total) ?? 0
        Ask.run("Read all \(n) files again?", "Sheaf reads every file again with the current AI and sorts them again. Collections you made or named keep their files, names and logos. The others may change. Your files are not changed. A large library takes a while.",
                      confirm: "Read Again", art: .wheat) { [weak self] in
            guard let self, !busy, !roots.isEmpty else { return }
            scan(reread: true) { [weak self] in self?.runIndex() }
        }
    }

    /// Scan, then understand every new or changed file, then refresh relationships and groups.
    /// Files that could not be read before get another try, as this was asked for by hand.
    func understand() {
        guard !busy, !changingFiles else { return }
        _ = try? store.requeueFailed()
        scan { [weak self] in self?.runIndex() }
    }

    private func runIndex() {
        guard !busy else { return }
        stopReading.value = true; stopPhotos.value = true
        // A run that started and never finished leaves this set; saved work is kept, so say so.
        resumedRun = UserDefaults.standard.bool(forKey: "sheafRunActive") && files.contains { $0.status == .indexed }
        UserDefaults.standard.set(true, forKey: "sheafRunActive")
        busy = true
        _cancel.value = false
        progress = 0
        status = "Getting ready"
        let store = self.store
        Task {
            // A look at the folders that began just before this may find more to read.
            while scanning { try? await Task.sleep(for: .milliseconds(30)) }
            await refreshAI()
            guard searchReady else {
                busy = false; progress = nil
                readAhead()
                alert = ollamaRunning
                    ? "A required model is not installed. Open Settings to see what is needed."
                    : "Ollama is not running. Open Settings and choose Start Ollama."
                status = summaryLine()
                return
            }
            let ai = self.ai, engine = namer()
            // The first time, books appear while the rest is still being read: after 40 files, then 160, 640 and so on. They have
            // plain names and are made again from everything at the end.
            let early = EarlyBooks(store: store, ai: ai)
            if early.isNew {
                status = "Looking for papers that belong together"
                await Task.detached(priority: .userInitiated) {
                    await early.quickly(isCancelled: { self.cancelFlag }) { await MainActor.run { self.reload() } }
                }.value
            }
            let summary = await Task.detached { () -> IndexSummary in
                let s = await Indexer(store: store, ai: ai).indexPending(newestFirst: true, progress: { p in
                    Task { @MainActor in
                        guard self.busy, self.timeToTell("reading") || p.done >= p.total else { return }
                        self.progress = p.total == 0 ? nil : Double(p.done) / Double(p.total)
                        self.liveRead = p.done
                        if !p.current.isEmpty { self.status = "Reading \(self.watchedNew > 0 ? "new files, " : "")\(p.done + 1) of \(p.total)" }
                        self.refreshFilesThrottled()
                    }
                }, pause: { sofar in
                    if await early.make(from: sofar.touched) { await MainActor.run { self.graphRevision += 1; self.reload() } }
                }, isCancelled: { self.cancelFlag })
                return s
            }.value
            status = "Finding connections"
            progress = nil
            let err: String? = await Task.detached {
                do {
                    if summary.touched.isEmpty, store.isSorted { return nil }          // nothing came, went or was changed
                    await Indexer(store: store, ai: ai).fillClusterVectors(isCancelled: { self.cancelFlag })
                    // Files removed on disk also change the graph, so refresh even when nothing new was read.
                    if !self.cancelFlag, try early.clear() { try RelationshipEngine(store: store).rebuildAll() }
                    else { try RelationshipEngine(store: store).update(fileIDs: summary.touched.sorted()) }
                    try await engine.recluster(progress: { done, total in
                        Task { @MainActor in
                            guard total > 0 else { return }
                            self.progress = Double(done) / Double(total)
                            self.status = done < total ? "Naming collection \(done + 1) of \(total)" : "Finishing"
                            self.refreshClustersThrottled()       // groups appear as they are named
                        }
                    }, isCancelled: { self.cancelFlag })
                    if !self.cancelFlag { store.rememberSorted() }
                    return nil
                } catch { return "\(error)" }
            }.value
            busy = false
            if !cancelFlag { UserDefaults.standard.set(false, forKey: "sheafRunActive") }
            resumedRun = false
            if !summary.touched.isEmpty { graphRevision += 1; namesRevision += 1 }      // names and dates from what was just read
            reload()
            finishedReading()
            // Collections made before the writing model arrived get their names now.
            if !cancelFlag { resumeNaming() } else { checkNames() }
            await refreshAI(reconcile: false)
            if !cancelFlag { readPhotos() }
            if let e = err ?? (summary.failed > 0 ? summary.firstError : nil) {
                alert = summary.failed > 0 ? "\(summary.failed) file(s) could not be understood. \(e)" : e
            }
        }
    }

    /// Collections left without a name (Sheaf quit while naming) are named at launch, and saved names are
    /// cleaned of people's names. Plain names are replaced once there is a writing model. Only when nothing else is running.
    func resumeNaming() {
        guard !busy, aiChecked else { checkNames(); return }
        let engine = namer()
        Task {
            // It goes through every name in the library, so not on the main thread.
            let (tidied, waiting) = await Task.detached(priority: .userInitiated) { ((try? engine.tidyNames()) ?? 0, !engine.waitingForNames().isEmpty) }.value
            guard !busy else { return }
            guard waiting else { if tidied > 0 { reload() }; checkNames(); return }
            // Stop was for the run it was pressed in, not for every one after it.
            _cancel.value = false
            busy = true; progress = 0; status = "Naming collections"
            stopPhotos.value = true
            _ = try? await engine.nameUnnamed(progress: { done, total in
                Task { @MainActor in
                    guard total > 0 else { return }
                    self.progress = Double(done) / Double(total)
                    self.status = done < total ? "Naming collection \(done + 1) of \(total)" : "Finishing"
                    self.refreshClustersThrottled()
                }
            }, isCancelled: { self.cancelFlag })
            busy = false; progress = nil
            graphRevision += 1
            reload()
            checkNames()
            readPhotos()
        }
    }
    /// Names collections with the writing model when there is one, and from the files' own words until then.
    private func namer() -> ClusterEngine {
        let engine = ClusterEngine(store: store, ai: ai)
        engine.plainNames = !(canWriteNames && (ollamaRunning || chatModel == AppleModel.name))
        return engine
    }
    /// A file name the person picked in a comparison: Organise suggests it. The file itself is not renamed.
    func keepName(_ name: String, for id: Int64) { try? store.saveSuggestedName(fileID: id, name, source: "you") }

    /// Asks the namer model what kind the most-mentioned names are (Python is not a person). Only when the
    /// model is already on this Mac and nothing else is running; answers are saved, so this is a few seconds once.
    private var checkingNames = false
    func checkNames() {
        guard !busy, !checkingNames, writerReady else { return }
        checkingNames = true
        let store = self.store, ai = self.ai
        Task {
            let n = await EntityVerifier(store: store, ai: ai).run()
            checkingNames = false
            if n > 0 { graphRevision += 1; namesRevision += 1 }
        }
    }

    nonisolated var cancelFlag: Bool { _cancel.value }
    private let _cancel = Flag()
    /// The last run was stopped by hand.
    var stopped: Bool { _cancel.value }
    func cancel() { _cancel.value = true; status = "Stopping after the current step" }
    private var refreshingFiles = false
    private var nextFileRefresh = Date.distantPast
    /// While reading: re-reads the file list off the main thread, one at a time, at most every second. A large
    /// library waits longer between refreshes, so they never take more than about a tenth of the time.
    private func refreshFilesThrottled() {
        guard !refreshingFiles, Date() >= nextFileRefresh else { return }
        refreshingFiles = true
        let store = self.store, ticket = reloadTicket, started = Date(), root = selectedRoot
        Task {
            typealias Lists = (all: [Int64: FileRecord], files: [FileRecord], glance: Glance, read: Int)
            let lists = await Task.detached(priority: .utility) { () -> Lists? in
                guard let everything = try? store.files() else { return nil }
                let mine = root == nil ? everything : everything.filter { $0.rootID == root }
                return (Dictionary(everything.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), mine, Glance(mine),
                        everything.reduce(0) { $0 + ($1.status == .indexed ? 1 : 0) })
            }.value
            refreshingFiles = false
            // A full reload started meanwhile is newer than this list.
            if let lists, ticket == reloadTicket, root == selectedRoot {
                allFiles = lists.all; files = lists.files
                glanceKept.put(filesRevision, lists.glance)
                let read = lists.read
                if section == .people || section == .radar, read != readMarkAt.files, Date().timeIntervalSince(readMarkAt.date) > 8 {
                    readMarkAt = (read, Date())
                    readMark += 1
                }
            }
            let took = Date().timeIntervalSince(started)
            nextFileRefresh = Date().addingTimeInterval(max(1, took * 10))
        }
    }

    /// "broad" (default) or "detailed": how finely collections are split.
    var collectionDetail: String {
        get { store.setting("collectionDetail") ?? "broad" }
        set { store.setSetting("collectionDetail", newValue); objectWillChange.send() }
    }

    /// Groups the files again from what is already known (no re-reading), then names new collections.
    func regroup() {
        guard !busy else { return }
        if let n = try? store.waitingInCollections().ready.count, n > 0 {
            Ask.run("Finish reading first?", "\(n) \(n == 1 ? "file in your collections is" : "files in your collections are") waiting to be read. Until then your collections stay as they are.",
                    confirm: "Read Now", art: .wheat) { [weak self] in self?.understand() }
            return
        }
        _cancel.value = false
        busy = true; progress = 0; status = "Sorting into collections"
        let engine = namer()
        Task {
            _ = try? await engine.recluster(progress: { done, total in
                Task { @MainActor in
                    guard total > 0 else { return }
                    self.progress = Double(done) / Double(total)
                    self.status = done < total ? "Naming collection \(done + 1) of \(total)" : "Finishing"
                    self.refreshClustersThrottled()
                }
            }, isCancelled: { self.cancelFlag })
            busy = false; progress = nil
            discardStalePlan(); graphRevision += 1; reload()
        }
    }

    var summariseEverything: Bool {
        get { store.setting("summariseEverything") == "1" }
        set { store.setSetting("summariseEverything", newValue ? "1" : "0"); objectWillChange.send() }
    }

    /// Writes a summary for one file on demand (when it is opened). Skipped while a
    /// full run is in progress so the two do not compete for the model.
    func deepen(_ id: Int64) {
        guard let f = allFiles[id], f.status == .indexed, !f.deep, f.extractMethod != "metadata",
              !busy, !deepening.contains(id), writerReady else { return }
        deepening.insert(id)
        let store = self.store, ai = self.ai
        Task {
            _ = try? await Task.detached { try await Indexer(store: store, ai: ai).deepen(fileID: id) }.value
            deepening.remove(id)
            if let fresh = try? store.file(id) {          // one row, not the whole library
                allFiles[id] = fresh
                if let i = files.firstIndex(where: { $0.id == id }) { files[i] = fresh }
            }
            if !busy { status = summaryLine() }
        }
    }

    func retry(_ id: Int64) { try? store.requeue(fileID: id); reload() }

    func explain(_ a: Int64, _ b: Int64) async {
        let store = self.store, ai = self.ai
        do {
            _ = try await Task.detached { try await Explainer(store: store, ai: ai).explainPair(a, b) }.value
            relationships = (try? store.allRelationships()) ?? []
        } catch { alert = "\(error)" }
    }

    // MARK: Search

    func runSearch() {
        activeThing = nil
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, !(searching && q == runningSearch) else { return }
        // The newest search is the one that matters: one still waiting for the model is dropped, so "pdfs" never queues behind "pd".
        searchWork?.cancel()
        searchWork = nil
        searchRun += 1
        let run = searchRun
        runningSearch = q
        // "@goa rent" looks for rent in one collection only. An "@" that names none is just left out.
        let mention = CollectionMention.parse(q, in: clusters)
        let members = mention.flatMap { m in clusters.first { $0.id == m.id }.map { Set($0.memberIDs) } }
        let ask = CollectionMention.withoutQuestionMark(mention?.rest ?? q).replacingOccurrences(of: "(^|\\s)@", with: "$1", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        if mention == nil && ask.isEmpty { hits = []; things = []; scope = nil; hitsQuery = q; searching = false; return }
        searching = true
        let store = self.store, ai = self.ai, patience: Double? = busy ? 2.5 : nil
        let work = Task.detached { () -> ([SearchHit], [Thing]) in
            let engine = SemanticSearch(store: store, ai: ai)
            if let mention, ask.isEmpty {
                return (try engine.files(for: Thing(kind: .group, refID: mention.id, name: mention.label, detail: "group", fileCount: members?.count ?? 0)), [])
            }
            // The words are looked up at once. The meaning needs the model, which may have to wake up first: when it takes longer
            // than a blink, what the words found is shown until the rest is there.
            let quick = Task.detached { try? await engine.search(ask, within: members, pictures: false, meaning: false) }
            let slow = Task {
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled, let first = await quick.value, !first.isEmpty, !Task.isCancelled else { return }
                await MainActor.run { self.showFirst(first, for: q, run: run) }
            }
            defer { slow.cancel(); quick.cancel() }
            let found = try await engine.search(ask, within: members, patience: patience)
            try Task.checkCancellation()
            return (found, mention == nil ? try engine.things(for: ask, hits: found) : [])
        }
        searchWork = work
        Task {
            let result = await work.result
            guard run == searchRun else { return }       // a newer search has taken over
            switch result {
            case .success(let (found, related)):
                if q != hitsQuery || scope != nil { foundBy = nil }
                hits = found; things = related; scope = nil; hitsQuery = q
                if foundWays.count < 2 { foundBy = nil }
            case .failure(let error): hits = []; things = []; if !(error is CancellationError) { alert = "\(error)" }
            }
            searching = false
            searched = true
            // The person kept typing while this ran: search again for what is there now.
            let now = query.trimmingCharacters(in: .whitespaces)
            if !now.isEmpty && now != q { runSearch() }
        }
    }

    /// What the words alone found, while the search by meaning is still at it.
    private func showFirst(_ found: [SearchHit], for q: String, run: Int) {
        guard run == searchRun, searching else { return }
        if q != hitsQuery || scope != nil { foundBy = nil; things = [] }
        hits = found; scope = nil; hitsQuery = q
        searched = true
    }

    /// Called when a search field gets the cursor: the first search is then as quick as the next.
    func warmSearch() {
        guard readsByItself || ollamaRunning || !aiChecked, Date().timeIntervalSince(warmedAt) > 240 else { return }
        warmedAt = Date()
        let engine = SemanticSearch(store: store, ai: ai)
        Task.detached(priority: .userInitiated) { await engine.warmUp() }
    }
    private var warmedAt = Date.distantPast

    /// Shows every file connected to a name or group.
    /// The name or group whose files Search is showing ("name-12", "group-3"), so its tag stays highlighted.
    @Published var activeThing: String?

    func show(_ thing: Thing) {
        activeThing = thing.id; foundBy = nil
        hits = (try? SemanticSearch(store: store, ai: ai).files(for: thing)) ?? []
        scope = thing.kind == .name ? "Files that mention \(thing.name)" : "Files in the collection “\(thing.name)”"
        searched = true
        section = .search
    }

    /// Opens Search on everything that mentions a name found in a file.
    func show(entity e: Entity) {
        let n = (try? store.fileIDs(entityID: e.id).count) ?? 0
        things = []
        show(Thing(kind: .name, refID: e.id, name: e.name, detail: e.type, fileCount: n))
    }

    /// Lists the files most like the given one.
    func findSimilar(to id: Int64) {
        guard let f = allFiles[id] else { return }
        foundBy = nil
        things = []
        section = .search
        // It takes the place of a search that is still going on, and gives way to a later one.
        searchWork?.cancel(); searchRun += 1; searching = false
        let engine = SemanticSearch(store: store, ai: ai), run = searchRun
        Task {
            let found = await Task.detached(priority: .userInitiated) { (try? engine.similar(to: id)) ?? [] }.value
            guard run == searchRun else { return }
            hits = found
            scope = "Files similar to \(f.name)"
            searched = true
        }
    }

    // MARK: Organise

    /// Reading, sorting, naming or setting up: an empty screen will fill by itself.
    var stillWorking: Bool { !isSample && !roots.isEmpty && (busy || settingUp) }

    var organiseRoot: RootFolder? { roots.first { $0.id == selectedRoot } ?? roots.first }

    /// Files are being moved, put back or trashed. Nothing else that reads or moves files starts meanwhile.
    @Published private(set) var changingFiles = false
    private var scanning = false
    @Published private var proposing = false

    /// Changes files off the main thread, so the window stays responsive, and hands the outcome back. A scan that is under way
    /// is let finish first: it would take a file caught halfway for a new one.
    private func changeFiles<T>(_ doing: String, touching paths: [String] = [], _ work: @escaping @Sendable () throws -> T, then: @escaping @MainActor (T) -> Void) {
        // One after another. A second request waits for the first: a click that does nothing, on Undo of all things, is not an answer.
        let first = !changingFiles
        if first { changingFiles = true }
        if !busy { status = doing }
        Task { @MainActor in
            if !first {
                while changingFiles { try? await Task.sleep(nanoseconds: 100_000_000) }
                changingFiles = true
            }
            while scanning { try? await Task.sleep(nanoseconds: 100_000_000) }
            ownChanges.add(paths)
            let outcome = await Task.detached(priority: .userInitiated) { Result { try work() } }.value
            ownChanges.add(paths, done: true)          // counted from when it was done
            changingFiles = false
            switch outcome {
            case .success(let value): then(value)
            case .failure(let error): alert = "\(error)"; reload()
            }
        }
    }

    func propose() {
        guard let root = organiseRoot, !busy, !changingFiles else { return }
        store.setSetting("renameEnabled", renameEnabled ? "1" : "0")
        let rename = renameEnabled, store = self.store, ai = self.ai
        guard rename else { makePlan(root: root.id, rename: false); return }
        // Clearer file names need a writing model: this is the moment to choose one. The plan comes meanwhile.
        if !canWriteNames, !waitingForApple, fetching == nil { choosingNames = true }
        // Clearer names need the reasoning model, but only for grouped files that have none yet.
        busy = true; progress = 0; status = "Thinking of clearer names"
        Task {
            await Task.detached {
                await Organizer(store: store).prepareNames(rootID: root.id, ai: ai) { done, total in
                    Task { @MainActor in
                        self.progress = total == 0 ? nil : Double(done) / Double(total)
                        self.status = "Thinking of clearer names: \(done + 1) of \(total)"
                    }
                }
            }.value
            // The plan is on its way before the run counts as over, or the screen would start one of its own.
            makePlan(root: root.id, rename: rename)
            busy = false; progress = nil
        }
    }

    /// Works a plan out in the background. `quiet` keeps a failure to itself, for a plan nobody asked for.
    /// `onlyGroup` plans one collection and then shows the plan.
    private func makePlan(root: Int64, rename: Bool, quiet: Bool = false, onlyGroup: Int64? = nil) {
        guard !proposing else { return }
        proposing = true
        // In a plan for the whole folder, collections that may not belong together are left where they are. One the person chose is not.
        let store = self.store, unsure = onlyGroup == nil ? Set(doubts.filter { $0.value == .together }.keys) : []
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { Result { try Organizer(store: store).propose(rootID: root, rename: rename, onlyGroup: onlyGroup, unsure: unsure) } }.value
            proposing = false
            switch outcome {
            case .success(let id):
                planID = id
                if !quiet { lastApplied = nil }
                reload()
                if onlyGroup != nil { section = .organise }
            case .failure(let error): if !quiet { alert = "\(error)" }
            }
        }
    }

    /// Opening Organise with collections but no plan builds one straight away from what is already known:
    /// folders from the collections, and any clearer names already worked out. No model is called, so it is
    /// quick. "Propose Again" with clearer names on is still what asks the model for new names.
    /// Not before a first collection has been organised: a plan for every file is no place to start.
    func proposeIfMissing() {
        guard offersWholeFolder, planID == nil, !busy, !changingFiles, !clusters.isEmpty, let root = organiseRoot else { return }
        makePlan(root: root.id, rename: renameEnabled, quiet: true)
    }

    // A tick only changes its own row, so nothing else is read again.
    func setApproved(_ op: PlanOp, _ on: Bool) { setApproved([op], on) }
    func setAllApproved(_ on: Bool) { setApproved(planOps, on) }
    func setApproved(_ ops: [PlanOp], _ on: Bool) {
        let ids = Set(ops.map(\.id))
        do { try store.setApproved(opIDs: Array(ids), on) } catch { alert = "\(error)"; reload(); return }
        var changed = planOps
        for i in changed.indices where ids.contains(changed[i].id) { changed[i].approved = on }
        planOps = changed
    }

    func discardPlan() {
        if let p = planID { try? store.setPlanStatus(p, "discarded") }
        planID = nil; planOps = []; planFolders = []
    }

    func applyPlan() {
        guard let pid = planID, !busy else { return }
        let store = self.store
        changeFiles("Moving files", { () -> FileOperator.ApplyResult in
            let r = try FileOperator(store: store).apply(planID: pid)
            _ = try? store.followKeptFolders()
            return r
        }) { [weak self] r in
            guard let self else { return }
            graphRevision += 1; chaptersRevision += 1
            if r.rolledBack {
                alert = "Something went wrong, so every change was undone. Nothing was moved. (\(r.error ?? ""))"
            } else if !r.stuck.isEmpty {
                // Undo stays on offer: the change is left open in History.
                if !interrupted.contains(r.txID) { interrupted.append(r.txID) }
                alert = "Something went wrong partway, and not everything could be put back. Undo is still in History.\n" + r.stuck.prefix(6).map { "• " + $0 }.joined(separator: "\n")
            } else {
                lastApplied = r.txID
                if r.moved > 0 { finish(.organise) }
                status = (r.moved == 1 ? "Moved 1 file" : "Moved \(r.moved) files") + (r.skipped.isEmpty ? "" : ", skipped \(r.skipped.count)")
            }
            reload()
            if r.stuck.isEmpty, !r.rolledBack, !r.skipped.isEmpty {
                alert = "\(r.skipped.count) file(s) were left where they are:\n" + r.skipped.prefix(6).map {
                    "• \(($0.op.src as NSString).lastPathComponent): \($0.reason)"
                }.joined(separator: "\n")
            }
        }
    }

    /// Gives files other names where they are, as one step with one Undo.
    func renameFiles(_ names: [(Int64, String)]) {
        guard !names.isEmpty else { return }
        // A plan knows files by where they are.
        if planID != nil { discardPlan() }
        let store = self.store
        changeFiles("Renaming files", { () -> [FileOperator.ApplyResult] in try FileOperator(store: store).rename(names.map { (fileID: $0.0, name: $0.1) }) }) { [weak self] results in
            guard let self else { return }
            graphRevision += 1; chaptersRevision += 1; historyRevision &+= 1
            reload()
            let good = results.filter { !$0.rolledBack && $0.moved > 0 }, n = good.reduce(0) { $0 + $1.moved }, changes = good.map(\.txID)
            if n > 0 {
                offerUndo(n == 1 ? "Renamed 1 file" : "Renamed \(n) files") { [weak self] in for t in changes { self?.rollback(t) } }
                if !busy { status = n == 1 ? "Renamed 1 file" : "Renamed \(n) files" }
            }
            let left = results.flatMap(\.skipped)
            if results.contains(where: \.rolledBack) { alert = "Something went wrong, so those files have their old names back." }
            else if !left.isEmpty { alert = "\(left.count) \(left.count == 1 ? "file kept its" : "files kept their") name:\n" + left.prefix(6).map { "• \(($0.op.src as NSString).lastPathComponent): \($0.reason)" }.joined(separator: "\n") }
        }
    }

    /// The last files moved to the Trash, for the "Put Back" bar.
    @Published var lastTrash: (tx: Int64, count: Int)?
    /// Things the person said they look for most (up to three). Stored on this Mac.
    @Published var wishes: [String] = UserDefaults.standard.stringArray(forKey: "wishes") ?? [] {
        didSet { UserDefaults.standard.set(wishes, forKey: "wishes") }
    }
    @Published var wishResults: [WishResult] = []
    @Published var wishesRunning = false

    /// Duplicates and leftover installers, found without any AI while the models download.
    @Published var quickWins: QuickWins?
    @Published var quickWinsProgress: (done: Int, total: Int)?
    private var quickWinsTask: Task<Void, Never>?

    /// Text read ahead of the models: words become searchable while the models download, and indexing
    /// later only has to embed. Stops as soon as indexing starts, which reads whatever is left itself.
    @Published var readAheadProgress: (done: Int, total: Int)?
    private var readAheadTask: Task<Void, Never>?
    private let stopReading = Flag()

    func readAhead() {
        guard readAheadTask == nil else { return }
        stopReading.value = false
        let store = self.store, ai = self.ai, stop = stopReading
        readAheadTask = Task { @MainActor in
            await Task.detached(priority: .utility) {
                // Papers that say what they are make books as they are read, before there is any AI on this Mac.
                var next = 40
                func books(_ done: Int, _ total: Int) {
                    guard done >= next || done >= total else { return }
                    next = max(next, done) * 3
                    if EarlyBooks.fromPapers(store: store) { Task { @MainActor in self.reload() } }
                }
                await Indexer(store: store, ai: ai).readAhead(progress: { done, total, _ in
                    books(done, total)
                    // Radar and the numbers on Home fill in as pages are read.
                    Task { @MainActor in
                        if done >= total || Date().timeIntervalSince(self.readMarkAt.date) > 8 { self.readMarkAt.date = Date(); self.readMark += 1 }
                    }
                    Task { @MainActor in if done >= total || self.timeToTell("ahead") { self.readAheadProgress = total == 0 || done >= total ? nil : (done, total) } }
                }, isCancelled: { stop.value })
            }.value
            self.readAheadProgress = nil; self.readAheadTask = nil
        }
    }

    /// A PDF to show at the page a search matched, with the words highlighted.
    @Published var pdfJump: PDFJump?

    /// Opens a search result: a PDF match with a known page opens at that page inside Sheaf,
    /// anything else opens in its own app.
    /// Remembers which file a search was for, so it comes first the next time.
    func learnPick(_ id: Int64, query: String) {
        guard scope == nil || section != .search else { return }
        try? store.recordPick(query: CollectionMention.parse(query, in: clusters)?.rest ?? query, fileID: id)
    }

    func openHit(_ h: SearchHit) {
        if !isSample { UsageTracker.shared.found(query: hitsQuery) }
        found()
        learnPick(h.file.id, query: hitsQuery)
        if let page = h.page, h.file.ext.lowercased() == "pdf" {
            pdfJump = PDFJump(path: h.file.path, page: page, terms: QueryParts.parse(hitsQuery).all)
        } else {
            openFile(h.file.id)
        }
    }

    func findQuickWins() {
        readAhead()
        guard quickWinsTask == nil else { return }
        let snapshot = files.filter { !$0.missing }
        guard !snapshot.isEmpty else { return }
        quickWinsTask = Task { @MainActor in
            let result = await Task.detached(priority: .utility) {
                QuickWins.analyse(files: snapshot) { done, total in
                    Task { @MainActor in if self.quickWinsTask != nil, self.timeToTell("wins") { self.quickWinsProgress = (done, total) } }
                }
            }.value
            self.quickWins = result; self.quickWinsProgress = nil; self.quickWinsTask = nil
        }
    }

    /// Moves every duplicate copy and leftover installer to the Trash, after the usual confirmation.
    func trashQuickWins() {
        guard let q = quickWins else { return }
        askToTrash(q.trashIDs)          // what is left to free is worked out again once they are gone
    }


    /// Asks, then moves files to the Trash. Never a permanent delete; undone from the bar, from History,
    /// or from the Trash in Finder.
    func askToTrash(_ ids: [Int64]) {
        let list = ids.compactMap { allFiles[$0] }.filter { !$0.missing }
        guard !list.isEmpty else { return }
        Ask.run(list.count == 1 ? "Move “\(list[0].name)” to the Trash?" : "Move \(list.count) files to the Trash?",
                      "You can put \(list.count == 1 ? "it" : "them") back with Put Back, from History, or from the Trash in Finder. Sheaf never deletes files outright.",
                      confirm: "Move to Trash", art: .files(list.prefix(2).map(\.path))) { [weak self] in
            guard let self else { return }
            guard list.allSatisfy({ self.allFiles[$0.id]?.path == $0.path && self.allFiles[$0.id]?.missing == false }) else {
                alert = "The files changed. Please review them again"
                return
            }
            // Sheaf may be reading or naming meanwhile, and that can take a while: a file goes when you say so. Only a move that is
            // under way is let finish first.
            Task { @MainActor in
                while self.changingFiles { try? await Task.sleep(for: .milliseconds(100)) }
                self.trashConfirmed(list)
            }
        }
    }

    /// Takes files off every list at once. The library is read again right after, but that can take a moment.
    private func takeOffLists(_ gone: Set<Int64>) {
        guard !gone.isEmpty else { return }
        files.removeAll { gone.contains($0.id) }
        var left = allFiles
        for id in gone { left[id] = nil }
        allFiles = left
        if hits.contains(where: { gone.contains($0.file.id) }) { hits.removeAll { gone.contains($0.file.id) } }
        clusters = clusters.map { c in var c = c; c.memberIDs.removeAll(where: gone.contains); return c }
    }

    private func trashConfirmed(_ list: [FileRecord]) {
        let store = self.store, ids = list.map(\.id), first = list[0].name
        changeFiles("Moving files to the Trash", touching: list.map(\.path), { () -> (FileOperator.TrashResult, Set<Int64>) in
            let r = try FileOperator(store: store).trash(fileIDs: ids, seen: list)
            return (r, Set(ids.filter { (try? store.file($0))?.missing == true }))
        }) { [weak self] outcome in
            guard let self else { return }
            let (r, gone) = outcome
            if let s = selectedFileID, ids.contains(s) { selectedFileID = nil }
            takeOffLists(gone)
            if quickWins != nil { quickWins = nil; findQuickWins() }
            graphRevision += 1; namesRevision += 1
            reload()
            if r.trashed > 0 {
                let tx = r.txID
                offerUndo(r.trashed == 1 ? "Moved “\(first)” to the Trash" : "Moved \(r.trashed) files to the Trash", action: "Put Back") { [weak self] in
                    self?.rollback(tx)
                }
                if !busy { status = r.trashed == 1 ? "Moved 1 file to the Trash" : "Moved \(r.trashed) files to the Trash" }
            }
            if !r.problems.isEmpty { alert = r.problems.joined(separator: "\n") }
        }
    }

    func undoTrash() {
        guard let t = lastTrash else { return }
        lastTrash = nil
        rollback(t.tx)
    }

    func rollback(_ tx: Int64) {
        if lastTrash?.tx == tx { lastTrash = nil }
        let store = self.store
        let moved = ((try? store.journal(txID: tx)) ?? []).flatMap { [$0.src, $0.dst] }
        changeFiles("Putting files back", touching: moved, { () -> (FileOperator.RollbackResult, Bool, Bool) in
            // Files coming back from the Trash need their relationships worked out again.
            let returning = ((try? store.journal(txID: tx)) ?? []).filter { $0.op == "trash" && $0.state == "done" }.compactMap(\.fileID)
            let r = try FileOperator(store: store).rollback(txID: tx)
            _ = try? store.followKeptFolders()
            if !returning.isEmpty { try? RelationshipEngine(store: store).update(fileIDs: returning) }
            return (r, !returning.isEmpty, returning.contains { (try? store.file($0))?.status == .pending })
        }) { [weak self] outcome in
            guard let self else { return }
            let (r, ties, unread) = outcome
            if ties { graphRevision += 1; namesRevision += 1 }
            if lastApplied == tx { lastApplied = nil }
            interrupted.removeAll { $0 == tx }
            planID = nil; planOps = []
            historyRevision &+= 1; graphRevision += 1; chaptersRevision += 1
            reload()
            if section == .search, !query.isEmpty { runSearch() }     // it belongs in the results again
            if unread { foldersChanged() }          // it went before it had been read
            if !busy { status = r.restored == 1 ? "Put 1 file back where it was" : "Put \(r.restored) files back where they were" }
            if !r.problems.isEmpty { alert = r.problems.joined(separator: "\n") }
        }
    }

    /// Bumped when something is put back, so the logbook refreshes.
    @Published var historyRevision = 0

    /// Puts the given logged files back, skipping any that are gone. Never raises an error for those.
    func putBack(tx: Int64, entries: [JournalEntry]) {
        if lastTrash?.tx == tx { lastTrash = nil }
        let store = self.store
        changeFiles("Putting files back", touching: entries.flatMap { [$0.src, $0.dst] }, { () -> (Int, Bool, Bool) in
            let op = FileOperator(store: store)
            var back = 0, trashed: [Int64] = []
            for e in entries where (try? op.putBack(txID: tx, entryID: e.id)) == true {
                back += 1
                if e.op == "trash", let f = e.fileID { trashed.append(f) }
            }
            if !trashed.isEmpty { try? RelationshipEngine(store: store).update(fileIDs: trashed) }
            _ = try? store.followKeptFolders()
            return (back, !trashed.isEmpty, trashed.contains { (try? store.file($0))?.status == .pending })
        }) { [weak self] outcome in
            guard let self else { return }
            let (back, ties, unread) = outcome
            if ties { graphRevision += 1; namesRevision += 1 }
            planID = nil; planOps = []
            graphRevision += 1; chaptersRevision += 1
            reload()
            historyRevision &+= 1
            if unread { foldersChanged() }
            if back > 0, !busy { status = back == 1 ? "Put 1 file back" : "Put \(back) files back" }
        }
    }

    func canPutBack(_ e: JournalEntry) -> Bool { FileOperator(store: store).canPutBack(e) }

    func journal(_ tx: Int64) -> [JournalEntry] { ((try? store.journal(txID: tx)) ?? []).filter { $0.op == "move" || $0.op == "trash" } }
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var v = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return v }
        set { lock.lock(); v = newValue; lock.unlock() }
    }
}
