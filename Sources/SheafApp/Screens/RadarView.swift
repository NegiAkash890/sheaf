import SwiftUI
import SheafCore

/// Expiry radar: passports, insurance, leases, licences and warranties, found by the dates written in them.
/// The next one is on a big calendar leaf; the rest are listed soonest first beside a year of dots.
struct RadarView: View {
    @EnvironmentObject var state: AppState
    @State private var items: [RadarItem] = []
    @State private var loaded = false
    @Remembered("radar.picked") private var picked: String? = nil

    struct Bucket: Identifiable { let id: String; let items: [RadarItem] }

    var next: RadarItem? { items.first { $0.daysLeft() >= 0 } }

    /// What is ahead first, then what has already passed, latest first. The one in the band is not repeated.
    var buckets: [Bucket] {
        let now = Date(), big = next?.id
        func pick(_ t: String, _ f: (Int) -> Bool) -> Bucket { Bucket(id: t, items: items.filter { $0.id != big && f($0.daysLeft(from: now)) }) }
        let passed = Bucket(id: "Already passed", items: items.filter { $0.daysLeft(from: now) < 0 }.reversed())
        let all: [Bucket] = [pick("Next 30 days") { (0...30).contains($0) }, pick("Next 3 months") { (31...90).contains($0) },
                             pick("Later") { (91...365).contains($0) }, pick("Beyond a year") { $0 > 365 }, passed]
        return all.filter { !$0.items.isEmpty }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !loaded {
                InkHeader("Radar", detail: "Looking through your files for dates")
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                InkHeader("Radar")
                if state.stillWorking { WhileYouWait(coming: "Expiry and renewal dates appear here as your files are read.") } else {
                ContentUnavailableView("No expiry dates found", systemImage: "calendar.badge.clock",
                    description: Text("Sheaf looks for words like “valid until”, “expiry date” or “renewal due” next to a date in files it has read.")).readable()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                if let next { band(next) } else { InkHeader("Nothing coming up", detail: "Every date Sheaf found has passed") }
                ScrollViewReader { proxy in
                    let order = buckets.flatMap(\.items).map(\.fileID).reduce(into: [Int64]()) { if !$0.contains($1) { $0.append($1) } }
                    HStack(alignment: .top, spacing: 0) {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(buckets) { b in
                                    Text(b.id).font(.blockTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                                        .padding(.top, b.id == buckets.first?.id ? 0 : Gap.page).padding(.bottom, Gap.small)
                                    ForEach(b.items) { item in row(item).id(item.id) }
                                }
                            }
                            .padding(Gap.page)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .keepsPlace("radar")
                        }
                        // The year stays put while the list moves. It only scrolls by itself in a window too short to hold it.
                        ScrollView {
                            YearOfDots(items: items, picked: $picked) { id in
                                picked = id
                                if let i = items.first(where: { $0.id == id }) { state.selectedFileID = i.fileID }
                                withAnimation(Motion.standard) { proxy.scrollTo(id, anchor: .center) }
                            }
                            .padding(.vertical, Gap.page).padding(.leading, Gap.inside).padding(.trailing, Gap.page)
                            .keepsPlace("radar-year")
                        }
                        .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
                        .frame(width: 372 + Gap.inside + Gap.page)
                    }
                    .onChange(of: order, initial: true) { _, o in state.shownOrder[.radar] = o }
                }
            }
        }
        .navigationTitle("Radar")
        .onAppear { if let r = state.radarIfKnown { items = r; loaded = true } }
        .task(id: state.radarKey) {
            items = await state.radar()
            loaded = true
        }
    }

    /// The next date, big.
    func band(_ item: RadarItem) -> some View {
        let name = state.allFiles[item.fileID]?.name ?? "a file"
        return HStack(alignment: .top, spacing: Gap.panel) {
            CalendarLeaf(date: item.date, width: 124)
            VStack(alignment: .leading, spacing: Gap.hair) {
                Text("Next date, \(item.when)").font(.system(size: 16)).foregroundStyle(Theme.onInk)
                Text(item.title).font(.pageTitle).tracking(-0.8).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                (Text("Found in \(name): ") + Text(marked(MentionLine(before: "", match: item.headline, after: ""))))
                    .font(.line).foregroundStyle(Theme.onInk).lineLimit(2)
                HStack(spacing: Gap.small) {
                    Button("Open the File") { state.openFile(item.fileID) }.buttonStyle(.sheafLight)
                    Button("Show in Library") { state.selectedFileID = item.fileID; state.section = .library }.buttonStyle(.sheafInk)
                }
                .padding(.top, Gap.small)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Gap.page).padding(.top, Gap.small).padding(.bottom, Gap.panel)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.deep, ignoresSafeAreaEdges: .top)
        .previewOnHover(item.fileID)
    }

    func row(_ item: RadarItem) -> some View {
        let passed = item.daysLeft() < 0
        return VStack(spacing: 0) {
            HStack(spacing: Gap.inside) {
                CalendarLeaf(date: item.date, width: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                    Text(state.allFiles[item.fileID]?.name ?? "File").font(.note).foregroundStyle(Theme.soft).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: Gap.small)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(item.when).font(.noteStrong).foregroundStyle(passed ? Theme.rustText : Theme.ink).monospacedDigit().fixedSize()
                    // The leaf shows the day and month; the year is said only when it is not this one.
                    if !Calendar.current.isDate(item.date, equalTo: Date(), toGranularity: .year) {
                        Text(item.date, format: .dateTime.year()).font(.note).foregroundStyle(Theme.soft)
                    }
                }
            }
            .padding(.vertical, 10).padding(.horizontal, Gap.small)
            .background(picked == item.id ? Theme.sage.opacity(0.6) : .clear)
            if picked == item.id { RowActions(id: item.fileID, leading: 44 + Gap.inside + Gap.small) }
            Rule()
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { state.openFile(item.fileID) }
        .onTapGesture { picked = item.id; state.selectedFileID = item.fileID }
        .previewOnHover(item.fileID)
        .fileCard(item.fileID)
        .help(item.snippet)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}

