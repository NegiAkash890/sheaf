import SwiftUI
import AppKit
import SheafCore

extension LinkKind {
    var color: Color {
        switch self {
        case .amount, .name, .date, .topic: return Theme.twineEdge
        case .agrees: return Theme.accent
        case .differs, .missing: return Theme.rustText
        }
    }
    /// The string itself, on the green cloth: plain twine, or a reddened one where two files disagree.
    var thread: Color { self == .differs ? Color(red: 0.94, green: 0.64, blue: 0.52) : Theme.twine }
    var icon: String {
        switch self {
        case .amount: return "indianrupeesign.circle"
        case .name: return "person.crop.circle"
        case .date: return "calendar"
        case .topic: return "text.quote"
        case .agrees: return "checkmark.circle"
        case .differs: return "exclamationmark.triangle"
        case .missing: return "questionmark.circle"
        }
    }
}

/// Bounds of each passage row and each card, collected so the threads can be drawn between them.
struct CanvasAnchorKey: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

/// One line on a card: a passage, with every value on it that a visible thread uses.
struct CanvasRow: Identifiable {
    var id: String
    var page: Int
    var line: String
    var marks: [(start: Int, length: Int, kind: LinkKind)]
}

/// The text of a line with its matched values marked in yellow.
func markedText(_ line: String, _ marks: [(start: Int, length: Int, kind: LinkKind)], size: CGFloat) -> AttributedString {
    var a = AttributedString(line)
    let length = (line as NSString).length
    for m in marks where m.length > 0 && m.start + m.length <= length {
        guard let r = Range(NSRange(location: m.start, length: m.length), in: line), let ar = Range(r, in: a) else { continue }
        a[ar].backgroundColor = Theme.mark
        a[ar].foregroundColor = Theme.markText
        a[ar].font = .system(size: size, weight: .semibold)
    }
    return a
}

/// Canvas: the files of one collection laid out side by side, with a thread from each place a file
/// mentions an amount, name or date to the place another file mentions the same one.
struct CanvasView: View {
    @EnvironmentObject var state: AppState

    enum Arrange: String, CaseIterable, Identifiable { case grid = "Grid", date = "By date", free = "Free"; var id: String { rawValue } }

    private var clusterID: Int64? {
        get { state.openCanvas }
        nonmutating set { state.openCanvas = newValue }
    }
    @State private var links: [PassageLink] = []
    @State private var loading = false
    @Remembered("canvas.kinds") private var kinds: Set<LinkKind> = []
    @State private var checks: [CanvasCheck] = []
    @State private var selectedCheck: String?
    @State private var dismissed: Set<String> = []
    @State private var showAgreeing = false
    @Remembered("canvas.exact") private var exactOnly = false
    @Remembered("canvas.arrange") private var arrange: Arrange = .grid
    @State private var positions: [Int64: CGPoint] = [:]
    @State private var dragging: [Int64: CGSize] = [:]
    @State private var selected: String?
    @State private var hidden: Set<String> = []
    @State private var zoom: CGFloat = 1
    @State private var reader: PassageLink?
    @State private var viewport: CGSize = .zero
    @State private var scrollBox = ScrollBox()
    @State private var panStart: CGPoint?
    @State private var zoomStart: CGFloat?

    static let cardWidth: CGFloat = 280
    static let maxRows = 7

    var cluster: Cluster? { state.clusters.first { $0.id == clusterID } }
    var fileIDs: [Int64] { (cluster?.memberIDs ?? []).filter { state.allFiles[$0] != nil } }

    var liveChecks: [CanvasCheck] { checks.filter { !dismissed.contains($0.id) } }
    var activeCheck: CanvasCheck? { liveChecks.first { $0.id == selectedCheck } }

    /// Threads on the canvas: those of the picked check, or else of every problem, plus any extra layers.
    var visible: [PassageLink] {
        let fromChecks: [PassageLink] = activeCheck.map(\.links) ?? liveChecks.filter { $0.verdict != .agrees }.flatMap(\.links)
        let layers = links.filter { kinds.contains($0.kind) && (!exactOnly || $0.exact) && !hidden.contains($0.id) }
        var seen = Set<String>()
        return (fromChecks + layers).filter { seen.insert($0.id).inserted }
    }
    var selectedLink: PassageLink? { visible.first { $0.id == selected } }

    func count(_ k: LinkKind) -> Int { links.filter { $0.kind == k && (!exactOnly || $0.exact) && !hidden.contains($0.id) }.count }

