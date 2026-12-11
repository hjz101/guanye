import AppIntents
import Foundation

/// Cross-target bridge delivering Control Center widget actions into the main app's privacy-guarded ingress.
enum GuanyeControlActionBridge {
    static let pendingRouteKey = "guanye.control.pendingRouteURL.v1"
    static let didEnqueueNotification = Notification.Name("NovelReader.ControlActionBridge.didEnqueue")

    private static func sharedDefaults() -> UserDefaults {
        UserDefaults(suiteName: WidgetAppGroup.suiteName) ?? .standard
    }

    static func enqueueRoute(_ urlString: String, defaults: UserDefaults? = nil) {
        (defaults ?? sharedDefaults()).set(urlString, forKey: pendingRouteKey)
        NotificationCenter.default.post(name: didEnqueueNotification, object: nil)
    }

    static func consumePendingRoute(defaults: UserDefaults? = nil) -> URL? {
        let store = defaults ?? sharedDefaults()
        guard let raw = store.string(forKey: pendingRouteKey), !raw.isEmpty else { return nil }
        store.removeObject(forKey: pendingRouteKey)
        return URL(string: raw)
    }
}

struct ControlResumeReadingIntent: AppIntent {
    static let title: LocalizedStringResource = "观页 · 继续阅读"
    static let description = IntentDescription("从控制中心直接打开最近阅读的书籍")
    static let openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        if let latest = ReadingWidgetSnapshotStore.load().first {
            GuanyeControlActionBridge.enqueueRoute("guanye://open?bookId=\(latest.id)")
        } else {
            GuanyeControlActionBridge.enqueueRoute("guanye://resume")
        }
        return .result()
    }
}

struct ControlResumeListeningIntent: AppIntent {
    static let title: LocalizedStringResource = "观页 · 一键听书"
    static let description = IntentDescription("从控制中心直接唤醒听书播放器")
    static let openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        GuanyeControlActionBridge.enqueueRoute("guanye://audio")
        return .result()
    }
}

struct ControlToggleNightModeIntent: AppIntent {
    static let title: LocalizedStringResource = "观页 · 日夜切换"
    static let description = IntentDescription("从控制中心一键切换日间与夜间护眼外观")
    static let openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        GuanyeControlActionBridge.enqueueRoute("guanye://appearance?toggle=1")
        return .result()
    }
}
