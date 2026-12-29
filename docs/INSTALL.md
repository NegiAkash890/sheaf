# Installing Sheaf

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

## 4. Set up the local AI
Sheaf uses [Ollama](https://ollama.com), a free model runner, to run the models on your Mac. Sheaf can install it for you:

1. Open Sheaf and pick a folder. It shows what is in it straight away, before any AI. Nothing is moved.
2. Choose **Start**. Sheaf downloads about 0.5 GB, once, and starts reading by itself when it is done. If the folder has pictures, **Also find photos by what they show** is ticked, which makes it 0.4 GB more. Untick it if you do not want that.
3. If Ollama is not on your Mac yet, the same button gets it first (about 185 MB) from Ollama's official release page on GitHub, checks it against the checksum published there and against Ollama's developer signature, and keeps it in Sheaf's own folder. If you would rather do it yourself, install Ollama from [ollama.com/download](https://ollama.com/download) or with `brew install ollama` first; Sheaf finds either one.

The names of your first collections come from words in your files. For better ones, choose **Better Names** when the first book is ready, or later in Settings: Apple Intelligence needs no more download, Granite is 2.1 GB and Granite Light 1.25 GB.

Choose **Not Now** to skip the AI. You can still search by word and clear out exact copies.

## 5. Use it
The Overview shows one small step at a time: find a file, open a collection, put one thing right, then make one tidy folder. **Organise** appears once you have opened a collection, and plans one collection first; after that it can plan a whole folder. Files marked **Loose fit** stay where they are unless you tick them. Close the guide with the × to see everything at once. Nothing moves until you choose **Move Files**, and **History > Undo** puts everything back.

macOS will ask for permission the first time Sheaf reads Desktop, Documents or Downloads.

## Updating
Download the new DMG and replace the app. If a release enables in-app updates, **Sheaf > Check for Updates…** offers them; updates are never installed without your say-so.

## Uninstalling
Delete `Sheaf.app` and `~/Library/Application Support/Sheaf` (this also removes the copy of Ollama that Sheaf downloaded, if it did). Your files are untouched. The downloaded AI lives in `~/.ollama`: delete that folder to remove it.
