import SwiftUI
import AppKit

/// Three small AppKit fixes that SwiftUI cannot express:
/// 1. the sidebar can never be dragged shut (there is no toggle to bring it back), and
/// 2. every scroll view has a bookmark ribbon in place of a scroll bar, shown only while scrolling, and
/// 3. the toolbar, which lies on dark green, draws its search field for a dark background in light mode too.
struct WindowTweaks: NSViewRepresentable {
    func makeNSView(context: Context) -> TweakView { TweakView() }
    func updateNSView(_ view: TweakView, context: Context) { view.apply() }

    final class TweakView: NSView {
        private var observer: NSObjectProtocol?
        private var lastRun = Date.distantPast
        private let styled = NSHashTable<NSScrollView>.weakObjects()

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observer.map { NotificationCenter.default.removeObserver($0) }
            guard let window else { return }
            apply()
            // New screens bring new scroll views, so look again, at most every second and a half.
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: window, queue: .main) { [weak self] _ in
                guard let self, Date().timeIntervalSince(self.lastRun) > 1.5 else { return }
                self.apply()
            }
        }

        deinit { observer.map { NotificationCenter.default.removeObserver($0) } }

        func apply() {
            lastRun = Date()
            guard let content = window?.contentViewController, let root = window?.contentView else { return }
            window?.autorecalculatesKeyViewLoop = false   // adding views no longer re-plans the whole Tab order (it cost ~8% of a screen switch)
            lockSidebar(in: content)
            slimScrollers(in: root)
            // The close button sits in the title bar, whose container also holds the toolbar.
            if let bar = window?.standardWindowButton(.closeButton)?.superview?.superview, bar !== root, bar.appearance?.name != .darkAqua {
                bar.appearance = NSAppearance(named: .darkAqua)
            }
        }

        private func lockSidebar(in vc: NSViewController) {
            if let split = vc as? NSSplitViewController, let first = split.splitViewItems.first {
                first.canCollapse = false
                if first.isCollapsed { first.isCollapsed = false }
                return
            }
            for child in vc.children { lockSidebar(in: child) }
        }

        private func slimScrollers(in view: NSView) {
            if let sv = view as? NSScrollView {
                // SwiftUI and the system put their own bar back now and then, so these are checked every time.
                if sv.scrollerStyle != .overlay { sv.scrollerStyle = .overlay }
                if sv.hasVerticalScroller, !(sv.verticalScroller is RibbonScroller) { sv.verticalScroller = RibbonScroller() }
                guard !styled.contains(sv) else { for sub in view.subviews { slimScrollers(in: sub) }; return }
                styled.add(sv)
                sv.autohidesScrollers = true
                sv.scrollerKnobStyle = .default
                // A list of files never needs sideways scrolling; columns resize to fit instead.
                if sv.documentView is NSTableView || sv.documentView is NSOutlineView { sv.hasHorizontalScroller = false }
                sv.horizontalScroller?.controlSize = .small
            }
            for sub in view.subviews { slimScrollers(in: sub) }
        }
    }
}

/// A bookmark in place of the scroll bar: a slim green ribbon with a notched end that shows where you are on the page.
/// It has no track, fades when you stop, and can still be dragged.
final class RibbonScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { self == RibbonScroller.self }
    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}
    override func drawKnob() {
        let r = rect(for: .knob)
        guard r.height > 12 else { return }
        let w: CGFloat = 5, x = r.maxX - w - 3, top = r.minY + 2, end = r.maxY - 2      // a scroller counts from the top down
        let p = NSBezierPath()
        p.move(to: NSPoint(x: x, y: top)); p.line(to: NSPoint(x: x + w, y: top)); p.line(to: NSPoint(x: x + w, y: end))
        p.line(to: NSPoint(x: x + w / 2, y: end - 4)); p.line(to: NSPoint(x: x, y: end)); p.close()
        NSColor(Theme.accent).setFill()
        p.fill()
    }
}
