import CoreGraphics
import CoreText
import Foundation
import SwiftUI
import UIKit
import XCTest
@testable import NovelReader

final class TextPaginatorTests: XCTestCase {
    func testLeadingTitleMatchingPreservesSentencesAndUncertainSubstrings() {
        let cases = [
            ("第一章 风雪夜归人", "风雪夜归人。"),
            ("风雪夜归人", "风雪夜归人。"),
            ("风雪夜归人", "风雪夜归人来了。"),
            ("第一章 风雪夜归人已到", "风雪夜归人"),
            ("第一章 风雪夜归人", "第一章 风雪夜归人。"),
            ("风雪，夜归人", "风雪夜归人"),
            ("风雪+夜归人", "风雪夜归人"),
            ("第1章 风雪夜归人", "第2章 风雪夜归人")
        ]
        let comments = ChapterCommentsBundle(anchors: [
            CommentAnchor(id: "opening", paragraphIndex: 0, kind: .paragraph, count: 2, previewText: "开篇"),
            CommentAnchor(id: "tail", paragraphIndex: 1, kind: .godComment, count: 1, previewText: "尾文"),
            CommentAnchor(id: "chapter", paragraphIndex: -1, kind: .chapter, count: 3, previewText: "")
        ])
        for (title, opening) in cases {
            let content = "\r\n  \(opening)  \r\n\r\n完整尾文 TAIL。\r\n"
            XCTAssertEqual(TextPaginator.stripDuplicateLeadingTitle(chapterTitle: title, content: content), content, opening)
            let result = TextPaginator.stripDuplicateLeadingTitle(chapterTitle: title, content: content, comments: comments)
            XCTAssertEqual(result.text, content, opening)
            XCTAssertEqual(result.comments, comments, opening)
        }
    }

    func testIndependentDuplicateTitlesAllowOnlyHeadingAndWhitespaceDifferences() {
        let cases = [
            ("第一章 风雪夜归人", "第一章风雪夜归人"),
            ("第 1 章 初入长安", "第1章：初入长安"),
            ("第十二回 山雨欲来", "第 十二 回 — 山雨欲来"),
            ("Chapter 12 Homecoming", "chapter 12: Homecoming"),
            ("第一章 风雪，夜归人", "第一章：风雪，夜归人")
        ]
        let comments = ChapterCommentsBundle(anchors: [
            CommentAnchor(id: "opening", paragraphIndex: 1, kind: .paragraph, count: 2, previewText: "首段"),
            CommentAnchor(id: "tail", paragraphIndex: 2, kind: .godComment, count: 1, previewText: "尾文"),
            CommentAnchor(id: "chapter", paragraphIndex: -1, kind: .chapter, count: 3, previewText: "")
        ])
        for (title, heading) in cases {
            let content = "\n  \(heading)  \n\n首段正文。\n完整尾文 TAIL。\n"
            let expected = "\n\n首段正文。\n完整尾文 TAIL。\n"
            XCTAssertEqual(TextPaginator.stripDuplicateLeadingTitle(chapterTitle: title, content: content), expected, heading)
            let result = TextPaginator.stripDuplicateLeadingTitle(chapterTitle: title, content: content, comments: comments)
            XCTAssertEqual(result.text, expected, heading)
            XCTAssertEqual(result.comments?.anchors.map(\.paragraphIndex), [0, 1, -1], heading)
            XCTAssertEqual(result.comments?.anchors.map(\.id), ["opening", "tail", "chapter"], heading)
        }
    }

    func testHTMLBodyKeepsItsOpeningSentenceParagraphsAndTail() {
        let html = "<div><p>风雪<span>夜归人。</span></p><p>第二段<em>正文</em>。</p><p>完整尾文 TAIL。</p></div>"
        let plain = LegadoProvider.sanitizeChapterProse(html)
        let expected = "风雪夜归人。\n第二段正文。\n完整尾文 TAIL。"
        XCTAssertEqual(plain, expected)
        XCTAssertEqual(TextPaginator.stripDuplicateLeadingTitle(chapterTitle: "第一章 风雪夜归人", content: plain), expected)
        let result = TextPaginator.stripDuplicateLeadingTitle(chapterTitle: "第一章 风雪夜归人", content: plain, comments: nil)
        XCTAssertEqual(result.text, expected)
        XCTAssertNil(result.comments)
    }

