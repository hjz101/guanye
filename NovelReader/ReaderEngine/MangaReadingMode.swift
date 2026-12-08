import Foundation

/// How a manga chapter advances: continuous vertical webtoon, or page-by-page left/right.
enum MangaReadingMode: String, CaseIterable, Identifiable, Sendable {
    case vertical
    case rightToLeft
    case leftToRight

    var id: String { rawValue }

    var label: String {
        switch self {
        case .vertical: return "条漫竖滑"
        case .rightToLeft: return "日漫右翻"
        case .leftToRight: return "左翻"
        }
    }

    var systemImage: String {
        switch self {
        case .vertical: return "arrow.down"
        case .rightToLeft: return "arrow.left"
        case .leftToRight: return "arrow.right"
        }
    }

    var isPaged: Bool { self != .vertical }
}

/// Pairs pages for landscape double-page spread without changing page order.
enum MangaPageLayout {
    /// Groups page indices into rows of one or two. The last row keeps a single page.
    /// `rtl` rotates the reading direction: right-to-left puts the higher index on the left.
    static func rows(pageCount: Int, doublePage: Bool, rightToLeft: Bool) -> [[Int]] {
        guard pageCount > 0 else { return [] }
        guard doublePage else { return (0..<pageCount).map { [$0] } }

        var rows: [[Int]] = []
        var index = 0
        while index < pageCount {
            if index + 1 < pageCount {
                let pair = rightToLeft ? [index + 1, index] : [index, index + 1]
                rows.append(pair)
                index += 2
            } else {
                rows.append([index])
                index += 1
            }
        }
        return rows
    }

    /// Prefetch window starting at the visible page, bounded so a long chapter doesn't fetch everything.
    static func prefetchWindow(current: Int, pageCount: Int, ahead: Int = 4) -> [Int] {
        guard pageCount > 0 else { return [] }
        let start = min(max(0, current), pageCount - 1)
        return (start..<min(pageCount, start + ahead + 1)).map { $0 }
    }
}
