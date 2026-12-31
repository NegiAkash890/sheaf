import SwiftUI
import AppKit
import SheafCore

/// A ready-read library of invented files (Riya's messy Downloads), shipped inside the app. Each time it
/// opens, a fresh copy goes to Application Support/Sheaf/Sample, so anything done to it (merging
/// collections, moving files into folders) is real but harmless, and gone next time.
enum SampleLibrary {
    /// The shipped copy: Resources/Sample in the app, or SHEAF_SAMPLE_DIR when run from a build folder.
    static var source: URL? {
        if let d = ProcessInfo.processInfo.environment["SHEAF_SAMPLE_DIR"] { return URL(fileURLWithPath: d) }
        return Bundle.main.url(forResource: "Sample", withExtension: nil)
    }
    static var available: Bool { source.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent("sample.sqlite").path) } ?? false }

    /// Copies the sample library into place and points its records at the copied files. Returns the
    /// database path to open. `place` is a folder of its own for the pictures drawn by LookBook.
    static func prepare(in place: URL? = nil) -> String {
        let fm = FileManager.default
        let base = place ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Sheaf/Sample", isDirectory: true)
        // Each opening gets its own folder. Reusing one folder broke when an earlier window still had the
        // old library open: the folder could not be cleared, the copy failed, and an empty library opened.
        // Earlier sessions' folders are removed first, as far as they can be.
        // Only those: a folder called "s-" and a number, with the demo's own library in it.
        for old in (try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent.range(of: "^s-[0-9]+$", options: .regularExpression) != nil && fm.fileExists(atPath: old.appendingPathComponent("sample.sqlite").path) {
            try? fm.removeItem(at: old)
        }
        let dest = base.appendingPathComponent("s-\(Int(Date().timeIntervalSince1970 * 1000))", isDirectory: true)
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        guard let src = source, (try? fm.copyItem(at: src, to: dest)) != nil,
              fm.fileExists(atPath: dest.appendingPathComponent("sample.sqlite").path) else {
            return base.appendingPathComponent("missing.sqlite").path   // empty library: the guide says so
        }
        let db = dest.appendingPathComponent("sample.sqlite").path
        if let store = try? Store(path: db), let old = store.setting("sampleRoot") {
            // The folder shows as "Downloads", what it stands for; the window title alone says it is a demo.
            let shown = dest.appendingPathComponent("Downloads")
            try? fm.moveItem(at: dest.appendingPathComponent("Sample Files"), to: shown)
            let new = shown.path
            for t in ["files", "roots"] {
                _ = try? store.db.run("UPDATE \(t) SET path = ? || substr(path, ?) WHERE path LIKE ? ESCAPE '\\'",
                                      [.text(new), .int(Int64(old.count + 1)), .text(old.replacingOccurrences(of: "%", with: "\\%") + "%")])
            }
            store.setSetting("sampleRoot", new)
            // Copies can carry new modification dates; record the ones on disk so nothing looks changed
            // and the sample never asks to be read again.
            for r in (try? store.db.query("SELECT id, path, size FROM files")) ?? [] {
                // Installers ship empty to keep Sheaf small; give them back their size as sparse files,
                // which take no disk space.
                if let p = r["path"].string, let size = r["size"].int, size > 0,
                   (try? fm.attributesOfItem(atPath: p))?[.size] as? Int64 == 0,
                   let h = FileHandle(forWritingAtPath: p) {
                    try? h.truncate(atOffset: UInt64(size)); try? h.close()
                }
                guard let id = r["id"].int, let p = r["path"].string,
                      let m = (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date else { continue }
                _ = try? store.db.run("UPDATE files SET mtime=?, read_mtime=? WHERE id=?", [.double(m.timeIntervalSince1970), .double(m.timeIntervalSince1970), .int(id)])
            }
        }
        return db
    }
}

/// The sample window: the real Sheaf screens on the sample library, with a guide card.
struct SampleWindow: View {
    // The window scene can outlive a close; a new session id on reopening builds a fresh sample library,
    // as the guide promises ("Resets when you close this window").
    @State private var session = UUID()
    @State private var closed = false
    var body: some View {
        SampleSession()
            .id(session)
            .onAppear { if closed { session = UUID(); closed = false } }
            .onDisappear { closed = true }
    }
}

private struct SampleSession: View {
    @StateObject private var sample = AppState(sample: true)
    var body: some View {
        RootView()
            .environmentObject(sample)
            .navigationSubtitle("Demo")
            .overlay(alignment: .bottomLeading) { SampleGuide().environmentObject(sample).padding(16) }
            .frame(minWidth: 1120, minHeight: 680)
            .focusEffectDisabled()
    }
}

/// Step-by-step: each step says what to try and has a button that takes you there.
struct SampleGuide: View {
    @EnvironmentObject var state: AppState
    @AppStorage("sampleGuideStep") private var step = 0
    @State private var folded = false

    struct Step { let title: String; let text: String; let action: String?; let go: (AppState) -> Void }
    static let steps: [Step] = [
        Step(title: "A messy folder, read", text: "62 files with names like Scan 14.pdf and IMG_0101.jpg. Sheaf read every one on this Mac and found what belongs together.",
             action: "Show the Overview") { $0.section = .overview },
        Step(title: "Search by meaning", text: "No need to remember a file name. Ask in your own words: try “the flat rent agreement” or “photo of a bird”.",
             action: "Search “rent agreement”") { s in s.query = "rent agreement"; s.runSearch(); s.section = .search },
        Step(title: "People, places, things", text: "Sheaf finds names inside files. Click one and see every file that mentions it.",
             action: "Open the Overview Names") { $0.section = .overview },
        Step(title: "Collections", text: "Files grouped by what they are about. Drag one collection onto another to merge them, or a file onto a collection to move it. Undo is always one click away.",
             action: "Open Collections") { $0.section = .groups },
        Step(title: "The map", text: "Every file and how it connects. Click a book to see what it is tied to, a file to see what relates to it. Back or Esc goes up.",
             action: "Open the Graph") { $0.graphPath = []; $0.section = .graph },
        Step(title: "Make it real", text: "Organise turns collections into folders. Go ahead: move them, then press Undo and watch everything go back.",
             action: "Open Organise") { $0.section = .organise },
        Step(title: "That's Sheaf", text: "Your own files are being read in the main window. Everything you tried here works there the same way.",
             action: nil) { _ in },
    ]

    var body: some View {
        let i = min(step, Self.steps.count - 1), s = Self.steps[i]
        // Built like the progress card ("Working on this Mac"): same material, corners, outline and shadow,
        // a list of steps with dots, and the fold button in the corner.
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Tour").font(.lineStrong)
                Spacer()
                Button { withAnimation(.easeOut(duration: 0.2)) { folded.toggle() } } label: {
                    SIcon(folded ? "chevron.up" : "minus").font(.system(size: 14, weight: .semibold))
                        .frame(width: 26, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Theme.soft).help(folded ? "Show the tour" : "Fold the tour away")
            }
            if folded {
                Text("\(i + 1) of \(Self.steps.count) · \(s.title)").font(.note).foregroundStyle(Theme.soft)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(Self.steps.enumerated()), id: \.offset) { j, st in
                        Button { step = j; st.go(state) } label: {
                            HStack(spacing: 8) {
                                Circle().fill(j < i ? Theme.sage : (j == i ? Theme.accent : Color.secondary.opacity(0.3))).frame(width: 7, height: 7)
                                Text(st.title).font(.callout.weight(j == i ? .semibold : .regular))
                                    .foregroundStyle(j == i ? Color.primary : Theme.soft)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text(s.text).font(.note).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if let a = s.action { Button(a) { s.go(state) }.buttonStyle(.sheafLink).font(.note) }
                    Spacer()
                    if i > 0 { Button("Back") { step = i - 1; Self.steps[i - 1].go(state) }.controlSize(.small) }
                    if i < Self.steps.count - 1 {
                        Button("Next") { step = i + 1; Self.steps[i + 1].go(state) }.controlSize(.small).keyboardShortcut(.defaultAction)
                    } else {
                        Button("Close") { step = 0; NSApp.keyWindow?.close() }.controlSize(.small).keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 290)
        .background(RoundedRectangle(cornerRadius: 5).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.hairline))
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
        .onAppear { if !SampleLibrary.available { step = 0 } }
    }
}

/// Opens the sample window from anywhere (menus, the progress card, setup).
struct OpenSampleButton: View {
    @Environment(\.openWindow) private var openWindow
    var title = "Interactive Demo"
    var underline = true
    var body: some View {
        Button { openWindow(id: "sample") } label: { Text(title).underline(underline) }.disabled(!SampleLibrary.available)
    }
}