    func testPaginationCoversEntireTextAndPreservesAnchorAcrossFontResize() {
        let paragraphs = (1...35).map { "第\($0)段：夜色如水，灯火阑珊处传来一阵清脆的铃声，仿佛在诉说一段尘封已久的往事。" }
        let body = paragraphs.joined(separator: "\n")
        let viewport = CGSize(width: 390, height: 700)

        let smallConfig = ReaderTypographyConfig(
            fontFamily: .system,
            fontSize: 16,
            lineSpacing: 8,
            paragraphSpacing: 12,
            horizontalMargin: 20,
            verticalInsetTop: 50,
            verticalInsetBottom: 40,
            theme: .paper
        )
        let smallAttr = TextPaginator.buildAttributedChapter(title: "第一章 夜雨", content: body, config: smallConfig)
        let smallPages = TextPaginator.paginate(attributedText: smallAttr, pageSize: viewport, config: smallConfig)

        XCTAssertGreaterThan(smallPages.count, 1)
        var expectedStart = 0
        for page in smallPages {
            XCTAssertEqual(page.range.location, expectedStart)
            XCTAssertGreaterThan(page.range.length, 0)
            expectedStart = NSMaxRange(page.range)
        }
        XCTAssertEqual(expectedStart, smallAttr.length)

        let anchorOffset = smallPages[1].range.location
        let largeConfig = ReaderTypographyConfig(
            fontFamily: .system,
            fontSize: 24,
            lineSpacing: 12,
            paragraphSpacing: 16,
            horizontalMargin: 20,
            verticalInsetTop: 50,
            verticalInsetBottom: 40,
            theme: .dark
        )
        let largeAttr = TextPaginator.buildAttributedChapter(title: "第一章 夜雨", content: body, config: largeConfig)
        let largePages = TextPaginator.paginate(attributedText: largeAttr, pageSize: viewport, config: largeConfig)

        XCTAssertGreaterThan(largePages.count, smallPages.count)
        let mappedIndex = TextPaginator.pageIndex(forCharOffset: anchorOffset, in: largePages)
        XCTAssertTrue(largePages.indices.contains(mappedIndex))
        let mappedRange = largePages[mappedIndex].range
        XCTAssertTrue(anchorOffset >= mappedRange.location && anchorOffset < NSMaxRange(mappedRange))
    }

    func testPaginationIgnoresLegacyPageCapAndReachesTheActualTail() {
        UserDefaults.standard.set(3, forKey: TextPaginator.paginationTestCountKey)
        defer { UserDefaults.standard.removeObject(forKey: TextPaginator.paginationTestCountKey) }
        let config = ReaderTypographyConfig(
            fontFamily: .system, fontSize: 18, lineSpacing: 8, paragraphSpacing: 12,
            horizontalMargin: 20, verticalInsetTop: 40, verticalInsetBottom: 40, theme: .paper
        )
        let body = String(repeating: "灯火映着书页，窗外的风声渐渐远去。正文应当在正常几何下完整可读。\n", count: 35) + "尾文 SENTINEL"
        let attr = TextPaginator.buildAttributedChapter(title: "完整章节", content: body, config: config)
        let pages = TextPaginator.paginate(attributedText: attr, pageSize: CGSize(width: 320, height: 480), config: config)
        XCTAssertGreaterThan(pages.count, 3)
        var end = 0
        for (index, page) in pages.enumerated() {
            XCTAssertEqual(page.pageIndex, index)
            XCTAssertEqual(page.range.location, end)
            XCTAssertGreaterThan(page.range.length, 0)
            end = NSMaxRange(page.range)
            XCTAssertLessThanOrEqual(end, attr.length)
        }
        XCTAssertEqual(end, attr.length)
        let tail = (attr.string as NSString).range(of: "SENTINEL").location
        XCTAssertEqual(TextPaginator.pageIndex(forCharOffset: tail, in: pages), pages.count - 1)
        XCTAssertTrue(pages.last.map { attr.attributedSubstring(from: $0.range).string.contains("SENTINEL") } == true)
    }

