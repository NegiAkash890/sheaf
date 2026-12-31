import SwiftUI
import AppKit
import SheafCore

/// What is being moved. It lives apart from AppState, so picking up a file redraws the tray and not every screen.
@MainActor
final class Moving: ObservableObject {
    static let shared = Moving()
    /// What is held under the pointer: file ids, "group:" and a collection, or in Organise the ids of moves.
    @Published private(set) var held: String?
    /// Files, or in Organise moves, waiting for a place to be picked without dragging.
    @Published var asked: [Int64]?
    /// What is ticked or chosen on the screen that is open.
    var chosen: [Int64] = []
    /// Places used in this session, the latest first.
    private(set) var recent: [String] = []
    private var watch: Timer?
    private var waiting: String?, down = 0, up = 0
    /// The tray comes out on the side the pointer is not on, or it would slide in under what is held.
    private(set) var onLeft = false

    /// Call when a drag starts. macOS does not say when one ends, so the mouse button is watched.
    func hold(_ s: String) -> NSItemProvider {
        watch?.invalidate()
        waiting = s; down = 0; up = 0
        if let w = NSApp.keyWindow ?? NSApp.mainWindow { onLeft = NSEvent.mouseLocation.x > w.frame.minX + w.frame.width * 0.6 }
        let t = Timer(timeInterval: 0.08, repeats: true) { _ in MainActor.assumeIsolated { Moving.shared.look() } }
        RunLoop.main.add(t, forMode: .common)
        watch = t
        return NSItemProvider(object: s as NSString)
    }
    private func look() {
        if NSEvent.pressedMouseButtons & 1 == 1 {
            down += 1; up = 0
            if held == nil, down == 2 { asked = nil; withAnimation(Motion.standard) { held = waiting } }
        } else {
            up += 1
            // A moment longer, so the place it was let go over can still take it.
            if up > 4 || held == nil { letGo() }
        }
    }
    func letGo() {
        watch?.invalidate(); watch = nil; waiting = nil
        if held != nil { withAnimation(Motion.standard) { held = nil } }
    }
    /// For pictures of the tray.
    func show(_ s: String?) { held = s }

    func ask(_ ids: [Int64]) {
        guard !ids.isEmpty else { return }
        withAnimation(Motion.standard) { asked = ids }
    }
    /// M was pressed. False when nothing is chosen, so the key goes on to whatever else wants it.
    func askForChosen(_ state: AppState) -> Bool {
        guard held == nil else { return false }
        if asked != nil { close(); return true }
        let ids = !chosen.isEmpty ? chosen : (state.section == .organise ? [] : [state.selectedFileID].compactMap { $0 })
        guard !ids.isEmpty, ![.settings, .history, .radar, .overview, .ask].contains(state.section) else { return false }
        ask(ids)
        return true
    }
    func close() { withAnimation(Motion.standard) { asked = nil } }
    func sent(to place: String) {
        recent.removeAll { $0 == place }
        if !place.isEmpty { recent.insert(place, at: 0) }
        if recent.count > 12 { recent.removeLast() }
        TrayNews.shared.done += 1
        close()
    }
}

/// What came of it, for the screens. They do not watch `Moving` itself, or they would be drawn again each time a file is picked up.
@MainActor
final class TrayNews: ObservableObject {
    static let shared = TrayNews()
    struct Merge: Equatable { let from: Int64, to: Int64 }
    /// A collection was let go over another. Collections asks what to do.
    @Published var merge: Merge?
    /// Goes up each time files were sent somewhere, so selections can be cleared.
    @Published var done = 0
}

extension View {
    /// Can be picked up. The places it can go to come out at the side as soon as it is.
    func carried<P: View>(_ payload: @escaping () -> String, @ViewBuilder preview: @escaping () -> P) -> some View {
        onDrag({ Moving.shared.hold(payload()) }, preview: preview)
    }
}

