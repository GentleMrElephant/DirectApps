import Foundation
import Network

final class DirectInterfaces {
    private let monitors = [NWPathMonitor(), NWPathMonitor(requiredInterfaceType: .wifi),
                            NWPathMonitor(requiredInterfaceType: .wiredEthernet)]
    private var snapshots: [Int: [NWInterface]] = [:]
    private(set) var available: [NWInterface] = []

    // Read and update the catalog on the queue passed to start.
    func start(queue: DispatchQueue, onChange: @escaping ([NWInterface]) -> Void = { _ in }) {
        for (index, monitor) in monitors.enumerated() {
            monitor.pathUpdateHandler = { [weak self] path in
                guard let self else { return }
                self.snapshots[index] = path.availableInterfaces
                var byName: [String: NWInterface] = [:]
                for interfaces in self.snapshots.values {
                    for interface in interfaces where Self.isSupported(interface) {
                        byName[interface.name] = interface
                    }
                }
                self.available = byName.values.sorted { $0.name < $1.name }
                onChange(self.available)
            }
            monitor.start(queue: queue)
        }
    }

    func cancel() {
        monitors.forEach { $0.cancel() }
    }

    func named(_ name: String) -> NWInterface? {
        available.first { $0.name == name && if_nametoindex(name) == $0.index }
    }

    private static func isSupported(_ interface: NWInterface) -> Bool {
        interface.name.hasPrefix("en") && (interface.type == .wifi || interface.type == .wiredEthernet)
    }

    static func parameters(for interface: NWInterface, datagrams: Bool = false) -> NWParameters {
        let parameters: NWParameters = datagrams ? .udp : .tcp
        parameters.requiredInterface = interface
        parameters.preferNoProxies = true
        return parameters
    }

    static func uses(_ interface: NWInterface, path: NWPath?) -> Bool {
        guard let path, path.status == .satisfied,
              path.usesInterfaceType(interface.type) else { return false }
        return path.availableInterfaces.contains { $0.name == interface.name && $0.index == interface.index }
    }
}
