import SwiftUI
import SheafCore

/// The only distances between things, in points. Everything sits on a 4-point grid.
enum Gap {
    /// A title and the line under it.
    static let hair: CGFloat = 4
    /// Two buttons, or two chips.
    static let small: CGFloat = 8
    /// An icon and its label.
    static let item: CGFloat = 12
    /// A heading and what it heads; the inside of a card.
    static let inside: CGFloat = 16
    /// The inside of a large panel. Also the space under the toolbar, which already gives a page its top margin.
    static let panel: CGFloat = 24
    /// Two sections.
    static let section: CGFloat = 32
    /// The page margin.
    static let page: CGFloat = 48
}

/// Five text sizes and two weights, used on every redesigned screen.
extension Font {
    static let pageTitle = Font.system(size: 28, weight: .semibold)
    static let blockTitle = Font.system(size: 20, weight: .semibold)
    static let line = Font.system(size: 15)
    static let lineStrong = Font.system(size: 15, weight: .semibold)
    static let note = Font.system(size: 13)
    /// Inside file icons only.
    static let fileKind = Font.system(size: 11, weight: .semibold)
}

extension Theme {
    /// The thin edge of a white panel.
    static let edge = adaptive((0.890, 0.902, 0.863), (0.227, 0.259, 0.243))
    /// A date that has passed.
    static let late = adaptive((0.639, 0.231, 0.122), (0.941, 0.627, 0.541))
    /// The one dark panel on a screen: deep green in both looks, with white text.
    static let deep = Color(red: 0.055, green: 0.231, blue: 0.188)
    /// Behind a question that needs an answer.
    static let ask = adaptive((0.984, 0.949, 0.871), (0.227, 0.196, 0.110))
    static let askEdge = adaptive((0.933, 0.855, 0.667), (0.361, 0.294, 0.078))
    /// Behind the words a search matched.
    static let mark = adaptive((0.984, 0.925, 0.753), (0.361, 0.294, 0.078))
}

extension View {
    /// The margins of a page: the same left edge on every screen.
    func pageMargins(bottom: CGFloat = Gap.panel) -> some View {
        padding(.horizontal, Gap.page).padding(.top, Gap.panel).padding(.bottom, bottom)
    }

    /// A white panel with a thin edge.
    func whitePanel() -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return background(shape.fill(Theme.card)).clipShape(shape).overlay(shape.stroke(Theme.edge))
    }
}

/// A screen's name and one line about it, with its buttons on the right.
struct PageHeader<Actions: View>: View {
    let title: String
    let detail: String
    let actions: Actions

    init(_ title: String, detail: String = "", @ViewBuilder actions: () -> Actions) {
        self.title = title; self.detail = detail; self.actions = actions()
    }

    var body: some View {
        HStack(alignment: .center, spacing: Gap.inside) {
            VStack(alignment: .leading, spacing: Gap.hair) {
                Text(title).font(.pageTitle).foregroundStyle(Theme.ink).lineLimit(2).textSelection(.enabled)
                    .accessibilityAddTraits(.isHeader)
                if !detail.isEmpty {
                    Text(detail).font(.line).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Gap.inside)
            actions
        }
    }
}

extension PageHeader where Actions == EmptyView {
    init(_ title: String, detail: String = "") { self.init(title, detail: detail) { EmptyView() } }
}

/// A section's name, with an optional link on the right.
struct BlockHeader: View {
    let title: String
    var count: Int? = nil
    var link: String? = nil
    var go: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Gap.small) {
            Text(title).font(.blockTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            if let count { Text("\(count)").font(.note).monospacedDigit().foregroundStyle(.secondary) }
            Spacer(minLength: Gap.small)
            if let link, let go { Button(link, action: go).buttonStyle(.sheafLink).font(.lineStrong) }
        }
    }
}

