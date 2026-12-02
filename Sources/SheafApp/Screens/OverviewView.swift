import SwiftUI
import Charts
import UniformTypeIdentifiers
import SheafCore

/// What the user wants to know at a glance: what is in the folder, what needs a look, and
/// what to do next. Every number leads somewhere when clicked.
struct OverviewView: View {
    @EnvironmentObject var state: AppState
    @State private var duplicates: (sets: Int, extraCopies: Int, bytes: Int64) = (0, 0, 0)
    @State private var names: [(entity: Entity, files: Int)] = []
    @State private var insights: GraphInsights?
    @State private var bubbles: [Int64: BubbleLayout.Bubble] = [:]
    @State private var pickedGroup: String?
    @AppStorage("hideNextSteps") private var hideSteps = false
    @AppStorage("visitedGroups") private var visitedGroups = false

    var files: [FileRecord] { state.files.filter { !$0.missing } }
    var read: [FileRecord] { files.filter { $0.status == .indexed } }
    var pending: Int { files.filter { $0.status == .pending }.count }
    var failed: Int { files.filter { $0.status == .failed }.count }
    var proposed: Int { state.planOps.filter { $0.status == "proposed" }.count }
    var grouped: Int { Set(state.clusters.flatMap(\.memberIDs)).intersection(read.map(\.id)).count }
    var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }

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
                    VStack(alignment: .leading, spacing: 16) {
                        WishlistCard()
                        if !hideSteps && !allStepsDone { nextSteps }
                        Hook(m: metrics)
                        ValueTiles(m: metrics)
                            .task(id: state.files.count &+ state.clusters.count &* 7919 &+ state.graphRevision) { metrics = state.store.metrics() }
                        NounsCard(m: metrics)
                        HStack(alignment: .top, spacing: 16) {
                            map.frame(maxWidth: .infinity, maxHeight: .infinity)
                            attention.frame(maxWidth: 380, maxHeight: .infinity)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        HStack(alignment: .top, spacing: 16) {
                            kinds.frame(maxHeight: .infinity)
                            largestGroups.frame(maxHeight: .infinity)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        if timelineIsUseful {
                            HStack(alignment: .top, spacing: 16) {
                                timeline.frame(maxHeight: .infinity)
                                VStack(spacing: 16) { mentioned; recent.frame(maxHeight: .infinity) }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        } else {
                            // Every file is from one month: a month chart would be one bar, so leave it out.
                            HStack(alignment: .top, spacing: 16) {
                                mentioned.frame(maxHeight: .infinity)
                                recent.frame(maxHeight: .infinity)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        Label("Everything here was worked out on this Mac. No file content has left it.", systemImage: "lock.shield")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(20)
                    .frame(maxWidth: 1100, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .onAppear { if let b = state.graphBundleIfCached() { insights = b.insights; bubbles = b.bubbles } }
        .navigationTitle("Overview")
        .task(id: "\(state.files.count)-\(state.relationships.count)-\(state.clusters.count)-\(state.selectedRoot ?? 0)-\(state.graphRevision)") {
            let store = state.store, root = state.selectedRoot
            let (d, n) = await Task.detached { (store.duplicates(rootID: root), store.topNames(rootID: root)) }.value
            duplicates = d; names = n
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
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Getting started").font(.headline)
                Text("\(steps.filter(\.done).count) of \(steps.count)").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button { hideSteps = true } label: { SIcon("xmark") }.buttonStyle(.plain).foregroundStyle(.secondary).focusEffectDisabled()
                    .help("Hide this guide")
            }
            HStack(alignment: .top, spacing: 10) {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, st in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            if st.done { SIcon("checkmark.circle.fill").foregroundStyle(.green) }
                            Text("\(i + 1). \(st.title)").font(.callout.weight(.semibold))
                                .foregroundStyle(st.done ? Color.secondary : Color.primary)
                        }
                        Text(st.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if i == next {
                            Button(st.action, action: st.run).buttonStyle(.sheafPrimary).controlSize(.small)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(i == next ? Theme.sage.opacity(0.6) : Theme.page))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(i == next ? Theme.accent.opacity(0.45) : Color.clear))
                }
            }
            .fixedSize(horizontal: false, vertical: true)   // every step card as tall as the tallest
        }
        .padding(16)
        .sheafCard()
    }

    // MARK: Headline numbers

    var tiles: some View {
        HStack(spacing: 12) {
            Tile(title: "Files", value: "\(files.count)",
                 detail: "\(read.count) read · \(bytes(totalBytes))", icon: "doc.on.doc.fill", iconTint: .cyan) { state.section = .library }
            Tile(title: "Collections", value: "\(state.clusters.count)",
                 detail: read.isEmpty ? "None yet" : "\(percent(grouped, read.count)) of read files are in one collection", icon: "square.stack.3d.up.fill", iconTint: .orange) { state.section = .groups }
            Tile(title: "Identical copies", value: "\(duplicates.extraCopies)",
                 detail: duplicates.extraCopies == 0 ? "No duplicates found" : "\(bytes(duplicates.bytes)) taken by extra copies", icon: "plus.square.on.square", iconTint: .pink) { state.section = .library }
            Tile(title: "Need a look", value: "\(attentionCount)",
                 detail: attentionCount == 0 ? "All clear" : "See Needs attention", icon: "exclamationmark",
                 tint: attentionCount > 0 ? .orange : .green) { state.graphPath = []; state.section = .graph }
        }
    }

    var attentionCount: Int { pending + failed + (insights?.misplaced.count ?? 0) + (insights?.unconnected.count ?? 0) + (proposed > 0 ? 1 : 0) }

    // MARK: Needs attention

    var attention: some View {
        Card(title: "Needs attention") {
            if attentionCount == 0 {
                Text("Nothing waiting.").foregroundStyle(.secondary)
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

    struct KindSlice: Identifiable { let kind: Kind; let count: Int; let bytes: Int64; var id: String { kind.rawValue } }
    /// A calm, earthy palette that sits with the green of the app, not the system rainbow.
    static let kindColors: [Kind: Color] = [
        .documents: Theme.accent,
        .images: Color(red: 0.86, green: 0.56, blue: 0.40),
        .data: Color(red: 0.62, green: 0.73, blue: 0.47),
        .media: Color(red: 0.55, green: 0.50, blue: 0.72),
        .archives: Color(red: 0.66, green: 0.63, blue: 0.57),
        .other: Color(red: 0.82, green: 0.74, blue: 0.56)]

    /// A ring of what the folder holds, with the numbers beside it.
    var kinds: some View {
        return Card(title: "What's in this folder") {
            KindBreakdown(files: files).frame(maxHeight: .infinity)
        }
    }

    /// A small picture of the Graph: each group a bubble, related groups joined. Opens the Graph.
    var map: some View {
        Card(title: "Map of your files", trailing: "Open Graph", onTrailing: { state.graphPath = []; state.section = .graph }) {
            if bubbles.isEmpty {
                Text("Appears once files are read.").foregroundStyle(.secondary)
            } else {
                Canvas { ctx, size in
                    // Fit the bubbles' own bounds to the card, so the map fills it instead of sitting small in the middle.
                    let all = Array(bubbles.values)
                    let minX = all.map { $0.centre.x - $0.radius }.min() ?? 0, maxX = all.map { $0.centre.x + $0.radius }.max() ?? 1
                    let minY = all.map { $0.centre.y - $0.radius }.min() ?? 0, maxY = all.map { $0.centre.y + $0.radius }.max() ?? 1
                    let side = min((size.width - 16) / max(maxX - minX, 0.01), (size.height - 16) / max(maxY - minY, 0.01))
                    let ox = (size.width - (maxX - minX) * side) / 2 - minX * side
                    let oy = (size.height - (maxY - minY) * side) / 2 - minY * side
                    func at(_ b: BubbleLayout.Bubble) -> CGPoint { CGPoint(x: ox + b.centre.x * side, y: oy + b.centre.y * side) }
                    let strongest = max(insights?.groupLinks.first?.strength ?? 1, 1e-6)
                    for l in (insights?.groupLinks ?? []).prefix(40) {
                        guard let a = bubbles[l.a], let b = bubbles[l.b] else { continue }
                        var p = Path(); p.move(to: at(a)); p.addLine(to: at(b))
                        ctx.stroke(p, with: .color(Color.secondary.opacity(0.35)), lineWidth: 0.8 + 3 * CGFloat(l.strength / strongest))
                    }
                    for (id, b) in bubbles {
                        let c = at(b), r = max(5, b.radius * side)
                        let rect = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
                        let tint = id == GraphView.looseID ? Color.gray : state.groupColor(id)
                        ctx.fill(Path(ellipseIn: rect), with: .color(Theme.card))
                        ctx.fill(Path(ellipseIn: rect), with: .color(tint.opacity(0.3)))
                        ctx.stroke(Path(ellipseIn: rect), with: .color(tint), lineWidth: 1.2)
                        if r > 20, let name = state.clusters.first(where: { $0.id == id })?.label, !name.isEmpty {
                            // The largest size at which every word fits on its own line and the whole name fits the bubble.
                            let box = rect.insetBy(dx: r * 0.18, dy: r * 0.26)
                            let words: [String] = name.components(separatedBy: " ")
                            let longest = words.max { $0.count < $1.count } ?? name
                            for pt in [11.0, 10.0, 9.0, 8.0] {
                                let font = Font.system(size: pt, weight: .medium)
                                let word = ctx.resolve(Text(longest).font(font)).measure(in: CGSize(width: 1000, height: 100))
                                let text = ctx.resolve(Text(name).font(font))
                                let fit = text.measure(in: CGSize(width: box.width, height: 1000))
                                guard word.width <= box.width, fit.height <= box.height else { continue }
                                ctx.draw(text, in: CGRect(x: box.midX - fit.width / 2, y: box.midY - fit.height / 2, width: fit.width, height: fit.height))
                                break
                            }
                        } else if id == GraphView.looseID, r > 16 {
                            ctx.draw(Text("Loose").font(.system(size: 9)).foregroundStyle(.secondary), at: c)
                        }
                    }
                }
                .frame(minHeight: 260, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { state.graphPath = []; state.section = .graph }
                .help("Open the Graph")
            }
        }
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
        return Card(title: "Files by month", trailing: older > 0 ? "\(older) older" : nil) {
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
                    .foregroundStyle(Theme.accent.gradient)
                    .cornerRadius(3)
            }
            .chartXAxis { AxisMarks(values: .stride(by: .month, count: 2)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated)) } }
            .frame(height: 170)
            Text("By the date each file was last changed.").font(.caption).foregroundStyle(.secondary)
          }
        }
    }

    // MARK: Groups, names, recent files

    struct GroupBar: Identifiable { let id: Int64; let label: String; let count: Int }

    /// The biggest groups as bars in their own colours. Click a bar to open the collection.
    var largestGroups: some View {
        let ranked = state.clusters.sorted { ($0.memberIDs.count, $1.label) > ($1.memberIDs.count, $0.label) }
            .prefix(8).map { GroupBar(id: $0.id, label: $0.label.isEmpty ? "Naming" : $0.label, count: $0.memberIDs.count) }
        return Card(title: "Largest collections", trailing: state.clusters.count > 8 ? "All \(state.clusters.count)" : nil, onTrailing: { state.section = .groups }) {
            if ranked.isEmpty {
                Text("Collections appear once files are read.").foregroundStyle(.secondary)
            } else {
                Chart(ranked) { g in
                    BarMark(x: .value("Files", g.count), y: .value("Collection", g.label))
                        .foregroundStyle(state.groupColor(g.id))
                        .cornerRadius(3)
                        .opacity(pickedGroup == nil || pickedGroup == g.label ? 1 : 0.45)
                        .annotation(position: .trailing) { Text("\(g.count)").font(.caption).foregroundStyle(.secondary) }
                }
                .chartXAxis(.hidden)
                // Hovering only highlights a bar; a click opens the group. (Selection that follows the
                // pointer must never navigate on its own.)
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        let origin = proxy.plotFrame.map { geo[$0].origin } ?? .zero
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .onContinuousHover { phase in
                                if case .active(let p) = phase { pickedGroup = proxy.value(atY: p.y - origin.y) } else { pickedGroup = nil }
                            }
                            .gesture(SpatialTapGesture().onEnded { v in
                                if let label: String = proxy.value(atY: v.location.y - origin.y),
                                   let g = ranked.first(where: { $0.label == label }) { state.showGroup(g.id) }
                            })
                    }
                }
                .frame(height: CGFloat(ranked.count) * 26 + 10)
                Text("Click a bar to open the collection.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    var mentioned: some View {
        Card(title: "Most mentioned") {
            if names.isEmpty {
                Text("People, places and organisations named in your files appear here.").foregroundStyle(.secondary)
            } else {
                FlowLayout(spacing: 6) {
                    ForEach(names, id: \.entity.id) { n in
                        TagButton(text: n.entity.name, icon: nameIcon(n.entity.type), count: n.files,
                                  help: "Every file that mentions \(n.entity.name)") { state.show(entity: n.entity) }
                    }
                }
            }
        }
    }

    var recent: some View {
        let week = Date().timeIntervalSince1970 - 7 * 86_400
        let newest = files.sorted { max($0.ctime, $0.mtime) > max($1.ctime, $1.mtime) }
        let thisWeek = files.filter { max($0.ctime, $0.mtime) >= week }.count
        return Card(title: "Recently added", trailing: thisWeek > 0 ? "\(thisWeek) this week" : nil) {
            ForEach(newest.prefix(5), id: \.id) { f in
                Button { state.selectedFileID = f.id; state.section = .library } label: {
                    HStack(spacing: 8) {
                        FileIcon(path: f.path, size: 16)
                        Text(f.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(Date(timeIntervalSince1970: max(f.ctime, f.mtime)), format: .relative(presentation: .named))
                            .foregroundStyle(.secondary)
                    }
                    .font(.callout)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Helpers

    func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
    func percent(_ a: Int, _ b: Int) -> String { b == 0 ? "0%" : "\(Int((Double(a) / Double(b) * 100).rounded()))%" }
}

private struct Tile: View {
    let title: String, value: String, detail: String, icon: String
    var tint: Color = Theme.accent
    var iconTint: Color = .blue
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.callout).foregroundStyle(.secondary)
                Text(value).font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(tint == Theme.accent ? Theme.ink : tint)
                    .contentTransition(.numericText()).animation(Motion.quick, value: value)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .sheafCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }
}

private struct Card<Content: View>: View {
    let title: String
    var trailing: String? = nil
    var onTrailing: (() -> Void)? = nil
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.headline).foregroundStyle(Theme.ink)
                Spacer()
                if let trailing {
                    if let onTrailing { Button(trailing, action: onTrailing).buttonStyle(.sheafLink).font(.caption) }
                    else { Text(trailing).font(.caption).foregroundStyle(.secondary) }
                }
            }
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(16)
        .sheafCard()
    }
}

private struct ActionRow: View {
    let icon: String, text: String, action: String
    let perform: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(action, action: perform).buttonStyle(.sheafSecondary).controlSize(.small)
        }
    }
}

private struct Bar: View {
    let fraction: Double
    let color: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.07))
                Capsule().fill(color.opacity(0.8)).frame(width: max(4, g.size.width * min(1, fraction)))
            }
        }
        .frame(height: 5)
    }
}


