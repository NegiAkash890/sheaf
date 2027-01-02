#!/bin/bash
# Enforces the "local only" rule from CONTRIBUTING.md:
#  1. only two files of the Swift code, and one of the Windows shell, may use networking;
#  2. every URL in the code must be on the allow-list (SQLite's own source, which has some in its comments, is left out);
#  3. the pages of the Windows app may talk to the app around them and to nothing else.
# Run locally: ./scripts/check-local-only.sh
cd "$(dirname "$0")/.."
fail=0

NET_FILES="Sources/SheafCore/AI/OllamaClient.swift Sources/SheafApp/Setup/OllamaInstaller.swift"
found=$(grep -rlE 'URLSession|NWConnection|URLRequest|CFNetwork|WebSocket' Sources | sort)
for f in $found; do
  case " $NET_FILES " in *" $f "*) ;; *) echo "::error file=$f::networking API used outside the allowed files"; fail=1;; esac
done

for f in $(grep -rlE 'std::net|curl|reqwest|ureq|WinHttp|WinInet' windows/shell/src windows/shell/Cargo.toml | sort); do
  [ "$f" = windows/shell/src/ollama.rs ] || { echo "::error file=$f::networking used outside windows/shell/src/ollama.rs"; fail=1; }
done

ALLOW='127\.0\.0\.1|github\.com/ollama/ollama|github\.com/NegiAkash890/sheaf|lucide\.dev|buymeacoffee\.com|www\.w3\.org/|ipc\.localhost'
bad=$(grep -rnoE 'https?://[A-Za-z0-9._:/-]+' Sources windows/ui windows/shell/src --exclude-dir=CSQLite | grep -vE "$ALLOW" || true)
if [ -n "$bad" ]; then echo "$bad" | sed 's/^/::error::URL not on the allow-list: /'; fail=1; fi

grep -q "default-src 'none'; .*connect-src ipc: http://ipc.localhost\"" windows/shell/tauri.conf.json || { echo "::error file=windows/shell/tauri.conf.json::the window's pages may reach more than the app"; fail=1; }

[ $fail -eq 0 ] && echo "local-only check passed" || echo "local-only check FAILED"
exit $fail
