import SwiftUI
import AppKit
import ImageIO
import SheafCore

/// Where the Graph is looking. The overview is the empty path.
enum GraphPlace: Hashable {
    /// One collection in the middle, with the collections it is tied to around it.
    /// `GraphView.looseID` stands for the files that are in no collection.
    case group(Int64)
    /// The same collection opened: its files, and what joins them.
    case files(Int64)
    /// One file, with what relates to it around it.
    case file(Int64)
    /// A person, place or organisation found in the files, with every file that mentions it.
    case name(Int64)
}

/// Names found in the files on screen, and which of those files mention each one.
struct GraphNames {
    var names: [Int64: String] = [:]
    var types: [Int64: String] = [:]
    var files: [Int64: [Int64]] = [:]
}

/// Places one bubble per group in the unit square: related groups drift together, bubbles never
/// overlap, larger groups sit near the middle. Deterministic.
enum BubbleLayout {
    struct Bubble { var centre: CGPoint; var radius: CGFloat }

    static func compute(groups: [(id: Int64, size: Int)], links: [GraphInsights.GroupLink], iterations: Int = 260) -> [Int64: Bubble] {
        guard !groups.isEmpty else { return [:] }
        let order = groups.sorted { ($0.size, $1.id) > ($1.size, $0.id) }
        let n = order.count
        // Area in proportion to the number of files.
        var r: [Double] = order.map { Double($0.size).squareRoot() }
        let area = r.reduce(0.0) { $0 + Double.pi * $1 * $1 }
        let s = (0.26 / max(area, 1e-6)).squareRoot()
        r = r.map { min(0.2, max(0.026, $0 * s)) }
        var x = [Double](repeating: 0, count: n), y = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let d = 0.33 * (Double(i) + 0.4).squareRoot() / Double(n).squareRoot(), a = Double(i) * 2.399963
            x[i] = 0.5 + d * cos(a); y[i] = 0.5 + d * sin(a)
        }
        let index = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1.id, $0) })
        let strongest = max(links.map(\.strength).max() ?? 1, 1e-6)
        let springs: [(Int, Int, Double)] = links.compactMap { l in
            guard let a = index[l.a], let b = index[l.b] else { return nil }
            return (a, b, l.strength / strongest)
        }
        for step in 0..<iterations {
            let heat = 1 - Double(step) / Double(iterations)
            var dx = [Double](repeating: 0, count: n), dy = [Double](repeating: 0, count: n)
            for (a, b, w) in springs {                                   // related groups attract
                let ex = x[b] - x[a], ey = y[b] - y[a]
                let dist = max(1e-4, (ex * ex + ey * ey).squareRoot())
                let gap = dist - (r[a] + r[b]) - 0.07
                guard gap > 0 else { continue }
                let f = 0.04 * w * gap
                dx[a] += ex / dist * f; dy[a] += ey / dist * f
                dx[b] -= ex / dist * f; dy[b] -= ey / dist * f
            }
            for i in 0..<n {                                             // gentle pull to the middle
                dx[i] += (0.5 - x[i]) * 0.012; dy[i] += (0.5 - y[i]) * 0.012
                x[i] += dx[i] * (0.4 + heat); y[i] += dy[i] * (0.4 + heat)
            }
            for _ in 0..<2 {                                             // no overlaps
                for i in 0..<n {
                    var j = i + 1
                    while j < n {
                        let ex = x[j] - x[i], ey = y[j] - y[i]
                        let dist = (ex * ex + ey * ey).squareRoot()
                        let need = r[i] + r[j] + 0.05
                        if dist < need {
                            let push = (need - dist) / 2
                            let ux = dist > 1e-3 ? ex / dist : cos(Double(i + j)), uy = dist > 1e-3 ? ey / dist : sin(Double(i + j))
                            x[i] -= ux * push; y[i] -= uy * push
                            x[j] += ux * push; y[j] += uy * push
                        }
                        j += 1
                    }
                }
            }
        }
        // Fit everything into the square.
        let x0 = (0..<n).map { x[$0] - r[$0] }.min()!, x1 = (0..<n).map { x[$0] + r[$0] }.max()!
        let y0 = (0..<n).map { y[$0] - r[$0] }.min()!, y1 = (0..<n).map { y[$0] + r[$0] }.max()!
        let span = max(x1 - x0, y1 - y0, 1e-6)
        let ox = (span - (x1 - x0)) / 2, oy = (span - (y1 - y0)) / 2
        var out: [Int64: Bubble] = [:]
        for (i, g) in order.enumerated() {
            out[g.id] = Bubble(centre: CGPoint(x: (x[i] - x0 + ox) / span, y: (y[i] - y0 + oy) / span), radius: CGFloat(r[i] / span))
        }
        return out
    }
}

/// Small square thumbnails of pictures, made on this Mac and kept in memory.
final class GraphThumbnails: @unchecked Sendable {
    static let shared = GraphThumbnails()
    private let lock = NSLock()
    private var cache: [String: NSImage] = [:]
    private var failed: Set<String> = []
    private let queue: OperationQueue = {
        let q = OperationQueue(); q.maxConcurrentOperationCount = 3; q.qualityOfService = .utility; return q
    }()

    /// A picture that is already made; never reads the file.
    func cached(_ path: String) -> NSImage? {
        lock.lock(); defer { lock.unlock() }
        return cache[path]
    }

    static let ready = Notification.Name("SheafThumbnailReady")
    private var asked: Set<String> = []

    /// For drawing code that cannot wait: queues the picture and says so when it is ready.
    func request(_ path: String) {
        lock.lock()
        let skip = cache[path] != nil || failed.contains(path) || !asked.insert(path).inserted
        lock.unlock()
        guard !skip else { return }
        queue.addOperation {
            if self.image(path) != nil { DispatchQueue.main.async { NotificationCenter.default.post(name: Self.ready, object: nil) } }
        }
    }

    /// Makes the picture on a background queue and hands it back.
    func load(_ path: String) async -> NSImage? {
        await withCheckedContinuation { cont in
            queue.addOperation { cont.resume(returning: self.image(path)) }
        }
    }

    /// Makes the picture now, on the calling thread. Only for code that is already off the main thread.
    func image(_ path: String) -> NSImage? {
        lock.lock()
        if let i = cache[path] { lock.unlock(); return i }
        if failed.contains(path) { lock.unlock(); return nil }
        lock.unlock()
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 96,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
            lock.lock(); failed.insert(path); lock.unlock(); return nil
        }
        let side = min(cg.width, cg.height)
        let square = cg.cropping(to: CGRect(x: (cg.width - side) / 2, y: (cg.height - side) / 2, width: side, height: side)) ?? cg
        let img = NSImage(cgImage: square, size: NSSize(width: side, height: side))
        lock.lock(); cache[path] = img; lock.unlock()
        return img
    }
}

