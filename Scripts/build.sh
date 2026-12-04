#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
repo="$PWD"
app="$repo/build/应用直连.app"
mkdir -p "$repo/build"
staging="$(mktemp -d "$repo/build/.staging.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
new_app="$staging/应用直连.app"
mkdir -p "$new_app/Contents/MacOS" "$new_app/Contents/Resources"

/usr/bin/plutil -lint Config/Info.plist
cp Config/Info.plist "$new_app/Contents/Info.plist"
cp Config/AppIcon.icns "$new_app/Contents/Resources/AppIcon.icns"
cp Scripts/prepare_system_proxy.py Scripts/system_proxy_ingress.py "$new_app/Contents/Resources/"
xcrun swiftc -sdk "$(xcrun --show-sdk-path)" -target "$(uname -m)-apple-macos13.0" -O \
    -module-name DirectApps -import-objc-header Config/DNSBridge.h \
    Sources/Shared/*.swift Sources/Proxy/*.swift Sources/App/*.swift \
    -o "$new_app/Contents/MacOS/DirectApps"
helper="$new_app/Contents/Resources/ProxySettings.app"
mkdir -p "$helper/Contents/MacOS"
xcrun swiftc -target "$(uname -m)-apple-macos13.0" -O Scripts/SystemProxySettings.swift \
    -o "$helper/Contents/MacOS/SystemProxySettings"
/usr/bin/plutil -create xml1 "$helper/Contents/Info.plist"
/usr/bin/plutil -insert CFBundleIdentifier -string local.directapps.proxy-settings "$helper/Contents/Info.plist"
/usr/bin/plutil -insert CFBundleExecutable -string SystemProxySettings "$helper/Contents/Info.plist"
/usr/bin/plutil -insert CFBundlePackageType -string APPL "$helper/Contents/Info.plist"
/usr/bin/plutil -insert CFBundleName -string '应用直连网络设置' "$helper/Contents/Info.plist"
/usr/bin/plutil -insert LSUIElement -bool YES "$helper/Contents/Info.plist"

if [[ -d "$app" ]]; then
    mv "$app" "$staging/previous.app"
fi
if ! mv "$new_app" "$app"; then
    if [[ -d "$staging/previous.app" ]]; then mv "$staging/previous.app" "$app"; fi
    exit 1
fi
printf '%s\n' "$app"
