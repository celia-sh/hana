import Foundation
import Network
import Observation

@Observable
final class NetworkMonitor {
    private let monitor: NWPathMonitor
    private let queue = DispatchQueue(label: "NetworkMonitor")

    private(set) var isExpensive = false
    private(set) var usesCellular = false
    private(set) var status: NWPath.Status = .requiresConnection

    var shouldTreatAsMetered: Bool {
        isExpensive || usesCellular
    }

    var statusTitle: String {
        switch status {
        case .satisfied:
            String(localized: "已连接")
        case .unsatisfied:
            String(localized: "未连接")
        case .requiresConnection:
            String(localized: "需要连接")
        @unknown default:
            String(localized: "未知")
        }
    }

    init(monitor: NWPathMonitor = NWPathMonitor()) {
        self.monitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                self?.status = path.status
                self?.isExpensive = path.isExpensive
                self?.usesCellular = path.usesInterfaceType(.cellular)
            }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }
}
