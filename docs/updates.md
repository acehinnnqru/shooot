# Shooot updates

The [GitHub downloads](https://github.com/acehinnnqru/shooot/releases) use
[Sparkle 2](https://sparkle-project.org/documentation/) to install stable
releases. They check a signed feed at
`https://acehinnnqru.github.io/shooot/appcast.xml`. TestFlight, App Store and
ordinary Xcode builds omit the updater, its framework, its Info.plist settings
and its [sandbox exceptions](https://sparkle-project.org/documentation/sandboxing/).

## Configure the first release

Follow the [release guide](RELEASING.md) for Apple signing and GitHub Pages.
The Apple signing identity and the Sparkle update key serve different purposes.
Keep the same Sparkle key across releases so existing installations can verify
new updates.

On the signing Mac, use the pinned tools to create a Shooot key once.

```sh
export SPARKLE_DIR="$PWD/.build/sparkle"
bash .github/scripts/prepare-sparkle.sh
"$SPARKLE_DIR/bin/generate_keys" --account com.acehinnnqru.Shooot
```

The key lives in the login keychain. Back it up securely. To configure the
`SPARKLE_PRIVATE_KEY` Actions secret, export the base64-encoded 32-byte seed with
`generate_keys --account com.acehinnnqru.Shooot -x <private-file>` to a private
directory outside the checkout. Supply the file contents to GitHub through
standard input, then remove the temporary export. Keep the seed out of logs,
the app and the Pages directory. See [Sparkle key management](https://sparkle-project.org/documentation/#eddsa-ed25519-signatures)
before changing a key.

## How a release reaches users

1. The direct build derives the public key, compiles with `SHOOOT_DIRECT` and
   embeds the pinned framework. It signs the XPC services, updater, framework
   and app with the same Developer ID Application identity.
2. After notarization and stapling, the release job signs the final DMG with
   Sparkle and verifies the signature before uploading the DMG, its `.sig`
   file and a ZIP to GitHub Releases.
3. For stable tags, the Pages job downloads the latest stable DMG and its
   signature, verifies the download, reads the build number from its tag,
   then signs and verifies `appcast.xml`. Only the feed goes to GitHub Pages.
   Retrying an earlier release still selects the latest stable version.

Every GitHub download follows the stable feed, including manually installed
`test` releases. The `-test.N` suffix only appears in the Git tag and release
downloads. The app and the feed use the numeric build number
(`CFBundleVersion` and `sparkle:version`) to decide whether to update.
A stable build can therefore replace a test build with the same marketing version.
The app requires a signed feed for its own bundle identifier and verifies
the download before extracting it.

## Test locally

Run `python3 -B Tests/SparkleSmoke.py` from the checkout on a Mac with a
logged-in desktop session and a working Apple Development identity for Xcode.
The test uses the release scripts, a disposable bundle ID, a temporary Sparkle
key and a loopback HTTP server. The build embeds the production HTTPS URL.
Only the test processes receive a loopback override.

A modified feed must trigger no download. A valid feed must download the DMG,
keep build 3 running and install build 4 on normal quit. Both builds use the
marketing version `0.1.0` to exercise a test-to-stable upgrade. The test
compares the installed executable with the signed download and verifies the
code signature. It publishes nothing. To reuse a verified local download of
the tools, set `SPARKLE_DIR` to its absolute directory before starting the test.
