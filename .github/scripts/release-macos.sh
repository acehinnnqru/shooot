#!/bin/bash
set -euo pipefail
source .github/scripts/distribution.sh
source .github/scripts/build-direct.sh

prepare_signing DEVELOPER_ID_CERTIFICATE_BASE64 DEVELOPER_ID_CERTIFICATE_PASSWORD SPARKLE_DIR SPARKLE_PUBLIC_KEY
distribution_stage developer-id-identity
app_identity="$(signing_identity 'Developer ID Application' -p codesigning)"

distribution_stage build
build_direct "$work_directory" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$app_identity" \
  DEVELOPMENT_TEAM="$APPLE_TEAM_ID" PROVISIONING_PROFILE_SPECIFIER= CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
  OTHER_CODE_SIGN_FLAGS="--timestamp --keychain \"$keychain_path\""
app="$work_directory/DerivedData/Build/Products/Release/Shooot.app"
distribution_stage sparkle-signing
sign_direct "$app" --sign "$app_identity" --keychain "$keychain_path" --timestamp
verify_app "$app" --direct-key "$SPARKLE_PUBLIC_KEY"

notarize() {
  local submission="$work_directory/submission.json"
  distribution_stage "$1-notarization"
  xcrun notarytool submit "$2" --key "$key_path" --key-id "$APPLE_API_KEY_ID" \
    --issuer "$APPLE_API_ISSUER_ID" --wait --timeout 30m --output-format json > "$submission"
  [[ "$(plutil -extract status raw -o - "$submission")" == Accepted ]] || exit 1
  distribution_stage "$1-stapling"
  xcrun stapler staple "$3"
  xcrun stapler validate "$3"
}

# Staple the ticket to the app before creating either final download.
distribution_stage app-compression
ditto -c -k --sequesterRsrc --keepParent "$app" "$work_directory/notarization.zip"
notarize app "$work_directory/notarization.zip" "$app"
spctl --assess --type execute "$app"

distribution_stage packaging
assets="$RUNNER_TEMP/shooot-assets"
mkdir "$assets"
mkdir -m 755 "$work_directory/dmg-root"
zip="$assets/Shooot-$RELEASE_TAG-universal.zip"
dmg="$assets/Shooot-$RELEASE_TAG-universal.dmg"
ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"
ditto "$app" "$work_directory/dmg-root/Shooot.app"
ln -s /Applications "$work_directory/dmg-root/Applications"
diskutil image create from --volumeName Shooot --format UDZO "$work_directory/dmg-root" "$dmg"
codesign --force --sign "$app_identity" --keychain "$keychain_path" --timestamp "$dmg"
codesign --verify --strict "$dmg"
notarize dmg "$dmg" "$dmg"
spctl --assess --type open --context context:primary-signature "$dmg"

distribution_stage zip-verification
ditto -x -k "$zip" "$work_directory/zip-check"
codesign --verify --deep --strict "$work_directory/zip-check/Shooot.app"
xcrun stapler validate "$work_directory/zip-check/Shooot.app"
