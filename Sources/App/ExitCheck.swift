import Foundation
import Network

enum ExitCheck {
    static func address(proxyPort: UInt16?) async -> String? {
        await withCheckedContinuation { continuation in
            let process = Process()
            let output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
            let routing = proxyPort.map { ["--noproxy", "", "--proxy", "socks5h://127.0.0.1:\($0)"] }
                ?? ["--noproxy", "*"]
            process.arguments = ["-qfsS", "--max-time", "10", "--max-filesize", "128"] + routing
                + ["https://checkip.amazonaws.com"]
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { process in
                let data = output.fileHandleForReading.readDataToEndOfFile()
                let address = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: process.terminationStatus == 0 && IPv4Address(address) != nil
                                    ? address : nil)
            }
            do {
                try process.run()
            } catch {
                continuation.resume(returning: nil)
            }
        }
    }
}
