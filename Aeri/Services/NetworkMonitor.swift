import Foundation
import Network
import Observation

/// Live iOS network path monitor (Wi-Fi vs Cellular 4G/5G) powered by Apple's Network framework.
@Observable
@MainActor
final class NetworkMonitor {
    static let shared = NetworkMonitor()

    private(set) var isOnCellular: Bool = false
    private(set) var isExpensive: Bool = false
    private(set) var isConnected: Bool = true

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "app.aerimusic.ios.network-monitor", qos: .utility)

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let cellular = path.usesInterfaceType(.cellular)
            let expensive = path.isExpensive
            let connected = (path.status == .satisfied)
            Task { @MainActor [weak self] in
                self?.isOnCellular = cellular
                self?.isExpensive = expensive
                self?.isConnected = connected
            }
        }
        monitor.start(queue: queue)
    }
}
