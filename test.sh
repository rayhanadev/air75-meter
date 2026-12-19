#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
for src in AudioTap AudioLevels; do xcrun clang -fobjc-arc -O2 -c "app/$src.m" -o "$dir/$src.o"; done
xcrun swiftc -parse-as-library -swift-version 5 -import-objc-header app/AudioLevels.h app/Output.swift app/Levels.swift TestLevels.swift "$dir/"*.o -framework Foundation -framework CoreAudio -o "$dir/test"
"$dir/test"
xcrun clang -O2 TestKWeight.c -lm -o "$dir/testk"
"$dir/testk"
xcrun swiftc -parse-as-library -swift-version 5 app/Mic.swift TestMic.swift -o "$dir/mic"
"$dir/mic"
