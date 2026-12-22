import SwiftUI
import Charts
import UniformTypeIdentifiers
import SheafCore

/// What the user wants to know at a glance: what is in the folder, what needs a look, and
/// what to do next. Every number leads somewhere when clicked.
struct OverviewView: View {
    @EnvironmentObject var state: AppState
    @State private var insights: GraphInsights?
    @State private var bubbles: [Int64: BubbleLayout.Bubble] = [:]
    @AppStorage("hideNextSteps") private var hideSteps = false
    @AppStorage("visitedGroups") private var visitedGroups = false

    var files: [FileRecord] { state.files.filter { !$0.missing } }
    var read: [FileRecord] { files.filter { $0.status == .indexed } }
    var pending: Int { files.filter { $0.status == .pending }.count }
    var failed: Int { files.filter { $0.status == .failed }.count }
    var proposed: Int { state.planOps.filter { $0.status == "proposed" }.count }
    var grouped: Int { Set(state.clusters.flatMap(\.memberIDs)).intersection(read.map(\.id)).count }

    @State private var metrics = LibraryMetrics()

    var body: some View {
        Group {
            if state.roots.isEmpty {
                ContentUnavailableView {
                    Label("No folders yet", systemImage: "folder.badge.plus")
                } description: {
                    Text("Add a folder to begin.")
                } actions: {
                    Button("Add Folder") { state.addFolder() }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Hero(m: metrics)
                        VStack(alignment: .leading, spacing: Gap.section) {
                            WishlistCard()
                            if !hideSteps && !allStepsDone { nextSteps }
                            ValueTiles(m: metrics)
                                .task(id: state.files.count &+ state.clusters.count &* 7919 &+ state.graphRevision) { metrics = state.store.metrics() }
                            if !state.clusters.isEmpty { shelf }
                            NounsCard(m: metrics)
                            HStack(alignment: .top, spacing: Gap.panel) {
                                map.frame(maxWidth: .infinity, maxHeight: .infinity)
                                attention.frame(width: 320).frame(maxHeight: .infinity)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            HStack(alignment: .top, spacing: Gap.section) { kinds; recent }
                            if timelineIsUseful { timeline }
                            Label("Everything here was worked out on this Mac. No file content has left it.", systemImage: "lock.shield")
                                .font(.note).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, Gap.page).padding(.vertical, Gap.page)
                        .frame(maxWidth: 1240, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .onAppear { if let b = state.graphBundleIfCached() { insights = b.insights; bubbles = b.bubbles } }
        .navigationTitle("Overview")
        .task(id: "\(state.files.count)-\(state.relationships.count)-\(state.clusters.count)-\(state.selectedRoot ?? 0)-\(state.graphRevision)") {
            let b = await state.graphBundle()
            guard !Task.isCancelled else { return }
            insights = b.insights; bubbles = b.bubbles
        }
    }

    // MARK: Getting started

    struct Step { let title: String; let detail: String; let icon: String; let done: Bool; let action: String; let run: () -> Void }

    var steps: [Step] {
        [
            Step(title: "Add a folder", detail: "Sheaf only reads it. Nothing moves until you say so.", icon: "folder.badge.plus",
                 done: !state.roots.isEmpty, action: "Add Folder") { state.addFolder() },
            Step(title: "Let Sheaf read it", detail: "Files are read and compared on this Mac.", icon: "doc.text.magnifyingglass",
                 done: !read.isEmpty && pending == 0,
                 action: state.busy ? "Reading" : pending > 0 ? "Read \(pending) Files" : "Check for Changes") { if !state.busy { state.understand() } },
            Step(title: "Look over the collections", detail: "Rename, merge or move files between them.", icon: "square.stack.3d.up",
                 done: visitedGroups && !state.clusters.isEmpty, action: "Open Collections") { visitedGroups = true; state.section = .groups },
            Step(title: "Turn collections into folders", detail: "You approve every move, and can undo it.", icon: "wand.and.stars",
                 done: !state.transactions.filter { $0.moveCount > 0 }.isEmpty, action: "Organise") { state.section = .organise },
        ]
    }
    var allStepsDone: Bool { steps.allSatisfy(\.done) }

    var nextSteps: some View {
        let next = steps.firstIndex { !$0.done }
        return VStack(alignment: .leading, spacing: Gap.item) {
            HStack(alignment: .firstTextBaseline) {
                Text("Getting started").font(.blockTitle).foregroundStyle(Theme.ink)
                Text("\(steps.filter(\.done).count) of \(steps.count)").font(.line).foregroundStyle(.secondary)
                Spacer()
                Button { hideSteps = true } label: { SIcon("xmark") }.buttonStyle(.plain).foregroundStyle(.secondary).focusEffectDisabled()
                    .help("Hide this guide")
            }
            HStack(alignment: .top, spacing: Gap.panel) {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, st in
                    VStack(alignment: .leading, spacing: 6) {
                        Rectangle().fill(st.done || i == next ? Theme.accent : Theme.hairline).frame(height: 2)
                        HStack(spacing: 6) {
                            Text("\(i + 1). \(st.title)").font(.lineStrong).foregroundStyle(st.done ? Color.secondary : Theme.ink)
                            if st.done { SIcon("checkmark").font(.caption.weight(.bold)).foregroundStyle(Theme.accent) }
                        }
                        Text(st.detail).font(.note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if i == next {
                            Button(st.action, action: st.run).buttonStyle(.sheafPrimary).controlSize(.small).padding(.top, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
    }

    // MARK: Headline numbers

    var attentionCount: Int { pending + failed + (insights?.misplaced.count ?? 0) + (insights?.unconnected.count ?? 0) + (proposed > 0 ? 1 : 0) }

    // MARK: Needs attention

    /// A yellow slip: everything on it is a question for you.
    var attention: some View {
        VStack(alignment: .leading, spacing: Gap.small) {
            Text("Needs attention").font(.blockTitle).padding(.bottom, Gap.hair)
            if attentionCount == 0 {
                Text("Nothing waiting.").font(.line)
            }
            if pending > 0 {
                ActionRow(icon: "clock", text: pending == 1 ? "1 file not read yet" : "\(pending) files not read yet", action: "Read Now") { state.understand() }
            }
            if failed > 0 {
                ActionRow(icon: "xmark.octagon", text: failed == 1 ? "1 file could not be read" : "\(failed) files could not be read", action: "Show") { state.section = .library }
            }
            if let n = insights?.misplaced.count, n > 0 {
                ActionRow(icon: "arrow.left.arrow.right", text: n == 1 ? "1 file may be in the wrong collection" : "\(n) files may be in the wrong collection", action: "Review") { state.graphPath = []; state.section = .graph }
            }
            if let n = insights?.unconnected.count, n > 0 {
                ActionRow(icon: "circle.dashed", text: n == 1 ? "1 file relates to nothing else" : "\(n) files relate to nothing else", action: "Review") { state.graphPath = []; state.section = .graph }
            }
            if proposed > 0 {
                ActionRow(icon: "folder.badge.gearshape", text: "A plan with \(proposed) moves is waiting for you", action: "Review Plan") { state.section = .organise }
            } else if !state.clusters.isEmpty {
                ActionRow(icon: "folder.badge.plus", text: "Turn the collections into folders. You approve every move and can undo it.", action: "Organise") { state.section = .organise }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.markText)
        .padding(Gap.panel)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.mark)
        .environment(\.colorScheme, .light)
    }

    /// The largest collections, standing in a row.
    var shelf: some View {
        let ranked = state.clusters.sorted { ($0.memberIDs.count, $1.label) > ($1.memberIDs.count, $0.label) }
        return VStack(alignment: .leading, spacing: Gap.inside) {
            BlockTitle(title: "Largest collections", link: ranked.count > 12 ? "Open all \(ranked.count)" : "Open Collections") { state.section = .groups }
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: Gap.item) {
                    ForEach(ranked.prefix(12)) { c in
                        ShelfBook(cluster: c, cloth: state.cloth(c.id), photo: Book.photo(of: c, in: state)) { state.showGroup(c.id) }
                    }
                }
                .padding(.top, 8).padding(.bottom, 4)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
    }

    // MARK: Kinds of files

    enum Kind: String, CaseIterable { case documents = "Documents", images = "Images", data = "Spreadsheets and data",
                                      media = "Audio and video", archives = "Archives and installers", other = "Other" }

    static func kind(_ f: FileRecord) -> Kind {
        let t = f.uti.flatMap { UTType($0) } ?? UTType(filenameExtension: f.ext) ?? .data
        if t.conforms(to: .image) { return .images }
        if t.conforms(to: .audiovisualContent) || t.conforms(to: .audio) { return .media }
        if t.conforms(to: .archive) || t.conforms(to: .diskImage) || t.identifier.contains("installer") || ["pkg", "dmg", "zip", "rar", "7z"].contains(f.ext.lowercased()) { return .archives }
        if t.conforms(to: .commaSeparatedText) || t.conforms(to: .spreadsheet) || t.conforms(to: .json) || ["xlsx", "xls", "numbers", "csv", "tsv"].contains(f.ext.lowercased()) { return .data }
        if t.conforms(to: .pdf) || t.conforms(to: .text) || t.conforms(to: .presentation) || t.conforms(to: .rtf)
            || ["doc", "docx", "pages", "key", "pptx", "odt", "md"].contains(f.ext.lowercased()) { return .documents }
        return .other
    }

    /// The cloth each kind of file is shown in.
    static let kindCloth: [Kind: Int] = [.documents: 0, .images: 4, .data: 2, .media: 5, .archives: 1, .other: 8]

    /// What the folder holds, as a stack of cloths with the numbers beside them.
    var kinds: some View {
        VStack(alignment: .leading, spacing: Gap.inside) {
            BlockTitle(title: "What’s in this folder", note: "\(files.count) files")
            KindBreakdown(files: files)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// A small picture of the Graph: the largest collections as books, tied where they have things in common.
    var map: some View {
        VStack(alignment: .leading, spacing: Gap.item) {
            BlockTitle(title: "Map of your files", link: "Open Graph") { state.graphPath = []; state.section = .graph }
            if bubbles.isEmpty {
                Text("Appears once files are read.").font(.line).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 300, alignment: .topLeading)
            } else {
                Canvas { ctx, size in
                    let sizes = mapSizes
                    let ids = sizes.keys.sorted { (sizes[$0] ?? 0, $1) > (sizes[$1] ?? 0, $0) }
                    let plan = BookMap.overview(ids: ids, sizes: sizes, links: insights?.groupLinks ?? [], loose: GraphView.looseID, in: size, maxWidth: 84)
                    let at = Dictionary(plan.books.map { ($0.id, $0.at) }, uniquingKeysWith: { a, _ in a })
                    let top = max(plan.ties.map(\.strength).max() ?? 1, 1e-9)
                    for t in plan.ties { if let a = at[t.a], let b = at[t.b] { ctx.twine(stringPath(a, b), strength: t.strength / top * 0.6) } }
                    let labels = Dictionary(state.clusters.map { ($0.id, $0.label) }, uniquingKeysWith: { a, _ in a })
                    for b in plan.books {
                        if b.id == GraphView.looseID { ctx.looseSheets(at: b.at, width: b.width, count: sizes[b.id] ?? 0) }
                        else { ctx.book(at: b.at, width: b.width, cloth: state.cloth(b.id), label: labels[b.id] ?? "", count: sizes[b.id] ?? 0) }
                    }
                    ctx.shelf(plan, width: size.width, cloth: { state.cloth($0) }, lit: nil)
                }
                .frame(minHeight: 320, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { state.graphPath = []; state.section = .graph }
                .help("Open the Graph")
                .accessibilityLabel("Map of your collections. Opens the Graph.")
            }
        }
        .padding(Gap.panel)
        .background(Theme.board)
    }

    /// Files per collection, with the loose ones under their own number.
    var mapSizes: [Int64: Int] {
        var out = insights?.groupSize ?? [:]
        let loose = read.count - grouped
        if loose > 0, bubbles[GraphView.looseID] != nil { out[GraphView.looseID] = loose }
        return out
    }

    /// A month chart only says something when files span more than one month.
    var timelineIsUseful: Bool {
        let cal = Calendar.current
        let months = Set(files.map { cal.dateComponents([.year, .month], from: Date(timeIntervalSince1970: $0.mtime)) })
        return months.count > 1
    }

    struct Month: Identifiable { let start: Date; let count: Int; var id: Date { start } }

    /// How many files were changed each month over the last year.
    var timeline: some View {
        let cal = Calendar.current
        let now = Date()
        let first = cal.date(byAdding: .month, value: -11, to: cal.date(from: cal.dateComponents([.year, .month], from: now))!)!
        var counts: [Date: Int] = [:]
        for f in files {
            let d = Date(timeIntervalSince1970: f.mtime)
            guard d >= first, let m = cal.date(from: cal.dateComponents([.year, .month], from: d)) else { continue }
            counts[m, default: 0] += 1
        }
        let months = (0..<12).compactMap { cal.date(byAdding: .month, value: $0, to: first) }.map { Month(start: $0, count: counts[$0] ?? 0) }
        let older = files.filter { Date(timeIntervalSince1970: $0.mtime) < first }.count
        let busy = months.filter { $0.count > 0 }
        return VStack(alignment: .leading, spacing: Gap.inside) {
          BlockTitle(title: "Files by month", note: older > 0 ? "\(older) older" : nil)
          if busy.count <= 1 && older == 0 {
            // Everything changed in one month: a chart of one bar says nothing, a sentence does.
            VStack(alignment: .leading, spacing: 6) {
                Text("\(files.count)").font(.system(size: 30, weight: .semibold)).monospacedDigit()
                Text(busy.first.map { "files, all last changed in " + $0.start.formatted(.dateTime.month(.wide).year()) + "." } ?? "No dates yet.")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          } else {
            Chart(months) { m in
                BarMark(x: .value("Month", m.start, unit: .month), y: .value("Files", m.count))
                    .foregroundStyle(Theme.accent)
                    .cornerRadius(1)
            }
            .chartXAxis { AxisMarks(values: .stride(by: .month, count: 2)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated)) } }
            .frame(height: 170)
            Text("By the date each file was last changed.").font(.caption).foregroundStyle(.secondary)
          }
        }
    }

    // MARK: Recent files

    var recent: some View {
        let week = Date().timeIntervalSince1970 - 7 * 86_400
        let newest = files.sorted { max($0.ctime, $0.mtime) > max($1.ctime, $1.mtime) }
        let thisWeek = files.filter { max($0.ctime, $0.mtime) >= week }.count
        return VStack(alignment: .leading, spacing: 0) {
            BlockTitle(title: "Recently added", note: thisWeek > 0 ? "\(thisWeek) this week" : nil).padding(.bottom, Gap.item)
            ForEach(newest.prefix(5), id: \.id) { f in
                Rule()
                Button { state.selectedFileID = f.id; state.section = .library } label: {
                    HStack(spacing: Gap.item) {
                        FileIcon(path: f.path, size: 24)
                        Text(f.name).font(.lineStrong).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: Gap.small)
                        Text(Date(timeIntervalSince1970: max(f.ctime, f.mtime)), format: .relative(presentation: .named))
                            .font(.note).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                    }
                    .frame(height: 38).contentShape(Rectangle())
                }
                .buttonStyle(.plain).previewOnHover(f.id)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// A book on the Overview's shelf. It lifts a little under the pointer.
struct ShelfBook: View {
    let cluster: Cluster
    let cloth: Int
    var photo: String? = nil
    var width: CGFloat = 132
    let open: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: open) {
            Book(label: cluster.label, count: cluster.memberIDs.count, cloth: cloth, photo: photo, width: width, lifted: hover)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .onHover { hover = $0 }
        .help(cluster.description.isEmpty ? "Open “\(cluster.label)”" : cluster.description)
    }
}

extension Book {
    /// A photo to put on the cover, for collections that are mostly photos.
    @MainActor static func photo(of c: Cluster, in state: AppState) -> String? {
        let files = c.memberIDs.prefix(40).compactMap { state.allFiles[$0] }.filter { !$0.missing }
        let photos = files.filter { TextExtractor.isImage(path: $0.path, uti: $0.uti) }
        return photos.count * 2 > files.count ? photos.first?.path : nil
    }
}

/// One number under a strong line. Clicking it goes where the number comes from.
private struct Figure: View {
    let title: String, value: String, detail: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Rule(strong: true).padding(.bottom, Gap.small)
                Text(value).font(.system(size: 34, weight: .semibold)).tracking(-0.6).monospacedDigit().foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .contentTransition(.numericText()).animation(Motion.quick, value: value)
                Text(title).font(.lineStrong).foregroundStyle(Theme.ink).underline(hover)
                Text(detail).font(.note).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .onHover { hover = $0 }
    }
}

private struct ActionRow: View {
    let icon: String, text: String, action: String
    let perform: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: Gap.small) {
            Rectangle().fill(Theme.markText.opacity(0.22)).frame(height: 1)
            HStack(alignment: .center, spacing: Gap.item) {
                Text(text).font(.line).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Gap.small)
                Button(action, action: perform).buttonStyle(.sheafSecondary).controlSize(.small).fixedSize()
            }
        }
    }
}

/// The four numbers people care about: what Sheaf found, freed, sorted, and can search right now.
struct ValueTiles: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var usage = UsageTracker.shared
    let m: LibraryMetrics
    var sorted: Int { Set(state.clusters.flatMap(\.memberIDs)).count }
    var body: some View {
        VStack(alignment: .leading, spacing: Gap.item) {
            HStack(alignment: .top, spacing: Gap.panel) {
                Figure(title: "Found with Sheaf", value: "\(usage.stats.found)", detail: usage.stats.found == 1 ? "file opened from search" : "files opened from search") { state.section = .search }
                Figure(title: "Space freed", value: m.freedBytes == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: m.freedBytes, countStyle: .file),
                       detail: "in the Trash, can be put back") { state.section = .history }
                Figure(title: "Collections made", value: "\(state.clusters.count)", detail: "\(sorted) files sorted") { state.section = .groups }
                Figure(title: "Searchable now", value: "\(m.searchable)", detail: "of \(m.total) files") { state.section = .library }
            }
            Text("\(m.undoableChanges == 0 ? "Nothing moved yet" : "\(m.undoableChanges) \(m.undoableChanges == 1 ? "change" : "changes"), all undoable") · \(m.newThisWeek) new \(m.newThisWeek == 1 ? "file" : "files") this week · 0 bytes sent off this Mac")
                .font(.note).foregroundStyle(.secondary)
        }
    }
}

/// The top of the Overview: messy folders in, tidy collections out, and the search that finds things in them.
struct Hero: View {
    @EnvironmentObject var state: AppState
    let m: LibraryMetrics
    @State private var words = ""
    /// Says only what is true now: right after setup nothing is read yet, so it must not say "read".
    var headline: String {
        if !state.clusters.isEmpty { return "\(m.total) messy files.\n\(state.clusters.count) tidy collections." }
        if m.searchable >= m.total && m.total > 0 { return "\(m.total) files, read\nand ready to search." }
        if m.searchable > 0 { return "\(m.total) files found.\n\(m.searchable) searchable so far." }
        return "\(m.total) files found.\nGetting ready to read them."
    }
    func search() {
        let q = words.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        state.query = q; state.runSearch(); state.section = .search
    }
    var body: some View {
        VStack(alignment: .leading, spacing: Gap.item) {
            Text(headline).font(.pageTitle).tracking(-0.8).lineSpacing(2).foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Text("Finder finds file names. Sheaf finds what’s inside, without leaving this Mac.")
                .font(.line).foregroundStyle(Theme.onInk).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                SheafIcons.sized("magnifyingglass", 17).foregroundStyle(Theme.leafGreen)
                TextField("", text: $words, prompt: Text("A person, place, thing or idea").foregroundStyle(Theme.labelNote))
                    .textFieldStyle(.plain).font(.system(size: 15)).foregroundStyle(Theme.markText).onSubmit(search)
                    .accessibilityLabel("Search your files")
            }
            .padding(.horizontal, Gap.inside).frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 5).fill(Theme.cream))
            .frame(maxWidth: 440)
            .environment(\.colorScheme, .light)
            .padding(.top, Gap.hair)
        }
        .padding(.horizontal, Gap.page).padding(.top, Gap.small).padding(.bottom, Gap.page)
        .frame(maxWidth: 560, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .trailing) { LookPicture(name: "sheaf-lying").frame(width: 430) }
        .background(Theme.deep, ignoresSafeAreaEdges: .top)
        .clipped()
    }
}

/// Person, place, thing or idea: what Sheaf knows is in your files, and what you have found with it.
struct NounsCard: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var usage = UsageTracker.shared
    let m: LibraryMetrics
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BlockTitle(title: "Search by people, places, things and ideas").padding(.bottom, Gap.small)
            line(first: Text(""), Text("In your files"), Text("You found")) { Text("Most mentioned") }
                .font(.note).foregroundStyle(.secondary).frame(height: 24)
            names("People", "person", "person", usage.stats.searched["person"] ?? 0)
            names("Places", "mappin.and.ellipse", "place", usage.stats.searched["place"] ?? 0)
            names("Things", "shippingbox", "organisation", usage.stats.searched["thing"] ?? 0)
            Rule()
            line(first: link("Ideas", "square.stack.3d.up", "Open Collections") { state.section = .groups },
                 Text("\(state.clusters.count)"), Text("\(usage.stats.searched["idea"] ?? 0)")) {
                ForEach(state.clusters.filter { !$0.label.isEmpty }.sorted { $0.memberIDs.count > $1.memberIDs.count }.prefix(3)) { c in
                    BookName(label: c.label, cloth: state.cloth(c.id), count: c.memberIDs.count) { state.showGroup(c.id) }
                }
            }
            .frame(height: 46)
        }
    }
    func line<A: View, B: View>(first: A, _ inFiles: Text, _ found: Text, @ViewBuilder _ rest: () -> B) -> some View {
        HStack(spacing: Gap.inside) {
            first.frame(width: 96, alignment: .leading)
            inFiles.monospacedDigit().lineLimit(1).frame(width: 86, alignment: .leading)
            found.monospacedDigit().lineLimit(1).frame(width: 66, alignment: .leading)
            HStack(spacing: Gap.panel) { rest() }.lineLimit(1)
            Spacer(minLength: 0)
        }
        .font(.line)
    }
    func link(_ title: String, _ icon: String, _ help: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            HStack(spacing: 10) { SheafIcons.sized(icon, 17); Text(title).font(.lineStrong) }.foregroundStyle(Theme.ink).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help)
    }
    @ViewBuilder func names(_ title: String, _ icon: String, _ kind: String, _ found: Int) -> some View {
        let top = m.topNames[kind] ?? []
        Rule()
        line(first: link(title, icon, "Open \(title)") { state.peopleKind = kind; state.section = .people },
             Text("\(m.nameCounts[kind] ?? 0)"), Text("\(found)")) {
            ForEach(top, id: \.entity.id) { t in
                SealName(name: t.entity.name, type: t.entity.type, count: t.files) { state.show(entity: t.entity) }
            }
            if top.isEmpty { Text("None yet").foregroundStyle(.secondary) }
        }
        .frame(height: 46)
    }
}
