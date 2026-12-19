# Releasing Air75 Meter

[macOS CI](../.github/workflows/ci.yml) runs the offline tests and builds an ad hoc signed Apple silicon app on pushes to `main` and on pull requests. It uses no Apple credentials and opens no audio devices or keyboards. To run the same checks on an Apple silicon Mac with Xcode installed, use a fresh output path.

```sh
bash scripts/check-build.sh "$(mktemp -d)/Air75 Meter.app"
```

[Prepare signed draft](../.github/workflows/release.yml) is a separate manual workflow. It produces a notarized app ZIP, a source ZIP from the same commit, and `SHA256SUMS`. It stops at a draft GitHub release. A green CI result alone says nothing about notarization. The app ZIP contains no firmware or USB updater.

## One-time setup

1. Use an Apple Developer Program team with a valid **Developer ID Application** certificate and its matching private key. Export the identity as a password-protected PKCS#12 file. An Apple Development certificate supports local testing only. See [Apple’s distribution requirements](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).
2. Create a team App Store Connect API key authorized for notarization. Keep its private `.p8` file, key ID and issuer ID together in secure storage. This workflow expects a team key because it passes an issuer ID.
3. Protect the default branch and release tags. In **Settings → Environments**, create a GitHub environment named `release`. Restrict deployments to the default branch and select trusted release reviewers. Enable independent review if a second maintainer is available. [GitHub's environment protections](https://docs.github.com/en/actions/reference/workflows-and-actions/deployments-and-environments) vary by plan and repository visibility. Keep signing credentials out of repository-wide secrets.
4. Add the settings below to that environment. Encode each file as single-line Base64 on a trusted machine. Base64 carries the original key material. Never paste those values into logs, issues or commits.

| Name | Environment setting | Value |
| --- | --- | --- |
| `APPLE_TEAM_ID` | Variable | Apple Developer team ID for the signing identity |
| `DEVELOPER_ID_P12_BASE64` | Secret | Base64 of the exported `.p12` file |
| `DEVELOPER_ID_PASSWORD` | Secret | Password used for that export |
| `APPLE_API_KEY_BASE64` | Secret | Base64 of the complete `.p8` file |
| `APPLE_API_KEY_ID` | Secret | App Store Connect key ID |
| `APPLE_API_ISSUER_ID` | Secret | Team API issuer UUID |

The [signing script](../scripts/sign-release.sh) imports the identity into a temporary keychain on a GitHub-hosted Mac. It checks the team, enables the hardened runtime with [audio input](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.device.audio-input), requests a secure timestamp and submits the app to Apple. Only an accepted ticket proceeds to stapling and Gatekeeper assessment. The job removes its temporary keychain and credentials on exit. Only the separate draft job has write access to repository contents.

## Prepare a version

1. Update both version fields in [app/Info.plist](../app/Info.plist). Increment `CFBundleVersion` and set `CFBundleShortVersionString` to the intended version. Keep the bundle ID stable.
2. Merge the reviewed change and wait for CI. Tag that exact default-branch commit with the short version prefixed by `v`, for example `v1.2.1`. Push the tag before running the workflow. A tag push alone does not run signing.
3. As a repository administrator, choose **Actions → Prepare signed draft → Run workflow** on the default branch. The tag must still resolve to the selected commit. Review the requested deployment before approving it.
4. Download the three draft assets into the same folder. Verify them on a Mac. Substitute the actual tag in the example.

```sh
tag=v1.2.1
shasum -a 256 --check SHA256SUMS
dest=$(mktemp -d)
ditto -x -k "Air75-Meter-$tag-arm64.zip" "$dest"
codesign --verify --deep --strict --verbose=2 "$dest/Air75 Meter.app"
xcrun stapler validate "$dest/Air75 Meter.app"
spctl --assess --type execute --verbose=2 "$dest/Air75 Meter.app"
```

5. Test a clean install with the supported patched keyboard. Check Bluetooth reconnect, stereo peaks, mute, optional microphone switching, startup at login and Quit. Review the source archive, license notices and release notes. State the compatible firmware explicitly. Publish the draft manually when ready.

The source archive identifies the build inputs. Secure timestamps and notarization tickets make separately signed ZIPs differ. If notarization fails, check the submission ID with `xcrun notarytool log` using an authorized profile. If a draft already exists, review it before retrying. The workflow does not replace existing releases.
