import Foundation

/// An action a reader grid cell can perform.
enum TapZoneAction: String, CaseIterable, Codable, Sendable {
    case nextPage = "next"
    case previousPage = "previous"
    case toggleHUD = "menu"
    case addBookmark = "bookmark"
    case toggleTheme = "theme"
    case showAICompanion = "ai"
    case brightnessUp = "brighter"
    case brightnessDown = "darker"
    case none = "none"

    var label: String {
        switch self {
        case .nextPage: return "下一页"
        case .previousPage: return "上一页"
        case .toggleHUD: return "呼出菜单"
        case .addBookmark: return "添加书签"
        case .toggleTheme: return "切换日夜"
        case .showAICompanion: return "AI 伴读"
        case .brightnessUp: return "调亮"
        case .brightnessDown: return "调暗"
        case .none: return "无动作"
        }
    }

    var systemImage: String {
        switch self {
        case .nextPage: return "chevron.right"
        case .previousPage: return "chevron.left"
        case .toggleHUD: return "ellipsis"
        case .addBookmark: return "bookmark"
        case .toggleTheme: return "moon.circle"
        case .showAICompanion: return "sparkles"
        case .brightnessUp: return "sun.max"
        case .brightnessDown: return "sun.min"
        case .none: return "slash"
        }
    }
}

/// A 3×3 tap grid. Row 0 is the top third of the screen; column 0 the left third.
///
/// Stored as 9 raw strings and validated on load, so a future action added to the enum never makes
/// an old saved config fail to decode (it falls back to `.none` and the menu guard repairs it).
struct TapZoneConfiguration: Codable, Equatable, Sendable {
    private(set) var actions: [TapZoneAction]

    init(actions: [TapZoneAction]) {
        self.actions = Array(actions.prefix(9))
        while self.actions.count < 9 { self.actions.append(.none) }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode([String].self)
        actions = Array(raw.prefix(9)).map { TapZoneAction(rawValue: $0) ?? .none }
        while actions.count < 9 { actions.append(.none) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(actions.map(\.rawValue))
    }

    subscript(row: Int, column: Int) -> TapZoneAction {
        get {
            guard (0..<3).contains(row), (0..<3).contains(column) else { return .none }
            return actions[row * 3 + column]
        }
        set {
            guard (0..<3).contains(row), (0..<3).contains(column) else { return }
            actions[row * 3 + column] = newValue
        }
    }

    /// Without a menu cell the reader would be trapped in full screen with no way to reach settings.
    var hasMenu: Bool { actions.contains(.toggleHUD) }

    /// Repairs a config that lost its only menu cell: the bottom-middle cell is the least intrusive
    /// place for it, since bottom corners are the common page-turn zones.
    var withMenuGuaranteed: TapZoneConfiguration {
        var copy = self
        if !copy.hasMenu { copy[2, 1] = .toggleHUD }
        return copy
    }

    /// Mirrors columns horizontally (column 0 <-> column 2) for classical RTL vertical-writing mode
    /// so tapping the left side advances to the next page and tapping the right side goes back.
    var mirroredHorizontally: TapZoneConfiguration {
        var copy = self
        for row in 0..<3 {
            let left = self[row, 0]
            let right = self[row, 2]
            copy[row, 0] = right
            copy[row, 2] = left
        }
        return copy
    }

    /// Clamps a point in the page view to a grid cell. Out-of-bounds points map to `.none` rather
    /// than trapping on a negative index.
    static func cell(at point: CGPoint, in size: CGSize) -> (row: Int, column: Int)? {
        guard size.width > 0, size.height > 0,
              point.x >= 0, point.x < size.width,
              point.y >= 0, point.y < size.height else { return nil }
        let column = min(2, max(0, Int(point.x / size.width * 3)))
        let row = min(2, max(0, Int(point.y / size.height * 3)))
        return (row, column)
    }
}

enum TapZonePreset: String, CaseIterable, Identifiable, Sendable {
    case classic = "classic"
    case fullScreenNext = "fullScreenNext"
    case leftHanded = "leftHanded"
    case vertical = "vertical"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .classic: return "经典左右"
        case .fullScreenNext: return "单手全屏下一页"
        case .leftHanded: return "左手模式"
        case .vertical: return "上下翻页"
        }
    }

    /// Grid order: row-major from the top-left.
    var configuration: TapZoneConfiguration {
        switch self {
        case .classic:
            // Left third previous, right third next, centre column toggles the HUD.
            return TapZoneConfiguration(actions: [
                .previousPage, .toggleHUD, .nextPage,
                .previousPage, .toggleHUD, .nextPage,
                .previousPage, .toggleHUD, .nextPage
            ])
        case .fullScreenNext:
            // Anywhere except the middle cell advances; the middle cell is the only way back.
            return TapZoneConfiguration(actions: [
                .nextPage, .nextPage, .nextPage,
                .nextPage, .toggleHUD, .nextPage,
                .nextPage, .nextPage, .nextPage
            ])
        case .leftHanded:
            // Reachable from the thumb on the left edge: left goes forward, right goes back.
            return TapZoneConfiguration(actions: [
                .nextPage, .toggleHUD, .previousPage,
                .nextPage, .toggleHUD, .previousPage,
                .nextPage, .toggleHUD, .previousPage
            ])
        case .vertical:
            // Top third previous, bottom third next; centre row keeps the menu.
            return TapZoneConfiguration(actions: [
                .previousPage, .previousPage, .previousPage,
                .toggleHUD, .none, .toggleHUD,
                .nextPage, .nextPage, .nextPage
            ])
        }
    }
}
