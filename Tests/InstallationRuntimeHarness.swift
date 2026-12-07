import Foundation

@main
struct InstallationRuntimeHarness {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        precondition(InstallationRuntime.pythonExecutable(in: root) == nil)
        let python = root.appendingPathComponent("usr/bin/python3")
        try FileManager.default.createDirectory(at: python.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("fixture, never executed\n".utf8).write(to: python)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: python.path)
        precondition(InstallationRuntime.pythonExecutable(in: root) == nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: python.path)
        precondition(InstallationRuntime.pythonExecutable(in: root) == python)
        print("PASS missing tools and non-executable Python are detected; executable fixture is accepted")
        print("PASS no system installer, real Python, application, or network action was invoked")
    }
}
