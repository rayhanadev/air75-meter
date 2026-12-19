#!/bin/bash
set +x
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
: "${APPLE_TEAM_ID:?Missing Apple Developer team ID}"

if [[ "${1:-}" == --local && -z "${GITHUB_ACTIONS:-}" ]]; then
    : "${NOTARY_PROFILE:?Run scripts/release-local.sh}"
    stage="$2"
    out="$3"
    commit="$4"
    local_signing=true
elif [[ ${GITHUB_EVENT_NAME:-} == workflow_dispatch && ${RUNNER_ENVIRONMENT:-} == github-hosted &&
        ${RUNNER_OS:-} == macOS && ${GITHUB_REF_TYPE:-} == branch && $# -eq 0 ]]; then
    : "${APPLE_API_KEY_BASE64:?Missing App Store Connect private key}"
    : "${APPLE_API_KEY_ID:?Missing App Store Connect key ID}"
    : "${APPLE_API_ISSUER_ID:?Missing team issuer ID}"
    stage="$RUNNER_TEMP"
    out="$stage/release"
    commit="$GITHUB_SHA"
    local_signing=false
else
    echo 'Use scripts/release-local.sh or the protected release workflow.' >&2
    exit 1
fi

app="$stage/Air75 Meter.app"
[[ "$(git rev-parse HEAD)" == "$commit" && -z "$(git status --porcelain)" ]]
[[ ! -e "$out" && ! -L "$out" ]]
cmp app/Info.plist "$app/Contents/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw app/Info.plist)
[[ "$version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]
if [[ "$local_signing" == false ]]; then [[ "$RELEASE_TAG" == "v$version" ]]; fi
codesign --verify --deep --strict "$app"

scratch=$(mktemp -d "$stage/air75-sign.XXXXXXXX")
trap '/usr/bin/find "$scratch" -depth -delete' EXIT
export_args=(-exportArchive -archivePath "$scratch/Air75Meter.xcarchive"
    -exportOptionsPlist "$scratch/ExportOptions.plist" -exportPath "$scratch/export"
    -allowProvisioningUpdates)
if [[ "$local_signing" == true ]]; then
    notary_auth=(--keychain-profile "$NOTARY_PROFILE")
else
    key="$scratch/AuthKey.p8"
    printf '%s' "$APPLE_API_KEY_BASE64" | /usr/bin/base64 -D > "$key"
    unset APPLE_API_KEY_BASE64
    export_args+=(-authenticationKeyPath "$key" -authenticationKeyID "$APPLE_API_KEY_ID"
        -authenticationKeyIssuerID "$APPLE_API_ISSUER_ID")
    notary_auth=(--key "$key" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER_ID")
fi
python3 scripts/make-archive.py "$app" "$scratch" "$APPLE_TEAM_ID"
xcodebuild "${export_args[@]}"
signed="$scratch/export/Air75 Meter.app"

verify_signature() {
    local bundle="$1" details
    cmp app/Info.plist "$bundle/Contents/Info.plist"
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
xcrun notarytool submit "$scratch/submission.zip" "${notary_auth[@]}" \
    --output-format json --no-progress --no-wait > "$scratch/submission.json"
id=$(plutil -extract id raw "$scratch/submission.json")
echo "Apple notarization submission $id"
xcrun notarytool wait "$id" "${notary_auth[@]}" \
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
