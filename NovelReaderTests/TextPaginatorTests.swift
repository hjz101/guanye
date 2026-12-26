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
        window.frame = scene.effectiveGeometry.coordinateSpace.bounds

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
        window.frame = scene.effectiveGeometry.coordinateSpace.bounds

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

    func testDialogueBubblesGodCommentsAndInlineBadgesNeverSwallowTextAcrossPages() {
        let paragraphs: [String] = [
            "“臣本高丽儒生，今日终于得见官家天颜，得见，不胜荣幸……且共败女真人之后，再与大石林牙焚香祭祀天地，重立两国盟约！”",
            "耶律大石抬起头来，欣然颔首。",
            "而另一边，赵玖握住身前之人双手不放的同时，复又扭头去看一名衣着锦缎的官员：",
            "“郑卿，正要借你名重诸国之势，压一压女真威风……你且去见女真人，告诉兀术，承蒙他配合，朕已经殄灭西夏，并携御营前军、中军、左军、后军、骑军各部六万众与六万党项降兵至此。而于此处得见大石林牙后，朕是更已经联军近二十万众，又有西夏储备可供给至秋收……正所谓未尝闻有二十万众而惧人者，又所谓利刃在手，杀心自起……朕既自谓兵精粮足，不逊当年汉唐雄主，倒要看看他完颜兀术敢不敢来与朕一战！”",
            "高丽名士、国际友人郑知常闻言原本心下一紧，但想了一想，却又觉得豁然开朗，便当即重重颔首，继而昂首挺胸：",
            "“臣愿为官家效犬马之劳……只是可要与女真人定个会猎日期？”",
            "“不必约期。”",
            "赵玖依然抓着大石双手不放，然后坦然下令。",
            "“因为从明日起，宋、辽、蒙兀二十万联军便将一起动身，自南向北联兵成势，然后自西向东平推过去……他完颜兀术若是想战，直接迎上也好，站着不动也行，朕自然能与他见面……届时且让大石林牙作陪。”",
            "说到最后，赵玖却是理所当然看向了身旁的西辽皇帝，引得众人哄堂大笑。",
            "“官家所言极是！”大石林牙抚掌大笑，“我大辽铁骑与大宋禁军并肩作战，何愁金虏不灭？”"
        ]
        let repeatedParagraphs = paragraphs + paragraphs + paragraphs
        let body = repeatedParagraphs.joined(separator: "\n")

        var anchors: [CommentAnchor] = []
        for idx in repeatedParagraphs.indices {
            if idx % 2 == 0 {
                anchors.append(CommentAnchor(
                    id: "p-\(idx)",
                    paragraphIndex: idx,
                    kind: .paragraph,
                    count: 15 + idx,
                    previewText: ""
                ))
            }
            if idx % 3 == 0 {
                anchors.append(CommentAnchor(
                    id: "g-\(idx)",
                    paragraphIndex: idx,
                    kind: .godComment,
                    count: 1,
                    previewText: "来了来了，祖传握手，这是一条比较长的神评用来测试折行与上下间距边界条件是否会吞字。"
                ))
            }
        }
        anchors.append(CommentAnchor(
            id: "ch-end",
            paragraphIndex: repeatedParagraphs.count,
            kind: .chapter,
            count: 99,
            previewText: "本章热评测试"
        ))
        let comments = ChapterCommentsBundle(anchors: anchors)

        let godCSS = """
        .god-comment {
            background-color: rgba(255,255,255,0.08);
            border: 1px solid rgba(255,255,255,0.2);
            border-radius: 12px;
            padding: 10px 14px;
            margin: 8px 0 12px 0;
        }
        .god-comment-tag {
            background-color: #d64545;
            color: #ffffff;
            border-radius: 8px;
            padding: 2px 8px;
        }
        """

        let styles: [DialogueHighlightStyle] = [
            .liquidGlassBubbles, .bookQuoteBar, .lightNovelBox, .stageScript,
            .magazineInterview, .cinemaSubtitle, .xuanPaperSeal, .mangaWireframe,
            .speakerColorRail, .textColor
        ]
        let fonts: [ReaderFontFamily] = [.kaiti, .songti]
        let sizes: [CGSize] = [
            CGSize(width: 393, height: 759),
            CGSize(width: 440, height: 860)
        ]

        let backdrop = UIGraphicsImageRenderer(size: CGSize(width: 440, height: 956)).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(origin: .zero, size: CGSize(width: 440, height: 956)))
        }

        var failures: [String] = []
        for (idx, style) in styles.enumerated() {
            let font = fonts[idx % fonts.count]
            let viewport = sizes[idx % sizes.count]
            let fontSize: CGFloat = idx.isMultiple(of: 2) ? 19 : 21
            let config = ReaderTypographyConfig(
                fontFamily: font,
                fontSize: fontSize,
                lineSpacing: 12,
                paragraphSpacing: 16,
                horizontalMargin: 20,
                verticalInsetTop: 42,
                verticalInsetBottom: 34,
                firstLineIndentEnabled: true,
                textAlignment: .justified,
                theme: .dark,
                godCommentCSS: godCSS,
                dialogueHighlightStyle: style,
                dialogueBubbleStripQuotes: true
            )
            let fullAttr = TextPaginator.buildAttributedChapter(
                title: "第七十九章 喧嚣",
                content: body,
                config: config,
                comments: comments,
                showComments: true
            )
            let slices = TextPaginator.paginate(attributedText: fullAttr, pageSize: viewport, config: config)
            XCTAssertGreaterThan(slices.count, 1)
            let safeTop: CGFloat = 59
            let safeBottom: CGFloat = 34
            let boundsSize = CGSize(width: viewport.width, height: viewport.height + safeTop + safeBottom)
            for slice in slices {
                let pageAttr = TextPaginator.pageAttributedSubstring(from: fullAttr, range: slice.range)
                let entry = ReaderPageRenderCache.renderOpaquePage(
                    backdropImage: backdrop,
                    attributedText: pageAttr,
                    config: config,
                    size: boundsSize,
                    scale: 1,
                    safeTop: safeTop,
                    safeBottom: safeBottom,
                    safeLeft: 0,
                    safeRight: 0,
                    highlightedParagraphIndex: nil,
                    paragraphHighlights: [:],
                    ttsSpokenParagraphIndex: nil
                )
                if entry.visibleLength != pageAttr.length {
                    let droppedRange = NSRange(location: entry.visibleLength, length: pageAttr.length - entry.visibleLength)
                    let droppedText = (pageAttr.string as NSString).substring(with: droppedRange)
                    failures.append(
                        "style=\(style.rawValue) font=\(font.rawValue) fs=\(Int(fontSize)) vp=\(Int(viewport.width))x\(Int(viewport.height)) page=\(slice.pageIndex)/\(slices.count): visible=\(entry.visibleLength) != sliceLen=\(pageAttr.length) dropped='\(droppedText.prefix(40))'"
                    )
                    if failures.count >= 10 { break }
                }
            }
            if failures.count >= 10 { break }
        }
        XCTAssertTrue(failures.isEmpty, "Swallowed text detected:\n" + failures.joined(separator: "\n"))
    }

    @MainActor
    func testReaderViewExactHierarchyWithStatusBarHiddenAndHanmeiTheme() async throws {
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = scene.effectiveGeometry.coordinateSpace.bounds

        let godCSS = """
        .god-comment { background: linear-gradient(135deg, rgba(247, 241, 229, 0.95), rgba(244, 237, 224, 0.92)); border: 0.8px solid rgba(201, 169, 110, 0.78); border-radius: 16px; padding: 12px 52px 12px 14px; }
        .god-comment-tag { color: #FFFFFF; background-color: var(--accent); border-radius: 6px; padding: 1px 6px; font-size: 11px; font-weight: 700; }
        .god-comment-text { color: var(--ink); font-size: 13.5px; line-height: 1.55; }
        .dark .god-comment { background: linear-gradient(135deg, rgba(51, 43, 34, 0.95), rgba(43, 37, 32, 0.92)); border: 0.8px solid rgba(138, 111, 85, 0.82); }
        """
        let bubbleCSS = """
        .comment-bubble { color: #3A332B; font-size: 9.5px; font-weight: 700; }
        .dark .comment-bubble { color: #D9CFC0; }
        """
        let titleCSS = """
        .chapter-kicker { font-size: 12px; font-weight: 600; letter-spacing: 2.2px; color: var(--accent); text-align: center; margin-bottom: 6px; }
        .chapter-title { font-family: kaiti; font-size: 22px; font-weight: 700; text-align: center; color: var(--ink); padding: 6px 14px 92px 14px; }
        """
        let commentStyle = CommentStyleThemeConfig(
            minHotCommentCount: 1,
            godCommentStyle: .tintedCard,
            bubbleWidth: 32,
            bubbleHeight: 24,
            bubbleTextSize: 9.5,
            bubbleTextOffsetX: 0,
            bubbleTextOffsetY: 1,
            bubbleBaselineOffset: 0
        )
        let config = ReaderTypographyConfig(
            fontFamily: .kaiti,
            customFontPostScriptName: "STKaiti",
            fontSize: 19,
            lineSpacing: 11,
            paragraphSpacing: 14,
            horizontalMargin: 22,
            verticalInsetTop: 52,
            verticalInsetBottom: 42,
            letterSpacing: 0.4,
            firstLineIndentEnabled: true,
            textAlignment: .justified,
            theme: .dark,
            commentStyle: commentStyle,
            chapterTitleCSS: titleCSS,
            commentBubbleCSS: bubbleCSS,
            godCommentCSS: godCSS,
            dialogueHighlightStyle: .liquidGlassBubbles,
            dialogueBubbleStripQuotes: true
        )

        let paragraphs: [String] = [
            "“臣本高丽儒生，今日终于得见官家天颜，得见，不胜荣幸……且共败女真人之后，再与大石林牙焚香祭祀天地，重立两国盟约！”",
            "耶律大石抬起头来，欣然颔首。",
            "而另一边，赵玖握住身前之人双手不放的同时，复又扭头去看一名衣着锦缎的官员：",
            "“郑卿，正要借你名重诸国之势，压一压女真威风……你且去见女真人，告诉兀术，承蒙他配合，朕已经殄灭西夏，并携御营前军、中军、左军、后军、骑军各部六万众与六万党项降兵至此。而于此处得见大石林牙后，朕是更已经联军近二十万众，又有西夏储备可供给至秋收……正所谓未尝闻有二十万众而惧人者，又所谓利刃在手，杀心自起……朕既自谓兵精粮足，不逊当年汉唐雄主，倒要看看他完颜兀术敢不敢来与朕一战！”",
            "高丽名士、国际友人郑知常闻言原本心下一紧，但想了一想，却又觉得豁然开朗，便当即重重颔首，继而昂首挺胸：",
            "“臣愿为官家效犬马之劳……只是可要与女真人定个会猎日期？”",
            "“不必约期。”",
            "赵玖依然抓着大石双手不放，然后坦然下令。",
            "“因为从明日起，宋、辽、蒙兀二十万联军便将一起动身，自南向北联兵成势，然后自西向东平推过去……他完颜兀术若是想战，直接迎上也好，站着不动也行，朕自然能与他见面……届时且让大石林牙作陪。”",
            "说到最后，赵玖却是理所当然看向了身旁的西辽皇帝，引得众人哄堂大笑。"
        ]
        let repeated = paragraphs + paragraphs + paragraphs
        let body = repeated.joined(separator: "\n")
        var anchors: [CommentAnchor] = []
        for idx in repeated.indices {
            anchors.append(CommentAnchor(id: "p-\(idx)", paragraphIndex: idx, kind: .paragraph, count: 3 + idx, previewText: ""))
            if idx % 3 == 0 {
                anchors.append(CommentAnchor(id: "g-\(idx)", paragraphIndex: idx, kind: .godComment, count: 1, previewText: "来了来了，祖传握手"))
            }
        }
        let comments = ChapterCommentsBundle(anchors: anchors)
        let fullAttr = TextPaginator.buildAttributedChapter(
            title: "第七十九章 喧嚣",
            content: body,
            config: config,
            comments: comments,
            showComments: true
        )

        var safeGeoSizes: [CGSize] = []
        var geoSizes: [CGSize] = []
        var reportedInteractiveSizes: [CGSize] = []
        var reportedPVCSSizes: [CGSize] = []

        let rootView = ZStack {
            GeometryReader { safeGeo in
                Color.clear.onAppear {
                    safeGeoSizes.append(safeGeo.size)
                }
            }
            GeometryReader { geo in
                InteractiveReaderPageRepresentable(
                    pageTurnMode: .cover,
                    bookTitle: "绍宋",
                    chapterTitle: "第七十九章 喧嚣",
                    chapterProgressText: "66.7%",
                    fullAttributedText: fullAttr,
                    slices: [],
                    currentPageIndex: 0,
                    config: config,
                    renderToken: UUID(),
                    onPageChanged: { _ in },
                    onRequestNextChapter: {},
                    onRequestPreviousChapter: {},
                    onToggleHUD: {},
                    onAvailableViewportSizeChanged: { size in
                        reportedInteractiveSizes.append(size)
                    }
                )
                .frame(width: ceil(geo.size.width), height: ceil(geo.size.height))
                .onAppear { geoSizes.append(geo.size) }
            }
            .ignoresSafeArea()
        }
        .statusBarHidden(true)

        let host = UIHostingController(rootView: rootView)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        for _ in 0..<25 {
            try await Task.sleep(for: .milliseconds(40))
        }

        let pvcView = ZStack {
            GeometryReader { geo in
                ReaderPageViewControllerRepresentable(
                    transitionStyle: .pageCurl,
                    bookTitle: "绍宋",
                    chapterTitle: "第七十九章 喧嚣",
                    chapterProgressText: "66.7%",
                    fullAttributedText: fullAttr,
                    slices: [],
                    currentPageIndex: 0,
                    config: config,
                    renderToken: UUID(),
                    onPageChanged: { _ in },
                    onRequestNextChapter: {},
                    onRequestPreviousChapter: {},
                    onToggleHUD: {},
                    onAvailableViewportSizeChanged: { size in
                        reportedPVCSSizes.append(size)
                    }
                )
                .frame(width: ceil(geo.size.width), height: ceil(geo.size.height))
            }
            .ignoresSafeArea()
        }
        .statusBarHidden(true)

        let host2 = UIHostingController(rootView: pvcView)
        window.rootViewController = host2
        for _ in 0..<25 {
            try await Task.sleep(for: .milliseconds(40))
        }

        let expectedSafe = CGSize(
            width: window.bounds.width,
            height: window.bounds.height - window.safeAreaInsets.top - window.safeAreaInsets.bottom
        )
        let lastInteractive = try XCTUnwrap(reportedInteractiveSizes.last)
        let lastPVC = try XCTUnwrap(reportedPVCSSizes.last)
        XCTAssertEqual(lastInteractive.height, expectedSafe.height, accuracy: 1.0, "Interactive reported \(lastInteractive) vs expected \(expectedSafe) (safeGeo=\(safeGeoSizes), geo=\(geoSizes))")
        XCTAssertEqual(lastPVC.height, expectedSafe.height, accuracy: 1.0, "PVC reported \(lastPVC) vs expected \(expectedSafe)")

        // Also check HanmeiPlum exact config pagination vs render
        let slices = TextPaginator.paginate(attributedText: fullAttr, pageSize: expectedSafe, config: config)
        XCTAssertGreaterThan(slices.count, 2)
        let backdrop = UIGraphicsImageRenderer(size: window.bounds.size).image { ctx in
            UIColor.black.setFill()
            ctx.fill(window.bounds)
        }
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
            XCTAssertEqual(entry.visibleLength, pageAttr.length, "HanmeiPlum page \(slice.pageIndex) swallowed \(pageAttr.length - entry.visibleLength) chars")
        }
    }

    @MainActor
    func testPageContentControllerDetectsOverflowFromStaleFullScreenSlicesAndRecoversExactAvailableSize() async throws {
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = scene.effectiveGeometry.coordinateSpace.bounds
        guard window.safeAreaInsets.top + window.safeAreaInsets.bottom > 10 else { return }

        let longPara = "“郑卿，正要借你名重诸国之势，压一压女真威风……你且去见女真人，告诉兀术，承蒙他配合，朕已经殄灭西夏，并携御营各部至此。”"
        let body = Array(repeating: longPara, count: 16).joined(separator: "\n")
        let config = ReaderTypographyConfig(
            fontFamily: .kaiti,
            fontSize: 19,
            lineSpacing: 11,
            paragraphSpacing: 14,
            horizontalMargin: 22,
            verticalInsetTop: 50,
            verticalInsetBottom: 42,
            firstLineIndentEnabled: true,
            textAlignment: .justified,
            theme: .dark,
            dialogueHighlightStyle: .liquidGlassBubbles,
            dialogueBubbleStripQuotes: true
        )
        let fullAttr = TextPaginator.buildAttributedChapter(title: "第七十九章 喧嚣", content: body, config: config)

        // Intentionally paginate with unadjusted full-screen height (reproducing stale safeAreaInsets == .zero).
        let staleSlices = TextPaginator.paginate(attributedText: fullAttr, pageSize: window.bounds.size, config: config)
        XCTAssertGreaterThan(staleSlices.count, 1)
        let page1Slice = staleSlices[1]
        let stalePageAttr = TextPaginator.pageAttributedSubstring(from: fullAttr, range: page1Slice.range)

        var overflowRecoveredSize: CGSize?
        let pageVC = ReaderPageContentViewController(
            pageIndex: 1,
            pageCount: staleSlices.count,
            bookTitle: "绍宋",
            chapterTitle: "第七十九章 喧嚣",
            chapterProgressText: "66.7%",
            pageAttributedText: stalePageAttr,
            config: config,
            boundaryRole: .current
        )
        pageVC.onRenderedPageOverflow = { availableSize in
            overflowRecoveredSize = availableSize
        }

        window.rootViewController = pageVC
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        pageVC.view.frame = window.bounds
        pageVC.view.setNeedsLayout()
        pageVC.view.layoutIfNeeded()

        for _ in 0..<20 {
            if overflowRecoveredSize != nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }

        let recovered = try XCTUnwrap(overflowRecoveredSize, "Overflowing stale slice must immediately report exact availableSize to trigger repagination")
        let expectedSafe = ReaderPageRenderCache.availableViewportSize(
            boundsSize: window.bounds.size,
            safeAreaInsets: window.safeAreaInsets,
            config: config
        )
        XCTAssertEqual(recovered.width, expectedSafe.width, accuracy: 1.0)
        XCTAssertEqual(recovered.height, expectedSafe.height, accuracy: 1.0)

        // Repaginating with recovered availableSize must eliminate all swallowed characters.
        let fixedSlices = TextPaginator.paginate(attributedText: fullAttr, pageSize: recovered, config: config)
        XCTAssertGreaterThan(fixedSlices.count, staleSlices.count)
        let fixedVC = ReaderPageContentViewController(
            pageIndex: 1,
            pageCount: fixedSlices.count,
            bookTitle: "绍宋",
            chapterTitle: "第七十九章 喧嚣",
            chapterProgressText: "66.7%",
            pageAttributedText: TextPaginator.pageAttributedSubstring(from: fullAttr, range: fixedSlices[1].range),
            config: config,
            boundaryRole: .current
        )
        window.rootViewController = fixedVC
        fixedVC.view.frame = window.bounds
        fixedVC.view.setNeedsLayout()
        fixedVC.view.layoutIfNeeded()
        XCTAssertEqual(fixedVC.renderedVisibleStringLength, fixedSlices[1].range.length)
    }

    func testPageAttributedSubstringPreservesGodCommentContinuationHeadIndentAndNewlineStyle() {
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = 24
        style.headIndent = 14
        style.paragraphSpacingBefore = 12
        let full = NSMutableAttributedString(
            string: "神评 这是一条很长的神评内容用来测试跨页续行时的首行缩进和段落换行符一致性。\n下一段正文。",
            attributes: [
                .font: UIFont.systemFont(ofSize: 15),
                .paragraphStyle: style,
                .novelCommentBubbleKind: "god"
            ]
        )
        let fullNS = full.string as NSString
        let splitOffset = 10
        let sliceRange = NSRange(location: splitOffset, length: fullNS.length - splitOffset)
        let slice = TextPaginator.pageAttributedSubstring(from: full, range: sliceRange)
        let sliceNS = slice.string as NSString
        let nlIndex = sliceNS.range(of: "\n").location
        XCTAssertNotEqual(nlIndex, NSNotFound)

        let headStyle = slice.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        let nlStyle = slice.attribute(.paragraphStyle, at: nlIndex, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(headStyle?.firstLineHeadIndent, 14)
        XCTAssertEqual(headStyle?.paragraphSpacingBefore, 0)
        XCTAssertEqual(nlStyle?.firstLineHeadIndent, 14)
        XCTAssertEqual(nlStyle?.paragraphSpacingBefore, 0)
    }

    func testShaoSongInlineDialogueAndContinuationPagesNeverDropCharacters() {
        let ch83Paragraphs: [String] = [
            "宣德楼正门缓缓开启，门外百僚士民皆好奇张望，不知道此门为何而开？又有何等人物要从此门中出来？",
            "莫不是比上次岳鹏举还要荣耀？",
            "原本以为自己可以为了家族咬牙走到岳台，在祭台前一死以换家门安泰的折可求，临门而惊，一时进退两难，继而彻底惶恐。",
            "但偏偏不敢停住！",
            "而其人一边缓步向前，一边回顾身后，只见无数当朝官吏蜂拥在后，或是愕然观望，或是肃立不语，或是冷眼旁观，或是束手感叹，当然，也少不了指指点点议论纷纷，便是自己族侄、已经年逾五旬的折彦质居然也难堪到掩面相对。",
            "再往前看，只见宣德楼正门之外，无数东京士民蚁聚于御道两侧，人数远超门内，此时都在好奇观望，甚至已经有人随他步伐向前瞥见他身影，正在与同侧之人交头接耳。",
            "折可求只觉天旋地转，耳边嗡嗡作响，双腿一软，竟如释重负一般，扑倒在地。",
            "另一个时空中被女真人毒死的边地大将，此番居然为东京百僚士民活生生看杀于宣德楼正门之内。",
            "“官家有口谕……收尸之后，不许立碑，不许送归，直接在城外寻处地方，填埋于沟壑，与靖康中死无葬身之地的那些人一个结果便可。”杨沂中肃立了许久，许久之后，待地上血水蔓延开来，方才扭头与折彦质交代起了官家吩咐。“此事之后，折氏账销，但无论如何，折氏子弟由生由死，都不可能再归府州了！”",
            "折彦质身心俱疲，只想早早了断此事，便匆匆点头相对。",
            "而片刻之后，杨沂中也将此事回报给了赵官家。",
            "“是吗？”正在看胡寅奏折的赵玖闻言本该不以为意，但真听到这个消息，却又显得有些释然与空虚起来。"
        ]
        let body = (ch83Paragraphs + ch83Paragraphs + ch83Paragraphs).joined(separator: "\n")
        let bounds = CGSize(width: 440, height: 956)
        let safeTop: CGFloat = 62
        let safeBottom: CGFloat = 34
        let backdrop = UIGraphicsImageRenderer(size: bounds).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: bounds))
        }

        for font in ReaderFontFamily.allCases {
            for fs in [CGFloat(18), CGFloat(20), CGFloat(22)] {
                for align in [ReaderTextAlignment.justified, .left] {
                    let config = ReaderTypographyConfig(
                        fontFamily: font,
                        fontSize: fs,
                        lineSpacing: 11,
                        paragraphSpacing: 14,
                        horizontalMargin: 20,
                        verticalInsetTop: 48,
                        verticalInsetBottom: 40,
                        letterSpacing: 0.4,
                        firstLineIndentEnabled: true,
                        textAlignment: align,
                        theme: .paper,
                        dialogueColorHex: "#2B6CB0",
                        dialogueHighlightStyle: .textColor,
                        immersiveEffects: ImmersiveReadingEffectsConfig(emotionVolumeEnabled: true)
                    )
                    let avail = ReaderPageRenderCache.availableViewportSize(
                        boundsSize: bounds,
                        safeAreaInsets: UIEdgeInsets(top: safeTop, left: 0, bottom: safeBottom, right: 0),
                        config: config
                    )
                    let fullAttr = TextPaginator.buildAttributedChapter(title: "第八十三章 遗篇", content: body, config: config)
                    let slices = TextPaginator.paginate(attributedText: fullAttr, pageSize: avail, config: config)
                    XCTAssertGreaterThan(slices.count, 1)
                    var covered = 0
                    for slice in slices {
                        XCTAssertEqual(slice.range.location, covered)
                        covered = NSMaxRange(slice.range)
                        let pageAttr = TextPaginator.pageAttributedSubstring(from: fullAttr, range: slice.range)
                        let entry = ReaderPageRenderCache.renderOpaquePage(
                            backdropImage: backdrop,
                            attributedText: pageAttr,
                            config: config,
                            size: bounds,
                            scale: 1,
                            safeTop: safeTop,
                            safeBottom: safeBottom,
                            highlightedParagraphIndex: nil,
                            paragraphHighlights: [:],
                            ttsSpokenParagraphIndex: nil
                        )
                        XCTAssertEqual(
                            entry.visibleLength,
                            pageAttr.length,
                            "font=\(font.rawValue) fs=\(fs) align=\(align.rawValue) page=\(slice.pageIndex)/\(slices.count) dropped \(pageAttr.length - entry.visibleLength) chars"
                        )
                    }
                    XCTAssertEqual(covered, fullAttr.length)
                }
            }
        }
    }

    @MainActor
    func testPreLayoutBeforeWindowAttachStillTriggersOverflowRecovery() async throws {
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = scene.effectiveGeometry.coordinateSpace.bounds
        guard window.safeAreaInsets.top + window.safeAreaInsets.bottom > 10 else { return }

        let para = "宣德楼正门缓缓开启，门外百僚士民皆好奇张望，不知道此门为何而开？又有何等人物要从此门中出来？"
        let body = Array(repeating: para, count: 28).joined(separator: "\n")
        let config = ReaderTypographyConfig(
            fontFamily: .system,
            fontSize: 19,
            lineSpacing: 10,
            paragraphSpacing: 14,
            horizontalMargin: 20,
            verticalInsetTop: 48,
            verticalInsetBottom: 40,
            firstLineIndentEnabled: true,
            textAlignment: .justified,
            theme: .paper
        )
        let fullAttr = TextPaginator.buildAttributedChapter(title: "第八十三章 遗篇", content: body, config: config)
        let staleSlices = TextPaginator.paginate(attributedText: fullAttr, pageSize: window.bounds.size, config: config)
        let slice = staleSlices[1]
        let pageAttr = TextPaginator.pageAttributedSubstring(from: fullAttr, range: slice.range)

        var recoveredSize: CGSize?
        let pageVC = ReaderPageContentViewController(
            pageIndex: 1,
            pageCount: staleSlices.count,
            bookTitle: "绍宋",
            chapterTitle: "第八十三章 遗篇",
            chapterProgressText: "67.5%",
            pageAttributedText: pageAttr,
            config: config,
            boundaryRole: .current,
            fallbackSafeAreaInsets: window.safeAreaInsets
        )
        pageVC.onRenderedPageOverflow = { recoveredSize = $0 }

        // Mimic production mountSinglePage / preLayoutIfPossible: load & lay out view BEFORE attaching to window.
        pageVC.view.frame = window.bounds
        pageVC.view.layoutIfNeeded()
        XCTAssertNil(recoveredSize, "Off-window pre-layout must not fire overflow prematurely")

        window.rootViewController = pageVC
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        pageVC.view.setNeedsLayout()
        pageVC.view.layoutIfNeeded()

        for _ in 0..<20 {
            if recoveredSize != nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }

        let recovered = try XCTUnwrap(
            recoveredSize,
            "Pre-laid-out page VC must still report overflow once attached to live window"
        )
        let expectedSafe = ReaderPageRenderCache.availableViewportSize(
            boundsSize: window.bounds.size,
            safeAreaInsets: window.safeAreaInsets,
            config: config
        )
        XCTAssertEqual(recovered.width, expectedSafe.width, accuracy: 1.0)
        XCTAssertEqual(recovered.height, expectedSafe.height, accuracy: 1.0)
    }

    @MainActor
    func testBoundaryLoadingPlaceholderMountsCenteredIndicatorWithoutTopLeftText() throws {
        let config = ReaderTypographyConfig(
            fontFamily: .system,
            fontSize: 19,
            lineSpacing: 10,
            paragraphSpacing: 14,
            horizontalMargin: 20,
            verticalInsetTop: 44,
            verticalInsetBottom: 34,
            theme: .paper
        )
        let vc = ReaderPageContentViewController(
            pageIndex: 0,
            pageCount: 1,
            chapterTitle: "",
            chapterProgressText: "10.0%",
            pageAttributedText: NSAttributedString(),
            config: config,
            boundaryRole: .nextChapter,
            loadingPlaceholderText: "正在加载下一章…"
        )
        vc.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        vc.view.layoutIfNeeded()

        XCTAssertTrue(vc.isLoadingPlaceholder)
        XCTAssertEqual(vc.renderedVisibleStringLength, 0)
        XCTAssertEqual(vc.children.count, 1, "Boundary placeholder should mount centered AppLoadingIndicator child VC")
        XCTAssertFalse(vc.isLoadingPlaceholderHidden)

        vc.setLoadingPlaceholderHidden(true)
        XCTAssertTrue(vc.isLoadingPlaceholderHidden)
        vc.setLoadingPlaceholderHidden(false)
        XCTAssertFalse(vc.isLoadingPlaceholderHidden)
    }
}
