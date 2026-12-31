import SwiftUI
import AppKit
import SheafCore

/// One thing you can do with a file or a collection.
struct StampAction: Identifiable {
    var id: String { title }
    let title: String
    let icon: String
    var off: Bool
    var rust: Bool
    let run: () -> Void
    init(_ title: String, _ icon: String, off: Bool = false, rust: Bool = false, run: @escaping () -> Void) {
        self.title = title; self.icon = icon; self.off = off; self.rust = rust; self.run = run
    }
}

/// What a right-click brings up: a sheet of stamps under the thing it is about. Every stamp is a picture with its name, so the
/// one you want is found by place and shape, not by reading down a list.
struct StampSheet: View {
    let actions: [StampAction]
    var cloth: Int?
    let done: () -> Void
    private static let across = 4

    var body: some View {
        let rows = stride(from: 0, to: actions.count, by: Self.across).map { Array(actions[$0..<min($0 + Self.across, actions.count)]) }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 0) {
                    ForEach(row) { a in
                        Stamp(action: a, cloth: cloth) {
                            done()
                            // The sheet goes first, so a question or another card has the window to itself.
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { a.run() }
                        }
                    }
                }
            }
        }
        .padding(Gap.small)
    }

    private struct Stamp: View {
        let action: StampAction
        let cloth: Int?
        let press: () -> Void
        @State private var hover = false
        var body: some View {
            Button(action: press) {
                VStack(spacing: 7) {
                    SheafIcons.sized(action.icon, 22).offset(y: hover && !Motion.reduced ? -2 : 0)
                    Text(action.title).font(.note).lineLimit(2).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(lettering)
                .padding(.horizontal, 4).padding(.top, 12)
                .frame(width: 80, height: 76, alignment: .top)
                .background { if hover, !action.off { if let cloth { ClothFill(index: cloth) } else { action.rust ? Theme.rust : Theme.sage } } }
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).focusEffectDisabled().disabled(action.off).opacity(action.off ? 0.4 : 1)
            .onHover { on in withAnimation(Motion.quick) { hover = on } }
            .accessibilityLabel(action.title)
        }
        private var lettering: Color {
            guard hover, !action.off else { return action.rust ? Theme.rustText : Theme.ink }
            if let cloth { return Look.lettering(cloth) }
            return action.rust ? .white : Theme.ink
        }
    }
}

/// The card for files: which ones, then what can be done with them.
struct FileCard: View {
    @EnvironmentObject var state: AppState
    let ids: [Int64]
    var more: [StampAction] = []
    let done: () -> Void
    var body: some View {
        let files = ids.compactMap { state.allFiles[$0] }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Gap.item) {
                if let f = files.first { FileIcon(path: f.path, size: 30) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(files.count == 1 ? files[0].name : "\(files.count) files").font(.lineStrong).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                    Text(ByteCountFormatter.string(fromByteCount: files.reduce(0) { $0 + $1.size }, countStyle: .file)).font(.note).foregroundStyle(Theme.soft)
                }
            }
            .padding(.horizontal, Gap.inside).padding(.vertical, Gap.item)
            Rule()
            StampSheet(actions: FileMenu.actions(state, ids, more: more), done: done)
        }
        .frame(width: 80 * 4 + Gap.small * 2, alignment: .leading)
        .background(Theme.page)
    }
}

/// The card for a collection, in the colour of its book. Its name is written on it and can be changed right there.
struct BookCard: View {
    @EnvironmentObject var state: AppState
    let collection: Cluster
    let actions: [StampAction]
    let done: () -> Void
    @State private var editing = false
    var body: some View {
        let cloth = state.cloth(collection.id), n = collection.memberIDs.count
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Gap.item) {
                if !collection.label.isEmpty { SheafIcons.sized(state.stamp(collection.label).icon, 24) }
                VStack(alignment: .leading, spacing: 1) {
                    NameInPlace(collection: collection, font: .system(size: 17, weight: .semibold), editing: $editing, clicks: 1) { done() }
                    Text("\(n) \(n == 1 ? "file" : "files")").font(.note).opacity(0.8)
                }
                Spacer(minLength: 0)
                if !editing {
                    Button { editing = true } label: { SheafIcons.sized("pencil", 16).frame(width: 28, height: 28).contentShape(Rectangle()) }
                        .buttonStyle(.plain).focusEffectDisabled().help("Rename").accessibilityLabel("Rename")
                }
            }
            .foregroundStyle(Look.lettering(cloth))
            .padding(.horizontal, Gap.inside).frame(height: 64)
            .background { ClothFill(index: cloth) }
            StampSheet(actions: actions, cloth: cloth, done: done)
        }
        .frame(width: 80 * 4 + Gap.small * 2, alignment: .leading)
        .background(Theme.page)
    }
}

