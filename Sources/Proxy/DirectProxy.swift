import Foundation
import Network

struct ProxyStats {
    var active = 0
    var connected = 0
    var failed = 0
}

enum ProxyEvent {
    case ready(UInt16)
    case stats(ProxyStats)
    case failed(String)
}

final class DirectProxy {
    private let queue = DispatchQueue(label: "DirectApps.proxy")
    private let interfaces = DirectInterfaces()
    private var listener: NWListener?
    private var clients: [UUID: SOCKSClient] = [:]
    private var stats = ProxyStats()
    private var stopped = false

    func start(interfaceName: String, port: UInt16?, datagrams: Bool = false, encryptedDNS: Bool = false,
               report: @escaping (ProxyEvent) -> Void) {
        queue.async {
            guard !self.stopped, self.listener == nil else { return }
            self.interfaces.start(queue: self.queue)
            let dns = EncryptedDNS(queue: self.queue)
            let parameters = NWParameters.tcp
            let localPort = port.flatMap(NWEndpoint.Port.init(rawValue:)) ?? .any
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: localPort)

            do {
                let listener = try NWListener(using: parameters)
                self.listener = listener
                listener.stateUpdateHandler = { [weak self, weak listener] state in
                    guard let self, !self.stopped else { return }
                    switch state {
                    case .ready:
                        if let port = listener?.port { report(.ready(port.rawValue)) }
                    case .failed(let error):
                        self.shutdown()
                        report(.failed(error.localizedDescription))
                    default:
                        break
                    }
                }
                listener.newConnectionHandler = { [weak self] connection in
                    guard let self, !self.stopped, self.clients.count < 512 else {
                        connection.cancel()
                        return
                    }
                    let id = UUID()
                    let client = SOCKSClient(
                        connection: connection, queue: self.queue, datagrams: datagrams,
                        dns: dns, preferEncryptedDNS: encryptedDNS,
                        selectInterface: { [weak self] in self?.interfaces.named(interfaceName) },
                        onConnected: { [weak self] in
                            guard let self else { return }
                            self.stats.connected += 1
                            report(.stats(self.stats))
                        },
                        onFinish: { [weak self] failed in
                            guard let self else { return }
                            self.clients.removeValue(forKey: id)
                            self.stats.active = self.clients.count
                            if failed { self.stats.failed += 1 }
                            if !self.stopped { report(.stats(self.stats)) }
                        }
                    )
                    self.clients[id] = client
                    self.stats.active = self.clients.count
                    report(.stats(self.stats))
                    client.start()
                }
                listener.start(queue: self.queue)
            } catch {
                self.shutdown()
                report(.failed(error.localizedDescription))
            }
        }
    }

    func stop() {
        queue.async { self.shutdown() }
    }

    func stopAndWait() async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.shutdown()
                continuation.resume()
            }
        }
    }

    private func shutdown() {
        stopped = true
        listener?.cancel()
        listener = nil
        interfaces.cancel()
        let active = Array(clients.values)
        active.forEach { $0.finish() }
    }
}
