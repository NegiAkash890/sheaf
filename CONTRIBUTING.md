# Contributing

Thanks for helping. A few things keep Sheaf trustworthy; please hold to them.

## Ground rules
- **Local only.** No code path may send file contents, names or metadata off the machine. The only permitted network destinations are the local model server (`127.0.0.1`) the release feed for the optional updater, and `github.com/ollama/ollama` for the Install Ollama download the person starts.
- **No rules, no taxonomies.** Do not add extension-based sorting, keyword lists, fixed categories or user-defined sorting rules. Structure must come from content and relationships.
- **The model never touches the filesystem.** Models produce structured data. Only `FileOperator` changes files, and only from an approved plan, after validation, with a journal entry.
- **No mock AI in shipped paths.** Unit tests cover deterministic logic with synthetic vectors; anything that claims to exercise understanding must call a real local model (see `IntegrationTests`).

## Where things are
See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): the engine is in `Sources/SheafCore` (grouped by stage), the Mac app in `Sources/SheafApp`, the Windows app in `windows`.

## Getting started
```
swift build
./scripts/test.sh
```
Integration tests run when Ollama is reachable with the default models and are skipped otherwise.

## Pull requests
- One change per PR, with tests for new behaviour. Filesystem changes need a test proving they can be rolled back.
- Run `./scripts/test.sh` before pushing.
- New dependencies need a licence compatible with Apache 2.0 and an entry in `THIRD_PARTY_NOTICES.md`. Prefer system frameworks.
- By contributing you agree your work is licensed under Apache 2.0.

## Reporting bugs
Use GitHub Issues. Include your system and its version, the model and memory of the computer, Ollama version and model names. Do not attach private files; describe them instead.
