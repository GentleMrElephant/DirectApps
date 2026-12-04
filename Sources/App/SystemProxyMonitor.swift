import Foundation
import SystemConfiguration

final class SystemProxyMonitor {
    private var store: SCDynamicStore?
    private var report: ([String]) -> Void = { _ in }

    func start(report: @escaping ([String]) -> Void) {
        self.report = report
        refresh()

        var context = SCDynamicStoreContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                            retain: nil, release: nil, copyDescription: nil)
        let monitor = SCDynamicStoreCreate(nil, "DirectApps system proxies" as CFString, {
            _, _, context in
            guard let context else { return }
            Unmanaged<SystemProxyMonitor>.fromOpaque(context).takeUnretainedValue().refresh()
        }, &context)
        guard let monitor else { return }
        let keys = ["State:/Network/Global/Proxies", "State:/Network/Global/IPv4", "State:/Network/Global/IPv6"]
        let patterns = ["Setup:/Network/Service/.*/Proxies", "State:/Network/Service/.*/Proxies"]
        guard SCDynamicStoreSetNotificationKeys(monitor, keys as CFArray, patterns as CFArray),
              SCDynamicStoreSetDispatchQueue(monitor, .main) else { return }
        store = monitor
    }

    private func refresh() {
        let settings = SCDynamicStoreCopyProxies(nil) as? [String: Any] ?? [:]
        let options = [
            (kSCPropNetProxiesHTTPEnable, "HTTP"),
            (kSCPropNetProxiesHTTPSEnable, "HTTPS"),
            (kSCPropNetProxiesSOCKSEnable, "SOCKS"),
            (kSCPropNetProxiesProxyAutoConfigEnable, "PAC"),
            (kSCPropNetProxiesProxyAutoDiscoveryEnable, "自动发现")
        ]
        report(options.compactMap { key, label in
            (settings[key as String] as? NSNumber)?.boolValue == true ? label : nil
        })
    }

    deinit {
        if let store { SCDynamicStoreSetDispatchQueue(store, nil) }
    }
}
