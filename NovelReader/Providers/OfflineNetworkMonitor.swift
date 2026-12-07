import Foundation
import Network

/// Observes whether the device is on Wi-Fi. Fails closed (assumes cellular) until the first update.
@Observable
@MainActor
final class OfflineNetworkMonitor {
    private(set) var isOnWiFi = false
    private(set) var hasWiFi = false

    private let monitor: NWPathMonitor
    private let queue = DispatchQueue(label: "com.novelreader.offline.network")

    init() {
        monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let onWiFi = path.usesInterfaceType(.wifi)
            Task { @MainActor [weak self] in
                self?.isOnWiFi = onWiFi
                self?.hasWiFi = true
            }
        }
        monitor.start(queue: queue)
    }

    deinit { monitor.cancel() }

    var description: String {
        guard hasWiFi else { return "网络检测中" }
        return isOnWiFi ? "Wi-Fi" : "蜂窝网络"
    }
}
