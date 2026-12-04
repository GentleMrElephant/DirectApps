import AppKit
import Security

struct SelectedApp: Codable, Identifiable {
    private static let supportedBrowsers = [
        "com.google.Chrome", "org.chromium.Chromium", "com.microsoft.edgemac",
        "com.brave.Browser", "com.vivaldi.Vivaldi", "com.google.Chrome.beta",
        "com.google.Chrome.dev", "com.google.Chrome.canary"
    ]

    let path: String
    let name: String
    let bundleID: String

    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }
    var isSafari: Bool {
        ["com.apple.Safari", "com.apple.SafariTechnologyPreview"].contains(bundleID)
    }

    var supportsLaunch: Bool {
        Self.supportedBrowsers.contains(bundleID)
    }

    var ownedSigningIdentifiers: [String] {
        guard let bundle = Bundle(url: url), bundle.bundleIdentifier == bundleID else { return [] }
        var identifiers: Set<String> = []
        if let identifier = Self.signingIdentifier(at: url) { identifiers.insert(identifier) }

        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        let embeddedTypes: Set<String> = ["app", "xpc", "appex"]
        if let files = FileManager.default.enumerator(at: contents, includingPropertiesForKeys: [.isSymbolicLinkKey],
                                                      options: [.skipsHiddenFiles]) {
            for case let file as URL in files {
                if (try? file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                    files.skipDescendants()
                    continue
                }
                if embeddedTypes.contains(file.pathExtension.lowercased()),
                   let identifier = Self.signingIdentifier(at: file) {
                    identifiers.insert(identifier)
                }
            }
        }
        return identifiers.sorted()
    }

    private static func signingIdentifier(at file: URL) -> String? {
        var code: SecStaticCode?
        var information: CFDictionary?
        guard SecStaticCodeCreateWithPath(file as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, [], &information) == errSecSuccess,
              let fields = information as? [String: Any],
              let id = fields[kSecCodeInfoIdentifier as String] as? String,
              !id.isEmpty, id.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0)
                  || (97...122).contains($0) || [45, 46, 95].contains($0) }) else { return nil }
        return id
    }

    init?(url: URL) {
        let app = url.resolvingSymlinksInPath()
        guard app.pathExtension.lowercased() == "app",
              let id = Bundle(url: app)?.bundleIdentifier,
              id != Bundle.main.bundleIdentifier else { return nil }
        path = app.path
        name = FileManager.default.displayName(atPath: app.path)
        bundleID = id
    }

    func launchConfiguration(port: UInt16) throws -> NSWorkspace.OpenConfiguration {
        guard let installed = SelectedApp(url: url), installed.bundleID == bundleID else {
            throw CocoaError(.fileNoSuchFile)
        }
        let folder = try profileDirectory()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = [
            "--user-data-dir=\(folder.path)",
            proxyArgument(port: port),
            "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE localhost, EXCLUDE 127.0.0.1",
            "--disable-quic",
            "--force-webrtc-ip-handling-policy=disable_non_proxied_udp"
        ]
        return configuration
    }

    func runningDirectBrowser(port: UInt16) -> NSRunningApplication? {
        guard supportsLaunch, let folder = try? profileDirectory() else { return nil }
        let profile = "--user-data-dir=\(folder.path)"
        let proxy = proxyArgument(port: port)
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first { running in
            guard !running.isTerminated, running.bundleURL?.resolvingSymlinksInPath().path == path else { return false }
            let arguments = processArguments(for: running.processIdentifier)
            return arguments.contains(profile) && arguments.contains(proxy)
        }
    }

    static func runningBrowserApps() -> [SelectedApp] {
        NSWorkspace.shared.runningApplications.compactMap { running in
            guard let identifier = running.bundleIdentifier, supportedBrowsers.contains(identifier),
                  let url = running.bundleURL else { return nil }
            return SelectedApp(url: url)
        }
    }

    private func profileDirectory() throws -> URL {
        try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false
        ).appendingPathComponent("DirectApps/BrowserProfiles/\(bundleID)", isDirectory: true)
    }

    private func proxyArgument(port: UInt16) -> String {
        "--proxy-server=socks5://127.0.0.1:\(port)"
    }

    private func processArguments(for pid: pid_t) -> [String] {
        var query = [CTL_KERN, KERN_PROCARGS2, pid]
        let querySize = UInt32(query.count)
        var size = 0
        let headerSize = MemoryLayout<Int32>.size
        guard sysctl(&query, querySize, nil, &size, nil, 0) == 0, size > headerSize else { return [] }
        var data = Data(count: size)
        let status = data.withUnsafeMutableBytes { sysctl(&query, querySize, $0.baseAddress, &size, nil, 0) }
        guard status == 0, size > headerSize, size <= data.count else { return [] }

        // KERN_PROCARGS2 contains argc, the executable path, padding, then argv before the environment.
        let count = Int(data.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        guard count > 0, let pathEnd = data[headerSize..<size].firstIndex(of: 0),
              let firstArgument = data[(pathEnd + 1)..<size].firstIndex(where: { $0 != 0 }) else { return [] }
        return data[firstArgument..<size].split(separator: 0, maxSplits: count, omittingEmptySubsequences: false)
            .prefix(count).map { String(decoding: $0, as: UTF8.self) }
    }
}