/// The four numbers people care about: what Sheaf found, freed, sorted, and can search right now.
struct ValueTiles: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var usage = UsageTracker.shared
    let m: LibraryMetrics
    var sorted: Int { Set(state.clusters.flatMap(\.memberIDs)).count }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Tile(title: "Found with Sheaf", value: "\(usage.stats.found)", detail: usage.stats.found == 1 ? "file opened from search" : "files opened from search",
                     icon: "magnifyingglass.circle.fill", iconTint: .green) { state.section = .search }
                Tile(title: "Space freed", value: m.freedBytes == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: m.freedBytes, countStyle: .file),
                     detail: "in the Trash, can be put back", icon: "externaldrive.fill.badge.checkmark", iconTint: .orange) { state.section = .history }
                Tile(title: "Collections made", value: "\(state.clusters.count)", detail: "\(sorted) files sorted",
                     icon: "square.stack.3d.up.fill", iconTint: .purple) { state.section = .groups }
                Tile(title: "Searchable now", value: "\(m.searchable)", detail: "of \(m.total) files",
                     icon: "text.magnifyingglass", iconTint: .cyan) { state.section = .library }
            }
            Text("\(m.undoableChanges == 0 ? "Nothing moved yet" : "\(m.undoableChanges) \(m.undoableChanges == 1 ? "change" : "changes"), all undoable") · \(m.newThisWeek) new \(m.newThisWeek == 1 ? "file" : "files") this week · 0 bytes sent off this Mac")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// The line people screenshot: messy folders in, tidy collections out, all on this Mac.
