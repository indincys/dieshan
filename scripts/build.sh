#!/bin/bash
# Builds dist/Token 日课.app, signed locally with the sandbox entitlements.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product TokenDaily
swift build -c release --product PriceService
app="dist/Token 日课.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
if [ ! -f Resources/AppIcon.icns ]; then
  swift scripts/icon.swift .build/AppIcon.iconset
  iconutil -c icns .build/AppIcon.iconset -o Resources/AppIcon.icns
fi
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns Vendor/LICENSE-zstd "$app/Contents/Resources/"
cp .build/release/TokenDaily "$app/Contents/MacOS/TokenDaily"
xpc="$app/Contents/XPCServices/PriceService.xpc"
mkdir -p "$xpc/Contents/MacOS"
cp Resources/PriceService-Info.plist "$xpc/Contents/Info.plist"
cp .build/release/PriceService "$xpc/Contents/MacOS/PriceService"
# Debug symbols carry the build folder's path.
strip -S "$app/Contents/MacOS/TokenDaily" "$xpc/Contents/MacOS/PriceService"
codesign --force --sign - --options runtime --entitlements Resources/PriceService.entitlements "$xpc"
codesign --force --sign - --options runtime --entitlements Resources/TokenDaily.entitlements "$app"
codesign --verify --strict --deep "$app"
echo "$app"
