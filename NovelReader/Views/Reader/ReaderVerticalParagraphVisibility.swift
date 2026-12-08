import Foundation

/// Keeps the first body paragraph intersecting the viewport, regardless of callback order.
struct ReaderVerticalParagraphVisibility {
    private var renderToken: UUID?
    private(set) var visibleParagraphs: Set<Int> = []
    var firstVisibleParagraph: Int? { visibleParagraphs.min() }

    mutating func update(paragraphIndex: Int, isVisible: Bool, renderToken: UUID, currentRenderToken: UUID) -> Int? {
        guard renderToken == currentRenderToken else { return nil }
        if self.renderToken != renderToken {
            self.renderToken = renderToken
            visibleParagraphs.removeAll()
        }
        if isVisible {
            visibleParagraphs.insert(paragraphIndex)
        } else {
            visibleParagraphs.remove(paragraphIndex)
        }
        return firstVisibleParagraph
    }
}
