# Publishing Shooot updates

Shooot uses [Sparkle 2](https://sparkle-project.org/documentation/) for direct distribution. Release builds look for a signed feed at `https://acehinnnqru.github.io/shooot/appcast.xml`. The feed links to versioned downloads on GitHub Releases. Builds without a valid HTTPS feed URL and Ed25519 public key skip updater startup and hide the update commands.

## Test an update locally

Run `python3 Tests/SparkleSmoke.py` from the repository root on a Mac that can build Shooot. The test launches two instances in sequence with a disposable bundle identifier, signing key and loopback feed. A modified feed must trigger no download. A valid feed must download the DMG, keep the running version intact and install the new build on normal quit. The test checks the installed executable and code signature.

The script keeps its test applications in a temporary directory, uses no production Sparkle key and publishes nothing. It requires a logged-in desktop session, Xcode and GitHub SSH access for the package dependency.

## Set up signing

Resolve the package from the repository root. Swift Package Manager needs GitHub SSH access. The package includes the signing tools.

```sh
xcodebuild -resolvePackageDependencies -project Shooot.xcodeproj -scheme Shooot \
  -derivedDataPath .build/DerivedData -scmProvider system
bin="$PWD/.build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin"
account=com.acehinnnqru.Shooot
"$bin/generate_keys" --account "$account"
```

Run the last command once on the signing Mac. It stores the private key in the login keychain. Keep a secure backup following [Sparkle’s key management instructions](https://sparkle-project.org/documentation/#eddsa-ed25519-signatures). Never put the private key in the project or the download directory.

## Build a release

Increase `CURRENT_PROJECT_VERSION` for every release. Sparkle compares this build number even if the marketing version has changed. Substitute your release version and build number below.

```sh
set -eu
version=0.1.2
build=2
public_key="$("$bin/generate_keys" --account "$account" -p)"
test -n "$public_key"
xcodebuild archive -project Shooot.xcodeproj -scheme Shooot -configuration Release \
  -derivedDataPath .build/DerivedData -archivePath .build/Shooot.xcarchive \
  SPARKLE_PUBLIC_ED_KEY="$public_key" \
  MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build"
```

Override `SPARKLE_FEED_URL` for a different HTTPS host. Keep Debug and Release feeds separate because their bundle identifiers differ. Use Xcode Organizer to distribute the archive with Developer ID, notarize it and export the stapled app. This signs the [sandbox helpers](https://sparkle-project.org/documentation/sandboxing/) inside Sparkle as well.

## Sign and publish

Point `app` at the exported app. Use a fresh directory per build so a stale ZIP cannot be included by mistake.

```sh
set -eu
app=/path/to/exported/Shooot.app
feed=https://acehinnnqru.github.io/shooot/appcast.xml
downloads="https://github.com/acehinnnqru/shooot/releases/download/v$version/"
out=".build/update-$build"
mkdir "$out"
codesign --verify --deep --strict "$app"
xcrun stapler validate "$app"
plist="$app/Contents/Info.plist"
test "$(plutil -extract CFBundleVersion raw "$plist")" = "$build"
test "$(plutil -extract SUFeedURL raw "$plist")" = "$feed"
test "$(plutil -extract SUPublicEDKey raw "$plist")" = "$public_key"
ditto -c -k --sequesterRsrc --keepParent "$app" "$out/Shooot-v$version-universal.zip"
"$bin/generate_appcast" --account "$account" --download-url-prefix "$downloads" "$out"
"$bin/sign_update" --account "$account" --verify "$out/appcast.xml"
```

Upload the ZIP to GitHub Release `v$version` first, then publish the generated `appcast.xml` at the root of the GitHub Pages site. For DMG distribution, put the final signed, notarized and stapled DMG in the fresh directory in place of the ZIP and upload that same file. The app verifies the feed signature, bundle identifier and archive signature before extraction. Re-run the signing tools after any edit. Keep earlier archives available for clients that have already checked for an update.

Test from an older configured build in Applications. Choose **Check for Updates…**, install the update and confirm the new build number in Settings. To test automatic installation, leave both switches on and quit normally after the next background download.
