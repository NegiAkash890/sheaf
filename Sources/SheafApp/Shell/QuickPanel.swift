import SwiftUI
import AppKit
import Quartz
import Carbon.HIToolbox

/// A system-wide keyboard shortcut (Control-Option-Space). Uses the long-standing
/// hot-key API, which needs no accessibility or input-monitoring permission.
final class HotKey {
    static let shared = HotKey()
    var handler: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var installed = false

    /// Returns noErr when the shortcut is registered; another app may already own the combination.
    @discardableResult
    func register(code: UInt32 = UInt32(kVK_Space), modifiers: UInt32 = UInt32(controlKey | optionKey)) -> OSStatus {
        unregister()
        if !installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { HotKey.shared.handler?() }
                return noErr
            }, 1, &spec, nil, nil)
            installed = true
        }
        let id = EventHotKeyID(signature: OSType(0x4E58_5553), id: 1)      // "NXUS"
        return RegisterEventHotKey(code, modifiers, id, GetApplicationEventTarget(), 0, &ref)
    }

    func unregister() {
        if let r = ref { UnregisterEventHotKey(r); ref = nil }
    }
}

/// A floating panel that can take typing without being a normal window.
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    // Escape closes the preview first, then the panel.
    override func cancelOperation(_ sender: Any?) {
        if QuickPreview.shared.isShowing { QuickPreview.shared.hide() } else { orderOut(nil) }
    }
    // Clicking elsewhere dismisses it, but not a click into its own preview.
    override func resignKey() { super.resignKey(); if !QuickPreview.shared.isShowing { orderOut(nil) } }
    override func orderOut(_ sender: Any?) { QuickPreview.shared.hide(); super.orderOut(sender) }
    // The panel drives Quick Look while it is the key window.
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = QuickPreview.shared; panel.delegate = QuickPreview.shared }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {}
}

/// Quick Look for the quick panel and the menu bar panel. ⌘Y shows the selected file; moving the
/// selection moves the preview. The panel keeps the keyboard, so typing and arrows keep working.
@MainActor
final class QuickPreview: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickPreview()
    private var urls: [URL] = []
    /// Called with +1 or -1 when ↑ or ↓ is pressed while the preview itself has the keyboard.
    var onMove: ((Int) -> Void)?

    var isShowing: Bool { QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible }

    func toggle(urls: [URL], index: Int) { if isShowing { hide() } else { show(urls: urls, index: index) } }

    func show(urls: [URL], index: Int) {
        guard !urls.isEmpty, let p = QLPreviewPanel.shared() else { return }
        self.urls = urls
        p.dataSource = self; p.delegate = self
        p.reloadData()
        p.currentPreviewItemIndex = max(0, min(index, urls.count - 1))
        p.orderFront(nil)
    }

    func update(urls: [URL], index: Int) {
        guard isShowing, let p = QLPreviewPanel.shared(), !urls.isEmpty else { return }
        if urls != self.urls { self.urls = urls; p.reloadData() }
        p.currentPreviewItemIndex = max(0, min(index, urls.count - 1))
    }

    func hide() { if isShowing { QLPreviewPanel.shared().orderOut(nil) } }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { MainActor.assumeIsolated { urls.count } }
    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        MainActor.assumeIsolated { urls[max(0, min(index, urls.count - 1))] as NSURL }
    }
    nonisolated func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown else { return false }
        let d = event.keyCode == 125 ? 1 : (event.keyCode == 126 ? -1 : 0)   // ↓ ↑
        guard d != 0 else { return false }
        MainActor.assumeIsolated { onMove?(d) }
        return true
    }
}

@MainActor
final class QuickPanel {
    static let shared = QuickPanel()

