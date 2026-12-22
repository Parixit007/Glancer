#!/bin/bash
# Builds dist/Glancer.app. Needs only Apple's Command Line Tools, not Xcode.
#
#   scripts/build-app.sh              for this Mac
#   scripts/build-app.sh --universal  for Apple silicon and Intel
#
# Set SIGN_IDENTITY to a "Developer ID Application: ..." identity to sign for distribution.
# Without it the app is signed ad hoc, which is enough to run it.
set -euo pipefail
cd "$(dirname "$0")/.."

version="$(tr -d '[:space:]' < VERSION)"
identity="${SIGN_IDENTITY:--}"
finished="dist/Glancer.app"
native="$(uname -m)"
archs=("$native")
if [[ "${1:-}" == "--universal" ]]; then archs=(arm64 x86_64); fi

# Each architecture has its own build folder, so they can compile side by side.
pids=()
work="$(mktemp -d)"
trap 'kill ${pids[@]+"${pids[@]}"} 2>/dev/null || true; rm -rf "$work"' EXIT
for arch in "${archs[@]}"; do
  swift build -c release --product Glancer --triple "$arch-apple-macosx14.0" --scratch-path ".build-$arch" &
  pids+=("$!")
done
for pid in "${pids[@]}"; do wait "$pid"; done
pids=()

binaries=()
for arch in "${archs[@]}"; do
  binaries+=("$(swift build -c release --triple "$arch-apple-macosx14.0" --scratch-path ".build-$arch" --show-bin-path)/Glancer")
done

# Put together in a temporary folder, so a failure can't leave half an app in dist.
app="$work/Glancer.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
lipo -create "${binaries[@]}" -output "$app/Contents/MacOS/Glancer"

"$app/Contents/MacOS/Glancer" --write-iconset "$work/AppIcon.iconset"
iconutil --convert icns "$work/AppIcon.iconset" --output "$app/Contents/Resources/AppIcon.icns"

cp Support/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
# Without a key the app has no way to send anything. See CONTRIBUTING.md.
if [[ -n "${GLANCER_ANALYTICS_KEY:-}" ]]; then
  plutil -replace GlancerAnalyticsKey -string "$GLANCER_ANALYTICS_KEY" "$app/Contents/Info.plist"
fi
plutil -replace CFBundleVersion -string "${BUILD_NUMBER:-1}" "$app/Contents/Info.plist"
cp LICENSE Support/thanks.jpg "$app/Contents/Resources/"

sign=(--force --options runtime --entitlements Support/Glancer.entitlements --sign "$identity")
if [[ "$identity" != "-" ]]; then sign+=(--timestamp); fi
codesign "${sign[@]}" "$app"
codesign --verify --strict "$app"
mkdir -p dist
rm -rf "$finished"
mv "$app" "$finished"
echo "Built $finished $version ($(lipo -archs "$finished/Contents/MacOS/Glancer"))"
