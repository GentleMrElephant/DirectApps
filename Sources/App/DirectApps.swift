import SwiftUI
import Network

@main
@MainActor
struct DirectApps: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("应用直连", id: "main") {
            DirectAppsView(model: delegate.model)
                .disabled(delegate.model.shuttingDown)
                .background(WindowRegistration(delegate: delegate))
        }
        .defaultSize(width: 570, height: 560)
        .windowResizability(.contentMinSize)
    }
}

struct DirectAppsView: View {
    @ObservedObject var model: AppModel
    @AppStorage("installationGuideSeen") private var installationGuideSeen = false
    @State private var showingInstallationGuide = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top, spacing: 13) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 46, height: 46)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("应用直连").font(.title2.weight(.semibold))
                    Text(model.mode == .system ? "在应用列表中按项打开或停止直连。" : "通过本机 SOCKS5 代理使用指定网卡。")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Label(status, systemImage: isActive ? "circle.fill" : "circle")
                    .font(.callout)
                    .foregroundStyle(isActive ? Color.green : Color.secondary)
                    .padding(.top, 4)
            }

            Picker("模式", selection: $model.mode) {
                ForEach(RoutingMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
            }
            .pickerStyle(.segmented)
            .disabled(model.routingBusy || model.isRunning || model.starting)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Picker("出口网卡", selection: $model.interfaceName) {
                        if !model.hasInterface {
                            Text(model.interfaceName.isEmpty ? "未检测到网卡" : "\(model.interfaceName) 不可用")
                                .tag(model.interfaceName)
                        }
                        ForEach(model.interfaces, id: \.name) { interface in
                            Text("\(interface.type == .wifi ? "Wi‑Fi" : "有线") · \(interface.name)")
                                .tag(interface.name)
                        }
                    }
                    .disabled(model.routingBusy || model.isRunning || model.starting)
                    Spacer()
                    if model.mode == .system {
                        routingButton
                    } else if model.isRunning {
                        Button("停止代理") { model.stop() }
                    } else {
                        Button("启动代理") { model.start() }
                            .disabled(model.starting || !model.hasInterface)
                    }
                }
                if model.mode == .system {
                    Toggle("通过扩展恢复域名", isOn: $model.recoverDomains)
                        .controlSize(.small)
                        .disabled(model.routingBusy || model.isRunning || model.starting)
                        .help("用 ProxyBridge 识别域名，再经所选网卡向阿里公共 DNS 查询。已有其他 DNS 扩展时可关闭。")
                    if !model.systemProxies.isEmpty {
                        systemProxyNotice
                    }
                }
                if let port = model.port {
                    HStack {
                        if model.mode == .browser {
                            Text(verbatim: "SOCKS5  127.0.0.1:\(port)")
                                .font(.system(.callout, design: .monospaced))
                                .textSelection(.enabled)
                            Spacer()
                            Button("复制地址") { model.copyProxyAddress() }
                                .controlSize(.small)
                        }
                        Button(model.checking ? "查询中…" : "对比代理出口") {
                            Task { await model.checkExits() }
                        }
                        .controlSize(.small)
                        .disabled(model.checking)
                        .help("比较本机直连代理和系统路由的公网 IP。查询单个应用的出口，请在该应用中打开 IP 查询页。")
                    }
                    Text(model.stats.connected == 0 && model.stats.active == 0 && model.stats.failed == 0
                         ? "尚未收到任何代理连接。"
                         : "代理累计成功 \(model.stats.connected) · 当前 \(model.stats.active) · 失败 \(model.stats.failed)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let notice = model.notice {
                    Text(notice).font(.callout).textSelection(.enabled)
                }
            }
            .padding(14)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("应用接入").font(.headline)
                    Spacer()
                    if model.mode == .system {
                        Button(bulkDirectLabel) { model.toggleAllDirect() }
                            .disabled(!model.canToggleAllDirect)
                            .help(model.allAppsDirect ? "停止所有已添加应用的直连。" : "开启所有已添加应用的直连。")
                    }
                    Button(action: model.addApps) { Label("添加应用", systemImage: "plus") }
                        .disabled(model.routingBusy)
                }
                if model.apps.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("还没有添加应用").font(.callout.weight(.medium))
                        Text(model.mode == .system ? "添加应用后，在该行点击「打开直连」。" : "添加 Chrome 等浏览器后，可在应用那一行打开直连。")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .frame(minHeight: 130)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(model.apps) { app in
                                appRow(app)
                                Divider().padding(.leading, 43)
                            }
                        }
                    }
                    .frame(minHeight: 130)
                }
            }
            HStack(alignment: .top) {
                Text(model.mode == .system ? "直连规则应用于新连接。已有连接可在应用内重新连接。"
                     : "使用「打开直连」启动浏览器，或在支持 SOCKS5 的应用内填写代理地址。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("安装与验证") { showingInstallationGuide = true }.controlSize(.small)
            }
        }
        .padding(22)
        .frame(minWidth: 500, minHeight: 420)
        .onAppear {
            if !installationGuideSeen && model.apps.isEmpty { showingInstallationGuide = true }
        }
        .sheet(isPresented: $showingInstallationGuide) {
            InstallationGuide(model: model) {
                installationGuideSeen = true
                showingInstallationGuide = false
            }
        }
    }

    private var isActive: Bool {
        if model.mode == .browser { return model.isRunning }
        return model.routingState == .active || (model.routingState == .stopped && model.isRunning)
    }

    private var bulkDirectLabel: String {
        switch model.routingState {
        case .starting, .stopping: return "切换中…"
        case .stopped, .active: return model.allAppsDirect ? "全部断开" : "一键直连"
        }
    }

    private var status: String {
        if model.mode == .browser { return model.isRunning ? "运行中" : model.starting ? "启动中" : "已停止" }
        switch model.routingState {
        case .stopped: return model.isRunning ? "直连窗口运行中" : model.starting ? "启动中" : "已停止"
        case .starting: return "启动中"
        case .active: return "分流规则已启用"
        case .stopping: return "正在停止"
        }
    }

    private var systemProxyNotice: some View {
        HStack(alignment: .top) {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.ingressConnected ? "系统代理入口已接入" : "系统代理入口未接入")
                        .font(.caption.weight(.medium))
                    Text(model.ingressConnected ? "未开启直连的应用使用原代理。" : "接入后，使用系统代理的应用也可以按行直连。")
                        .font(.caption)
                }
                .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "info.circle")
            }
            .foregroundStyle(.secondary)
            Spacer()
            Button(model.ingressConnected ? "恢复原代理" : "接入系统代理") {
                Task { await model.changeIngress(restore: model.ingressConnected) }
            }
            .controlSize(.small)
            .disabled(model.routingBusy || model.changingIngress || !model.hasInterface)
        }
    }

    @ViewBuilder private var routingButton: some View {
        switch model.routingState {
        case .stopped:
            EmptyView()
        case .starting:
            Button("取消启动") { model.stopRouting() }
        case .active:
            Button("全部停止") { model.stopRouting() }
        case .stopping:
            Button("正在停止…") {}.disabled(true)
        }
    }

    private func appRow(_ app: SelectedApp) -> some View {
        let state = model.browserState(for: app)
        let canOpen = !model.starting && model.routingState != .stopping && (model.isRunning || model.hasInterface)
        return HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                .resizable().frame(width: 32, height: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).lineLimit(1)
                if model.mode == .system {
                    Text(app.bundleID).font(.caption).foregroundStyle(.secondary)
                } else if app.isSafari {
                    Text("Safari 在浏览器代理模式下使用系统网络设置。")
                        .font(.caption).foregroundStyle(Color.orange)
                } else {
                    Text(app.supportsLaunch ? "使用独立浏览器窗口" : "应用支持 SOCKS5 时可手动接入")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if model.mode == .system {
                systemAppButton(app)
            } else if app.supportsLaunch {
                Button(state.rawValue) {
                    if state == .running { model.stopDirect(app) } else { model.openDirect(app) }
                }
                .disabled(state == .opening || state == .closing || (state == .closed && !canOpen))
            }
            Button { model.remove(app) } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .disabled(model.routingBusy || state != .closed)
            .accessibilityLabel("移除\(app.name)")
        }
        .padding(.vertical, 8)
    }

    private func systemAppButton(_ app: SelectedApp) -> some View {
        let active = model.activePaths.contains(app.id)
        let requested = model.selectedPaths.contains(app.id)
        let label = active == requested ? (active ? "停止直连" : "打开直连") : (requested ? "正在打开…" : "正在停止…")
        let changing = model.routingState == .starting || model.routingState == .stopping || model.changingIngress
        return Button(label) { model.toggleSystemDirect(app) }
            .disabled(changing || model.starting || (!active && !model.hasInterface && !model.isRunning))
    }
}