    /// The lines each card shows: passages that visible threads start or end at, in reading order.
    var rowsByFile: [Int64: [CanvasRow]] {
        var rows: [Int64: [String: CanvasRow]] = [:]
        func add(_ p: Passage, _ kind: LinkKind) {
            if rows[p.fileID]?[p.key] == nil {
                rows[p.fileID, default: [:]][p.key] = CanvasRow(id: p.key, page: p.page, line: p.line, marks: [])
            }
            if p.length > 0, !(rows[p.fileID]![p.key]!.marks.contains { $0.start == p.start && $0.length == p.length }) {
                rows[p.fileID]![p.key]!.marks.append((p.start, p.length, kind))
            }
        }
        let shown = activeCheck.map { [$0] } ?? liveChecks
        for c in shown { for p in c.evidence { add(p, c.verdict.kind) } }
        for l in visible { add(l.a, l.kind); add(l.b, l.kind) }
        return rows.mapValues { byKey in
            byKey.values.sorted { ($0.page, $0.line) < ($1.page, $1.line) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
          InkHeader("Canvas", detail: "Where the files in one collection say the same thing", small: true) {
              HStack(spacing: Gap.small) {
                  Button { zoom = max(0.4, zoom - 0.1) } label: { SheafIcons.sized("minus", 17).frame(width: 26, height: 30).contentShape(Rectangle()) }.help("Zoom out").accessibilityLabel("Zoom out")
                  Button { zoom = 1 } label: { Text("\(Int((zoom * 100).rounded()))%").monospacedDigit().frame(width: 44) }.help("Show sheets at their real size")
                  Button { zoom = min(1.6, zoom + 0.1) } label: { SheafIcons.sized("plus", 17).frame(width: 26, height: 30).contentShape(Rectangle()) }.help("Zoom in").accessibilityLabel("Zoom in")
                  Button("Fit") { fit() }.padding(.leading, Gap.small).help("Fit the whole collection in the window")
              }
              .buttonStyle(.plain).font(.lineStrong).foregroundStyle(.white)
          }
          HStack(spacing: 0) {
            sidebar
            ZStack {
                if state.clusters.isEmpty && state.stillWorking {
                    WhileYouWait(coming: "The Canvas opens once there are collections.")
                } else if state.clusters.isEmpty {
                    ContentUnavailableView("No collections yet", systemImage: "rectangle.connected.to.line.below",
                        description: Text("The Canvas shows one collection at a time. Once Sheaf has read a folder and grouped its files, pick a collection here to see where its files mention the same things.")).readable()
                } else if loading {
                    ProgressView("Finding where these files mention the same things")
                } else if fileIDs.isEmpty {
                    ContentUnavailableView("This collection is empty", systemImage: "square.stack.3d.up.slash").readable()
                } else {
                    canvas
                    if visible.isEmpty && activeCheck == nil {
                        Text(liveChecks.isEmpty ? "Nothing to check in these files: no amounts, monthly records or copies found."
                                                : "Pick a check on the right to see the lines behind it.")
                            .font(.note).foregroundStyle(Theme.soft)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .background(Theme.card)
                            .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 24)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .background { if state.clusters.isEmpty || loading || fileIDs.isEmpty { Theme.page } else { ClothFill(index: 1) } }
            .background(GeometryReader { g in Color.clear
                .onAppear { viewport = g.size }
                .onChange(of: g.size) { _, v in
                    let wider = abs(v.width - viewport.width) > 40
                    viewport = v
                    if wider, arrange != .free, !links.isEmpty { layout(); fit() }
                } })
            inspector
          }
        }
        .sheet(item: $reader) { link in
            CanvasReader(start: link, links: visible.filter { Pair($0.a.fileID, $0.b.fileID) == Pair(link.a.fileID, link.b.fileID) },
                         hide: { hide($0) })
                .environmentObject(state)
        }
        .onAppear {
            hidden = Set((state.store.setting("canvasHidden") ?? "").split(separator: "\n").map(String.init))
            dismissed = Set((state.store.setting("canvasDismissed") ?? "").split(separator: "\n").map(String.init))
            if clusterID == nil || cluster == nil { state.quietly { clusterID = state.clusters.first(where: { $0.memberIDs.count >= 2 })?.id ?? state.clusters.first?.id } }
            if links.isEmpty { load() }
        }
        .onChange(of: clusterID) { _, _ in selected = nil; selectedCheck = nil; load() }
        .onChange(of: selectedCheck) { _, _ in selected = nil }
        .onReceive(NotificationCenter.default.publisher(for: .sheafShotPickFirst)) { _ in
            selectedCheck = (liveChecks.first { $0.verdict == .differs } ?? liveChecks.first)?.id
        }
        .onReceive(NotificationCenter.default.publisher(for: .sheafShotOpenFirst)) { _ in reader = activeCheck?.links.first ?? selectedLink ?? visible.first }
        .onChange(of: state.clustersRevision) { _, _ in if cluster == nil { state.quietly { clusterID = state.clusters.first?.id } } }
        .onChange(of: arrange) { _, a in if a != .free { withAnimation(Motion.standard) { layout(); fit() } } }
        .onChange(of: look) { _, now in if !loading, !links.isEmpty, let id = clusterID { LeftOff.shared.values["canvas-\(id)"] = now } }
        .onChange(of: exactOnly) { _, _ in if arrange != .free { layout() } }
        .onChange(of: kinds) { _, _ in if arrange != .free { layout() } }
    }

    // MARK: Loading and layout

    /// How large the sheets are, and where they lie when they were moved by hand. Each collection is as it was left.
    private struct Look: Equatable { let zoom: CGFloat; let own: [Int64: CGPoint]? }
    private var look: Look { Look(zoom: zoom, own: arrange == .free ? positions : nil) }

    func load() {
        let ids = fileIDs, store = state.store
        guard !ids.isEmpty else { links = []; return }
        loading = true
        Task {
            let (found, checked) = await Task.detached { (PassageLinker.load(store: store, fileIDs: ids), PassageChecks.load(store: store, fileIDs: ids)) }.value
            links = found
            checks = checked
            if arrange == .free { arrange = .grid }
            layout()
            fit()
            if let id = clusterID, let was = LeftOff.shared.values["canvas-\(id)"] as? Look {
                if let own = was.own { positions.merge(own) { $1 }; arrange = .free }
                zoom = was.zoom
            }
            loading = false
        }
    }

    /// Zooms so the whole collection fits the width, never larger than actual size or too small to read.
    func fit() {
        guard viewport.width > 100 else { return }
        zoom = (min(1, max(0.7, (viewport.width - 24) / canvasSize.width)) * 20).rounded(.down) / 20
    }

    func estimatedHeight(_ id: Int64) -> CGFloat {
        let rows = min(rowsByFile[id]?.count ?? 0, Self.maxRows)
        return 64 + (rows == 0 ? 52 : CGFloat(rows) * 44) + 20
    }

    /// Grid: files with the most threads first, so the busiest part sits top left.
    /// By date: oldest first, left to right, so a sequence of events reads in order.
    func layout() {
        let ids: [Int64]
        switch arrange {
        case .date:
            ids = fileIDs.sorted { (state.allFiles[$0]?.mtime ?? 0) < (state.allFiles[$1]?.mtime ?? 0) }
        default:
            let degree = Dictionary(grouping: liveChecks.flatMap { Array($0.fileIDs) } + visible.flatMap { [$0.a.fileID, $0.b.fileID] }, by: { $0 }).mapValues(\.count)
            ids = fileIDs.sorted { (degree[$0] ?? 0, $1) > (degree[$1] ?? 0, $0) }
        }
        // As many columns as fit the window at a readable size (80% or more); the rest scrolls down.
        let byCount = ids.count <= 4 ? 2 : ids.count <= 15 ? 3 : 4
        let byWidth = viewport.width > 100 ? Int((viewport.width / 0.8 - 128 + 100) / (Self.cardWidth + 100)) : byCount
        let columns = max(2, min(byCount, byWidth))
        var y: CGFloat = 48
        var next: [Int64: CGPoint] = [:]
        for start in stride(from: 0, to: ids.count, by: columns) {
            let row = Array(ids[start..<min(start + columns, ids.count)])
            for (i, id) in row.enumerated() { next[id] = CGPoint(x: 64 + CGFloat(i) * (Self.cardWidth + 100), y: y) }
            y += (row.map(estimatedHeight).max() ?? 200) + 72
        }
        positions = next
    }

    var canvasSize: CGSize {
        let w = (positions.values.map(\.x).max() ?? 0) + Self.cardWidth + 128
        let h = positions.map { $0.value.y + estimatedHeight($0.key) }.max() ?? 0
        return CGSize(width: max(w, 900), height: max(h + 140, 640))
    }

    func hide(_ link: PassageLink) {
        hidden.insert(link.id)
        if selected == link.id { selected = nil }
        state.store.setSetting("canvasHidden", hidden.sorted().joined(separator: "\n"))
    }

    // MARK: Canvas

    var canvas: some View {
        let size = canvasSize, rows = rowsByFile
        let selectedKeys: Set<String> = selectedLink.map { [$0.a.key, $0.b.key] } ?? []
        return ScrollView([.horizontal, .vertical]) {
            ZStack(alignment: .topLeading) {
                Color.clear.frame(width: size.width, height: size.height)
                    .allowsHitTesting(false)
                ForEach(fileIDs, id: \.self) { id in
                    if let f = state.allFiles[id], let p = positions[id] {
                        let d = dragging[id] ?? .zero
                        let fileRows = rows[id] ?? []
                        CanvasCard(file: f, rows: Array(fileRows.prefix(Self.maxRows)), more: max(0, fileRows.count - Self.maxRows),
                                   showDate: arrange == .date, selectedKeys: selectedKeys,
                                   tapRow: { key in
                                       if let c = liveChecks.first(where: { c in c.evidence.contains { $0.key == key } }), activeCheck?.id != c.id {
                                           selectedCheck = c.id; return
                                       }
                                       let through = visible.filter { $0.a.key == key || $0.b.key == key }
                                       if let cur = through.firstIndex(where: { $0.id == selected }) { selected = through[(cur + 1) % through.count].id }
                                       else { selected = through.first?.id }
                                   },
                                   open: { reader = nil; state.openFile(id) })
                            .opacity(activeCheck.map { $0.fileIDs.contains(id) ? 1 : 0.3 } ?? 1)
                            .offset(x: p.x + d.width, y: p.y + d.height)
                            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("canvas"))
                                .onChanged { v in dragging[id] = v.translation }
                                .onEnded { v in
                                    positions[id] = CGPoint(x: max(16, p.x + v.translation.width), y: max(16, p.y + v.translation.height))
                                    dragging[id] = nil
                                    arrange = .free
                                })
                    }
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .keepsPlace("canvas-\(clusterID ?? 0)")
            .coordinateSpace(name: "canvas")
            .backgroundPreferenceValue(CanvasAnchorKey.self) { anchors in
                ZStack {
                // The empty canvas: click to clear the selection, drag to move around.
                Color.clear
                    .contentShape(Rectangle())
                    .background(ScrollFinder(box: scrollBox))
                    .onTapGesture { selected = nil }
                    .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                        .onChanged { v in pan(by: v.translation) }
                        .onEnded { _ in if panStart != nil { NSCursor.pop() }; panStart = nil })
                GeometryReader { g in
                    ForEach(visible) { link in
                        if let c = curve(link, anchors, g) {
                            let isSel = link.id == selected
                            let path = c.path
                            path.stroke(link.kind.thread.opacity(selected == nil || isSel ? 1 : 0.35),
                                        style: StrokeStyle(lineWidth: isSel ? 5 : 3, lineCap: .round, dash: link.exact ? [] : [8, 6]))
                                .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
                                .contentShape(path.strokedPath(StrokeStyle(lineWidth: 14)))
                                .onTapGesture(count: 2) { selected = link.id; reader = link }
                                .onTapGesture { selected = link.id }
                                .accessibilityElement()
                                .accessibilityLabel("\(link.kind.title): \(link.label)")
                                .accessibilityAddTraits(.isButton)
                        }
                    }
                }
                }
            }
            .overlayPreferenceValue(CanvasAnchorKey.self) { anchors in
                GeometryReader { g in
                    ForEach(visible) { link in
                        if let c = curve(link, anchors, g) {
                            let isSel = link.id == selected
                            ZStack {
                                port(c.from)
                                port(c.to)
                                if isSel {
                                    Text(LinkKind.layers.contains(link.kind) ? "\(link.kind.title) · \(link.exact ? "exact" : link.kind == .topic ? "close meaning" : "same month")" : "\(link.kind.title) · \(link.label)")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .padding(.horizontal, 10).padding(.vertical, 4)
                                        .background(Theme.card)
                                        .fixedSize()
                                        .position(c.middle)
                                }
                            }
                            .opacity(selected == nil || isSel ? 1 : 0.35)
                        }
                    }
                }
                .allowsHitTesting(false)
            }
            .scaleEffect(zoom, anchor: .topLeading)
            .frame(width: size.width * zoom, height: size.height * zoom, alignment: .topLeading)
        }
        .scrollIndicators(.never)
        .simultaneousGesture(MagnifyGesture()
            .onChanged { v in
                if zoomStart == nil { zoomStart = zoom }
                zoom = min(1.6, max(0.4, (zoomStart ?? 1) * v.magnification))
            }
            .onEnded { _ in zoomStart = nil })
    }

    /// Moves the view over the canvas with the pointer, like dragging a sheet of paper.
    func pan(by t: CGSize) {
        guard let sv = scrollBox.view, let doc = sv.documentView else { return }
        let clip = sv.contentView
        if panStart == nil { panStart = clip.bounds.origin; NSCursor.closedHand.push() }
        guard let s = panStart else { return }
        let maxX = max(0, doc.frame.width - clip.bounds.width), maxY = max(0, doc.frame.height - clip.bounds.height)
        let y = doc.isFlipped ? s.y - t.height : s.y + t.height
        clip.scroll(to: CGPoint(x: min(max(0, s.x - t.width), maxX), y: min(max(0, y), maxY)))
        sv.reflectScrolledClipView(clip)
    }

    func port(_ p: CGPoint) -> some View {
        Circle().fill(Theme.mark).overlay(Circle().stroke(Theme.deep, lineWidth: 2)).frame(width: 12, height: 12).position(p)
    }

    struct Curve { var path: Path; var from: CGPoint; var to: CGPoint; var middle: CGPoint }

    /// A thread from the edge of one card, level with its passage, to the facing edge of the other card.
    /// Cards in the same column are joined by a loop out to the right.
    func curve(_ link: PassageLink, _ anchors: [String: Anchor<CGRect>], _ g: GeometryProxy) -> Curve? {
        guard let ca = anchors["card|\(link.a.fileID)"].map({ g[$0] }), let cb = anchors["card|\(link.b.fileID)"].map({ g[$0] }) else { return nil }
        let ya = anchors[link.a.key].map { g[$0].midY } ?? ca.minY + 30
        let yb = anchors[link.b.key].map { g[$0].midY } ?? cb.minY + 30
        let p0: CGPoint, p3: CGPoint, c1: CGPoint, c2: CGPoint
        if cb.minX > ca.maxX - 20 {
            p0 = CGPoint(x: ca.maxX, y: ya); p3 = CGPoint(x: cb.minX, y: yb)
        } else if cb.maxX < ca.minX + 20 {
            p0 = CGPoint(x: ca.minX, y: ya); p3 = CGPoint(x: cb.maxX, y: yb)
        } else {
            p0 = CGPoint(x: ca.maxX, y: ya); p3 = CGPoint(x: cb.maxX, y: yb)
            let out = max(ca.maxX, cb.maxX) + 56
            c1 = CGPoint(x: out, y: ya); c2 = CGPoint(x: out, y: yb)
            return make(p0, c1, c2, p3)
        }
        let dx = max(60, abs(p3.x - p0.x) / 2) * (p3.x >= p0.x ? 1 : -1)
        c1 = CGPoint(x: p0.x + dx, y: p0.y); c2 = CGPoint(x: p3.x - dx, y: p3.y)
        return make(p0, c1, c2, p3)
    }

    func make(_ p0: CGPoint, _ c1: CGPoint, _ c2: CGPoint, _ p3: CGPoint) -> Curve {
        var p = Path(); p.move(to: p0); p.addCurve(to: p3, control1: c1, control2: c2)
        let mid = CGPoint(x: (p0.x + 3 * c1.x + 3 * c2.x + p3.x) / 8, y: (p0.y + 3 * c1.y + 3 * c2.y + p3.y) / 8)
        return Curve(path: p, from: p0, to: p3, middle: mid)
    }

    // MARK: Sidebar

    var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    label("Showing")
                    Menu {
                        Picker("Collection", selection: $state.openCanvas) {
                            ForEach(state.clusters) { c in Text("\(c.label) (\(c.memberIDs.count))").tag(Optional(c.id)) }
                        }
                        .pickerStyle(.inline).labelsHidden()
                    } label: {
                        HStack(spacing: Gap.small) {
                            if let c = cluster { SmallBook(cloth: state.cloth(c.id), size: 18) }
                            Text(cluster?.label ?? "Pick a collection").font(.lineStrong).lineLimit(1)
                            Spacer(minLength: 4)
                            SheafIcons.sized("chevron.down", 13)
                        }
                        .foregroundStyle(Theme.ink).padding(.horizontal, 10).frame(width: 200, height: 36)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Theme.card))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.ink.opacity(0.4)))
                        .contentShape(Rectangle())
                    }
                    .plainMenu()
                }
                VStack(alignment: .leading, spacing: 6) {
                    label("Checks")
                    ForEach(CheckVerdict.allCases, id: \.self) { v in
                        let n = liveChecks.filter { $0.verdict == v }.count
                        if n > 0 {
                            HStack(spacing: 8) {
                                SIcon(v.icon).foregroundStyle(v.kind.color)
                                Text(v.heading)
                                Spacer()
                                Text("\(n)").foregroundStyle(Theme.soft).monospacedDigit()
                            }
                            .frame(height: 24)
                        }
                    }
                    if liveChecks.isEmpty { Text("Nothing found to check.").font(.note).foregroundStyle(Theme.soft) }
                    Text("Sheaf compares amounts, monthly records and copies across these files. It shows the lines behind every finding.")
                        .font(.note).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                }
                VStack(alignment: .leading, spacing: 4) {
                    label("More threads")
                    ForEach(LinkKind.layers, id: \.self) { k in
                        Toggle(isOn: Binding(get: { kinds.contains(k) }, set: { on in if on { kinds.insert(k) } else { kinds.remove(k) } })) {
                            HStack(spacing: 8) {
                                Text(k.title)
                                Spacer()
                                Text("\(count(k))").foregroundStyle(Theme.soft).monospacedDigit()
                            }
                        }
                        .toggleStyle(.checkbox)
                        .frame(height: 26)
                    }
                    if !kinds.isEmpty {
                        Toggle("Exact matches only", isOn: $exactOnly).toggleStyle(.checkbox).padding(.top, 4)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    label("Arrange")
                    SheafTabs(options: Arrange.allCases.map { (value: $0, title: $0.rawValue) }, selection: $arrange)
                    Text("Drag a sheet to move it, or the cloth to look around.").font(.note).foregroundStyle(Theme.soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !hidden.isEmpty || !dismissed.isEmpty {
                    Button("Show What You Dismissed") {
                        hidden = []; dismissed = []
                        state.store.setSetting("canvasHidden", ""); state.store.setSetting("canvasDismissed", "")
                    }
                    .buttonStyle(.sheafLink)
                }
                Text("Files are read and checked on your Mac. Nothing is uploaded.")
                    .font(.note).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
            }
            .padding(Gap.inside)
        }
        .font(.line)
        .frame(width: 232)
        .background(Theme.page)
    }

    func label(_ s: String) -> some View {
        Text(s).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
    }

    func dismiss(_ c: CanvasCheck) {
        dismissed.insert(c.id)
        if selectedCheck == c.id { selectedCheck = nil }
        state.store.setSetting("canvasDismissed", dismissed.sorted().joined(separator: "\n"))
    }

    // MARK: Inspector

    var inspector: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let l = selectedLink, LinkKind.layers.contains(l.kind) {
                threadDetail(l)
            } else if let c = activeCheck {
                checkDetail(c)
            } else {
                checkList
            }
            Spacer(minLength: 0)
            if let c = cluster, fileIDs.count >= 2, activeCheck == nil, state.offersOrganise {
                VStack(alignment: .leading, spacing: 8) {
                    Text("These \(fileIDs.count) files belong together").font(.lineStrong).foregroundStyle(Theme.ink)
                    Text("Plan a folder for them in Organise, where nothing moves until you approve it.")
                        .font(.note).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
                    Button("Plan in Organise") { state.section = .organise }.buttonStyle(.sheafSecondary)
                }
                .padding(.top, Gap.item).overlay(alignment: .top) { Rule(strong: true) }
            }
        }
        .padding(Gap.inside)
        .frame(width: 300)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.page)
    }

    var checkList: some View {
        VStack(alignment: .leading, spacing: 10) {
            label("Things to check")
            if liveChecks.isEmpty {
                Text("Nothing to check in this collection. Sheaf looks for amounts that should agree, monthly records with gaps, items without a receipt, and files saved twice.")
                    .font(.note).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    let problems = liveChecks.filter { $0.verdict != .agrees }
                    let fine = liveChecks.filter { $0.verdict == .agrees }
                    ForEach(problems) { c in checkRow(c) }
                    if !fine.isEmpty {
                        Button {
                            withAnimation(Motion.quick) { showAgreeing.toggle() }
                        } label: {
                            HStack(spacing: 6) {
                                SIcon(showAgreeing ? "chevron.down" : "chevron.right").font(.note)
                                Text("\(fine.count) \(fine.count == 1 ? "thing looks" : "things look") right")
                            }
                            .foregroundStyle(Theme.soft).padding(.top, problems.isEmpty ? 0 : 8)
                        }
                        .buttonStyle(.plain)
                        if showAgreeing || problems.isEmpty { ForEach(fine) { c in checkRow(c) } }
                    }
                }
            }
        }
    }

    func checkRow(_ c: CanvasCheck) -> some View {
        Button { selectedCheck = c.id } label: {
            HStack(alignment: .top, spacing: 10) {
                SIcon(c.verdict.icon).foregroundStyle(c.verdict.kind.color).padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.title).font(.callout.weight(.medium)).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(c.fileIDs.map(name).sorted().joined(separator: " · "))
                        .font(.note).opacity(0.75).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(c.verdict == .agrees ? Color.primary : Theme.markText)
            .padding(Gap.item)
            .background(c.verdict == .agrees ? Color.clear : Theme.mark)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    func checkDetail(_ c: CanvasCheck) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { selectedCheck = nil } label: { Label("All checks", systemImage: "chevron.left") }
                .buttonStyle(.sheafLink)
            HStack(spacing: 6) {
                SIcon(c.verdict.icon).foregroundStyle(c.verdict.kind.color)
                Text(c.verdict.heading).font(.noteStrong).foregroundStyle(c.verdict.kind.color)
            }
            Text(c.title).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            Text(c.detail).font(.note).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(c.evidence.enumerated()), id: \.offset) { _, p in passageBox(p, c.verdict.kind) }
                }
            }
            .frame(maxHeight: 300)
            if let first = c.links.first {
                Button("Read Side by Side") { reader = first }.buttonStyle(.sheafPrimary).frame(maxWidth: .infinity)
            }
            Button("Dismiss") { dismiss(c) }.buttonStyle(.sheafSecondary).frame(maxWidth: .infinity)
                .help("Hide this finding. You can bring it back from the left.")
        }
    }

    func threadDetail(_ l: PassageLink) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            label("Selected thread")
            HStack(spacing: 8) {
                Text(l.kind.title).font(.title3.weight(.semibold))
            }
            Text(l.kind == .topic ? "Two passages, worded differently" :
                    l.fileCount > 2 ? "\(l.label) appears in \(l.fileCount) files on the canvas" : "\(l.label) appears in both files")
                .font(.note).foregroundStyle(Theme.soft)
            passageBox(l.a, l.kind)
            passageBox(l.b, l.kind)
            VStack(alignment: .leading, spacing: 6) {
                label("Why they are joined")
                Text(l.why).font(.note).fixedSize(horizontal: false, vertical: true)
            }
            Button("Read Side by Side") { reader = l }.buttonStyle(.sheafPrimary).frame(maxWidth: .infinity)
            Button("Hide This Thread") { hide(l) }.buttonStyle(.sheafSecondary).frame(maxWidth: .infinity)
        }
    }

    func name(_ id: Int64) -> String { state.allFiles[id]?.name ?? "File" }

    /// Threads that share one value, listed once: amounts first, then names, dates and passages.
    var threadGroups: [(first: PassageLink, files: Set<Int64>)] {
        var order: [String] = [], groups: [String: (first: PassageLink, files: Set<Int64>)] = [:]
        for l in visible {
            let k = "\(l.kind.rawValue)|\(l.key)"
            if groups[k] == nil { order.append(k); groups[k] = (l, []) }
            groups[k]!.files.formUnion([l.a.fileID, l.b.fileID])
        }
        let rank: [LinkKind: Int] = [.amount: 0, .name: 1, .date: 2, .topic: 3]
        return order.compactMap { groups[$0] }.sorted { (rank[$0.first.kind]!, -$0.files.count) < (rank[$1.first.kind]!, -$1.files.count) }
    }

    func passageBox(_ p: Passage, _ kind: LinkKind) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(p.page > 0 ? "\(name(p.fileID)) · page \(p.page)" : name(p.fileID))
                .font(.note).foregroundStyle(Theme.soft).lineLimit(1).truncationMode(.middle)
            Text(markedText(p.line, [(p.start, p.length, kind)], size: 13)).font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card).overlay(Rectangle().stroke(Theme.hairline))
    }
}

