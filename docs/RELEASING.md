# Releasing Shooot

Run [Bump version and release](../.github/workflows/bump-version.yml) from
`main` after completing the [setup](#one-time-setup). Both `test` (the default) and
`stable` publish downloads on GitHub and upload builds to TestFlight. Only stable
releases qualify for GitHub’s **Latest** label and the [Sparkle feed](updates.md).
To check a build without publishing, run [CI](../.github/workflows/ci.yml).

## Release workflow

Select **Actions → Bump version and release → Run workflow** and choose
`main` for both channels. The workflow always runs the version tools from
`main`. The channel selects the source code to publish.

### Test the current dev branch

Review the remote `dev` head, especially the workflows and scripts that will
run with signing credentials. It must include the latest `main`. Choose
`test` to create a commit that changes only the Xcode version settings on
top of that exact `dev` head. Only the new lightweight tag points to this
commit. Both branches stay unchanged. Repeat after further changes to `dev`.

### Publish a stable release

1. Resolve outstanding [topic PRs](DEVELOPMENT.md#topic-pull-requests)
   targeting `dev`. Pause new topic PRs and merges until the stable version
   commit lands on `main`.
2. Open a draft PR from `dev` into `main`. Mark it **Ready for review** to
   [run CI](DEVELOPMENT.md#validation). If the head changes, return to draft
   and mark it ready again. Wait for checks and required reviews.
3. Use **Create a merge commit**. Verify that `main` contains the tested head
   and that GitHub deleted `dev`. If `dev` remains and no open PR targets it,
   set `merged_head_sha` to the PR's tested head SHA. With an SSH `origin`,
   run `git push --force-with-lease="refs/heads/dev:${merged_head_sha:?}" origin :refs/heads/dev`.
   If the lease fails, leave the newer branch intact.
4. Choose `stable`. The workflow verifies that `main` contains the latest
   test source and publishes the code on `main`. It pushes the version
   commit and tag atomically. Leave `dev` absent until the next topic PR.

### Ship an urgent hotfix

Start `hotfix/*` from the latest remote `main` and include only the urgent
fix. Follow the same draft, CI and merge steps into `main`. Outside a test
cycle, use `stable` and `patch` for a patch release. During a test cycle,
include the fix in that cycle. Bring the updated `main` back into an existing
`dev` through a non-draft merge PR before the next test. Leave an absent
`dev` alone.

## One-time setup

1. Merge the workflows and scripts into `main` before using the new test channel.
   Check that the channel prompt says **Test publishes dev**. The previous
   workflow pushed test commits to `main`. Restrict changes to release tags,
   workflows and the code on `dev` to trusted maintainers.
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

## Version history

The first release uses the project's current version. The original
`v0.1.0-test.1` (build 2) was committed on `main`. Its tag remains valid
and the next test from `dev` continues with build 3.

After a test release, choose `test` again to increment the suffix or `stable`
to publish the same numeric version. The `patch`, `minor` or `major` selection
only applies after a stable release.

| Previous tag | Selection | Next tag |
| --- | --- | --- |
| None | `stable` | `v0.1.0` |
| `v0.1.0-test.1` | `test` | `v0.1.0-test.2` |
| `v0.1.0-test.2` | `stable` | `v0.1.0` |
| `v0.1.0` | `minor`, `test` | `v0.2.0-test.1` |

Each tag reserves the next `CURRENT_PROJECT_VERSION`, even if distribution
fails. The workflow previews the exact message and diff, tests the version
tools and checks the signing configuration. Before pushing, it compares the
source, tag and staged tree to the preview and rechecks the relevant remote
branch heads. Start a fresh run if they changed.

Reserve `v*` for the release workflow. Stable and older on-branch test commits
must be reachable from `main`. New test commits identify their sole parent
with a `Shooot-Test-Source` trailer. Validation checks that the parent is on
`dev` or `main` and only the version settings changed. This allows retries
after promotion and deletion of `dev`.

## Distribution

The tag push starts [Release macOS app](../.github/workflows/release.yml).
It tests the tag once, then both jobs use that exact commit to build universal
apps for Apple silicon and Intel.

- **GitHub Release** signs and [notarizes](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)
  Shooot and the DMG. It verifies the stapled tickets and Gatekeeper assessments
  before publishing `Shooot-<tag>-universal.zip` and `Shooot-<tag>-universal.dmg`.
  The final DMG also has a Sparkle signature in a matching `.dmg.sig` asset.
  GitHub marks test releases as prereleases.
- **Publish the signed update feed** refreshes GitHub Pages after the stable
  download becomes available, independently of TestFlight processing.
- **TestFlight** [uploads the archive](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/)
  with the tagged build number. Check **App Store Connect → Shooot → TestFlight**
  for processing, export compliance questions and tester access. Configure automatic
  distribution for your internal group if needed. Submit builds for external
  testing review and App Store review manually.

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
