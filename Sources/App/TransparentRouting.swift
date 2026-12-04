import Foundation
import Security

enum RoutingMode: String, CaseIterable, Identifiable {
    case system = "系统分流"
    case browser = "浏览器代理"

    var id: String { rawValue }
}

enum RoutingState {
    case stopped, starting, active, stopping
}

enum ProxyBridgeEvent {
    case waitingForApproval
    case active
    case warning(String)
    case exited(Int32, String?)
}

struct ProxyBridgeProfile: Encodable {
    struct Proxy: Encodable {
        let id = "direct-apps-egress"
        let name = "应用直连"
        let type = "socks5"
        let host = "127.0.0.1"
        let port: UInt16
        let sendDomain: Bool
    }

    struct Rule: Encodable {
        let name: String
        let processNames: String
        let targetHosts: String
        let targetPorts = "*"
        let `protocol`: String
        let action: String
        let enabled = true
    }

    let name = "应用直连"
    let trafficLoggingEnabled = false
    let closeToMenuBar = false
    let runAtStartup = false
    let dnsEnabled: Bool
    let proxyConfigs: [Proxy]
    let proxyRules: [Rule]

    init(apps: [SelectedApp], port: UInt16, dnsEnabled: Bool) throws {
        let proxy = Proxy(port: port, sendDomain: dnsEnabled)
        self.dnsEnabled = dnsEnabled
        proxyConfigs = [proxy]
        let rules = apps.compactMap { app -> Rule? in
            let ids = app.ownedSigningIdentifiers
            guard !ids.isEmpty else { return nil }
            return Rule(name: app.name, processNames: ids.joined(separator: ";"),
                        targetHosts: "*", protocol: "BOTH", action: proxy.id)
        }
        guard rules.count == apps.count, !rules.isEmpty else {
            throw BridgeError.missingAppIdentity
        }
        proxyRules = [
            Rule(name: "本机回环", processNames: "*", targetHosts: "127.0.0.0-127.255.255.255; ::1",
                 protocol: "TCP", action: "DIRECT")
        ] + rules
    }
}

enum BridgeError: LocalizedError {
    case missingAppIdentity, missingProxyBridge, untrustedProxyBridge

    var errorDescription: String? {
        switch self {
        case .missingAppIdentity: return "有选中的应用缺少可用的标识。请重新添加该应用。"
        case .missingProxyBridge: return "请先安装并授权 ProxyBridge 网络扩展。"
        case .untrustedProxyBridge: return "ProxyBridge 的签名校验未通过，请检查安装来源。"
        }
    }
}

final class ProxyBridgeSession {
    static let bundle = URL(fileURLWithPath: "/Applications/ProxyBridge.app")
    static let executable = bundle.appendingPathComponent("Contents/MacOS/ProxyBridge")
    static var isInstalled: Bool { FileManager.default.isExecutableFile(atPath: executable.path) }

    private let process = Process()

    func start(profile: ProxyBridgeProfile, report: @escaping (ProxyBridgeEvent) -> Void) throws {
        guard Self.isInstalled else { throw BridgeError.missingProxyBridge }
        try Self.verifySignature()
        let data = try JSONEncoder().encode(profile)
        let input = Pipe()
        let output = Pipe()
        process.executableURL = Self.executable
        process.arguments = ["--profile", "-", "--verbose", "0"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output
        try process.run()

        DispatchQueue.global(qos: .utility).async {
            let writer = input.fileHandleForWriting
            try? writer.write(contentsOf: data)
            try? writer.close()
        }
        let process = self.process
        DispatchQueue.global(qos: .utility).async {
            let reader = output.fileHandleForReading
            var pending = Data()
            var failure: String?
            while true {
                let chunk = reader.availableData
                guard !chunk.isEmpty else { break }
                pending.append(chunk)
                while let end = pending.firstIndex(of: 10) {
                    let line = String(decoding: pending.prefix(upTo: end), as: UTF8.self)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    pending.removeSubrange(...end)
                    if line.contains("Redirecting traffic.") { report(.active) }
                    if line.contains("Extension: waiting for your approval") { report(.waitingForApproval) }
                    if line.hasPrefix("ERROR:") { failure = line }
                    if line.localizedCaseInsensitiveContains("DNS proxy setup failed")
                        || line.localizedCaseInsensitiveContains("rule(s) were rejected") {
                        report(.warning(line))
                    }
                }
            }
            process.waitUntilExit()
            report(.exited(process.terminationStatus, failure))
        }
    }

    func stop() {
        if process.isRunning { process.terminate() }
    }

    func stopAndWait() async {
        stop()
        let process = self.process
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                process.waitUntilExit()
                continuation.resume()
            }
        }
    }

    private static func verifySignature() throws {
        let rule = "anchor apple generic and identifier \"com.interceptsuite.ProxyBridge\" "
            + "and certificate leaf[subject.OU] = \"L4HJT32Z59\""
        var requirement: SecRequirement?
        var code: SecStaticCode?
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
              SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess,
              let requirement, let code,
              SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess else {
            throw BridgeError.untrustedProxyBridge
        }
    }
}
