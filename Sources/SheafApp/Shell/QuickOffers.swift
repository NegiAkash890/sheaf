import SwiftUI
import SheafCore

/// Something to choose under a search field instead of files: a collection or a person after "@", an action after ">",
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
    var path: String? = nil
    var icon = ""
    /// What Tab puts in the field, for an action that can also take a name.
    var more: String? = nil
    let act: Act
}

/// The things ">" can do with a name after it.
private enum Verb: CaseIterable {
    case people, collections, graph, canvas, library, radar, organise, open, folder

    var words: [String] {
        switch self {
        case .people: return ["people", "person", "who"]
        case .collections: return ["collections", "books"]
        case .graph: return ["graph"]
        case .canvas: return ["canvas", "compare"]
        case .library: return ["library"]
        case .radar: return ["radar", "due", "dates"]
        case .organise: return ["organise", "organize", "tidy"]
        case .open: return ["open", "file"]
        case .folder: return ["folder", "switch"]
        }
    }
    var title: String {
        switch self {
        case .people: return "People"
        case .collections: return "Collections"
        case .graph: return "Graph"
        case .canvas: return "Canvas"
        case .library: return "Library"
        case .radar: return "Radar"
        case .organise: return "Organise"
        case .open: return "Open a file"
        case .folder: return "Folder"
        }
    }
    /// What the name after it is.
    var takes: String {
        switch self {
        case .people: return "a name"
        case .collections, .graph, .canvas, .organise: return "a collection"
        case .library, .open: return "a file"
        case .radar: return "a date"
        case .folder: return "a folder"
        }
    }
    var section: Section? {
        switch self {
        case .people: return .people
        case .collections: return .groups
        case .graph: return .graph
        case .canvas: return .canvas
        case .library: return .library
        case .radar: return .radar
        case .organise: return .organise
        case .open, .folder: return nil
        }
    }
    var icon: String {
        switch self {
        case .open: return "doc"
        case .folder: return "folder"
        default: return section?.icon ?? "chevron.right"
        }
    }
}

extension AppState {
    /// What to offer for the words typed so far. Empty for an ordinary search.
    /// The field, the list and the keys all ask, so the answer is kept until the words or the lists change.
    func offers(for query: String) -> [QuickOffer] {
        if query.isEmpty { return [] }
        return offersKept.get("\(filesRevision)|\(clustersRevision)|\(quickNames.files.count)|\(quickDates.count)|\(roots.count)|" + query) { findOffers(for: query) }
    }
    private func findOffers(for query: String) -> [QuickOffer] {
        if query.trimmingCharacters(in: .whitespaces) == "?" { return Self.examples }
        if let c = QuickCommand.parse(query) { return offers(for: c) }
        guard let at = CollectionMention.typed(query) else { return [] }
        var books: [QuickOffer] = []
        for c in CollectionMention.suggestions(query, in: clusters) {
            let id: Int64 = c.id
            let fill: String = CollectionMention.completing(query, with: c.label)
            // Alone, it opens the collection; Tab puts the name in the field, to search inside it. After other words it can only be a place to search.
            let act: QuickOffer.Act = at.alone ? .run { state in state.showGroup(id) } : .fill(fill)
            books.append(QuickOffer(id: "c\(id)", title: c.label, note: String(c.memberIDs.count), cluster: c, more: fill, act: act))
        }
        let typed = at.name.trimmingCharacters(in: .whitespaces)
        // The whole name of a collection and a space: what comes next is what to look for in it.
        let whole = at.name.last?.isWhitespace == true && clusters.contains { $0.label.caseInsensitiveCompare(typed) == .orderedSame }
        guard at.alone, !typed.isEmpty, !whole else { return books }
        let names: [QuickOffer] = targets(.people, typed)
        return Array(books.prefix(names.isEmpty ? 8 : 5)) + Array(names.prefix(3))
    }

    /// "@goa" on its own opens the collection. True when it did.
    func openMention(_ query: String) -> Bool {
        guard CollectionMention.typed(query)?.alone == true, let m = CollectionMention.parse(query, in: clusters), m.rest.isEmpty else { return false }
        self.query = ""
        showGroup(m.id)
        return true
    }

