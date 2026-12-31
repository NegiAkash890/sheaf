import SwiftUI
import AppKit
import SheafCore

/// Where every screen was left. A screen is made anew each time it is shown, so what should still be there on the way back is kept here.
@MainActor final class LeftOff {
    static let shared = LeftOff()
    var scroll = ScrollMemory()
    var values: [String: Any] = [:]

    /// Both how far it was scrolled and how it was looked at.
    func forget(_ key: String) { scroll.forget(key); values[key] = nil }
    func rename(_ old: String, to new: String) { scroll.rename(old, to: new); if let v = values.removeValue(forKey: old) { values[new] = v } }
    static func graph(_ path: [GraphPlace]) -> String { "graph-" + path.map { "\($0)" }.joined(separator: "/") }
}

/// Like @State, but still there when the screen is shown again: a filter, a sort order, what was folded away.
@MainActor @propertyWrapper struct Remembered<Value>: DynamicProperty {
    @State private var value: Value
    private let key: String

    init(wrappedValue: Value, _ key: String) {
        self.key = key
        _value = State(initialValue: LeftOff.shared.values[key] as? Value ?? wrappedValue)
    }
    var wrappedValue: Value {
        get { value }
        nonmutating set { value = newValue; LeftOff.shared.values[key] = newValue }
    }
    var projectedValue: Binding<Value> { Binding(get: { value }, set: { wrappedValue = $0 }) }
}

extension View {
    /// On what a ScrollView holds: the ScrollView is where it was when this is shown again.
    func keepsPlace(_ key: String) -> some View {
        background(alignment: .topLeading) { PlaceKeeper(key: key, folders: nil, isList: false).frame(width: 1, height: 1).accessibilityHidden(true) }
    }
    /// The same for a List or a Table, on the list itself. `folders` changes with the rows, so folders that were open are only opened
    /// again in the list they were opened in.
    func listKeepsPlace(_ key: String, folders: String? = nil) -> some View {
        background { PlaceKeeper(key: key, folders: folders, isList: true).accessibilityHidden(true) }
    }
}

private struct PlaceKeeper: NSViewRepresentable {
    let key: String
    let folders: String?
    let isList: Bool
    func makeNSView(context: Context) -> PlaceKeeperView { PlaceKeeperView(key: key, folders: folders, isList: isList) }
    func updateNSView(_ v: PlaceKeeperView, context: Context) { v.show(key, folders: folders) }
    static func dismantleNSView(_ v: PlaceKeeperView, coordinator: ()) { v.stop() }
}

/// Watches the scroll view it is in, notes where it is, and puts it back there.
final class PlaceKeeperView: NSView {
    private var key: String
    private var folders: String?
    private let isList: Bool
    private weak var scroller: NSScrollView?
    private var watching: [NSObjectProtocol] = []
    /// Where the list is on its way back to. Nothing is noted down until it is there.
    private var wanted: CGPoint?
    private var last = CGPoint.zero
    private var moving = false
    private var run = 0

    init(key: String, folders: String?, isList: Bool) {
        self.key = key; self.folders = folders; self.isList = isList
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }

