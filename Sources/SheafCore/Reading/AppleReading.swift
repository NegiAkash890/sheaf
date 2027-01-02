#if !PORTABLE
import Foundation
import PDFKit
import AppKit
import Vision
import CoreML
import UniformTypeIdentifiers

extension FileForm {
    /// By its uniform type. That only decides how a file is read; it plays no part in how files are organised.
    static func of(path: String, uti: String?) -> FileForm {
        let ext = (path as NSString).pathExtension, type = uti.flatMap { UTType($0) } ?? UTType(filenameExtension: ext) ?? .data
        // Without Launch Services a PDF can have only a dynamic type. PDFKit still validates the document before reading its pages.
        if type.conforms(to: .pdf) || ((type.isDynamic || type == .data) && ext.lowercased() == "pdf") { return .pdf }
        switch type.identifier {
        case "org.openxmlformats.wordprocessingml.document": return .word
        case "org.openxmlformats.presentationml.presentation": return .slides
        case "org.openxmlformats.spreadsheetml.sheet": return .sheets
        case "com.microsoft.word.doc", "org.oasis-open.opendocument.text": return .rich
        default: break
        }
        if type.conforms(to: .rtf) || type.conforms(to: .rtfd) { return .rich }
        if type.conforms(to: .html) { return .html }
        if type.conforms(to: .text) || type.conforms(to: .json) || type.conforms(to: .xml) || type.conforms(to: .yaml) || type.conforms(to: .propertyList) { return .text }
        return type.conforms(to: .image) ? .image : .other
    }
}

/// What macOS reads for Sheaf: PDFs, old Word files, and the words and things in pictures.
extension TextExtractor {
    static var readsPDF: Bool { true }
    /// Text of each page, in order (page 1 first). Pages without text stay as empty entries so numbering holds.
    static func pdf(_ url: URL) -> [String]? {
        guard let doc = PDFDocument(url: url) else { return nil }
        var out: [String] = []
        var total = 0
        for i in 0..<min(doc.pageCount, maxPages) {
            let s = doc.page(at: i)?.string ?? ""
            out.append(s); total += s.count
            if total > maxFullChars { break }
        }
        // Little or no text layer: a scan or a photo saved as PDF, perhaps with a stamp or a page number typed on it.
        // Render the first pages and read them.
        guard mostlyScanned(out) else { return out }
        var scanned: [String] = []
        for i in 0..<min(doc.pageCount, 4) {
            let typed = i < out.count ? out[i] : ""
            guard typed.count < 150, let page = doc.page(at: i) else { scanned.append(typed); continue }
            let box = page.bounds(for: .mediaBox)
            let scale = 1700 / max(box.width, box.height, 1)
            let image = page.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale), for: .mediaBox)
            if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil), let t = recognise(cg), t.count > typed.count { scanned.append(t) } else { scanned.append(typed) }
        }
        return scanned.joined().isEmpty ? out : scanned + out.dropFirst(scanned.count)
    }

    /// One at a time: macOS does not promise that its document readers can work side by side.
    private static let documents = NSLock()
    static func attributed(_ url: URL) -> String? {
        documents.lock(); defer { documents.unlock() }
        return (try? NSAttributedString(url: url, options: [:], documentAttributes: nil))?.string
    }

    /// A small JPEG copy of an image, held in memory only, for the vision model to look at.
    public static func smallJPEG(path: String, maxSide: Int = 448) -> Data? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxSide,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return NSBitmapImageRep(cgImage: img).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
    }

    /// What a photo shows, as Apple's on-device image classifier names it ("beach", "cake", "dog").
    /// Takes a fraction of a second and needs no model download.
    public static func imageLabels(path: String, max: Int = 8) -> String {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return "" }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 512,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return "" }
        let req = VNClassifyImageRequest()
        // Runs on the CPU (about 0.1 s a photo). The default GPU / Neural Engine path failed to load
        // its model on the development Mac (macOS 26, "Building espresso plan"), returning nothing.
        if let stages = try? req.supportedComputeStageDevices {
            for (stage, devices) in stages {
                if let cpu = devices.first(where: { if case .cpu = $0 { return true } else { return false } }) { req.setComputeDevice(cpu, for: stage) }
            }
        }
        do { try VNImageRequestHandler(cgImage: img, options: [:]).perform([req]) } catch { return "" }
        return (req.results ?? []).filter { $0.confidence >= 0.15 }.sorted { $0.confidence > $1.confidence }.prefix(max)
            .map { $0.identifier.replacingOccurrences(of: "_", with: " ") }.joined(separator: ", ")
    }

    static func ocr(_ url: URL) -> String? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 1800,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return recognise(img)
    }

    /// On-device text recognition for one image.
    static func recognise(_ img: CGImage) -> String? {
        // The fast recogniser takes well under a second per image. The "accurate" one was
        // measured failing after a 30-second stall on the development Mac (macOS 26.4), which
        // made every image cost half a minute and yield nothing, so it is not used.
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .fast
        req.usesLanguageCorrection = false
        do { try VNImageRequestHandler(cgImage: img, options: [:]).perform([req]) } catch { return nil }
        return (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}
#endif
