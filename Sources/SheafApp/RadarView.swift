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

    struct Bucket: Identifiable { let id: String; let title: String; let tint: Color; let items: [RadarItem] }

    var buckets: [Bucket] {
        let now = Date()
        func pick(_ t: String, _ c: Color, _ f: (Int) -> Bool) -> Bucket { Bucket(id: t, title: t, tint: c, items: items.filter { f($0.daysLeft(from: now)) }) }
        return [pick("Already passed", .red) { $0 < 0 }, pick("Next 30 days", .orange) { (0...30).contains($0) },
                pick("Next 3 months", .yellow) { (31...90).contains($0) }, pick("Later this year", .green) { (91...365).contains($0) },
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
                if mode == .grid {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            ForEach(buckets) { b in
                                Text("\(b.title) · \(b.items.count)").font(.headline)
                                LazyVGrid(columns: radarColumns, spacing: 12) {
                                    ForEach(b.items) { item in card(item, tint: b.tint) }
                                }
                            }
                        }.padding(16)
                    }
                } else {
                List(selection: $state.selectedFileID) {
                    ForEach(buckets) { b in
                        SwiftUI.Section {
                            ForEach(b.items) { item in row(item, tint: b.tint) }
                        } header: {
                            Text("\(b.title) · \(b.items.count)").font(.headline)
                        }
                    }
                }
                }
            }
        }
        .navigationTitle("Radar")
        .toolbar { ToolbarItem(placement: .automatic) { ViewModePicker(mode: $mode) } }
        .task(id: "\(state.files.count)-\(state.graphRevision)") {
            let store = state.store
            items = await Task.detached(priority: .userInitiated) { store.radar() }.value
            loaded = true
        }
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

    func row(_ item: RadarItem, tint: Color) -> some View {
        let f = state.allFiles[item.fileID]
        let days = item.daysLeft()
        return HStack(spacing: 12) {
            VStack(spacing: 2) {
                Text(item.date, format: .dateTime.day()).font(.title3.weight(.semibold)).monospacedDigit()
                Text(item.date, format: .dateTime.month(.abbreviated).year(.twoDigits)).font(.caption2).foregroundStyle(.secondary)
            }
            .frame(width: 58).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.15)))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if days >= 0 { Text(item.label).font(.caption.weight(.semibold)).foregroundStyle(tint) }
                    Text(days < 0 ? "\(-days) day\(days == -1 ? "" : "s") ago" : days == 0 ? "today" : "in \(days) day\(days == 1 ? "" : "s")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text(f?.name ?? "File").lineLimit(1).truncationMode(.middle)
                Text(item.snippet).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
        }
        .padding(.vertical, 2)
        .tag(item.fileID)
    }
}
