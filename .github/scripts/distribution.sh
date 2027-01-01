#!/bin/bash
# Shared by both signing jobs. Only report stage names and configuration errors
# to Actions. Apple's tools can include identities and key material in diagnostics.
set -euo pipefail
umask 077
exec 3>&1 >/dev/null 2>&1

stage=preflight
work_directory=
keychain_path=
original_keychains=()
profile_paths=()
restore_keychains=false

distribution_stage() {
  stage="$1"
  printf 'Distribution %s\n' "$stage" >&3
}

cleanup() {
  local status=$? failed=0 file
  trap - EXIT
  if [[ "$status" != 0 ]]; then
    printf '::error::Distribution failed during %s.\n' "$stage" >&3
  fi
  if [[ ${#profile_paths[@]} -gt 0 ]]; then
    for file in "${profile_paths[@]}"; do
      rm -f "$file" || failed=1
    done
  fi
  if [[ "$restore_keychains" == true ]]; then
    security list-keychains -d user -s "${original_keychains[@]}" || failed=1
    if [[ -f "$keychain_path" ]]; then
      security delete-keychain "$keychain_path" || failed=1
    fi
  fi
  if [[ -n "$work_directory" ]]; then
    rm -rf "$work_directory" || failed=1
  fi
  if [[ "$failed" != 0 ]]; then
    echo '::error::Could not clean up all temporary signing files.' >&3
    if [[ "$status" == 0 ]]; then status=1; fi
  fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

prepare_signing() {
  local data_var="$1" password_var="$2" variable line listing password
  if [[ "${GITHUB_ACTIONS:-}" != true || "${RUNNER_OS:-}" != macOS || "${RUNNER_ENVIRONMENT:-}" != github-hosted ]]; then
    echo '::error::Signing requires a GitHub-hosted macOS runner.' >&3
    exit 1
  fi
  for variable in APPLE_TEAM_ID APPLE_API_KEY_ID APPLE_API_ISSUER_ID APPLE_API_PRIVATE_KEY \
      RUNNER_TEMP RELEASE_TAG "$@"; do
    if [[ -z "${!variable:-}" ]]; then
      printf '::error::Missing %s.\n' "$variable" >&3
      exit 1
    fi
  done
  work_directory="$(mktemp -d "$RUNNER_TEMP/shooot.XXXXXX")"
  keychain_path="$work_directory/signing.keychain-db"
  key_path="$work_directory/AuthKey.p8"
  printf '%s\n' "$APPLE_API_PRIVATE_KEY" > "$key_path"
  printf '%s' "${!data_var}" | base64 --decode > "$work_directory/signing.p12"
  unset APPLE_API_PRIVATE_KEY "$data_var"

  distribution_stage keychain
  listing="$(security list-keychains -d user)"
  while IFS= read -r line; do
    if [[ "$line" =~ ^[[:space:]]*\"(.*)\"[[:space:]]*$ ]]; then
      original_keychains+=("${BASH_REMATCH[1]}")
    elif [[ -n "$line" ]]; then
      exit 1
    fi
  done <<< "$listing"
  [[ ${#original_keychains[@]} -gt 0 ]] || exit 1
  password="$(openssl rand -hex 32)"
  # Creating a keychain can change the search list even if the import fails.
  restore_keychains=true
  security create-keychain -p "$password" "$keychain_path"
  security set-keychain-settings -lut 7200 "$keychain_path"
  security unlock-keychain -p "$password" "$keychain_path"
  security import "$work_directory/signing.p12" -k "$keychain_path" \
    -P "${!password_var}" -T /usr/bin/codesign -T /usr/bin/productbuild -T /usr/bin/security
  unset "$password_var"
  rm "$work_directory/signing.p12"
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain_path"
  security list-keychains -d user -s "$keychain_path" "${original_keychains[@]}"
}

# Require exactly one valid identity of the requested type from the imported P12.
signing_identity() {
  local kind="$1" identity
  shift
  identity="$(security find-identity -v "$@" "$keychain_path" | awk -v team="$APPLE_TEAM_ID" -v kind="$kind" \
    '$0 ~ ("\"(" kind "):") && index($0, "(" team ")\"") { print $2 }')" || return 1
  [[ "$identity" =~ ^[A-Fa-f0-9]{40}$ ]] || return 1
  printf '%s\n' "$identity"
}

distribution_build() (
  # Keep credentials private while giving the installed app normal permissions.
  umask 022
  xcodebuild -project Shooot.xcodeproj -scheme Shooot -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$work_directory/DerivedData" \
    ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO ENABLE_HARDENED_RUNTIME=YES \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$app_identity" DEVELOPMENT_TEAM="$APPLE_TEAM_ID" "$@"
)

verify_app() {
  distribution_stage verification
  chmod -R a+rX "$1"
  codesign --verify --deep --strict "$1"
  codesign -d --entitlements - --xml "$1" > "$work_directory/signed.plist"
  python3 -B .github/scripts/verify-app.py "$@" --signed "$work_directory/signed.plist"
}
