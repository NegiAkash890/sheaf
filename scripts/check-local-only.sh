#!/bin/bash
# Enforces the "local only" rule from CONTRIBUTING.md:
#  1. only two files may use networking APIs;
#  2. every URL in Sources/ must be on the allow-list.
# Run locally: ./scripts/check-local-only.sh
cd "$(dirname "$0")/.."
fail=0

NET_FILES="Sources/SheafCore/AI/OllamaClient.swift Sources/SheafApp/Setup/OllamaInstaller.swift"
found=$(grep -rlE 'URLSession|NWConnection|URLRequest|CFNetwork|WebSocket' Sources | sort)
for f in $found; do
  case " $NET_FILES " in *" $f "*) ;; *) echo "::error file=$f::networking API used outside the allowed files"; fail=1;; esac
done

ALLOW='127\.0\.0\.1|github\.com/ollama/ollama|github\.com/NegiAkash890/sheaf|lucide\.dev|buymeacoffee\.com'
bad=$(grep -rnoE 'https?://[A-Za-z0-9._:/-]+' Sources | grep -vE "$ALLOW" || true)
if [ -n "$bad" ]; then echo "$bad" | sed 's/^/::error::URL not on the allow-list: /'; fail=1; fi

[ $fail -eq 0 ] && echo "local-only check passed" || echo "local-only check FAILED"
exit $fail
