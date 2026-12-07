# 更新日志 · Changelog

## 0.3.7（构建 16）— 2026-12-07

本次相对 GitHub 已发布的 0.3.3，集中同步以下更新。

### 新增功能

- **一键直连 / 全部断开**：一次开启或停止所有已添加应用；部分应用已开启时补齐其余应用，单项开关继续可用。
- **首次安装引导**：首次启动展示安装步骤，主窗口可随时打开「安装与验证」。
- **依赖与安装检查**：检查 Python 3、ProxyBridge 来源及系统代理入口；缺少运行依赖时先提示，用户主动操作后再请求安装。
- **离线安装说明**：DMG 内提供 `00-开始安装.html` 和首次阅读提示；应用内保留离线说明和官方 ProxyBridge 安装器副本，弹出安装盘后仍可打开。

### 修复与改进

- **系统代理重新接入**：外部代理软件重设地址后，重新接入时更新保存的上游地址，同时保留本机入口端口；已经接入时保留原始上游，防止把入口保存成上游。
- **上游检查**：识别不可连接的上游和指向本机入口的代理自环，避免带着无效配置接入。
- **应用包签名**：构建时先临时签名内嵌助手，再签名完整应用包，并检查嵌套代码和包完整性。临时签名不等于 Developer ID 签名或 Apple 公证。
- **分发校验**：打包时校验官方安装器、应用包及 DMG，并生成独立 `.dmg.sha256` 文件和包内应用文件校验清单。
- **文档与回归测试**：补充中英安装说明、发布前检查清单、批量直连测试、代理接入测试及独立运行依赖检测测试。

### 本次发布验证

最新源码编译、应用包完整性、DMG 完整性、离线安装说明的 4 项测试，以及独立运行依赖检测测试通过。代理接入测试中的 3 项逻辑测试通过，另 2 项需要本地监听端口，被执行环境限制，未完成验证。

本包为 Apple 芯片 arm64、macOS 13 及以上的社区未公证构建。本次发布检查不代表已在干净 Mac、Intel、其他 macOS 或所有 VPN 环境验证。首次下载可能需要用户按系统提示手动放行、安装依赖并授权网络扩展；卸载前先恢复原代理。

---

## 0.3.7 (build 16) — 2026-12-07

This release consolidates the following changes since the GitHub release of 0.3.3.

### Added

- **Enable all / Disconnect all:** start or stop every added application at once. When some applications are already enabled, start the remaining ones; individual switches remain available.
- **First-run setup:** installation guidance appears on first launch and remains available through the Installation and checks page.
- **Dependency checks:** check Python 3, ProxyBridge provenance and proxy ingress before use. Missing runtime components are reported before starting the ingress script; installation requires user action.
- **Offline guidance:** the DMG includes an HTML installation guide and a first-read notice. Offline instructions and the official ProxyBridge installer are also available inside the app after ejecting the DMG.

### Fixed and improved

- **Proxy reconnection:** refresh saved upstream endpoints when an external proxy client changes them, while preserving local ingress ports. Preserve the real upstream when macOS already points at ingress.
- **Upstream validation:** reject unreachable upstreams and proxy loops back into the local ingress.
- **Bundle integrity:** ad-hoc sign the nested helper before sealing the entire app, then verify nested code and bundle integrity. This is not Developer ID signing or Apple notarization.
- **Distribution checksums:** verify the official installer, app bundle and DMG; produce a separate `.dmg.sha256` file and an internal application-file checksum list.
- **Documentation and regression coverage:** update bilingual setup guides and the distribution checklist; add bulk-routing, proxy-preparation and isolated runtime-detection tests.

### Release validation

Current source compilation, bundle integrity, DMG integrity, four offline-guide tests and the isolated runtime-detection harness passed. Three proxy-preparation logic tests passed; two local-listener tests were blocked by the execution environment and remain unverified here.

This is an unnotarized community build for Apple silicon arm64, targeting macOS 13 or later. These release checks do not establish clean-machine, Intel, other macOS or universal VPN compatibility. First installation may require manual macOS approval, runtime installation and network-extension authorization. Restore the original proxy before uninstalling.
