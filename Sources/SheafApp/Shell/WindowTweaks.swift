import SwiftUI
import AppKit

/// Every scroll view gets a bookmark ribbon in place of a scroll bar, shown only while scrolling. SwiftUI cannot say that.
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
            guard let root = window?.contentView else { return }
            window?.autorecalculatesKeyViewLoop = false   // adding views no longer re-plans the whole Tab order (it cost ~8% of a screen switch)
            slimScrollers(in: root)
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

/// Empty parts of the top strip and the sidebar move the window, and a double click does what the title bar's would.
struct WindowHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Handle() }
    func updateNSView(_ view: NSView, context: Context) {}

    final class Handle: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            guard event.clickCount == 2 else { window?.performDrag(with: event); return }
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "None": break
            case "Minimize": window?.performMiniaturize(nil)
            default: window?.performZoom(nil)
            }
        }
    }
}

/// Makes a small window exactly as tall as its content, keeping its top edge where it is.
struct WindowFit: NSViewRepresentable {
    let height: CGFloat
    func makeNSView(context: Context) -> Fitter { Fitter() }
    func updateNSView(_ view: Fitter, context: Context) { view.height = height; view.fit() }

    final class Fitter: NSView {
        var height: CGFloat = 0 { didSet { height = height.rounded(.up) } }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); fit() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        /// On the next turn of the run loop: a window must not be resized while it is laying itself out.
        func fit() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let w = self.window, self.height > 1, abs(w.frame.height - self.height) >= 1 else { return }
                var f = w.frame
                f.origin.y += f.height - self.height
                f.size.height = self.height
                w.setFrame(f, display: true)
            }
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
