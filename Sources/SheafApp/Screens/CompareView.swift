import SwiftUI
import PDFKit
import QuickLookUI
import SheafCore

/// What a "compare side by side" sheet shows: the file Sheaf would number, and the one that already holds the name.
struct CompareItem: Identifiable {
    var id: Int64 { opID }
    var opID: Int64
    /// The other file's own move in the plan, when it is part of this plan. Nil when it is already in the destination folder.
    var rightOpID: Int64?
    var left: URL
    var leftPlace: String
    var right: URL
    var rightPlace: String
    var identical: Bool
}

enum CompareChoice { case left, right, both }

/// Two PDFs that scroll together, so the same place in each is always side by side.
final class ScrollLink {
    var enabled = true
    private var views: [PDFView] = []
    private var tokens: [NSObjectProtocol] = []
    private var busy = false

    deinit { tokens.forEach { NotificationCenter.default.removeObserver($0) } }

    static func scrollView(in view: NSView) -> NSScrollView? {
        if let s = view as? NSScrollView { return s }
        for v in view.subviews { if let s = scrollView(in: v) { return s } }
        return nil
    }

    func attach(_ pdf: PDFView) {
        views.append(pdf)
        DispatchQueue.main.async { [weak self, weak pdf] in
            guard let self, let pdf, let sv = Self.scrollView(in: pdf) else { return }
            sv.contentView.postsBoundsChangedNotifications = true
            let t = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: sv.contentView, queue: .main) { [weak self, weak pdf] _ in
                guard let self, let pdf, self.enabled, !self.busy else { return }
                self.follow(from: pdf)
            }
            self.tokens.append(t)
        }
    }

    private func fraction(_ sv: NSScrollView) -> CGFloat {
        guard let doc = sv.documentView else { return 0 }
        let room = doc.frame.height - sv.contentView.bounds.height
        return room > 1 ? (sv.contentView.bounds.origin.y - doc.frame.minY) / room : 0
    }

    private func follow(from source: PDFView) {
        guard let src = Self.scrollView(in: source) else { return }
        let f = fraction(src)
        busy = true
        for v in views where v !== source {
            guard let sv = Self.scrollView(in: v), let doc = sv.documentView else { continue }
            let room = doc.frame.height - sv.contentView.bounds.height
            guard room > 1 else { continue }
            sv.contentView.scroll(to: NSPoint(x: sv.contentView.bounds.origin.x, y: doc.frame.minY + f * room))
            sv.reflectScrolledClipView(sv.contentView)
        }
        busy = false
    }
}

/// A PDF you can scroll, page after page.
struct PDFPane: NSViewRepresentable {
    let url: URL
    let link: ScrollLink
    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.document = PDFDocument(url: url)
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.displaysPageBreaks = true
        link.attach(v)
        return v
    }
    func updateNSView(_ v: PDFView, context: Context) {}
}

/// Quick Look preview for everything that is not a PDF: images, text, Office files.
struct QuickLookPane: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> QLPreviewView {
        let v = QLPreviewView(frame: .zero, style: .normal)!
        v.autostarts = true
        v.previewItem = url as NSURL
        return v
    }
    func updateNSView(_ v: QLPreviewView, context: Context) {
        if (v.previewItem as? NSURL) != (url as NSURL) { v.previewItem = url as NSURL }
    }
    static func dismantleNSView(_ v: QLPreviewView, coordinator: ()) { v.close() }
}

/// "Which one do you want?" Two files next to each other. Pick one, or keep both.
struct CompareSheet: View {
    let item: CompareItem
    var onChoose: (CompareChoice) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var link = ScrollLink()
    @State private var together = true

    private var bothPDF: Bool { item.left.pathExtension.lowercased() == "pdf" && item.right.pathExtension.lowercased() == "pdf" }

    private func facts(_ url: URL) -> String {
        let a = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (a?[.size] as? Int64).map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? ""
        let when = (a?[.modificationDate] as? Date).map { $0.formatted(date: .abbreviated, time: .omitted) } ?? ""
        return [size, when].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func preview(_ url: URL) -> some View {
        Group {
            if url.pathExtension.lowercased() == "pdf" { PDFPane(url: url, link: link) } else { QuickLookPane(url: url) }
        }
        .overlay(Rectangle().stroke(Theme.hairline))
    }

    private func card(_ url: URL, place: String, button: String, prominent: Bool, choice: CompareChoice) -> some View {
        VStack(spacing: 10) {
            VStack(spacing: 2) {
                Text(url.lastPathComponent).font(.blockTitle).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                Text(facts(url)).font(.callout).foregroundStyle(.secondary)
                Text(place).font(.caption).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head)
            }
            preview(url).frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 14) {
                Button(button) { onChoose(choice); dismiss() }
                    .buttonStyle(prominent ? AnyButtonStyle(.sheafPrimary) : AnyButtonStyle(.sheafSecondary))
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.buttonStyle(.sheafLink).font(.lineStrong)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 3) {
                Text("Keep which one?").font(.bigTitle).tracking(-0.3).foregroundStyle(Theme.ink)
                Label(item.identical ? "Identical" : "Different",
                      systemImage: item.identical ? "checkmark.seal" : "exclamationmark.circle")
                    .font(.callout).foregroundStyle(item.identical ? Theme.accent : Theme.rustText)
            }
            HStack(alignment: .top, spacing: 18) {
                card(item.left, place: item.leftPlace, button: item.rightOpID == nil ? "Move This One" : "Keep This One", prominent: true, choice: .left)
                card(item.right, place: item.rightPlace, button: item.rightOpID == nil ? "Keep the One There" : "Keep This One", prominent: true, choice: item.rightOpID == nil ? .right : .right)
            }
            HStack {
                if bothPDF {
                    Toggle("Scroll together", isOn: $together).toggleStyle(.switch).controlSize(.small)
                        .onChange(of: together) { _, v in link.enabled = v }
                }
                Spacer()
                if item.rightOpID != nil { Button("Keep Both") { onChoose(.both); dismiss() }.buttonStyle(.sheafSecondary) }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.sheafSecondary)
            }
        }
        .padding(Gap.panel)
        .background(Theme.board)
        .frame(minWidth: 900, idealWidth: 1060, minHeight: 600, idealHeight: 700)
    }
}

/// Lets one button choose between two styles without duplicating the label.
struct AnyButtonStyle: ButtonStyle {
    private let make: (ButtonStyleConfiguration) -> AnyView
    init<S: ButtonStyle>(_ s: S) { make = { AnyView(s.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}
