import Foundation
import Network

// Each handshake reads only the exact bytes needed, leaving application data in the socket.
final class SOCKSClient {
    private let local: NWConnection
    private let queue: DispatchQueue
    private let datagrams: Bool
    private let dns: EncryptedDNS
    private let preferEncryptedDNS: Bool
    private let selectInterface: () -> NWInterface?
    private let onConnected: () -> Void
    private let onFinish: (Bool) -> Void
    private var cancelLookup: (() -> Void)?
    private var remote: NWConnection?
    private var udp: SOCKSUDPAssociation?
    private var timeout: DispatchWorkItem?
    private var attemptTimeout: DispatchWorkItem?
    private var finished = false
    private var ready = false
    private var finishedDirections = 0

    init(connection: NWConnection, queue: DispatchQueue, datagrams: Bool, dns: EncryptedDNS,
         preferEncryptedDNS: Bool,
         selectInterface: @escaping () -> NWInterface?,
         onConnected: @escaping () -> Void, onFinish: @escaping (Bool) -> Void) {
        local = connection
        self.queue = queue
        self.datagrams = datagrams
        self.dns = dns
        self.preferEncryptedDNS = preferEncryptedDNS
        self.selectInterface = selectInterface
        self.onConnected = onConnected
        self.onFinish = onFinish
    }

