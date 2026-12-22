#!/bin/bash
# Builds a universal app and packs it for a release: dist/Glancer-<version>.dmg and .zip.
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/build-app.sh --universal
version="$(tr -d '[:space:]' < VERSION)"
image="dist/Glancer-$version.dmg"
archive="dist/Glancer-$version.zip"
rm -f "$image" "$archive" "$archive.sig"

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
cp -R dist/Glancer.app "$stage/"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -volname "Glancer" -srcfolder "$stage" -format UDZO "$image"
ditto -c -k --keepParent dist/Glancer.app "$archive"
# Glancer installs updates only with this signature. Without the key, people have to download new versions themselves.
if [[ -n "${GLANCER_UPDATE_KEY:-}" || -f ~/.glancer-update-key ]]; then
  swift scripts/sign-update.swift "$archive"
elif [[ -n "${REQUIRE_UPDATE_KEY:-}" ]]; then
  echo "GLANCER_UPDATE_KEY is missing, so Glancer couldn't update to this version. See CONTRIBUTING.md." >&2
  exit 1
fi
(cd dist && shasum -a 256 "Glancer-$version.dmg" "Glancer-$version.zip" | tee "Glancer-$version.sha256")
