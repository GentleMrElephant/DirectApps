import AppKit
import SystemConfiguration

@main @MainActor
struct BulkRoutingHarness {
    struct Failure: Error, CustomStringConvertible { let description: String }

    static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw Failure(description: message) }
    }

    static func wait(_ model: AppModel, count: Int) async throws {
        for _ in 0..<500 {
            let ready = count == 0 ? model.routingState == .stopped && !model.isRunning
                : model.routingState == .active && model.activePaths.count == count
            if ready { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw Failure(description: model.notice ?? "Timed out changing routing state")
    }

    static func report(_ message: String) { print("PASS \(message)"); fflush(stdout) }

    static func command(_ executable: String, _ arguments: [String]) async throws -> String {
        try await Task.detached {
            let process = Process()
            let output = Pipe()
            let errors = Pipe()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.standardOutput = output
            process.standardError = errors
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            let details = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw Failure(description: "\(URL(fileURLWithPath: executable).lastPathComponent) failed: "
                              + String(decoding: details, as: UTF8.self))
            }
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
    }

    static func address(_ app: SelectedApp) async throws -> String {
        try await command(app.url.appendingPathComponent("Contents/MacOS/BulkProbe").path,
                          ["https://checkip.amazonaws.com/"])
    }

    static func assertEmptyPolicy() throws {
        let path = SystemProxyIngress.configurationURL.deletingLastPathComponent().appendingPathComponent("policy.json")
        let policy = try JSONSerialization.jsonObject(with: Data(contentsOf: path)) as! [String: Any]
        try require((policy["paths"] as? [String])?.isEmpty == true && policy["socksPort"] == nil,
                    "Stopped routing still has an ingress policy")
    }

    static func test(_ model: AppModel, apps: [SelectedApp]) async throws {
        for _ in 0..<100 where !model.hasInterface { try await Task.sleep(nanoseconds: 50_000_000) }
        try require(model.hasInterface && model.ingressConnected, "Physical interface or proxy ingress is unavailable")
        let originalSettings = SCDynamicStoreCopyProxies(nil)! as NSDictionary
        let baselineA = try await address(apps[0])
        let baselineB = try await address(apps[1])
        try require(baselineA == baselineB, "The unselected probes have inconsistent proxy exits")

        model.toggleAllDirect()
        let requested = Set(apps.map(\.id))
        try require(model.selectedPaths == requested && !model.canToggleAllDirect, "Bulk startup was not submitted as one selection")
        model.toggleAllDirect()
        try require(model.selectedPaths == requested, "A repeated startup click changed the selection")
        try await wait(model, count: apps.count)
        try require(model.allAppsDirect, "The all-enabled state is missing")
        let directA = try await address(apps[0])
        let directB = try await address(apps[1])
        try require(directA == directB && directA != baselineA, "Bulk routing did not change both probes' actual exits")
        report("one action routes both Foundation applications through the physical interface")

        let config = try JSONSerialization.jsonObject(with: Data(contentsOf: SystemProxyIngress.configurationURL)) as! [String: Any]
        let entries = config["listeners"] as! [[String: Any]]
        let httpPort = entries.first { $0["kind"] as? String == "HTTPS" }!["localPort"] as! Int
        let untouched = try await command("/usr/bin/curl", ["-qfsS", "--max-time", "15", "--noproxy", "",
                         "--proxy", "http://127.0.0.1:\(httpPort)", "https://checkip.amazonaws.com/"])
        try require(untouched == baselineA, "An unselected process lost its original proxy exit")
        report("unselected traffic retains its original proxy exit while all listed apps are direct")

        model.toggleSystemDirect(apps[0])
        try await wait(model, count: apps.count - 1)
        try require(!model.allAppsDirect && model.activePaths == requested.subtracting([apps[0].id]), "Individual stop did not update the bulk state")
        let stoppedA = try await address(apps[0])
        let retainedB = try await address(apps[1])
        try require(stoppedA == baselineA && retainedB == directB, "Individual stop changed the other app's exit")
        model.toggleAllDirect()
        try await wait(model, count: apps.count)
        let restoredA = try await address(apps[0])
        try require(model.allAppsDirect && restoredA == directA, "Enable-all did not complete a partial selection")
        report("individual toggles and filling a partial selection preserve the correct actual exits")

        model.toggleAllDirect()
        model.toggleAllDirect()
        try await wait(model, count: 0)
        try assertEmptyPolicy()
        let stoppedB = try await address(apps[1])
        try require(model.activePaths.isEmpty && !model.allAppsDirect && stoppedB == baselineB,
                    "Stop-all did not return the applications to their original proxy exit")
        report("the second action stops all direct rules and restores the original proxy exit")

        model.toggleAllDirect()
        model.stopRouting()
        try await wait(model, count: 0)
        try await Task.sleep(nanoseconds: 300_000_000)
        try require(model.routingState == .stopped && model.selectedPaths.isEmpty, "Cancelled startup resumed unexpectedly")
        model.toggleAllDirect()
        try await wait(model, count: apps.count)
        await model.shutdown()
        try assertEmptyPolicy()
        try require(!model.isRunning && model.activePaths.isEmpty, "Shutdown retained direct routing")
        try require(originalSettings.isEqual(SCDynamicStoreCopyProxies(nil)! as NSDictionary), "The test changed macOS proxy settings")
        report("startup cancellation and shutdown clear routing; macOS proxy addresses and switches are unchanged")
    }

    static func main() async {
        UserDefaults.standard.set(Data("[]".utf8), forKey: "selectedApps")
        UserDefaults.standard.set(CommandLine.arguments[3], forKey: "interface")
        UserDefaults.standard.set(RoutingMode.system.rawValue, forKey: "routingMode")
        UserDefaults.standard.set(true, forKey: "routingDNS")
        let empty = AppModel()
        precondition(!empty.canToggleAllDirect && !empty.allAppsDirect)
        empty.toggleAllDirect()
        precondition(!empty.isRunning && empty.routingState == .stopped)
        report("an empty application list cannot start bulk routing")
        var apps = [CommandLine.arguments[1], CommandLine.arguments[2]].compactMap { SelectedApp(url: URL(fileURLWithPath: $0)) }
        precondition(apps.count == 2)
        if CommandLine.arguments.contains("--with-current-apps"),
           let data = UserDefaults(suiteName: "local.directapps.utility")?.data(forKey: "selectedApps"),
           let saved = try? JSONDecoder().decode([SelectedApp].self, from: data) {
            apps.append(contentsOf: saved.filter { item in !apps.contains { $0.id == item.id } })
            print("Testing with the current application list:", saved.map(\.name).joined(separator: ", "))
        }
        UserDefaults.standard.set(try! JSONEncoder().encode(apps), forKey: "selectedApps")
        let model = AppModel()
        do {
            try await test(model, apps: apps)
        } catch {
            await model.shutdown()
            FileHandle.standardError.write(Data("FAIL \(error)\n".utf8))
            exit(1)
        }
    }
}
