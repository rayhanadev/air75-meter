# Releasing Air75 Meter

Use the local workflow if you can sign in to Xcode on a Mac. You can build and verify a release candidate before creating a Git tag, and keep Apple credentials off GitHub. The optional [GitHub workflow](../.github/workflows/release.yml) requires a team App Store Connect API key.

## Prepare the release commit

Update `CFBundleShortVersionString` and increment `CFBundleVersion` in [app/Info.plist](../app/Info.plist). Keep the bundle ID stable. Merge the reviewed changes and wait for [macOS CI](../.github/workflows/ci.yml). CI tests synthetic audio and produces an ad hoc signed Apple silicon build. Distribution requires a Developer ID signature and [Apple notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).

The examples use version `1.2.1`. Run the commands from the root of a clean checkout of the release commit. Record its SHA and substitute your version throughout.

```sh
git status --short
git rev-parse HEAD
```

The first command should print nothing. To repeat the CI checks on an Apple silicon Mac with full Xcode installed, run `bash scripts/check-build.sh "$(mktemp -d)/Air75 Meter.app"`.

## Sign and notarize on a Mac

1. Sign in under **Xcode → Settings → Accounts**. Select the Apple Developer Program team that will distribute the app. Check that the account has permission to use its [cloud-managed Developer ID certificate](https://developer.apple.com/help/account/certificates/cloud-managed-certificates/). The [Xcode archive export](https://developer.apple.com/videos/play/wwdc2021/10204/) handles the signing key.
2. Save notarization credentials in Keychain once. The example profile name `air75-notary` is local to this Mac. Enter the Apple Account, team ID and an app-specific password at the interactive prompts. Keep the password out of command arguments and shell history.

```sh
xcrun notarytool store-credentials air75-notary
```

3. Replace `YOURTEAMID` with the same team ID and choose a fresh output directory. The script uses the signed-in Xcode account for Developer ID export and the named Keychain profile for notarization. No Git tag is required yet.

```sh
APPLE_TEAM_ID=YOURTEAMID NOTARY_PROFILE=air75-notary bash scripts/release-local.sh "$PWD/build/release-1.2.1"
```

If notarization fails, use the submission ID and the same Keychain profile to inspect the result with `xcrun notarytool log SUBMISSION_ID --keychain-profile air75-notary`. Fix the issue before creating a draft. Use a new output directory for each attempt.

## Verify the archives

Run these checks against the final app ZIP, source ZIP and `SHA256SUMS` together. For a hosted build, download all three draft assets into one folder and set `assets` to its path. Secure timestamps and stapled tickets can differ between builds, so distribute the exact archives you verify.

```sh
tag=v1.2.1
assets="$PWD/build/release-1.2.1"
(cd "$assets" && shasum -a 256 --check SHA256SUMS)
dest=$(mktemp -d)
ditto -x -k "$assets/Air75-Meter-$tag-arm64.zip" "$dest"
codesign --verify --deep --strict --verbose=2 "$dest/Air75 Meter.app"
xcrun stapler validate "$dest/Air75 Meter.app"
spctl --assess --type execute --verbose=2 "$dest/Air75 Meter.app"
```

Confirm that all checks pass and Gatekeeper accepts the app. Test a clean install with the supported patched keyboard. Check Bluetooth reconnection, stereo peaks, mute, optional microphone switching, startup at login and Quit.

## Create a draft from local assets

Create and push a tag for the exact commit recorded before export. Use `v` followed by the short version, such as `v1.2.1`. If that tag already exists, verify the commit before proceeding. If the source changes, rebuild and verify the new candidate.

With the tag on GitHub and the GitHub CLI authenticated, use the same `tag` and `assets` variables as above.

```sh
gh release create "$tag" --verify-tag --draft --title "Air75 Meter $tag" --generate-notes \
  "$assets/Air75-Meter-$tag-arm64.zip" "$assets/Air75-Meter-$tag-source.zip" "$assets/SHA256SUMS"
```

Review the source archive, license notices and release notes, including the [compatible keyboard firmware](HARDWARE.md). Publish the draft manually when ready.

## Optional GitHub-hosted signing

Use this path instead of the local export and upload when the team has authorized a dedicated App Store Connect API key for cloud-managed Developer ID signing and notarization. Xcode and `notarytool` authenticate with the same team key.

1. Protect the default branch and release tags. In **Settings → Environments**, create `release`, restrict deployments to the default branch and select trusted reviewers. [GitHub environment protections](https://docs.github.com/en/actions/reference/workflows-and-actions/deployments-and-environments) depend on the plan and repository visibility. If the needed controls are unavailable, use the local workflow.
2. Configure the following values in that environment. Treat the Base64 value as private key material. Keep it out of repository files, logs and issues.

| Name | Environment setting | Value |
| --- | --- | --- |
| `APPLE_TEAM_ID` | Variable | Apple Developer team ID |
| `APPLE_API_KEY_BASE64` | Secret | Single-line Base64 of the complete team API key file (`.p8`) |
| `APPLE_API_KEY_ID` | Secret | App Store Connect key ID |
| `APPLE_API_ISSUER_ID` | Secret | App Store Connect team issuer UUID |

3. Tag the reviewed default-branch commit and push the tag **before** starting the workflow. A tag push alone does not run signing. The version tag must point at the selected commit.
4. As a repository administrator, choose **Actions → Prepare signed draft → Run workflow** on the default branch. Review the requested deployment before approving it.
5. Verify the draft assets using the checks above and review the release notes. Only the draft job has write access to repository contents. Publication is manual.
