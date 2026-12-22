import Foundation
import Observation
import SwiftUI
import UIKit

enum BookshelfProgressStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case glassRing = "glassRing"
    case bottomBarPie = "bottomBarPie"
    case moonPhase = "moonPhase"
    case pageEdgeGauge = "pageEdgeGauge"
    case fiveNodeBamboo = "fiveNodeBamboo"
    case none = "none"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .glassRing: return "液态玻璃环"
        case .bottomBarPie: return "底槽扇形"
        case .moonPhase: return "月相盈亏"
        case .pageEdgeGauge: return "书页切口"
        case .fiveNodeBamboo: return "五节水墨"
        case .none: return "关闭"
        }
    }

    var systemImage: String {
        switch self {
        case .glassRing: return "circle.circle"
        case .bottomBarPie: return "chart.pie"
        case .moonPhase: return "moonphase.waxing.gibbous"
        case .pageEdgeGauge: return "book.pages"
        case .fiveNodeBamboo: return "ellipsis.rectangle"
        case .none: return "eye.slash"
        }
    }
}

enum BookshelfLayoutMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case woodenPlank = "woodenPlank"
    case spine3D = "spine3d"
    case kaleidoscope = "kaleidoscope"
    case vinylCrate = "vinylCrate"
    case deskFlatLay = "deskFlatLay"
    case coverFlowArc = "coverFlowArc"
    case indexCardBox = "indexCardBox"
    case foldingScreen = "foldingScreen"
    case rotatingTower = "rotatingTower"
    case readingTimeline = "readingTimeline"
    case orbitalBookshelf = "orbitalBookshelf"
    case grid = "grid"
    case list = "list"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .woodenPlank: return "实木书架"
        case .spine3D: return "立体书脊"
        case .kaleidoscope: return "万花筒"
        case .vinylCrate: return "黑胶唱片箱"
        case .deskFlatLay: return "俯视书桌"
        case .coverFlowArc: return "弧形书廊"
        case .indexCardBox: return "索引卡盒"
        case .foldingScreen: return "折页屏风"
        case .rotatingTower: return "旋转书塔"
        case .readingTimeline: return "时间轴胶片"
        case .orbitalBookshelf: return "书海星轨"
        case .grid: return "封面网格"
        case .list: return "精简列表"
        }
    }

    var systemImage: String {
        switch self {
        case .woodenPlank: return "books.vertical.fill"
        case .spine3D: return "books.vertical"
        case .kaleidoscope: return "circle.hexagongrid"
        case .vinylCrate: return "tray.full"
        case .deskFlatLay: return "book.pages"
        case .coverFlowArc: return "rectangle.stack"
        case .indexCardBox: return "folder.badge.gearshape"
        case .foldingScreen: return "rectangle.split.3x1"
        case .rotatingTower: return "cylinder.split.1x2"
        case .readingTimeline: return "film.stack"
        case .orbitalBookshelf: return "sparkles"
        case .grid: return "square.grid.2x2"
        case .list: return "list.bullet"
        }
    }

    /// True when the layout displays a top interactive showcase stage paired with the Archive Index grid below.
    var isInteractiveShowcase: Bool {
        switch self {
        case .spine3D, .kaleidoscope, .vinylCrate, .deskFlatLay, .coverFlowArc,
             .indexCardBox, .foldingScreen, .rotatingTower, .orbitalBookshelf:
            return true
        case .woodenPlank, .readingTimeline, .grid, .list:
            return false
        }
    }
}

enum DiscoverRefreshInterval: String, CaseIterable, Identifiable, Codable, Sendable {
    case manualOnly = "manual"
    case minutes15 = "15m"
    case hour1 = "1h"
    case hours6 = "6h"
    case hours24 = "24h"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .manualOnly: return "仅手动刷新"
        case .minutes15: return "每 15 分钟"
        case .hour1: return "每 1 小时"
        case .hours6: return "每 6 小时"
        case .hours24: return "每 24 小时"
        }
    }

    /// `nil` means cached results never expire automatically (only pull-to-refresh or manual button reloads).
    var intervalSeconds: TimeInterval? {
        switch self {
        case .manualOnly: return nil
        case .minutes15: return 15 * 60
        case .hour1: return 60 * 60
        case .hours6: return 6 * 60 * 60
        case .hours24: return 24 * 60 * 60
        }
    }
}

enum ShelfSortOrder: String, CaseIterable, Identifiable, Sendable {
    case recentRead = "recentRead"
    case recentUpdate = "recentUpdate"
    case addedAt = "addedAt"
    case title = "title"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .recentRead: return "最近阅读"
        case .recentUpdate: return "最近更新"
        case .addedAt: return "入架时间"
        case .title: return "书名排序"
        }
    }
}

enum TapPagingLayout: String, CaseIterable, Identifiable, Sendable {
    case standard = "standard"
    case oneHandForward = "oneHandForward"
    case leftHanded = "leftHanded"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .standard: return "标准（左退右进）"
        case .oneHandForward: return "单手（左右皆进）"
        case .leftHanded: return "左手（左进右退）"
        }
    }

    var shortName: String {
        switch self {
        case .standard: return "标准"
        case .oneHandForward: return "单手皆进"
        case .leftHanded: return "左手"
        }
    }
}

