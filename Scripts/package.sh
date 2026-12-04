#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
repo="$PWD"
app="$repo/build/应用直连.app"
dependency="$repo/build/ProxyBridge-v4.1.3-Universal-Installer.pkg"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
architecture="$(uname -m)"
destination="$repo/build/应用直连-$version-$architecture.dmg"
stage="$(mktemp -d "$repo/build/.package.XXXXXX")"
trap 'rm -rf "$stage"' EXIT

test -x "$app/Contents/MacOS/DirectApps"
test -f "$dependency"
printf '%s  %s\n' 'e962f9288a186a0a0e2862d19d4ae39a21913e0ea99853017ecfd7ef43b320ac' "$dependency" | shasum -a 256 -c

volume="$stage/应用直连"
mkdir -p "$volume/依赖安装器"
ditto "$app" "$volume/应用直连.app"
ln -s /Applications "$volume/Applications"
cp Packaging/首次使用.txt "$volume/首次使用.txt"
cp Packaging/First-Run.en.txt "$volume/First-Run.en.txt"
cp LICENSE "$volume/LICENSE.txt"
cp Packaging/ProxyBridge-LICENSE.txt "$volume/依赖安装器/ProxyBridge-LICENSE.txt"
cp "$dependency" "$volume/依赖安装器/"

hdiutil create -volname "应用直连 $version" -srcfolder "$volume" -format UDZO \
    -fs HFS+ "$stage/release.dmg"
hdiutil verify "$stage/release.dmg"
mv -f "$stage/release.dmg" "$destination"
printf '%s\n' "$destination"
