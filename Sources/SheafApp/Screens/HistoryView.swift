import SwiftUI
import SheafCore

/// A plain logbook: what Sheaf moved or sent to the Trash, newest first, each with a way to put it back.
struct HistoryView: View {
    @EnvironmentObject var state: AppState

    private var days: [(title: String, txs: [FileTransaction])] {
        let cal = Calendar.current
        let groups = Dictionary(grouping: state.transactions) { cal.startOfDay(for: Date(timeIntervalSince1970: $0.createdAt)) }
        return groups.keys.sorted(by: >).map { day in
            let title = cal.isDateInToday(day) ? "Today" : cal.isDateInYesterday(day) ? "Yesterday" : day.formatted(.dateTime.day().month(.wide).year())
            return (title, (groups[day] ?? []).sorted { $0.createdAt > $1.createdAt })
        }
    }

    var body: some View {
        Group {
            if state.transactions.isEmpty && state.editLog.isEmpty {
                ContentUnavailableView("Nothing yet", systemImage: "clock.arrow.circlepath",
                                       description: Text("Files Sheaf moves are listed here."))
            } else {
                List {
                    if !state.editLog.isEmpty {
                        SwiftUI.Section("This session") {
                            ForEach(state.editLog) { e in
                                HStack(spacing: 10) {
                                    SIcon("square.stack.3d.up").foregroundStyle(e.undone ? Color.secondary : Theme.accent)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(e.text).strikethrough(e.undone).lineLimit(1).truncationMode(.middle)
                                        Text(e.date, format: .dateTime.hour().minute()).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if e.undone { Text("Undone").font(.caption).foregroundStyle(.secondary) }
                                    else if e.id == state.undoableEditID { Button(e.action) { state.undoEdit(e.id) } }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                    ForEach(days, id: \.title) { day in
                        SwiftUI.Section(day.title) {
                            ForEach(day.txs) { tx in LogRow(tx: tx) }
                        }
                    }
                }
            }
        }
        .navigationTitle("Undo a change")
    }
}

/// One change: a single file shows as one line; a bigger one folds open to show its files.
private struct LogRow: View {
    @EnvironmentObject var state: AppState
    let tx: FileTransaction
    @State private var entries: [JournalEntry] = []
    @State private var available: Set<Int64> = []
    @State private var open = false

    private var time: String { Date(timeIntervalSince1970: tx.createdAt).formatted(.dateTime.hour().minute()) }
    private var availableEntries: [JournalEntry] { entries.filter { available.contains($0.id) } }

    var body: some View {
        VStack(spacing: 0) {
            // Gives the row a body from the start, so it appears and loads its files.
            if entries.isEmpty { Color.clear.frame(height: 30) }
            if entries.count == 1, let e = entries.first {
                EntryRow(tx: tx.id, entry: e, canPutBack: available.contains(e.id), time: time)
            } else if !entries.isEmpty {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Button { withAnimation(Motion.spring) { open.toggle() } } label: {
                            HStack(spacing: 10) {
                                SIcon("chevron.right").font(.caption.weight(.semibold)).rotationEffect(.degrees(open ? 90 : 0)).foregroundStyle(.secondary).frame(width: 12)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entries.count == 1 ? "1 file" : "\(entries.count) files").font(.system(size: 14, weight: .semibold))
                                    Text(time).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if availableEntries.isEmpty {
                            Text("All put back or gone").font(.caption).foregroundStyle(.tertiary)
                        } else {
                            Button(availableEntries.count == entries.count ? "Put All Back" : "Put \(availableEntries.count) Back") {
                                state.putBack(tx: tx.id, entries: availableEntries)
                            }
                        }
                    }
                    .padding(.vertical, 3)
                    if open {
                        ForEach(entries) { e in
                            EntryRow(tx: tx.id, entry: e, canPutBack: available.contains(e.id), time: nil).padding(.leading, 22)
                        }
                    }
                }
            }
        }
        .task(id: "\(tx.id)-\(tx.state)-\(state.historyRevision)") {
            let id = tx.id
            let list = state.journal(id)
            entries = list
            available = Set(list.filter { state.canPutBack($0) }.map(\.id))
        }
    }
}

private struct EntryRow: View {
    @EnvironmentObject var state: AppState
    let tx: Int64
    let entry: JournalEntry
    let canPutBack: Bool
    let time: String?

    private func place(_ path: String) -> String {
        let parts = FolderTrail.tidy((path as NSString).deletingLastPathComponent).components(separatedBy: " › ")
        return parts.suffix(2).joined(separator: " › ")
    }

    private var detail: String {
        let when = time.map { $0 + "  ·  " } ?? ""
        return when + (entry.op == "trash" ? "Moved to the Trash" : "\(place(entry.src)) to \(place(entry.dst))")
    }

    private var note: String {
        if entry.state == "undone" { return "Put back" }
        return entry.op == "trash" ? "No longer in the Trash" : "Moved again since"
    }

    var body: some View {
        HStack(spacing: 10) {
            SIcon(entry.op == "trash" ? "trash" : "folder").foregroundStyle(.secondary).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text((entry.src as NSString).lastPathComponent).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if canPutBack {
                Button("Put Back") { state.putBack(tx: tx, entries: [entry]) }
            } else {
                Text(note).font(.caption).foregroundStyle(.tertiary)
            }
        }
        .opacity(canPutBack ? 1 : 0.5)
        .padding(.vertical, 3)
    }
}
