import Foundation
import SystemConfiguration

enum SystemProxyIngress {
    struct Configuration: Decodable {
        struct Listener: Decodable {
            let kind: String
            let host: String
            let port: Int
            let localPort: Int
        }
        let listeners: [Listener]
    }

    private static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/DirectApps/ProxyIngress", isDirectory: true)
    }

    static var configurationURL: URL { directory.appendingPathComponent("listeners.json") }

    static var isPrepared: Bool {
        FileManager.default.fileExists(atPath: configurationURL.path)
    }

    static var isConnected: Bool {
        guard let data = try? Data(contentsOf: configurationURL),
              let config = try? JSONDecoder().decode(Configuration.self, from: data),
              !config.listeners.isEmpty, workerIsRunning,
              let current = SCDynamicStoreCopyProxies(nil) as? [String: Any] else { return false }
        let allowed = Set(config.listeners.map(\.kind))
        let localPorts = Set(config.listeners.map(\.localPort))
        guard config.listeners.allSatisfy({ entry in
            !(["localhost", "127.0.0.1", "::1"].contains(entry.host.lowercased()) && localPorts.contains(entry.port))
        }) else { return false }
        let active = ["HTTP", "HTTPS", "SOCKS"].filter { (current[$0 + "Enable"] as? NSNumber)?.boolValue == true }
        if (current["ProxyAutoConfigEnable"] as? NSNumber)?.boolValue == true ||
            (current["ProxyAutoDiscoveryEnable"] as? NSNumber)?.boolValue == true { return false }
        return Set(active) == allowed && config.listeners.allSatisfy { listener in
            current[listener.kind + "Proxy"] as? String == "127.0.0.1"
                && current[listener.kind + "Port"] as? Int == listener.localPort
        }
    }

    private static var workerIsRunning: Bool {
        guard let contents = try? String(contentsOf: directory.appendingPathComponent("ready"), encoding: .utf8),
              let pid = pid_t(contents), pid > 0 else { return false }
        return kill(pid, 0) == 0
    }

    static func apply(paths: Set<String>, port: UInt16?) throws {
        guard isPrepared else { return }
        var configuration: [String: Any] = [
            "controllerPID": ProcessInfo.processInfo.processIdentifier,
            "paths": paths.sorted()
        ]
        if let port { configuration["socksPort"] = Int(port) }
        let data = try JSONSerialization.data(withJSONObject: configuration)
        try data.write(to: directory.appendingPathComponent("policy.json"), options: .atomic)
    }

    static func changeSettings(restore: Bool, interfaceName: String) throws -> String {
        if !restore {
            try prepare(interfaceName: interfaceName)
        }
        guard let helper = Bundle.main.resourceURL?.appendingPathComponent("ProxySettings.app"),
              FileManager.default.fileExists(atPath: helper.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let result = directory.appendingPathComponent("settings-result")
        try? FileManager.default.removeItem(at: result)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-W", helper.path, "--args", restore ? "restore" : "connect", configurationURL.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return (try? String(contentsOf: result, encoding: .utf8)) ?? "网络设置授权未完成，请重试。"
    }

    private static func prepare(interfaceName: String) throws {
        guard let python = InstallationRuntime.pythonExecutable() else {
            throw NSError(domain: "DirectApps.Setup", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "这台 Mac 尚未准备好 Python 3 运行依赖。请打开「安装与验证」，点击「安装 Apple 运行依赖」，完成后重新检查。"])
        }
        guard let script = Bundle.main.resourceURL?.appendingPathComponent("prepare_system_proxy.py"),
              FileManager.default.fileExists(atPath: script.path) else { throw CocoaError(.fileNoSuchFile) }
        let process = Process()
        let output = Pipe()
        process.executableURL = python
        process.arguments = [script.path, interfaceName]
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let detail = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw NSError(domain: "DirectApps.Setup", code: Int(process.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: "准备系统代理入口失败。\(detail)"])
        }
    }
}
