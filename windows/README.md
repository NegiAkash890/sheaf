# Sheaf for Windows

- `ui/`: the window's pages. Plain HTML, CSS and JavaScript, no build step.
- `shell/`: the window itself (Tauri). It starts the core, hands lines between the two, and does what only Windows can: words in pictures, pages of PDFs, the Recycle Bin, the corner of the taskbar, the quick panel, getting Ollama.
- The core is the same Swift as on the Mac, built without Apple's libraries: `Sources/SheafCore` with `PORTABLE`. How the window talks to it is written at the top of `Sources/SheafCore/Service/LocalService.swift`.
- `Sources/CSheaf/reader.c`: the small language model for Intel and AMD processors. `pictures.c`: the small model that tells what a photo shows.

## Build it on a PC (Windows 11, 64-bit)

`build.ps1` looks at what the PC has, asks before it installs anything ([Swift](https://www.swift.org/install/windows/), the C++ tools it needs, [Rust](https://rustup.rs)), runs the tests, and builds the window and the core in `C:\sheaf`. It takes the code from a git bundle named `sheaf-windows.bundle` beside it, with a branch `win-try`.

    powershell -ExecutionPolicy Bypass -File build.ps1          # add: check, open or watch

- `pack.ps1` puts Sheaf and everything it needs in one folder, checks that it runs without any developer tool, and makes the installer: `C:\sheaf\pack\Sheaf-<version>-Windows-Setup.exe`.
- `look.ps1` opens Sheaf with its sample library, goes through every screen, and keeps a picture of each in `C:\sheaf\out\look`.
- `licences.py` writes `licences.txt`. Run it again when `shell/Cargo.lock` changes.

## Try the window on a Mac

    SHEAF_PORTABLE=1 swift build -c release --product sheaf-cli --scratch-path .build-portable
    python3 windows/try.py

## Not the same as on the Mac yet

- Photos are found by the words in them, by their names and by what kind of thing they show, not yet by a description of your own.
- The bigger search model cannot be chosen.
- There is no updater. Settings opens the page with new versions.
