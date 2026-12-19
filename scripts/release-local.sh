#!/bin/bash
# Local releases use the signed-in Xcode account and a notarytool Keychain profile.
set +x
set -euo pipefail
umask 077
[[ -z "${GITHUB_ACTIONS:-}" ]] || { echo "Run this on a local Mac." >&2; exit 1; }
: "${APPLE_TEAM_ID:?Set APPLE_TEAM_ID to your Apple Developer team}"
: "${NOTARY_PROFILE:?Set NOTARY_PROFILE to a notarytool Keychain profile}"
out="${1:?Pass a fresh release directory}"
[[ "$out" == /* ]] || out="$PWD/$out"
cd "$(dirname "$0")/.."
[[ ! -e "$out" && ! -L "$out" ]] || { echo "Choose a new output directory." >&2; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo "Commit or set aside local changes first." >&2; exit 1; }
commit=$(git rev-parse HEAD)
echo "Preparing Air75 Meter from $commit"
xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" --output-format json >/dev/null
stage=$(mktemp -d)
trap '/usr/bin/find "$stage" -depth -delete' EXIT
# Build exactly the tracked source that will be included in the source ZIP.
mkdir "$stage/source"
git archive "$commit" | tar -xf - -C "$stage/source"
bash "$stage/source/scripts/check-build.sh" "$stage/Air75 Meter.app"
bash scripts/sign-release.sh --local "$stage" "$out" "$commit"
