#!/bin/bash
# Runs the test suite. Works with full Xcode or with only the Command Line Tools
# (where the Swift Testing framework needs explicit search paths).
set -euo pipefail
cd "$(dirname "$0")/.."
FLAGS=()
CLT=/Library/Developer/CommandLineTools
if [[ "$(xcode-select -p)" == "$CLT" && -d "$CLT/Library/Developer/Frameworks/Testing.framework" ]]; then
  F="$CLT/Library/Developer/Frameworks"
  FLAGS=(-Xswiftc -F -Xswiftc "$F" -Xlinker -F -Xlinker "$F" -Xlinker -rpath -Xlinker "$F"
         -Xlinker -rpath -Xlinker "$CLT/Library/Developer/usr/lib"
         -Xswiftc -plugin-path -Xswiftc "$CLT/usr/lib/swift/host/plugins/testing")
fi
swift test ${FLAGS[@]+"${FLAGS[@]}"} "$@"
# The core without Apple's libraries is tested on Windows itself. To try it here as well: SHEAF_BOTH=1 ./scripts/test.sh
if [ -n "${SHEAF_BOTH:-}" ]; then
  echo "--- without Apple's libraries"
  SHEAF_PORTABLE=1 swift test --scratch-path .build-portable ${FLAGS[@]+"${FLAGS[@]}"} "$@"
fi
# When a commit asks for it: what each of the two makes of the same made-up folders, and how long it takes.
if git log -1 --format=%B | grep -q '\[compare\]'; then python3 scripts/compare-builds.py; fi
