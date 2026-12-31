import SwiftUI
import SheafCore

/// One shortcut in the strip along the bottom of the window, and the card that shows how it is used.
enum ShortcutGuide {
    case preview, move, search, panel, collection, jump, tips

    var label: String {
        switch self {
        case .preview: return "Preview"
        case .move: return "Move"
        case .search: return "Search"
        case .panel: return "Quick panel"
        case .collection: return "Open"
        case .jump: return "Jump"
        case .tips: return "Ask"
        }
    }
    var title: String {
        switch self {
        case .preview: return "Look inside a file"
        case .move: return "Move a file"
        case .search: return "Search by what you remember"
        case .panel: return "Search from any app"
        case .collection: return "Open a collection or a person"
        case .jump: return "Jump straight there"
        case .tips: return "Ask for what you need"
        }
    }
    var how: String {
        switch self {
        case .preview: return "Point at a file, or click it once, then press Space. Press Space again to close it. The arrow keys go to the files around it."
        case .move: return "Click a file and press M. Type the start of a name and press Return. Or drag the file: every place it can go comes to the side."
        case .search: return "Use your own words, a name, a kind of file or a date. Put words in quotes to match them exactly."
        case .panel: return "It opens over whatever you are doing. Type, choose with the arrow keys, and press Return to open the file."
        case .collection: return "Type @ and the start of a name, then press Return to open it. To search inside a collection, press Tab instead and type what to find."
        case .jump: return "Type > and where to go. Add a name to land on that person, collection, file or date. Tab fills in the rest."
        case .tips: return "Type ? and what you want to find, in plain words. A ? on its own shows what else you can type."
        }
    }
}

struct ShortcutHint: View {
    @EnvironmentObject var state: AppState
    let guide: ShortcutGuide
    @State private var open = false
    @State private var hover = false

    var key: String {
        switch guide {
        case .preview: return "Space"
        case .move: return "M"
        case .search: return "⌘F"
        case .panel: return state.quickShortcutLabel
        case .collection: return "@"
        case .jump: return ">"
        case .tips: return "?"
        }
    }

    /// Things to try, with your own collections and names where there are some.
    var examples: [(type: String, does: String)] {
        let biggest = state.clusters.filter { !$0.label.isEmpty }.max { $0.memberIDs.count < $1.memberIDs.count }?.label
        switch guide {
        case .preview, .move, .panel: return []
        case .tips: return [("? screenshots from today", "a kind and a day"), ("? rent agreement", "what it is about"), ("?", "everything you can type")]
        case .search: return [("pdfs from last week", "a kind and a date"), ("larger than 100 MB", "a size"), ("from whatsapp", "where it came from")]
        case .collection:
            guard let b = biggest else { return [("@", "choose a collection")] }
            return [("@", "choose a collection"), ("@\(b) ", "then what to find inside")]
        case .jump:
            var list: [(type: String, does: String)] = [("> people ", "then a name"), ("> open ", "then a file"), ("> dispatch visa", "its papers in a folder"), ("> due ", "your next dates")]
            if let b = biggest { list.insert(("> graph \(b.lowercased())", "that collection in the Graph"), at: 2) }
            return list
        }
    }

    var body: some View {
        Button { open.toggle() } label: {
            KeyHint(key: key, label: guide.label)
                .padding(.horizontal, 5).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 4).fill(open || hover ? Theme.sage.opacity(0.7) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled().onHover { hover = $0 }
        .help("How to use \(guide.label.lowercased())")
        .popover(isPresented: $open, arrowEdge: .top) { card }
    }

    var card: some View {
        VStack(alignment: .leading, spacing: Gap.item) {
            HStack(spacing: Gap.small) {
                Text(guide.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink)
                Spacer(minLength: Gap.small)
                Text(key).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 7).padding(.vertical, 3).background(RoundedRectangle(cornerRadius: 4).fill(Theme.sage))
            }
            Text(guide.how).font(.line).foregroundStyle(Theme.soft).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            if !examples.isEmpty {
                VStack(spacing: 0) {
                    Rule()
                    ForEach(examples, id: \.type) { e in ExampleRow(type: e.type, does: e.does) { tryOut(e.type) } }
                }
            }
            HStack {
                Spacer(minLength: 0)
                tryIt
            }
        }
        .padding(Gap.inside).frame(width: 340, alignment: .leading)
        .background(Theme.page)
    }

    @ViewBuilder var tryIt: some View {
        switch guide {
        case .preview:
            Button("Preview the Chosen File") { open = false; state.togglePreview() }.buttonStyle(.sheafPrimary).disabled(state.selectedFileID == nil)
        case .move: Button("Move the Chosen File") { open = false; _ = Moving.shared.askForChosen(state) }.buttonStyle(.sheafPrimary).disabled(state.selectedFileID == nil)
        case .search: Button("Start Typing") { tryOut("") }.buttonStyle(.sheafPrimary)
        case .panel: Button("Open It") { open = false; after { QuickPanel.shared.toggle(state: state) } }.buttonStyle(.sheafPrimary)
        case .collection: Button("Try It") { tryOut("@") }.buttonStyle(.sheafPrimary)
        case .jump: Button("Try It") { tryOut(">") }.buttonStyle(.sheafPrimary)
        case .tips: Button("Show Them") { tryOut("?") }.buttonStyle(.sheafPrimary)
        }
    }

    /// Puts the words in the search field. An ordinary search runs at once; after "@", ">" and "?" the list opens under the field.
    private func tryOut(_ words: String) {
        open = false
        after {
            state.query = words
            if let c = words.first, !"@>".contains(c), words != "?" { state.runSearch(); state.section = .search } else { state.searchTick &+= 1 }
        }
    }
    /// Once the card has closed, so the cursor can go to the window.
    private func after(_ act: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { MainActor.assumeIsolated { act() } }
    }
}

/// Something to type, as it would be typed, and what it does. Click to try it.
private struct ExampleRow: View {
    let type: String
    let does: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                HStack(spacing: Gap.small) {
                    Text(type).font(.lineStrong).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: Gap.small)
                    Text(does).font(.note).foregroundStyle(Theme.soft).lineLimit(1).layoutPriority(1)
                }
                .padding(.horizontal, Gap.hair).frame(height: 36)
                .background(hover ? Theme.sage.opacity(0.6) : .clear)
                Rule()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled().onHover { hover = $0 }.help("Try it")
    }
}
