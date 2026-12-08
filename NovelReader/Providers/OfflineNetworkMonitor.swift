import Foundation
import Network

/// Observes whether the device is on Wi-Fi. Fails closed (assumes cellular) until the first update.
@Observable
@MainActor
final class OfflineNetworkMonitor {
    private(set) var isOnWiFi = false
    private(set) var hasWiFi = false
    private(set) var hasNetwork = false
    var onChange: (@MainActor () -> Void)?

    private let monitor: NWPathMonitor
    private let queue = DispatchQueue(label: "com.novelreader.offline.network")

    init(startsMonitoring: Bool = true) {
        monitor = NWPathMonitor()
        guard startsMonitoring else { return }
        monitor.pathUpdateHandler = { [weak self] path in
            let onWiFi = path.usesInterfaceType(.wifi)
            Task { @MainActor [weak self] in
                self?.update(isOnWiFi: onWiFi, hasNetwork: path.status == .satisfied)
            }
        }
        monitor.start(queue: queue)
    }

    deinit { monitor.cancel() }

    func update(isOnWiFi: Bool, hasNetwork: Bool) {
        self.isOnWiFi = isOnWiFi && hasNetwork
        self.hasNetwork = hasNetwork
        self.hasWiFi = true
        onChange?()
    }

    var description: String {
        guard hasWiFi else { return "网络检测中" }
        guard hasNetwork else { return "网络不可用" }
        return isOnWiFi ? "Wi-Fi" : "蜂窝网络"
    }
}
