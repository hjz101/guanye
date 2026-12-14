import Foundation
import Observation
import UserNotifications

/// Tracks per-book "养肥开宰" chapter-buffer alert preferences and fires deduplicated
/// local notifications when a serial book reaches its target unread chapter count.
@Observable
@MainActor
final class FattenGoalAlertManager {
    static let shared = FattenGoalAlertManager()

    private let enabledKey = "guanye.fattenAlert.notifyEnabled"
    private let signaturesKey = "guanye.fattenAlert.notifiedSignatures"

    var notifyOnGoalReached: Bool {
        didSet {
            UserDefaults.standard.set(notifyOnGoalReached, forKey: enabledKey)
        }
    }

    private(set) var permissionDenied = false
    private var notifiedSignatures: [String: String] = [:]

    private init() {
        notifyOnGoalReached = UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
        notifiedSignatures = UserDefaults.standard.dictionary(forKey: signaturesKey) as? [String: String] ?? [:]
    }

    func setNotifyEnabledWithPermissionCheck(_ enabled: Bool) async {
        if !enabled {
            notifyOnGoalReached = false
            permissionDenied = false
            return
        }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            notifyOnGoalReached = true
            permissionDenied = false
        case .notDetermined:
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            notifyOnGoalReached = granted
            permissionDenied = !granted
        case .denied:
            notifyOnGoalReached = false
            permissionDenied = true
        @unknown default:
            notifyOnGoalReached = false
        }
    }

    /// Evaluates whether a newly updated book crossed its fattening threshold and fires
    /// a local notification once per threshold milestone.
    func evaluateAfterUpdate(book: Book) {
        guard notifyOnGoalReached, book.isFattenGoalReached else { return }
        let bookKey = book.id.uuidString
        let target = book.resolvedFattenTarget
        let remaining = max(0, book.totalChapters - book.currentChapterIndex - 1)
        let signature = "\(target):\(book.currentChapterIndex)"
        guard notifiedSignatures[bookKey] != signature else { return }
        notifiedSignatures[bookKey] = signature
        UserDefaults.standard.set(notifiedSignatures, forKey: signaturesKey)

        let title = "「\(book.title)」已养肥可开宰"
        let body = "已攒够 \(remaining) 章未读（目标 \(target) 章），随时可以一口气畅读。"
        let identifier = "guanye.fatten.\(bookKey)"

        Task {
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                return
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
            let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
            try? await center.add(request)
        }
    }

    func resetNotificationMilestone(for bookID: UUID) {
        notifiedSignatures.removeValue(forKey: bookID.uuidString)
        UserDefaults.standard.set(notifiedSignatures, forKey: signaturesKey)
    }
}
