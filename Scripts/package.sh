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
/usr/bin/codesign --verify --deep --strict --verbose=2 "$app"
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
/usr/bin/python3 Scripts/render_installation_guide.py "$volume/00-开始安装.html" \
    --version "$version" --architecture "$architecture" \
    --installer-url '依赖安装器/ProxyBridge-v4.1.3-Universal-Installer.pkg'
cat > "$volume/00-请先阅读.txt" <<'GUIDE'
首次安装请先双击「00-开始安装.html」。

这是社区未公证构建。换电脑后可能需要用户在 macOS「隐私与安全性」中亲自放行。
本地临时签名和完整性校验不等于 Apple 公证，不保证在所有系统策略下都能打开。

说明包含：拖入应用程序、首次放行、运行依赖、网络扩展授权、测试直连和卸载前恢复原代理。
没有开发经验也可以按步骤操作；系统密码、权限、下载组件和安装协议必须由你亲自确认。
GUIDE
/usr/bin/codesign --verify --deep --strict --verbose=2 "$volume/应用直连.app"
(
    cd "$volume"
    shasum -a 256 '应用直连.app/Contents/MacOS/DirectApps' \
        '应用直连.app/Contents/Resources/ProxySettings.app/Contents/MacOS/SystemProxySettings' \
        '依赖安装器/ProxyBridge-v4.1.3-Universal-Installer.pkg' > '应用文件校验.sha256'
)

hdiutil create -volname "应用直连 $version" -srcfolder "$volume" -format UDZO \
    -fs HFS+ "$stage/release.dmg"
hdiutil verify "$stage/release.dmg"
mv -f "$stage/release.dmg" "$destination"
(
    cd "$(dirname "$destination")"
    shasum -a 256 "$(basename "$destination")" > "$(basename "$destination").sha256"
)
printf '%s\n' "$destination"
