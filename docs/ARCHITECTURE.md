# Architecture

Sheaf is a Swift package with three targets. The split is the main rule: **everything that understands or changes files lives in `SheafCore`, which has no UI; `SheafApp` and `sheaf-cli` only call it.**

```
Sources/
  SheafCore/   the engine (no UI, no AI framework in the file-changing path)
  SheafApp/    the SwiftUI Mac app
  SheafCLI/    sheaf-cli, used by the evals in bench/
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
- **Structure comes from content.** No extension-based sorting or fixed taxonomies.

## Tests and evals

`swift test` runs the unit tests (deterministic logic, synthetic vectors). `bench/` measures quality with real local models; see [bench/README.md](../bench/README.md). Neither the golden answers nor the fixtures contain real personal data.