    override func viewWillMove(toWindow w: NSWindow?) { super.viewWillMove(toWindow: w); if w == nil { stop() } }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { attach(tries: 12) } }

    func stop() {
        run += 1
        watching.forEach(NotificationCenter.default.removeObserver)
        watching = []; scroller = nil; wanted = nil
    }

    /// Another list in the same place on the screen, such as a folder that was opened.
    func show(_ new: String, folders f: String?) {
        if new != key { key = new; folders = f; if scroller != nil { goBack() } }
        else if f != folders { folders = f; DispatchQueue.main.async { [weak self] in self?.noteFolders() } }
    }

    private func attach(tries: Int) {
        guard window != nil, scroller == nil else { return }
        guard let sv = isList ? listBeside() : enclosingScrollView else {
            if tries > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in self?.attach(tries: tries - 1) } }
            return
        }
        scroller = sv
        let clip = sv.contentView, center = NotificationCenter.default
        clip.postsBoundsChangedNotifications = true
        sv.documentView?.postsFrameChangedNotifications = true
        func on(_ name: Notification.Name, _ from: Any?, _ work: @escaping @MainActor (PlaceKeeperView) -> Void) {
            watching.append(center.addObserver(forName: name, object: from, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { if let self { work(self) } }
            })
        }
        on(NSView.boundsDidChangeNotification, clip) { $0.moved() }
        if let doc = sv.documentView { on(NSView.frameDidChangeNotification, doc) { $0.step() } }
        // A hand on the wheel comes before anything Sheaf was doing.
        on(NSScrollView.willStartLiveScrollNotification, sv) { $0.wanted = nil }
        if let tree = sv.documentView as? NSOutlineView {
            on(NSOutlineView.itemDidExpandNotification, tree) { $0.noteFolders() }
            on(NSOutlineView.itemDidCollapseNotification, tree) { $0.noteFolders() }
        }
        goBack()
    }

    /// The list drawn over this view: a List or Table does not hold what is put behind it.
    private func listBeside() -> NSScrollView? {
        guard let root = window?.contentView, bounds.width > 1 else { return nil }
        let here = convert(bounds, to: nil), middle = CGPoint(x: here.midX, y: here.midY)
        func find(_ v: NSView) -> NSScrollView? {
            if let sv = v as? NSScrollView, sv.documentView is NSTableView, sv.convert(sv.bounds, to: nil).contains(middle) { return sv }
            for s in v.subviews { if let hit = find(s) { return hit } }
            return nil
        }
        return find(root)
    }

    private func goBack() {
        guard let sv = scroller else { return }
        openFolders()
        last = sv.contentView.bounds.origin
        guard let place = LeftOff.shared.scroll.place(key) ?? (last.y > 1 ? CGPoint(x: 0, y: -sv.contentInsets.top) : nil) else { wanted = nil; return }
        wanted = place
        run += 1
        step()
        settle(run, until: Date().addingTimeInterval(2), still: 0)
    }

    /// Lists are laid out over a few frames, and may jump while they are. It holds on until the list has stayed put for a moment.
    private func settle(_ mine: Int, until: Date, still: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self, mine == self.run, self.wanted != nil else { return }
            let there = self.step()
            if still >= 9 || Date() > until { self.wanted = nil; self.note() } else { self.settle(mine, until: until, still: there ? still + 1 : 0) }
        }
    }

    @discardableResult private func step() -> Bool {
        guard let w = wanted, !moving, let sv = scroller, let doc = sv.documentView else { return false }
        let clip = sv.contentView, inset = sv.contentInsets
        let (p, reached) = ScrollMemory.target(w, content: doc.frame.size, window: clip.bounds.size, top: inset.top, bottom: inset.bottom)
        let from = clip.bounds.origin
        if abs(from.x - p.x) >= 1 || abs(from.y - p.y) >= 1 {
            moving = true
            clip.scroll(to: p); sv.reflectScrolledClipView(clip)
            moving = false
            last = p
            return false
        }
        return reached
    }

    private func moved() {
        guard !moving else { return }
        if wanted != nil { return }
        guard let sv = scroller, let doc = sv.documentView else { return }
        guard ScrollMemory.onlyShrank(from: last, content: doc.frame.size, window: sv.contentView.bounds.size, bottom: sv.contentInsets.bottom) else { return note() }
        // Being taken away, or a filter? Only what is still here a moment later was a filter.
        let mine = run
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in if let self, mine == self.run { self.note() } }
    }

    private func note() {
        guard wanted == nil, let sv = scroller else { return }
        last = sv.contentView.bounds.origin
        LeftOff.shared.scroll.left(key, at: last)
    }

    // MARK: Folders that are open in the list

    private struct OpenFolders { let list: String; let rows: [Int] }

    private func noteFolders() {
        guard !moving, let folders, let tree = scroller?.documentView as? NSOutlineView else { return }
        LeftOff.shared.values["open|" + key] = OpenFolders(list: folders, rows: (0..<tree.numberOfRows).filter { tree.isItemExpanded(tree.item(atRow: $0)) })
    }

    /// From the top down, so each row is where it was once the ones above it are open.
    private func openFolders() {
        guard let folders, let tree = scroller?.documentView as? NSOutlineView,
              let was = LeftOff.shared.values["open|" + key] as? OpenFolders, was.list == folders else { return }
        moving = true
        for r in was.rows where r < tree.numberOfRows { if let item = tree.item(atRow: r), !tree.isItemExpanded(item) { tree.expandItem(item) } }
        moving = false
    }
}