    private func offers(for c: QuickCommand) -> [QuickOffer] {
        guard let argument = c.argument else {
            return Self.actions.filter { a in c.verb.isEmpty || a.words.contains { $0.hasPrefix(c.verb) } }.map(\.offer)
        }
        if !c.verb.isEmpty, ["dispatch", "pack"].contains(where: { $0.hasPrefix(c.verb) }), c.verb.count > 1 {
            let r = DispatchRequest.read(argument, collections: clusters.filter { !$0.label.isEmpty }.map { ($0.id, $0.label) })
            return [QuickOffer(id: "dispatch", title: r.name.isEmpty ? "Dispatch" : r.name, note: r.needs.isEmpty ? "or what it is for" : r.needs.prefix(3).map(\.title).joined(separator: ", "),
                               icon: "shippingbox", act: .run { $0.dispatch(argument) })]
        }
        let named = Self.actions.filter { $0.offer.title.lowercased().hasPrefix(c.whole) }.map(\.offer)
        guard !c.verb.isEmpty, let verb = Verb.allCases.first(where: { v in v.words.contains { $0.hasPrefix(c.verb) } }) else { return named }
        let found = Array(targets(verb, argument).prefix(8))
        if !found.isEmpty { return found }
        // Nothing by that name: say so, and still offer the screen itself.
        guard let s = verb.section else { return [QuickOffer(id: "none", title: "Nothing called “\(argument)”", icon: verb.icon, act: .fill("> \(verb.words[0]) "))] }
        return [QuickOffer(id: "none", title: "Open \(verb.title)", note: "nothing called “\(argument)”", icon: verb.icon, act: .open(s))]
    }

    private func targets(_ verb: Verb, _ typed: String) -> [QuickOffer] {
        func fits(_ name: String) -> Bool { QuickCommand.fits(typed, name) }
        // Written out step by step: as one chain the compiler gives up on these.
        func books(_ run: @escaping @MainActor (AppState, Int64) -> Void) -> [QuickOffer] {
            var found: [Cluster] = clusters.filter { !$0.label.isEmpty && fits($0.label) }
            found.sort { $0.memberIDs.count > $1.memberIDs.count }
            var out: [QuickOffer] = []
            for c in found {
                let id: Int64 = c.id
                out.append(QuickOffer(id: "c\(id)", title: c.label, note: String(c.memberIDs.count), cluster: c, act: .run { state in run(state, id) }))
            }
            return out
        }
        func pages(_ run: @escaping @MainActor (AppState, Int64) -> Void) -> [QuickOffer] {
            let words: [String] = typed.split(separator: " ").map(String.init)
            func newest(_ f: FileRecord) -> Double { max(f.ctime, f.mtime) }
            func has(_ f: FileRecord) -> Bool {
                if f.missing { return false }
                for w in words where !f.name.localizedCaseInsensitiveContains(w) { return false }
                return true
            }
            var found: [FileRecord] = files.filter(has)
            found.sort { newest($0) > newest($1) }
            var out: [QuickOffer] = []
            for f in found.prefix(8) {
                let id: Int64 = f.id, book: String = cluster(of: id)?.label ?? ""
                out.append(QuickOffer(id: "f\(id)", title: f.name, note: book, path: f.path, act: .run { state in run(state, id) }))
            }
            return out
        }
        func names(_ run: @escaping @MainActor (AppState, Int64, String) -> Void) -> [QuickOffer] {
            struct Found { let id: Int64; let name: String; let type: String; let count: Int }
            let icons: [String: String] = ["person": "person", "place": "mappin.and.ellipse", "organisation": "building.2"]
            var found: [Found] = []
            for (id, name) in quickNames.names where fits(name) {
                found.append(Found(id: id, name: name, type: quickNames.types[id] ?? "person", count: quickNames.files[id]?.count ?? 0))
            }
            found.sort { a, b in
                if a.count != b.count { return a.count > b.count }
                return a.name < b.name
            }
            var out: [QuickOffer] = []
            for n in found.prefix(8) {
                let note: String = n.count == 1 ? "1 file" : "\(n.count) files"
                let icon: String = icons[n.type] ?? "person"
                let id: Int64 = n.id, type: String = n.type
                out.append(QuickOffer(id: "n\(id)", title: n.name, note: note, icon: icon, act: .run { state in run(state, id, type) }))
            }
            return out
        }
        switch verb {
        case .people: return names { s, id, type in s.showName(id, type: type) }
        case .collections: return books { $0.showGroup($1) }
        case .graph:
            let shelves: [QuickOffer] = books { s, id in s.showInGraph(group: id) }
            if typed.isEmpty { return shelves }
            let people: [QuickOffer] = names { s, id, _ in s.graphPath = [.name(id)]; s.section = .graph }
            return shelves + people
        case .canvas: return books { s, id in s.openCanvas = id; s.section = .canvas }
        case .organise: return books { $0.gather($1) }
        case .library: return pages { s, id in s.libraryGroup = nil; s.selectedFileID = id; s.section = .library }
        case .open: return pages { $0.openFile($1) }
        case .radar:
            var out: [QuickOffer] = []
            for d in quickDates {
                let file: String = allFiles[d.fileID]?.name ?? ""
                let wanted: Bool = typed.isEmpty ? d.daysLeft() >= 0 : fits(d.title + " " + file)
                guard wanted else { continue }
                let id: Int64 = d.fileID
                out.append(QuickOffer(id: d.id, title: d.title, note: d.when, icon: "calendar", act: .run { state in state.openFile(id) }))
            }
            return out
        case .folder:
            var out: [QuickOffer] = []
            if roots.count > 1, fits("All Folders") {
                out.append(QuickOffer(id: "all", title: "All Folders", icon: "folder", act: .run { state in state.selectFolder(nil) }))
            }
            for r in roots where fits(r.name) {
                let id: Int64 = r.id
                out.append(QuickOffer(id: "r\(id)", title: r.name, icon: "folder", act: .run { state in state.selectFolder(state.roots.count == 1 ? nil : id) }))
            }
            return out
        }
    }

