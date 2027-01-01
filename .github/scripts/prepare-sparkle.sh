#!/bin/bash
# Fetch the framework and matching CLI once per job, before exposing signing keys.
set -euo pipefail
version=2.11.2
sha256=5bf1bedbee125ed4de7fa2499969976ba5bd8e2a5bd0c2e3a6ad8757178ac528
mkdir -p "${SPARKLE_DIR:?}"
archive="$SPARKLE_DIR/Sparkle-$version.tar.xz"
curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location --retry 3 \
  "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" -o "$archive"
printf '%s  %s\n' "$sha256" "$archive" | shasum -a 256 --check
tar -xf "$archive" -C "$SPARKLE_DIR" ./Sparkle.framework ./bin ./LICENSE
