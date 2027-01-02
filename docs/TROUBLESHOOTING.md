# Troubleshooting

## macOS says Sheaf cannot be opened
Expected for unsigned builds. Open Sheaf once and choose **Done**. Then open **System Settings > Privacy & Security**, scroll to **Security**, choose **Open Anyway** next to the Sheaf message and confirm with your password. See [Installing Sheaf](INSTALL.md).

## Windows says it protected my PC
Expected, because the installer is not signed yet. Choose **More info**, then **Run anyway**. See [Windows](INSTALL.md#windows).

## On Windows, the quick panel does not open
Another app may already use Ctrl + Alt + Space. Close that app, then open Sheaf again. Sheaf also has to be running, in its window or beside the clock.

## Sheaf says its models are not running
This is only about a bigger AI you added. Sheaf's own reader is always there.

Choose **Start** in Settings. If Ollama is not installed yet, get it from [ollama.com/download](https://ollama.com/download). In Terminal, this starts it as a background service:

```
brew services start ollama
```
To check that it answers, run `curl http://127.0.0.1:11434/api/tags`. It should print a list of installed models.

## A model is missing
Choose it again in **Settings**; what is there already is not downloaded twice. `ollama list` in Terminal shows what is installed.

## Sheaf cannot read my Desktop, Documents or Downloads
macOS asks for permission the first time. If you declined, choose **Open Privacy Settings** in Sheaf, or open **System Settings > Privacy & Security > Files & Folders** and allow Sheaf to access the folder.

## Reading is slow
Documents take moments. Scans, screenshots and photos take longer, because the text in them has to be found first, so Sheaf leaves them for last. If you chose a bigger search model, reading takes minutes: go back to **Built in** under **Settings > Search model**. You can press **Stop** at any time and continue later.

## Collections look wrong
- Untick any move you disagree with before applying a plan.
- Rename a collection, or drag a file into another one.
- Orange marks in Collections show files that may be in the wrong group.
- Changing the search model sorts your files anew and can change the groups.
- Open a **Grouping or naming feedback** issue so the grouping can be improved. Describe the files instead of attaching them.

## I want to undo a move
Open **History** and choose **Undo** for that change. Files you removed are in the Trash, or the Recycle Bin on Windows.

## Start again from scratch
Use **Rescan Everything…** to read all files again. For a full reset, quit Sheaf and delete `~/Library/Application Support/Sheaf`, or `%LOCALAPPDATA%\app.sheaf.windows` on Windows. Your files are not affected.

## What to include in a bug report
- What you did, what you expected and what happened.
- The Sheaf version.
- Your Mac model and macOS version (`sw_vers` in Terminal). On Windows, **Settings > Report a Problem** writes this for you.
- The models you use (`ollama list`).
- Roughly how many files were in the folder.

Please do not attach personal files. Describe them instead. Open an issue from the [issue page](../../../issues/new/choose).
