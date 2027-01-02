# Frequently asked questions

## Is Sheaf really free?
Yes. You can download and use it for personal or commercial purposes at no charge. There is no subscription, no usage charge and no advertising. The source code is open under the [Apache-2.0 licence](../LICENSE).

## Does Sheaf upload my files?
No. Reading, summarising, searching and organising all happen on your computer. If you add a bigger AI, it runs there too, served by Ollama on `127.0.0.1`. Ollama can also offer cloud models, which answer from its own servers: Sheaf never uses those. Sheaf has no account system, no telemetry and no server. You can check this yourself: see [Verifying the privacy claims](VERIFY-PRIVACY.md).

## Will it move my files without asking?
No. Sheaf first reads a folder without changing anything. It then proposes a plan: new folders and clearer file names, with a reason for each move. Nothing happens until you choose to move the files, and every change is written to a journal so **History > Undo** puts it back. Files you remove go to the Trash, or the Recycle Bin on Windows.

## Can it gather the papers for an application?
Yes. Choose **Dispatch** and say what it is for, such as "visa application", or list the papers: "passport, Form 16, last 3 payslips". Sheaf ticks the likeliest file for each, shows what is missing, and puts copies in one folder. Your files stay where they are. It knows the usual papers for common occasions, not the rules of your embassy, bank or employer, and it does not check whose paper it is. Look through the list before you send it.

## Which files can it read?
Text files, PDFs, Word, PowerPoint and Excel files, and text inside images. On Windows also the older kinds (.doc, .xls, .ppt), OpenDocument and RTF. Files with nothing readable inside are still placed using their names and details, and Sheaf marks them so you know it saw only the name. An email reader is on the [roadmap](../ROADMAP.md).

## How big a folder can it handle?
It has been tested with 5,000 made-up files on a MacBook Air with 8 GB. Documents take a few thousandths of a second each. Scans, screenshots and photos take longer, because the text in them has to be found first. Later runs only read new and changed files.

## Do I need Ollama?
No. Sheaf reads and searches by itself. [Ollama](https://ollama.com) is a free, open-source program that runs bigger models on your computer, and Sheaf uses it only when you choose one: Granite for better names, a bigger search model, or photo search. The last two are on the Mac only for now. See [Models](MODELS.md) for sizes and licences.

## Does it work offline?
Yes, from the first minute. You need a connection only to add a bigger AI and to download a new Sheaf release.

## Why does macOS say Sheaf cannot be opened?
Current releases are not signed with an Apple Developer ID and are not notarised, because the Apple Developer Program costs US$99 a year. macOS therefore blocks the first launch. It is a one-time step per version: see [Installing Sheaf](INSTALL.md). Check the published SHA-256 checksum first so you know the file is the one that was released. Signing and notarisation are planned.

## Does it run on Windows?
Yes, on Windows 10 and 11, 64-bit. It has the same screens and the same engine as the Mac app. See [Windows](INSTALL.md#windows).

## Why does Windows say it protected my PC?
The installer is not signed with a paid certificate yet, so Windows does not know it. Choose **More info**, then **Run anyway**. Compare its SHA-256 with the one on the Releases page first, so you know the file is the one that was released.

## Does it run on Intel Macs or Linux?
Not today. On a Mac, Sheaf needs Apple Silicon and macOS 14 or later. Linux is on the roadmap.

## Where does Sheaf store its data?
In a SQLite database in `~/Library/Application Support/Sheaf`, or `%LOCALAPPDATA%\app.sheaf.windows` on Windows. It holds file paths, extracted text passages, summaries, vectors, relationships, plans and the change journal. Delete that folder to remove everything Sheaf has learned. Your files are never touched.

## Can I change the models?
Yes. The model list is under **Settings**. Changing the reasoning model affects only files read afterwards. Changing the search model has the new one go through the text Sheaf already has. No file is opened again. See [Models](MODELS.md).

## The collections or names are wrong. What can I do?
Untick any move in the plan before applying it, rename a collection, or drag a file into another collection. Then please tell us: open a **Grouping or naming feedback** issue and describe what Sheaf did and what you expected. Describe the files rather than attaching them.

## How can I help?
Use it on a folder you actually have, and open an [issue](../../../issues/new/choose) when something is wrong or missing. Starring the repository helps too.
