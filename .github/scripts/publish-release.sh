#!/bin/bash
set -euo pipefail

remote_commit="$(gh api "repos/$GH_REPO/commits/$RELEASE_TAG" --jq .sha)"
if [[ "$remote_commit" != "$(git rev-parse HEAD)" ]]; then
  echo '::error::The remote tag no longer matches the tested commit.'
  exit 1
fi

flags=(--prerelease=false)
if [[ "$RELEASE_TAG" == *-* ]]; then
  flags=(--prerelease --latest=false)
fi
# Only resume a draft. Never replace downloads on a published release.
if draft="$(gh release view "$RELEASE_TAG" --json isDraft --jq .isDraft 2>/dev/null)"; then
  if [[ "$draft" != true ]]; then
    echo '::error::This version has already been published.'
    exit 1
  fi
else
  gh release create "$RELEASE_TAG" --verify-tag --draft --generate-notes \
    --title "Shooot $RELEASE_TAG" "${flags[@]}"
fi
asset="$RUNNER_TEMP/shooot-assets/Shooot-$RELEASE_TAG-universal"
gh release upload "$RELEASE_TAG" "$asset.zip" "$asset.dmg" "$asset.dmg.sig" --clobber
gh release edit "$RELEASE_TAG" --draft=false "${flags[@]}"
