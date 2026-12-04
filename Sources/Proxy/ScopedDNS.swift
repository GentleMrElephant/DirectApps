import Foundation
import Network

// DNS-SD uses the resolver scoped to the chosen interface, including for unicast DNS.
final class ScopedDNS {
    private let queue: DispatchQueue
    private let timeoutSeconds: Int
    private let completion: ([NWEndpoint.Host]) -> Void
    private var service: DNSServiceRef?
    private var timeout: DispatchWorkItem?
    private var settle: DispatchWorkItem?
    private var answers: [NWEndpoint.Host] = []

    init(queue: DispatchQueue, timeoutSeconds: Int = 3, completion: @escaping ([NWEndpoint.Host]) -> Void) {
        self.queue = queue
        self.timeoutSeconds = timeoutSeconds
        self.completion = completion
    }

    func start(hostname: String, interface: NWInterface) {
        let context = Unmanaged.passUnretained(self).toOpaque()
        let protocols = UInt32(kDNSServiceProtocol_IPv4 | kDNSServiceProtocol_IPv6)
        let status = DNSServiceGetAddrInfo(&service, 0, UInt32(interface.index), protocols, hostname, {
            _, flags, _, error, _, address, _, context in
            guard let context else { return }
            let resolver = Unmanaged<ScopedDNS>.fromOpaque(context).takeUnretainedValue()
            resolver.receive(flags: flags, error: error, address: address)
        }, context)
        guard status == kDNSServiceErr_NoError, let service,
              DNSServiceSetDispatchQueue(service, queue) == kDNSServiceErr_NoError else {
            finish()
            return
        }

        let timeout = DispatchWorkItem { [weak self] in self?.finish() }
        self.timeout = timeout
        queue.asyncAfter(deadline: .now() + .seconds(timeoutSeconds), execute: timeout)
    }

    private func receive(flags: DNSServiceFlags, error: DNSServiceErrorType,
                         address: UnsafePointer<sockaddr>?) {
        guard error == kDNSServiceErr_NoError else {
            if error != kDNSServiceErr_NoSuchRecord { finish() }
            return
        }
        guard flags & UInt32(kDNSServiceFlagsAdd) != 0, let address else { return }
        var literal = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let result = getnameinfo(address, socklen_t(address.pointee.sa_len), &literal,
                                 socklen_t(literal.count), nil, 0, NI_NUMERICHOST)
        guard result == 0 else { return }
        let host = NWEndpoint.Host(String(cString: literal))
        if !answers.contains(host) { answers.append(host) }

        // Let the companion A or AAAA result arrive before trying the returned addresses.
        settle?.cancel()
        let settle = DispatchWorkItem { [weak self] in self?.finish() }
        self.settle = settle
        queue.asyncAfter(deadline: .now() + .milliseconds(120), execute: settle)
    }

    private func finish() {
        cancel()
        completion(answers)
    }

    func cancel() {
        timeout?.cancel()
        settle?.cancel()
        if let service {
            DNSServiceRefDeallocate(service)
            self.service = nil
        }
    }
}
