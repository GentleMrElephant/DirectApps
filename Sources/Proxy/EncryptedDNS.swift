import Foundation
import Network

final class EncryptedDNS {
    private struct Answer: Decodable {
        let data: String
        let type: Int
        let TTL: Int?
    }

    private struct Reply: Decodable {
        let Status: Int
        let Answer: [Answer]?
    }

    private typealias Callback = ([NWEndpoint.Host]) -> Void
    private struct Lookup {
        let interface: NWInterface
        var callbacks: [UUID: Callback]
    }

    private let queue: DispatchQueue
    private var cache: [String: (hosts: [NWEndpoint.Host], expires: Date)] = [:]
    private var lookups: [String: Lookup] = [:]
    private var pending: [String] = []
    private var active = 0

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    func start(hostname: String, interface: NWInterface, completion: @escaping ([NWEndpoint.Host]) -> Void) -> () -> Void {
        let name = hostname.lowercased()
        guard !name.isEmpty, name.utf8.count <= 253,
              name.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || [45, 46, 95].contains($0) }) else {
            queue.async { completion([]) }
            return {}
        }
        let key = "\(interface.index):\(name)"
        if let hit = cache[key], hit.expires > Date() {
            queue.async { completion(hit.hosts) }
            return {}
        }

        let id = UUID()
        if lookups[key] != nil {
            lookups[key]?.callbacks[id] = completion
        } else {
            lookups[key] = Lookup(interface: interface, callbacks: [id: completion])
            pending.append(key)
            schedule()
        }
        return { [weak self] in self?.lookups[key]?.callbacks.removeValue(forKey: id) }
    }

    private func schedule() {
        while active < 12, !pending.isEmpty {
            let key = pending.removeFirst()
            guard let lookup = lookups[key], !lookup.callbacks.isEmpty,
                  let name = key.split(separator: ":", maxSplits: 1).last else {
                lookups.removeValue(forKey: key)
                continue
            }
            active += 1
            let hostname = String(name)
            let interface = lookup.interface.name
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let self else { return }
                let result = Self.fetch(hostname: hostname, interface: interface)
                self.queue.async { self.complete(key, result: result) }
            }
        }
    }

    private func complete(_ key: String, result: (hosts: [NWEndpoint.Host], ttl: Int)) {
        active -= 1
        if cache.count >= 1024 {
            cache = cache.filter { $0.value.expires > Date() }
            if cache.count >= 1024 { cache.removeAll(keepingCapacity: true) }
        }
        cache[key] = (result.hosts, Date().addingTimeInterval(TimeInterval(result.ttl)))
        let callbacks = lookups.removeValue(forKey: key)?.callbacks.values
        callbacks?.forEach { $0(result.hosts) }
        schedule()
    }

    private static func fetch(hostname: String, interface: String) -> (hosts: [NWEndpoint.Host], ttl: Int) {
        // The scoped system resolver can be intercepted by another DNS extension. Use HTTPS
        // on the same physical interface, with a numeric bootstrap address and normal TLS trust.
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        process.arguments = [
            "-qfsS", "--noproxy", "*", "--interface", "if!\(interface)",
            "--max-time", "4", "--max-filesize", "32768", "--write-out", "\\n",
            "--resolve", "dns.alidns.com:443:223.5.5.5,[2400:3200::1]",
            "https://dns.alidns.com/resolve?name=\(hostname)&type=A",
            "https://dns.alidns.com/resolve?name=\(hostname)&type=AAAA"
        ]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return ([], 5) }

        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        var hosts: [NWEndpoint.Host] = []
        var ttl = 120
        for line in data.split(separator: 10) {
            guard let reply = try? JSONDecoder().decode(Reply.self, from: Data(line)), reply.Status == 0 else { continue }
            for answer in reply.Answer ?? [] {
                let host: NWEndpoint.Host?
                if answer.type == 1 {
                    host = IPv4Address(answer.data).map(NWEndpoint.Host.ipv4)
                } else if answer.type == 28 {
                    host = IPv6Address(answer.data).map(NWEndpoint.Host.ipv6)
                } else {
                    host = nil
                }
                if let host, !hosts.contains(host) {
                    hosts.append(host)
                    ttl = min(ttl, answer.TTL ?? 60)
                }
            }
        }
        return (hosts, hosts.isEmpty ? 5 : max(1, ttl))
    }
}

func lookupDomain(_ hostname: String, interface: NWInterface, queue: DispatchQueue, dns: EncryptedDNS,
                  preferEncrypted: Bool,
                  completion: @escaping ([NWEndpoint.Host]) -> Void) -> () -> Void {
    let name = hostname.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    let localSuffixes = ["local", "internal", "lan", "home.arpa", "localhost", "onion", "test", "invalid"]
    let isPublicName = name.contains(".") && !localSuffixes.contains { name == $0 || name.hasSuffix(".\($0)") }
    if preferEncrypted && isPublicName {
        return dns.start(hostname: hostname, interface: interface, completion: completion)
    }

    var cancelFallback: (() -> Void)?
    let resolver = ScopedDNS(queue: queue) { hosts in
        let usable = hosts.filter { host in
            guard case .ipv4(let address) = host else { return true }
            let bytes = Array(address.rawValue)
            return bytes[0] != 198 || !(18...19).contains(bytes[1])
        }
        if usable.isEmpty && isPublicName {
            cancelFallback = dns.start(hostname: hostname, interface: interface, completion: completion)
        } else {
            completion(usable)
        }
    }
    let start = DispatchWorkItem { resolver.start(hostname: hostname, interface: interface) }
    queue.async(execute: start)
    return {
        start.cancel()
        resolver.cancel()
        cancelFallback?()
    }
}
