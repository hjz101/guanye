import Foundation

/// Builds model input from the visible reading boundary, excluding inline discussion.
enum AIReadingContext {
    struct ChapterExcerpt {
        let index: Int
        let title: String
        let text: String
    }

    static func readText(from text: NSAttributedString, throughUTF16Offset offset: Int) -> String {
        let string = text.string as NSString
        var end = min(max(0, offset), text.length)
        if end > 0, end < text.length {
            let composed = string.rangeOfComposedCharacterSequence(at: end - 1)
            if NSMaxRange(composed) > end { end = composed.location }
        }
        var result = ""
        text.enumerateAttributes(in: NSRange(location: 0, length: end)) { attributes, range, _ in
            guard attributes[.novelParagraphIndex] != nil,
                  attributes[.novelChapterTitleLine] == nil,
                  attributes[.novelCommentAnchorID] == nil else { return }
            result += string.substring(with: range)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func excerpt(
        mode: AICompanionMode, chapters: [ChapterExcerpt],
        currentChapterIndex: Int, currentChapterTitle: String,
        currentReadText: String, chapterCount: Int
    ) -> String {
        guard currentChapterIndex >= 0 else { return "" }
        let current = currentReadText.isEmpty ? "" : "【\(currentChapterTitle) · 已显示部分】\n\(currentReadText.suffix(4000))"
        if mode == .chapterSummary { return current }
        let start = max(0, currentChapterIndex - max(0, min(8, chapterCount) - 1))
        let previous = chapters.filter { $0.index >= start && $0.index < currentChapterIndex && !$0.text.isEmpty }
            .sorted { $0.index > $1.index }
        var chunks = current.isEmpty ? [] : [current]
        var remaining = max(0, 10000 - current.count)
        for chapter in previous {
            let chunk = "【\(chapter.title)】\n\(chapter.text.suffix(2200))"
            guard chunk.count + 2 <= remaining else { break }
            chunks.insert(chunk, at: 0)
            remaining -= chunk.count + 2
        }
        return chunks.joined(separator: "\n\n")
    }
}
