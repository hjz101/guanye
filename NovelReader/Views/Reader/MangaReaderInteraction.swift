import Foundation
import CoreGraphics

enum MangaReaderInteraction {
    static func pageIndex(for proposed: Double, pageCount: Int, canCommit: Bool) -> Int? {
        guard canCommit, pageCount > 0, proposed.isFinite else { return nil }
        return Int(min(max(proposed.rounded(), 0), Double(pageCount - 1)))
    }

    static func spreadAnchor(pageIndex: Int, doublePage: Bool) -> Int {
        doublePage ? max(0, pageIndex) / 2 * 2 : max(0, pageIndex)
    }
}

struct MangaPageZoom {
    private(set) var scale: CGFloat = 1
    private(set) var offset = CGSize.zero
    var capturesPan: Bool { scale > 1.01 }

    mutating func setScale(_ value: CGFloat) {
        scale = value.isFinite ? min(max(value, 1), 2.8) : 1
        if !capturesPan { offset = .zero }
    }

    mutating func toggleDoubleTap() {
        setScale(capturesPan ? 1 : 2)
        offset = .zero
    }

    mutating func pan(to proposed: CGSize, viewport: CGSize) {
        guard capturesPan else { offset = .zero; return }
        let x = max(0, viewport.width) * (scale - 1) / 2
        let y = max(0, viewport.height) * (scale - 1) / 2
        offset = CGSize(width: min(max(proposed.width, -x), x),
                        height: min(max(proposed.height, -y), y))
    }

    mutating func reset() {
        scale = 1
        offset = .zero
    }
}
