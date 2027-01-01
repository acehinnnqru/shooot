#!/bin/bash
# Sourced by release-macos.sh and the local upgrade test. Ordinary Xcode
# archives (including TestFlight) never resolve, link or embed Sparkle.
set -euo pipefail

build_direct() (
  umask 022
  mkdir -p "$1"
  local work sparkle contents
  work="$(cd "$1" && pwd)"
  shift
  sparkle="$(cd "${SPARKLE_DIR:?}" && pwd)"
  python3 -B .github/scripts/updates.py "$work" "${SPARKLE_PUBLIC_KEY:?}"
  xcodebuild -project Shooot.xcodeproj -scheme Shooot -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$work/DerivedData" \
    ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO ENABLE_HARDENED_RUNTIME=YES \
    SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) SHOOOT_DIRECT' \
    FRAMEWORK_SEARCH_PATHS="\"$sparkle\"" OTHER_LDFLAGS='$(inherited) -framework Sparkle' \
    LD_RUNPATH_SEARCH_PATHS='$(inherited) @executable_path/../Frameworks' \
    INFOPLIST_FILE="$work/Direct.plist" CODE_SIGN_ENTITLEMENTS="$work/Direct.entitlements" \
    "$@" build
  contents="$work/DerivedData/Build/Products/Release/Shooot.app/Contents"
  ditto "$sparkle/Sparkle.framework" "$contents/Frameworks/Sparkle.framework"
  cp "$sparkle/LICENSE" "$contents/Resources/Sparkle-LICENSE.txt"
)

sign_direct() (
  umask 022
  local app="$1" framework helpers
  shift
  framework="$app/Contents/Frameworks/Sparkle.framework"
  helpers="$framework/Versions/Current"
  # Sign from the inside out. Retain Xcode's expanded sandbox entitlements.
  for target in "$helpers/XPCServices/Installer.xpc" "$helpers/XPCServices/Downloader.xpc" \
      "$helpers/Autoupdate" "$helpers/Updater.app" "$framework"; do
    codesign --force --options runtime "$@" "$target"
  done
  codesign --force --options runtime "$@" --preserve-metadata=entitlements "$app"
)

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  build_direct "$1" CODE_SIGNING_ALLOWED=NO
fi