    func start() {
        resetTimeout()
        local.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready: self.readGreeting()
            case .failed, .cancelled: self.finish(failed: self.ready)
            default: break
            }
        }
        local.start(queue: queue)
    }

    private func readGreeting() {
        read(2) { [weak self] header in
            guard let self else { return }
            guard header[0] == 5, header[1] > 0 else {
                self.finish(failed: true)
                return
            }
            self.read(Int(header[1])) { [weak self] methods in
                guard let self else { return }
                guard methods.contains(0) else {
                    self.send([5, 255]) { [weak self] in self?.finish(failed: true) }
                    return
                }
                self.send([5, 0]) { [weak self] in self?.readRequest() }
            }
        }
    }

    private func readRequest() {
        read(4) { [weak self] header in
            guard let self else { return }
            guard header[0] == 5, header[2] == 0 else { self.replyAndClose(1); return }
            let udp = header[1] == 3 && self.datagrams
            guard header[1] == 1 || udp else { self.replyAndClose(7); return }

            switch header[3] {
            case 1: self.readAddress(length: 4, udp: udp) { IPv4Address($0).map(NWEndpoint.Host.ipv4) }
            case 3:
                self.read(1) { [weak self] length in
                    self?.readAddress(length: Int(length[0]), udp: udp) {
                        guard let name = String(data: $0, encoding: .ascii), !name.isEmpty,
                              name.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
                        return NWEndpoint.Host(name)
                    }
                }
            case 4: self.readAddress(length: 16, udp: udp) { IPv6Address($0).map(NWEndpoint.Host.ipv6) }
            default: self.replyAndClose(8)
            }
        }
    }

    private func readAddress(length: Int, udp: Bool, parse: @escaping (Data) -> NWEndpoint.Host?) {
        guard length > 0 else { replyAndClose(8); return }
        read(length + 2) { [weak self] data in
            guard let self else { return }
            if udp { self.associateUDP(); return }
            let portNumber = UInt16(data[length]) << 8 | UInt16(data[length + 1])
            guard let host = parse(Data(data.prefix(length))), portNumber != 0,
                  let port = NWEndpoint.Port(rawValue: portNumber) else {
                self.replyAndClose(8)
                return
            }
            self.connect(to: host, port: port)
        }
    }

    private func associateUDP() {
        guard let interface = selectInterface() else { replyAndClose(3); return }
        let relay = SOCKSUDPAssociation(queue: queue, interface: interface, dns: dns,
                                        preferEncryptedDNS: preferEncryptedDNS, onReady: { [weak self] port in
            guard let self, !self.finished, !self.ready else { return }
            self.ready = true
            self.timeout?.cancel()
            let reply: [UInt8] = [5, 0, 0, 1, 127, 0, 0, 1, UInt8(port >> 8), UInt8(truncatingIfNeeded: port)]
            self.send(reply) { [weak self] in
                self?.onConnected()
                self?.waitForUDPControlClose()
            }
        }, onError: { [weak self] in
            guard let self else { return }
            if self.ready { self.finish(failed: true) } else { self.replyAndClose(1) }
        })
        udp = relay
        do { try relay.start() } catch { replyAndClose(1) }
    }

    private func waitForUDPControlClose() {
        local.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] _, _, eof, error in
            guard let self, !self.finished else { return }
            if eof || error != nil { self.finish(failed: error != nil) } else { self.waitForUDPControlClose() }
        }
    }

    private func connect(to host: NWEndpoint.Host, port: NWEndpoint.Port) {
        guard let interface = selectInterface() else { replyAndClose(3); return }
        resetTimeout(reply: 6)
        if case .name(let hostname, _) = host {
            cancelLookup = lookupDomain(hostname, interface: interface, queue: queue, dns: dns,
                                        preferEncrypted: preferEncryptedDNS) { [weak self] hosts in
                guard let self, !self.finished else { return }
                self.cancelLookup = nil
                self.attempt(hosts[...], port: port, interface: interface)
            }
        } else {
            attempt([host][...], port: port, interface: interface)
        }
    }

    private func attempt(_ hosts: ArraySlice<NWEndpoint.Host>, port: NWEndpoint.Port, interface: NWInterface) {
        guard let host = hosts.first else { replyAndClose(4); return }
        let parameters = DirectInterfaces.parameters(for: interface)
        let remote = NWConnection(host: host, port: port, using: parameters)
        self.remote = remote
        let nextAddress = { [weak self, weak remote] in
            guard let self, let remote, self.remote === remote, !self.finished, !self.ready else { return }
            self.closeRemote()
            self.attempt(hosts.dropFirst(), port: port, interface: interface)
        }
        if hosts.count > 1 {
            let timer = DispatchWorkItem(block: nextAddress)
            attemptTimeout = timer
            queue.asyncAfter(deadline: .now() + .seconds(2), execute: timer)
        }
        remote.stateUpdateHandler = { [weak self, weak remote] state in
            guard let self, let remote, self.remote === remote, !self.finished else { return }
            switch state {
            case .ready:
                guard !self.ready else { return }
                guard DirectInterfaces.uses(interface, path: remote.currentPath) else {
                    self.replyAndClose(3)
                    return
                }
                self.ready = true
                self.timeout?.cancel()
                self.attemptTimeout?.cancel()
                self.send(Self.reply(0)) { [weak self, weak remote] in
                    guard let self, let remote else { return }
                    self.onConnected()
                    self.pipe(from: self.local, to: remote)
                    self.pipe(from: remote, to: self.local)
                }
            case .failed, .waiting:
                if self.ready { self.finish(failed: true) } else { nextAddress() }
            case .cancelled:
                self.finish(failed: self.ready)
            default:
                break
            }
        }
        remote.pathUpdateHandler = { [weak self, weak remote] path in
            guard let self, let remote, self.remote === remote, self.ready, !self.finished else { return }
            if !DirectInterfaces.uses(interface, path: path) { self.finish(failed: true) }
        }
        remote.start(queue: queue)
    }

    private func pipe(from source: NWConnection, to target: NWConnection) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) {
            [weak self] data, _, eof, error in
            guard let self, !self.finished else { return }
            guard error == nil else { self.finish(failed: true); return }
            if (data?.isEmpty ?? true), !eof {
                self.pipe(from: source, to: target)
                return
            }
            target.send(content: data, contentContext: eof ? .finalMessage : .defaultMessage,
                        isComplete: true, completion: .contentProcessed { [weak self] error in
                guard let self, !self.finished else { return }
                if error != nil {
                    self.finish(failed: true)
                } else if eof {
                    self.finishedDirections += 1
                    if self.finishedDirections == 2 { self.finish() }
                } else {
                    self.pipe(from: source, to: target)
                }
            })
        }
    }

    private func read(_ count: Int, then: @escaping (Data) -> Void) {
        local.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, _, error in
            guard let self, !self.finished else { return }
            guard error == nil, let data, data.count == count else { self.finish(failed: true); return }
            then(data)
        }
    }

    private func send(_ bytes: [UInt8], then: @escaping () -> Void) {
        local.send(content: Data(bytes), completion: .contentProcessed { [weak self] error in
            guard let self, !self.finished else { return }
            if error == nil { then() } else { self.finish(failed: true) }
        })
    }

    private static func reply(_ code: UInt8) -> [UInt8] {
        [5, code, 0, 1, 0, 0, 0, 0, 0, 0]
    }

    private func replyAndClose(_ code: UInt8) {
        closeRemote()
        cancelLookup?()
        cancelLookup = nil
        timeout?.cancel()
        send(Self.reply(code)) { [weak self] in self?.finish(failed: true) }
    }

    private func resetTimeout(reply: UInt8? = nil) {
        timeout?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            if let reply { self?.replyAndClose(reply) } else { self?.finish(failed: true) }
        }
        self.timeout = timeout
        queue.asyncAfter(deadline: .now() + .seconds(12), execute: timeout)
    }

    func finish(failed: Bool = false) {
        guard !finished else { return }
        finished = true
        timeout?.cancel()
        cancelLookup?()
        cancelLookup = nil
        udp?.stop()
        udp = nil
        local.stateUpdateHandler = nil
        local.cancel()
        closeRemote()
        onFinish(failed)
    }

    private func closeRemote() {
        attemptTimeout?.cancel()
        attemptTimeout = nil
        remote?.stateUpdateHandler = nil
        remote?.pathUpdateHandler = nil
        remote?.cancel()
        remote = nil
    }
}