/// One file on the canvas: its name, and the lines that threads start from.
struct CanvasCard: View {
    let file: FileRecord
    let rows: [CanvasRow]
    let more: Int
    let showDate: Bool
    let selectedKeys: Set<String>
    let tapRow: (String) -> Void
    let open: () -> Void

    var subtitle: String {
        var parts: [String] = [file.docType?.capitalized ?? file.ext.uppercased()]
        if showDate { parts.append(Date(timeIntervalSince1970: file.mtime).formatted(date: .abbreviated, time: .omitted)) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                FileIcon(path: file.path, size: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(file.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(Theme.soft).lineLimit(1)
                }
                Spacer(minLength: 0)
                Button(action: open) { SIcon("arrow.up.forward.square") }
                    .buttonStyle(.plain).foregroundStyle(Theme.soft).help("Open \(file.name)").padding(.trailing, 14)
            }
            .padding(.horizontal, 12).frame(height: 52)
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                if rows.isEmpty {
                    Text(file.summary ?? "No shared amounts, names or dates in this file.")
                        .font(.system(size: 12)).foregroundStyle(Theme.soft).lineLimit(3)
                        .padding(.horizontal, 6).padding(.vertical, 4)
                }
                ForEach(rows) { r in
                    let sel = selectedKeys.contains(r.id)
                    Text(markedText(r.line, r.marks, size: 12)).font(.system(size: 12))
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 6).padding(.vertical, 4)
                        .background(sel ? Theme.sage.opacity(0.6) : .clear)
                        .contentShape(Rectangle())
                        .onTapGesture { tapRow(r.id) }
                        .transformAnchorPreference(key: CanvasAnchorKey.self, value: .bounds) { $0[r.id] = $1 }
                        .accessibilityAddTraits(.isButton)
                }
                if more > 0 {
                    Text("+\(more) more").font(.system(size: 11)).foregroundStyle(Theme.soft).padding(.horizontal, 6)
                }
            }
            .padding(8)
        }
        .frame(width: CanvasView.cardWidth, alignment: .leading)
        .background(SheetShape(fold: 20).fill(Theme.card).shadow(color: .black.opacity(0.22), radius: 3, y: 2))
        .overlay(alignment: .topTrailing) {
            // The corner, folded over.
            Path { p in p.move(to: .zero); p.addLine(to: CGPoint(x: 0, y: 20)); p.addLine(to: CGPoint(x: 20, y: 20)); p.closeSubpath() }
                .fill(Theme.sage).frame(width: 20, height: 20).allowsHitTesting(false)
        }
        .transformAnchorPreference(key: CanvasAnchorKey.self, value: .bounds) { $0["card|\(file.id)"] = $1 }
    }
}