/// What a held file looks like, with how many are held.
struct CarriedFiles: View {
    let path: String
    let name: String
    let count: Int
    var body: some View {
        HStack(spacing: Gap.small) {
            FileIcon(path: path, size: 22)
            Text(count > 1 ? "\(count) files" : name).font(.lineStrong).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
        }
        .padding(.horizontal, Gap.item).frame(maxWidth: 260, minHeight: 38)
        .background(Theme.cream).environment(\.colorScheme, .light)
    }
}

/// Somewhere a file can go.
struct MovePlace: Identifiable, Equatable {
    enum Goal: Equatable { case collection(Int64), chapter([String]), folder(String), nowhere }
    let goal: Goal
    let name: String
    var count = 0
    var cloth = 0
    var id: String {
        switch goal {
        case .collection(let c): return "c\(c)"
        case .chapter(let p): return "h" + p.joined(separator: "\u{1F}")
        case .folder(let f): return "f" + f
        case .nowhere: return "out"
        }
    }
}

/// Places under one heading.
private struct MovePart { let title: String, places: [MovePlace] }

/// The places a file can go, at the side of every screen that has files. Pick a file up and they all come out at once, so there is
/// nothing to scroll to. Or press M and type the start of a name.
struct MoveTrayHost: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var moving = Moving.shared
    @State private var naming: Naming?
    private struct Naming: Identifiable { let ids: [Int64], folder: Bool; let id = UUID() }

    private var folders: Bool { state.section == .organise }
    private var current: What? {
        if let h = moving.held { return Self.read(h) }
        return moving.asked.map { What(group: nil, ids: $0) }
    }
    private func closest(to moved: [Int64]) -> @Sendable () -> [Int64] {
        let store = state.store, inside = Set(moved)
        let books = state.clusters.filter { !$0.label.isEmpty && !inside.isSubset(of: $0.memberIDs) }
        return { store.closestCollections(to: moved, among: books) }
    }

    var body: some View {
        GeometryReader { g in
            HStack(spacing: 0) {
                let left = moving.held != nil && moving.onLeft
                if !left { Spacer(minLength: 0) }
                if let what = current {
                    MoveTray(title: title(what), groups: groups(what), room: g.size, dragging: moving.held != nil,
                             closest: closest(to: files(what)), home: { home($0) },
                             recent: moving.recent, new: what.group != nil ? nil : (folders ? "New Folder" : "New Collection"),
                             send: { send($0, $1 ?? what) },
                             make: { naming = Naming(ids: ($0 ?? what).ids, folder: folders); moving.close() },
                             close: { moving.close() })
                        .overlay(alignment: left ? .trailing : .leading) { Rectangle().fill(Theme.accent).frame(width: 3) }
                        .transition(.move(edge: left ? .leading : .trailing))
                }
                if left { Spacer(minLength: 0) }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .trailing)
        }
        .clipped()
        .allowsHitTesting(moving.held != nil || moving.asked != nil)
        .onChange(of: state.section) { _, _ in moving.chosen = []; moving.asked = nil }
        .sheet(item: $naming) { n in
            if n.folder {
                NameDialog("New folder", message: n.ids.count == 1 ? "The file goes into it when you move the plan." : "The \(n.ids.count) files go into it when you move the plan.",
                           prompt: "Folder name", confirm: "Create", problem: { PathSafety.sanitizeComponent($0).isEmpty || $0.hasPrefix(".") ? "Try another name." : nil },
                           art: { _ in FolderIcon(path: state.organiseRoot?.path ?? "", size: 118) }) { make($0, n.ids) }
            } else {
                CollectionNameDialog(collection: nil, files: n.ids) { moving.sent(to: "") }.environmentObject(state)
            }
        }
    }

    struct What { let group: Int64?, ids: [Int64] }
    static func read(_ s: String) -> What {
        if s.hasPrefix("group:") { return What(group: Int64(s.dropFirst(6)), ids: []) }
        return What(group: nil, ids: s.split(separator: ",").compactMap { Int64($0) })
    }

    private func title(_ w: What) -> String {
        if w.group != nil { return "Merge with" }
        return w.ids.count == 1 ? "Move to" : "Move \(w.ids.count) files to"
    }

    /// The files behind what is held, to find the collections closest to them.
    private func files(_ w: What) -> [Int64] {
        if let g = w.group { return state.clusters.first { $0.id == g }?.memberIDs ?? [] }
        guard folders else { return w.ids }
        let ops = Set(w.ids)
        return state.planOps.filter { ops.contains($0.id) }.map(\.fileID)
    }
    /// The place on this tray that stands for a collection.
    private func home(_ c: Int64) -> String {
        guard folders else { return "c\(c)" }
        return "f" + (state.planLayout?.layout.home.filter { $0.value == c }.keys.min { $0.count < $1.count } ?? "")
    }

    private func groups(_ w: What) -> [MovePart] {
        if folders {
            guard let l = state.planLayout?.layout else { return [] }
            let ops = Set(w.ids), root = state.organiseRoot.map { $0.path + "/" } ?? ""
            let places = l.folders.compactMap { f -> MovePlace? in
                let inside = l.byFolder[f] ?? []
                guard inside.reduce(0, { $0 + (ops.contains($1.id) ? 1 : 0) }) < ops.count else { return nil }      // they are all going there already
                return MovePlace(goal: .folder(f), name: FolderTrail.tidy(f.hasPrefix(root) ? String(f.dropFirst(root.count)) : (f as NSString).lastPathComponent),
                                 count: inside.count, cloth: l.home[f].map { state.cloth($0) } ?? 0)
            }
            return [MovePart(title: "All folders", places: places)]
        }
        var out: [MovePart] = []
        let open = state.section == .groups ? state.openBook.flatMap { id in state.clusters.first { $0.id == id } } : nil
        // The parts of the open book are as far apart as its files are many.
        if w.group == nil, let open, let lines = state.contents[open.id] {
            let parts = lines.filter { $0.depth > 0 && !$0.leftOver }
            if !parts.isEmpty {
                out.append(MovePart(title: "In \(open.label)", places: parts.map { p -> MovePlace in
                    let trail = (1...p.path.count).map { state.chapterTitle(Array(p.path.prefix($0)), of: open) }
                    return MovePlace(goal: .chapter(p.path), name: trail.joined(separator: " › "), count: p.total, cloth: state.cloth(open.id))
                }))
            }
        }
        let ids = Set(w.ids)
        let others = state.clusters.filter { c in w.group != nil ? c.id != w.group : !ids.isSubset(of: c.memberIDs) }
            .sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        out.append(MovePart(title: "All collections", places: others.map { c -> MovePlace in
            MovePlace(goal: .collection(c.id), name: c.label.isEmpty ? "Name?" : c.label, count: c.memberIDs.count, cloth: state.cloth(c.id))
        }))
        if w.group == nil, w.ids.contains(where: { state.cluster(of: $0) != nil }) {
            out.append(MovePart(title: "Or take out", places: [MovePlace(goal: .nowhere, name: "Not in a collection")]))
        }
        return out
    }

    private func send(_ p: MovePlace, _ w: What) {
        switch p.goal {
        case .folder(let f): state.retarget(w.ids, to: f)
        case .chapter(let path):
            guard let open = state.openBook.flatMap({ id in state.clusters.first { $0.id == id } }) else { return }
            state.put(w.ids, in: path, of: open)
        case .collection(let c):
            if let g = w.group { if g != c { TrayNews.shared.merge = .init(from: g, to: c) } } else { state.move(w.ids, toGroup: c) }
        case .nowhere: state.move(w.ids, toGroup: nil)
        }
        moving.sent(to: p.id)
    }

    /// A folder that is not in the plan yet, or the one that has that name already.
    private func make(_ name: String, _ ids: [Int64]) {
        guard let root = state.organiseRoot else { return }
        let folder = root.path + "/" + PathSafety.sanitizeComponent(name)
        let same = state.planLayout?.layout.folders.first { $0.caseInsensitiveCompare(folder) == .orderedSame } ?? folder
        state.retarget(ids, to: same)
        moving.sent(to: "f" + same)
    }
}

