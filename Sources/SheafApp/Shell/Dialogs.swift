import SwiftUI
import AppKit
import SheafCore

// Sheaf's own pop-ups. Each one is a card in two halves: the thing it is about on the left (the book, folder or
// file itself, or a picture of the sheaf), and the question on paper on the right. Nothing uses the system's plain alert.

/// What stands on the left of a pop-up.
enum DialogArt {
    case wheat              // a question about the whole library
    case sprig              // a message
    case folder(String)
    case files([String])

    @MainActor @ViewBuilder var picture: some View {
        switch self {
        case .wheat: LookPicture(name: "sheaf")
        case .sprig: LookPicture(name: "sprig")
        case .folder(let path): FolderIcon(path: path, size: 118)
        case .files(let paths): LoosePages(paths: paths)
        }
    }
}

/// One file as a sheet, or two sheets lying across each other for several.
struct LoosePages: View {
    let paths: [String]
    var body: some View {
        ZStack {
            if paths.count > 1 {
                FileIcon(path: paths[1], size: 96).rotationEffect(.degrees(-7)).offset(x: -18, y: -4)
                FileIcon(path: paths[0], size: 96).rotationEffect(.degrees(5)).offset(x: 18, y: 5)
            } else if let p = paths.first {
                FileIcon(path: p, size: 112)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The card every pop-up is drawn on.
struct SheafDialog<Art: View, Extra: View>: View {
    let title: String
    var message = ""
    let confirm: String
    /// Nil leaves one button, for a message there is nothing to decide about.
    var cancel: String? = "Cancel"
    var ready = true
    let onConfirm: () -> Void
    let onCancel: () -> Void
    let art: Art
    let extra: Extra

    init(_ title: String, message: String = "", confirm: String, cancel: String? = "Cancel", ready: Bool = true,
         onConfirm: @escaping () -> Void, onCancel: @escaping () -> Void = {}, @ViewBuilder art: () -> Art, @ViewBuilder extra: () -> Extra) {
        self.title = title; self.message = message; self.confirm = confirm; self.cancel = cancel; self.ready = ready
        self.onConfirm = onConfirm; self.onCancel = onCancel; self.art = art(); self.extra = extra()
    }

    var body: some View {
        HStack(spacing: 0) {
            art.frame(width: 172).frame(maxHeight: .infinity).background(Theme.board).clipped()
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 22, weight: .semibold)).tracking(-0.3).foregroundStyle(Theme.ink)
                    .lineLimit(3).truncationMode(.middle).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                if !message.isEmpty {
                    Text(message).font(.line).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                extra
                Spacer(minLength: Gap.inside)
                HStack(spacing: Gap.small) {
                    Spacer(minLength: 0)
                    if let cancel { Button(cancel, action: onCancel).buttonStyle(.sheafSecondary).keyboardShortcut(.cancelAction) }
                    Button(confirm, action: onConfirm).buttonStyle(.sheafPrimary).keyboardShortcut(.defaultAction).disabled(!ready)
                }
            }
            .padding(Gap.panel)
            .frame(maxWidth: .infinity, minHeight: 232, alignment: .topLeading)
        }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.page)
        .tint(Theme.accent)
    }
}

/// Asks for a name. The picture on the left is drawn again as the name is typed.
struct NameDialog<Art: View>: View {
    let title: String
    let message: String
    let prompt: String
    let confirm: String
    /// Says what is wrong with a name, or nil when it is fine.
    let problem: (String) -> String?
    let save: (String) -> Void
    let art: (String) -> Art
    @State private var name: String
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    init(_ title: String, message: String = "", prompt: String, start: String = "", confirm: String, problem: @escaping (String) -> String? = { _ in nil },
         @ViewBuilder art: @escaping (String) -> Art, save: @escaping (String) -> Void) {
        self.title = title; self.message = message; self.prompt = prompt; self.confirm = confirm
        self.problem = problem; self.art = art; self.save = save
        _name = State(initialValue: start)
    }

    var body: some View {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines), wrong = clean.isEmpty ? nil : problem(clean)
        SheafDialog(title, message: message, confirm: confirm, ready: !clean.isEmpty && wrong == nil,
                    onConfirm: { dismiss(); save(clean) }, onCancel: { dismiss() }) {
            art(clean)
        } extra: {
            SheafField(prompt: prompt, text: $name, icon: nil).focused($focused).padding(.top, Gap.small)
            if let wrong { Text(wrong).font(.note).foregroundStyle(Theme.rustText).fixedSize(horizontal: false, vertical: true) }
        }
        .onAppear { focused = true }
    }
}

/// Renames a collection, or names a new one, on its own book.
struct CollectionNameDialog: View {
    @EnvironmentObject var state: AppState
    /// Nil makes a new collection from `files`.
    let collection: Cluster?
    var files: [Int64] = []
    var made: () -> Void = {}

    private func taken(_ name: String) -> Bool { state.allClusters.contains { $0.id != collection?.id && $0.label.caseInsensitiveCompare(name) == .orderedSame } }

