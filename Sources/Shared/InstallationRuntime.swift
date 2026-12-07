import Foundation

enum InstallationRuntime {
    static func pythonExecutable(in developerDirectory: URL) -> URL? {
        let executable = developerDirectory.appendingPathComponent("usr/bin/python3")
        return FileManager.default.isExecutableFile(atPath: executable.path) ? executable : nil
    }

    // Checking xcode-select is safe on a clean Mac; invoking the Python shim
    // before the tools are installed can unexpectedly open an OS installer.
    static func pythonExecutable() -> URL? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        process.arguments = ["--print-path"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let directory = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0, !directory.isEmpty else { return nil }
        return pythonExecutable(in: URL(fileURLWithPath: directory))
    }

    static func requestToolsInstallation() throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        process.arguments = ["--install"]
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            return "未能打开系统安装窗口。\(String(decoding: data, as: UTF8.self))"
        }
        return "已请求打开 Apple 安装窗口。请在系统窗口中确认下载和安装，完成后点击「重新检查」。"
    }
}
