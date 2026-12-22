import SwiftUI
import SheafCore

/// Something to choose under a search field instead of files: a collection after "@", an action after ">",
/// or an example of what can be typed after "?".
struct QuickOffer: Identifiable {
    enum Act {
        case fill(String)                          // puts this in the search field
        case open(Section)
        case run(@MainActor (AppState) -> Void)
    }
    let id: String
    let title: String
    var note = ""
    var cluster: Cluster? = nil
    var icon = ""
    let act: Act
}

extension AppState {
    /// What to offer for the words typed so far. Empty for an ordinary search.
    func offers(for query: String) -> [QuickOffer] {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q == "?" { return Self.examples }
        if q.hasPrefix(">") {
            let typed = q.dropFirst().trimmingCharacters(in: .whitespaces).lowercased()
            return Self.actions.filter { a in typed.isEmpty || a.title.lowercased().split(separator: " ").contains { $0.hasPrefix(typed) } || a.title.lowercased().hasPrefix(typed) }
        }
        return CollectionMention.suggestions(query, in: clusters).map {
            QuickOffer(id: "c\($0.id)", title: $0.label, note: "\($0.memberIDs.count)", cluster: $0, act: .fill(CollectionMention.completing(query, with: $0.label)))
        }
    }

    private static let actions: [QuickOffer] =
        [QuickOffer(id: "check", title: "Check for new files", icon: "arrow.clockwise", act: .run { $0.understand() }),
         QuickOffer(id: "folder", title: "Add a folder", icon: "folder", act: .run { $0.addFolder() })]
        + Section.allCases.filter { $0 != .search && $0 != .ask }.map { QuickOffer(id: "go-\($0.rawValue)", title: "Open \($0.rawValue)", icon: $0.icon, act: .open($0)) }

    private static let examples: [QuickOffer] = [
        QuickOffer(id: "e1", title: "@", note: "search one collection", icon: "square.stack.3d.up", act: .fill("@")),
        QuickOffer(id: "e2", title: ">", note: "do something in Sheaf", icon: "chevron.right", act: .fill(">")),
        QuickOffer(id: "e3", title: "pdfs from last week", note: "kind and date", icon: "calendar", act: .fill("pdfs from last week")),
        QuickOffer(id: "e4", title: "from whatsapp", note: "where it came from", icon: "arrow.down.circle", act: .fill("from whatsapp")),
        QuickOffer(id: "e5", title: "larger than 100 MB", note: "size", icon: "doc", act: .fill("larger than 100 MB")),
        QuickOffer(id: "e6", title: "\"exact words\"", note: "word for word", icon: "text.quote", act: .fill("\"\"")),
    ]
}

/// One offer: its book or icon, its name, and a few words or a count.
struct OfferRow: View {
    let offer: QuickOffer
    let cloth: Int
    let on: Bool
    var key = ""
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: Gap.item) {
                Group {
                    if offer.cluster != nil { SmallBook(cloth: cloth, size: 24) } else { SheafIcons.sized(offer.icon, 18).foregroundStyle(Theme.accent) }
                }
                .frame(width: 26)
                Text(offer.title).font(.lineStrong).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: Gap.small)
                if !offer.note.isEmpty { Text(offer.note).font(.note).foregroundStyle(.secondary).monospacedDigit().lineLimit(1) }
                if !key.isEmpty { Text(key).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, Gap.small + 2).frame(height: 40)
            .background(on ? Theme.sage : (hover ? Theme.sage.opacity(0.5) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled().onHover { hover = $0 }
        .accessibilityLabel(offer.note.isEmpty ? offer.title : "\(offer.title), \(offer.note)\(offer.cluster == nil ? "" : " files")")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}