    func testInvalidViewportCannotMasqueradeAsACompleteSinglePage() {
        let config = ReaderTypographyConfig(
            fontFamily: .system, fontSize: 18, lineSpacing: 8, paragraphSpacing: 12,
            horizontalMargin: 20, verticalInsetTop: 40, verticalInsetBottom: 40, theme: .paper
        )
        let attr = TextPaginator.buildAttributedChapter(title: "章节", content: "应当可读的正文", config: config)
        for viewport in [CGSize.zero, CGSize(width: CGFloat.nan, height: 700), CGSize(width: 390, height: CGFloat.nan)] {
            XCTAssertTrue(TextPaginator.paginate(attributedText: attr, pageSize: viewport, config: config).isEmpty)
        }
    }

    func testInvalidTypographyFailsBeforeNativeFontAndParagraphConstruction() {
        for size in [CGFloat.nan, .infinity, -.infinity, 0, -1, .greatestFiniteMagnitude] {
            let config = ReaderTypographyConfig(
                fontFamily: .system, fontSize: size, lineSpacing: 8, paragraphSpacing: 12,
                horizontalMargin: 20, verticalInsetTop: 40, verticalInsetBottom: 40, theme: .paper
            )
            let attr = TextPaginator.buildAttributedChapter(title: "章节", content: "正文", config: config)
            XCTAssertEqual(attr.length, 0)
            XCTAssertTrue(TextPaginator.paginate(attributedText: NSAttributedString(string: "正文"), pageSize: CGSize(width: 320, height: 480), config: config).isEmpty)
        }
        for spacing in [CGFloat.nan, .infinity, -1] {
            let config = ReaderTypographyConfig(
                fontFamily: .system, fontSize: 18, lineSpacing: spacing, paragraphSpacing: 12,
                horizontalMargin: 20, verticalInsetTop: 40, verticalInsetBottom: 40, theme: .paper
            )
            XCTAssertEqual(TextPaginator.buildAttributedChapter(title: "章节", content: "正文", config: config).length, 0)
        }
    }

    func testCoreTextNoProgressFailsInsteadOfReturningAnUnreadableTail() {
        let config = ReaderTypographyConfig(
            fontFamily: .system, fontSize: 18, lineSpacing: 8, paragraphSpacing: 12,
            horizontalMargin: 20, verticalInsetTop: 40, verticalInsetBottom: 40, theme: .paper
        )
        let oversized = NSAttributedString(string: "大字无法落在本页", attributes: [.font: UIFont.systemFont(ofSize: 800)])
        XCTAssertTrue(TextPaginator.paginate(attributedText: oversized, pageSize: CGSize(width: 320, height: 480), config: config).isEmpty)
    }

    func testDuplicateTitleStripRemapsParagraphCommentAnchors() {
        let content = "第一章 夜雨\n第一段正文。\n第二段正文。\n第三段正文。\n"
        let comments = ChapterCommentsBundle(anchors: [
            CommentAnchor(id: "dup", paragraphIndex: 0, kind: .paragraph, count: 1, previewText: "第一章 夜雨"),
            CommentAnchor(id: "first", paragraphIndex: 1, kind: .paragraph, count: 2, previewText: "第一段正文"),
            CommentAnchor(id: "second", paragraphIndex: 2, kind: .godComment, count: 3, previewText: "第二段正文"),
            CommentAnchor(id: "chapter", paragraphIndex: -1, kind: .chapter, count: 4, previewText: "")
        ])
        let result = TextPaginator.stripDuplicateLeadingTitle(chapterTitle: "第一章 夜雨", content: content, comments: comments)
        XCTAssertFalse(result.text.contains("第一章 夜雨"))
        let anchors = result.comments?.anchors ?? []
        XCTAssertTrue(anchors.contains { $0.id == "dup" && $0.paragraphIndex == 0 })
        XCTAssertTrue(anchors.contains { $0.id == "first" && $0.paragraphIndex == 0 })
        XCTAssertTrue(anchors.contains { $0.id == "second" && $0.paragraphIndex == 1 })
        XCTAssertTrue(anchors.contains { $0.id == "chapter" && $0.paragraphIndex == -1 })
    }