    /// The panel's content. The window keeps a title bar for its rounded corners and shadow, but the content
    /// takes no notice of it: without this the search box sat below an empty strip as tall as the title bar.
    static func content<V: View>(_ view: V) -> NSView {
        let host = NSHostingView(rootView: view)
        host.safeAreaRegions = []
        return host
    }
    /// The quick panel sets its own height as its contents change (see WindowFit), so nothing else may size the window.
    /// A hosting view that is the window's content view resizes the window itself during layout, whatever its sizing
    /// options say; with both at it, layout never settles and AppKit stops the app. Inside a plain view it leaves the window alone.
    static func fitted<V: View>(_ view: V) -> NSView {
        let host = NSHostingView(rootView: view)
        host.safeAreaRegions = []
        host.sizingOptions = []
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 420))
        host.frame = box.bounds
        host.autoresizingMask = [.width, .height]
        box.addSubview(host)
        return box
    }
    static func width(fromMenuBar: Bool) -> CGFloat { fromMenuBar ? 360 : 700 }
    static func dress(_ w: NSWindow) {
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.titlebarSeparatorStyle = .none
        w.backgroundColor = NSColor(Theme.page)
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { w.standardWindowButton(b)?.isHidden = true }
    }
    private var panel: KeyPanel?

    var isVisible: Bool { panel?.isVisible ?? false }

    private var fromMenuBar = false

    /// Opens the panel. From the shortcut it sits high in the middle of the screen; from the menu bar
    /// icon it hangs just under the icon, kept inside the screen's safe area so the notch never covers it.
    func toggle(state: AppState, below anchor: NSRect? = nil) {
        if let p = panel, p.isVisible { p.orderOut(nil); return }
        if panel != nil, fromMenuBar != (anchor != nil) {
            fromMenuBar = anchor != nil
            panel?.contentView = Self.fitted(MenuBarPanel(onDismiss: { [weak panel] in panel?.orderOut(nil) }, fromMenuBar: fromMenuBar).environmentObject(state).environmentObject(state.typing).progressViewStyle(.sheafRing).focusEffectDisabled())
        }
        fromMenuBar = anchor != nil
        if panel == nil {
            let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 420),
                             styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
            Self.dress(p)
            p.isFloatingPanel = true
            p.level = .floating
            p.hidesOnDeactivate = false
            p.isMovableByWindowBackground = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.contentView = Self.fitted(MenuBarPanel(onDismiss: { [weak p] in p?.orderOut(nil) }, fromMenuBar: fromMenuBar).environmentObject(state).environmentObject(state.typing).progressViewStyle(.sheafRing).focusEffectDisabled())
            panel = p
        }
        guard let p = panel else { return }
        // Each time it opens it starts clean, with the cursor in the search field.
        state.query = ""
        state.quickPanelTick &+= 1
        p.setContentSize(NSSize(width: Self.width(fromMenuBar: fromMenuBar), height: p.frame.height))      // the height follows by itself
        if let anchor, let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchor) }) ?? NSScreen.main {
            let f = screen.visibleFrame          // below the menu bar, so below the notch
            let x = min(max(anchor.midX - p.frame.width / 2, f.minX + 8), f.maxX - p.frame.width - 8)
            p.setFrameTopLeftPoint(NSPoint(x: x, y: f.maxY - 6))
        } else if let screen = NSScreen.main {
            let f = screen.visibleFrame
            p.setFrameTopLeftPoint(NSPoint(x: f.midX - p.frame.width / 2, y: f.maxY - f.height * 0.18))
        }
        p.alphaValue = Motion.reduced ? 1 : 0
        p.makeKeyAndOrderFront(nil)
        if !Motion.reduced { NSAnimationContext.runAnimationGroup { $0.duration = 0.12; p.animator().alphaValue = 1 } }
    }
}

/// Sheaf's menu bar icon. Clicking it opens Sheaf's own panel under the icon (see QuickPanel), placed
/// inside the safe area; the system's menu bar window could open partly under the notch.
@MainActor
final class MenuBarItem: NSObject {
    static let shared = MenuBarItem()
    private var item: NSStatusItem?
    private weak var state: AppState?

    func sync(state: AppState) {
        self.state = state
        let show = UserDefaults.standard.object(forKey: "showMenuBarIcon") as? Bool ?? true
        if show, item == nil {
            let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            it.button?.image = Theme.menuBarIcon
            it.button?.setAccessibilityLabel("Sheaf")
            it.button?.target = self
            it.button?.action = #selector(click)
            item = it
        } else if !show, let it = item {
            NSStatusBar.system.removeStatusItem(it); item = nil
        }
    }

    @objc private func click() {
        guard let state, let b = item?.button, let w = b.window else { return }
        QuickPanel.shared.toggle(state: state, below: w.convertToScreen(b.convert(b.bounds, to: nil)))
    }
}
