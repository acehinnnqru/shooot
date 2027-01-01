#!/bin/bash
set -euo pipefail

xcode_version="$(xcodebuild -version)"
echo "$xcode_version"
if [[ "${xcode_version%%$'\n'*}" != "Xcode 27.1" ]]; then
  echo '::error::Select Xcode 27.1 with DEVELOPER_DIR.'
  exit 1
fi

if [[ "${1:-}" == --release ]]; then
  commit="$(git rev-parse --verify HEAD)"
  tagged="$(git rev-parse --verify "refs/tags/$RELEASE_TAG^{commit}")"
  if [[ "$commit" != "$tagged" || "$commit" != "${VERIFIED_COMMIT:-$commit}" ]]; then
    echo '::error::The release tag no longer matches the checked out commit.'
    exit 1
  fi
  if [[ "$GITHUB_EVENT_NAME" == push && "$commit" != "$(git rev-parse --verify "$GITHUB_SHA^{commit}")" ]]; then
    echo '::error::The release tag moved after the push.'
    exit 1
  fi
  if ! git merge-base --is-ancestor "$commit" "refs/remotes/origin/${DEFAULT_BRANCH:?}"; then
    echo '::error::Release tags must point to commits on the default branch.'
    exit 1
  fi
  python3 -B .github/scripts/version.py check "${RELEASE_TAG:?}"
  # The two distribution jobs share the validation job's test result.
  if [[ -n "${VERIFIED_COMMIT:-}" ]]; then
    exit 0
  fi
fi

for script in .github/scripts/*.sh; do bash -n "$script"; done
python3 -B -m unittest discover -s .github/scripts
xcodebuild -project Shooot.xcodeproj -scheme Shooot -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath .build/DerivedData CODE_SIGNING_ALLOWED=NO test
