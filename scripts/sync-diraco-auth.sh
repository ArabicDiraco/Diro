#!/usr/bin/env bash
# Copies "Sign in with DIRACO" (the DiracoAuth Swift package) from ArabicDiraco.auth into
# Packages/DiracoKit, pinned to one commit. ArabicDiraco.auth is private, so the app's CI can't fetch it
# as a remote package without a token; a pinned copy keeps the build self-contained.
#
#   scripts/sync-diraco-auth.sh /path/to/ArabicDiraco.auth <commit or branch>
#
# Never edit Packages/DiracoKit/Sources/DiracoAuth by hand: change it in ArabicDiraco.auth and sync again.
set -euo pipefail
repo="${1:?path to an ArabicDiraco.auth checkout}"
rev="${2:?commit or branch}"
here="$(cd "$(dirname "$0")/.." && pwd)"
commit="$(git -C "$repo" rev-parse --verify "$rev^{commit}")"
src=packages/diraco-auth-swift
dst="$here/Packages/DiracoKit"
rm -rf "$dst/Sources/DiracoAuth" "$dst/Tests/DiracoAuthTests"
mkdir -p "$dst/Sources/DiracoAuth" "$dst/Tests/DiracoAuthTests"
git -C "$repo" archive "$commit" "$src/Sources/DiracoAuth" | tar -x -C "$dst/Sources/DiracoAuth" --strip-components=4
git -C "$repo" archive "$commit" "$src/Tests/DiracoAuthTests" | tar -x -C "$dst/Tests/DiracoAuthTests" --strip-components=4
printf 'ArabicDiraco.auth %s (%s)\n' "$commit" "$src" > "$dst/Sources/DiracoAuth/UPSTREAM"
echo "DiracoAuth synced from ArabicDiraco.auth $commit"
