# Plan: Sheaf on Linux and Windows

Status: plan only. Nothing here is built yet.

## Where the code stands today

| Layer | Portable as is? | What ties it to macOS |
|---|---|---|
| Storage (SQLite), vector maths, relationships, grouping, planning, file operations, journal and rollback | Mostly | `Accelerate` for dot products (trivial to replace), `rmdir`/POSIX calls (fine on Linux, need Win32 equivalents) |
| Model client (Ollama over loopback HTTP) | Yes | Ollama itself runs on Linux and Windows |
| Scanner | Mostly | `URLResourceKey`, uniform type identifiers |
| Text extraction | No | PDFKit (PDF), Vision (OCR), AppKit (Word/RTF) |
| Names in text | No | Apple NaturalLanguage |
| Folder watcher | No | FSEvents |
| App window, menu bar icon | No | SwiftUI and AppKit |
| Updater, packaging | No | Sparkle, `.app` and DMG |

So roughly the lower half of the app is portable logic and the upper half is Apple frameworks.

## The decision that shapes everything: one core, how many interfaces?

**Option A. Keep Swift for the core, add a second interface.** Swift compiles on Linux and Windows, so `SheafCore` can be made cross-platform by putting the Apple-only pieces behind small protocols. The macOS app keeps SwiftUI. Linux and Windows get one shared interface built with a cross-platform toolkit (Tauri or Flutter) that talks to the core through the existing command-line twin running as a local service.
- For: least rewriting, the Mac app stays fully native, the tested core is reused.
- Against: two interface codebases to keep in step; Swift on Windows works but has a smaller ecosystem and rougher tooling.

**Option B. Rewrite the core in Rust and use Tauri everywhere.** One codebase for all three systems, including the Mac.
- For: one interface, one core, strong libraries for PDF, OCR and file watching on every platform.
- Against: a full rewrite of working, tested code, and the Mac app stops being native SwiftUI (no real menu bar panel behaviour, different look).

**Recommendation: Option A.** The core is where the risk is (file safety, rollback) and it is already tested; rewriting it buys little. Revisit B only if maintaining two interfaces proves heavier than expected.

## Replacements for the Apple-only parts

| Need | macOS today | Linux and Windows |
|---|---|---|
| PDF text | PDFKit | PDFium, or Poppler's `pdftotext` |
| OCR | Vision | Tesseract (Apache 2.0). Windows also has a built-in OCR API |
| Word, RTF, HTML | AppKit | Unzip-and-parse for `.docx`; a small RTF/HTML stripper |
| Names in text | NaturalLanguage | The reasoning model (already supported) or a small ONNX NER model |
| File type | Uniform type identifiers | Content sniffing (magic bytes) plus MIME tables |
| Folder watching | FSEvents | inotify on Linux, `ReadDirectoryChangesW` on Windows |
| Vector maths | Accelerate | Plain Swift loops, or BLAS where available |
| Updates | Sparkle | WinSparkle on Windows; package managers or AppImage update on Linux |
| Packaging | DMG | MSI or MSIX on Windows; AppImage and `.deb` on Linux |
| System tray | Menu bar extra | Tray icon via the interface toolkit |

## Behaviour that differs by system and needs its own tests

- **Paths and names.** Windows forbids more characters and names (`CON`, `NUL`, trailing dots), has a 260-character default path limit and uses `\`. The name sanitiser and the "stay inside the folder" check need Windows rules and tests.
- **Case sensitivity.** Linux is case-sensitive, Windows and default macOS are not. Collision checks must follow the actual volume.
- **Moves.** A rename across drives is a copy-and-delete on Windows. The journal must record and undo that correctly, or refuse cross-drive moves as it does today.
- **Locked files.** Windows cannot move a file another program has open. Those moves must be skipped with a clear reason, not fail the whole plan.
- **Symlinks and junctions.** The symlink-escape check needs to cover Windows junctions and reparse points.
- **Permissions.** No macOS-style folder permission prompts; the app should still only ever touch folders the user added.

## Phases

1. **Make the core portable (2 to 3 weeks).** Protocols for extraction, name-finding, file typing, watching and vector maths; Apple implementations stay as they are. Build and run the existing unit tests on Linux in CI.
2. **Linux command line (1 to 2 weeks).** Poppler and Tesseract extractors, inotify watcher. Ship `sheaf-cli` for Linux. This alone is useful for servers and power users.
3. **Windows command line (2 to 3 weeks).** Windows path rules, PDFium, Windows OCR or Tesseract, `ReadDirectoryChangesW`, the file-safety test suite on NTFS.
4. **Local service API (1 week).** A small loopback-only HTTP or stdio API around the core (the same operations the command line already has), so any interface can drive it.
5. **Shared interface for Linux and Windows (4 to 6 weeks).** Library, Search, Groups, Graph, Organise, History, tray icon.
6. **Packaging and updates (1 to 2 weeks).** Installers, checksums, update feeds, CI release jobs.

Estimates assume one person and are rough; phase 5 is the least certain.

## Open questions for the maintainer

- Is a Linux and Windows command-line release (phases 1 to 3) valuable on its own, or only the full app?
- Tauri or Flutter for the shared interface?
- Windows code signing costs money per year, like Apple's. Ship unsigned at first, as on macOS?
- Minimum targets: Windows 10 or 11 only? Which Linux distributions?