struct Hook: View {
    @EnvironmentObject var state: AppState
    let m: LibraryMetrics
    /// Says only what is true now: right after setup nothing is read yet, so it must not say "read".
    var headline: String {
        if !state.clusters.isEmpty { return "\(m.total) messy files. \(state.clusters.count) tidy collections." }
        if m.searchable >= m.total && m.total > 0 { return "\(m.total) files, read and ready to search." }
        if m.searchable > 0 { return "\(m.total) files found. \(m.searchable) searchable so far." }
        return "\(m.total) files found. Sheaf is getting ready to read them."
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(headline).font(.title2.weight(.bold))
            Text("Finder finds file names. Sheaf finds what's inside: search by who, where, what or why, without leaving this Mac.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Person, place, thing or idea: what Sheaf knows is in your files, and what you have found with it.
struct NounsCard: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var usage = UsageTracker.shared
    let m: LibraryMetrics
    var body: some View {
        Card(title: "Search by people, places, things and ideas") {
            VStack(alignment: .leading, spacing: 10) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 9) {
                    GridRow {
                        Text("").gridColumnAlignment(.leading)
                        Text("In your files").font(.caption).foregroundStyle(.secondary)
                        Text("You found").font(.caption).foregroundStyle(.secondary)
                        Text("Top").font(.caption).foregroundStyle(.secondary)
                    }
                    row("People", "person.fill", "person", m.nameCounts["person"] ?? 0, m.topNames["person"] ?? [], usage.stats.searched["person"] ?? 0)
                    row("Places", "map.fill", "place", m.nameCounts["place"] ?? 0, m.topNames["place"] ?? [], usage.stats.searched["place"] ?? 0)
                    row("Things", "shippingbox.fill", "organisation", m.nameCounts["organisation"] ?? 0, m.topNames["organisation"] ?? [], usage.stats.searched["thing"] ?? 0)
                    GridRow {
                        link("Ideas", "lightbulb.fill", "Open Collections") { state.section = .groups }
                        Text("\(state.clusters.count)").monospacedDigit()
                        Text("\(usage.stats.searched["idea"] ?? 0)").monospacedDigit()
                        HStack(spacing: 6) {
                            ForEach(state.clusters.filter { !$0.label.isEmpty }.sorted { $0.memberIDs.count > $1.memberIDs.count }.prefix(3)) { c in
                                TagButton(text: c.label, icon: "square.stack.3d.up", help: "Open this collection") { state.section = .groups }
                            }
                        }
                    }
                }
            }
        }
    }
    func link(_ title: String, _ icon: String, _ help: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Label(title, systemImage: icon).font(.callout.weight(.medium)) }.buttonStyle(.plain).help(help)
    }
    @ViewBuilder func row(_ title: String, _ icon: String, _ kind: String, _ n: Int, _ top: [(entity: Entity, files: Int)], _ found: Int) -> some View {
        GridRow {
            link(title, icon, "Open \(title)") { state.peopleKind = kind; state.section = .people }
            Text("\(n)").monospacedDigit()
            Text("\(found)").monospacedDigit()
            HStack(spacing: 6) {
                ForEach(top, id: \.entity.id) { t in
                    TagButton(text: t.entity.name, icon: icon, help: "Every file that mentions \(t.entity.name)") { state.show(entity: t.entity) }
                }
                if top.isEmpty { Text("None yet").font(.caption).foregroundStyle(.tertiary) }
            }
        }
    }
}