    var body: some View {
        let n = collection?.memberIDs.count ?? files.count
        NameDialog(collection == nil ? "New collection" : "Rename collection",
                   message: collection == nil ? "The \(n) selected \(n == 1 ? "file goes" : "files go") into it." : "",
                   prompt: "Collection name", start: collection?.label ?? "", confirm: collection == nil ? "Create" : "Rename",
                   problem: { taken($0) ? "There is already a collection called “\($0)”." : nil }, art: { typed in
            // A logo you chose stays; otherwise the book shows the one the new name would get.
            let old = collection?.label ?? ""
            Book(label: typed.isEmpty ? "Name" : typed, count: n, cloth: collection.map { state.cloth($0.id) } ?? state.nextCloth,
                 logo: state.hasChosenStamp(old) ? state.stamp(old) : state.coverStamp(typed), width: 116)
        }) { name in
            if let c = collection { state.renameGroup(c.id, to: name) } else { state.newGroup(named: name, with: files); made() }
        }
    }
}

/// A question or a message that can come from anywhere in the app, shown on the same card in a small window of its own.
@MainActor
enum Ask {
    private final class Card: NSPanel {
        override var canBecomeKey: Bool { true }
        private var answered = false

        func finish(_ answer: NSApplication.ModalResponse) {
            guard !answered, let parent = sheetParent else { return }
            answered = true
            parent.endSheet(self, returnCode: answer)
        }

        override func cancelOperation(_ sender: Any?) { finish(.cancel) }
    }

    /// The window a question belongs to. Never the quick panel, which closes by itself.
    private static var window: NSWindow? {
        for w in [NSApp.mainWindow, NSApp.keyWindow] { if let w, !(w is NSPanel), w.isVisible { return w } }
        return NSApp.windows.first { $0.isVisible && $0.canBecomeMain && !($0 is NSPanel) }
    }

    /// Return to SwiftUI before waiting for a response. A nested modal loop can
    /// prevent the button actions from running when called during a view update.
    static func run(_ title: String, _ message: String, confirm: String, cancel: String? = "Cancel",
                    art: DialogArt, onConfirm: @escaping @MainActor () -> Void = {}) {
        guard let parent = window else {
            // Asked from the menu bar with the window closed: open it, then ask. A question is never dropped.
            AppState.current?.openMainWindow?()
            NSApp.windows.first(where: \.isMiniaturized)?.deminiaturize(nil)
            later(0.6) {
                if window != nil { run(title, message, confirm: confirm, cancel: cancel, art: art, onConfirm: onConfirm); return }
                let plain = NSAlert()
                plain.messageText = title; plain.informativeText = message
                plain.addButton(withTitle: confirm)
                if let cancel { plain.addButton(withTitle: cancel) }
                if plain.runModal() == .alertFirstButtonReturn { onConfirm() }
            }
            return
        }
        let w = Card(contentRect: NSRect(x: 0, y: 0, width: 520, height: 232), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        QuickPanel.dress(w)
        w.isReleasedWhenClosed = false
        w.title = title
        w.contentView = QuickPanel.content(SheafDialog(title, message: message, confirm: confirm, cancel: cancel,
            onConfirm: { [weak w] in w?.finish(.OK) }, onCancel: { [weak w] in w?.finish(.cancel) }) { art.picture } extra: { EmptyView() })
        parent.beginSheet(w) { answer in
            if answer == .OK { onConfirm() }
        }
    }

    /// Puts a question off until whatever is on screen now has finished, such as a sheet closing.
    /// Run from the run loop, not the main queue, so the rest of the app keeps working while it waits.
    static func later(_ delay: TimeInterval = 0.35, _ ask: @escaping @MainActor () -> Void) {
        let t = Timer(timeInterval: delay, repeats: false) { _ in MainActor.assumeIsolated { ask() } }
        RunLoop.main.add(t, forMode: .common)
    }
}

/// A line in a list of things to pick from inside a pop-up.
struct PickRow<Icon: View>: View {
    let name: String
    var note = ""
    @ViewBuilder let icon: Icon
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                HStack(spacing: Gap.item) {
                    icon
                    Text(name).font(.lineStrong).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: Gap.small)
                    if !note.isEmpty { Text(note).font(.note).foregroundStyle(.secondary).monospacedDigit() }
                }
                .padding(.horizontal, Gap.small).frame(height: 42)
                .background(hover ? Theme.sage.opacity(0.7) : .clear)
                Rule()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled().onHover { hover = $0 }
    }
}

/// Collections to pick from, each with its book.
struct CollectionList: View {
    @EnvironmentObject var state: AppState
    let except: Int64?
    let pick: (Int64) -> Void
    var body: some View {
        ForEach(state.clusters.filter { $0.id != except }) { o in
            PickRow(name: o.label.isEmpty ? "Naming" : o.label, note: "\(o.memberIDs.count)") { SmallBook(cloth: state.cloth(o.id), size: 24) } action: { pick(o.id) }
        }
    }
}

/// The dark green strip across the top of a window that shows a document.
struct DocumentBar<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        HStack(spacing: Gap.item) { content }
            .foregroundStyle(.white)
            .padding(.horizontal, Gap.panel).frame(height: 60)
            .frame(maxWidth: .infinity)
            .background(Theme.deep)
            .environment(\.colorScheme, .dark)
    }
}
