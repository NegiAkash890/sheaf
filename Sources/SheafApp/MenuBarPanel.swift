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
    @ObservedObject private var activity = Activity.shared
    @Environment(\.openWindow) private var openWindow
    @FocusState private var searching: Bool
    @State private var selected = 0
    @State private var recents: [QuickRow] = []

    var proposed: Int { state.planOps.filter { $0.status == "proposed" }.count }

    /// Set when the panel is shown outside the menu bar (the quick panel).
    var onDismiss: (() -> Void)? = nil
    /// Opened from the menu bar icon: offers Quit.
    var fromMenuBar = false
    var isQuick: Bool { onDismiss != nil }

    var typed: String { state.query.trimmingCharacters(in: .whitespaces) }
    var rows: [QuickRow] {
        if typed.isEmpty { return recents }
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
        recents = state.files.filter { !$0.missing }.sorted { $0.mtime > $1.mtime }.prefix(5).map {
            QuickRow(id: $0.id, file: $0, detail: f.localizedString(for: Date(timeIntervalSince1970: $0.mtime), relativeTo: Date()))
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
        if !typed.isEmpty { UsageTracker.shared.found(query: typed) }
        let url = URL(fileURLWithPath: r.file.path)
        if reveal { NSWorkspace.shared.activateFileViewerSelecting([url]) } else { NSWorkspace.shared.open(url) }
        onDismiss?()
    }
    func openSelected(reveal: Bool = false) {
        let r = rows
        guard !r.isEmpty else { return }
        open(r[min(selected, r.count - 1)], reveal: reveal)
    }
    func move(_ d: Int) {
        let n = rows.count
        guard n > 0 else { return }
        selected = (min(selected, n - 1) + d + n) % n
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high).frame(width: 18, height: 18)
                Text("Sheaf").font(.headline)
                Spacer()
                if isQuick {
                    Text(state.quickShortcutLabel).font(.caption2.monospaced()).foregroundStyle(.tertiary)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .help("The shortcut that opens this panel. Change it in Settings.")
                }
            }
            HStack(spacing: 8) {
                SIcon("magnifyingglass").foregroundStyle(.secondary)
                TextField("Find a person, place, thing or idea", text: $state.query)
                    .textFieldStyle(.plain).font(.title3).focused($searching)
                    .onSubmit {
                        if typed.isEmpty || state.hitsQuery == typed { openSelected() } else { state.runSearch() }
                    }
                if state.searching { ProgressView().controlSize(.small) }
                else if !typed.isEmpty {
                    Button { state.query = ""; searching = true } label: { SIcon("xmark.circle.fill").foregroundStyle(.tertiary) }
                        .buttonStyle(.plain).help("Clear")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            if !typed.isEmpty && !state.modelsReady {
                Label(state.settingUp ? "Matching exact words for now. Search by meaning starts when the AI finishes downloading (\(Int(((state.setupFraction ?? 0) * 100).rounded()))%)."
                      : "Matching exact words only. Open Sheaf and choose Set Up to search by meaning.", systemImage: "hourglass")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    if typed.isEmpty { Text("Recent").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 6) }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                        let on = i == min(selected, rows.count - 1)
                        Button { open(r) } label: {
                            HStack(spacing: 8) {
                                FileIcon(path: r.file.path, size: 22)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(r.file.name).lineLimit(1).truncationMode(.middle)
                                    Text(r.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Text("⌘\(i + 1)").font(.caption2).foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 4).padding(.horizontal, 6)
                            .background(on ? Theme.accent.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Quick Look") { selected = i; QuickPreview.shared.show(urls: urls, index: i) }
                            Button("Show in Finder") { open(r, reveal: true) }
                        }
                    }
                    if moreCount > 0 {
                        Button(action: openAllInSheaf) {
                            HStack(spacing: 8) {
                                SIcon("list.bullet.rectangle").frame(width: 22)
                                Text("Show all \(state.hits.count) results in Sheaf")
                                Spacer(minLength: 0)
                                Text("⌘O").font(.caption2).foregroundStyle(.tertiary)
                            }
                            .font(.callout).foregroundStyle(Theme.accent)
                            .padding(.vertical, 4).padding(.horizontal, 6).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Open the Search view with every match for these words")
                    }
                }
            } else if !typed.isEmpty && state.searched && !state.searching && state.hitsQuery == typed {
                Text("Nothing close enough.").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 6)
            }

            if state.busy {
                // What Sheaf is doing, once: the words on one line, the bar and Stop under it.
                VStack(alignment: .leading, spacing: 5) {
                    Text(state.status).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 8) {
                        if let p = state.progress { ProgressView(value: p).progressViewStyle(.sheafBar) } else { ProgressView().controlSize(.small) }
                        Button("Stop") { state.cancel() }.controlSize(.small)
                    }
                }
            }

            Divider()
            if proposed > 0 { PanelButton(title: "Review Plan (\(proposed) moves)", icon: "folder.badge.gearshape") { showWindow(.organise) } }
            // One row: open the app, and the rarer actions as icons.
            HStack(spacing: 4) {
                PanelButton(title: "Open Sheaf", icon: "macwindow") { showWindow() }
                IconButton(icon: "arrow.clockwise", badge: state.pendingCount,
                           help: state.pendingCount > 0 ? "Read \(state.pendingCount) new files" : "Check for changes") { state.understand() }
                    .disabled(state.busy || state.roots.isEmpty)
                IconButton(icon: "gearshape", help: "Settings") { showWindow(.settings) }
                if !isQuick || fromMenuBar { IconButton(icon: "power", help: "Quit Sheaf") { NSApp.terminate(nil) } }
            }
            HStack(spacing: 6) {
                Circle().fill(state.ollamaRunning ? .green : .orange).frame(width: 7, height: 7)
                    .help(state.ollamaRunning ? "Local models are ready" : "The local model server is not running")
                Text(isQuick && !fromMenuBar ? "↵ open · ⌘Y preview · ⌘↵ Finder · ⌘O all · esc"
                     : (state.busy ? "\(state.files.count) files · \(state.clusters.count) collections" : state.status))
                    .font(.caption2).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
            }
        }
        .padding(14)
        .frame(width: 340)
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(phases: .down) { press in
            guard press.modifiers == .command else { return .ignored }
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
        .onChange(of: state.quickPanelTick) { _, _ in searching = true; selected = 0; refreshRecents() }
        // Searches as you type, a moment after you pause, so Return is rarely needed.
        .task(id: state.query) {
            guard !typed.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 300_000_000)
            if !Task.isCancelled { state.runSearch() }
        }
        .onAppear {
            QuickPreview.shared.onMove = { move($0) }
            refreshRecents(); searching = true
            if onDismiss == nil { state.openMainWindow = { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) } }
        }
    }
}

struct PanelButton: View {
    let title: String, icon: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                SIcon(icon).frame(width: 18)
                Text(title)
                Spacer()
            }
            .padding(.vertical, 6).padding(.horizontal, 8)
            .background(hover ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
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
            SIcon(icon).frame(width: 30, height: 28)
                .background(hover ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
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