private struct MoveTray: View {
    let title: String
    let groups: [MovePart]
    let room: CGSize
    let dragging: Bool
    let closest: @Sendable () -> [Int64]
    let home: (Int64) -> String
    let recent: [String]
    let new: String?
    let send: (MovePlace, MoveTrayHost.What?) -> Void
    let make: (MoveTrayHost.What?) -> Void
    let close: () -> Void

    @State private var near: [String]?
    @State private var typed = ""
    @State private var marked: String?
    /// The row at the top while files are held over an end of the list.
    @State private var row = 0
    @FocusState private var typing: Bool

    private static let tile: CGFloat = 36, head: CGFloat = 34, across: CGFloat = 204

    private var all: [MovePlace] { groups.flatMap(\.places) }

    /// The likeliest places first, then the ones you used last, then every one of them.
    private var shown: [MovePart] {
        if !typed.trimmingCharacters(in: .whitespaces).isEmpty {
            let every = all
            return [MovePart(title: "", places: PlaceFinder.matches(typed, in: every.map(\.name)).map { every[$0] })]
        }
        guard all.count > 8 else { return groups }
        let by = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let first = (near ?? []).compactMap { by[$0] }
        let last = recent.filter { !(near ?? []).contains($0) }.compactMap { by[$0] }.prefix(3)
        // Room is kept for the closest ones until they are known, so nothing moves under the pointer.
        var out: [MovePart] = []
        if near == nil || !first.isEmpty { out.append(MovePart(title: "Closest", places: first)) }
        if !last.isEmpty { out.append(MovePart(title: "Used last", places: Array(last))) }
        return out + groups
    }

