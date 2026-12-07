# 应用直连 · DirectApps

**[English](README.en.md)** · 简体中文

让指定 Mac 应用通过选定的 Wi-Fi 或有线网卡直连，同时让其他应用继续使用原代理。适用于开启 VPN / TUN 后，希望远程控制、浏览器等部分应用使用物理网卡出口的场景。

> 当前版本：0.3.7（社区未公证构建）。应用界面为中文，使用说明提供中英双语。VPN 的强制全隧道策略可能阻止直连，请在自己的网络环境下验证出口。

## 安装与快速开始

需要 macOS 13 或更新版本。源码构建需要 Apple Xcode Command Line Tools；系统代理入口需要 `/usr/bin/python3`。构建脚本生成当前 Mac 架构的应用；目前实测环境为 Apple 芯片 Mac、macOS 15.4.1。

1. 从本仓库的 **Releases** 下载适合自己架构的 DMG（如有），先打开盘内的 **00-开始安装.html**，再把「应用直连.app」拖到「Applications」。也可以按下文从源码构建。
2. 使用「系统分流」前，先从 [ProxyBridge 官方项目](https://github.com/InterceptSuite/ProxyBridge/releases)安装 ProxyBridge，并按系统提示授权网络扩展。当前集成版本为 4.1.3。退出其主窗口，让应用直连控制扩展。
3. 新用户第一次打开会看到「安装与首次使用」；也可随时点击主窗口的「安装与验证」，检查 Apple 运行依赖、ProxyBridge 来源和系统代理入口，并打开随包的官方扩展安装器。准备好后再选择物理网卡、添加应用和打开直连。
4. 如果界面提示「系统代理入口未接入」，点击「接入系统代理」并完成 macOS 网络设置授权。已有连接需要在目标应用中重新建立。
5. 用「对比代理出口」检查出口，并在目标应用中验证实际连接。

个人构建未使用 Developer ID 签名或 Apple 公证。下载后如 macOS 阻止打开，可在核对来源后通过「系统设置 → 隐私与安全性」允许。浏览器代理模式不需要 ProxyBridge。

**公开下载说明：**本包提供完整的首次安装、系统放行、依赖与权限引导，但仍需要用户亲自完成 macOS 确认，不保证其他电脑下载后无需操作即可运行。临时签名通过不等于 Apple 公证。若提示「已损坏」且无法放行，请停止安装、重新下载并核对 Release 旁的 `.sha256` 文件，再反馈错误；不应要求普通用户关闭系统安全保护。不要把本机测试通过写成所有系统均已兼容。

DMG 和已安装应用内都保留离线说明；扩展安装器在应用内也有副本，弹出安装盘后仍可从「安装与验证」打开。缺少 Python 3 时会先提示安装依赖，不会直接启动分流脚本。依赖安装、许可协议、系统放行和管理员密码必须由用户亲自确认。安装与验证页的检查本身不修改系统网络。

macOS 自用的按应用直连工具。局域出口绑定到你选的 Wi‑Fi 或有线网卡。支持 macOS 13 及以上版本。本工具可在本机免开发者证书编译，系统分流通过已签名的 ProxyBridge 网络扩展接管。

## 系统分流

1. 安装并授权 ProxyBridge，然后退出 ProxyBridge 主窗口。应用直连通过其命令行接口控制扩展。 [ProxyBridge 安装和授权](https://proxybridge.interceptsuite.com/docs/installation-macos/)
2. 在「系统分流」模式选择网卡，添加应用，点击应用右侧的「打开直连」。启用后同一个按钮变为「停止直连」。可以同时启用多个应用，每个按钮控制对应应用。规则从新连接开始生效，已建立的连接可在应用内重新连接。
   列表上方的「一键直连」可一次开启所有已添加应用，随后变为「全部断开」，再点一次停止全部直连。部分应用已开启时会补齐其余应用，单项开关仍可使用。
3. 默认启用「通过扩展恢复域名」。扩展识别普通 DNS 查询中的域名，直连代理经所选网卡向阿里公共 DNS 发起加密查询。如果别的网络扩展独占 DNS 代理，可将这项关闭。已经缓存的虚拟 IP、应用的加密 DNS、共享网络进程和强制全隧道策略可能影响个别连接。 [ProxyBridge 的 DNS 和 UDP 说明](https://proxybridge.interceptsuite.com/docs/macos-how-it-works/) · [Apple VPN 路由说明](https://developer.apple.com/documentation/networkextension/routing-your-vpn-network-traffic)

系统分流为选中的应用和内嵌辅助进程生成 TCP、UDP 规则。没有命中规则的连接交回 macOS。应用代理监听本机回环地址。

macOS 系统代理开启时，本机分流入口根据连接所属进程、有效进程和辅助进程归属选择出口。启用直连的应用通过指定网卡，其余应用转发到已保存的原代理。首次接入系统代理入口需要系统网络设置授权，三项系统代理开关保持开启。界面提供「恢复原代理」按钮。

关闭主窗口后，应用驻留状态栏，直连继续运行。点击或右键点击状态栏图标可打开主窗口或退出。退出时先清空应用分流规则、停止本机直连代理、断开现有直连连接，并等待 ProxyBridge 停止后结束程序。本机分流入口由用户 LaunchAgent 运行，退出后继续原样转发到原代理，三项系统代理开关保持开启。原代理软件重新设置系统代理地址后，界面会显示需要重新接入。

辅助进程归属使用本机 macOS 提供的责任进程查询。该查询属于系统内部接口，兼容性取决于 macOS 版本。无法查到归属的共享进程可能保留原代理路径。当前已验证 macOS 15.4.1 上的普通 Chrome、Safari 和 Foundation 网络请求。自定义 VPN 防火墙、已缓存的虚拟 IP 或应用自行设置的其他代理仍需实测。

## 浏览器代理

1. 打开 `build/应用直连.app`，选择物理网卡，把 Chrome、Chromium、Edge、Brave 或 Vivaldi 添加到列表。点击应用旁的「打开直连」，工具会启动代理并打开独立浏览器窗口。浏览器选项参见 [Chromium 代理文档](https://chromium.googlesource.com/chromium/src/%2Bshow/main/net/docs/proxy.md)。
2. 直连窗口打开后，同一个按钮会显示「停止直连」。点击它可关闭该直连浏览器实例。最后一个直连浏览器退出时，为浏览器自动启动的代理也会停止。手动启动的代理可用「停止代理」关闭。
3. Firefox 等提供 SOCKS5 设置的软件，可点击「启动代理」后在软件内填写显示的主机和端口。可选时开启「通过 SOCKS5 代理 DNS」。应用接入后，窗口的连接数会增加。
4. 点「对比代理出口」，分别通过代理和系统默认路由访问 [AWS 公网 IP 查询服务](https://checkip.amazonaws.com/)。查看浏览器自身的出口，直接在要检查的浏览器窗口打开同一页面。应用内的代理诊断会计入连接数。

在浏览器代理模式，Safari 读取 macOS 的网络代理设置。微信等缺少应用内代理入口的软件可用系统分流模式。停止代理或退出工具后，走它的连接会中断。 [Apple Safari 代理设置](https://support.apple.com/zh-cn/guide/safari/ibrw1053/mac)

浏览器代理支持 IPv4、IPv6 和域名形式的 TCP 目标。它先使用所选网卡作用域内的系统 DNS，查询失败或只得到虚拟 IP 时，用同一网卡向阿里公共 DNS 重试公网域名。浏览器代理模式仅接收 TCP。

## 构建和测试

在 macOS 上安装 Apple 命令行工具，然后构建（无需 Swift Package Manager 或额外 Swift 依赖）：

```sh
xcode-select --install
git clone https://github.com/GentleMrElephant/DirectApps.git
cd DirectApps
bash Scripts/build.sh
open build/应用直连.app
```

运行已有的 SOCKS5 冒烟测试，末尾网卡名改为自己实际联网的物理网卡（如 `en0` 或 `en1`）：

```sh
xcrun swiftc -O -import-objc-header Config/DNSBridge.h \
  Sources/Shared/*.swift Sources/Proxy/*.swift Tests/ProxyHarness.swift -o build/proxy-smoke
python3 Tests/smoke.py build/proxy-smoke en1
```

制作 DMG 时，先构建，再从 [ProxyBridge 官方 Releases](https://github.com/InterceptSuite/ProxyBridge/releases) 下载 `ProxyBridge-v4.1.3-Universal-Installer.pkg` 放入 `build/`，运行 `bash Scripts/package.sh`。脚本校验固定的 SHA-256；不匹配会停止。安装包包含应用、Applications 快捷方式、中英双语首次使用说明、项目许可证和 ProxyBridge 官方安装器及其许可证。当前本机产物为 Apple 芯片版本，构建没有开发者证书和 Apple 公证。

测试最后一个参数填实际使用的物理网卡。网络测试会向 Apple 的 HTTPS 测试页发送请求。脚本同时校验本地监听地址、SOCKS5 握手和网卡缺失时的处理。

`Tests/LifecycleHarness.swift` 是本机集成测试，会修改应用偏好并启停 ProxyBridge，假定已安装 Chrome、Safari 且网卡为 `en1`。它不属于上述冒烟测试，运行前需适配测试机器并退出主应用。

批量直连的联网回归可在退出主应用后运行 `bash Tests/test-bulk-routing.sh en1`。它要求已接入系统代理入口，使用独立测试偏好和两个临时 Foundation 应用访问 AWS 公网 IP 查询服务，验证批量开启、全部停止、单项联动、取消启动和退出清理，并检查未选中流量及系统代理设置保持原状。测试产物与日志保存在 `build/.bulk-qa.*`。

## 停止、恢复与卸载

- 「停止直连」只停止对应应用的直连。关闭主窗口会隐藏到状态栏，直连继续运行。
- 从状态栏选择「退出应用直连」会清空分流规则并断开现有直连连接。后台系统代理入口仍会继续转发到原代理。
- 卸载前，停止全部直连并点击「恢复原代理」，成功恢复后退出应用，再删除应用。若原 VPN 重写了系统代理地址，可在界面中重新接入。
- 运行数据在 `~/Library/Application Support/DirectApps/`。浏览器代理使用独立用户配置，原浏览器的登录状态不会自动复制。后台入口的 LaunchAgent 为 `~/Library/LaunchAgents/local.directapps.proxy-ingress.plist`。恢复原代理后，可用 `launchctl bootout gui/$(id -u)/local.directapps.proxy-ingress` 停止残留入口，再自行移除上述文件。删除浏览器配置会同时删除该独立窗口的本地数据。

## 兼容性与数据流

| 项目 | 当前行为 |
| --- | --- |
| 系统分流 | 依赖 ProxyBridge 的已签名扩展，按应用签名及包内辅助进程标识生成 TCP / UDP 规则 |
| 浏览器代理 | 支持 SOCKS5 TCP；Chromium 系浏览器使用独立配置，禁用 QUIC 并限制非代理 WebRTC UDP |
| 接口不可用 | 本机直连代理返回失败，不自动回退到默认出口 |
| DNS | 优先使用所选接口的 DNS 作用域；必要时经同一接口向阿里公共 DNS 查询。开启扩展恢复域名时使用加密 DNS 查询 |
| 出口检查 | 访问 `https://checkip.amazonaws.com/`；测试脚本访问 Apple HTTPS 测试页 |
| 已知限制 | 强制全隧道、Fake-IP 缓存、应用自带代理或加密 DNS、共享网络进程及其他 DNS 扩展可能影响分流 |

未匹配的流量交回 macOS 处理。此工具不提供 VPN 服务或代理订阅，也不保证绕过所有 VPN 的路由限制。责任进程识别使用 macOS 内部接口，后续系统版本需重新验证。ProxyBridge 配置关闭流量日志；代码中没有独立的遥测服务。DNS 与出口检查会向上表列出的服务发送相关请求。

## 项目结构

```text
Sources/App/       macOS 界面、应用生命周期、ProxyBridge 和系统代理入口
Sources/Proxy/     网卡绑定的 SOCKS5、UDP 与 DNS 实现
Sources/Shared/    物理网卡发现与网络参数
Scripts/           编译、DMG 打包及系统代理辅助程序
Config/            应用信息、图标及 DNS 桥接头文件
Tests/             代理冒烟测试和本机生命周期集成测试
Packaging/         安装包说明与第三方许可证
```

## 开源与贡献

本项目采用 [MIT License](LICENSE)。ProxyBridge 是独立第三方项目，其许可证保留在 [Packaging/ProxyBridge-LICENSE.txt](Packaging/ProxyBridge-LICENSE.txt)，其他说明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

欢迎提交 Issue 或 Pull Request。反馈请注明 macOS 版本、Mac 架构、路由模式、VPN / 代理类型及复现步骤，并在公开日志中移除私人地址、账号和网络配置。
