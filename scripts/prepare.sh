#!/usr/bin/env bash
# Clone the pinned upstream release tag and apply our patches with git am.
#   ./scripts/prepare.sh v2.29
# The tag must exist upstream: this project only builds from published releases,
# never from HEAD (see build.yml's ref resolution).
set -euo pipefail
cd "$(dirname "$0")/.."
REF="${1:?usage: prepare.sh <upstream-tag>}"
REPO=https://github.com/pengchujin/aerial-tv

git ls-remote --exit-code --tags "$REPO" "refs/tags/$REF" > /dev/null
rm -rf src
git -c advice.detachedHead=false clone --depth 1 --branch "$REF" "$REPO" src
cd src
# git am commits; runners have no git identity configured.
git config user.name "aerial-tv-mitv CI"
git config user.email "aerial-tv-mitv-ci@users.noreply.github.com"
# series: one patch file name per line, applied in order. git am fails loudly on a
# conflict — rebase the patches onto the new upstream tag locally, then push.
while IFS= read -r p; do
  [ -n "$p" ] || continue
  git am "../patches/$p"
done < ../patches/series
git log --oneline -3
