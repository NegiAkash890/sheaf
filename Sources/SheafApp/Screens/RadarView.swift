import SwiftUI
import SheafCore

/// Expiry radar: passports, insurance, leases, licences and warranties, found by the dates written in them.
/// Wide cards that share the row, so a few dates still fill the width.
let radarColumns = [GridItem(.adaptive(minimum: 270, maximum: 520), spacing: 12, alignment: .top)]

struct RadarView: View {
    @EnvironmentObject var state: AppState
    @State private var items: [RadarItem] = []
    @State private var loaded = false
    @AppStorage("viewMode.radar") private var mode: ViewMode = .list
    @FocusState private var focused: Bool

    struct Bucket: Identifiable { let id: String; let title: String; let tint: Color; let items: [RadarItem] }

    var buckets: [Bucket] {
        let now = Date()
        func pick(_ t: String, _ c: Color, _ f: (Int) -> Bool) -> Bucket { Bucket(id: t, title: t, tint: c, items: items.filter { f($0.daysLeft(from: now)) }) }
        return [pick("Already passed", .red) { $0 < 0 }, pick("Next 30 days", .orange) { (0...30).contains($0) },
                pick("Next 3 months", .yellow) { (31...90).contains($0) }, pick("Within a year", .green) { (91...365).contains($0) },
                pick("Beyond a year", .secondary) { $0 > 365 }].filter { !$0.items.isEmpty }
    }

    var body: some View {
        Group {
            if !loaded {
                ProgressView("Looking through your files for dates")
            } else if items.isEmpty {
                ContentUnavailableView("No expiry dates found", systemImage: "calendar.badge.clock",
                    description: Text("Sheaf looks for words like “valid until”, “expiry date” or “renewal due” next to a date in files it has read."))
            } else {
                page
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Radar")
        .toolbar { ToolbarItem(placement: .automatic) { ViewModePicker(mode: $mode) } }
        .task(id: "\(state.files.count)-\(state.graphRevision)") {
            let store = state.store
            items = await Task.detached(priority: .userInitiated) { store.radar() }.value
            loaded = true
        }
    }

    var page: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Gap.panel) {
                    PageHeader("Radar", detail: "Dates that matter, found inside your files")
                    DateStrip(items: items, name: { state.allFiles[$0]?.name ?? "File" }, picked: $state.selectedFileID)
                    ForEach(buckets) { b in
                        VStack(alignment: .leading, spacing: Gap.inside) {
                            BlockHeader(title: b.title, count: b.items.count)
                            if mode == .grid {
                                LazyVGrid(columns: radarColumns, spacing: Gap.item) {
                                    ForEach(b.items) { item in card(item, tint: b.tint) }
                                }
                            } else {
                                LazyVStack(spacing: 0) {
                                    ForEach(b.items) { item in
                                        if item.id != b.items.first?.id { Divider() }
                                        row(item).id(item.id)
                                    }
                                }
                                .whitePanel()
                            }
                        }
                    }
                }
                .pageMargins(bottom: Gap.page)
                .frame(maxWidth: 1120, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .focusable().focused($focused)
            .onKeyPress(.downArrow) { step(1, proxy) }
            .onKeyPress(.upArrow) { step(-1, proxy) }
            .onAppear {
                focused = true
                // Opened from a date on Home: bring it into view.
                if let f = state.selectedFileID, let item = items.first(where: { $0.fileID == f }) { proxy.scrollTo(item.id, anchor: .center) }
            }
        }
    }

    /// The arrow keys move through the dates in the order shown.
    func step(_ d: Int, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        let all = buckets.flatMap(\.items)
        guard !all.isEmpty else { return .ignored }
        let i = all.firstIndex { $0.fileID == state.selectedFileID }
        let n = min(max((i ?? (d > 0 ? -1 : all.count)) + d, 0), all.count - 1)
        state.selectedFileID = all[n].fileID
        state.hoveredFileID = nil
        proxy.scrollTo(all[n].id)
        return .handled
    }

