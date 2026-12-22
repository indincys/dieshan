#!/bin/bash
# Publishes a version: tests, builds, tags, pushes, and uploads the app to GitHub Releases.
# Usage: scripts/release.sh 1.1.0 "what changed"
set -euo pipefail
cd "$(dirname "$0")/.."
version="${1:?usage: release.sh VERSION NOTES}"
notes="${2:?usage: release.sh VERSION NOTES}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "版本号要写成 1.2.3" >&2; exit 1; }
[ "$(git branch --show-current)" = main ] || { echo "请在 main 分支发版" >&2; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "还有没提交的改动" >&2; exit 1; }
if git rev-parse -q --verify "refs/tags/v$version" >/dev/null; then echo "v$version 已经存在" >&2; exit 1; fi

for plist in Resources/Info.plist Resources/PriceService-Info.plist; do
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" "$plist"
  # Always increasing, and the same for both parts.
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(git rev-list --count HEAD)" "$plist"
done
swift test
scripts/build.sh
zip="dist/TokenDaily-$version.zip"
rm -f "$zip"
ditto -c -k --keepParent "dist/Token 日课.app" "$zip"

git add Resources/Info.plist Resources/PriceService-Info.plist
git diff --cached --quiet || git commit -m "发布 v$version"
git tag -a "v$version" -m "v$version"
git push origin main "v$version"
gh release create "v$version" "$zip" --title "v$version" --notes "$notes"