/// A name or a collection as a rounded chip that leads somewhere.
struct NameChip: View {
    let text: String
    var count: Int? = nil
    var dot: Color? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Gap.small) {
                if let dot { Circle().fill(dot).frame(width: 8, height: 8) }
                Text(text).font(.line).lineLimit(1)
                if let count { Text("\(count)").font(.note).monospacedDigit().foregroundStyle(.secondary) }
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, Gap.inside).frame(height: 36)
            .background(Capsule().fill(hovering ? Theme.sage : Theme.sidebar))
            .overlay(Capsule().stroke(Theme.sage))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// A kind of file as a small tinted page with its extension on it. Photos show themselves.
struct KindTile: View {
    let ext: String
    let tint: Color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        Text(ext.isEmpty ? "FILE" : String(ext.uppercased().prefix(4)))
            .font(.fileKind).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
            .padding(Gap.hair)
            .frame(width: 36, height: 40, alignment: .bottomLeading)
            .background(shape.fill(tint.opacity(0.16)))
            .overlay(shape.stroke(tint.opacity(0.45)))
            .accessibilityHidden(true)
    }
}

/// The button on the dark green panel.
struct SheafLightStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.lineStrong).foregroundStyle(Theme.deep)
            .padding(.horizontal, Gap.panel).frame(height: 40)
            .background(Capsule().fill(Color.white.opacity(configuration.isPressed ? 0.8 : 1)))
            .contentShape(Capsule())
    }
}
extension ButtonStyle where Self == SheafLightStyle { static var sheafLight: SheafLightStyle { SheafLightStyle() } }

/// One thing to know and one thing to do about it, on deep green.
struct DeepPanel<Buttons: View>: View {
    let title: String
    let detail: String
    let buttons: Buttons

    init(_ title: String, detail: String, @ViewBuilder buttons: () -> Buttons) {
        self.title = title; self.detail = detail; self.buttons = buttons()
    }

    var body: some View {
        HStack(spacing: Gap.inside) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.blockTitle).foregroundStyle(.white)
                Text(detail).font(.line).foregroundStyle(Color(red: 0.78, green: 0.855, blue: 0.812))
            }
            Spacer(minLength: Gap.inside)
            buttons
        }
        .padding(Gap.panel)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.deep))
    }
}

/// Files in a white panel. Click selects, double-click opens, Space previews, and the arrow keys move.
struct FilePanel: View {
    @EnvironmentObject var state: AppState
    let files: [FileRecord]
    /// A short word at the end of a row, such as "Loose fit".
    var tags: [Int64: String] = [:]
    /// The collection the files are in, so they can be moved out of it from the menu.
    var group: Int64? = nil

    var body: some View {
        List(files, selection: $state.selectedFileID) { f in
            HStack(spacing: Gap.item) {
                FileIcon(path: f.path, size: 28)
                Text(f.name).font(.lineStrong).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(about(f)).font(.line).foregroundStyle(.secondary).lineLimit(1)
                    .frame(maxWidth: 260, alignment: .leading)
                if let t = tags[f.id] { Text(t).font(.note).foregroundStyle(.secondary).fixedSize() }
            }
            .frame(height: 40)
            .contentShape(Rectangle())
            .previewOnHover(f.id)
            .listRowInsets(EdgeInsets(top: Gap.small, leading: Gap.inside, bottom: Gap.small, trailing: Gap.inside))
            .tag(f.id)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: Int64.self) { ids in
            FileMenu(ids: Array(ids))
            if let group, !ids.isEmpty {
                Divider()
                Menu("Move to collection") {
                    ForEach(state.clusters.filter { $0.id != group && !$0.label.isEmpty }) { c in
                        Button(c.label) { state.move(Array(ids), toGroup: c.id) }
                    }
                }
                Button("Take out of this collection") { state.move(Array(ids), toGroup: nil) }
            }
        } primaryAction: { ids in
            for id in ids { state.openFile(id) }
        }
        .onDeleteCommand { if let id = state.selectedFileID { state.askToTrash([id]) } }
        .frame(maxHeight: CGFloat(files.count) * 60 + Gap.small)     // no taller than its rows
        .whitePanel()
    }

    func about(_ f: FileRecord) -> String {
        [f.docType, f.source.map { "from \($0)" }].compactMap { $0 }.joined(separator: " · ")
    }
}
