#!/bin/bash
# Builds dist/叠山.app, signed locally with the sandbox entitlements.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product Dieshan
swift build -c release --product PriceService
app="dist/叠山.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
if [ ! -f Resources/AppIcon.icns ]; then
  swift scripts/icon.swift .build/AppIcon.iconset
  iconutil -c icns .build/AppIcon.iconset -o Resources/AppIcon.icns
fi
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns Vendor/LICENSE-zstd "$app/Contents/Resources/"
rm -rf "$app/Contents/Resources/Marks"
cp -R Resources/Marks "$app/Contents/Resources/Marks"
cp .build/release/Dieshan "$app/Contents/MacOS/Dieshan"
xpc="$app/Contents/XPCServices/PriceService.xpc"
mkdir -p "$xpc/Contents/MacOS"
cp Resources/PriceService-Info.plist "$xpc/Contents/Info.plist"
cp .build/release/PriceService "$xpc/Contents/MacOS/PriceService"
# Debug symbols carry the build folder's path.
strip -S "$app/Contents/MacOS/Dieshan" "$xpc/Contents/MacOS/PriceService"
# Without a developer's certificate the system knows an app by where it first ran, and launch at login breaks once it is
# moved or renamed. A stated identity goes along with it.
sign() { codesign --force --sign - --options runtime --entitlements "Resources/$1.entitlements" -r="designated => identifier \"$2\"" "$3"; }
sign PriceService local.dieshan.prices "$xpc"
sign Dieshan local.dieshan "$app"
codesign --verify --strict --deep "$app"
echo "$app"
