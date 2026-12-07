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
dependency="$repo/build/ProxyBridge-v4.1.3-Universal-Installer.pkg"
installer_url="https://github.com/InterceptSuite/ProxyBridge/releases"
installer_label="打开 ProxyBridge 官方下载页"
if [[ -f "$dependency" ]]; then
    printf '%s  %s\n' 'e962f9288a186a0a0e2862d19d4ae39a21913e0ea99853017ecfd7ef43b320ac' "$dependency" | shasum -a 256 -c
    mkdir -p "$new_app/Contents/Resources/Installers"
    cp "$dependency" "$new_app/Contents/Resources/Installers/"
    cp Packaging/ProxyBridge-LICENSE.txt "$new_app/Contents/Resources/Installers/ProxyBridge-LICENSE.txt"
    installer_url="Installers/ProxyBridge-v4.1.3-Universal-Installer.pkg"
    installer_label="打开随包的 ProxyBridge 官方安装器"
fi
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Config/Info.plist)
/usr/bin/python3 Scripts/render_installation_guide.py "$new_app/Contents/Resources/开始安装.html" \
    --version "$version" --architecture "$(uname -m)" --installer-url "$installer_url" --installer-label "$installer_label"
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

# The linker's Mach-O signature does not seal an application bundle. Sign the
# nested helper first, then seal the complete app for this local-use build.
/usr/bin/codesign --force --sign - --timestamp=none "$helper"
/usr/bin/codesign --force --sign - --timestamp=none "$new_app"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$new_app"

if [[ -d "$app" ]]; then
    mv "$app" "$staging/previous.app"
fi
if ! mv "$new_app" "$app"; then
    if [[ -d "$staging/previous.app" ]]; then mv "$staging/previous.app" "$app"; fi
    exit 1
fi
printf '%s\n' "$app"
