import AppKit
import SwiftUI

struct InstallationGuide: View {
    @ObservedObject var model: AppModel
    let close: () -> Void
    @State private var checking = true
    @State private var pythonAvailable = false
    @State private var bridgeInstalled = false
    @State private var bridgeTrusted = false
    @State private var actionNotice: String?

    private var guideURL: URL? {
        Bundle.main.url(forResource: "开始安装", withExtension: "html")
    }
    private var installerURL: URL? {
        guard let resources = Bundle.main.resourceURL else { return nil }
        let url = resources.appendingPathComponent("Installers/ProxyBridge-v4.1.3-Universal-Installer.pkg")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("安装与首次使用").font(.title2.weight(.semibold))
            Text("社区未公证构建。首次放行、安装依赖和网络权限确认，都需要你在 macOS 提示中亲自完成。")
                .font(.callout).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    section("1 · 将应用放进「应用程序」", ready: isInstalledInApplications) {
                        Text("从 DMG 拖入 Applications 后，请从访达的「应用程序」打开，不要一直在安装盘里运行。")
                        Button("打开应用程序文件夹") {
                            NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications"))
                        }
                    }
                    section("2 · Apple 运行依赖", ready: pythonAvailable) {
                        Text(pythonAvailable ? "系统代理入口所需的 Python 3 已可用。" :
                             "接入系统代理需要 Apple 命令行工具提供的 Python 3。首次安装会下载系统组件；你需要在系统窗口中确认。")
                        if !pythonAvailable {
                            Button("安装 Apple 运行依赖…") {
                                Task {
                                    do { actionNotice = try await Task.detached { try InstallationRuntime.requestToolsInstallation() }.value }
                                    catch { actionNotice = error.localizedDescription }
                                }
                            }.disabled(checking)
                        }
                    }
                    section("3 · ProxyBridge 网络扩展", ready: bridgeTrusted) {
                        Text(bridgeTrusted ? "已安装，开发者签名校验通过。首次打开直连时，请按 macOS 提示允许网络扩展和网络配置。" :
                             bridgeInstalled ? "已找到 ProxyBridge，但签名校验未通过。请使用随包提供的官方安装器重新安装。" :
                             "按应用直连需要 ProxyBridge。安装后按 macOS 提示允许网络扩展，再退出 ProxyBridge 主窗口。")
                        if !bridgeTrusted {
                            Button(installerURL == nil ? "打开官方下载页" : "打开随包安装器…") {
                                if let installerURL { NSWorkspace.shared.open(installerURL) }
                                else { NSWorkspace.shared.open(URL(string: "https://github.com/InterceptSuite/ProxyBridge/releases")!) }
                            }
                        }
                    }
                    section("4 · 系统代理入口", ready: model.ingressConnected || model.systemProxies.isEmpty) {
                        Text(model.systemProxies.isEmpty ? "当前未开启系统代理，可选择物理网卡后添加应用。" :
                             model.ingressConnected ? "已经接入。未开启直连的应用继续使用原代理。" :
                             "点击接入后，系统会请求网络设置授权。原代理开关会保留，原地址会备份。")
                        if !model.systemProxies.isEmpty && !model.ingressConnected {
                            Button(model.changingIngress ? "正在接入…" : "接入系统代理…") {
                                Task { await model.changeIngress(restore: false) }
                            }
                            .disabled(checking || !pythonAvailable || !model.hasInterface || model.routingBusy || model.changingIngress)
                        }
                    }
                    Text("准备完成后，添加应用并先测试一项直连，再使用「一键直连」。关闭主窗口会驻留状态栏；卸载前请先点「恢复原代理」。")
                        .font(.callout)
                    if let actionNotice { Text(actionNotice).font(.callout).textSelection(.enabled) }
                    if let notice = model.notice { Text(notice).font(.callout).textSelection(.enabled) }
                }
            }
            HStack {
                if let guideURL {
                    Button("完整安装与放行说明") { NSWorkspace.shared.open(guideURL) }
                }
                Spacer()
                Button(checking ? "检查中…" : "重新检查") { Task { await refresh() } }.disabled(checking)
                Button("返回主窗口", action: close).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 570, height: 620)
        .task { await refresh() }
    }

    @ViewBuilder private func section<Content: View>(_ title: String, ready: Bool,
                                                   @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: checking ? "clock" : ready ? "checkmark.circle.fill" : "info.circle")
                .font(.headline).foregroundStyle(ready && !checking ? Color.green : Color.primary)
            content().font(.callout)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var isInstalledInApplications: Bool {
        let path = Bundle.main.bundleURL.path
        return path.hasPrefix("/Applications/") || path.hasPrefix(NSHomeDirectory() + "/Applications/")
    }

    @MainActor private func refresh() async {
        checking = true
        let status = await Task.detached {
            let python = InstallationRuntime.pythonExecutable() != nil
            let installed = ProxyBridgeSession.isInstalled
            var trusted = false
            if installed { do { try ProxyBridgeSession.verifySignature(); trusted = true } catch {} }
            return (python, installed, trusted)
        }.value
        (pythonAvailable, bridgeInstalled, bridgeTrusted) = status
        checking = false
    }
}