    /// One date as a card, for the grid.
    func card(_ item: RadarItem, tint: Color) -> some View {
        let f = state.allFiles[item.fileID]
        let days = item.daysLeft()
        let selected = state.selectedFileID == item.fileID
        return Button { state.selectedFileID = item.fileID } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.date, format: .dateTime.day().month(.abbreviated).year()).font(.headline).monospacedDigit()
                    Spacer()
                    if days >= 0 { Text(item.label).font(.caption.weight(.semibold)).foregroundStyle(tint) }
                }
                Text(days < 0 ? "\(-days) day\(days == -1 ? "" : "s") ago" : days == 0 ? "today" : "in \(days) day\(days == 1 ? "" : "s")")
                    .font(.caption).foregroundStyle(.secondary)
                Divider()
                HStack(spacing: 6) {
                    if let f { FileIcon(path: f.path, size: 20) }
                    Text(f?.name ?? "File").font(.callout.weight(.medium)).lineLimit(2).truncationMode(.middle)
                }
                Text(item.snippet).font(.caption).foregroundStyle(.secondary).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint.opacity(selected ? 0.22 : 0.12)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(selected ? tint : .clear, lineWidth: 2))
        }.buttonStyle(.plain)
    }

    /// One date as a row: when, what for, which file, how long. Click selects, double-click opens, Space previews.
    func row(_ item: RadarItem) -> some View {
        let days = item.daysLeft()
        let tone: Color = days < 0 ? Theme.late : .primary
        return HStack(spacing: Gap.panel) {
            VStack(alignment: .leading, spacing: 0) {
                Text(item.date, format: .dateTime.day()).font(.blockTitle).monospacedDigit()
                Text(item.date, format: .dateTime.month(.abbreviated).year()).font(.note)
            }
            .foregroundStyle(tone)
            .frame(width: 72, alignment: .leading)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.headline).font(.lineStrong).lineLimit(2)
                Text(state.allFiles[item.fileID]?.name ?? "File").font(.note).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: Gap.inside)
            Text(RadarItem.when(days)).font(.line).foregroundStyle(tone)
        }
        .padding(.horizontal, Gap.inside).padding(.vertical, Gap.item)
        .background(state.selectedFileID == item.fileID ? Theme.sage.opacity(0.6) : .clear)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { state.openFile(item.fileID) }
        .onTapGesture { state.selectedFileID = item.fileID; focused = true }
        .previewOnHover(item.fileID)
        .contextMenu { FileMenu(ids: [item.fileID]) }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .accessibilityAction { state.selectedFileID = item.fileID }
    }
}

/// A year at a glance: a dot for every date from two months ago to ten months ahead, and where today falls.
struct DateStrip: View {
    let items: [RadarItem]
    let name: (Int64) -> String
    @Binding var picked: Int64?

    private struct Span {
        let months: [Date]
        let start: Date
        let length: TimeInterval
        init() {
            let cal = Calendar.current, now = Date()
            let this = cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? now
            let all = (-2...10).compactMap { cal.date(byAdding: .month, value: $0, to: this) }
            start = all.first ?? now
            length = max((all.last ?? now).timeIntervalSince(all.first ?? now), 1)
            months = Array(all.dropLast())
        }
        func place(_ d: Date) -> CGFloat? {
            let f = d.timeIntervalSince(start) / length
            return (0...1).contains(f) ? CGFloat(f) : nil
        }
    }

    var body: some View {
        let span = Span()
        let shown = items.filter { span.place($0.date) != nil }
        if !shown.isEmpty {
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .topLeading) {
                    Rectangle().fill(Theme.sage).frame(width: w, height: 2).offset(y: 31)
                    ForEach(span.months, id: \.self) { m in
                        Text(m, format: .dateTime.month(.abbreviated)).font(.note).foregroundStyle(.secondary)
                            .offset(x: (span.place(m) ?? 0) * w, y: 48)
                    }
                    let today = (span.place(Date()) ?? 0) * w
                    Rectangle().fill(Theme.ink).frame(width: 2, height: 40).offset(x: today)
                    Text("Today").font(.note).foregroundStyle(Theme.ink).offset(x: today + Gap.small)
                    ForEach(shown) { item in
                        let late = item.daysLeft() < 0
                        Button { picked = item.fileID } label: {
                            Circle().fill(late ? Theme.late : Theme.accent)
                                .frame(width: picked == item.fileID ? 16 : 12, height: picked == item.fileID ? 16 : 12)
                                .overlay(Circle().stroke(Theme.card, lineWidth: 2))
                                .frame(width: 24, height: 24).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("\(item.headline) (\(name(item.fileID)))")
                        .accessibilityLabel("\(item.headline), \(RadarItem.when(item.daysLeft()))")
                        .offset(x: (span.place(item.date) ?? 0) * w - 12, y: 20)
                    }
                }
            }
            .frame(height: 68)
            .padding(.horizontal, Gap.panel).padding(.vertical, Gap.inside)
            .whitePanel()
        }
    }
}