/// The Graph: the shape of a library, explored by clicking.
///   All collections (books tied with string)  →  one book and what it is tied to  →  its files  →  one file (what relates to it, and why)
/// and from any file to the people, places and organisations it mentions. Every step can be undone
/// with Esc or the breadcrumb, every line explains itself on hover, and files can be dragged
/// onto another group to move them. Nothing on disk changes here.
struct GraphView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var highlight = HighlightState.shared
    @State private var thumbTick = 0
    @State private var insights: GraphInsights?
    @State private var names = GraphNames()
    @State private var bubbles: [Int64: BubbleLayout.Bubble] = [:]
    @State private var zoom: CGFloat = 1
    @State private var zoomStart: CGFloat?
    @State private var pan: CGSize = .zero
    @State private var panStart: CGSize?
    @State private var hover: CGPoint?
    @State private var draggingFile: Int64?
    @State private var dragPoint: CGPoint = .zero
    @State private var lastMove: (file: Int64, from: Int64?, to: Int64?)?
    @State private var transitionStart = Date.distantPast
    @State private var transitionOrigin: CGPoint?
    @State private var transitionIn = true
    @State private var animating = false
    @State private var keyIndex = -1
    @State private var findText = ""
    @State private var showLegend = false
    @State private var allMisplaced = false
    @FocusState private var findFocused: Bool
    @FocusState private var canvasFocused: Bool
    /// Files exist but none has been read with the current model yet.
    var rereading: Bool { !state.files.isEmpty && !state.files.contains { $0.status == .indexed && !$0.missing } }
    @AppStorage("graphHintStep") private var hintStep = 0
    static let looseID: Int64 = -1

    // MARK: Where we are

    /// The current step, or nil for the overview. Steps whose file, group or name has gone are skipped.
    var place: GraphPlace? {
        guard let g = insights else { return nil }
        for p in state.graphPath.reversed() where isValid(p, g) { return p }
        return nil
    }

    func isValid(_ p: GraphPlace, _ g: GraphInsights) -> Bool {
        switch p {
        case .group(let id), .files(let id): return id == GraphView.looseID ? g.scope.contains { g.groupOf[$0] == nil } : g.groupSize[id] != nil
        case .file(let id): return g.scope.contains(id)
        case .name(let id): return !(names.files[id] ?? []).isEmpty
        }
    }

    var groupName: [Int64: String] {
        kept.names.get(state.clustersRevision) {
            var m = Dictionary(state.clusters.map { ($0.id, $0.label.isEmpty ? "Name?" : $0.label) }, uniquingKeysWith: { a, _ in a })
            m[GraphView.looseID] = "Not in a collection"
            return m
        }
    }
    /// What the drawing needs for every book and every move of the pointer, worked out once per change.
    final class Drawn {
        let names = Kept<Int, [Int64: String]>(), sizes = Kept<Int, [Int64: Int]>(), order = Kept<Int, [Int64]>()
        let scene = Kept<SceneKey, Scene>()
        /// Goes up when there are other insights to draw.
        var turn = 0
    }
    struct SceneKey: Equatable { let turn: Int, clusters: Int, files: Int, place: GraphPlace?, size: CGSize, zoom: CGFloat, pan: CGSize }
    @State private var kept = Drawn()

    func color(_ group: Int64?) -> Color { group.map { $0 == GraphView.looseID ? Color.gray : state.groupColor($0) } ?? .gray }
    func fileName(_ id: Int64) -> String { state.allFiles[id]?.name ?? "File \(id)" }
    func title(_ p: GraphPlace) -> String {
        switch p {
        case .group(let id): return groupName[id] ?? "Collection"
        case .files(let id): return id == GraphView.looseID ? "Not in a collection" : "Files"
        case .file(let id): return fileName(id)
        case .name(let id): return names.names[id] ?? "Name"
        }
    }

    /// The band's title, the line under it, and the button that leads out of the Graph, for where we are.
    @ViewBuilder var band: some View {
        let g = insights
        switch place {
        case .none:
            let n = state.clusters.count
            InkHeader("Graph", detail: n > BookMap.limit ? "The \(BookMap.limit) largest collections, and the strongest strings between them" : "Your collections, tied where they have things in common", small: true) { HighlightMenu() }
        case .group(let id)?, .files(let id)?:
            let ties = g?.groupLinks.filter { $0.a == id || $0.b == id }.count ?? 0
            let count = g?.members(of: id == GraphView.looseID ? nil : id).count ?? 0
            InkHeader(groupName[id] ?? "Collection", detail: "\(count) \(count == 1 ? "file" : "files")" + (ties > 0 ? ", tied to \(ties) other \(ties == 1 ? "collection" : "collections")" : ""), small: true) {
                HStack(spacing: Gap.small) {
                    HighlightMenu()
                    Button("Open Collection") { state.showGroup(id) }.buttonStyle(.sheafLight)
                }
            }
        case .file(let id)?:
            let ns = g?.neighbours(of: id).count ?? 0
            InkHeader(fileName(id), detail: ns == 0 ? "Nothing else here shares meaning or names with this file" : "Related to \(ns) other \(ns == 1 ? "file" : "files")", small: true) {
                Button("Open the File") { state.openFile(id) }.buttonStyle(.sheafLight)
            }
        case .name(let id)?:
            let n = names.files[id]?.count ?? 0
            InkHeader(names.names[id] ?? "Name", detail: "Mentioned in \(n) \(n == 1 ? "file" : "files")", small: true) {
                Button("Show in Search") { state.showName(id) }.buttonStyle(.sheafLight)
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            band
            HSplitView {
                // Drag the divider to widen the list; the map keeps at least 400pt so it never gets cramped. Together
                // with the open sidebar they fit the smallest window (1120pt).
                panel.frame(minWidth: 260, idealWidth: 300, maxWidth: 380)
                VStack(spacing: 0) {
                    topBar.zIndex(1)
                    if rereading && state.stillWorking {
                        WhileYouWait(coming: "The map appears once the first files are read.")
                    } else if rereading {
                        // Every file is being read again (new search model, or Rescan Everything): the map needs
                        // the new reading, so say so instead of showing an empty canvas.
                        ContentUnavailableView {
                            Label("Redrawing the map", systemImage: "point.3.connected.trianglepath.dotted")
                        } description: {
                            Text("Sheaf is reading your files again\(state.busy ? "" : " (choose Check for Changes to continue)"). The map comes back as soon as the first files are done. Your collections are kept.")
                        }.readable()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        canvas
                    }
                }
                .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.board)
            }
        }
        .navigationTitle("Graph")
        .task(id: "\(state.relationships.count)-\(state.files.count)-\(state.clustersRevision)-\(state.selectedRoot ?? 0)-\(state.graphRevision)") { await rebuild() }
        .onAppear { if let b = state.graphBundleIfCached() { kept.turn += 1; insights = b.insights; names = b.names; bubbles = b.bubbles; publishOrder() }; takeView() }
        .onChange(of: state.graphPath) { _, _ in keyIndex = -1; publishOrder(); takeView() }
        .onChange(of: Look(zoom: zoom, pan: pan)) { _, now in LeftOff.shared.values[LeftOff.graph(state.graphPath)] = now }
    }

    func rebuild() async {
        let b = await state.graphBundle()
        guard !Task.isCancelled else { return }
        kept.turn += 1; insights = b.insights; names = b.names; bubbles = b.bubbles
        publishOrder()
    }

    /// The files of the current step, in order, so arrow keys in Quick Look follow the Graph.
    func publishOrder() { state.graphOrder = listItems().compactMap { p -> Int64? in if case .file(let id) = p { return id } else { return nil } } }

    // MARK: Moving around

    /// How a place in the Graph is looked at. Each one is as it was left on the way back, and fits the window when it is new.
    private struct Look: Equatable { var zoom: CGFloat = 1, pan = CGSize.zero }
    private func takeView() {
        let was = LeftOff.shared.values[LeftOff.graph(state.graphPath)] as? Look ?? Look()
        zoom = was.zoom; pan = was.pan
    }

    func go(_ p: GraphPlace, from origin: CGPoint? = nil) {
        guard place != p else { return }
        state.graphPath.append(p)
        if state.graphPath.count > 30 { state.graphPath.removeFirst(state.graphPath.count - 30) }
        if case .file(let id) = p { state.selectedFileID = id }
        takeView()
        startTransition(zoomIn: true, origin: origin)
        // The first-visit hints move on as each idea is used.
        switch p {
        case .group, .files: if hintStep == 0 { hintStep = 1 }
        case .file: if hintStep <= 1 { hintStep = 2 }
        case .name: break
        }
    }

    func back() {
        guard !state.graphPath.isEmpty else { return }
        state.stepUp { $0.graphPath.removeLast() }
        takeView()
        startTransition(zoomIn: false, origin: nil)
    }

    func jump(toDepth d: Int) {
        guard d < state.graphPath.count else { return }
        state.stepUp { $0.graphPath = Array($0.graphPath.prefix(d)) }
        takeView()
        startTransition(zoomIn: false, origin: nil)
    }

    func startTransition(zoomIn: Bool, origin: CGPoint?) {
        transitionIn = zoomIn; transitionOrigin = origin; transitionStart = Date(); animating = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            if Date().timeIntervalSince(transitionStart) >= 0.4 { animating = false }
        }
    }

    /// 0 → 1 over a third of a second, easing out.
    func progress(_ now: Date) -> CGFloat {
        let t = min(1, max(0, now.timeIntervalSince(transitionStart) / 0.32))
        return CGFloat(1 - pow(1 - t, 3))
    }

    // MARK: Top bar: breadcrumb, find, legend

    var topBar: some View {
        HStack(spacing: 6) {
            // Up one step: always visible once you are inside, also Esc.
            Button { back() } label: { Label("Back", systemImage: "chevron.left").labelStyle(.iconOnly).frame(width: 22, height: 22) }
                .buttonStyle(.borderless)
                .disabled(state.graphPath.isEmpty)
                .help("Up one step (Esc)")
            crumb("All collections", depth: 0, current: state.graphPath.isEmpty)
            let path = state.graphPath
            let start = max(0, path.count - 3)
            if start > 0 {
                Text("›").foregroundStyle(Theme.soft)
                // The steps that do not fit, in a menu, so any of them is one click away.
                Menu("…") {
                    ForEach(Array(path.enumerated()).prefix(start), id: \.offset) { i, p in
                        Button(title(p)) { jump(toDepth: i + 1) }
                    }
                }
                .menuStyle(.borderlessButton).fixedSize()
                .help("Earlier steps")
            }
            ForEach(Array(path.enumerated()).dropFirst(start), id: \.offset) { i, p in
                Text("›").foregroundStyle(Theme.soft)
                if i == path.count - 1, case .group(let id) = p, let c = state.clusters.first(where: { $0.id == id }) {
                    EditableName(collection: c, font: .lineStrong).foregroundStyle(Theme.ink)
                        .rightClickCard { done in BookCard(collection: c, actions: state.bookActions(c, here: .graph), done: done) }
                } else {
                    crumb(title(p), depth: i + 1, current: i == path.count - 1)
                }
            }
            Spacer(minLength: 12)
            zoomControls
            findField
            Button { showLegend.toggle() } label: { SIcon("questionmark.circle") }
                .accessibilityLabel("Help").help("How to read the graph")
                .buttonStyle(.plain).foregroundStyle(Theme.soft).help("How to read the Graph")
                .popover(isPresented: $showLegend, arrowEdge: .bottom) { legend }
        }
        .font(.line)
        .padding(.horizontal, Gap.inside).padding(.vertical, Gap.small)
    }

    func crumb(_ text: String, depth: Int, current: Bool) -> some View {
        Button { jump(toDepth: depth) } label: {
            Text(text.count > 28 ? String(text.prefix(26)) + "…" : text)
                .fontWeight(current ? .semibold : .regular)
                .foregroundStyle(current ? Theme.ink : Theme.link).lineLimit(1)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!current)
        .help(text)
    }

    struct Match: Identifiable {
        let place: GraphPlace
        let label: String
        let detail: String
        let tint: Color
        var id: String { "\(place)" }
    }

    var matches: [Match] {
        let q = findText.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2, let g = insights else { return [] }
        var out: [Match] = []
        for c in state.clusters where (g.groupSize[c.id] ?? 0) > 0 && c.label.localizedCaseInsensitiveContains(q) {
            out.append(Match(place: .group(c.id), label: c.label, detail: "Collection · \(g.groupSize[c.id] ?? 0) files", tint: color(c.id)))
        }
        for (id, n) in names.names where n.localizedCaseInsensitiveContains(q) {
            let count = names.files[id]?.count ?? 0
            if count > 0 { out.append(Match(place: .name(id), label: n, detail: "Mentioned in \(count) \(count == 1 ? "file" : "files")", tint: .secondary)) }
        }
        for id in g.scope.sorted() where fileName(id).localizedCaseInsensitiveContains(q) {
            out.append(Match(place: .file(id), label: fileName(id), detail: "File" + (g.groupOf[id].flatMap { " · " + (groupName[$0] ?? "") } ?? ""), tint: color(g.groupOf[id])))
            if out.count >= 12 { break }
        }
        return Array(out.prefix(10))
    }

    var findField: some View {
        SheafField(prompt: "Find a file, collection or name", text: $findText)
            .frame(minWidth: 130, maxWidth: 240)
            .focused($findFocused)
            .onSubmit { if let m = matches.first { pick(m) } }
            .onKeyPress(.escape) { findText = ""; findFocused = false; return .handled }
            .overlay(alignment: .topLeading) {
                if findFocused, !matches.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(matches) { m in
                            Button { pick(m) } label: {
                                HStack(spacing: 7) {
                                    if case .group(let id) = m.place { SmallBook(cloth: state.cloth(id)) }
                                    else if case .name(let id) = m.place { Seal(name: m.label, type: names.types[id] ?? "", size: 20) }
                                    else { PageIcon(ext: (m.label as NSString).pathExtension, size: 18) }
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(m.label).lineLimit(1)
                                        Text(m.detail).font(.note).foregroundStyle(Theme.soft).lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(4)
                    .frame(width: 280)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Theme.card))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.hairline))
                    .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
                    .offset(y: 38)
                }
            }
            .zIndex(2)
    }

    func pick(_ m: Match) {
        findText = ""; findFocused = false
        go(m.place)
    }

    /// What each thing on the table means, shown with the things themselves.
    var legend: some View {
        func line<I: View>(_ text: String, @ViewBuilder _ icon: () -> I) -> some View {
            HStack(alignment: .center, spacing: Gap.item) { icon().frame(width: 34); Text(text).font(.line).fixedSize(horizontal: false, vertical: true); Spacer(minLength: 0) }
        }
        func hint(_ text: String, _ icon: String) -> some View { line(text) { SheafIcons.sized(icon, 18).foregroundStyle(Theme.ink) } }
        return VStack(alignment: .leading, spacing: Gap.item) {
            Text("Reading the Graph").font(.blockTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            line("Each book is a collection. A thicker book holds more files.") { SmallBook(cloth: 1, size: 26) }
            line("String ties books that have things in common. Thicker string means more.") {
                Canvas { ctx, s in
                    var p = Path(); p.move(to: CGPoint(x: 3, y: s.height * 0.3)); p.addQuadCurve(to: CGPoint(x: s.width - 3, y: s.height * 0.3), control: CGPoint(x: s.width / 2, y: s.height))
                    ctx.twine(p, strength: 0.5)
                }
                .frame(width: 34, height: 20)
            }
            line("Around a file, closer means more strongly related.") { PageIcon(ext: "", size: 22) }
            line("A yellow slip counts files that may be in the wrong collection.") {
                Text("2").font(.noteStrong).foregroundStyle(Theme.markText).frame(width: 22, height: 20).background(Theme.mark)
            }
            Rule()
            hint("Click a book to see its ties, and again for its files. Esc goes back.", "cursorarrow.click")
            hint("Drag a file onto another collection to move it there.", "hand.draw")
            hint("Space previews the file under the pointer.", "keyboard")
            Button("Show the Tips Again") { hintStep = 0; showLegend = false }.buttonStyle(.sheafLink).font(.lineStrong)
        }
        .padding(Gap.panel)
        .frame(width: 400)
        .background(Theme.page)
    }

    // MARK: Side panel

    @ViewBuilder var panel: some View {
        VStack(spacing: 0) {
            if let g = insights {
                switch place {
                case .none: findingsPanel(g)
                case .group(let id)?, .files(let id)?: groupPanel(id, g)
                case .file(let id)?: filePanel(id, g)
                case .name(let id)?: namePanel(id, g)
                }
            } else {
                Spacer()
            }
        }
        .background(Theme.page)
    }

    func sectionTitle(_ t: String, _ n: Int? = nil, help: String? = nil) -> some View {
        HStack {
            Text(t).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Gap.small)
            if let n { Text("\(n)").font(.line).monospacedDigit().foregroundStyle(Theme.soft) }
            if let help { SIcon("info.circle").foregroundStyle(Theme.soft).help(help) }
        }
        .padding(.horizontal, Gap.panel).padding(.top, Gap.inside).padding(.bottom, Gap.hair)
    }

    func findingsPanel(_ g: GraphInsights) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if g.misplaced.isEmpty && g.unconnected.isEmpty {
                        Text("Nothing stands out.")
                            .font(.note).foregroundStyle(Theme.soft).padding(Gap.panel)
                    }
                    if !g.misplaced.isEmpty {
                        sectionTitle("Possibly in the wrong collection", g.misplaced.count,
                                     help: "These files connect more strongly to another collection than to their own.")
                        VStack(alignment: .leading, spacing: Gap.small) {
                            ForEach(g.misplaced.prefix(allMisplaced ? 200 : 4)) { m in misplacedRow(m) }
                        }
                        .padding(.horizontal, Gap.panel)
                        if g.misplaced.count > 4 && !allMisplaced {
                            Button("Go Through All \(g.misplaced.count)") { allMisplaced = true }.buttonStyle(.sheafLink).font(.lineStrong)
                                .padding(.horizontal, Gap.panel).padding(.top, Gap.hair)
                        }
                    }
                    if !g.unconnected.isEmpty {
                        sectionTitle("Related to nothing else", g.unconnected.count,
                                     help: "No other file here shares meaning or names with these. Often stray downloads worth reviewing.")
                        ForEach(g.unconnected.prefix(200), id: \.self) { id in
                            HStack(spacing: 6) {
                                fileButton(id)
                                Spacer(minLength: 4)
                                revealButton(id)
                                Button { state.askToTrash([id]) } label: { SIcon("trash") }
                                    .buttonStyle(.plain).foregroundStyle(Theme.soft).help("Move to the Trash. You can put it back.")
                            }
                            .padding(.horizontal, Gap.panel).padding(.vertical, 3)
                        }
                    }
                    let topNames = names.files.filter { $0.value.count >= 2 }.sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.prefix(8)
                    if !topNames.isEmpty {
                        sectionTitle("Names in your files", names.files.count, help: "People, places and organisations. Click one to see every file that mentions it.")
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(topNames), id: \.key) { entry in nameChip(entry.key, count: entry.value.count) }
                            Button("See All Names") { state.section = .people }.buttonStyle(.sheafLink).font(.lineStrong).padding(.top, Gap.hair)
                        }
                        .padding(.horizontal, Gap.panel).padding(.vertical, Gap.hair)
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    /// One question on yellow: this file looks as if it belongs somewhere else. Yes moves it, no leaves it.
    func misplacedRow(_ m: GraphInsights.Misplaced) -> some View {
        let target = groupName[m.to] ?? "another collection"
        return HStack(spacing: Gap.small) {
            VStack(alignment: .leading, spacing: 2) {
                fileButton(m.fileID).fontWeight(.semibold)
                Text("Move to \(target)").font(.note).lineLimit(1)
            }
            Spacer(minLength: Gap.hair)
            Button { move(m.fileID, to: m.to) } label: { SheafIcons.sized("checkmark", 17).frame(width: 26, height: 26).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("Move to \(target)").accessibilityLabel("Move to \(target)")
            Button { state.keepInGroup(fileID: m.fileID, notInto: target) } label: { SheafIcons.sized("xmark", 15).frame(width: 24, height: 26).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("Keep it where it is").accessibilityLabel("Keep it where it is")
        }
        .foregroundStyle(Theme.markText)
        .padding(.horizontal, Gap.item).padding(.vertical, Gap.small)
        .background(Theme.mark)
        .environment(\.colorScheme, .light)
    }

    func groupPanel(_ gid: Int64, _ g: GraphInsights) -> some View {
        let members = g.members(of: gid == GraphView.looseID ? nil : gid)
        let related = g.groupLinks.filter { $0.a == gid || $0.b == gid }.prefix(6)
        let wrong = Set(g.misplaced.filter { $0.from == gid }.map(\.fileID))
        return VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if !related.isEmpty {
                        sectionTitle("What ties them", related.count, help: "Collections whose files relate to this collection's files, strongest first.")
                        ForEach(Array(related), id: \.self) { l in
                            let other = l.a == gid ? l.b : l.a
                            Button { go(.group(other)) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 8) {
                                        SmallBook(cloth: state.cloth(other), size: 18)
                                        Text(groupName[other] ?? "Collection").font(.lineStrong).foregroundStyle(Theme.ink).lineLimit(1)
                                        Spacer(minLength: 0)
                                    }
                                    ForEach(g.whyLinked(gid, other), id: \.self) { w in
                                        Text(w).font(.note).foregroundStyle(Theme.soft).lineLimit(2).padding(.leading, 24)
                                    }
                                }
                                .font(.note).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).padding(.horizontal, Gap.panel).padding(.vertical, 4)
                        }
                    }
                    sectionTitle("Files", members.count, help: "Most connected first.")
                    ForEach(members, id: \.self) { id in
                        HStack(spacing: 6) {
                            if wrong.contains(id) { Text("?").font(.noteStrong).foregroundStyle(Theme.markText).frame(width: 16, height: 16).background(Theme.mark).help("May belong in another collection") }
                            fileButton(id)
                            Spacer()
                            Text("\((g.adjacency[id] ?? []).count) links").font(.note).monospacedDigit().foregroundStyle(Theme.soft)
                                .help("Related to \((g.adjacency[id] ?? []).count) other files")
                                .help("Connections")
                        }
                        .padding(.horizontal, Gap.panel).padding(.vertical, 3)
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    func filePanel(_ id: Int64, _ g: GraphInsights) -> some View {
        let ns = g.neighbours(of: id)
        let mentioned = names.files.filter { $0.value.contains(id) && $0.value.count >= 2 }.sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.prefix(10)
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                if let grp = g.groupOf[id] {
                    BookName(label: groupName[grp] ?? "", cloth: state.cloth(grp)) { go(.group(grp)) }
                } else {
                    Text("Not in a collection").foregroundStyle(Theme.soft)
                }
                Spacer()
                Button("Preview") { state.selectedFileID = id; state.hoveredFileID = id; state.togglePreview() }.buttonStyle(.sheafLink)
                revealButton(id)
            }
            .font(.note)
            .padding(.horizontal, Gap.panel).padding(.vertical, Gap.item)
            Rule()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if ns.isEmpty {
                        Text("Nothing else here shares meaning or names with this file.")
                            .font(.note).foregroundStyle(Theme.soft).padding(Gap.panel)
                    } else {
                        sectionTitle("Related files", ns.count, help: "Strongest first. The reasons come from the file contents: similar meaning, or the same names mentioned.")
                        ForEach(Array(ns.enumerated()), id: \.element.id) { i, n in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    fileButton(n.fileID)
                                    Spacer(minLength: 4)
                                    if let grp = g.groupOf[n.fileID] { SmallBook(cloth: state.cloth(grp)).help(groupName[grp] ?? "") }
                                }
                                ForEach(n.reasons, id: \.self) { r in
                                    Text(r).font(.note).foregroundStyle(Theme.soft).padding(.leading, 27)
                                }
                            }
                            .padding(.horizontal, Gap.panel).padding(.vertical, 4)
                            .background(i == keyIndex ? Theme.accent.opacity(0.12) : Color.clear)
                        }
                    }
                    if !mentioned.isEmpty {
                        sectionTitle("Names in this file", help: "Click one to see every file that mentions it.")
                        FlowLayout(spacing: 6) {
                            ForEach(Array(mentioned), id: \.key) { entry in nameChip(entry.key, count: entry.value.count) }
                        }
                        .padding(.horizontal, Gap.panel).padding(.vertical, 4)
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    func namePanel(_ nid: Int64, _ g: GraphInsights) -> some View {
        let files = (names.files[nid] ?? []).sorted { (g.groupOf[$0] ?? 0, fileName($0)) < (g.groupOf[$1] ?? 0, fileName($1)) }
        let groups = Set(files.compactMap { g.groupOf[$0] })
        return VStack(spacing: 0) {
            sectionTitle(groups.count > 1 ? "Files, across \(groups.count) collections" : "Files", files.count)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(files.enumerated()), id: \.element) { i, id in
                        HStack(spacing: 6) {
                            fileButton(id)
                            Spacer(minLength: 4)
                            if let grp = g.groupOf[id] { SmallBook(cloth: state.cloth(grp)).help(groupName[grp] ?? "") }
                        }
                        .padding(.horizontal, Gap.panel).padding(.vertical, 3)
                        .background(i == keyIndex ? Theme.accent.opacity(0.12) : Color.clear)
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    func nameChip(_ id: Int64, count: Int) -> some View {
        TagButton(text: names.names[id] ?? "", icon: nameIcon(names.types[id] ?? ""), count: count, selected: place == .name(id),
                  help: "Every file that mentions \(names.names[id] ?? "this")") { go(.name(id)) }
    }

    func fileButton(_ id: Int64) -> some View {
        Button { go(.file(id)) } label: {
            HStack(spacing: 7) {
                if let f = state.allFiles[id] { FileIcon(path: f.path, size: 20) }
                Text(fileName(id)).lineLimit(1).truncationMode(.middle)
            }
            .font(.note)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in state.hoveredFileID = inside ? id : nil }
        .help("See what relates to \(fileName(id))")
    }

    func revealButton(_ id: Int64) -> some View {
        Button {
            if let f = state.allFiles[id] { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: f.path)]) }
        } label: { SIcon("magnifyingglass") }
            .buttonStyle(.plain).foregroundStyle(Theme.soft).help("Show in Finder")
    }

    // MARK: Moving files between groups

    func move(_ file: Int64, to group: Int64?) {
        let from = insights?.groupOf[file]
        guard from != group else { return }
        state.move([file], toGroup: group)
        lastMove = (file, from, group)
        if hintStep <= 2 { hintStep = 3 }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if let m = lastMove, m.file == file { lastMove = nil }
        }
    }

    func undoMove() {
        guard let m = lastMove else { return }
        state.move([m.file], toGroup: m.from)
        lastMove = nil
    }

    // MARK: The picture

    struct Node {
        enum Kind { case group, spine, file, name, portal }
        let kind: Kind
        let id: Int64
        let at: CGPoint
        let r: CGFloat
        var centre = false
        var dimmed = false
        /// Books are taller than they are wide; everything else is hit by its circle.
        var box: CGRect? = nil
    }
    struct Link {
        let a: CGPoint, b: CGPoint
        let width: CGFloat
        let color: Color
        let why: [String]
        /// How strong a piece of string it is, 0...1; nil for the plain thin lines between files.
        var twine: Double? = nil
    }
    struct Scene {
        var nodes: [Node] = []
        var links: [Link] = []
        /// The layout the books came from, for drawing the shelf.
        var plan: BookMap.Plan? = nil
    }

    /// The things on screen, in the order of `listItems()` for keyboard use.
    func listItems() -> [GraphPlace] {
        guard let g = insights else { return [] }
        switch place {
        case .none:
            return bubbles.keys.sorted { (g.groupSize[$0] ?? 0, $1) > (g.groupSize[$1] ?? 0, $0) }.map { GraphPlace.group($0) }
        case .group(let id)?:
            let near = g.groupLinks.filter { $0.a == id || $0.b == id }.sorted { $0.strength > $1.strength }.prefix(6)
            return near.map { GraphPlace.group($0.a == id ? $0.b : $0.a) } + [GraphPlace.files(id)]
        case .files(let id)?:
            return g.members(of: id == GraphView.looseID ? nil : id).prefix(150).map { GraphPlace.file($0) }
        case .file(let id)?:
            return g.neighbours(of: id).map { GraphPlace.file($0.fileID) }
        case .name(let id)?:
            return (names.files[id] ?? []).prefix(40).map { GraphPlace.file($0) }
        }
    }

    /// Moves a point by the current zoom, pan and (while it runs) the step transition.
    func view(_ p: CGPoint, _ size: CGSize, _ t: CGFloat) -> CGPoint {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        var q = CGPoint(x: (p.x - c.x) * zoom + c.x + pan.width, y: (p.y - c.y) * zoom + c.y + pan.height)
        if t < 1 {
            let o = transitionOrigin ?? c
            let s = transitionIn ? 0.55 + 0.45 * t : 1.5 - 0.5 * t
            q = CGPoint(x: o.x + (q.x - o.x) * s, y: o.y + (q.y - o.y) * s)
        }
        return q
    }

    /// Whether the smaller collections stand on a shelf along the bottom just now.
    var shelfShown: Bool {
        switch place {
        case .none: return sizes.count > BookMap.limit
        case .group?: return sizes.count > 8
        default: return false
        }
    }

    /// Files in each collection, with the loose ones under `looseID`.
    var sizes: [Int64: Int] {
        guard let g = insights else { return [:] }
        return kept.sizes.get(kept.turn) {
            var out = g.groupSize
            let loose = g.scope.reduce(0) { $0 + (g.groupOf[$1] == nil ? 1 : 0) }
            if loose > 0 { out[GraphView.looseID] = loose }
            return out
        }
    }
    /// The collections, the largest first.
    var largestFirst: [Int64] {
        kept.order.get(kept.turn) { let n = sizes; return n.keys.sorted { (n[$0] ?? 0, $1) > (n[$1] ?? 0, $0) } }
    }

    /// Turns a layout of books into things on screen: strings first, then the shelf, then the books over them.
    func lay(_ plan: BookMap.Plan, into s: inout Scene, _ size: CGSize, _ t: CGFloat, _ k: CGFloat, _ g: GraphInsights) {
        var at: [Int64: CGPoint] = [:]
        for b in plan.books { at[b.id] = view(b.at, size, t) }
        let top = max(plan.ties.map(\.strength).max() ?? 1, 1e-9)
        for l in plan.ties {
            guard let a = at[l.a], let b = at[l.b] else { continue }
            var why = g.whyLinked(l.a, l.b)
            why.insert("\(groupName[l.a] ?? "") and \(groupName[l.b] ?? "")", at: 0)
            s.links.append(Link(a: a, b: b, width: 4, color: Theme.twine, why: why, twine: l.strength / top))
        }
        for b in plan.shelf { s.nodes.append(Node(kind: .spine, id: b.id, at: CGPoint(x: b.rect.midX, y: b.rect.midY), r: b.rect.width / 2, box: b.rect)) }
        for b in plan.books {
            let p = view(b.at, size, t), w = b.width * k
            s.nodes.append(Node(kind: .group, id: b.id, at: p, r: w * 0.6, box: CGRect(x: p.x - w / 2, y: p.y - w * 0.65, width: w * 1.08, height: w * 1.3)))
        }
        s.plan = plan
    }

    func scene(_ size: CGSize, _ t: CGFloat = 1) -> Scene {
        guard t >= 1 else { return makeScene(size, t) }
        return kept.scene.get(SceneKey(turn: kept.turn, clusters: state.clustersRevision, files: state.filesRevision, place: place, size: size, zoom: zoom, pan: pan)) { makeScene(size, t) }
    }

    private func makeScene(_ size: CGSize, _ t: CGFloat) -> Scene {
        guard let g = insights else { return Scene() }
        let k = (zoom > 0 ? zoom : 1) * (t < 1 ? (transitionIn ? 0.55 + 0.45 * t : 1.5 - 0.5 * t) : 1)
        var s = Scene()
        switch place {
        case .none:
            let plan = BookMap.overview(ids: largestFirst, sizes: sizes,
                                        links: g.groupLinks, loose: GraphView.looseID, in: size)
            lay(plan, into: &s, size, t, k, g)

        case .group(let gid)?:
            let plan = BookMap.around(gid, ids: largestFirst, sizes: sizes,
                                      links: g.groupLinks, loose: GraphView.looseID, in: size)
            lay(plan, into: &s, size, t, k, g)
            if let i = s.nodes.firstIndex(where: { $0.id == gid && $0.kind == .group }) { s.nodes[i].centre = true }

        case .files(let gid)?:
            let members = Array(g.members(of: gid == GraphView.looseID ? nil : gid).prefix(150))
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let R = max(80, min(size.width, size.height) / 2 - 104)
            var at: [Int64: CGPoint] = [:]
            for (i, id) in members.enumerated() {
                let d = R * 0.82 * CGFloat((Double(i) + 0.5) / Double(max(members.count, 1))).squareRoot()
                let a = Double(i) * 2.399963
                let p = view(CGPoint(x: c.x + d * CGFloat(cos(a)), y: c.y + d * CGFloat(sin(a))), size, t)
                at[id] = p
                // Small groups get bigger nodes, so photos are recognisable at a glance.
                let photo = CGFloat(min(24, max(13, 28 - Double(members.count) / 2)))
                s.nodes.append(Node(kind: .file, id: id, at: p, r: (isImage(id) ? photo : max(9, photo * 0.8)) * min(1.6, k)))
            }
            // Only each file's two strongest links inside the group: every pair joined is a tangle
            // that says "they are all related", which the group already says.
            let inside = Set(members)
            var keep = Set<Pair>()
            var perFile: [Int64: [(Pair, Double)]] = [:]
            for (p, w) in g.edges where inside.contains(p.a) && inside.contains(p.b) {
                perFile[p.a, default: []].append((p, w)); perFile[p.b, default: []].append((p, w))
            }
            for (_, list) in perFile { for (p, _) in list.sorted(by: { $0.1 > $1.1 }).prefix(2) { keep.insert(p) } }
            for p in keep {
                guard let a = at[p.a], let b = at[p.b], let w = g.edges[p] else { continue }
                s.links.append(Link(a: a, b: b, width: 0.8 + 2 * CGFloat(min(1, w)), color: Theme.twineEdge.opacity(0.55), why: g.reasons[p] ?? []))
            }
            // Doors to the connected groups, around the edge.
            let related = g.groupLinks.filter { $0.a == gid || $0.b == gid }.prefix(8)
            for (i, l) in related.enumerated() {
                let other = l.a == gid ? l.b : l.a
                let a = -Double.pi / 2 + 2 * Double.pi * Double(i) / Double(max(related.count, 1))
                let p = view(CGPoint(x: c.x + (R + 46) * CGFloat(cos(a)), y: c.y + (R + 46) * CGFloat(sin(a))), size, t)
                s.nodes.append(Node(kind: .portal, id: other, at: p, r: 26 * min(1.4, k)))
                // Faint lines from the files that link across to that group.
                let across = members.filter { m in (g.adjacency[m] ?? []).contains { g.groupOf[$0.0] == other } }.prefix(2)
                for m in across { if let q = at[m] { s.links.append(Link(a: q, b: p, width: 0.8, color: Theme.twineEdge.opacity(0.4), why: g.whyLinked(gid, other))) } }
            }

        case .file(let fid)?:
            let c = view(CGPoint(x: size.width / 2, y: size.height / 2), size, t)
            let R = max(70, min((size.width - 280) / 2, size.height / 2 - 40)) * k
            let ns = g.neighbours(of: fid)
            let top = max(ns.first?.strength ?? 1, 1e-6)
            var at: [Int64: CGPoint] = [:]
            var angle: [Int64: Double] = [:]
            for (i, n) in ns.enumerated() {
                let a = -Double.pi / 2 + 2 * Double.pi * Double(i) / Double(max(ns.count, 1))
                let r = R * CGFloat(0.58 + 0.2 * (1 - n.strength / top))
                let p = CGPoint(x: c.x + r * CGFloat(cos(a)), y: c.y + r * CGFloat(sin(a)))
                at[n.fileID] = p; angle[n.fileID] = a
                s.links.append(Link(a: c, b: p, width: 1 + 3 * CGFloat(n.strength / top), color: Theme.twine, why: n.reasons, twine: 0.55 * n.strength / top))
                s.nodes.append(Node(kind: .file, id: n.fileID, at: p, r: isImage(n.fileID) ? 18 : 15))
            }
            var perVia: [Int64: Int] = [:]
            for (f, via) in g.secondRing(of: fid, firstRing: ns.map(\.fileID)) {
                guard let v = at[via] else { continue }
                let n = perVia[via, default: 0]; perVia[via] = n + 1
                let spread = 2 * Double.pi / Double(max(ns.count, 1)) * 0.28
                let a = (angle[via] ?? 0) + (n == 0 ? -spread : spread)
                let p = CGPoint(x: c.x + R * 1.08 * CGFloat(cos(a)), y: c.y + R * 1.08 * CGFloat(sin(a)))
                s.links.append(Link(a: v, b: p, width: 0.8, color: Theme.twineEdge.opacity(0.4), why: g.reasons[Pair(via, f)] ?? []))
                s.nodes.append(Node(kind: .file, id: f, at: p, r: 9, dimmed: true))
            }
            s.nodes.append(Node(kind: .file, id: fid, at: c, r: 32, centre: true))

        case .name(let nid)?:
            let c = view(CGPoint(x: size.width / 2, y: size.height / 2), size, t)
            let R = max(70, min((size.width - 280) / 2, size.height / 2 - 40)) * k * 0.8
            let files = (names.files[nid] ?? []).sorted { (g.groupOf[$0] ?? 0, $0) < (g.groupOf[$1] ?? 0, $1) }.prefix(40)
            for (i, f) in files.enumerated() {
                let a = -Double.pi / 2 + 2 * Double.pi * Double(i) / Double(max(files.count, 1))
                let p = CGPoint(x: c.x + R * CGFloat(cos(a)), y: c.y + R * CGFloat(sin(a)))
                s.links.append(Link(a: c, b: p, width: 1.4, color: Theme.twine, why: ["Mentions \(names.names[nid] ?? "")"], twine: 0.12))
                s.nodes.append(Node(kind: .file, id: f, at: p, r: isImage(f) ? 18 : 15))
            }
            s.nodes.append(Node(kind: .name, id: nid, at: c, r: 34, centre: true))
        }
        return s
    }

    func isImage(_ id: Int64) -> Bool { state.allFiles[id].map { TextExtractor.isImage(path: $0.path, uti: $0.uti) } ?? false }

    enum Hit { case node(Node), link(Link) }

    func hit(_ p: CGPoint, _ s: Scene) -> Hit? {
        // Nodes first, the topmost (last drawn) winning.
        for n in s.nodes.reversed() {
            if let box = n.box { if box.contains(p) { return .node(n) } }
            else if hypot(n.at.x - p.x, n.at.y - p.y) <= max(n.r + 3, 10) { return .node(n) }
        }
        for l in s.links.reversed() where !l.why.isEmpty && distance(p, l.a, l.b) < 5 { return .link(l) }
        return nil
    }

    func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let u = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + u * dx), p.y - (a.y + u * dy))
    }

    var canvas: some View {
        GeometryReader { geo in
            ZStack {
                if let g = insights, !g.scope.isEmpty {
                    TimelineView(.animation(minimumInterval: nil, paused: !animating)) { tl in
                        let t = progress(tl.date)
                        Canvas { ctx, size in
                            _ = thumbTick   // a finished picture redraws the graph
                            let s = scene(size, t)
                            draw(&ctx, s, g, size: size, opacity: Double(0.35 + 0.65 * t))
                            if t >= 1 { drawOverlay(&ctx, s, g, size: size) }
                        }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: GraphThumbnails.ready)) { _ in thumbTick &+= 1 }
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { v in tap(v.location, geo.size) })
                    .simultaneousGesture(dragGesture(geo.size))
                    .simultaneousGesture(MagnifyGesture().onChanged { v in
                        if zoomStart == nil { zoomStart = zoom }
                        zoom = min(4, max(0.5, zoomStart! * v.magnification))
                    }.onEnded { _ in zoomStart = nil })
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let p):
                            hover = p
                            if case .node(let n)? = hit(p, scene(geo.size)), n.kind == .file { state.hoveredFileID = n.id }
                        case .ended:
                            hover = nil
                        }
                    }
                } else {
                    ContentUnavailableView("Nothing to show yet", systemImage: "point.3.connected.trianglepath.dotted",
                                           description: Text("Read some files and the connections between them appear here.")).readable()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .focusable()
            .focusEffectDisabled()
            .focused($canvasFocused)
            .onKeyPress(.escape) { back(); return .handled }
            .onKeyPress(.downArrow) { step(1) }
            .onKeyPress(.upArrow) { step(-1) }
            .onKeyPress(.rightArrow) { step(1) }
            .onKeyPress(.leftArrow) { step(-1) }
            .onKeyPress(.return) { openKeyed() }
            .overlay(alignment: .bottomLeading) { hintCard.padding(.bottom, shelfShown ? BookMap.shelfHeight : 0) }
            .onAppear { canvasFocused = true }
        }
    }

    func step(_ d: Int) -> KeyPress.Result {
        let items = listItems()
        guard !items.isEmpty else { return .ignored }
        keyIndex = keyIndex < 0 ? (d > 0 ? 0 : items.count - 1) : (keyIndex + d + items.count) % items.count
        if case .file(let id) = items[keyIndex] { state.hoveredFileID = id }
        return .handled
    }

    func openKeyed() -> KeyPress.Result {
        let items = listItems()
        guard items.indices.contains(keyIndex) else { return .ignored }
        go(items[keyIndex])
        return .handled
    }

    func keyed() -> GraphPlace? {
        let items = listItems()
        return items.indices.contains(keyIndex) ? items[keyIndex] : nil
    }

    func dragGesture(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { v in
                if panStart == nil && draggingFile == nil {
                    // A drag that starts on a file picks the file up; anywhere else it moves the picture.
                    if place != nil, case .node(let n)? = hit(v.startLocation, scene(size)), n.kind == .file { draggingFile = n.id }
                    else { panStart = pan }
                }
                if draggingFile != nil { dragPoint = v.location }
                else if let p = panStart { pan = CGSize(width: p.width + v.translation.width, height: p.height + v.translation.height) }
            }
            .onEnded { v in
                defer { draggingFile = nil; panStart = nil }
                guard let f = draggingFile, let target = dropTarget(v.location, size) else { return }
                move(f, to: target == GraphView.looseID ? nil : target)
            }
    }

    /// The group a dragged file would join if dropped here: a bubble, a door to another group, or another file's group.
    func dropTarget(_ p: CGPoint, _ size: CGSize) -> Int64? {
        guard let g = insights, let f = draggingFile, case .node(let n)? = hit(p, scene(size)) else { return nil }
        let target: Int64?
        switch n.kind {
        case .group, .portal, .spine: target = n.id
        case .file: target = n.id == f ? nil : (g.groupOf[n.id] ?? GraphView.looseID)
        case .name: target = nil
        }
        guard let t = target, t != (g.groupOf[f] ?? GraphView.looseID) else { return nil }
        return t
    }

    func tap(_ at: CGPoint, _ size: CGSize) {
        canvasFocused = true
        guard let h = hit(at, scene(size)), case .node(let n) = h else { return }
        if (NSApp.currentEvent?.clickCount ?? 1) >= 2, case .file = n.kind { state.openFile(n.id); return }
        switch n.kind {
        case .group where n.centre || n.id == GraphView.looseID: go(.files(n.id), from: n.at)
        case .group, .portal, .spine: go(.group(n.id), from: n.at)
        case .file: if !n.centre { go(.file(n.id), from: n.at) }
        case .name: break
        }
    }

    // MARK: Drawing

    func draw(_ ctx: inout GraphicsContext, _ s: Scene, _ g: GraphInsights, size: CGSize, opacity: Double) {
        ctx.opacity = opacity
        let centre = s.nodes.first(where: { $0.centre })?.at ?? CGPoint(x: size.width / 2, y: size.height / 2)
        let keyedPlace = keyed()
        let hovered: Hit? = hover.flatMap { hit($0, s) }
        for l in s.links {
            var lit = false
            if case .link(let h)? = hovered, h.a == l.a, h.b == l.b { lit = true }
            if let strength = l.twine {
                ctx.twine(stringPath(l.a, l.b), strength: strength, lit: lit)
            } else {
                var path = Path(); path.move(to: l.a); path.addLine(to: l.b)
                ctx.stroke(path, with: .color(lit ? Theme.accent : l.color), lineWidth: lit ? l.width + 1.5 : l.width)
            }
        }
        if let plan = s.plan {
            var over: Int64?
            if case .node(let n)? = hovered, n.kind == .spine { over = n.id }
            ctx.shelf(plan, width: size.width, cloth: { self.state.cloth($0) }, lit: over)
            if let y = plan.shelfY, !plan.shelf.isEmpty {
                let n = plan.shelf.count
                let words = place == nil ? "\(n) smaller \(n == 1 ? "collection" : "collections")" : "\(n) other \(n == 1 ? "collection" : "collections")"
                ctx.draw(Text(words).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink), at: CGPoint(x: 24, y: y + 8), anchor: .topLeading)
            }
        }
        let wrong = Dictionary(grouping: g.misplaced, by: { $0.fileID })
        let wrongFrom = Dictionary(grouping: g.misplaced.compactMap(\.from), by: { $0 }).mapValues(\.count)
        // Highlight: one kind of file stays bright; other files and collections without any of it dim or hide.
        let lit: (Node) -> Bool = { n in
            guard self.highlight.isOn else { return true }
            switch n.kind {
            case .file: return self.state.allFiles[n.id].map(self.highlight.matches) ?? false
            case .group, .portal, .spine:
                return self.state.clusters.first { $0.id == n.id }?.memberIDs.contains { self.state.allFiles[$0].map(self.highlight.matches) ?? false } ?? true
            case .name: return true
            }
        }
        let baseOpacity = ctx.opacity
        for n in s.nodes {
            let on = lit(n)
            if !on && highlight.hideOthers && n.kind == .file { continue }
            ctx.opacity = on ? baseOpacity : baseOpacity * (n.kind == .file ? 0.15 : 0.3)
            defer { ctx.opacity = baseOpacity }
            let rect = CGRect(x: n.at.x - n.r, y: n.at.y - n.r, width: 2 * n.r, height: 2 * n.r)
            var isKeyed = false
            switch (keyedPlace, n.kind) {
            case (.group(let id)?, .group): isKeyed = id == n.id
            case (.file(let id)?, .file): isKeyed = id == n.id
            default: break
            }
            switch n.kind {
            case .group:
                drawBook(&ctx, n, g, misplaced: wrongFrom[n.id] ?? 0, keyed: isKeyed)
            case .spine:
                break   // drawn with the shelf
            case .portal:
                ctx.book(at: n.at, width: n.r * 1.4, cloth: state.cloth(n.id), label: "", count: g.groupSize[n.id] ?? 1)
                label(&ctx, groupName[n.id] ?? "", at: CGPoint(x: n.at.x, y: n.at.y + n.r + 4), width: 120, size: 10.5, weight: .medium, secondary: false)
            case .name:
                drawSeal(&ctx, rect, name: names.names[n.id] ?? "", type: names.types[n.id] ?? "")
                label(&ctx, names.names[n.id] ?? "", at: CGPoint(x: n.at.x, y: n.at.y + n.r + 6), width: 220, size: 13, weight: .semibold, secondary: false)
            case .file:
                drawFile(&ctx, n, rect, g, centre: centre, flagged: wrong[n.id] != nil, keyed: isKeyed)
            }
        }
        // A file being dragged follows the pointer; its possible destination lights up.
        if let f = draggingFile {
            ctx.sheet(CGRect(x: dragPoint.x - 14, y: dragPoint.y - 14, width: 28, height: 28), ext: (fileName(f) as NSString).pathExtension)
            if let target = dropTarget(dragPoint, size) {
                tooltip(&ctx, ["Move to \(groupName[target] ?? "this collection")"], at: dragPoint, bounds: size)
            } else {
                tooltip(&ctx, [fileName(f), "Drop it on another collection to move it there"], at: dragPoint, bounds: size)
            }
        }
    }

    func drawBook(_ ctx: inout GraphicsContext, _ n: Node, _ g: GraphInsights, misplaced: Int, keyed: Bool) {
        guard let box = n.box else { return }
        let count = sizes[n.id] ?? 0, w = box.width / 1.08
        let ring: Color? = keyed ? Theme.ink : nil
        if n.id == GraphView.looseID { ctx.looseSheets(at: n.at, width: w, count: count, ring: ring) }
        else { ctx.book(at: n.at, width: w, cloth: state.cloth(n.id), label: groupName[n.id] ?? "", count: count, ring: ring) }
        if misplaced > 0 {
            // A yellow slip sticking out of the top: how many files may belong elsewhere.
            let slip = CGRect(x: box.minX + w * 0.62, y: box.minY - 11, width: 20, height: 19)
            ctx.fill(Path(slip), with: .color(Theme.mark))
            ctx.draw(Text("\(misplaced)").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.markText), at: CGPoint(x: slip.midX, y: slip.midY))
        }
    }

    func drawSeal(_ ctx: inout GraphicsContext, _ rect: CGRect, name: String, type: String) {
        let kind = Seal.kind(type)
        ctx.fill(Path(ellipseIn: rect), with: .color(kind == .person ? Color(red: 0.94, green: 0.965, blue: 0.94) : Color(red: 0.894, green: 0.835, blue: 0.655)))
        ctx.stroke(Path(ellipseIn: rect.insetBy(dx: 0.5, dy: 0.5)), with: .color(Theme.deep.opacity(0.3)), lineWidth: 1)
        ctx.stroke(Path(ellipseIn: rect.insetBy(dx: rect.width * 0.09, dy: rect.width * 0.09)), with: .color(Theme.deep.opacity(0.3)), lineWidth: 1)
        if kind == .person {
            ctx.draw(Text(Seal.initials(name)).font(.system(size: rect.width * 0.34, weight: .semibold)).foregroundStyle(Theme.deep), at: CGPoint(x: rect.midX, y: rect.midY))
        } else {
            ctx.drawIcon(kind == .place ? "mappin.circle" : "shippingbox", in: rect.insetBy(dx: rect.width * 0.27, dy: rect.width * 0.27), color: Theme.deep)
        }
    }

    func drawFile(_ ctx: inout GraphicsContext, _ n: Node, _ rect: CGRect, _ g: GraphInsights, centre c: CGPoint, flagged: Bool, keyed: Bool) {
        if let f = state.allFiles[n.id], n.r >= 10, TextExtractor.isImage(path: f.path, uti: f.uti), let img = GraphThumbnails.shared.cached(f.path) {
            ctx.draw(Image(nsImage: img), in: rect)
            ctx.stroke(Path(rect), with: .color(.white), lineWidth: 2)
        } else {
            if let f = state.allFiles[n.id], n.r >= 10, TextExtractor.isImage(path: f.path, uti: f.uti) { GraphThumbnails.shared.request(f.path) }
            ctx.sheet(rect, ext: (fileName(n.id) as NSString).pathExtension, dimmed: n.dimmed)
        }
        if flagged {
            let slip = CGRect(x: rect.maxX - 7, y: rect.minY - 5, width: 13, height: 13)
            ctx.fill(Path(slip), with: .color(Theme.mark))
            ctx.draw(Text("?").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.markText), at: CGPoint(x: slip.midX, y: slip.midY))
        }
        if keyed { ctx.stroke(Path(rect.insetBy(dx: -4, dy: -4)), with: .color(Theme.ink), lineWidth: 2) }
        // Names: always around a file; in a group only while there are few enough to read.
        let showName: Bool
        switch place {
        case .files(let gid)?: showName = keyed || g.members(of: gid == GraphView.looseID ? nil : gid).count <= 40
        default: showName = true
        }
        guard showName else { return }
        if n.centre {
            label(&ctx, fileName(n.id), at: CGPoint(x: n.at.x, y: n.at.y + n.r + 8), width: 220, size: 13, weight: .semibold, secondary: false)
        } else if case .files? = place {
            label(&ctx, fileName(n.id), at: CGPoint(x: n.at.x, y: n.at.y + n.r + 3), width: 110, size: 9.5, weight: .regular, secondary: true)
        } else {
            // Written outward from the centre, so names never cover the lines inside the ring.
            let dx = n.at.x - c.x, dy = n.at.y - c.y, d = max(1, (dx * dx + dy * dy).squareRoot())
            let at = CGPoint(x: n.at.x + dx / d * (n.r + 5), y: n.at.y + dy / d * (n.r + 5))
            let name = fileName(n.id)
            let short = name.count > 26 ? String(name.prefix(24)) + "…" : name
            // Mostly above or below the centre: the name sits above or below the dot, clear of its line.
            let anchor: UnitPoint = abs(dy) > abs(dx) * 2 ? (dy < 0 ? .bottom : .top) : (dx >= 0 ? .leading : .trailing)
            ctx.draw(Text(short).font(.system(size: n.dimmed ? 9.5 : 11, weight: n.dimmed ? .regular : .medium)).foregroundStyle(n.dimmed ? Theme.soft : .primary),
                     at: at, anchor: anchor)
        }
    }

    /// Text centred under a point, wrapped to at most two lines within `width`.
    func label(_ ctx: inout GraphicsContext, _ text: String, at: CGPoint, width: CGFloat, size: CGFloat, weight: Font.Weight, secondary: Bool) {
        let t = Text(text).font(.system(size: size, weight: weight)).foregroundStyle(secondary ? Theme.soft : .primary)
        let resolved = ctx.resolve(t)
        let sz = resolved.measure(in: CGSize(width: width, height: size * 2.6))
        ctx.draw(resolved, in: CGRect(x: at.x - sz.width / 2, y: at.y, width: sz.width, height: min(sz.height, size * 2.6)))
    }

    func tooltip(_ ctx: inout GraphicsContext, _ lines: [String], at p: CGPoint, bounds size: CGSize) {
        guard !lines.isEmpty else { return }
        let texts = lines.enumerated().map { i, l in
            ctx.resolve(Text(l).font(.system(size: 11, weight: i == 0 ? .semibold : .regular)).foregroundStyle(i == 0 ? .primary : Theme.soft))
        }
        let sizes = texts.map { $0.measure(in: CGSize(width: 300, height: 60)) }
        let w = (sizes.map(\.width).max() ?? 0) + 16
        let h = sizes.reduce(0) { $0 + $1.height + 2 } + 12
        var box = CGRect(x: p.x + 14, y: p.y + 14, width: w, height: h)
        let bounds = CGRect(origin: .zero, size: size)
        if box.maxX > bounds.maxX - 6 { box.origin.x = p.x - 14 - w }
        if box.maxY > bounds.maxY - 6 { box.origin.y = p.y - 14 - h }
        ctx.fill(Path(roundedRect: box, cornerRadius: 7), with: .color(Color(nsColor: .controlBackgroundColor)))
        ctx.stroke(Path(roundedRect: box, cornerRadius: 7), with: .color(Color.primary.opacity(0.15)), lineWidth: 1)
        var y = box.minY + 6
        for (t, sz) in zip(texts, sizes) {
            ctx.draw(t, in: CGRect(x: box.minX + 8, y: y, width: sz.width, height: sz.height))
            y += sz.height + 2
        }
    }

    /// Hover explanations, drawn over everything else.
    func drawOverlay(_ ctx: inout GraphicsContext, _ s: Scene, _ g: GraphInsights, size: CGSize) {
        guard draggingFile == nil, let p = hover, let h = hit(p, s) else { return }
        switch h {
        case .link(let l):
            tooltip(&ctx, l.why, at: p, bounds: size)
        case .node(let n):
            switch n.kind {
            case .group, .spine:
                let count = g.groupSize[n.id] ?? g.scope.filter { g.groupOf[$0] == nil }.count
                var lines = [groupName[n.id] ?? "", "\(count) \(count == 1 ? "file" : "files") · click to \(n.centre ? "see its files" : "look closer")"]
                lines += g.members(of: n.id == GraphView.looseID ? nil : n.id).prefix(3).map { "• " + fileName($0) }
                let w = g.misplaced.filter { $0.from == n.id }.count
                if w > 0 { lines.append("\(w) may belong elsewhere") }
                tooltip(&ctx, lines, at: p, bounds: size)
            case .portal:
                var lines = ["Go to \(groupName[n.id] ?? "this collection")"]
                if case .files(let here)? = place { lines += g.whyLinked(here, n.id) }
                tooltip(&ctx, lines, at: p, bounds: size)
            case .name:
                tooltip(&ctx, [names.names[n.id] ?? "", "Mentioned in \(names.files[n.id]?.count ?? 0) files"], at: p, bounds: size)
            case .file:
                var lines = [fileName(n.id)]
                if let grp = g.groupOf[n.id] { lines.append("In " + (groupName[grp] ?? "")) }
                if case .file(let centre)? = place, centre != n.id { lines += g.reasons[Pair(centre, n.id)] ?? [] }
                if let m = g.misplaced.first(where: { $0.fileID == n.id }) { lines.append("May belong in " + (groupName[m.to] ?? "another collection")) }
                lines.append(n.centre ? "Space to preview" : "Click to centre on it · Space to preview")
                tooltip(&ctx, lines, at: p, bounds: size)
            }
        }
    }

    // MARK: Overlays

    @ViewBuilder var hintCard: some View {
        let text: String? = {
            switch (hintStep, place) {
            case (0, .none): return "Each book is a collection. String ties the ones with things in common. Click a book to look closer."
            case (1, .group?), (0, .group?): return "Click the middle book again to see its files."
            case (1, .files?), (0, .files?): return "Click any file to see what relates to it, and why."
            case (2, .file?), (2, .files?): return "Drag a file onto another collection to move it there. Esc goes back."
            default: return nil
            }
        }()
        if let text {
            HStack(alignment: .top, spacing: 10) {
                Text(text).font(.note).fixedSize(horizontal: false, vertical: true)
                Button("Got It") { hintStep += 1 }.buttonStyle(.sheafSecondary).controlSize(.small)
            }
            .padding(12)
            .frame(maxWidth: 360, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 5).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.hairline))
            .padding(12)
        }
    }

    @ViewBuilder var moveToast: some View {
        if let m = lastMove {
            HStack(spacing: 10) {
                Text("Moved \(fileName(m.file)) to \(m.to.flatMap { groupName[$0] } ?? "no collection")").font(.note).lineLimit(1)
                Button("Undo") { undoMove() }.buttonStyle(.sheafSecondary).controlSize(.small)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 5).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.hairline))
            .padding(.bottom, 14)
        }
    }

    var zoomControls: some View {
        HStack(spacing: 2) {
            Button { zoom = max(0.5, zoom / 1.25) } label: { SIcon("minus").frame(width: 22, height: 20) }.help("Zoom out")
            Button { zoom = 1; pan = .zero } label: { Text("\(Int(zoom * 100))%").font(.note).monospacedDigit().frame(width: 44, height: 20) }.help("Fit to window")
            Button { zoom = min(4, zoom * 1.25) } label: { SIcon("plus").frame(width: 22, height: 20) }.help("Zoom in")
        }
        .buttonStyle(.plain).foregroundStyle(Theme.ink).fixedSize()
    }
}
