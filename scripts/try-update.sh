#!/bin/bash
# Tries out updating for real: an older copy of Glancer finds a pretend release, installs it and opens again.
# Then the same with a release that somebody changed, which must be refused.
#
# Needs dist/Glancer.app. Works in a temporary folder, under another name, with a throwaway key, a drawing instead of
# the camera and settings of its own, so your Glancer and its settings stay as they are.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -d dist/Glancer.app ]] || { echo "Run scripts/build-app.sh first." >&2; exit 1; }

name="io.github.parixit007.GlancerUpdateTest"
work="$(cd "$(mktemp -d)" && pwd -P)"
app="$work/Applications/Glancer.app"
running() { pgrep -f "^$app/Contents/MacOS/Glancer" || true; }
finish() { for pid in $(running); do kill "$pid" 2> /dev/null || true; done; sleep 0.5; defaults delete "$name" > /dev/null 2>&1 || true; rm -rf "$work"; }
trap finish EXIT

copy() { # <folder> <version> [public key]
  mkdir -p "$1"
  rm -rf "$1/Glancer.app"
  cp -R dist/Glancer.app "$1/"
  local info="$1/Glancer.app/Contents/Info.plist"
  plutil -replace CFBundleIdentifier -string "$name" "$info"
  plutil -replace CFBundleShortVersionString -string "$2" "$info"
  if [[ -n "${3:-}" ]]; then plutil -replace GlancerUpdateKey -string "$3" "$info"; fi
  codesign --force --options runtime --entitlements Support/Glancer.entitlements --sign - "$1/Glancer.app" 2> /dev/null
}
version() { plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist" 2> /dev/null || echo none; }
start() { open --env GLANCER_DEMO=1 --env GLANCER_OPEN=install-update --env "GLANCER_UPDATES=file://$work/latest.json" "$app"; }

copy "$work/new" 0.2.0
zip="$work/Glancer-0.2.0.zip"
ditto -c -k --keepParent "$work/new/Glancer.app" "$zip"
key="$(swift scripts/sign-update.swift try "$zip")"
cat > "$work/latest.json" << JSON
{"tag_name": "v0.2.0", "html_url": "https://github.com", "assets": [
  {"name": "Glancer-0.2.0.zip", "browser_download_url": "file://$zip"},
  {"name": "Glancer-0.2.0.zip.sig", "browser_download_url": "file://$zip.sig"}]}
JSON
defaults write "$name" welcomed -string true
defaults write "$name" looksForUpdates -string false # after the update, don't ask the real GitHub

copy "$work/Applications" 0.1.0 "$key"
start
old=""
for _ in $(seq 100); do
  sleep 0.2
  now="$(running)"
  [[ -n "$old" ]] || old="$now"
  if [[ "$(version)" == 0.2.0 && -n "$now" && "$now" != "$old" ]]; then break; fi
done
[[ "$(version)" == 0.2.0 ]] || { echo "FAILED: the update wasn't installed." >&2; exit 1; }
[[ -n "$now" && "$now" != "$old" ]] || { echo "FAILED: Glancer didn't open again." >&2; exit 1; }
codesign --verify --deep --strict "$app"
echo "Updated from 0.1.0 to 0.2.0, and opened again."
kill "$now"
while [[ -n "$(running)" ]]; do sleep 0.1; done

copy "$work/Applications" 0.1.0 "$key"
printf 'x' | dd of="$zip" bs=1 seek=5000 conv=notrunc 2> /dev/null
start
sleep 4
[[ "$(version)" == 0.1.0 && -n "$(running)" ]] || { echo "FAILED: a changed update was not refused." >&2; exit 1; }
echo "Refused an update that somebody changed."
