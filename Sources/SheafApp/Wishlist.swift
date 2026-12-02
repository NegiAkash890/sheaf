import SwiftUI
import UserNotifications
import SheafCore

/// Local notifications only. Nothing here talks to a server.
enum Notifier {
    private static var available: Bool { Bundle.main.bundlePath.hasSuffix(".app") }

    static func requestAuthorization() {
        guard available else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post(title: String, body: String) {
        guard available else { return }
        let c = UNUserNotificationCenter.current()
        c.getNotificationSettings { s in
            guard s.authorizationStatus == .authorized || s.authorizationStatus == .provisional else { return }
            let m = UNMutableNotificationContent()
            m.title = title; m.body = body
            c.add(UNNotificationRequest(identifier: UUID().uuidString, content: m, trigger: nil))
        }
    }
}

struct WishResult: Identifiable, Equatable {
    var id: String { query }
    let query: String
    let fileName: String?
    let count: Int
}

extension AppState {
    /// Searches for the things the person said they look for most, once the files are read.
    func runWishes(notify: Bool) {
        let list = wishes.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !list.isEmpty, modelsReady, !wishesRunning else { return }
        wishesRunning = true
        let store = self.store, ai = self.ai
        Task {
            let results = await Task.detached { () -> [WishResult] in
                let engine = SemanticSearch(store: store, ai: ai)
                var out: [WishResult] = []
                for q in list {
                    let strong = ((try? await engine.search(q, limit: 20)) ?? []).filter { !$0.weak }
                    out.append(WishResult(query: q, fileName: strong.first?.file.name, count: strong.count))
                }
                return out
            }.value
            wishResults = results
            wishesRunning = false
            if notify { announceReady() }
        }
    }

    /// Called when reading finishes. Tells the person once, and only when Sheaf is in the background.
    func finishedReading() {
        // Libraries indexed before full text was kept get it now, in the background (no model needed).
        readAhead()
        guard !cancelFlag, files.contains(where: { $0.status == .indexed }) else { return }
        if watchedNew > 0 {
            let n = watchedNew; watchedNew = 0
            if !NSApp.isActive { Notifier.post(title: "New files ready to sort", body: "\(n) new \(n == 1 ? "file was" : "files were") read. Open Sheaf to organise \(n == 1 ? "it" : "them").") }
        }
        let first = UserDefaults.standard.bool(forKey: "readyNotified") == false
        if wishes.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { runWishes(notify: first) }
        else if first { announceReady() }
    }

    private func announceReady() {
        guard !UserDefaults.standard.bool(forKey: "readyNotified") else { return }
        UserDefaults.standard.set(true, forKey: "readyNotified")
        guard !NSApp.isActive else { return }
        let found = wishResults.filter { $0.fileName != nil }
        if let f = found.first {
            let more = found.count > 1 ? " and \(found.count - 1) more" : ""
            Notifier.post(title: "Sheaf found what you were looking for", body: "“\(f.query)”: \(f.fileName ?? "")\(more)")
        } else {
            Notifier.post(title: "Sheaf has read your files", body: "\(clusters.count) collections are ready to look at.")
        }
    }

    func openWish(_ w: WishResult) {
        query = w.query; runSearch(); section = .search
    }
}

/// What the person asked Sheaf to find, and what it found.
struct WishlistCard: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        if !state.wishResults.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("You asked Sheaf to find").font(.headline).foregroundStyle(Theme.ink)
                ForEach(state.wishResults) { w in
                    Button { state.openWish(w) } label: {
                        HStack(spacing: 8) {
                            SIcon(w.fileName == nil ? "questionmark.circle" : "checkmark.circle.fill")
                                .foregroundStyle(w.fileName == nil ? Color.secondary : Color.green)
                            Text(w.query).fontWeight(.medium)
                            SIcon("arrow.right").font(.caption).foregroundStyle(.tertiary)
                            Text(w.fileName ?? "No clear match yet").foregroundStyle(w.fileName == nil ? .secondary : .primary)
                                .lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            if w.count > 1 { Text("+\(w.count - 1) more").font(.caption).foregroundStyle(.secondary) }
                        }
                        .font(.callout)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .sheafCard()
        }
    }
}

