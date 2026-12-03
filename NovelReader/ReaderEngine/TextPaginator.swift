import CoreText
import Foundation
import UIKit

struct ReaderTypographyConfig: Equatable, Sendable {
    let fontFamily: ReaderFontFamily
    let fontSize: CGFloat
    let lineSpacing: CGFloat
    let paragraphSpacing: CGFloat
    let horizontalMargin: CGFloat
    let verticalInsetTop: CGFloat
    let verticalInsetBottom: CGFloat
    let theme: ReaderTheme
}

struct PageSlice: Equatable, Sendable {
    let pageIndex: Int
    /// UTF-16 range inside the chapter's rendered NSAttributedString.
    let range: NSRange
    let plainTextPreview: String
}

/// CoreText-based paginator that slices a single chapter into exact page ranges
/// and supports character-offset anchoring across font/layout changes.
enum TextPaginator {
    static func buildAttributedChapter(
        title: String,
        content: String,
        config: ReaderTypographyConfig
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()

        // Chapter Title
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty {
            let titleParagraph = NSMutableParagraphStyle()
            titleParagraph.lineSpacing = 6
            titleParagraph.paragraphSpacing = 18
            titleParagraph.alignment = .left

            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: config.fontFamily.uiFont(size: config.fontSize + 4, weight: .semibold),
                .foregroundColor: config.theme.textUIColor,
                .paragraphStyle: titleParagraph
            ]
            result.append(NSAttributedString(string: cleanTitle + "\n", attributes: titleAttrs))
        }

        // Body Paragraphs
        let bodyParagraph = NSMutableParagraphStyle()
        bodyParagraph.lineSpacing = config.lineSpacing
        bodyParagraph.paragraphSpacing = config.paragraphSpacing
        bodyParagraph.firstLineHeadIndent = config.fontSize * 2
        bodyParagraph.alignment = .justified
        bodyParagraph.lineBreakMode = .byWordWrapping

        let bodyAttrs: [NSAttributedString.Key: Any] = [
            .font: config.fontFamily.uiFont(size: config.fontSize, weight: .regular),
            .foregroundColor: config.theme.textUIColor,
            .paragraphStyle: bodyParagraph
        ]

        let paragraphs = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        let joinedBody = paragraphs.isEmpty ? "（本章暂无内容）" : paragraphs.joined(separator: "\n")
        result.append(NSAttributedString(string: joinedBody, attributes: bodyAttrs))

        return result
    }

    static func textRenderRect(in pageSize: CGSize, config: ReaderTypographyConfig) -> CGRect {
        let width = max(40, pageSize.width - config.horizontalMargin * 2)
        let height = max(60, pageSize.height - config.verticalInsetTop - config.verticalInsetBottom)
        return CGRect(x: config.horizontalMargin, y: config.verticalInsetTop, width: width, height: height)
    }

    static func paginate(
        attributedText: NSAttributedString,
        pageSize: CGSize,
        config: ReaderTypographyConfig
    ) -> [PageSlice] {
        let totalLength = attributedText.length
        guard totalLength > 0, pageSize.width > 40, pageSize.height > 80 else {
            return [PageSlice(pageIndex: 0, range: NSRange(location: 0, length: totalLength), plainTextPreview: "")]
        }

        let rect = textRenderRect(in: pageSize, config: config)
        let path = CGPath(rect: CGRect(origin: .zero, size: rect.size), transform: nil)
        let framesetter = CTFramesetterCreateWithAttributedString(attributedText)
        let nsString = attributedText.string as NSString

        var slices: [PageSlice] = []
        var currentOffset = 0
        var pageIndex = 0
        let maxPagesGuard = 5000

        while currentOffset < totalLength && pageIndex < maxPagesGuard {
            let cfRange = CFRange(location: currentOffset, length: 0)
            let frame = CTFramesetterCreateFrame(framesetter, cfRange, path, nil)
            let visibleRange = CTFrameGetVisibleStringRange(frame)

            guard visibleRange.length > 0 else {
                break
            }

            let nsRange = NSRange(location: currentOffset, length: visibleRange.length)
            let previewLen = min(60, nsRange.length)
            let preview = nsString
                .substring(with: NSRange(location: nsRange.location, length: previewLen))
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            slices.append(PageSlice(pageIndex: pageIndex, range: nsRange, plainTextPreview: preview))
            currentOffset += visibleRange.length
            pageIndex += 1
        }

        if slices.isEmpty {
            slices.append(PageSlice(pageIndex: 0, range: NSRange(location: 0, length: totalLength), plainTextPreview: ""))
        }

        return slices
    }

    /// Maps a saved character offset back to the page containing it after re-pagination.
    static func pageIndex(forCharOffset offset: Int, in slices: [PageSlice]) -> Int {
        guard !slices.isEmpty else { return 0 }
        let clampedOffset = max(0, offset)
        for slice in slices {
            if clampedOffset >= slice.range.location && clampedOffset < NSMaxRange(slice.range) {
                return slice.pageIndex
            }
        }
        return slices.count - 1
    }
}
