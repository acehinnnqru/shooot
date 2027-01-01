# Releasing Shooot

Run [Bump version and release](../.github/workflows/bump-version.yml) from the
default branch after completing the setup below. The default selection creates
`v0.1.0-alpha.1` (build 2) on a fresh repository with project version `0.1.0`
and build 1. Every channel, including alpha, publishes downloads and uploads to
TestFlight. Only stable releases update the [Sparkle feed](updates.md).
For a check without publishing, run [CI](../.github/workflows/ci.yml).

## One-time setup

1. Merge the workflows and scripts into the default branch. Tags must include the
   scripts. Restrict release tags and changes to the workflows to trusted maintainers.
2. Register the explicit macOS App ID `com.acehinnnqru.Shooot` and create the
   matching app in App Store Connect. Create a [Mac App Store Connect profile](https://developer.apple.com/help/account/provisioning-profiles/create-an-app-store-provisioning-profile/)
   with the app distribution certificate used below. The Debug ID and profiles
   for other apps will fail validation.
3. In Keychain Access, export the [signing certificates](https://developer.apple.com/help/account/certificates/certificates-overview/)
   **with their private keys** as two password-protected P12 files. Use the same
   Apple team for both exports and a team API key authorized to upload builds
   and submit apps for notarization. Record the key ID and issuer ID for the
   [App Store Connect team key](https://developer.apple.com/help/app-store-connect/get-started/app-store-connect-api/).
   Shooot needs no Developer ID provisioning profile for its current capabilities.
4. For automatic version bumps, add a dedicated [SSH deploy key](https://docs.github.com/en/authentication/connecting-to-github-with-ssh/managing-deploy-keys)
   to this repository under **Settings → Deploy keys** with write access. The
   branch and tag rules must allow the key to push a version commit and tag.
   The workflow uses SSH for the atomic push. It never force-pushes.
5. Choose **Settings → Pages → Source → GitHub Actions** and allow release tags
   and the default branch to deploy to the **github-pages** environment.
   This workflow publishes only the feed at the site root. Prepare the
   [Shooot update signing key](updates.md#configure-the-first-release).
6. Set the repository secrets below in **Settings → Secrets and variables
   → Actions**. Keep credentials outside the checkout and use standard input
   to avoid putting secrets in shell history. For example, run
   `base64 -i /path/to/direct.p12 | gh secret set DEVELOPER_ID_CERTIFICATE_BASE64 --repo acehinnnqru/shooot`
   from an authenticated GitHub CLI.

| Secret | Value |
| --- | --- |
| `RELEASE_DEPLOY_KEY` | Complete private SSH key for the writable deploy key, with line breaks and no passphrase. Only the version bump uses it. |
| `SPARKLE_PRIVATE_KEY` | Base64-encoded 32-byte Ed25519 seed from the Shooot keychain export. |
| `APPLE_TEAM_ID` | Apple Developer team ID. |
| `APPLE_API_KEY_ID` | App Store Connect team API key ID. |
| `APPLE_API_ISSUER_ID` | Issuer UUID for the team API key. |
| `APPLE_API_PRIVATE_KEY` | Full text of the API key's `.p8` file including header, footer and line breaks. |
| `DEVELOPER_ID_CERTIFICATE_BASE64` | Base64 of the P12 containing one **Developer ID Application** identity for GitHub downloads. |
| `DEVELOPER_ID_CERTIFICATE_PASSWORD` | Password for the Developer ID P12. |
| `APP_STORE_CERTIFICATES_BASE64` | Base64 of one P12 containing both **Apple Distribution** (or **Mac App Distribution**) and **Mac Installer Distribution** identities. |
| `APP_STORE_CERTIFICATES_PASSWORD` | Password for the combined App Store P12. |
| `APP_STORE_PROVISIONING_PROFILE_BASE64` | Base64 of Shooot's distribution `.provisionprofile`. Regenerate it when rotating the app distribution certificate. |

The signing jobs run on the [GitHub-hosted Xcode 27 image](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md)
with Xcode 27.1. Each job imports only its own signing identities into a temporary
keychain, restores the search list and removes the temporary files on exit.
The GitHub publication step uses the automatic `GITHUB_TOKEN`.

## Release a version

Choose **Actions → Bump version and release → Run workflow**. Select `alpha`,
`beta`, `rc` or `stable`. The first release uses the project's numeric version.
After a stable tag, select `patch`, `minor` or `major` to start a new version.
Within a prerelease cycle the numeric version stays fixed. Repeat a channel to
increment its suffix or move forward, skipping stages as needed.

| Previous tag | Selection | Next tag |
| --- | --- | --- |
| `v0.1.0-alpha.1` | alpha | `v0.1.0-alpha.2` |
| `v0.1.0-alpha.2` | beta | `v0.1.0-beta.1` |
| `v0.1.0-beta.1` | stable | `v0.1.0` |
| `v0.1.0` | minor, rc | `v0.2.0-rc.1` |

Each bump increments `CURRENT_PROJECT_VERSION` by one. Check for previous manual
uploads before the first release so the build number is still available. The
workflow checks that the secrets are present, the staged project change matches
the preview and the default branch is still at the validated commit before pushing.
A manual `v*` tag push also triggers [Release macOS app](../.github/workflows/release.yml).
Reserve that namespace for commits on the default branch with matching versions
and sequential builds.

Follow the separate **Release macOS app** run. It tests the tag once, then both
jobs use that exact commit to build universal apps for Apple silicon and Intel.

- **GitHub Release** signs and [notarizes](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)
  Shooot and the DMG. It verifies the stapled tickets and Gatekeeper assessments
  before publishing `Shooot-<tag>-universal.zip` and `Shooot-<tag>-universal.dmg`.
  The final DMG also has a Sparkle signature in a matching `.dmg.sig` asset.
  Prereleases stay out of Latest and the automatic update feed.
- **Publish the signed update feed** refreshes GitHub Pages after the stable
  download becomes available, independently of TestFlight processing.
- **TestFlight** [uploads the archive](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/)
  with the tagged build number. Check **App Store Connect → Shooot → TestFlight**
  for processing, export compliance questions and tester access. Configure automatic
  distribution for your internal group if needed. External beta review and App Store
  submission remain manual.

## Retry an existing tag

- If the stable downloads are public but Pages failed, run
  [Publish the signed update feed](../.github/workflows/updates.yml) on the
  default branch with the published tag. This verifies the latest stable DMG
  and rebuilds the feed without replacing any downloads.
- For TestFlight alone, run [Upload macOS app to TestFlight](../.github/workflows/testflight.yml)
  on the default branch and enter the tag. Check App Store Connect first. If Apple
  already accepted the build, use a new build number for a replacement.
- For GitHub alone, run **Release macOS app** with the tag and select
  **Retry GitHub Release without another TestFlight upload**. An interrupted
  draft can resume. Published downloads are never overwritten.
- If both failed before publication or upload, rerun **Release macOS app** with
  the existing tag and the checkbox cleared. If code needs fixing, create a new
  version after merging the fix. Keep the old tag in place.
