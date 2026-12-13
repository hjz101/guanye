import ActivityKit
import Foundation
import Observation

/// Manages Guanye's task Live Activities (Focus Timer, Offline Chapter Download, Update Radar)
/// with safe runtime guards so unsigned or entitlement-free builds never crash.
@Observable
@MainActor
final class GuanyeLiveActivityManager {
    static let shared = GuanyeLiveActivityManager()

    private(set) var isSupportedBySystem: Bool = ActivityAuthorizationInfo().areActivitiesEnabled
    @ObservationIgnored private var activeActivities: [GuanyeTaskActivityAttributes.TaskKind: Activity<GuanyeTaskActivityAttributes>] = [:]

    private init() {}

    func refreshAuthorization() {
        isSupportedBySystem = ActivityAuthorizationInfo().areActivitiesEnabled
    }

    func startOrUpdate(
        kind: GuanyeTaskActivityAttributes.TaskKind,
        title: String,
        subtitle: String,
        progress: Double,
        statusBadge: String,
        isCompleted: Bool = false
    ) {
        let enabled = ActivityAuthorizationInfo().areActivitiesEnabled
        isSupportedBySystem = enabled
        guard enabled else { return }

        let state = GuanyeTaskActivityAttributes.ContentState(
            subtitle: subtitle,
            progress: min(max(0, progress), 1),
            statusBadge: statusBadge,
            isCompleted: isCompleted
        )

        if let existing = activeActivities[kind] {
            let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(600))
            Task {
                await existing.update(content)
                if isCompleted {
                    try? await Task.sleep(for: .seconds(4))
                    await existing.end(content, dismissalPolicy: .default)
                }
            }
            if isCompleted {
                activeActivities.removeValue(forKey: kind)
            }
            return
        }

        let attrs = GuanyeTaskActivityAttributes(taskKind: kind, title: title)
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(600))
        do {
            let activity = try Activity.request(attributes: attrs, content: content, pushType: nil)
            activeActivities[kind] = activity
        } catch {
            // Silently degrade when Live Activities entitlement is unavailable (e.g., personal sideloaded IPA).
        }
    }

    func end(kind: GuanyeTaskActivityAttributes.TaskKind, finalSubtitle: String? = nil) {
        guard let existing = activeActivities.removeValue(forKey: kind) else { return }
        let finalState = GuanyeTaskActivityAttributes.ContentState(
            subtitle: finalSubtitle ?? "已完成",
            progress: 1.0,
            statusBadge: "完成",
            isCompleted: true
        )
        let content = ActivityContent(state: finalState, staleDate: nil)
        Task {
            await existing.end(content, dismissalPolicy: .immediate)
        }
    }
}
