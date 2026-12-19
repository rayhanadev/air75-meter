#!/bin/bash
set +x
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
[[ ${GITHUB_EVENT_NAME:-} == workflow_dispatch && ${RUNNER_ENVIRONMENT:-} == github-hosted &&
   ${RUNNER_OS:-} == macOS && ${GITHUB_REF_TYPE:-} == branch ]] || {
    echo 'Run this step through the protected release workflow.' >&2
    exit 1
}
: "${DEVELOPER_ID_P12_BASE64:?Missing Developer ID Application certificate and key}"
: "${DEVELOPER_ID_PASSWORD:?Missing certificate export password}"
: "${APPLE_API_KEY_BASE64:?Missing App Store Connect private key}"
: "${APPLE_API_KEY_ID:?Missing App Store Connect key ID}"
: "${APPLE_API_ISSUER_ID:?Missing team issuer ID}"
: "${APPLE_TEAM_ID:?Missing Apple Developer team ID}"

app="$RUNNER_TEMP/Air75 Meter.app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
[[ "$version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ && "$RELEASE_TAG" == "v$version" ]]
[[ "$(git rev-parse HEAD)" == "$GITHUB_SHA" ]]
[[ "$(plutil -extract CFBundleIdentifier raw app/Info.plist)" == "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" ]]
codesign --verify --deep --strict "$app"

scratch=$(mktemp -d "$RUNNER_TEMP/air75-sign.XXXXXXXX")
keychain="$scratch/release.keychain-db"
cleanup() {
    if [[ -e "$keychain" ]]; then security delete-keychain "$keychain" || true; fi
    # Only files created by this script live in this uniquely named temporary directory.
    /usr/bin/find "$scratch" -depth -delete
}
trap cleanup EXIT
printf '%s' "$DEVELOPER_ID_P12_BASE64" | /usr/bin/base64 -D > "$scratch/cert.p12"
printf '%s' "$APPLE_API_KEY_BASE64" | /usr/bin/base64 -D > "$scratch/AuthKey.p8"
unset DEVELOPER_ID_P12_BASE64 APPLE_API_KEY_BASE64
password=$(openssl rand -hex 32)
security create-keychain -p "$password" "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$scratch/cert.p12" -f pkcs12 -k "$keychain" -P "$DEVELOPER_ID_PASSWORD" -T /usr/bin/codesign
unset DEVELOPER_ID_PASSWORD
security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" >/dev/null
unset password
identity=$(security find-identity -v -p codesigning "$keychain" |
    awk -v team="($APPLE_TEAM_ID)" '/"Developer ID Application: / && index($0, team) {print $2}')
[[ "$identity" =~ ^[0-9A-Fa-f]{40}$ ]] || {
    echo 'Expected exactly one valid Developer ID Application identity for APPLE_TEAM_ID.' >&2
    exit 1
}
codesign --force --sign "$identity" --keychain "$keychain" --options runtime --timestamp \
    --entitlements scripts/release.entitlements "$app"
codesign --verify --deep --strict --verbose=2 "$app"
[[ "$(codesign --display --verbose=4 "$app" 2>&1 | sed -n 's/^TeamIdentifier=//p')" == "$APPLE_TEAM_ID" ]]

# ZIPs are accepted for submission. The ticket must be stapled to the app itself.
ditto -c -k --keepParent "$app" "$scratch/submission.zip"
xcrun notarytool submit "$scratch/submission.zip" \
    --key "$scratch/AuthKey.p8" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER_ID" \
    --output-format json --no-progress --wait --timeout 25m > "$scratch/submission.json"
cat "$scratch/submission.json"
[[ "$(plutil -extract status raw "$scratch/submission.json")" == Accepted ]]
xcrun stapler staple "$app"
xcrun stapler validate "$app"
codesign --verify --deep --strict "$app"
spctl --assess --type execute --verbose=2 "$app"

out="$RUNNER_TEMP/release"
mkdir "$out"
prefix="Air75-Meter-$RELEASE_TAG"
ditto -c -k --sequesterRsrc --keepParent "$app" "$out/$prefix-arm64.zip"
git archive --format=zip --prefix="$prefix/" --output="$out/$prefix-source.zip" "$GITHUB_SHA"
cd "$out"
shasum -a 256 "$prefix-arm64.zip" "$prefix-source.zip" > SHA256SUMS
shasum -a 256 --check SHA256SUMS
