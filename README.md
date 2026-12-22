[![Sheaf for macOS. Messy folders, turned into tidy collections. Free, local and reversible.](site/img/og-book.png)](https://github.com/NegiAkash890/sheaf/releases/latest)

<p align="center">
  <strong><a href="https://github.com/NegiAkash890/sheaf/releases/latest">Download for Mac ↓</a></strong>
  &nbsp; <a href="docs/INSTALL.md">Setup</a>
  <br>
  <img alt="Downloads" src="https://img.shields.io/endpoint?url=https%3A%2F%2Fraw.githubusercontent.com%2FNegiAkash890%2Fsheaf%2Fmetrics%2Fmetrics%2Fbadges%2Fdownloads.json">
  &nbsp; <a href="https://github.com/NegiAkash890/sheaf/stargazers"><img alt="GitHub stars" src="https://img.shields.io/github/stars/NegiAkash890/sheaf?style=flat&amp;color=285f50"></a>
  <br>
  <sub>Apple silicon &nbsp; · &nbsp; macOS 14+ &nbsp; · &nbsp; Models from 1.6 GB</sub>
</p>

## See Sheaf in action

Open **Help → Interactive Demo** and search for **the flat rent agreement**. Follow the lease into **Bengaluru Rental**, try moving the sample files, then choose **Undo**. The demo resets each time you open it.

## Explore Sheaf

<table>
  <tr>
    <th width="50%" align="left">Search</th>
    <th width="50%" align="left">Collections</th>
  </tr>
  <tr>
    <td align="center" width="50%"><a href="screenshots/search.png"><img src="screenshots/search.png" width="100%" alt="Results for: when does my flight leave, with the matching lines marked"></a></td>
    <td align="center" width="50%"><a href="screenshots/collections.png"><img src="screenshots/collections.png" width="100%" alt="Collections as books on a shelf, with Bengaluru Rental open"></a></td>
  </tr>
  <tr>
    <td valign="top">Describe what you remember and read the matching passage in the results.</td>
    <td valign="top">See the lease, receipts and moving notes together in the proposed Bengaluru Rental folder.</td>
  </tr>
  <tr>
    <th width="50%" align="left">People</th>
    <th width="50%" align="left">Graph</th>
  </tr>
  <tr>
    <td align="center" width="50%"><a href="screenshots/people.png"><img src="screenshots/people.png" width="100%" alt="Files that mention a selected person"></a></td>
    <td align="center" width="50%"><a href="screenshots/graph.png"><img src="screenshots/graph.png" width="100%" alt="Collections as books, tied with string where they have names in common"></a></td>
  </tr>
  <tr>
    <td valign="top">Pick a name to find documents that mention that person.</td>
    <td valign="top">Follow connections between files and see why Sheaf grouped them.</td>
  </tr>
  <tr>
    <th width="50%" align="left">Radar</th>
    <th width="50%" align="left">Organise</th>
  </tr>
  <tr>
    <td align="center" width="50%"><a href="screenshots/radar.png"><img src="screenshots/radar.png" width="100%" alt="Dates and the documents they came from"></a></td>
    <td align="center" width="50%"><a href="screenshots/organise.png"><img src="screenshots/organise.png" width="100%" alt="Proposed moves grouped by destination folder"></a></td>
  </tr>
  <tr>
    <td valign="top">Spot renewal and expiry dates, then check the original document.</td>
    <td valign="top">Review each file’s destination and leave out anything that doesn’t belong.</td>
  </tr>
</table>

**Canvas** lets you compare documents side by side. Open a collection and follow a shared name, date or amount from one passage to the next.

## Organise with confidence

**Nothing moves or gets renamed until you approve.** In Organise, turn on **Suggest clearer file names** to preview names based on the contents of each file. When two names clash, compare the files side by side.

Choose **Move Files** to create the folders in Finder. Use **Undo** straight away or open **History** later to put back one file or a whole batch.

## Your files stay on your Mac

Sheaf reads PDFs, Word documents, plain text and text in images locally. No account, uploads or telemetry. After setup, you can work offline.

[Privacy policy](PRIVACY.md) · [Verify network activity](docs/VERIFY-PRIVACY.md)

## Get started

1. [Download Sheaf](https://github.com/NegiAkash890/sheaf/releases/latest), [verify the download](docs/INSTALL.md#1-download-and-verify) and drag Sheaf to **Applications**. Sheaf isn’t signed with an Apple Developer ID or notarised. Follow the [first-launch guide](docs/INSTALL.md#3-first-launch-important).
2. Pick a folder, then choose **Get the AI** (2.4 GB, once) or the lighter one (1.6 GB). Sheaf gets [Ollama](https://ollama.com) for you if it isn’t there.
3. Add a folder with **⌘O** and search with **⌘F**.

<details>
<summary><strong>Which model should I choose?</strong></summary>

**Light** uses less memory. **Bigger** usually gives folders more specific names. You can switch in **Settings** without changing which files belong together.

Both downloads include the same search model. The app and Ollama are separate downloads. Sheaf uses Ollama for local AI and has no Apple Intelligence integration.

[Model details](docs/MODELS.md) · [Evaluation results](bench/README.md)

</details>

<details>
<summary><strong>Build from source and contribute</strong></summary>

On macOS, install Xcode or the Command Line Tools with Swift Testing support. From the repository root, run

```sh
swift build
./scripts/test.sh
./scripts/make-app.sh
```

The last command creates `dist/Sheaf.app` with the sample library. Set `SHEAF_NO_SPARKLE=1` to build without the updater. Integration tests skip when the required models are unavailable.

[Architecture](docs/ARCHITECTURE.md) · [Contributing](CONTRIBUTING.md) · [Changelog](CHANGELOG.md) · [Roadmap](ROADMAP.md) · [Report a security issue](SECURITY.md)

</details>

---

<p align="center">
  <a href="docs/FAQ.md">FAQ</a> &nbsp; · &nbsp;
  <a href="docs/TROUBLESHOOTING.md">Troubleshooting</a> &nbsp; · &nbsp;
  <a href="https://github.com/NegiAkash890/sheaf/issues/new/choose">Report an issue</a>
</p>

<p align="center">
  <sub>Open source under <a href="LICENSE">Apache 2.0</a>. The Sheaf name and icon are excluded.</sub>
</p>
