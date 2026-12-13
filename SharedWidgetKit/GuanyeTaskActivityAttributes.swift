import ActivityKit
import Foundation

/// Shared Live Activity attributes for Guanye reading focus timer, offline chapter caching,
/// and bookshelf update radar — compiled into both the main app and WidgetKit extension.
struct GuanyeTaskActivityAttributes: ActivityAttributes {
    enum TaskKind: String, Codable, Hashable, Sendable {
        case focusTimer = "focus"
        case offlineDownload = "download"
        case updateRadar = "radar"

        var symbolName: String {
            switch self {
            case .focusTimer: return "timer"
            case .offlineDownload: return "arrow.down.circle.fill"
            case .updateRadar: return "dot.radiowaves.left.and.right"
            }
        }

        var badgeTitle: String {
            switch self {
            case .focusTimer: return "专注阅读"
            case .offlineDownload: return "离线缓存"
            case .updateRadar: return "追更雷达"
            }
        }
    }

    struct ContentState: Codable, Hashable {
        var subtitle: String
        var progress: Double
        var statusBadge: String
        var isCompleted: Bool
    }

    var taskKind: TaskKind
    var title: String
}
