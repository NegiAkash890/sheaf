#if PORTABLE
import Foundation
#if os(Windows)
import WinSDK
#endif

/// Reads PDFs with PDFium (Apache 2.0 and BSD), the reader in Chrome. The library lies beside the program and is opened when the first PDF
/// comes along, so nothing has to be there to build Sheaf. PDFium does one thing at a time: a lock sees to that.
enum PDFium {
    private typealias P = UnsafeMutableRawPointer
    private struct Calls {
        let start: @convention(c) () -> Void
        let open: @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>?) -> P?
        let close: @convention(c) (P) -> Void
        let count: @convention(c) (P) -> Int32
        let page: @convention(c) (P, Int32) -> P?
        let closePage: @convention(c) (P) -> Void
        let words: @convention(c) (P) -> P?
        let closeWords: @convention(c) (P) -> Void
        let letters: @convention(c) (P) -> Int32
        let get: @convention(c) (P, Int32, Int32, UnsafeMutablePointer<UInt16>) -> Int32
        let wide: @convention(c) (P) -> Float, high: @convention(c) (P) -> Float
        let sheet: @convention(c) (Int32, Int32, Int32) -> P?
        let fill: @convention(c) (P, Int32, Int32, Int32, Int32, CUnsignedLong) -> Void
        let draw: @convention(c) (P, P, Int32, Int32, Int32, Int32, Int32, Int32) -> Void
        let pixels: @convention(c) (P) -> P?
        let step: @convention(c) (P) -> Int32
        let closeSheet: @convention(c) (P) -> Void
    }
    #if os(Windows)
    static let file = "pdfium.dll"
    #elseif os(macOS)
    static let file = "libpdfium.dylib"
    #else
    static let file = "libpdfium.so"
    #endif
    private static let lock = NSRecursiveLock()
    private static let calls: Calls? = {
        let beside = [ProcessInfo.processInfo.environment["SHEAF_PDFIUM"], Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent(file).path,
                      WordReader.shared?.folder.appendingPathComponent(file).path].compactMap { $0 }
        guard let path = beside.first(where: { FileManager.default.fileExists(atPath: $0) }) else { return nil }
        #if os(Windows)
        guard let lib = path.replacingOccurrences(of: "/", with: "\\").withCString(encodedAs: UTF16.self, { LoadLibraryW($0) }) else { return nil }
        func find<T>(_ n: String, _: T.Type) -> T? { GetProcAddress(lib, n).map { unsafeBitCast($0, to: T.self) } }
        #else
        guard let lib = dlopen(path, RTLD_NOW | RTLD_LOCAL) else { return nil }
        func find<T>(_ n: String, _: T.Type) -> T? { dlsym(lib, n).map { unsafeBitCast($0, to: T.self) } }
        #endif
        guard let start = find("FPDF_InitLibrary", (@convention(c) () -> Void).self),
              let open = find("FPDF_LoadDocument", (@convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>?) -> P?).self),
              let close = find("FPDF_CloseDocument", (@convention(c) (P) -> Void).self),
              let count = find("FPDF_GetPageCount", (@convention(c) (P) -> Int32).self),
              let page = find("FPDF_LoadPage", (@convention(c) (P, Int32) -> P?).self),
              let closePage = find("FPDF_ClosePage", (@convention(c) (P) -> Void).self),
              let words = find("FPDFText_LoadPage", (@convention(c) (P) -> P?).self),
              let closeWords = find("FPDFText_ClosePage", (@convention(c) (P) -> Void).self),
              let letters = find("FPDFText_CountChars", (@convention(c) (P) -> Int32).self),
              let get = find("FPDFText_GetText", (@convention(c) (P, Int32, Int32, UnsafeMutablePointer<UInt16>) -> Int32).self),
              let wide = find("FPDF_GetPageWidthF", (@convention(c) (P) -> Float).self),
              let high = find("FPDF_GetPageHeightF", (@convention(c) (P) -> Float).self),
              let sheet = find("FPDFBitmap_Create", (@convention(c) (Int32, Int32, Int32) -> P?).self),
              let fill = find("FPDFBitmap_FillRect", (@convention(c) (P, Int32, Int32, Int32, Int32, CUnsignedLong) -> Void).self),
              let draw = find("FPDF_RenderPageBitmap", (@convention(c) (P, P, Int32, Int32, Int32, Int32, Int32, Int32) -> Void).self),
              let pixels = find("FPDFBitmap_GetBuffer", (@convention(c) (P) -> P?).self),
              let step = find("FPDFBitmap_GetStride", (@convention(c) (P) -> Int32).self),
              let closeSheet = find("FPDFBitmap_Destroy", (@convention(c) (P) -> Void).self) else { return nil }
        start()
        return Calls(start: start, open: open, close: close, count: count, page: page, closePage: closePage, words: words, closeWords: closeWords, letters: letters, get: get,
                     wide: wide, high: high, sheet: sheet, fill: fill, draw: draw, pixels: pixels, step: step, closeSheet: closeSheet)
    }()
    static var isHere: Bool { lock.withLock { calls != nil } }

    final class Document {
        private let c: Calls, d: P
        let pages: Int
        init?(_ path: String) {
            let got = lock.withLock { () -> (Calls, P, Int)? in
                guard let c = calls, let d = c.open(path, nil) else { return nil }
                return (c, d, Int(c.count(d)))
            }
            guard let got else { return nil }
            c = got.0; d = got.1; pages = got.2
        }
        deinit { lock.withLock { c.close(d) } }

        /// The words of a page, counted from 0.
        func text(_ i: Int) -> String {
            lock.lock(); defer { lock.unlock() }
            guard let p = c.page(d, Int32(i)) else { return "" }
            defer { c.closePage(p) }
            guard let w = c.words(p) else { return "" }
            defer { c.closeWords(w) }
            let n = c.letters(w)
            guard n > 0 else { return "" }
            var room = [UInt16](repeating: 0, count: Int(n) + 1)
            let got = Int(c.get(w, 0, n, &room))
            // It marks a word that is broken over two lines with a letter that is not one.
            return String(decoding: room.prefix(max(0, got - 1)).filter { $0 != 0xFFFE && $0 != 0x02 && $0 != 0x0D }, as: UTF16.self)
        }

        /// The page as a picture, four bytes a pixel (blue, green, red, nothing). A copy, so that nobody waits for PDFium while it is read.
        func draw(_ i: Int, longest: Float) -> (pixels: Data, width: Int, height: Int, step: Int)? {
            lock.lock(); defer { lock.unlock() }
            guard let p = c.page(d, Int32(i)) else { return nil }
            defer { c.closePage(p) }
            let w = c.wide(p), h = c.high(p), by = longest / max(w, h, 1), pw = Int32(w * by), ph = Int32(h * by)
            guard pw > 0, ph > 0, let s = c.sheet(pw, ph, 0) else { return nil }
            defer { c.closeSheet(s) }
            c.fill(s, 0, 0, pw, ph, 0xFFFFFFFF)
            c.draw(s, p, 0, 0, pw, ph, 0, 1)
            let step = Int(c.step(s))
            return c.pixels(s).flatMap { step > 0 ? (Data(bytes: $0, count: step * Int(ph)), Int(pw), Int(ph), step) : nil }
        }
    }
}
#endif
