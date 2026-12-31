import SwiftUI
import AppKit
import SheafCore

/// One line in the panel: a result of the search, or a recent file before anything is typed.
struct QuickRow: Identifiable {
    let id: Int64
    let file: FileRecord
    let detail: String
}

/// The panel behind the menu bar icon and the global shortcut. Search comes first, and everything
/// can be done from the keyboard: type, arrows to choose, Return to open, ⌘Return to show in Finder.
struct MenuBarPanel: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var typing: Typing
    @ObservedObject private var activity = Activity.shared
    @Environment(\.openWindow) private var openWindow
    @FocusState private var searching: Bool
    @State private var selected = 0
    @State private var recents: [QuickRow] = []
    /// The next date Radar knows of, if it is close enough to matter here.
    @State private var next: RadarItem?

    var proposed: Int { state.planOps.filter { $0.status == "proposed" }.count }

    /// Set when the panel is shown outside the menu bar (the quick panel).
    var onDismiss: (() -> Void)? = nil
    /// Opened from the menu bar icon: offers Quit.
    var fromMenuBar = false
    var isQuick: Bool { onDismiss != nil }

    var typed: String { state.query.trimmingCharacters(in: .whitespaces) }
    var rows: [QuickRow] {
        if typed.isEmpty { return Array(recents.prefix(wide ? 4 : 3)) }
        return state.visibleHits.prefix(5).map { QuickRow(id: $0.file.id, file: $0.file, detail: ($0.page.map { "p. \($0) · " } ?? "") + $0.passage.replacingOccurrences(of: "\n", with: " ")) }
    }

    func showWindow(_ section: Section? = nil) {
        if let onDismiss {
            if let section { state.section = section }
            state.openMainWindow?()
            onDismiss()
            return
        }
        if let section { state.section = section }
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }

    func refreshRecents() {
        let f = RelativeDateTimeFormatter(); f.unitsStyle = .short
        recents = state.files.filter { !$0.missing }.sorted { max($0.ctime, $0.mtime) > max($1.ctime, $1.mtime) }.prefix(5).map {
            QuickRow(id: $0.id, file: $0, detail: f.localizedString(for: Date(timeIntervalSince1970: max($0.ctime, $0.mtime)), relativeTo: Date()))
        }
    }

    func refreshNext() async {
        let items = await state.radar()
        next = items.first { (0...120).contains($0.daysLeft()) }
    }

    /// Collections after "@", actions after ">", examples after "?". They stand in for the files until one is picked.
    var picks: [QuickOffer] { Array(state.offers(for: state.query).prefix(wide ? 8 : 6)) }
    func pick(_ o: QuickOffer) {
        selected = 0
        switch o.act {
        case .fill(let words): state.query = words; searching = true
        case .open(let s): state.query = ""; showWindow(s)
        case .run(let act): state.query = ""; showWindow(); act(state)
        }
    }

    var words: [String] { (CollectionMention.parse(typed, in: state.clusters)?.rest ?? CollectionMention.withoutQuestionMark(typed)).components(separatedBy: CharacterSet.alphanumerics.inverted) }

    // MARK: Search

    var search: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Gap.item) {
                SheafIcons.sized("magnifyingglass", 20).foregroundStyle(.white)
                TextField("", text: $typing.query, prompt: Text(wide ? "Find anything, or type ? for tips" : "Find anything, or ?").foregroundStyle(Theme.onInk))
                    .textFieldStyle(.plain).font(.system(size: 21, weight: .medium)).foregroundStyle(.white).focused($searching)
                    .accessibilityLabel("Find a person, place, thing or idea")
                    .onSubmit {
                        if !picks.isEmpty { openSelected() } else if typed.isEmpty || state.hitsQuery == typed { openSelected() } else { state.runSearch() }
                    }
                if state.searching { ProgressView().controlSize(.small) }
                else if !typed.isEmpty {
                    Button { state.query = ""; searching = true } label: { SIcon("xmark").foregroundStyle(Theme.onInk) }
                        .buttonStyle(.plain).help("Clear")
                }
            }
            .padding(.horizontal, Gap.panel - 4).padding(.vertical, Gap.inside)
            if typed.isEmpty && !largest.isEmpty { if wide { standing } else { pile } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.deep, ignoresSafeAreaEdges: [])
        .environment(\.colorScheme, .dark)
    }

    var largest: [Cluster] { Array(state.clusters.filter { !$0.label.isEmpty }.sorted { $0.memberIDs.count > $1.memberIDs.count }.prefix(5)) }

    /// The wide panel has room for books to stand, so they look as they do in the app.
    var standing: some View {
        HStack(alignment: .top, spacing: Gap.item) {
            ForEach(state.clusters.filter { !$0.label.isEmpty }.sorted { $0.memberIDs.count > $1.memberIDs.count }.prefix(6)) { c in
                ShelfBook(cluster: c, cloth: state.cloth(c.id), width: Self.bookWidth) { showGroup(c.id) }
            }
        }
        .padding(.horizontal, Gap.panel - 4).padding(.top, 6)
        .frame(height: Book.height(Self.bookWidth) + 6, alignment: .bottom)
    }
    static let bookWidth: CGFloat = 88
    /// Height below the search box. The same with books and with results, so typing does not make the panel jump.
    static let wideHeight: CGFloat = 376

    /// The largest collections in a pile on the edge of the panel. While files are read it grows as they are found.
    var pile: some View {
        BookPile(clusters: largest, width: 360 - 2 * (Gap.panel - 4)) { showGroup($0) }
            .padding(.horizontal, Gap.panel - 4).padding(.top, 2)
    }

    func showGroup(_ id: Int64) {
        state.showGroup(id)
        showWindow()
    }

    // MARK: From the menu bar

    @ViewBuilder var tallBody: some View {
        Rectangle().fill(Theme.twine).frame(height: 4)
        if typed.isEmpty {
            if state.busy { reading } else {
                if proposed > 0 { plan }
                if let next { coming(next) }
                recentList
            }
        } else {
            found
            more.padding(.horizontal, Gap.panel - 4).padding(.bottom, Gap.item)
        }
        footer
    }

    var plan: some View {
        HStack(spacing: Gap.item) {
            Text("\(proposed) \(proposed == 1 ? "file is" : "files are") ready for folders").font(.lineStrong).foregroundStyle(Theme.markText)
            Spacer(minLength: Gap.small)
            Button("Review") { showWindow(.organise) }.buttonStyle(.sheafPrimary)
        }
        .padding(.horizontal, Gap.panel - 4).padding(.vertical, 10)
        .background(Theme.mark)
        .environment(\.colorScheme, .light)
    }

    func coming(_ item: RadarItem) -> some View {
        Button { showWindow(.radar) } label: {
            HStack(spacing: Gap.item) {
                CalendarLeaf(date: item.date, width: 38)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(.lineStrong).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(item.when).font(.note).foregroundStyle(Theme.soft)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Gap.panel - 4).padding(.vertical, 10).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Rule() }
    }

    var recentList: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in row(i, r) }
        }
        .padding(Gap.small)
    }

    /// What Sheaf is doing, as one big number.
    var reading: some View {
        let total = state.files.filter { !$0.missing }.count
        let saved = state.files.filter { $0.status == .indexed && !$0.missing }.count
        let read = min(total, max(saved, state.liveRead))
        return VStack(alignment: .leading, spacing: Gap.item) {
            HStack(alignment: .firstTextBaseline, spacing: Gap.small) {
                Text("\(read)").font(.system(size: 40, weight: .semibold)).tracking(-1).monospacedDigit().foregroundStyle(Theme.ink).contentTransition(.numericText())
                Text("of \(total) files read").font(.lineStrong).foregroundStyle(Theme.ink)
            }
            if let p = state.progress { ProgressView(value: p).progressViewStyle(.sheafBar) } else { ProgressView().progressViewStyle(.sheafBar) }
            HStack {
                Text(state.status).font(.note).foregroundStyle(Theme.soft).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: Gap.small)
                Button("Stop") { state.cancel() }.buttonStyle(.sheafSecondary)
            }
        }
        .padding(.horizontal, Gap.panel - 4).padding(.vertical, Gap.inside)
    }

    var footer: some View {
        HStack(spacing: 2) {
            Button("Open Sheaf") { showWindow() }.buttonStyle(.sheafLink).font(.lineStrong)
            Spacer()
            if state.aiChecked, state.needsOllama, !state.ollamaRunning {
                Text("Models are off").font(.note).foregroundStyle(Theme.rustText).help("The local model server is not running. Open Settings to start it.").padding(.trailing, Gap.small)
            }
            IconButton(icon: "arrow.clockwise", badge: state.pendingCount,
                       help: state.pendingCount > 0 ? "Read \(state.pendingCount) new files" : "Check for changes") { state.understand() }
                .disabled(state.busy || state.roots.isEmpty)
            IconButton(icon: "gearshape", help: "Settings") { showWindow(.settings) }
            if !wide { IconButton(icon: "power", help: "Quit Sheaf") { NSApp.terminate(nil) } }
        }
        .foregroundStyle(Theme.ink)
        .padding(.leading, Gap.panel - 4).padding(.trailing, Gap.item).padding(.vertical, Gap.small)
        .overlay(alignment: .top) { Rule() }
    }

    // MARK: From the shortcut: results on the left, the page on the right

    @ViewBuilder var wideBody: some View {
        if typed.isEmpty { wideRest } else { wideResults }
    }

    /// Before anything is typed: the books above, recent files on the left, what is waiting for you on the right.
    var wideRest: some View {
        let books: CGFloat = largest.isEmpty ? 0 : Book.height(Self.bookWidth) + 6 + 4
        return VStack(spacing: 0) {
            if !largest.isEmpty { Rectangle().fill(Theme.twine).frame(height: 4) }
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Recent").font(.noteStrong).foregroundStyle(Theme.soft).padding(.horizontal, Gap.small + 2).padding(.bottom, Gap.hair)
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in row(i, r) }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Gap.small).padding(.top, Gap.item)
                .frame(width: 350)
                Rectangle().fill(Theme.hairline).frame(width: 1)
                VStack(alignment: .leading, spacing: 0) {
                    if state.busy { reading } else {
                        if proposed > 0 { plan }
                        if let next { coming(next) }
                    }
                    Spacer(minLength: 0)
                    footer
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(height: Self.wideHeight - books)
        }
    }

    var wideResults: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                found
                Spacer(minLength: 0)
                more.padding(.horizontal, Gap.inside).padding(.bottom, Gap.item)
            }
            .frame(width: 320)
            pagePreview.frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.board)
        }
        .frame(height: Self.wideHeight)
    }

    @ViewBuilder var pagePreview: some View {
        let list = rows, offered = picks
        if !offered.isEmpty {
            let o = offered[min(selected, offered.count - 1)]
            VStack(spacing: Gap.inside) {
                if let c = o.cluster {
                    Book(label: c.label, count: c.memberIDs.count, cloth: state.cloth(c.id), logo: state.coverStamp(c.label), width: 168)
                    Text(state.query.hasPrefix(">") ? "Press ↵ to go there" : CollectionMention.typed(state.query)?.alone == true ? "Press ↵ to open it, ⇥ to search inside it" : "Press ↵ to search inside it").font(.note).foregroundStyle(Theme.ink)
                } else {
                    if let p = o.path { FileIcon(path: p, size: 120) } else { SheafIcons.sized(o.icon, 56).foregroundStyle(Theme.link) }
                    Text(o.title).font(.blockTitle).foregroundStyle(Theme.ink).multilineTextAlignment(.center).lineLimit(3)
                    if let more = o.more, state.query.hasPrefix(">") { Text("Press ⇥ to add a name: \(more)").font(.note).foregroundStyle(Theme.ink) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if list.isEmpty {
            Color.clear
        } else {
            let r = list[min(selected, list.count - 1)]
            let passage = typed.isEmpty ? nil : state.visibleHits.first { $0.file.id == r.id }?.passage
            VStack(alignment: .leading, spacing: Gap.item) {
                Group {
                    if let passage, !TextExtractor.isImage(path: r.file.path, uti: r.file.uti) {
                        Text(marked(passage.trimmingCharacters(in: .whitespacesAndNewlines), words: words))
                            .font(.system(size: 13)).lineSpacing(4).foregroundStyle(Theme.markText)
                            .padding(Gap.inside).padding(.trailing, Gap.small)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    } else {
                        FileThumbnail(path: r.file.path, size: CGSize(width: 340, height: 284), whole: true).id(r.file.path)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(SheetShape(fold: 20).fill(.white).shadow(color: .black.opacity(0.18), radius: 3, y: 2))
                .clipShape(SheetShape(fold: 20))
                HStack(spacing: Gap.small) {
                    if let c = state.cluster(of: r.id) { BookName(label: c.label, cloth: state.cloth(c.id)) { showGroup(c.id) } }
                    Spacer(minLength: 0)
                    Button("Finder") { open(r, reveal: true) }.buttonStyle(.sheafSecondary).help("Show in Finder (⌘↵)")
                    Button("Open") { open(r) }.buttonStyle(.sheafPrimary).help("Open (↵)")
                }
            }
            .padding(Gap.inside)
        }
    }

    // MARK: Pieces both share

    /// The files found, or the collections to pick from after "@".
    @ViewBuilder var found: some View {
        let offered = picks
        if offered.isEmpty {
            notes
            VStack(spacing: 0) { ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in row(i, r) } }.padding(Gap.small)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(offered.enumerated()), id: \.element.id) { i, o in
                    OfferRow(offer: o, cloth: o.cluster.map { state.cloth($0.id) } ?? 0, on: i == min(selected, offered.count - 1), key: "⌘\(i + 1)") { pick(o) }
                }
            }
            .padding(Gap.small)
        }
    }

    @ViewBuilder var notes: some View {
        if !typed.isEmpty && !state.searchReady {
            Text(state.settingUp ? "Matching exact words for now. Search by meaning starts when the AI finishes downloading (\(Int(((state.setupFraction ?? 0) * 100).rounded()))%)."
                 : "Matching exact words only. Open Sheaf and choose Set Up to search by meaning.")
                .font(.note).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Gap.inside).padding(.top, Gap.item)
        }
        if rows.isEmpty, !typed.isEmpty, state.searched, !state.searching, state.hitsQuery == typed {
            Text("Nothing close enough.").font(.line).foregroundStyle(Theme.soft).padding(Gap.inside)
        }
    }

    @ViewBuilder var more: some View {
        if moreCount > 0 && picks.isEmpty {
            Button(action: openAllInSheaf) { Text("All \(state.hits.count) results").font(.lineStrong) + Text("  ⌘O").font(.note) }
                .buttonStyle(.sheafLink).help("Open the Search view with every match for these words")
        }
    }

    func row(_ i: Int, _ r: QuickRow) -> some View {
        let on = i == min(selected, rows.count - 1) && (wide || !typed.isEmpty)
        return Button { if wide && !typed.isEmpty && !on { selected = i } else { open(r) } } label: {
            HStack(spacing: Gap.item) {
                FileIcon(path: r.file.path, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(r.file.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                    Text(r.detail).font(.note).foregroundStyle(Theme.soft).lineLimit(1)
                }
                Spacer(minLength: 0)
                if wide || !typed.isEmpty { Text("⌘\(i + 1)").font(.system(size: 11)).foregroundStyle(Theme.soft) }
            }
            .padding(.vertical, 7).padding(.horizontal, Gap.small + 2)
            .background(on ? Theme.sage : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Quick Look") { selected = i; QuickPreview.shared.show(urls: urls, index: i) }
            Button("Show in Finder") { open(r, reveal: true) }
        }
    }

    var urls: [URL] { rows.map { URL(fileURLWithPath: $0.file.path) } }
    var current: Int { min(selected, max(0, rows.count - 1)) }
    /// Everything that matched, not just the top five: the full Search view with the same words.
    var moreCount: Int { typed.isEmpty || state.hitsQuery != typed ? 0 : max(0, state.hits.count - rows.count) }
    func openAllInSheaf() {
        QuickPreview.shared.hide()
        showWindow(.search)
    }
    func preview() { QuickPreview.shared.toggle(urls: urls, index: current) }

    func open(_ r: QuickRow, reveal: Bool = false) {
        QuickPreview.shared.hide()
        if !typed.isEmpty { UsageTracker.shared.found(query: typed); state.learnPick(r.id, query: typed); state.found(fromPanel: true) }
        let url = URL(fileURLWithPath: r.file.path)
        if reveal { NSWorkspace.shared.activateFileViewerSelecting([url]) } else { NSWorkspace.shared.open(url) }
        onDismiss?()
    }
    func openSelected(reveal: Bool = false) {
        let offered = picks
        if !offered.isEmpty { pick(offered[min(selected, offered.count - 1)]); return }
        let r = rows
        guard !r.isEmpty else { return }
        open(r[min(selected, r.count - 1)], reveal: reveal)
    }
    func move(_ d: Int) {
        let n = picks.isEmpty ? rows.count : picks.count
        guard n > 0 else { return }
        selected = (min(selected, n - 1) + d + n) % n
    }

    /// The shortcut opens the wide panel with a page beside the results; the menu bar icon opens the tall one.
    var wide: Bool { isQuick && !fromMenuBar }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            search
            if wide { wideBody } else { tallBody }
        }
        .frame(width: wide ? 700 : 360)
        .fixedSize(horizontal: false, vertical: true)
        // The window is always exactly as tall as what is in it, so no strip of paper shows above or below.
        .background(GeometryReader { g in WindowFit(height: g.size.height) })
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.page)
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(.tab) {
            let offered = picks
            guard !offered.isEmpty else { return .ignored }
            let o = offered[min(selected, offered.count - 1)]
            if let more = o.more { state.query = more; selected = 0 } else { pick(o) }
            return .handled
        }
        .onKeyPress(phases: .down) { press in
            guard press.modifiers == .command else { return .ignored }
            let offered = picks
            if !offered.isEmpty, let d = Int(press.characters), d >= 1, d <= offered.count { pick(offered[d - 1]); return .handled }
            if press.key == .return { openSelected(reveal: true); return .handled }
            if press.characters == "y", !rows.isEmpty { preview(); return .handled }
            if press.characters == "o", !typed.isEmpty { openAllInSheaf(); return .handled }
            if let d = Int(press.characters), d >= 1, d <= min(5, rows.count) { open(rows[d - 1]); return .handled }
            return .ignored
        }
        .onChange(of: selected) { _, _ in QuickPreview.shared.update(urls: urls, index: current) }
        .onChange(of: state.hitsQuery) { _, _ in QuickPreview.shared.update(urls: urls, index: current) }
        .onChange(of: typed) { _, _ in selected = 0 }
        .onChange(of: state.hitsQuery) { _, _ in selected = 0 }
        .onChange(of: state.quickPanelTick) { _, _ in state.warmSearch(); searching = true; selected = 0; refreshRecents() }
        .task(id: "\(state.quickPanelTick)-\(state.files.count)") { await refreshNext() }
        .task(id: [">", "@"].contains(state.query.prefix(1))) { if [">", "@"].contains(state.query.prefix(1)) { await state.prepareOffers() } }
        // Searches as you type, a moment after you pause, so Return is rarely needed.
        .task(id: state.query) {
            guard !typed.isEmpty, picks.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(state.readsByItself ? 50 : 140))
            if !Task.isCancelled { state.runSearch() }
        }
        .onAppear {
            QuickPreview.shared.onMove = { move($0) }
            refreshRecents(); searching = true
            if onDismiss == nil { state.openMainWindow = { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) } }
        }
    }
}

/// A small square button for the panel's footer, with an optional count badge.
struct IconButton: View {
    let icon: String
    var badge = 0
    let help: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            SheafIcons.sized(icon, 17).frame(width: 32, height: 30)
                .background(hover ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 5))
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Text(badge > 99 ? "99+" : "\(badge)").font(.system(size: 8.5, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 3.5).padding(.vertical, 1).background(Theme.accent, in: Capsule()).offset(x: 2, y: -2)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help)
        .onHover { hover = $0 }
    }
}
