import SwiftUI
import PDFKit
import SheafCore

/// A PDF opened at the page a search matched.
struct PDFJump: Identifiable {
    let id = UUID()
    let path: String
    let page: Int
    let terms: [String]
}

/// Shows a PDF at the matching page with the searched words highlighted, so the answer is on screen
/// at once instead of on page 1. Read-only: the file is never changed.
struct PDFJumpView: View {
    let jump: PDFJump
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            DocumentBar {
                FileIcon(path: jump.path, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text((jump.path as NSString).lastPathComponent).font(.system(size: 16, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text("Page \(jump.page)").font(.note).foregroundStyle(Theme.onInk)
                }
                Spacer(minLength: Gap.small)
                Button("Open in Preview") { NSWorkspace.shared.open(URL(fileURLWithPath: jump.path)) }.buttonStyle(.sheafInk)
                Button("Done") { dismiss() }.buttonStyle(.sheafLight).keyboardShortcut(.defaultAction)
            }
            PDFPageView(jump: jump)
        }
        .frame(minWidth: 620, idealWidth: 760, minHeight: 600, idealHeight: 840)
    }
}

struct PDFPageView: NSViewRepresentable {
    let jump: PDFJump

    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.displaysPageBreaks = true
        v.backgroundColor = NSColor(Theme.board)
        guard let doc = PDFDocument(url: URL(fileURLWithPath: jump.path)) else { return v }
        v.document = doc
        guard let page = doc.page(at: max(0, min(doc.pageCount - 1, jump.page - 1))) else { return v }
        let marks = PDFPageView.matches(on: page, terms: jump.terms)
        v.highlightedSelections = marks
        DispatchQueue.main.async {
            v.go(to: page)
            if let first = marks.first { v.go(to: first) }
        }
        return v
    }

    func updateNSView(_ v: PDFView, context: Context) {}

    /// Every place on the page where a searched word or phrase appears (scans have no text, so none).
    static func matches(on page: PDFPage, terms: [String]) -> [PDFSelection] {
        let text = (page.string ?? "") as NSString
        guard text.length > 0 else { return [] }
        var out: [PDFSelection] = []
        for t in terms where t.count >= 2 {
            var from = 0
            while from < text.length, out.count < 60 {
                let r = text.range(of: t, options: [.caseInsensitive, .diacriticInsensitive], range: NSRange(location: from, length: text.length - from))
                if r.location == NSNotFound { break }
                if let sel = page.selection(for: r) {
                    sel.color = NSColor.systemYellow.withAlphaComponent(0.5)
                    out.append(sel)
                }
                from = r.location + max(r.length, 1)
            }
        }
        return out
    }
}

/// How far reading ahead has got while the models download.
struct ReadAheadLine: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        if let p = state.readAheadProgress, p.total > 0 {
            HStack(spacing: 8) {
                ProgressView(value: Double(p.done), total: Double(p.total)).progressViewStyle(.sheafBar).frame(width: 120)
                Text("Making words searchable: \(p.done) of \(p.total) files")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }
}
