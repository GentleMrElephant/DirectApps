import Foundation
import AppKit
import Security
import SystemConfiguration

struct IngressConfiguration: Decodable {
    struct Listener: Decodable {
        let kind: String
        let host: String
        let port: Int
        let localPort: Int
    }
    let service: String
    let interface: String
    let listeners: [Listener]
}

struct SettingsError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

func changeProxy(configuration: IngressConfiguration, restore: Bool) throws {
    var authorization: AuthorizationRef?
    let created = AuthorizationCreate(nil, nil, [.interactionAllowed], &authorization)
    guard created == errAuthorizationSuccess,
          let authorization else { throw SettingsError("无法请求 macOS 网络设置授权（\(created)）。") }
    defer { AuthorizationFree(authorization, []) }

    let authorized = "system.preferences.network".withCString { name -> OSStatus in
        var item = AuthorizationItem(name: name, valueLength: 0, value: nil, flags: 0)
        return withUnsafeMutablePointer(to: &item) { item in
            var rights = AuthorizationRights(count: 1, items: item)
            return AuthorizationCopyRights(authorization, &rights, nil, [.interactionAllowed, .extendRights], nil)
        }
    }
    guard authorized == errAuthorizationSuccess else { throw SettingsError("网络设置授权未完成（\(authorized)）。") }

    guard let preferences = SCPreferencesCreateWithAuthorization(nil, "应用直连" as CFString, nil, authorization),
          SCPreferencesLock(preferences, false) else { throw SettingsError("无法锁定 macOS 网络设置。") }
    defer { SCPreferencesUnlock(preferences) }

    guard let set = SCNetworkSetCopyCurrent(preferences),
          let services = SCNetworkSetCopyServices(set) as? [SCNetworkService],
          let service = services.first(where: { service in
              guard let index = SCNetworkServiceGetInterface(service) else { return false }
              return SCNetworkServiceGetName(service) as String? == configuration.service
                  && SCNetworkInterfaceGetBSDName(index) as String? == configuration.interface
          }),
          let proxy = SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeProxies),
          let original = SCNetworkProtocolGetConfiguration(proxy) as? [String: Any] else {
        throw SettingsError("找不到已记录网卡的系统代理配置。")
    }

    let keys = [
        "HTTP": ("HTTPEnable", "HTTPProxy", "HTTPPort"),
        "HTTPS": ("HTTPSEnable", "HTTPSProxy", "HTTPSPort"),
        "SOCKS": ("SOCKSEnable", "SOCKSProxy", "SOCKSPort"),
    ]
    var modified = original
    for entry in configuration.listeners {
        guard let (enabledKey, hostKey, portKey) = keys[entry.kind] else {
            throw SettingsError("代理类型无法识别。")
        }
        let currentHost = original[hostKey] as? String
        let currentPort = original[portKey] as? Int
        let ours = currentHost == "127.0.0.1" && currentPort == entry.localPort
        if restore {
            // Ignore entries changed since installation, for example after a VPN reconnect.
            if ours {
                modified[hostKey] = entry.host
                modified[portKey] = entry.port
            }
        } else {
            guard (original[enabledKey] as? NSNumber)?.boolValue == true,
                  ours || (currentHost == entry.host && currentPort == entry.port) else {
                throw SettingsError("系统代理在准备后发生了变化，请重新检查当前设置。")
            }
            modified[hostKey] = "127.0.0.1"
            modified[portKey] = entry.localPort
        }
    }
    guard SCNetworkProtocolSetConfiguration(proxy, modified as CFDictionary),
          SCPreferencesCommitChanges(preferences) else {
        throw SettingsError("无法保存 macOS 系统代理地址。")
    }
    guard SCPreferencesApplyChanges(preferences) else {
        _ = SCNetworkProtocolSetConfiguration(proxy, original as CFDictionary)
        _ = SCPreferencesCommitChanges(preferences)
        _ = SCPreferencesApplyChanges(preferences)
        throw SettingsError("应用设置失败，已尝试恢复原配置。")
    }
}

do {
    _ = NSApplication.shared
    guard CommandLine.arguments.count == 3, ["connect", "restore"].contains(CommandLine.arguments[1]) else {
        throw SettingsError("Usage: SystemProxySettings connect|restore listeners.json")
    }
    let file = URL(fileURLWithPath: CommandLine.arguments[2])
    let configuration = try JSONDecoder().decode(IngressConfiguration.self, from: Data(contentsOf: file))
    try changeProxy(configuration: configuration, restore: CommandLine.arguments[1] == "restore")
    let message = CommandLine.arguments[1] == "restore" ? "已恢复原系统代理地址。" : "已接入应用直连。"
    try message.write(to: file.deletingLastPathComponent().appendingPathComponent("settings-result"), atomically: true, encoding: .utf8)
    print(message)
} catch {
    if CommandLine.arguments.count == 3 {
        let file = URL(fileURLWithPath: CommandLine.arguments[2])
        try? error.localizedDescription.write(to: file.deletingLastPathComponent().appendingPathComponent("settings-result"), atomically: true, encoding: .utf8)
    }
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