/// Twelve months as dots, starting two months back. A day with a date on it is inked, rust once passed; today is yellow.
struct YearOfDots: View {
    let items: [RadarItem]
    @Binding var picked: String?
    let pick: (String) -> Void

    private var months: [Date] {
        let cal = Calendar.current
        guard let start = cal.date(from: cal.dateComponents([.year, .month], from: Date())) else { return [] }
        return (-2..<10).compactMap { cal.date(byAdding: .month, value: $0, to: start) }
    }

    var body: some View {
        let byDay = Dictionary(grouping: items) { Calendar.current.startOfDay(for: $0.date) }
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(112), spacing: 18, alignment: .top), count: 3), alignment: .leading, spacing: 22) {
            ForEach(Array(months.enumerated()), id: \.element) { i, m in
                VStack(alignment: .leading, spacing: Gap.small) {
                    let newYear = i == 0 || Calendar.current.component(.month, from: m) == 1
                    Text(newYear ? m.formatted(.dateTime.month(.abbreviated).year()) : m.formatted(.dateTime.month(.abbreviated)))
                        .font(.noteStrong).foregroundStyle(Theme.ink)
                    MonthDots(month: m, byDay: byDay, picked: picked, pick: pick)
                }
            }
        }
    }
}

private struct MonthDots: View {
    let month: Date
    let byDay: [Date: [RadarItem]]
    let picked: String?
    let pick: (String) -> Void
    private static let step: CGFloat = 16

    /// Every day of the month with the middle of its dot.
    private var days: [(day: Date, number: Int, at: CGPoint)] {
        let cal = Calendar.current
        guard let count = cal.range(of: .day, in: .month, for: month)?.count else { return [] }
        let lead = (cal.component(.weekday, from: month) - cal.firstWeekday + 7) % 7
        return (0..<count).compactMap { i in
            guard let d = cal.date(byAdding: .day, value: i, to: month) else { return nil }
            let slot = lead + i
            return (cal.startOfDay(for: d), i + 1, CGPoint(x: (CGFloat(slot % 7) + 0.5) * Self.step, y: (CGFloat(slot / 7) + 0.5) * Self.step))
        }
    }

    var body: some View {
        let all = days
        let today = Calendar.current.startOfDay(for: Date())
        Canvas { ctx, _ in
            for d in all where byDay[d.day] == nil && d.day != today {
                ctx.fill(Path(ellipseIn: CGRect(x: d.at.x - 1.5, y: d.at.y - 1.5, width: 3, height: 3)), with: .color(Theme.accent.opacity(0.4)))
            }
            for d in all where byDay[d.day] != nil || d.day == today {
                let on = byDay[d.day] != nil
                let r: CGFloat = 8.5
                let fill: Color = !on ? Theme.mark : (d.day < today ? Theme.rust : Theme.accent)
                let circle = Path(ellipseIn: CGRect(x: d.at.x - r, y: d.at.y - r, width: 2 * r, height: 2 * r))
                ctx.fill(circle, with: .color(fill))
                if let p = picked, byDay[d.day]?.contains(where: { $0.id == p }) == true { ctx.stroke(circle, with: .color(Theme.ink), lineWidth: 2) }
                ctx.draw(Text("\(d.number)").font(.system(size: 9, weight: .semibold)).foregroundStyle(on ? Color.white : Theme.markText), at: d.at)
            }
        }
        .frame(width: 7 * Self.step, height: 6 * Self.step)
        .contentShape(Rectangle())
        .gesture(SpatialTapGesture().onEnded { v in
            guard let hit = all.first(where: { hypot($0.at.x - v.location.x, $0.at.y - v.location.y) < 10 && byDay[$0.day] != nil }), let first = byDay[hit.day]?.first else { return }
            pick(first.id)
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(all.filter { byDay[$0.day] != nil }.map { $0.day.formatted(date: .long, time: .omitted) }.joined(separator: ", "))
    }
}
