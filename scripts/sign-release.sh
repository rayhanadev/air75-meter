#!/bin/bash
set +x
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
if [[ $# -ne 4 || "${1:-}" != --local || -n "${GITHUB_ACTIONS:-}" ]]; then
    echo 'Run scripts/release-local.sh on a local Mac.' >&2
    exit 1
fi
: "${APPLE_TEAM_ID:?Missing Apple Developer team ID}"
: "${NOTARY_PROFILE:?Missing notarytool Keychain profile}"
stage="$2"
out="$3"
commit="$4"

app="$stage/Air75 Meter.app"
source_plist=app/Resources/Info.plist
[[ "$(git rev-parse HEAD)" == "$commit" && -z "$(git status --porcelain)" ]]
[[ ! -e "$out" && ! -L "$out" ]]
cmp "$source_plist" "$app/Contents/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw "$source_plist")
[[ "$version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]
codesign --verify --deep --strict "$app"

scratch=$(mktemp -d "$stage/air75-sign.XXXXXXXX")
trap '/usr/bin/find "$scratch" -depth -delete' EXIT
python3 scripts/make-archive.py "$app" "$scratch" "$APPLE_TEAM_ID"
xcodebuild -exportArchive -archivePath "$scratch/Air75Meter.xcarchive" \
    -exportOptionsPlist "$scratch/ExportOptions.plist" -exportPath "$scratch/export" \
    -allowProvisioningUpdates
signed="$scratch/export/Air75 Meter.app"

verify_signature() {
    local bundle="$1" details
    cmp "$source_plist" "$bundle/Contents/Info.plist"
    codesign --verify --deep --strict --verbose=2 \
        -R="anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"$APPLE_TEAM_ID\" and identifier \"io.github.rayhanadev.Air75Meter\"" \
        "$bundle"
    details=$(codesign --display --verbose=4 "$bundle" 2>&1)
    grep -q '^Timestamp=' <<< "$details"
    grep -q 'flags=.*runtime' <<< "$details"
    codesign --display --entitlements - --xml "$bundle" 2>/dev/null |
        python3 -c 'import sys, plistlib
expected = plistlib.load(open("scripts/release.entitlements", "rb"))
if plistlib.loads(sys.stdin.buffer.read()) != expected:
    sys.exit("Unexpected distribution entitlements")'
}
verify_signature "$signed"

# Print the ID before waiting so a timeout can be investigated after cleanup.
ditto -c -k --keepParent "$signed" "$scratch/submission.zip"
xcrun notarytool submit "$scratch/submission.zip" --keychain-profile "$NOTARY_PROFILE" \
    --output-format json --no-progress --no-wait > "$scratch/submission.json"
id=$(plutil -extract id raw "$scratch/submission.json")
echo "Apple notarization submission $id"
xcrun notarytool wait "$id" --keychain-profile "$NOTARY_PROFILE" \
    --output-format json --no-progress --timeout 25m > "$scratch/result.json"
result=$(plutil -extract status raw "$scratch/result.json")
echo "Apple notarization status $result"
[[ "$result" == Accepted ]]
xcrun stapler staple "$signed"

prefix="Air75-Meter-v$version"
assets="$scratch/assets"
mkdir "$assets"
ditto -c -k --sequesterRsrc --keepParent "$signed" "$assets/$prefix-arm64.zip"
ditto -x -k "$assets/$prefix-arm64.zip" "$scratch/check"
final="$scratch/check/Air75 Meter.app"
verify_signature "$final"
xcrun stapler validate "$final"
spctl --assess --type execute --verbose=2 "$final"
git archive --format=zip --prefix="$prefix/" --output="$assets/$prefix-source.zip" "$commit"
mkdir -p "$(dirname "$out")"
mkdir "$out"
cd "$assets"
shasum -a 256 "$prefix-arm64.zip" "$prefix-source.zip" > SHA256SUMS
cp "$prefix-arm64.zip" "$prefix-source.zip" SHA256SUMS "$out/"
cd "$out"
shasum -a 256 --check SHA256SUMS
echo "Verified release assets in $out"
