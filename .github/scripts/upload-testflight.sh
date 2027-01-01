#!/bin/bash
set -euo pipefail
source .github/scripts/distribution.sh

prepare_signing APP_STORE_CERTIFICATES_BASE64 APP_STORE_CERTIFICATES_PASSWORD \
  APP_STORE_PROVISIONING_PROFILE_BASE64
distribution_stage app-identity
app_identity="$(signing_identity 'Apple Distribution|3rd Party Mac Developer Application')"
distribution_stage installer-identity
installer_identity="$(signing_identity '3rd Party Mac Developer Installer|Mac Installer Distribution')"

distribution_stage provisioning
printf '%s' "$APP_STORE_PROVISIONING_PROFILE_BASE64" | base64 --decode > "$work_directory/profile.provisionprofile"
unset APP_STORE_PROVISIONING_PROFILE_BASE64
security cms -D -i "$work_directory/profile.provisionprofile" > "$work_directory/profile.plist"
profile_uuid="$(python3 -B .github/scripts/testflight.py "$work_directory/profile.plist" \
  "$APPLE_TEAM_ID" com.acehinnnqru.Shooot "$app_identity" "$installer_identity" "$work_directory/ExportOptions.plist")"

# Track only new copies. Never replace or delete a runner's existing profile.
for directory in "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles" \
    "$HOME/Library/MobileDevice/Provisioning Profiles"; do
  mkdir -p "$directory"
  profile="$directory/$profile_uuid.provisionprofile"
  if [[ -L "$profile" ]]; then
    exit 1
  elif [[ -e "$profile" ]]; then
    [[ -f "$profile" ]] || exit 1
    cmp -s "$work_directory/profile.provisionprofile" "$profile" || exit 1
    continue
  fi
  profile_paths+=("$profile")
  cp "$work_directory/profile.provisionprofile" "$profile"
done

distribution_stage archive
archive_path="$work_directory/Shooot.xcarchive"
distribution_build -archivePath "$archive_path" PROVISIONING_PROFILE_SPECIFIER="$profile_uuid" \
  ENABLE_APP_SANDBOX=YES OTHER_CODE_SIGN_FLAGS="--keychain \"$keychain_path\"" archive
app="$archive_path/Products/Applications/Shooot.app"
cmp "$work_directory/profile.provisionprofile" "$app/Contents/embedded.provisionprofile"
verify_app "$app" --profile "$work_directory/profile.plist"

distribution_stage upload
(
  umask 022
  xcodebuild -exportArchive -archivePath "$archive_path" -exportPath "$work_directory/export" \
    -exportOptionsPlist "$work_directory/ExportOptions.plist" -authenticationKeyPath "$key_path" \
    -authenticationKeyID "$APPLE_API_KEY_ID" -authenticationKeyIssuerID "$APPLE_API_ISSUER_ID"
)