    private func rows(_ n: Int, _ list: [MovePart]) -> Int {
        list.reduce(0) { $0 + (($1.title == "Closest" ? 3 : $1.places.count) + n - 1) / n }
    }
    /// While dragging, as many columns as it takes to show every place at once.
    private var columns: Int {
        guard dragging else { return 1 }
        let list = shown, most = max(1, min(3, Int((room.width * 0.66 - Gap.inside * 2) / Self.across)))
        let free = room.height - 52 - (new == nil ? 0 : 52)
        return (1...most).first { CGFloat(rows($0, list)) * Self.tile + CGFloat(list.count) * Self.head <= free } ?? most
    }

    var body: some View {
        let n = columns, list = shown
        let free = room.height - 52 - (new == nil ? 0 : 52) - (dragging ? 0 : 50)
        let tall = CGFloat(rows(n, list)) * Self.tile + CGFloat(list.count) * Self.head > free
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Gap.small) {
                Text(title).font(.blockTitle).foregroundStyle(Theme.ink).lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer(minLength: Gap.small)
                if !dragging {
                    Button(action: close) { SheafIcons.sized("xmark", 14).frame(width: 26, height: 26).contentShape(Rectangle()) }
                        .buttonStyle(.plain).foregroundStyle(Theme.soft).keyboardShortcut(.cancelAction).help("Close (Esc)").accessibilityLabel("Close")
                }
            }
            .padding(.horizontal, Gap.inside).frame(height: 52)
            if !dragging {
                SheafField(prompt: "Type the start of a name", text: $typed).focused($typing)
                    .onKeyPress(.downArrow) { step(1) }.onKeyPress(.upArrow) { step(-1) }
                    .onSubmit { if let p = markedPlace { send(p, nil) } }
                    .padding(.horizontal, Gap.inside).padding(.bottom, Gap.inside)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(list.enumerated()), id: \.offset) { g, part in
                            if !part.title.isEmpty {
                                Text(part.title).font(.noteStrong).foregroundStyle(Theme.soft).lineLimit(1)
                                    .padding(.horizontal, Gap.small).frame(height: Self.head, alignment: .bottomLeading).padding(.bottom, 0)
                            }
                            ForEach(lines(part, n), id: \.id) { line in
                                HStack(spacing: 0) {
                                    ForEach(line.places) { p in
                                        MoveTile(place: p, marked: !dragging && marked == p.id, height: Self.tile) { send(p, $0) }
                                    }
                                    ForEach(0..<(n - line.places.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity) }
                                }
                                .frame(height: Self.tile).id("\(g)|\(line.id)")
                            }
                        }
                        if list.allSatisfy(\.places.isEmpty), near != nil || !typed.isEmpty {
                            Text(typed.isEmpty ? "There is nowhere else yet." : "Nothing has that name.").font(.line).foregroundStyle(Theme.soft).padding(Gap.small)
                        }
                    }
                    .padding(.horizontal, Gap.small).padding(.bottom, Gap.small)
                }
                .scrollIndicators(dragging ? .never : .automatic)
                .overlay(alignment: .top) { if dragging && tall && row > 0 { EndOfTray(up: true) { turn(-1, n, list, proxy) } } }
                .overlay(alignment: .bottom) { if dragging && tall { EndOfTray(up: false) { turn(1, n, list, proxy) } } }
                .onChange(of: marked) { _, m in
                    guard !dragging, let m, let at = place(of: m, list) else { return }
                    proxy.scrollTo(at)
                }
            }
            if let new {
                Rule()
                NewPlace(name: new, dragging: dragging) { make($0) }
            }
        }
        .frame(width: dragging ? CGFloat(n) * Self.across + Gap.small * 2 : 320)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.board)
        .contentShape(Rectangle())
        // Let go between two places: nothing moves, and the page under the tray does not take it either.
        .dropDestination(for: String.self) { _, _ in false }
        .task {
            let find = closest
            let found = await Task.detached(priority: .userInitiated) { find() }.value
            var seen = Set<String>()
            near = found.map(home).filter { seen.insert($0).inserted }
            if marked == nil { marked = shown.first { !$0.places.isEmpty }?.places.first?.id }
        }
        .onAppear { if !dragging { typing = true } }
        .onChange(of: typed) { _, _ in marked = shown.first?.places.first?.id }
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }

    private struct Line: Identifiable { let id: String; let places: [MovePlace] }
    private func lines(_ part: MovePart, _ n: Int) -> [Line] {
        var out = stride(from: 0, to: part.places.count, by: n).map { i in
            Line(id: part.places[i].id, places: Array(part.places[i..<min(i + n, part.places.count)]))
        }
        if part.title == "Closest", near == nil { while out.count < (3 + n - 1) / n { out.append(Line(id: "wait\(out.count)", places: [])) } }
        return out
    }

    private var markedPlace: MovePlace? { shown.lazy.flatMap(\.places).first { $0.id == marked } }
    /// The arrow keys go through what is listed. A place listed twice counts once.
    private func step(_ d: Int) -> KeyPress.Result {
        var seen = Set<String>()
        let ids = shown.flatMap(\.places).map(\.id).filter { seen.insert($0).inserted }
        guard !ids.isEmpty else { return .handled }
        let i = marked.flatMap { ids.firstIndex(of: $0) } ?? -1
        marked = ids[max(0, min(ids.count - 1, i + d))]
        return .handled
    }
    private func place(of id: String, _ list: [MovePart]) -> String? {
        list.enumerated().lazy.compactMap { g, part in part.places.contains { $0.id == id } ? "\(g)|\(id)" : nil }.first
    }
    /// Held over an end of the list: it goes on by three rows at a time, much faster than macOS does it by itself.
    private func turn(_ d: Int, _ n: Int, _ list: [MovePart], _ proxy: ScrollViewProxy) {
        let ids = list.enumerated().flatMap { g, part in lines(part, n).map { "\(g)|\($0.id)" } }
        guard !ids.isEmpty else { return }
        let seen = max(1, Int((room.height - 170) / Self.tile))
        row = max(0, min(max(0, ids.count - seen), row + d * 3))
        withAnimation(.linear(duration: 0.14)) { proxy.scrollTo(ids[row], anchor: .top) }
    }
}