    func testCustomThemeColorsIndentAndAlignment() throws {
        let darkHex = UIColor(hexString: "#121316")
        let lightHex = UIColor(hexString: "#F5ECD7")
        XCTAssertNotNil(darkHex)
        XCTAssertNotNil(lightHex)
        XCTAssertEqual(darkHex?.hexString, "#121316")
        XCTAssertTrue(darkHex?.isPerceivedDark == true)
        XCTAssertTrue(lightHex?.isPerceivedDark == false)

        let customConfig = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 20,
            lineSpacing: 10,
            paragraphSpacing: 18,
            horizontalMargin: 24,
            verticalInsetTop: 50,
            verticalInsetBottom: 40,
            firstLineIndentEnabled: false,
            textAlignment: .left,
            theme: .custom,
            customBackgroundHex: "#121316",
            customTextHex: "#E8E2D6"
        )
        XCTAssertTrue(customConfig.resolvedIsDark)
        XCTAssertEqual(customConfig.resolvedBackgroundUIColor.hexString, "#121316")
        XCTAssertEqual(customConfig.resolvedTextUIColor.hexString, "#E8E2D6")

        let attr = TextPaginator.buildAttributedChapter(title: "序", content: "正文测试段落", config: customConfig)
        let bodyLoc = (attr.string as NSString).range(of: "正文测试段落").location
        let style = attr.attribute(.paragraphStyle, at: bodyLoc, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(style?.firstLineHeadIndent, 0)
        XCTAssertEqual(style?.alignment, .left)
        XCTAssertEqual(style?.paragraphSpacing, 18)

        // Verify unsupported extension is rejected cleanly by CustomFontManager
        let fakeURL = FileManager.default.temporaryDirectory.appendingPathComponent("not_a_font.txt")
        try "hello".write(to: fakeURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: fakeURL) }
        XCTAssertThrowsError(try CustomFontManager.importFont(from: fakeURL))
    }

    func testChineseScriptConversion() {
        let traditional = "繁體中文小說閱讀器"
        let simplified = ChineseScriptMode.simplified.convert(traditional)
        XCTAssertEqual(simplified, "繁体中文小说阅读器")

        let backToTrad = ChineseScriptMode.traditional.convert("简体中文小说")
        XCTAssertEqual(backToTrad, "簡體中文小說")
        XCTAssertEqual(ChineseScriptMode.original.convert(traditional), traditional)
    }

    func testEveryPageSliceFitsCompletelyInsideCoreTextDrawRectWithoutSwallowingTrailingCharacters() {
        let longParagraph = String(repeating: "长安秋夜微凉，朱雀街上的灯笼一盏接一盏亮起，行人脚步渐稀，唯有书肆檐角风铃轻响。", count: 6)
        let body = (1...18).map { "第\($0)段：" + longParagraph }.joined(separator: "\n")
        let comments = ChapterCommentsBundle(anchors: [
            CommentAnchor(id: "p2", paragraphIndex: 2, kind: .paragraph, count: 14, previewText: "热评"),
            CommentAnchor(id: "g4", paragraphIndex: 4, kind: .godComment, count: 1, previewText: "这一段描写氛围绝佳，伏笔藏得很深。"),
            CommentAnchor(id: "ch", paragraphIndex: -1, kind: .chapter, count: 8, previewText: "")
        ])

        for fontSize in [CGFloat(16), CGFloat(19), CGFloat(22)] {
            let config = ReaderTypographyConfig(
                fontFamily: .songti,
                fontSize: fontSize,
                lineSpacing: 10,
                paragraphSpacing: 14,
                horizontalMargin: 22,
                verticalInsetTop: 58,
                verticalInsetBottom: 46,
                firstLineIndentEnabled: true,
                textAlignment: .justified,
                theme: .paper
            )
            let viewport = CGSize(width: 390, height: 750)
            let fullAttr = TextPaginator.buildAttributedChapter(
                title: "第十二章 朱雀街的灯笼",
                content: body,
                config: config,
                comments: comments,
                showComments: true
            )
            let slices = TextPaginator.paginate(attributedText: fullAttr, pageSize: viewport, config: config)
            XCTAssertGreaterThan(slices.count, 3)

            let drawRect = TextPaginator.textRenderRect(in: viewport, config: config)
            let path = CGPath(rect: CGRect(origin: .zero, size: drawRect.size), transform: nil)
            let fullNS = fullAttr.string as NSString
            var sawContinuationPage = false

            for slice in slices {
                let pageAttr = TextPaginator.pageAttributedSubstring(from: fullAttr, range: slice.range)
                if slice.range.location > 0 {
                    let prev = fullNS.character(at: slice.range.location - 1)
                    if prev != 0x0A && prev != 0x0D {
                        sawContinuationPage = true
                        let style = pageAttr.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
                        XCTAssertEqual(style?.firstLineHeadIndent ?? 0, 0, "Mid-paragraph continuation page must not add a spurious first-line indent")
                    }
                }
                let framesetter = CTFramesetterCreateWithAttributedString(pageAttr)
                let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: pageAttr.length), path, nil)
                let visible = CTFrameGetVisibleStringRange(frame)
                XCTAssertEqual(
                    visible.length,
                    slice.range.length,
                    "Page \(slice.pageIndex) (fontSize=\(fontSize)) swallowed \(slice.range.length - visible.length) trailing UTF-16 code units"
                )
            }
            XCTAssertTrue(sawContinuationPage, "Fixture should exercise mid-paragraph page breaks at fontSize=\(fontSize)")
        }
    }

    @MainActor
    func testHostedPageControllerWithSafeAreaInsetsReportsExactAvailableSizeAndDrawsZeroClippedChars() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds

        let longParagraph = String(repeating: "细雨打湿了青石板，书斋里的油灯摇曳不定，纸页翻动时发出沙沙轻响。", count: 5)
        let body = (1...14).map { "第\($0)段：" + longParagraph }.joined(separator: "\n")
        let config = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 19,
            lineSpacing: 10,
            paragraphSpacing: 14,
            horizontalMargin: 22,
            verticalInsetTop: 58,
            verticalInsetBottom: 46,
            firstLineIndentEnabled: true,
            textAlignment: .justified,
            theme: .paper
        )
        let fullAttr = TextPaginator.buildAttributedChapter(title: "第一章 雨夜书斋", content: body, config: config)

        var reportedSize: CGSize?
        let initialSlices = TextPaginator.paginate(attributedText: fullAttr, pageSize: CGSize(width: 390, height: 700), config: config)
        let representable = ReaderPageViewControllerRepresentable(
            transitionStyle: .scroll,
            bookTitle: "测试书",
            chapterTitle: "第一章 雨夜书斋",
            chapterProgressText: "10%",
            fullAttributedText: fullAttr,
            slices: initialSlices,
            currentPageIndex: 0,
            config: config,
            renderToken: UUID(),
            onPageChanged: { _ in },
            onRequestNextChapter: {},
            onRequestPreviousChapter: {},
            onToggleHUD: {},
            onAvailableViewportSizeChanged: { size in
                reportedSize = size
            }
        )
        let host = UIHostingController(rootView: representable.ignoresSafeArea())
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        for _ in 0..<40 {
            if reportedSize != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let availableSize = try XCTUnwrap(reportedSize, "ReaderHostPageViewController must report real UIKit safe-area-adjusted viewport size")
        let expectedSafeHeight = window.bounds.height - window.safeAreaInsets.top - window.safeAreaInsets.bottom
        XCTAssertEqual(availableSize.height, expectedSafeHeight, accuracy: 1.0)

        let slices = TextPaginator.paginate(attributedText: fullAttr, pageSize: availableSize, config: config)
        XCTAssertGreaterThan(slices.count, 1)

        // Render page 0 and page 1 (a continuation page) inside the real window with live safeAreaInsets.
        for pageIdx in [0, 1] {
            let slice = slices[pageIdx]
            let pageAttr = TextPaginator.pageAttributedSubstring(from: fullAttr, range: slice.range)
            let pageVC = ReaderPageContentViewController(
                pageIndex: pageIdx,
                pageCount: slices.count,
                bookTitle: "测试书",
                chapterTitle: "第一章 雨夜书斋",
                chapterProgressText: "10%",
                pageAttributedText: pageAttr,
                config: config
            )
            window.rootViewController = pageVC
            pageVC.view.frame = window.bounds
            pageVC.view.setNeedsLayout()
            pageVC.view.layoutIfNeeded()
            _ = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            XCTAssertEqual(
                pageVC.renderedVisibleStringLength,
                slice.range.length,
                "Rendered page \(pageIdx) inside live UIWindow must draw 100% of slice.range without clipping the last paragraph"
            )
        }
    }

    func testChapterTitleTopOffsetAppliesOnlyOnChapterOpeningPageAndHonorsCSSMarginTop() {
        let longBody = (1...20).map { "第\($0)段：秋末初冬，一则秋后马肥粮足，二则凛冬未至，所以素来是用兵之时。" }.joined(separator: "\n")
        let viewport = CGSize(width: 390, height: 750)

        let defaultConfig = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 19,
            lineSpacing: 10,
            paragraphSpacing: 14,
            horizontalMargin: 22,
            verticalInsetTop: 50,
            verticalInsetBottom: 44,
            theme: .paper,
            chapterTitleStyle: ChapterTitleThemeConfig(topSpacing: 8, bottomSpacing: 20)
        )
        let customCSSConfig = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 19,
            lineSpacing: 10,
            paragraphSpacing: 14,
            horizontalMargin: 22,
            verticalInsetTop: 50,
            verticalInsetBottom: 44,
            theme: .paper,
            chapterTitleStyle: ChapterTitleThemeConfig(topSpacing: 8, bottomSpacing: 20),
            chapterTitleCSS: ".chapter-title { margin-top: 48px; padding-top: 10px; }"
        )

        let baseRect = TextPaginator.textRenderRect(in: viewport, config: defaultConfig)
        let defaultAttr = TextPaginator.buildAttributedChapter(title: "第五十八章 表决（2合1）", content: longBody, config: defaultConfig)
        let defaultSlices = TextPaginator.paginate(attributedText: defaultAttr, pageSize: viewport, config: defaultConfig)
        XCTAssertGreaterThan(defaultSlices.count, 1)

        let page0Rect = TextPaginator.adjustedColumnRect(baseRect, for: defaultAttr, at: 0, config: defaultConfig)
        let page1Attr = TextPaginator.pageAttributedSubstring(from: defaultAttr, range: defaultSlices[1].range)
        let page1Rect = TextPaginator.adjustedColumnRect(baseRect, for: page1Attr, at: 0, config: defaultConfig)

        XCTAssertEqual(page0Rect.minY - baseRect.minY, 36, accuracy: 0.5, "Default chapter title should shift down by 28pt lead-in + 8pt topSpacing")
        XCTAssertEqual(page1Rect.minY, baseRect.minY, accuracy: 0.01, "Body continuation page must keep normal top inset")

        let cssAttr = TextPaginator.buildAttributedChapter(title: "第五十八章 表决（2合1）", content: longBody, config: customCSSConfig)
        let cssPage0Rect = TextPaginator.adjustedColumnRect(baseRect, for: cssAttr, at: 0, config: customCSSConfig)
        XCTAssertEqual(cssPage0Rect.minY - baseRect.minY, 86, accuracy: 0.5, "CSS margin-top + padding-top must shift chapter title down in CoreText")

        let cssSlices = TextPaginator.paginate(attributedText: cssAttr, pageSize: viewport, config: customCSSConfig)
        let cssPage0Attr = TextPaginator.pageAttributedSubstring(from: cssAttr, range: cssSlices[0].range)
        let backdrop = UIGraphicsImageRenderer(size: viewport).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: viewport))
        }
        let rendered = ReaderPageRenderCache.renderOpaquePage(
            backdropImage: backdrop,
            attributedText: cssPage0Attr,
            config: customCSSConfig,
            size: viewport,
            scale: 2,
            safeTop: 0,
            safeBottom: 0,
            highlightedParagraphIndex: nil,
            paragraphHighlights: [:],
            ttsSpokenParagraphIndex: nil
        )
        XCTAssertEqual(rendered.visibleLength, cssSlices[0].range.length)
        XCTAssertEqual(rendered.columns.first?.drawRect.minY ?? 0, cssPage0Rect.minY, accuracy: 0.5)
    }

    @MainActor
    func testEveryPageOpeningAndTrailingGlyphsSurviveWithLiveSafeAreaAndComments() async throws {
        let firstPara = "开头第一段正文：秋末初冬，一则秋后马肥粮足，二则凛冬未至，所以素来是用兵之时。"
        let middleParas = (2...18).map { idx in
            "第\(idx)段：窗外风雨急骤，灯芯轻轻一跳，书页上墨痕分明，绝不可在翻页边界丢失任何一个字。"
        }
        let lastPara = "正文最后一段收尾句：大雪落满青石阶，故事在此暂歇，最后一个尾字必须完整显示！"
        let body = ([firstPara] + middleParas + [lastPara]).joined(separator: "\n")

        let config = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 19,
            lineSpacing: 10,
            paragraphSpacing: 14,
            horizontalMargin: 22,
            verticalInsetTop: 50,
            verticalInsetBottom: 44,
            theme: .paper,
            chapterTitleStyle: ChapterTitleThemeConfig(topSpacing: 8, bottomSpacing: 20)
        )
        let comments = ChapterCommentsBundle(anchors: [
            CommentAnchor(id: "para-0", paragraphIndex: 0, kind: .paragraph, count: 5, previewText: firstPara, remoteURL: nil, title: "段评"),
            CommentAnchor(id: "para-last", paragraphIndex: middleParas.count + 1, kind: .paragraph, count: 9, previewText: lastPara, remoteURL: nil, title: "段评"),
            CommentAnchor(id: "chapter-main", paragraphIndex: -1, kind: .chapter, count: 12, previewText: "本章说", remoteURL: nil, title: "本章说")
        ])

        let fullAttr = TextPaginator.buildAttributedChapter(
            title: "第五十八章 表决（2合1）",
            content: body,
            config: config,
            comments: comments,
            showComments: true
        )
        XCTAssertTrue(fullAttr.string.contains(firstPara))
        XCTAssertTrue(fullAttr.string.contains(lastPara))

        // Verify live InteractiveReaderPageRepresentable reports real safe-area-adjusted height (never full screen height).
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds

        var reportedSize: CGSize?
        let probe = InteractiveReaderPageRepresentable(
            pageTurnMode: .slide,
            bookTitle: "测试书",
            chapterTitle: "第五十八章 表决（2合1）",
            chapterProgressText: "10%",
            fullAttributedText: fullAttr,
            slices: [],
            currentPageIndex: 0,
            config: config,
            renderToken: UUID(),
            onPageChanged: { _ in },
            onRequestNextChapter: {},
            onRequestPreviousChapter: {},
            onToggleHUD: {},
            onAvailableViewportSizeChanged: { reportedSize = $0 }
        )
        let host = UIHostingController(rootView: probe.ignoresSafeArea())
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        for _ in 0..<40 {
            if reportedSize != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let availableSize = try XCTUnwrap(reportedSize)
        let expectedHeight = window.bounds.height - window.safeAreaInsets.top - window.safeAreaInsets.bottom
        XCTAssertEqual(availableSize.height, expectedHeight, accuracy: 1.0)

        let slices = TextPaginator.paginate(attributedText: fullAttr, pageSize: availableSize, config: config)
        XCTAssertGreaterThan(slices.count, 1)
        XCTAssertEqual(slices.first?.range.location, 0)
        XCTAssertEqual(NSMaxRange(slices.last!.range), fullAttr.length)

        let backdrop = UIGraphicsImageRenderer(size: window.bounds.size).image { ctx in
            UIColor.white.setFill()
            ctx.fill(window.bounds)
        }
        var renderedCombined = ""
        for slice in slices {
            let pageAttr = TextPaginator.pageAttributedSubstring(from: fullAttr, range: slice.range)
            let entry = ReaderPageRenderCache.renderOpaquePage(
                backdropImage: backdrop,
                attributedText: pageAttr,
                config: config,
                size: window.bounds.size,
                scale: 2,
                safeTop: window.safeAreaInsets.top,
                safeBottom: window.safeAreaInsets.bottom,
                safeLeft: window.safeAreaInsets.left,
                safeRight: window.safeAreaInsets.right,
                highlightedParagraphIndex: nil,
                paragraphHighlights: [:],
                ttsSpokenParagraphIndex: nil
            )
            XCTAssertEqual(
                entry.visibleLength,
                pageAttr.length,
                "Page \(slice.pageIndex) must render 100% of its slice without clipping opening or trailing characters"
            )
            renderedCombined.append(pageAttr.string)
        }
        XCTAssertTrue(renderedCombined.contains(firstPara), "Opening paragraph must never be swallowed")
        XCTAssertTrue(renderedCombined.contains(lastPara), "Last paragraph and trailing character must never be swallowed")
    }
}