    /// Opens People on one person, place or organisation.
    func showName(_ id: Int64, type: String) {
        peopleKind = type; focusName = id; section = .people
    }

    /// Names and dates take a moment to work out, so they are fetched once ">" or "@" is typed.
    func prepareOffers() async {
        quickNames = await confidentNames()
        quickDates = await radar()
    }

    private static let actions: [(words: [String], offer: QuickOffer)] = {
        var out: [(words: [String], offer: QuickOffer)] = []
        for v in Verb.allCases {
            let fill = "> \(v.words[0]) "
            let go: QuickOffer.Act
            if let s = v.section { go = .open(s) } else { go = .fill(fill) }
            out.append((v.words, QuickOffer(id: "go-\(v.words[0])", title: v.title, note: "or \(v.takes)", icon: v.icon, more: fill, act: go)))
        }
        out.append((["dispatch", "pack"], QuickOffer(id: "dispatch", title: "Dispatch", note: "or what it is for", icon: "shippingbox", more: "> dispatch ", act: .run { $0.dispatch() })))
        out.append((["check", "refresh", "new"], QuickOffer(id: "check", title: "Check for new files", icon: "arrow.clockwise", act: .run { $0.understand() })))
        out.append((["add"], QuickOffer(id: "add", title: "Add a folder", icon: "folder.badge.plus", act: .run { $0.addFolder() })))
        out.append((["overview", "home"], QuickOffer(id: "home", title: "Overview", icon: Section.overview.icon, act: .open(.overview))))
        out.append((["history", "undo"], QuickOffer(id: "history", title: "History", icon: Section.history.icon, act: .open(.history))))
        out.append((["settings"], QuickOffer(id: "settings", title: "Settings", icon: Section.settings.icon, act: .open(.settings))))
        return out
    }()

    private static let examples: [QuickOffer] = [
        QuickOffer(id: "e1", title: "@", note: "a collection or a person", icon: "square.stack.3d.up", act: .fill("@")),
        QuickOffer(id: "e2", title: ">", note: "jump or do something", icon: "chevron.right", act: .fill(">")),
        QuickOffer(id: "e7", title: "> people", note: "then a name", icon: "person.2", act: .fill("> people ")),
        QuickOffer(id: "e8", title: "> open", note: "then a file", icon: "doc", act: .fill("> open ")),
        QuickOffer(id: "e3", title: "screenshots from today", note: "kind and date", icon: "calendar", act: .fill("screenshots from today")),
        QuickOffer(id: "e4", title: "from whatsapp", note: "where it came from", icon: "arrow.down.circle", act: .fill("from whatsapp")),
        QuickOffer(id: "e5", title: "larger than 100 MB", note: "size", icon: "tray.full", act: .fill("larger than 100 MB")),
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
                    if offer.cluster != nil { SmallBook(cloth: cloth, size: 24) } else if let p = offer.path { FileIcon(path: p, size: 26) } else { SheafIcons.sized(offer.icon, 18).foregroundStyle(Theme.link) }
                }
                .frame(width: 26)
                Text(offer.title).font(.lineStrong).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: Gap.small)
                if !offer.note.isEmpty { Text(offer.note).font(.note).foregroundStyle(Theme.soft).monospacedDigit().lineLimit(1) }
                if !key.isEmpty { Text(key).font(.system(size: 11)).foregroundStyle(Theme.soft) }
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
