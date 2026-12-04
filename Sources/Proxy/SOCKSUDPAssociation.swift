import Foundation
import Network

final class SOCKSUDPAssociation {
    private final class Peer {
        let connection: NWConnection
        let header: Data
        var pending: [Data] = []
        var lastUsed = DispatchTime.now()
        var ready = false

        init(connection: NWConnection, header: Data) {
            self.connection = connection
            self.header = header
        }
    }

    private let queue: DispatchQueue
    private let interface: NWInterface
    private let dns: EncryptedDNS
    private let preferEncryptedDNS: Bool
    private let onReady: (UInt16) -> Void
    private let onError: () -> Void
    private var listener: NWListener?
    private var client: NWConnection?
    private var peers: [NWEndpoint: Peer] = [:]
    private var resolving: [NWEndpoint: () -> Void] = [:]
    private var timer: DispatchSourceTimer?
    private var stopped = false

    init(queue: DispatchQueue, interface: NWInterface, dns: EncryptedDNS, preferEncryptedDNS: Bool,
         onReady: @escaping (UInt16) -> Void, onError: @escaping () -> Void) {
        self.queue = queue
        self.interface = interface
        self.dns = dns
        self.preferEncryptedDNS = preferEncryptedDNS
        self.onReady = onReady
        self.onError = onError
    }

    func start() throws {
        let parameters = NWParameters.udp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            switch state {
            case .ready:
                if let port = listener?.port { self?.onReady(port.rawValue) }
            case .failed:
                self?.onError()
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self, !self.stopped, self.client == nil else {
                connection.cancel()
                return
            }
            self.client = connection
            connection.stateUpdateHandler = { [weak self] state in
                if case .ready = state { self?.receiveFromClient() }
            }
            connection.start(queue: self.queue)
        }
        listener.start(queue: queue)

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .seconds(30), repeating: .seconds(30))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let now = DispatchTime.now()
            for key in self.peers.filter({ now >= $0.value.lastUsed + .seconds(120) }).keys {
                self.removePeer(for: key)
            }
        }
        self.timer = timer
        timer.resume()
    }

    func stop() {
        stopped = true
        listener?.cancel()
        client?.cancel()
        timer?.cancel()
        resolving.values.forEach { $0() }
        resolving.removeAll()
        for key in Array(peers.keys) { removePeer(for: key) }
    }

    private func receiveFromClient() {
        client?.receiveMessage { [weak self] data, _, _, error in
            guard let self, !self.stopped else { return }
            guard error == nil else { self.onError(); return }
            if let data { self.forward(data) }
            self.receiveFromClient()
        }
    }

    private func forward(_ datagram: Data) {
        guard let packet = Self.parse(datagram) else { return }
        let key = NWEndpoint.hostPort(host: packet.host, port: packet.port)
        if let peer = peers[key] {
            peer.lastUsed = .now()
            if peer.ready {
                peer.connection.send(content: packet.body, completion: .idempotent)
            } else if peer.pending.count < 24 {
                peer.pending.append(packet.body)
            }
            return
        }

        guard peers.count + resolving.count < 32, resolving[key] == nil else { return }
        if case .name(let hostname, _) = packet.host {
            resolving[key] = lookupDomain(hostname, interface: interface, queue: queue, dns: dns,
                                           preferEncrypted: preferEncryptedDNS) { [weak self] hosts in
                guard let self, !self.stopped else { return }
                self.resolving.removeValue(forKey: key)
                if let host = hosts.first {
                    self.openPeer(key: key, host: host, port: packet.port, header: packet.header, body: packet.body)
                }
            }
        } else {
            openPeer(key: key, host: packet.host, port: packet.port, header: packet.header, body: packet.body)
        }
    }

    private func openPeer(key: NWEndpoint, host: NWEndpoint.Host, port: NWEndpoint.Port, header: Data, body: Data) {
        let parameters = DirectInterfaces.parameters(for: interface, datagrams: true)
        let connection = NWConnection(host: host, port: port, using: parameters)
        let peer = Peer(connection: connection, header: header)
        peer.pending.append(body)
        peers[key] = peer
        connection.stateUpdateHandler = { [weak self, weak peer] state in
            guard let self, let peer, self.peers[key] === peer else { return }
            switch state {
            case .ready:
                guard DirectInterfaces.uses(self.interface, path: peer.connection.currentPath) else {
                    self.removePeer(for: key)
                    return
                }
                peer.ready = true
                for payload in peer.pending { peer.connection.send(content: payload, completion: .idempotent) }
                peer.pending.removeAll()
                self.receiveFromPeer(peer, key: key)
            case .failed, .waiting, .cancelled:
                self.removePeer(for: key)
            default:
                break
            }
        }
        connection.pathUpdateHandler = { [weak self, weak peer] path in
            guard let self, let peer, peer.ready, self.peers[key] === peer else { return }
            if !DirectInterfaces.uses(self.interface, path: path) { self.removePeer(for: key) }
        }
        connection.start(queue: queue)
    }

    private func receiveFromPeer(_ peer: Peer, key: NWEndpoint) {
        peer.connection.receiveMessage { [weak self, weak peer] data, _, _, error in
            guard let self, let peer, self.peers[key] === peer else { return }
            guard error == nil else { self.removePeer(for: key); return }
            if let data {
                peer.lastUsed = .now()
                self.client?.send(content: peer.header + data, completion: .idempotent)
            }
            self.receiveFromPeer(peer, key: key)
        }
    }

    private func removePeer(for key: NWEndpoint) {
        guard let peer = peers.removeValue(forKey: key) else { return }
        peer.connection.stateUpdateHandler = nil
        peer.connection.pathUpdateHandler = nil
        peer.connection.cancel()
    }

    private static func parse(_ packet: Data) -> (host: NWEndpoint.Host, port: NWEndpoint.Port, header: Data, body: Data)? {
        let bytes = [UInt8](packet)
        guard bytes.count >= 7, bytes.prefix(3).allSatisfy({ $0 == 0 }) else { return nil }
        let range: Range<Int>
        switch bytes[3] {
        case 1: range = 4..<8
        case 3: range = 5..<(5 + Int(bytes[4]))
        case 4: range = 4..<20
        default: return nil
        }
        let end = range.upperBound
        guard bytes.count >= end + 2, !range.isEmpty else { return nil }
        let address = Data(bytes[range])
        let host: NWEndpoint.Host?
        switch bytes[3] {
        case 1: host = IPv4Address(address).map(NWEndpoint.Host.ipv4)
        case 4: host = IPv6Address(address).map(NWEndpoint.Host.ipv6)
        default: host = String(data: address, encoding: .ascii).map { NWEndpoint.Host($0) }
        }
        let number = UInt16(bytes[end]) << 8 | UInt16(bytes[end + 1])
        guard let host, number != 0, let port = NWEndpoint.Port(rawValue: number) else { return nil }
        return (host, port, Data(bytes.prefix(end + 2)), Data(bytes.dropFirst(end + 2)))
    }
}