/// A sheet of paper with its top right corner cut away for the fold.
struct SheetShape: Shape {
    var fold: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: r.origin); p.addLine(to: CGPoint(x: r.maxX - fold, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY + fold))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.closeSubpath()
        return p
    }
}

/// Two files side by side at the passages a thread joins, with the thread drawn across the gap.
struct CanvasReader: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    let start: PassageLink
    let links: [PassageLink]
    let hide: (PassageLink) -> Void
    @State private var index = 0
    @State private var left: [(page: Int, text: String)] = []
    @State private var right: [(page: Int, text: String)] = []

    var link: PassageLink { links.indices.contains(index) ? links[index] : start }
    /// The thread's two files, always with the first one on the left.
    var leftID: Int64 { start.a.fileID }
    var rightID: Int64 { start.b.fileID }
    func side(_ l: PassageLink, _ id: Int64) -> Passage { l.a.fileID == id ? l.a : l.b }
    func name(_ id: Int64) -> String { state.allFiles[id]?.name ?? "File" }

    var body: some View {
        VStack(spacing: 0) {
            DocumentBar {
                Text(name(leftID)).font(.system(size: 16, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text("and").foregroundStyle(Theme.onInk)
                Text(name(rightID)).font(.system(size: 16, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: Gap.small)
                if links.count > 1 {
                    Button { index = (index - 1 + links.count) % links.count } label: { SheafIcons.sized("chevron.left", 16).contentShape(Rectangle()) }.buttonStyle(.plain).help("Previous thread")
                    Text("Thread \(index + 1) of \(links.count)").font(.line).monospacedDigit().foregroundStyle(Theme.onInk)
                    Button { index = (index + 1) % links.count } label: { SheafIcons.sized("chevron.right", 16).contentShape(Rectangle()) }.buttonStyle(.plain).help("Next thread")
                }
                Button("Done") { dismiss() }.buttonStyle(.sheafLight).keyboardShortcut(.defaultAction)
            }
            HStack(spacing: 0) {
                column(leftID, lines: left)
                Color.clear.frame(width: 170)
                column(rightID, lines: right)
            }
            .overlayPreferenceValue(CanvasAnchorKey.self) { anchors in
                GeometryReader { g in
                    let pa = side(link, leftID), pb = side(link, rightID)
                    if let ra = anchors["L|\(pa.key)"].map({ g[$0] }), let rb = anchors["R|\(pb.key)"].map({ g[$0] }) {
                        let p0 = CGPoint(x: ra.maxX, y: ra.midY), p3 = CGPoint(x: rb.minX, y: rb.midY)
                        let mid = CGPoint(x: (p0.x + p3.x) / 2, y: (p0.y + p3.y) / 2)
                        Path { p in p.move(to: p0); p.addCurve(to: p3, control1: CGPoint(x: mid.x, y: p0.y), control2: CGPoint(x: mid.x, y: p3.y)) }
                            .stroke(link.kind.color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: link.exact ? [] : [6, 5]))
                        Text(link.kind.title).font(.system(size: 11.5, weight: .semibold))
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Theme.card).overlay(Rectangle().stroke(link.kind.color, lineWidth: 1.5))
                            .fixedSize().position(mid)
                    }
                }
                .allowsHitTesting(false)
            }
            .clipped()
            Divider()
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Why they are joined").font(.noteStrong).foregroundStyle(Theme.soft)
                    Text(link.why).font(.note).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Open \(name(leftID))") { state.openFile(leftID) }.buttonStyle(.sheafSecondary)
                Button("Open \(name(rightID))") { state.openFile(rightID) }.buttonStyle(.sheafSecondary)
                Button("Hide This Thread") { hide(link); dismiss() }.buttonStyle(.sheafSecondary)
            }
            .padding(Gap.inside).background(Theme.page)
        }
        .background(Theme.board)
        .frame(minWidth: 980, idealWidth: 1180, minHeight: 620, idealHeight: 760)
        .onAppear {
            index = links.firstIndex { $0.id == start.id } ?? 0
            left = PassageLinker.readableLines(pages: state.store.pageTexts(fileID: leftID))
            right = PassageLinker.readableLines(pages: state.store.pageTexts(fileID: rightID))
        }
    }

    /// Every line of a file, with the values any thread between the two files uses marked.
    func column(_ id: Int64, lines: [(page: Int, text: String)]) -> some View {
        let tag = id == leftID ? "L" : "R"
        let mine = links.map { side($0, id) }
        let current = side(link, id)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                        let key = "\(id)|\(l.page)|\(l.text)"
                        let marks = zip(links, mine).filter { $0.1.key == key }.map { ($0.1.start, $0.1.length, $0.0.kind) }
                        if i == 0 || lines[i - 1].page != l.page, l.page > 0 {
                            Text("Page \(l.page)").font(.noteStrong).foregroundStyle(Theme.soft).padding(.top, i == 0 ? 0 : 12)
                        }
                        Text(markedText(l.text, marks, size: 14)).font(.system(size: 14))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 6).fill(key == current.key ? Theme.sage.opacity(0.6) : .clear))
                            .id(key)
                            .transformAnchorPreference(key: CanvasAnchorKey.self, value: .bounds) { $0["\(tag)|\(key)"] = $1 }
                    }
                }
                .padding(20)
            }
            .background(Theme.card)
            .padding(16)
            .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { proxy.scrollTo(current.key, anchor: .center) } }
            .onChange(of: index) { _, _ in withAnimation(Motion.standard) { proxy.scrollTo(side(link, id).key, anchor: .center) } }
            .onChange(of: lines.count) { _, _ in DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { proxy.scrollTo(current.key, anchor: .center) } }
        }
    }
}


/// Holds the AppKit scroll view a SwiftUI ScrollView is drawn in.
final class ScrollBox { weak var view: NSScrollView? }

/// Finds the scroll view around it, so the canvas can be moved by dragging its background.
struct ScrollFinder: NSViewRepresentable {
    let box: ScrollBox
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { box.view = v.enclosingScrollView }
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {
        if box.view == nil { DispatchQueue.main.async { box.view = v.enclosingScrollView } }
    }
}


extension CheckVerdict {
    var kind: LinkKind {
        switch self {
        case .differs: return .differs
        case .missing, .duplicate: return .missing
        case .agrees: return .agrees
        }
    }
    var heading: String {
        switch self {
        case .differs: return "Doesn't add up"
        case .missing: return "Missing"
        case .duplicate: return "Saved twice"
        case .agrees: return "Looks right"
        }
    }
    var icon: String {
        switch self {
        case .differs: return "exclamationmark.triangle.fill"
        case .missing: return "questionmark.circle.fill"
        case .duplicate: return "doc.on.doc.fill"
        case .agrees: return "checkmark.circle.fill"
        }
    }
}
