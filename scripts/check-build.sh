#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="${1:?Pass an absolute output path ending in .app}"
[[ "$app" == /*.app && ! -e "$app" ]] || { echo "Use a fresh absolute .app path" >&2; exit 1; }
[[ "$(uname -m)" == arm64 ]]
xcodebuild -version
xcrun swiftc --version
rustc --version
cargo --version
bash -n scripts/sign-release.sh
bash -n scripts/release-local.sh
source_plist=app/Resources/Info.plist
plutil -lint "$source_plist" scripts/release.entitlements
bash app/test.sh
AIR75_SIGN_IDENTITY=- bash app/build.sh "$app"
plist="$app/Contents/Info.plist"
exe=$(plutil -extract CFBundleExecutable raw "$plist")
bundle=$(plutil -extract CFBundleIdentifier raw "$source_plist")
[[ -n "$bundle" && "$bundle" == "$(plutil -extract CFBundleIdentifier raw "$plist")" ]]
[[ "$(codesign -d --verbose=2 "$app" 2>&1 | sed -n 's/^Identifier=//p')" == "$bundle" ]]
[[ "$(plutil -extract LSUIElement raw "$plist")" == true ]]
[[ -n "$(plutil -extract NSAudioCaptureUsageDescription raw "$plist")" ]]
[[ -n "$(plutil -extract NSMicrophoneUsageDescription raw "$plist")" ]]
for notice in LICENSE app/Resources/LICENSE-kbvu.txt app/Resources/LICENSE-Keylight.txt firmware/usb/NOTICE.txt; do
    cmp "$notice" "$app/Contents/Resources/${notice##*/}"
done
[[ -x "$app/Contents/MacOS/$exe" ]]
xcrun lipo "$app/Contents/MacOS/$exe" -verify_arch arm64
codesign --verify --deep --strict --verbose=2 "$app"

# Exercise the Xcode staging path without any credentials or network requests.
stage=$(mktemp -d)
trap '/usr/bin/find "$stage" -depth -delete' EXIT
python3 scripts/make-archive.py "$app" "$stage" TESTTEAM00
archive="$stage/Air75Meter.xcarchive"
[[ "$(plutil -extract method raw "$stage/ExportOptions.plist")" == developer-id ]]
[[ "$(plutil -extract ApplicationProperties.CFBundleIdentifier raw "$archive/Info.plist")" == "$bundle" ]]
staged="$archive/Products/$(plutil -extract ApplicationProperties.ApplicationPath raw "$archive/Info.plist")"
audio=$(codesign --display --entitlements - --xml "$staged" 2>/dev/null |
    plutil -extract 'com\.apple\.security\.device\.audio-input' raw -)
[[ "$audio" == true ]]
