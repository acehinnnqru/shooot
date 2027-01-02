#!/bin/bash
# Run from the pinned main checkout in both jobs. Only read dev as Git data.
set -euo pipefail

: "${GITHUB_OUTPUT:?Run this script in the release workflow}"
project=Shooot.xcodeproj/project.pbxproj
source_commit="$GITHUB_SHA"
if [[ "$CHANNEL" == test ]]; then
  source_commit=$(git rev-parse --verify refs/remotes/origin/dev) || {
    echo '::error::A test release requires the remote dev branch.' >&2
    exit 1
  }
  if ! git merge-base --is-ancestor "$GITHUB_SHA" "$source_commit"; then
    echo '::error::Merge the latest main into dev before publishing a test.' >&2
    exit 1
  fi
fi

# Stage the source tree without checking out its scripts in the deploy-key job.
git read-tree "$source_commit"
git show "$source_commit:$project" > "$project"
tag=$(python3 .github/scripts/version.py bump "$BUMP" --channel "$CHANNEL" \
  --source "$source_commit" --github-output "$GITHUB_OUTPUT" | jq -er .tag)
if git show-ref --verify --quiet "refs/tags/$tag"; then
  echo "::error::Tag $tag already exists." >&2
  exit 1
fi
python3 .github/scripts/version.py check "$tag" --source "$source_commit"
git add -- "$project"
if [[ "$(git diff --cached --name-only "$source_commit")" != "$project" ||
      -n "$(git diff --cached --summary "$source_commit")" ]]; then
  echo '::error::Expected only the project version to change.' >&2
  exit 1
fi
echo "source=$source_commit" >> "$GITHUB_OUTPUT"
echo "tree=$(git write-tree)" >> "$GITHUB_OUTPUT"