/// The name of a collection, changed where it stands. Return keeps the new name, Esc keeps the old one.
struct NameInPlace: View {
    @EnvironmentObject var state: AppState
    let collection: Cluster
    let font: Font
    @Binding var editing: Bool
    var clicks = 2
    var saved: () -> Void = {}
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        if editing {
            // As wide as what is written in it, like the name it stands in for.
            Text(text + "  ").font(font).lineLimit(1).opacity(0).frame(minWidth: 90, alignment: .leading).accessibilityHidden(true)
                .overlay {
                    TextField("", text: $text).textFieldStyle(.plain).font(font).lineLimit(1).focused($focused)
                        .onSubmit { save() }
                        .onExitCommand { editing = false }
                        .accessibilityLabel("Collection name")
                }
                .overlay(alignment: .bottom) { Rectangle().frame(height: 1.5).offset(y: 2) }
                .onAppear { text = collection.label; DispatchQueue.main.async { focused = true } }
                .onChange(of: focused) { _, now in if !now, editing { save() } }
        } else {
            Text(collection.label.isEmpty ? "Name?" : collection.label).font(font).lineLimit(1).truncationMode(.tail)
                .contentShape(Rectangle())
                .onTapGesture(count: clicks) { editing = true }
                .help(collection.label + "\n" + (clicks == 1 ? "Click to rename" : "Double-click to rename"))
                .accessibilityAction(named: "Rename") { editing = true }
        }
    }

    private func save() {
        guard editing else { return }
        editing = false
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != collection.label else { return }
        if state.allClusters.contains(where: { $0.id != collection.id && $0.label.caseInsensitiveCompare(name) == .orderedSame }) {
            state.alert = "There is already a collection called “\(name)”."
            return
        }
        state.renameGroup(collection.id, to: name)
        saved()
    }
}

/// A collection's name that looks after its own editing.
struct EditableName: View {
    let collection: Cluster
    let font: Font
    @State private var editing = false
    var body: some View { NameInPlace(collection: collection, font: font, editing: $editing) }
}

/// Takes right-clicks (and Control-clicks) and lets everything else through to what is underneath.
private struct RightClick: NSViewRepresentable {
    let hit: (CGPoint) -> Void
    final class Catcher: NSView {
        var hit: ((CGPoint) -> Void)?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let e = NSApp.currentEvent else { return nil }
            switch e.type {
            case .rightMouseDown, .rightMouseUp: return super.hitTest(point)
            case .leftMouseDown, .leftMouseUp: return e.modifierFlags.contains(.control) ? super.hitTest(point) : nil
            default: return nil
            }
        }
        override func rightMouseDown(with event: NSEvent) { hit?(convert(event.locationInWindow, from: nil)) }
        override func mouseDown(with event: NSEvent) { hit?(convert(event.locationInWindow, from: nil)) }
    }
    func makeNSView(context: Context) -> Catcher { let v = Catcher(); v.hit = hit; return v }
    func updateNSView(_ v: Catcher, context: Context) { v.hit = hit }
}

private struct CardOnRightClick<Card: View>: ViewModifier {
    @ViewBuilder let card: (@escaping () -> Void) -> Card
    @State private var open = false
    @State private var at = CGPoint.zero
    func body(content: Content) -> some View {
        content.overlay {
            RightClick { at = $0; open = true }
                .popover(isPresented: $open, attachmentAnchor: .rect(.rect(CGRect(x: at.x, y: at.y, width: 1, height: 1))), arrowEdge: .bottom) {
                    card { open = false }
                }
                .accessibilityHidden(true)
        }
        .accessibilityAction(named: "Show Actions") { open = true }
    }
}

extension View {
    /// Right-click brings up a card. It is made only when it opens, so long lists stay quick.
    func rightClickCard<Card: View>(@ViewBuilder _ card: @escaping (@escaping () -> Void) -> Card) -> some View {
        modifier(CardOnRightClick(card: card))
    }
    func fileCard(_ id: Int64) -> some View { rightClickCard { done in FileCard(ids: [id], done: done) } }
}
