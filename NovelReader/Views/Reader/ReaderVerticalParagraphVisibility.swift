import Foundation

/// Keeps the first body paragraph intersecting the viewport, regardless of callback order.
struct ReaderVerticalParagraphVisibility {
    struct StreamParagraphKey: Hashable, Comparable, Sendable {
        let chapterIndex: Int
        let paragraphIndex: Int

        static func < (lhs: StreamParagraphKey, rhs: StreamParagraphKey) -> Bool {
            if lhs.chapterIndex != rhs.chapterIndex {
                return lhs.chapterIndex < rhs.chapterIndex
            }
            return lhs.paragraphIndex < rhs.paragraphIndex
        }
    }

    private var renderToken: UUID?
    private(set) var visibleParagraphs: Set<Int> = []
    var firstVisibleParagraph: Int? { visibleParagraphs.min() }

    private var streamResetToken: UUID?
    private var segmentRenderTokens: [Int: UUID] = [:]
    private(set) var visibleStreamParagraphs: Set<StreamParagraphKey> = []
    var firstVisibleStreamParagraph: StreamParagraphKey? { visibleStreamParagraphs.min() }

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

    /// Tracks visible `(chapterIndex, paragraphIndex)` pairs across all mounted segments in the vertical stream
    /// and deterministically returns the topmost visible paragraph so boundary peeking never ping-pongs chapters.
    mutating func updateStream(
        chapterIndex: Int,
        paragraphIndex: Int,
        isVisible: Bool,
        segmentRenderToken: UUID,
        expectedSegmentRenderToken: UUID?,
        streamResetToken: UUID,
        mountedChapterIndices: Set<Int> = []
    ) -> StreamParagraphKey? {
        if self.streamResetToken != streamResetToken {
            self.streamResetToken = streamResetToken
            segmentRenderTokens.removeAll()
            visibleStreamParagraphs.removeAll()
        }
        if !mountedChapterIndices.isEmpty {
            visibleStreamParagraphs = visibleStreamParagraphs.filter { mountedChapterIndices.contains($0.chapterIndex) }
            segmentRenderTokens = segmentRenderTokens.filter { mountedChapterIndices.contains($0.key) }
        }
        guard let expectedToken = expectedSegmentRenderToken,
              segmentRenderToken == expectedToken else {
            return firstVisibleStreamParagraph
        }
        if segmentRenderTokens[chapterIndex] != segmentRenderToken {
            segmentRenderTokens[chapterIndex] = segmentRenderToken
            visibleStreamParagraphs = visibleStreamParagraphs.filter { $0.chapterIndex != chapterIndex }
        }
        let key = StreamParagraphKey(chapterIndex: chapterIndex, paragraphIndex: paragraphIndex)
        if isVisible {
            visibleStreamParagraphs.insert(key)
        } else {
            visibleStreamParagraphs.remove(key)
        }
        return firstVisibleStreamParagraph
    }
}
