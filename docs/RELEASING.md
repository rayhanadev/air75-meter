# Releasing Air75 Meter

[macOS CI](../.github/workflows/ci.yml) runs tests, builds an ad hoc signed app and checks the Xcode archive layout. Release signing and notarization run from a maintainer’s Mac. GitHub needs no Apple credentials.

## Prepare the Mac

Use an Apple silicon Mac with full Xcode, Python 3, and a current Rust toolchain with Cargo. Sign in to Xcode with an Apple Developer Program account that can use the team’s [cloud-managed Developer ID certificate](https://developer.apple.com/help/account/certificates/cloud-managed-certificates/). [Xcode’s archive export](https://developer.apple.com/videos/play/wwdc2021/10204/) handles signing.

Store the [notarization credentials](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) in Keychain once. Enter the Apple Account, team ID and app-specific password at the interactive prompts. The example uses `air75-notary` as the local profile name.

```sh
xcrun notarytool store-credentials air75-notary
```

## Build from the release commit

Update `CFBundleShortVersionString` and increment `CFBundleVersion` in [Info.plist](../app/Resources/Info.plist). Keep the bundle ID stable. Review the [firmware checks](../firmware/README.md) and wait for CI on the release commit.

Start at the root of a clean checkout. The examples use version `1.3.0`. Replace `YOURTEAMID` with the team ID used for the Keychain profile. Choose a new output directory on every attempt. You can build before tagging.

```sh
commit=$(git rev-parse HEAD)
version=1.3.0
tag="v$version"
assets="$PWD/build/release-$version"
APPLE_TEAM_ID=YOURTEAMID NOTARY_PROFILE=air75-notary bash scripts/release-local.sh "$assets"
```

The script builds and tests a fresh copy of the committed source. It verifies the Developer ID signature, team, timestamp, hardened runtime and microphone entitlement before submitting the app to Apple. After acceptance it staples the ticket, checks the extracted app with Gatekeeper, and writes two ZIP files and `SHA256SUMS`.

If the wait times out, check the printed submission ID with `xcrun notarytool info SUBMISSION_ID --keychain-profile air75-notary`. For a rejection, use `xcrun notarytool log SUBMISSION_ID --keychain-profile air75-notary` to investigate.

## Check the candidate

```sh
(cd "$assets" && shasum -a 256 --check SHA256SUMS)
dest=$(mktemp -d)
ditto -x -k "$assets/Air75-Meter-$tag-arm64.zip" "$dest"
codesign --verify --deep --strict --verbose=2 "$dest/Air75 Meter.app"
xcrun stapler validate "$dest/Air75 Meter.app"
spctl --assess --type execute --verbose=2 "$dest/Air75 Meter.app"
```

Confirm all checks pass. Review the source archive and bundled license notices. Test a clean install on a Mac with a [supported keyboard](HARDWARE.md). Test switching from USB to Bluetooth and back during playback and silence, including Bluetooth while charging over USB. Verify the connection label, theme, Caps Lock pause and resume, stereo peaks, output mute, optional microphone switching, startup at login and Quit. Keep the exact ZIP files you tested.

## Create a draft

Create a tag for the recorded commit and push it. If the tag already exists, verify that it points to the same commit. Rebuild and test if the source changes.

```sh
git tag -a "$tag" "$commit" -m "Air75 Meter $tag" &&
  git push origin "refs/tags/$tag"
```

With the GitHub CLI authenticated, check the remote tag and attach the verified assets. This leaves the release unpublished.

```sh
repo=$(gh repo view --json nameWithOwner --jq .nameWithOwner)
test "$(gh api "repos/$repo/commits/refs%2Ftags%2F$tag" --jq .sha)" = "$commit" &&
  gh release create "$tag" --repo "$repo" --verify-tag --draft \
    --title "Air75 Meter $tag" --generate-notes \
    "$assets/Air75-Meter-$tag-arm64.zip" "$assets/Air75-Meter-$tag-source.zip" "$assets/SHA256SUMS"
```

Check the draft’s version, supported keyboard model, firmware requirements and recovery instructions before publishing manually.
