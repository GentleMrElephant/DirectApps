import Foundation

@main
struct ProxyHarness {
    static func main() {
        guard CommandLine.arguments.count == 2 else { exit(2) }
        let proxy = DirectProxy()
        proxy.start(interfaceName: CommandLine.arguments[1], port: nil) { event in
            switch event {
            case .ready(let port):
                print(port)
                fflush(stdout)
            case .failed(let details):
                FileHandle.standardError.write(Data(details.utf8))
                exit(1)
            case .stats:
                break
            }
        }
        withExtendedLifetime(proxy) { dispatchMain() }
    }
}
