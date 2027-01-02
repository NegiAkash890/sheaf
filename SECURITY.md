# Security

## Reporting a vulnerability
Please report privately through GitHub's "Report a vulnerability" (Security Advisories) on this repository rather than a public issue. You should get a reply within 7 days.

Especially interesting: anything that lets Sheaf move, overwrite or delete a file without approval or outside the selected folder; anything that makes it contact a host other than `127.0.0.1` (or the update feed when updates are enabled, or `github.com/ollama/ollama` after the person chooses Install Ollama); and prompt-injection in file contents that changes what a plan does beyond naming.

## Design guarantees
- Scanning and understanding are read-only.
- Model output is treated as untrusted text: names are sanitised, entity names must literally occur in the source, and every proposed move is validated (inside the selected folder, no traversal, no symlink escape, no overwrite, source unchanged since analysis).
- Models are never given a shell or a filesystem API.
- File changes are journaled before they happen and can be undone; an interrupted run is detected at next launch.

## Release integrity
- Each release publishes a SHA-256 checksum next to each download.
- Releases are currently ad-hoc signed and **not notarised by Apple**. Gatekeeper will warn on first launch. Do not disable Gatekeeper system-wide; follow `docs/INSTALL.md`.
- The Windows installer is not signed yet, so SmartScreen warns. It needs no administrator rights.
- Sparkle updates, when enabled, are verified with an EdDSA signature.
