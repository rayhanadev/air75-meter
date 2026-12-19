#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
for src in AudioTap AudioLevels; do xcrun clang -fobjc-arc -O2 -c "Sources/$src.m" -o "$dir/$src.o"; done
xcrun swiftc -parse-as-library -swift-version 5 -import-objc-header Sources/AudioLevels.h Sources/Output.swift Sources/Levels.swift Tests/TestLevels.swift "$dir/"*.o -framework Foundation -framework CoreAudio -o "$dir/test"
"$dir/test"
xcrun clang -O2 Tests/TestKWeight.c -lm -o "$dir/testk"
"$dir/testk"
xcrun swiftc -parse-as-library -swift-version 5 Sources/Mic.swift Tests/TestMic.swift -o "$dir/mic"
"$dir/mic"
cargo test --locked --manifest-path ../firmware/usb/Cargo.toml --lib --target-dir "$dir/usb"
xcrun swiftc -parse-as-library -swift-version 5 Sources/FirmwareImage.swift Tests/TestFirmwareImage.swift -o "$dir/images"
"$dir/images"
xcrun swiftc -parse-as-library -swift-version 5 Sources/FirmwareInstaller.swift Tests/TestInstaller.swift -o "$dir/installer"
"$dir/installer"
xcrun swiftc -parse-as-library -swift-version 5 Sources/Output.swift Sources/Levels.swift Sources/Keyboard.swift Tests/TestKeyboard.swift -o "$dir/keyboard"
"$dir/keyboard"
