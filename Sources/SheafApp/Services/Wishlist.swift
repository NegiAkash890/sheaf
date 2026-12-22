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
            VStack(alignment: .leading, spacing: 0) {
                BlockTitle(title: "You asked Sheaf to find").padding(.bottom, Gap.small)
                ForEach(state.wishResults) { w in
                    Rule()
                    Button { state.openWish(w) } label: {
                        HStack(spacing: Gap.item) {
                            if let n = w.fileName { PageIcon(ext: (n as NSString).pathExtension, size: 24) } else { SheafIcons.sized("questionmark.circle", 19).foregroundStyle(.secondary).frame(width: 24) }
                            Text(w.query).font(.lineStrong).foregroundStyle(Theme.ink)
                            Text(w.fileName ?? "No clear match yet").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            if w.count > 1 { Text("+\(w.count - 1) more").font(.note).foregroundStyle(.secondary) }
                        }
                        .font(.line).frame(height: 40).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
