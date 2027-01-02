# Architecture

Sheaf is a Swift package with three targets. The split is the main rule: **everything that understands or changes files lives in `SheafCore`, which has no UI; `SheafApp` and `sheaf-cli` only call it.**

```
Sources/
  SheafCore/   the engine (no UI, no AI framework in the file-changing path)
  SheafApp/    the SwiftUI Mac app
  SheafCLI/    sheaf-cli, used by the evals in bench/, and the core of the Windows app
  CSheaf/, CSQLite/   only for Windows: the model's sums in C, and SQLite
windows/       the Windows app around the same core, see windows/README.md
Tests/SheafCoreTests/   unit tests for the engine
bench/         evals that need real local models
Fixtures/      fictional folders the tests and evals run on
```

## How a folder becomes collections

`Reading` -> `Understanding` -> `Grouping` -> `Naming` -> `Organise`, with `Storage` underneath and `Search` on top.

| Folder (`SheafCore`) | What it does |
|---|---|
| `Reading/` | Scans folders, extracts text, runs the incremental indexer, watches for changes, reads where a download came from |
| `Understanding/` | Works out what a file is (document kind, image kind, people, places, organisations) and finds dates that matter |
| `Grouping/` | Builds relationships between files, finds groups, and explains each link in plain words |
| `Naming/` | Names collections and files, and checks every name against the text it came from |
| `Organise/` | Turns groups into a reviewable plan; `FileOperator` is the only code that touches the filesystem |
| `Search/` | Search by meaning plus exact filters, and "Ask your folder" |
| `Storage/` | SQLite database, schema and library metrics |
| `AI/` | The local model server client and model configuration |

## `SheafApp`

| Folder | What it holds |
|---|---|
| `Shell/` | App entry, root view, shared state, theme, icons, menu bar and quick panel |
| `Screens/` | One file per screen: Overview, Library, Search, Ask, Groups, Graph, Canvas, People, Radar, Organise, History |
| `Setup/` | First-run onboarding, model download and the optional Ollama installer |
| `Services/` | Updater (Sparkle, optional), local-only usage counts, notifications, problem report, sample library |

## Rules the code is built around

- **Local only.** Only `AI/OllamaClient.swift` and `Setup/OllamaInstaller.swift` may use networking APIs, and every URL in `Sources/` is on an allow-list. `scripts/check-local-only.sh` enforces this in CI.
- **The model never touches the filesystem.** Models return structured data; `FileOperator` changes files, only from an approved plan, after validation, with a journal entry so it can be undone.
- **Model output is untrusted.** Names are sanitised and checked against the source text (`Naming/NameChecker.swift`); paths are validated in `Organise/PathSafety.swift`.
- **Structure comes from content.** The relationship graph works even when the catalogue has no matching document type. Extensions help choose readers.

## Life areas and international records

**Collections › Life areas** builds a virtual hierarchy from the current folder scope. It uses existing text, registered document kinds, explicit fields, and the collection a file already belongs to. A file can be found through its subject without changing its collection. Unknown records remain accessible under Other files. Browse labels are stored per path in the local library. Rename a path and choose Use original to reset it.

**Regroup** changes the suggested collections. It reserves manual placements and datasets first. Explicit shared fields can bring otherwise disconnected records together. Examples include a programme at a named school, a client and project, a rental address, or a destination and travel date. Jobs require three papers of at least two types. Distinct stated employment periods use separate keys. Other files use the graph and document rules. A specific filing habit learned from one employer or programme is limited to that context. The regular review and undo flow still controls filesystem changes.

**Extending the catalogue**. Add a row to the headings section in PaperCatalogue.swift for a new kind, or add a phrase to an existing row. Use aliases for regional titles of older kinds. Whole words in filenames and the start of one of the first three lines are checked before the general rules. Keep short codes contextual. The stage is a browsing hint. The shelf policy controls filing. A topic can be browsed without moving its files by type.

StudyLevel recognises printed qualifications, including country-specific terms. These are browsing labels only. A generic level number, missing metadata, or conflicting levels should stay undecided. An ambiguous date is never interpreted as a local issue date by the automatic naming shortcut. Explicit ISO dates still pass through the normal checks for dates and issuers.

Regression coverage is in LifeIndexTests.swift. Use fictional documents for new fixtures. Include a negative case for overlapping codes and headings, and check that an explicit placement survives two regroups.

## Tests and evals

`swift test` runs the unit tests (deterministic logic, synthetic vectors). `bench/` measures quality with real local models; see [bench/README.md](../bench/README.md). Neither the golden answers nor the fixtures contain real personal data.
