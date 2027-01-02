# Installing Sheaf

On a Mac, go on below. For a PC, see [Windows](#windows).

## 1. Download and verify
Download `Sheaf-<version>-arm64.dmg` and its `.sha256` file from the Releases page, then check the download:

```
cd ~/Downloads
shasum -a 256 -c Sheaf-<version>-arm64.dmg.sha256
```
It must print `OK`.

## 2. Install
Open the DMG and drag **Sheaf** to **Applications**.

## 3. First launch (important)
Sheaf releases are currently **not signed with an Apple Developer ID and not notarised**. macOS Gatekeeper therefore blocks the first launch. This is expected, and Sheaf does not ask you to switch Gatekeeper off.

1. Open Sheaf once. macOS says it cannot be opened. Choose **Done**.
2. Open **System Settings > Privacy & Security**, scroll to **Security**, and choose **Open Anyway** next to the Sheaf message. Confirm with your password.

Good to know:
- **The Open Anyway button only appears after you have tried to open Sheaf once.** If you do not see it, open Sheaf again, then go back to Privacy & Security and scroll down. It stays available for about an hour.
- On current macOS versions, right-click > Open no longer gets around this. Use **Open Anyway** as above.
- After you choose Open Anyway, macOS asks once more: choose **Open**, then enter your password or use Touch ID.
- The message is about Sheaf not being signed yet. It is not a malware finding. If you are unsure, do not continue: check the download against the checksum in section 1 first.

You only do this once per version. Check the download against the published SHA-256 checksum first (section 1 above), so you know it is the file that was released.

## 4. Pick a folder
Open Sheaf and pick a folder. Reading starts at once, and your first books appear within seconds. Nothing is downloaded, and nothing is moved.

Three things are there if you want more. Each is one download, runs on your Mac, and can wait:

- **Better Names** has an AI write the names of your books. Apple Intelligence needs no download, Granite is 2.1 GB and Granite Light 1.25 GB.
- **A bigger search model** in Settings understands more ways of saying the same thing. Reading a folder then takes minutes instead of seconds.
- **Search photos by what is in them** in Settings finds "a dog on the beach", whatever the name of the photo.

Apart from Apple Intelligence they run with [Ollama](https://ollama.com), a free model runner. If it is not on your Mac yet, Sheaf gets it first (about 185 MB) from Ollama's official release page on GitHub, checks it against the checksum published there and against Ollama's developer signature, and keeps it in Sheaf's own folder. If you would rather do it yourself, install Ollama from [ollama.com/download](https://ollama.com/download) or with `brew install ollama` first; Sheaf finds either one.

## 5. Use it
The Overview shows one small step at a time: find a file, open a collection, put one thing right, then make one tidy folder. **Organise** appears once you have opened a collection, and plans one collection first; after that it can plan a whole folder. Files marked **Loose fit** stay where they are unless you tick them. Close the guide with the × to see everything at once. Nothing moves until you choose **Move Files**, and **History > Undo** puts everything back.

macOS will ask for permission the first time Sheaf reads Desktop, Documents or Downloads.

## Updating
Download the new DMG and replace the app. If a release enables in-app updates, **Sheaf > Check for Updates…** offers them; updates are never installed without your say-so.

## Uninstalling
Delete `Sheaf.app` and `~/Library/Application Support/Sheaf` (this also removes the copy of Ollama that Sheaf downloaded, if it did). Your files are untouched. If you downloaded a bigger AI, it lives in `~/.ollama`: delete that folder to remove it.

## Windows

For Windows 10 and 11, 64-bit, on Intel and AMD processors. Tested on Windows 11. Nothing else is needed.

1. **Download** `Sheaf-<version>-Windows-Setup.exe` from the Releases page. To check it first, open PowerShell in that folder and compare this with the SHA-256 on the page:

   ```
   Get-FileHash .\Sheaf-<version>-Windows-Setup.exe
   ```
2. **Open it.** The installer is not signed yet, so Windows says it does not know it. Choose **More info**, then **Run anyway**. It installs for you only and asks for no administrator rights.
3. **Pick a folder**, or tick several. Every drive and folder on the PC is there to choose from. Nothing is moved.

- **Closing the window** leaves Sheaf in the corner of the taskbar, ready for the quick panel (Ctrl + Alt + Space). Turn that off in **Settings > Window**.
- **Better names** come from an AI that runs on your PC. Sheaf gets Ollama from its official release page when you choose one, checks that Ollama signed it, and keeps it in its own folder.
- **Updating:** run the new installer. Your library stays.
- **Removing:** **Settings > Apps > Sheaf**. It asks whether the library goes too. Your own files stay either way.

Where the library is: `%LOCALAPPDATA%\app.sheaf.windows`.
