# Sheaf beyond the Mac

Windows is here since 0.3.0. This is how it is built, and what Linux would still need.

## One engine, two windows

- `Sources/SheafCore` is the same Swift on every system. With `PORTABLE` set it is built without a single Apple library.
- On a Mac the window is SwiftUI (`Sources/SheafApp`). On Windows it is a small Tauri shell with plain pages (`windows`).
- The two talk through the core's own pipes, one line of JSON a question. No port is open. See `Sources/SheafCore/Service/LocalService.swift`.

## What stands in for macOS

| Need | On a Mac | On Windows |
|---|---|---|
| Text of a PDF | PDFKit | PDFium |
| Words in pictures and scans | Vision | The reader in Windows |
| What a photo shows | Vision | MobileNet V2, in the app |
| Names of people and places | NaturalLanguage | Sheaf's own word lists (`Portable/NameFinder.swift`) |
| Word, Excel, PowerPoint before 2007 | Word by AppKit | Sheaf's own reader (`Portable/OldOffice.swift`) |
| The small language model | Accelerate and Metal | C for Intel and AMD processors (`CSheaf/reader.c`) |
| Changes in a folder | FSEvents | `ReadDirectoryChangesW` |
| Trash | Trash | Recycle Bin |
| Better names | Apple Intelligence, Granite | The model in Edge where there is one, Granite |

Moving files is one piece of code for both, with the same journal and the same way back. What Windows asks of names, long paths, files that are open and folders that are links stands in `Portable/WindowsRules.swift`.

## Linux

The core builds there, and the window opens for testing (`windows/try.py`). Missing are words in pictures, watching folders without looking every few seconds, and a package.
