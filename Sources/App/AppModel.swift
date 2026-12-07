import AppKit
import Network
import UniformTypeIdentifiers

enum DirectBrowserState: String {
    case closed = "打开直连"
    case opening = "正在打开…"
    case running = "停止直连"
    case closing = "正在停止…"
}

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var apps: [SelectedApp]
    @Published private(set) var interfaces: [NWInterface] = []
    @Published var interfaceName: String {
        didSet { defaults.set(interfaceName, forKey: "interface") }
    }
    @Published private(set) var port: UInt16?
    @Published var mode: RoutingMode {
        didSet { defaults.set(mode.rawValue, forKey: "routingMode") }
    }
    @Published var recoverDomains: Bool {
        didSet { defaults.set(recoverDomains, forKey: "routingDNS") }
    }
    @Published private(set) var selectedPaths: Set<String> = []
    @Published private(set) var activePaths: Set<String> = []
    @Published private(set) var routingState = RoutingState.stopped
    @Published private(set) var starting = false
    @Published private(set) var checking = false
    @Published private(set) var stats = ProxyStats()
    @Published private(set) var notice: String?
    @Published private(set) var systemProxies: [String] = []
    @Published private(set) var ingressConnected = false
    @Published private(set) var changingIngress = false
    @Published private(set) var shuttingDown = false
    @Published private var browserInstances: [String: NSRunningApplication] = [:]
    @Published private var launching: Set<String> = []
    @Published private var closing: Set<String> = []

    private let catalog = DirectInterfaces()
    private let systemProxyMonitor = SystemProxyMonitor()
    private let defaults = UserDefaults.standard
    private var proxy: DirectProxy?
    private var bridge: ProxyBridgeSession?
    private var reloadRouting = false
    private var proxyStartedForBrowsers = false
    private var browserTerminationObserver: NSObjectProtocol?

    init() {
        let data = UserDefaults.standard.data(forKey: "selectedApps")
        apps = data.flatMap { try? JSONDecoder().decode([SelectedApp].self, from: $0) } ?? []
        interfaceName = UserDefaults.standard.string(forKey: "interface") ?? ""
        mode = UserDefaults.standard.string(forKey: "routingMode").flatMap(RoutingMode.init(rawValue:)) ?? .system
        recoverDomains = UserDefaults.standard.object(forKey: "routingDNS") as? Bool ?? true
        browserTerminationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let running = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            let processID = running.processIdentifier
            DispatchQueue.main.async { [weak self] in self?.browserDidExit(processID) }
        }
        recoverRunningBrowsers()
        systemProxyMonitor.start { [weak self] methods in
            guard let self else { return }
            self.systemProxies = methods
            self.ingressConnected = SystemProxyIngress.isConnected
            if self.routingState == .active, !methods.isEmpty, !self.ingressConnected {
                self.stopRouting()
                self.notice = "系统代理地址发生变化，直连已停止。请重新接入系统代理后再打开直连。"
            }
        }
        catalog.start(queue: .main) { [weak self] interfaces in
            guard let self else { return }
            self.interfaces = interfaces
            if self.interfaceName.isEmpty, let first = interfaces.first {
                self.interfaceName = first.name
            }
        }
    }

    deinit {
        if let browserTerminationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(browserTerminationObserver)
        }
        catalog.cancel()
        bridge?.stop()
        proxy?.stop()
    }

    var hasInterface: Bool { interfaces.contains { $0.name == interfaceName } }
    var isRunning: Bool { port != nil }
    var routingBusy: Bool { routingState != .stopped }
    var canStartRouting: Bool { !shuttingDown && (isRunning || hasInterface) && !routingBusy && !starting && !selectedPaths.isEmpty }
    var allAppsDirect: Bool {
        routingState == .active && !apps.isEmpty && apps.allSatisfy { activePaths.contains($0.id) }
    }
    var canToggleAllDirect: Bool {
        mode == .system && !shuttingDown && !changingIngress && !starting && !apps.isEmpty
            && (routingState == .stopped || routingState == .active)
            && (allAppsDirect || isRunning || hasInterface)
    }
    private var rememberedPort: UInt16? {
        UInt16(exactly: defaults.integer(forKey: "proxyPort"))
    }

    func addApps() {
        let panel = NSOpenPanel()
        panel.title = "添加应用"
        panel.message = mode == .system ? "添加后，点击应用右侧的「打开直连」。"
            : "添加后，可从列表打开直连浏览器，或在应用内设置 SOCKS5。"
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }

        for url in panel.urls {
            guard let app = SelectedApp(url: url) else { continue }
            if !apps.contains(where: { $0.id == app.id }) { apps.append(app) }
        }
        apps.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        saveApps()
    }

    func remove(_ app: SelectedApp) {
        guard browserState(for: app) == .closed, !routingBusy else { return }
        apps.removeAll { $0.id == app.id }
        saveApps()
    }

    func start(opening browser: SelectedApp? = nil, forRouting: Bool = false) {
        guard !shuttingDown, proxy == nil, hasInterface else { return }
        notice = nil
        stats = ProxyStats()
        starting = true
        proxyStartedForBrowsers = browser != nil
        let service = DirectProxy()
        proxy = service
        let systemMode = mode == .system
        service.start(interfaceName: interfaceName, port: rememberedPort, datagrams: systemMode,
                      encryptedDNS: systemMode && recoverDomains) { [weak self, weak service] event in
            DispatchQueue.main.async {
                guard let self, let service, self.proxy === service else { return }
                switch event {
                case .ready(let port):
                    self.port = port
                    self.starting = false
                    self.defaults.set(Int(port), forKey: "proxyPort")
                    if forRouting { self.startBridge(port: port, service: service) }
                    if let browser { self.launchBrowser(browser, port: port) }
                case .stats(let stats):
                    self.stats = stats
                case .failed(let details):
                    if let browser { self.launching.remove(browser.id) }
                    if self.routingBusy { self.stopRouting() }
                    self.stop()
                    self.notice = "启动失败。\(details)"
                }
            }
        }
    }

    func toggleSystemDirect(_ app: SelectedApp) {
        guard !shuttingDown, !starting, routingState == .stopped || routingState == .active else { return }
        let removing = activePaths.contains(app.id)
        if !removing {
            guard isRunning || hasInterface else { return }
            guard systemProxies.isEmpty || ingressConnected else {
                notice = "请先接入系统代理入口，再打开此应用的直连。"
                return
            }
        }
        notice = nil
        selectedPaths = activePaths
        if removing { selectedPaths.remove(app.id) } else { selectedPaths.insert(app.id) }

        if selectedPaths.isEmpty {
            stopRouting()
        } else if let bridge {
            reloadRouting = true
            routingState = .starting
            bridge.stop()
        } else {
            startRouting()
        }
    }

    func toggleAllDirect() {
        guard canToggleAllDirect else { return }
        if allAppsDirect {
            stopRouting()
            return
        }
        guard systemProxies.isEmpty || ingressConnected else {
            notice = "请先接入系统代理入口，再打开应用直连。"
            return
        }
        notice = nil
        selectedPaths = Set(apps.map(\.id))
        if let bridge {
            reloadRouting = true
            routingState = .starting
            bridge.stop()
        } else {
            startRouting()
        }
    }

    func startRouting() {
        guard canStartRouting else { return }
        guard ProxyBridgeSession.isInstalled else {
            selectedPaths.removeAll()
            notice = BridgeError.missingProxyBridge.errorDescription
            return
        }
        routingState = .starting
        notice = nil
        if let proxy, let port {
            startBridge(port: port, service: proxy)
        } else {
            start(forRouting: true)
        }
    }

    func stopRouting() {
        guard routingBusy else { return }
        reloadRouting = false
        selectedPaths.removeAll()
        try? SystemProxyIngress.apply(paths: [], port: nil)
        if let bridge {
            routingState = .stopping
            bridge.stop()
        } else {
            finishRouting()
        }
    }

    private func startBridge(port: UInt16, service: DirectProxy) {
        let apps = apps.filter { selectedPaths.contains($0.id) }
        let dnsEnabled = recoverDomains
        Task { @MainActor [weak self] in
            do {
                let profile = try await Task.detached(priority: .userInitiated) {
                    try ProxyBridgeProfile(apps: apps, port: port, dnsEnabled: dnsEnabled)
                }.value
                guard let self, !self.shuttingDown, self.routingState == .starting, self.proxy === service else { return }
                let bridge = ProxyBridgeSession()
                self.bridge = bridge
                try bridge.start(profile: profile) { [weak self, weak bridge] event in
                    DispatchQueue.main.async {
                        guard let self, let bridge, self.bridge === bridge else { return }
                        self.handleBridgeEvent(event)
                    }
                }
            } catch {
                guard let self, self.routingState == .starting, self.proxy === service else { return }
                self.bridge = nil
                self.stopRouting()
                self.notice = error.localizedDescription
            }
        }
    }

    private func handleBridgeEvent(_ event: ProxyBridgeEvent) {
        switch event {
        case .waitingForApproval:
            notice = "请在系统设置中允许 ProxyBridge 网络扩展和网络配置。"
        case .active:
            guard routingState == .starting else { return }
            do {
                if ingressConnected {
                    try SystemProxyIngress.apply(paths: selectedPaths, port: port)
                }
            } catch {
                stopRouting()
                notice = "无法更新系统代理分流规则。\(error.localizedDescription)"
                return
            }
            activePaths = selectedPaths
            routingState = .active
            if notice?.hasPrefix("请在系统设置") == true { notice = nil }
        case .warning(let detail):
            notice = detail
        case .exited(let status, let error):
            let previous = notice
            let userRequested = routingState == .stopping
            bridge = nil
            if reloadRouting, routingState == .starting, status == 0, let proxy, let port {
                reloadRouting = false
                startBridge(port: port, service: proxy)
                return
            }
            finishRouting()
            notice = error ?? (status != 0 && !userRequested ? "系统分流停止，ProxyBridge 退出码 \(status)。" : previous)
        }
    }

    private func finishRouting() {
        reloadRouting = false
        selectedPaths.removeAll()
        activePaths.removeAll()
        try? SystemProxyIngress.apply(paths: [], port: nil)
        routingState = .stopped
        if browserInstances.isEmpty && launching.isEmpty {
            stop()
        } else {
            proxyStartedForBrowsers = true
        }
    }

    func changeIngress(restore: Bool) async {
        guard !shuttingDown, !routingBusy, !changingIngress else { return }
        changingIngress = true
        defer {
            changingIngress = false
            ingressConnected = SystemProxyIngress.isConnected
        }
        do {
            let interface = interfaceName
            notice = try await Task.detached(priority: .userInitiated) {
                try SystemProxyIngress.changeSettings(restore: restore, interfaceName: interface)
            }.value
        } catch {
            notice = error.localizedDescription
        }
    }

    func stop() {
        proxy?.stop()
        proxy = nil
        proxyStartedForBrowsers = false
        starting = false
        checking = false
        port = nil
        stats = ProxyStats()
        notice = nil
    }

    func shutdown() async {
        guard !shuttingDown else { return }
        shuttingDown = true
        reloadRouting = false
        selectedPaths.removeAll()
        activePaths.removeAll()
        routingState = .stopping
        // The persistent ingress keeps forwarding other applications to the saved proxy.
        try? SystemProxyIngress.apply(paths: [], port: nil)
        let stoppingBridge = bridge
        let stoppingProxy = proxy
        bridge = nil
        proxy = nil
        starting = false
        checking = false
        port = nil
        async let bridgeStopped: Void = stoppingBridge?.stopAndWait() ?? ()
        async let proxyStopped: Void = stoppingProxy?.stopAndWait() ?? ()
        await bridgeStopped
        await proxyStopped
        // Allow a network-settings operation already approved by the user to finish.
        while changingIngress { try? await Task.sleep(nanoseconds: 100_000_000) }
        try? SystemProxyIngress.apply(paths: [], port: nil)
        routingState = .stopped
        stats = ProxyStats()
        launching.removeAll()
        closing.removeAll()
        proxyStartedForBrowsers = false
    }

    func copyProxyAddress() {
        guard let port else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("socks5://127.0.0.1:\(port)", forType: .string)
        notice = "已复制 SOCKS5 地址。"
    }

    func checkExits() async {
        guard !checking, let service = proxy, let port else { return }
        checking = true
        notice = nil
        async let normal = ExitCheck.address(proxyPort: nil)
        async let direct = ExitCheck.address(proxyPort: port)
        let (normalIP, directIP) = await (normal, direct)
        guard proxy === service else { return }
        checking = false
        guard let directIP else {
            notice = "通过直连代理查询出口失败。请检查所选网卡和 VPN 的全隧道策略。"
            return
        }
        guard let normalIP else {
            notice = "直连代理出口 \(directIP)。系统默认出口查询失败，无法比较。"
            return
        }
        notice = "直连代理出口 \(directIP)，系统路由出口 \(normalIP)。" +
            (normalIP == directIP ? "两者相同，无法凭 IP 判断是否分流。" : "两者不同。")
    }

    func openDirect(_ app: SelectedApp) {
        guard !shuttingDown, app.supportsLaunch, !starting, routingState != .stopping, isRunning || hasInterface,
              browserState(for: app) == .closed else { return }
        launching.insert(app.id)
        if let port {
            launchBrowser(app, port: port)
        } else {
            start(opening: app)
        }
    }

    func browserState(for app: SelectedApp) -> DirectBrowserState {
        if closing.contains(app.id) { return .closing }
        if browserInstances[app.id] != nil { return .running }
        if launching.contains(app.id) { return .opening }
        return .closed
    }

    func stopDirect(_ app: SelectedApp) {
        guard let running = browserInstances[app.id], !closing.contains(app.id) else { return }
        if running.isTerminated {
            browserDidExit(running.processIdentifier)
            return
        }
        notice = nil
        guard running.terminate() else {
            notice = "无法关闭 \(app.name) 的直连窗口。"
            return
        }
        closing.insert(app.id)
        let processID = running.processIdentifier
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, let running = self.browserInstances[app.id], running.processIdentifier == processID,
                  self.closing.contains(app.id) else { return }
            if running.isTerminated {
                self.browserDidExit(processID)
            } else {
                self.closing.remove(app.id)
                self.notice = "\(app.name) 的直连窗口仍在运行，请检查浏览器是否在等待退出确认。"
            }
        }
    }

    private func launchBrowser(_ app: SelectedApp, port: UInt16) {
        guard !shuttingDown else { return }
        notice = nil
        if let running = app.runningDirectBrowser(port: port) {
            browserInstances[app.id] = running
            launching.remove(app.id)
            running.activate()
            return
        }

        do {
            let configuration = try app.launchConfiguration(port: port)
            NSWorkspace.shared.openApplication(at: app.url, configuration: configuration) { [weak self] _, error in
                DispatchQueue.main.async {
                    guard let self, !self.shuttingDown else { return }
                    self.launching.remove(app.id)
                    if let running = app.runningDirectBrowser(port: port) {
                        self.browserInstances[app.id] = running
                    } else {
                        self.stopAutoProxyIfIdle()
                        self.notice = error.map { "无法打开 \(app.name)。\($0.localizedDescription)" }
                            ?? "未检测到 \(app.name) 的直连窗口，请重试。"
                    }
                }
            }
        } catch {
            launching.remove(app.id)
            stopAutoProxyIfIdle()
            notice = "无法打开 \(app.name)。\(error.localizedDescription)"
        }
    }

    private func recoverRunningBrowsers() {
        guard let port = rememberedPort, port != 0 else { return }
        var added = false
        for app in SelectedApp.runningBrowserApps() where browserInstances[app.id] == nil {
            guard let running = app.runningDirectBrowser(port: port) else { continue }
            browserInstances[app.id] = running
            if !apps.contains(where: { $0.id == app.id }) {
                apps.append(app)
                added = true
            }
        }
        if added {
            apps.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            saveApps()
        }
    }

    private func browserDidExit(_ processID: pid_t) {
        let appIDs = browserInstances.keys.filter { browserInstances[$0]?.processIdentifier == processID }
        guard !appIDs.isEmpty else { return }
        for id in appIDs {
            browserInstances.removeValue(forKey: id)
            closing.remove(id)
        }
        stopAutoProxyIfIdle()
    }

    private func stopAutoProxyIfIdle() {
        if proxyStartedForBrowsers, !routingBusy, browserInstances.isEmpty, launching.isEmpty { stop() }
    }

    private func saveApps() {
        if let data = try? JSONEncoder().encode(apps) { defaults.set(data, forKey: "selectedApps") }
    }
}
