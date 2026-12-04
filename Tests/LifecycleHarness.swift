import AppKit
import Darwin

// Run only when the main application has exited. Uses the installed ProxyBridge.
@main @MainActor
struct LifecycleHarness {
    static func waitForActive(_ model: AppModel, count: Int) async throws {
        for _ in 0..<400 {
            if model.routingState == .active && model.activePaths.count == count { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        fatalError(model.notice ?? "Timed out enabling application rules")
    }

    static func assertEmptyPolicy() throws {
        let directory = SystemProxyIngress.configurationURL.deletingLastPathComponent()
        guard SystemProxyIngress.isPrepared else { return }
        let data = try Data(contentsOf: directory.appendingPathComponent("policy.json"))
        let policy = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        precondition((policy["paths"] as? [String])?.isEmpty == true)
        precondition(policy["socksPort"] == nil)
    }

    static func connection(to port: UInt16) -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if result != 0 { close(fd); return -1 }
        return fd
    }

    static func main() {
        let testApps = ["/Applications/Google Chrome.app", "/Applications/Safari.app"]
            .compactMap { SelectedApp(url: URL(fileURLWithPath: $0)) }
        precondition(testApps.count == 2)
        UserDefaults.standard.set(try! JSONEncoder().encode(testApps), forKey: "selectedApps")
        UserDefaults.standard.set("en1", forKey: "interface")
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        DispatchQueue.main.async {
            Task { @MainActor in
                do {
                    let model = delegate.model
                    for _ in 0..<100 where !model.hasInterface {
                        try await Task.sleep(nanoseconds: 50_000_000)
                    }
                    let candidates = model.apps.filter {
                        ["com.google.Chrome", "com.apple.Safari"].contains($0.bundleID)
                    }
                    precondition(candidates.count == 2, "Add Chrome and Safari before running this test")
                    model.mode = .system
                    for (index, candidate) in candidates.enumerated() {
                        model.toggleSystemDirect(candidate)
                        try await waitForActive(model, count: index + 1)
                    }
                    let port = model.port!
                    let fd = connection(to: port)
                    precondition(fd >= 0)
                    let greeting: [UInt8] = [5, 1, 0]
                    _ = greeting.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, $0.count, 0) }
                    var timeout = timeval(tv_sec: 3, tv_usec: 0)
                    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
                    var reply = [UInt8](repeating: 0, count: 2)
                    precondition(recv(fd, &reply, 2, 0) == 2 && reply == [5, 0])

                    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
                    delegate.register(window)
                    window.makeKeyAndOrderFront(nil)
                    window.performClose(nil)
                    precondition(!window.isVisible && model.activePaths.count == 2 && model.isRunning)
                    print("PASS closing the window hides it and preserves both direct sessions")
                    delegate.showMainWindow()
                    precondition(window.isVisible && model.activePaths.count == 2)
                    print("PASS reopening the main window preserves the same sessions")

                    // Exercise the actual terminateLater delegate path and verify cleanup at termination.
                    _ = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                               object: app, queue: .main) { _ in
                        MainActor.assumeIsolated {
                            precondition(model.shuttingDown && !model.isRunning && model.routingState == .stopped)
                            precondition(model.activePaths.isEmpty && model.selectedPaths.isEmpty)
                            try! assertEmptyPolicy()
                            precondition(connection(to: port) == -1)
                            let received = recv(fd, &reply, 2, 0)
                            precondition(received == 0 || (received < 0 && errno == ECONNRESET))
                            close(fd)
                            print("PASS quit cleared all application rules and closed the listener and existing connection")
                            fflush(stdout)
                        }
                    }
                    fflush(stdout)
                    // Match an AppKit menu event. Calling terminate synchronously from a
                    // MainActor task blocks that actor inside AppKit's termination loop.
                    Timer.scheduledTimer(withTimeInterval: 0.01, repeats: false) { _ in
                        MainActor.assumeIsolated { app.terminate(nil) }
                    }
                } catch {
                    fatalError("Lifecycle regression failed: \(error)")
                }
            }
        }
        withExtendedLifetime(delegate) { app.run() }
    }
}
