import Foundation
import Network
import Observation

/// Lightweight reactive cellular/Wi-Fi monitor using Apple's Network framework (zero external dependencies).
@Observable
@MainActor
final class NetworkMonitor {
    static let shared = NetworkMonitor()

    private(set) var isCellular: Bool = false
    private(set) var isConnected: Bool = true

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.aeri.ios.network-monitor", qos: .utility)

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let cellularOnly = path.usesInterfaceType(.cellular)
                && !path.usesInterfaceType(.wifi)
                && !path.usesInterfaceType(.wiredEthernet)
            let connected = path.status == .satisfied
            Task { @MainActor [weak self] in
                self?.isCellular = cellularOnly
                self?.isConnected = connected
            }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }
}
