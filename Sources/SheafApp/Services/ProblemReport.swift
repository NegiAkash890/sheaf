import SwiftUI
import AppKit
import SheafCore

/// "Report a Problem": builds a GitHub issue from what the person writes, plus basic facts about the
/// app and Mac and, if Sheaf crashed, the crash report. Nothing is sent from Sheaf: the issue opens in
/// the browser for the person to read, edit and submit. Home folder paths and the user name are
/// blanked out, and no file names or file contents are included.
@MainActor
enum ProblemReport {
    static let repo = "https://github.com/NegiAkash890/sheaf"

    static var version: String {
        let i = Bundle.main.infoDictionary
        return "\(i?["CFBundleShortVersionString"] as? String ?? "dev") (\(i?["CFBundleVersion"] as? String ?? "?"))"
    }
    static var macModel: String {
        var size = 0; sysctlbyname("hw.model", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1)); sysctlbyname("hw.model", &buf, &size, nil, 0)
        return String(cString: buf)
    }

    /// Sheaf crash reports macOS has written, newest first.
    static func crashReports() -> [URL] {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return items.filter { let n = $0.lastPathComponent; return n.hasPrefix("Sheaf") && (n.hasSuffix(".ips") || n.hasSuffix(".crash")) }
            .sorted { modified($0) > modified($1) }
    }
    static func modified(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }

    /// A crash newer than the last one the person saw (or dismissed), if any.
    static func newCrash() -> URL? {
        guard let c = crashReports().first else { return nil }
        let seen = UserDefaults.standard.double(forKey: "lastSeenCrash")
        return modified(c).timeIntervalSince1970 > seen + 1 ? c : nil
    }
    static func markSeen(_ u: URL?) {
        UserDefaults.standard.set((u.map(modified) ?? Date()).timeIntervalSince1970, forKey: "lastSeenCrash")
    }

    /// Replaces the home folder and user name everywhere, so no personal paths leave the Mac.
    static func redact(_ s: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path, user = NSUserName()
        return s.replacingOccurrences(of: home, with: "~").replacingOccurrences(of: user, with: "<user>")
    }

    /// The useful part of a crash report: the header and the crashed thread, at most ~80 lines.
    static func crashExcerpt(_ u: URL) -> String {
        guard let raw = try? String(contentsOf: u, encoding: .utf8) else { return "" }
        var lines = raw.components(separatedBy: "\n")
        if u.pathExtension == "ips", let i = lines.firstIndex(where: { $0.contains("\"exception\"") }) {
            lines = Array(lines[0..<min(lines.count, 2)]) + Array(lines[i..<min(lines.count, i + 40)])
        } else if let i = lines.firstIndex(where: { $0.contains("Crashed:") }) {
            lines = Array(lines.prefix(20)) + Array(lines[i..<min(lines.count, i + 45)])
        } else { lines = Array(lines.prefix(80)) }
        return redact(lines.joined(separator: "\n"))
    }

    static func body(what: String, state: AppState, crash: URL?) -> String {
        var b = "### What happened\n\(what.isEmpty ? "(please describe what you were doing)" : what)\n\n"
        b += "### About this Mac\n- Sheaf \(version)\n- macOS \(ProcessInfo.processInfo.operatingSystemVersionString)\n"
        b += "- \(macModel), \(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) GB memory\n"
        b += "- Search model: \(state.embedModel.isEmpty ? "none" : state.embedModel); namer: \(state.chatModel.isEmpty ? "none" : state.chatModel)\n"
        b += "- Library: \(state.files.count) files, \(state.clusters.count) collections\n"
        if let crash {
            b += "\n### Crash report (\(crash.lastPathComponent))\n```\n\(crashExcerpt(crash))\n```\n"
        }
        return redact(b)
    }

    /// Opens a prefilled issue. Very long reports go on the clipboard instead, with a note to paste them.
    static func openIssue(title: String, body: String) {
        var c = URLComponents(string: repo + "/issues/new")!
        var text = body
        if text.count > 6000 {
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(body, forType: .string)
            text = String(body.prefix(1500)) + "\n\n(The full report is on your clipboard: paste it here.)"
        }
        c.queryItems = [URLQueryItem(name: "title", value: title), URLQueryItem(name: "body", value: text), URLQueryItem(name: "labels", value: "bug")]
        if let u = c.url { NSWorkspace.shared.open(u) }
    }
}

struct ReportProblemSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    @State private var title = ""
    @State private var what = ""
    @State private var includeCrash = true
    let crash: URL?

    var preview: String { ProblemReport.body(what: what, state: state, crash: includeCrash ? crash : nil) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(crash != nil ? "Report the crash" : "Report a problem").font(.bigTitle).tracking(-0.3).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                    Text("This opens an issue on GitHub for you to read and submit. Nothing is sent from Sheaf. Your files, file names and folder paths are not included.")
                        .font(.line).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(Gap.panel)
                LookPicture(name: "sprig").frame(width: 120)
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: Gap.item) {
                SheafField(prompt: "Short title, like “Search freezes when I type”", text: $title, icon: nil)
                Text("What happened?").font(.lineStrong).foregroundStyle(Theme.ink).padding(.top, Gap.hair)
                TextEditor(text: $what).font(.line).scrollContentBackground(.hidden).padding(Gap.small).frame(height: 100)
                    .background(Theme.card).overlay(Rectangle().strokeBorder(Theme.hairline))
                if crash != nil { Toggle("Include the crash report (paths and user name blanked out)", isOn: $includeCrash).font(.line) }
                DisclosureGroup("See exactly what will be shared") {
                    ScrollView { Text(preview).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(Gap.small) }
                        .frame(height: 140).background(Theme.card).overlay(Rectangle().strokeBorder(Theme.hairline))
                }
                .font(.line)
            }
            .padding(.horizontal, Gap.panel).padding(.bottom, Gap.panel)
            HStack(spacing: Gap.small) {
                Button("Copy Report") {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(preview, forType: .string)
                }
                .buttonStyle(.sheafSecondary)
                Spacer()
                Button("Cancel", role: .cancel) { ProblemReport.markSeen(crash); dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.sheafSecondary)
                Button("Open on GitHub") {
                    ProblemReport.openIssue(title: title.isEmpty ? (crash != nil ? "Sheaf crashed" : "Problem report") : title, body: preview)
                    ProblemReport.markSeen(crash); dismiss()
                }
                .keyboardShortcut(.defaultAction).buttonStyle(.sheafPrimary)
            }
            .padding(.horizontal, Gap.panel).padding(.vertical, Gap.item).background(Theme.board)
        }
        .frame(width: 560)
        .background(Theme.page)
    }
}