/// Onboarding step: up to three things the person looks for often.
struct WishesStep: View {
    @Binding var draft: [String]
    static let ideas = ["passport", "resume", "rent agreement", "bank statement", "insurance policy", "tax return"]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("What do you look for most?").font(.title2.weight(.semibold))
                Text("Add up to three. Sheaf tells you when it finds them.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { i in
                    TextField(i == 0 ? "For example: passport" : "Another one (optional)", text: $draft[i])
                        .textFieldStyle(.roundedBorder)
                }
            }
            Text("Or tap one").font(.caption).foregroundStyle(.secondary)
            FlowLayout(spacing: 6) {
                ForEach(Self.ideas, id: \.self) { idea in
                    let used = draft.contains(idea)
                    Button { if !used, let i = draft.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).isEmpty }) { draft[i] = idea } } label: {
                        Text(idea).font(.callout)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Capsule().fill(used ? Theme.accent.opacity(0.18) : Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// Records a new global shortcut: press Record, then the keys. Needs at least one of ⌃ ⌥ ⌘ so ordinary typing is never captured.
struct ShortcutRecorder: View {
    @EnvironmentObject var state: AppState
    @State private var recording = false
    @State private var monitor: Any?
    @State private var message: String?

    static func keyName(_ e: NSEvent) -> String? {
        let special: [UInt16: String] = [49: "Space", 36: "Return", 48: "Tab", 51: "Delete", 123: "←", 124: "→", 125: "↓", 126: "↑",
                                         122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]
        if let n = special[e.keyCode] { return n }
        return e.charactersIgnoringModifiers?.uppercased().filter { !$0.isWhitespace }.prefix(1).description
    }

    func stop() { if let m = monitor { NSEvent.removeMonitor(m) }; monitor = nil; recording = false }

    func start() {
        message = nil; recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop(); return nil }                          // Escape cancels
            let f = e.modifierFlags.intersection([.command, .option, .control, .shift])
            guard f.contains(.command) || f.contains(.option) || f.contains(.control), let name = Self.keyName(e) else { return nil }
            var mods = 0, label = ""
            if f.contains(.control) { mods |= 4096; label += "⌃" }
            if f.contains(.option) { mods |= 2048; label += "⌥" }
            if f.contains(.shift) { mods |= 512; label += "⇧" }
            if f.contains(.command) { mods |= 256; label += "⌘" }
            stop()
            if state.setQuickShortcut(code: Int(e.keyCode), mods: mods, label: label + name) { message = nil }
            else { message = "\(label + name) is already used by another app. The old shortcut is kept." }
            return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Shortcut")
                Spacer()
                Text(recording ? "Press the new keys" : state.quickShortcutLabel)
                    .font(.system(.callout, design: .rounded).weight(.medium))
                    .padding(.horizontal, 10).padding(.vertical, 3)
                    .background(Capsule().fill(recording ? Theme.accent.opacity(0.18) : Color.primary.opacity(0.07)))
                Button(recording ? "Cancel" : "Change") { recording ? stop() : start() }.buttonStyle(.sheafSecondary).controlSize(.small)
                if state.quickShortcutLabel != "⌃⌥Space" && !recording { Button("Reset") { state.resetQuickShortcut() }.buttonStyle(.sheafLink) }
            }
            if let m = message ?? (state.shortcutTaken ? "Another app already uses \(state.quickShortcutLabel), so it does not work. Choose a different one." : nil) {
                Text(m).font(.caption).foregroundStyle(.orange)
            }
        }
        .onDisappear { stop() }
    }
}