/// One place. A click sends the files there, and so does letting go over it.
private struct MoveTile: View {
    let place: MovePlace
    let marked: Bool
    let height: CGFloat
    let send: (MoveTrayHost.What?) -> Void
    @State private var over = false
    @State private var hover = false
    var body: some View {
        HStack(spacing: Gap.small) {
            switch place.goal {
            case .folder(let f): FolderIcon(path: f, size: 20)
            case .nowhere: SheafIcons.sized("doc", 17).frame(width: 20)
            default: SmallBook(cloth: place.cloth, size: 19).frame(width: 20)
            }
            // Inside another folder or chapter: its own name first, and where it is below.
            let trail = place.name.components(separatedBy: " › ")
            VStack(alignment: .leading, spacing: 0) {
                Text(trail.last ?? "").font(trail.count > 1 ? .system(size: 13, weight: .semibold) : .lineStrong).lineLimit(1)
                if trail.count > 1 { Text(trail.dropLast().joined(separator: " › ")).font(.system(size: 10.5)).opacity(0.8).lineLimit(1).truncationMode(.head) }
            }
            Spacer(minLength: Gap.hair)
            if place.goal != .nowhere { Text("\(place.count)").font(.note).monospacedDigit().opacity(0.75) }
        }
        .foregroundStyle(over ? Color.white : Theme.ink)
        .padding(.horizontal, Gap.small).frame(maxWidth: .infinity).frame(height: height - 2)
        .background(RoundedRectangle(cornerRadius: 4).fill(over ? Theme.tab : (marked || hover ? Theme.card : .clear)))
        .frame(height: height)
        .contentShape(Rectangle())
        .onTapGesture { send(nil) }
        .onHover { hover = $0 }
        .dropDestination(for: String.self) { items, _ in
            guard let s = items.first else { return false }
            let what = MoveTrayHost.read(items.count > 1 && !s.hasPrefix("group:") ? items.joined(separator: ",") : s)
            guard what.group != nil || !what.ids.isEmpty else { return false }
            send(what)
            return true
        } isTargeted: { over = $0 }
        .help(place.name)
        .accessibilityElement(children: .combine).accessibilityAddTraits(marked ? [.isButton, .isSelected] : .isButton).accessibilityAction { send(nil) }
    }
}

