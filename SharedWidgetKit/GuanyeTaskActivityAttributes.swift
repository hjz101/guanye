import ActivityKit
import Foundation

/// Shared Live Activity attributes for Guanye reading focus timer, offline chapter caching,
/// and bookshelf update radar — compiled into both the main app and WidgetKit extension.
struct GuanyeTaskActivityAttributes: ActivityAttributes {
    enum TaskKind: String, Codable, Hashable, Sendable {
        case focusTimer = "focus"
        case offlineDownload = "download"
        case updateRadar = "radar"
        case aiCollect = "ai_collect"
        case eyeRest = "eye_rest"

        var symbolName: String {
            switch self {
            case .focusTimer: return "timer"
            case .offlineDownload: return "arrow.down.circle.fill"
            case .updateRadar: return "dot.radiowaves.left.and.right"
            case .aiCollect: return "sparkles"
            case .eyeRest: return "eye.fill"
            }
        }

        var badgeTitle: String {
            switch self {
            case .focusTimer: return "专注阅读"
            case .offlineDownload: return "离线缓存"
            case .updateRadar: return "追更雷达"
            case .aiCollect: return "AI 伴读"
            case .eyeRest: return "护眼伴读"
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
