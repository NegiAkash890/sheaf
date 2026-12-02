#!/bin/bash
# Runs the test suite. Works with full Xcode or with only the Command Line Tools
# (where the Swift Testing framework needs explicit search paths).
cd "$(dirname "$0")/.."
FLAGS=()
CLT=/Library/Developer/CommandLineTools
if [[ "$(xcode-select -p)" == "$CLT" && -d "$CLT/Library/Developer/Frameworks/Testing.framework" ]]; then
  F="$CLT/Library/Developer/Frameworks"
  FLAGS=(-Xswiftc -F -Xswiftc "$F" -Xlinker -F -Xlinker "$F" -Xlinker -rpath -Xlinker "$F"
         -Xlinker -rpath -Xlinker "$CLT/Library/Developer/usr/lib"
         -Xswiftc -plugin-path -Xswiftc "$CLT/usr/lib/swift/host/plugins/testing")
fi
swift test "${FLAGS[@]}" "$@"