/// An end of the list with more beyond it.
private struct EndOfTray: View {
    let up: Bool
    let turn: () -> Void
    @State private var over = false
    var body: some View {
        SheafIcons.sized("chevron.down", 14).rotationEffect(.degrees(up ? 180 : 0)).foregroundStyle(over ? Color.white : Theme.ink)
            .frame(maxWidth: .infinity).frame(height: 30)
            .background(over ? Theme.tab : Theme.sage).contentShape(Rectangle())
            .dropDestination(for: String.self) { _, _ in false } isTargeted: { over = $0 }
            .task(id: over) {
                guard over else { return }
                while !Task.isCancelled { turn(); try? await Task.sleep(for: .milliseconds(150)) }
            }
            .accessibilityHidden(true)
    }
}

/// A place that does not exist yet.
private struct NewPlace: View {
    let name: String
    let dragging: Bool
    let make: (MoveTrayHost.What?) -> Void
    @State private var over = false
    @State private var hover = false
    var body: some View {
        HStack(spacing: Gap.small) {
            SheafIcons.sized("plus.square.on.square", 17).frame(width: 20)
            Text(name).font(.lineStrong)
            Spacer(minLength: 0)
        }
        .foregroundStyle(over ? Color.white : Theme.ink)
        .padding(.horizontal, Gap.inside).frame(maxWidth: .infinity).frame(height: 51)
        .background(over ? Theme.tab : (hover ? Theme.card : .clear)).contentShape(Rectangle())
        .onTapGesture { make(nil) }.onHover { hover = $0 }
        .dropDestination(for: String.self) { items, _ in
            let what = MoveTrayHost.read(items.joined(separator: ","))
            guard !what.ids.isEmpty else { return false }
            // The question opens once the drag is over.
            DispatchQueue.main.async { make(what) }
            return true
        } isTargeted: { over = $0 }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { make(nil) }
    }
}
