# Handover: Sheaf 0.1.8

For whoever builds next, person or AI. Read this first, then `docs/ARCHITECTURE.md`.

## What Sheaf is

A free, open-source (Apache-2.0) macOS app that reads the files in a messy folder and sorts them into collections, with search,
people, dates and a graph. Everything runs on the Mac: Swift, SwiftUI, SQLite, and small models through Ollama. Apple Silicon, macOS 14+.

- `Sources/SheafCore`: all the logic. No UI. Tested.
- `Sources/SheafApp`: the SwiftUI app.
- `Sources/SheafCLI`: a command line for checks and benchmarks.
- `site/`: the website (Vercel). Merging to `main` puts it live by itself.

## Where things stand

- **0.1.7 is live** (app, website, README). `main` is what is public.
- **0.1.8 is on the branch `book-design`.** Nothing of it is released.
- **Up to the commit "Life areas, 216 kinds of papers…" everything has been built, and 155 tests passed.**
- **The commit after it ("A folder that is away…") was written without a compiler.** Build it and run the tests first.

What came after `f148ecd`:

- `@name` opens a collection or person, plain sentences in search, types, dates and sizes without the AI.
- One collection, one thing: `sortByKind`, `isTrue`, no numbered names.
- The paper catalogue, one collection per job, school and college marksheets apart.
- Life areas (`LifeBrowser`, `LifeIndex`), shared fields (`FilingContext`), questions as sheets (`Ask`).
- A folder that is away or locked is passed by (`Scanner.scanAll`, `Store.readable`), and collections wait until every file in them
  has been read (`Store.waitingInCollections`).

- The review of 23 December 2026 and its fixes, with one test each in `ReviewFixTests`. Also written without a compiler. `perf-0.1.7`
  is merged. `SpeedTests` times a made-up library (see the top of that file).

The rule behind the two before that: **what Sheaf cannot see or has not read stays as it was.**

## First three things to do

1. `git checkout book-design && swift build`. Fix what does not compile.
2. `./scripts/test.sh`. New tests are in `OddOnesOutTests`, `CollectionMentionTests`, `HybridSearchTests` and `LessonTests`.
3. Open it on a **copy** of a library: `SHEAF_DB=/path/to/copy.sqlite .build/debug/Sheaf`, then Settings > Regroup. Old collections do
   not change until then. Only the library is a copy: Move Files and Move to Trash act on the real files.

## How sorting works now

`ClusterEngine.recluster` in `Sources/SheafCore/Grouping/ClusterEngine.swift`, in this order:

1. Files placed by hand are taken out, and put back exactly there at the end. Never move these.
2. Groups come from the relationship graph (`communities`, `refine`).
3. `byEmployer`: three or more papers of two or more kinds from one company become "<Company> Job".
4. `sortByKind`: a personal paper in the wrong collection moves to its own kind, or starts one with another like it.
   Only when `DocKind.sure` says so: the file name says it, or the page does near the top or twice.
5. `mergeSameKind`, then `byLevel`: school and college marksheets are split once each has two.
6. `oddOnesOut`: only pictures stay in a collection of pictures.
7. Naming: `evidenceName` first (no AI), then the model. `isTrue` rejects a name that fewer than half the files bear out.

The list of papers is one table in `Sources/SheafCore/Understanding/PaperCatalogue.swift`, by stage of life. **To add a kind, add a line.**
`own` papers move to their own collection, `with` papers stay with their trip or flat, `topic` never moves a file. The first match
wins, so exact kinds stand above general ones.

## Still to check by eye

- The menu bar icon and the quick panel: open, type, close, several times. The panel crashed in earlier 0.1.8 builds because the
  window's height was set in two places (`QuickPanel.fitted`). The cure is in `f148ecd`; no crash has been reported since.
- The strip along the bottom: Preview, Search, Quick panel, Open, Jump, Ask. Each opens a card with examples to click.
- Collections after Regroup: tickets, screenshots, marksheets, tax papers, the job collection.
- New file name patterns (marksheet, experience letter, receipt, loan paper, course certificate). Never seen on real files.
- The fold button at the foot of the sidebar.

## Known gaps and next ideas

- `site/changelog.html` has no 0.1.8 entry, and the website pictures show the old sidebar.
- Next phase of the catalogue: more areas of life, and more countries.
- "PG Diploma" and similar mixed study levels are read by simple patterns in `StudyLevel`.
- Not decided: people's photos with manual tags, a `due` list, dragging files out of the quick panel, Apple Developer signing.

## Rules to keep

- Never upload, commit or publish anything with real file names, or a screenshot of a real library. Pictures for the site and the
  README come only from the sample library, in light mode.
- Nothing leaves the Mac. `scripts/check-local-only.sh` checks it.
- Do not release, merge to `main`, or publish anything without the owner's yes. He runs the release himself.
- Never force-push or replace the public history.
- No secrets in files. The update signing key is in the owner's Keychain.
- Do not publish benchmark results or the method in detail yet.
- Words in the app: short, friendly, plain. No em dashes, no trailing dots. Paths as `Downloads › Archives`.
- Design: books, linen and paper. Flat colour; no gradients, glass, or cards inside cards. Keep Radar, People, Graph and Canvas.
  Paper `#FAF7F0`, sage `#CFE0D3`, green `#296E57`, ink `#0E3B30`, yellow `#F6E3A6`.

## Swift traps met here

- Long chains of `map`, `filter` and `sorted` with tuples stop the compiler ("unable to type-check"). Write them out in steps.
- A hosting view that is a window's content view resizes the window by itself. Keep it inside a plain `NSView`.
- A suggested collection with one file is not shown. One made by hand is.

## Releasing, when the owner asks

1. New branch from `book-design`; set `VERSION` to 0.1.8; put the date in `CHANGELOG.md` and `site/changelog.html`.
2. Build number is 200 plus the number of commits. It must be above 236, which is what 0.1.7 shipped with, or nobody is offered the update.
3. The owner's `sheaf-release.sh` is written for 0.1.7. Change the version (`V`), the last build (`LAST`, to 236) and the branch (`B`).
4. Order: check, GitHub release with the DMG and the signed `appcast.xml`, then push to `main`, which also puts the website live.
