#!/bin/bash
# Publishes the version in VERSION on GitHub: tests, builds, signs and uploads it.
#
#   scripts/release.sh [notes.md]
#
# Needs the GitHub command line tool, and the update key in ~/.glancer-update-key.
# People's Glancers offer the new version within a day.
set -euo pipefail
cd "$(dirname "$0")/.."

stop() { echo "$1" >&2; exit 1; }
version="$(tr -d '[:space:]' < VERSION)"
tag="v$version"
[[ -z "$(git status --porcelain)" ]] || stop "There are changes that aren't committed."
git fetch --quiet origin
commit="$(git rev-parse HEAD)"
[[ "$commit" == "$(git rev-parse origin/main)" ]] || stop "Push to main first, so that the release matches the code."
if git ls-remote --exit-code --tags origin "$tag" > /dev/null; then stop "$tag exists already. Change VERSION first."; fi

swift test --quiet
REQUIRE_UPDATE_KEY=1 BUILD_NUMBER="$(git rev-list --count HEAD)" scripts/package.sh
scripts/try-update.sh

if [[ -n "${1:-}" ]]; then notes=(--notes-file "$1"); else notes=(--generate-notes); fi
gh release create "$tag" --target "$commit" --title "Glancer $version" "${notes[@]}" \
  "dist/Glancer-$version.dmg" "dist/Glancer-$version.zip" "dist/Glancer-$version.zip.sig" "dist/Glancer-$version.sha256"
