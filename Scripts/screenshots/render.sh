#!/usr/bin/env bash
# Builds the Mac App Store screenshots (2880x1800) into docs/app-store/screenshots/.
#
#   Scripts/screenshots/render.sh [--skip-ui]
#
# 1. NtfyClientTests/ScreenshotRenderer.swift renders the app's real views with sample data.
# 2. Headless Chrome renders each frame of Scripts/screenshots/index.html around them.
set -euo pipefail
cd "$(dirname "$0")/../.."

WORK=build/screenshots
OUT=docs/app-store/screenshots
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
RAW_SOURCE="$HOME/Library/Containers/org.bloomworks.ntfy/Data/tmp/screenshots"

if [[ ${1:-} != --skip-ui ]]; then
  xcodegen generate --quiet
  TEST_RUNNER_SCREENSHOTS=1 xcodebuild -project NtfyClient.xcodeproj -scheme NtfyClient -derivedDataPath build/DerivedData \
    -quiet test -only-testing:NtfyClientTests/ScreenshotRenderer >/dev/null
fi

rm -rf "$WORK" && mkdir -p "$WORK/raw" "$OUT"
cp "$RAW_SOURCE"/*.png "$WORK/raw/"
cp Scripts/screenshots/index.html "$WORK/"
cp NtfyClient/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png "$WORK/AppIcon.png"

names=(menu-bar notifications topics servers more)
for i in "${!names[@]}"; do
  n=$((i + 1))
  file="$OUT/$n-${names[$i]}.png"
  "$CHROME" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=2 --window-size=1440,900 \
    --default-background-color=00000000 --virtual-time-budget=2000 \
    --screenshot="$PWD/$file" "file://$PWD/$WORK/index.html?slide=$n" >/dev/null 2>&1
  # App Store Connect rejects images with an alpha channel.
  sips -s format jpeg "$file" --out "$WORK/tmp.jpg" >/dev/null && sips -s format png "$WORK/tmp.jpg" --out "$file" >/dev/null
  echo "$file $(sips -g pixelWidth -g pixelHeight "$file" | awk '/pixel/ {printf "%s ", $2}')"
done
