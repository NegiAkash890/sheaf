import SwiftUI
import SheafCore

/// The logbook: what Sheaf moved or sent to the Trash, newest day first, each with a way to put it back.
struct HistoryView: View {
    @EnvironmentObject var state: AppState

    /// The changes that are folded open to show their files.
    @Remembered("history.open") private var opened: Set<Int64> = []

    private struct Day: Identifiable { let id: Date; let edits: [EditNote]; let txs: [FileTransaction] }
    typealias EditNote = AppState.UndoNote

    private var days: [Day] {
        let cal = Calendar.current
        let groups = Dictionary(grouping: state.transactions) { cal.startOfDay(for: Date(timeIntervalSince1970: $0.createdAt)) }
        let edits = Dictionary(grouping: state.editLog) { cal.startOfDay(for: $0.date) }
        return Set(groups.keys).union(edits.keys).sorted(by: >).map { day in
            Day(id: day, edits: edits[day] ?? [], txs: (groups[day] ?? []).sorted { $0.createdAt > $1.createdAt })
        }
    }
    private func name(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInYesterday(day) { return "Yesterday" }
        return cal.isDate(day, equalTo: Date(), toGranularity: .year) ? day.formatted(.dateTime.month(.wide)) : day.formatted(.dateTime.month(.wide).year())
    }

    var body: some View {
        VStack(spacing: 0) {
            InkHeader("History", detail: "Everything Sheaf changed, and a way back")
            if state.transactions.isEmpty && state.editLog.isEmpty {
                ContentUnavailableView("Nothing yet", systemImage: "clock.arrow.circlepath",
                                       description: Text("Files Sheaf moves are listed here.")).readable()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(days) { day in
                            HStack(alignment: .top, spacing: Gap.panel) {
                                VStack(alignment: .trailing, spacing: 0) {
                                    Text(day.id, format: .dateTime.day()).font(.system(size: 34, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                                    Text(name(day.id)).font(.lineStrong).foregroundStyle(Theme.ink)
                                }
                                .frame(width: 120, alignment: .trailing)
                                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                                VStack(spacing: 0) {
                                    ForEach(day.edits) { e in edit(e); Rule() }
                                    ForEach(day.txs) { tx in LogRow(tx: tx, opened: $opened) }
                                }
                                .frame(maxWidth: 820)
                                .padding(.bottom, Gap.page)
                            }
                            .padding(.top, Gap.inside)
                            // The margin line of a ledger, running on from day to day.
                            .background(alignment: .leading) {
                                HStack(spacing: 2) { Rectangle().frame(width: 1); Rectangle().frame(width: 1) }
                                    .foregroundStyle(Theme.rustText.opacity(0.45)).padding(.leading, 130)
                            }
                        }
                    }
                    .padding(.horizontal, Gap.page)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .keepsPlace("history")
                }
            }
        }
        .navigationTitle("History")
    }

    private func edit(_ e: EditNote) -> some View {
        HStack(spacing: Gap.item) {
            SheafIcons.sized("square.stack.3d.up", 18).foregroundStyle(e.undone ? Theme.soft : Theme.link).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(e.text).font(.lineStrong).strikethrough(e.undone).lineLimit(1).truncationMode(.middle)
                Text("This session · \(e.date.formatted(.dateTime.hour().minute()))").font(.note).foregroundStyle(Theme.soft)
            }
            Spacer(minLength: Gap.small)
            if e.undone { Text("Undone").font(.note).foregroundStyle(Theme.soft) }
            else if e.id == state.undoableEditID { Button(e.action) { state.undoEdit(e.id) }.buttonStyle(.sheafSecondary) }
        }
        .padding(.vertical, 9)
    }
}

/// One change: a single file shows as one line; a bigger one folds open to show its files.
private struct LogRow: View {
    @EnvironmentObject var state: AppState
    let tx: FileTransaction
    @State private var entries: [JournalEntry] = []
    @State private var available: Set<Int64> = []
    @Binding var opened: Set<Int64>
    private var open: Bool { opened.contains(tx.id) }

    private var time: String { Date(timeIntervalSince1970: tx.createdAt).formatted(.dateTime.hour().minute()) }
    private var availableEntries: [JournalEntry] { entries.filter { available.contains($0.id) } }

    var body: some View {
        VStack(spacing: 0) {
            // Gives the row a body from the start, so it appears and loads its files.
            if entries.isEmpty { Color.clear.frame(height: 48) }
            if entries.count == 1, let e = entries.first {
                EntryRow(tx: tx.id, entry: e, canPutBack: available.contains(e.id), time: time)
            } else if !entries.isEmpty {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Button { withAnimation(Motion.spring) { if open { opened.remove(tx.id) } else { opened.insert(tx.id) } } } label: {
                            HStack(spacing: 10) {
                                SheafIcons.sized("chevron.right", 16).rotationEffect(.degrees(open ? 90 : 0)).foregroundStyle(Theme.link).frame(width: 26)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(entries.count) files").font(.lineStrong)
                                    Text(time).font(.note).foregroundStyle(Theme.soft)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if availableEntries.isEmpty {
                            Text("All put back or gone").font(.note).foregroundStyle(Theme.soft)
                        } else {
                            Button(availableEntries.count == entries.count ? "Put All Back" : "Put \(availableEntries.count) Back") {
                                state.putBack(tx: tx.id, entries: availableEntries)
                            }
                            .buttonStyle(.sheafSecondary)
                        }
                    }
                    .padding(.vertical, 9)
                    Rule()
                    if open {
                        ForEach(entries) { e in
                            EntryRow(tx: tx.id, entry: e, canPutBack: available.contains(e.id), time: nil).padding(.leading, 36)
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
        if entry.op == "trash" { return when + "Moved to the Trash" }
        // The same folder: only the name is another one.
        if (entry.src as NSString).deletingLastPathComponent == (entry.dst as NSString).deletingLastPathComponent { return when + "Renamed to \((entry.dst as NSString).lastPathComponent)" }
        return when + "\(place(entry.src)) to \(place(entry.dst))"
    }

    private var note: String {
        if entry.state == "undone" { return "Put back" }
        if entry.state == "failed" { return "Did not move" }
        return entry.op == "trash" ? "No longer in the Trash" : "Moved again since"
    }

    var body: some View {
        HStack(spacing: 10) {
            FileIcon(path: entry.src, size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text((entry.src as NSString).lastPathComponent).font(.lineStrong).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.note).foregroundStyle(Theme.soft).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if canPutBack {
                Button("Put Back") { state.putBack(tx: tx, entries: [entry]) }.buttonStyle(.sheafSecondary)
            } else {
                Text(note).font(.note).foregroundStyle(Theme.soft)
            }
        }
        .opacity(canPutBack ? 1 : 0.6)
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) { Rule() }
    }
}
