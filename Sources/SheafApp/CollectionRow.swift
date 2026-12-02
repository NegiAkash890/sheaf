import SwiftUI
import SheafCore

/// What one collection row shows, as plain values. The row is redrawn only when these change, so
/// hovering one row, ticking files, or anything else happening in the app leaves the other rows alone.
struct CollectionRowData: Equatable {
    var id: Int64
    var label: String
    var tint: Color
    var count: Int
    var suggested: Int
    var photos: [String]
    var kinds: [String]
    /// How many files match the highlighted kind, or nil when nothing is highlighted.
    var lit: Int?
    var litKind: String
    var expanded: Bool
    var selected: Bool
    var picking: Bool
    var allPicked: Bool
    var dropTargeted: Bool
    var combineOpen: Bool
}

/// What the row's buttons do. Not compared: a row with the same data keeps its old actions, which is
/// fine because each one only reaches state that lives outside the row.
struct CollectionRowActions {
    var toggle: () -> Void
    var open: () -> Void
    var rename: () -> Void
    var showSuggested: () -> Void
    var setCombineOpen: (Bool) -> Void
    var combineList: () -> AnyView
    var showInGraph: () -> Void
    var gather: () -> Void
    var pickAll: () -> Void
    var drop: ([String]) -> Bool
    var targeted: (Bool) -> Void
}

/// A collection's header row in Collections: name, size, a glimpse of what is inside, and its tools on hover.
struct CollectionHeaderRow: View, Equatable {
    let d: CollectionRowData
    let a: CollectionRowActions
    @State private var hovered = false

    static func == (l: CollectionHeaderRow, r: CollectionHeaderRow) -> Bool { l.d == r.d }

    var body: some View {
        // The combine list is anchored to its button, so the tools stay while it is open: moving the
        // pointer onto the list leaves the row, and taking the button away would close the list.
        let tools = hovered || d.expanded || d.combineOpen
        HStack {
            // Plain tappable shapes rather than buttons: every row is built when it scrolls into view, and a
            // full button (with its own hover tracking and tooltip) costs several times as much to build.
            SheafIcons.sized("chevron.right", 11)
                .frame(width: 14, height: 14).contentShape(Rectangle())
                .rotationEffect(.degrees(d.expanded ? 90 : 0))
                .foregroundStyle(.secondary)
                .onTapGesture(perform: a.toggle)
                .accessibilityElement().accessibilityAddTraits(.isButton)
                .accessibilityLabel(d.expanded ? "Collapse collection" : "Expand collection")
                .accessibilityAction { a.toggle() }
            pill
            // Tools are built only while shown: hidden buttons still count as places the keyboard can go,
            // and macOS re-walks every one of them on each layout.
            if tools {
                Button(action: a.rename) { SIcon("pencil") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("Rename this collection").accessibilityLabel("Rename collection")
            }
            Text("\(d.count) files").font(.caption).foregroundStyle(.secondary)
            if d.suggested > 0 {
                Button("\(d.suggested) suggested", action: a.showSuggested).buttonStyle(.sheafLink).font(.caption)
                    .help("Files that resemble the ones you put in this collection")
            }
            Spacer()
            // The tools and a glimpse of what is inside share one spot.
            Group {
                if tools || d.picking { toolButtons } else if !d.expanded { glimpse }
            }
            .frame(height: 28)
        }
        .padding(.vertical, 8).padding(.horizontal, 6)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        // A collection whose files are all selected is highlighted, so Select All shows even when it is closed.
        .background(d.dropTargeted ? Theme.accent.opacity(0.25) : (d.allPicked ? Theme.accent.opacity(0.14) : .clear),
                    in: RoundedRectangle(cornerRadius: 5))
        .dropDestination(for: String.self) { items, _ in a.drop(items) } isTargeted: { a.targeted($0) }
        .draggable("group:\(d.id)") {
            Label(d.label.isEmpty ? "Collection" : d.label, systemImage: "square.stack.3d.up")
                .padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        }
    }

    /// The collection's name in its colour. Clicking it shows the collection's files in Library.
    private var pill: some View {
        HStack(spacing: 5) {
            Circle().fill(d.selected ? Color.white : d.tint).frame(width: 7, height: 7)
            Text(d.label.isEmpty ? "Naming" : d.label).lineLimit(1)
        }
        .font(.callout.weight(.semibold))
        .foregroundStyle(d.selected ? Color.white : (hovered ? d.tint : Color.primary))
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(Capsule().fill(d.selected ? d.tint : d.tint.opacity(hovered ? 0.2 : 0.09)))
        .overlay(Capsule().stroke(d.tint.opacity(d.selected ? 0 : (hovered ? 0.7 : 0.28)), lineWidth: 1))
        .contentShape(Capsule())
        .onTapGesture(perform: a.open)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .accessibilityAction { a.open() }
    }

    private var toolButtons: some View {
        HStack {
            // The list of other collections is built only when this is clicked.
            Button { a.setCombineOpen(true) } label: { SIcon("arrow.triangle.merge") }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .popover(isPresented: Binding(get: { d.combineOpen }, set: { a.setCombineOpen($0) }), arrowEdge: .bottom) {
                    a.combineList()
                }
                .help("Combine with another collection, or move files between them")
                .accessibilityLabel("Combine with another collection")
            Button(action: a.showInGraph) { SIcon("point.3.filled.connected.trianglepath.dotted") }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help("See how this collection's files connect, and to which other collections")
                .accessibilityLabel("Show in Graph")
            Button(action: a.gather) { SIcon("folder.badge.plus") }
                .buttonStyle(.plain).foregroundStyle(.secondary).disabled(d.label.isEmpty)
                .help("Gather these files into one folder. You review the moves before anything happens.")
                .accessibilityLabel("Gather into a folder")
            Button(d.allPicked ? "Deselect All" : "Select All", action: a.pickAll)
                .buttonStyle(.sheafLink).font(.caption)
        }
    }

    /// Photos as a few overlapping pictures, everything else as one badge per kind of file.
    private var glimpse: some View {
        HStack(spacing: 8) {
            if let lit = d.lit {
                Text("\(lit) \(d.litKind)")
                    .font(.caption.weight(.semibold)).monospacedDigit()
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background((lit > 0 ? Theme.accent : Color.secondary).opacity(0.16), in: Capsule())
            }
            if !d.photos.isEmpty {
                HStack(spacing: -9) {
                    ForEach(Array(d.photos.enumerated()), id: \.offset) { i, p in
                        FileIcon(path: p, size: 26)
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.page, lineWidth: 2))
                            .zIndex(Double(4 - i))
                    }
                }
            }
            ForEach(d.kinds, id: \.self) { e in
                TypeBadge(ext: e, size: 15).frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.card))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.primary.opacity(0.08)))
            }
        }
        .padding(.trailing, 6)
        .opacity(d.lit == 0 ? 0.35 : 1)
    }
}

/// Per-collection facts the rows need, worked out once per change to the files or collections
/// instead of once per row per redraw.
struct CollectionGlimpse {
    var photos: [String] = []
    var kinds: [String] = []
    /// The extension of every present file, for counting highlighted kinds.
    var exts: [String] = []
}

