#!/bin/bash
# Only skip work for known paths. A missing base or a failed diff runs all checks.
set -euo pipefail

[[ -n "${1:-}" ]] || exit 0
# Treat renames as a deletion and an addition, including moves into docs/.
changes=(git diff --quiet --no-renames "$1" HEAD -- .
  ':(exclude,glob)*.md' ':(exclude)docs/' ':(exclude)LICENSE' ':(exclude).gitignore'
  ':(exclude).github/actionlint.yaml')

if "${changes[@]}"; then
  echo 'skip_app=true'
  echo 'skip_tooling=true'
elif [[ $? == 1 ]] && "${changes[@]}" \
    ':(exclude).github/workflows/' ':(exclude,glob).github/scripts/test_*.py' \
    ':(exclude).github/scripts/ci-changes.sh' ':(exclude).github/scripts/check.sh' \
    ':(exclude).github/scripts/prepare-version.sh' ':(exclude).github/scripts/version.py' \
    ':(exclude).github/scripts/appcast.py' ':(exclude).github/scripts/publish-release.sh' \
    ':(exclude).github/scripts/testflight.py'; then
  echo 'skip_app=true'
fi
