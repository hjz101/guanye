import CoreText
import Foundation
import Testing
import UIKit
@testable import NovelReader

struct ReaderCSSStyleSheetTests {

    @Test func parsesBareDeclarationsSelectorsPseudoElementsAndDarkMode() {
        let titleCSS = """
        font-size: 26px;
        font-weight: 700;
        text-align: center;
        color: #1A2B3C;
        padding: 8px 14px;
        margin-bottom: 20px;
        border-bottom: 1.5px double var(--accent);
        box-shadow: 0 2px 6px rgba(0, 0, 0, 0.15);

        .chapter-kicker {
          font-size: 11px;
          letter-spacing: 2px;
          color: var(--accent);
        }
        ::before { content: "「"; color: var(--accent); }
        ::after { content: "」"; }
        @media (prefers-color-scheme: dark) {
          .chapter-title { color: #F0F4F8; }
        }
        """

        let parsed = ReaderCSSStyleSheet.parse(titleCSS, defaultScope: .chapterTitle)
        #expect(parsed.diagnostics.isEmpty)

        let light = ReaderCSSStyleSheet.resolve(
            titleCSS: titleCSS,
            bubbleCSS: nil,
            godCSS: nil,
            legacyTitle: .default,
            legacyComments: .default,
            isDark: false
        )
        #expect(light.usesCustomTitleCSS)
        #expect(!light.usesCustomBubbleCSS)
        #expect(light.chapterTitle.textAlignment == .center)
        #expect(light.chapterTitle.fontWeight == .bold)
        #expect(light.chapterTitle.borders.bottom.style == .double)
        #expect(light.chapterTitle.borders.bottom.width == 1.5)
        #expect(light.chapterTitle.before.text == "「")
        #expect(light.chapterTitle.after.text == "」")
        #expect(light.chapterTitle.shadow?.blur == 6)
        #expect(light.chapterKicker.letterSpacing == 2)

        let dark = ReaderCSSStyleSheet.resolve(
            titleCSS: titleCSS,
            bubbleCSS: nil,
            godCSS: nil,
            legacyTitle: .default,
            legacyComments: .default,
            isDark: true
        )
        #expect(dark.chapterTitle.color == ReaderCSSStyleSheet.parseColor("#F0F4F8"))
    }

    @Test func compilesAndRasterizesSVGBubbleWithSwiftDrawAndRejectsUnsafeSVG() {
        let bubbleCSS = ReaderCSSTemplates.commentBubbleTemplates[0].css
        let resolved = ReaderCSSStyleSheet.resolve(
            titleCSS: nil,
            bubbleCSS: bubbleCSS,
            godCSS: nil,
            legacyTitle: .default,
            legacyComments: .default,
            isDark: false
        )
        let xml = resolved.commentBubble.backgroundSVGXML
        #expect(xml != nil)
        #expect(resolved.commentBubble.svgCapInsets?.hasAnyPositive == true)

        let tokens = ReaderSVGRenderer.ColorTokens(
            currentColorHex: "#007AFF",
            accentHex: "#007AFF",
            inkHex: "#111111",
            secondaryInkHex: "#555555",
            paperHex: "#FFFFFF"
        )
        let img = xml.flatMap {
            ReaderSVGRenderer.shared.rasterize(
                xml: $0,
                size: CGSize(width: 44, height: 24),
                tokens: tokens,
                capInsets: resolved.commentBubble.svgCapInsets
            )
        }
        #expect(img != nil)
        #expect((img?.size.width ?? 0) >= 44)

        // Security boundary: scripts and external URLs must be rejected with diagnostic
        let maliciousCSS = """
        background-image: url("data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg'><script>alert(1)</script></svg>");
        """
        let parsedMalicious = ReaderCSSStyleSheet.parse(maliciousCSS, defaultScope: .commentBubble)
        #expect(parsedMalicious.diagnostics.contains { $0.severity == .error })
        #expect(ReaderSVGRenderer.extractSVGXML(from: "<svg><script>alert(1)</script></svg>") == nil)
        #expect(ReaderSVGRenderer.extractSVGXML(from: "<svg><image href='https://evil.test/x.png'/></svg>") == nil)
    }

    @Test func allBuiltInCSSAndSVGTemplatesParseCleanlyWithZeroDiagnostics() {
        for tpl in ReaderCSSTemplates.chapterTitleTemplates {
            let parsed = ReaderCSSStyleSheet.parse(tpl.css, defaultScope: .chapterTitle)
            #expect(parsed.diagnostics.isEmpty, "Template \(tpl.id) had diagnostics: \(parsed.diagnostics)")
        }
        for tpl in ReaderCSSTemplates.commentBubbleTemplates {
            let parsed = ReaderCSSStyleSheet.parse(tpl.css, defaultScope: .commentBubble)
            #expect(parsed.diagnostics.isEmpty, "Template \(tpl.id) had diagnostics: \(parsed.diagnostics)")
        }
        for tpl in ReaderCSSTemplates.godCommentTemplates {
            let parsed = ReaderCSSStyleSheet.parse(tpl.css, defaultScope: .godComment)
            #expect(parsed.diagnostics.isEmpty, "Template \(tpl.id) had diagnostics: \(parsed.diagnostics)")
        }
    }

    @Test func paginatorAndCoreTextRendererRenderCustomCSSAndSVG() {
        let cfg = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 18,
            lineSpacing: 10,
            paragraphSpacing: 14,
            horizontalMargin: 20,
            verticalInsetTop: 52,
            verticalInsetBottom: 44,
            theme: .paper,
            chapterTitleCSS: ReaderCSSTemplates.chapterTitleTemplates[1].css,
            commentBubbleCSS: ReaderCSSTemplates.commentBubbleTemplates[0].css,
            godCommentCSS: ReaderCSSTemplates.godCommentTemplates[0].css,
            themeAccentHex: "#007AFF"
        )
        let comments = ChapterCommentsBundle(
            anchors: [
                CommentAnchor(id: "p0", paragraphIndex: 0, kind: .paragraph, count: 42),
                CommentAnchor(id: "g0", paragraphIndex: 0, kind: .godComment, count: 120, previewText: "这一章的收尾太惊艳了，伏笔全扣上了！")
            ]
        )
        let attr = TextPaginator.buildAttributedChapter(
            title: "第十二章 朱雀街的灯笼",
            content: "立秋后的长安城，雨落青石板，灯笼渐次亮起。",
            config: cfg,
            comments: comments,
            showComments: true
        )
        #expect(attr.string.contains("神评 · "))
        #expect(attr.string.contains("42"))

        // Render via CoreTextPageRenderer on an offscreen CGContext (120Hz render path smoke test)
        let pageSize = CGSize(width: 340, height: 520)
        let framesetter = CTFramesetterCreateWithAttributedString(attr)
        let path = CGPath(rect: CGRect(origin: .zero, size: pageSize), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        let renderer = UIGraphicsImageRenderer(size: pageSize)
        let rendered = renderer.image { uiCtx in
            let cg = uiCtx.cgContext
            cg.translateBy(x: 0, y: pageSize.height)
            cg.scaleBy(x: 1, y: -1)
            CoreTextPageRenderer.drawCustomDecorations(
                for: frame,
                in: cg,
                drawWidth: pageSize.width,
                config: cfg,
                highlightedParagraphIndex: nil,
                paragraphHighlights: [:],
                ttsSpokenParagraphIndex: nil
            )
            CTFrameDraw(frame, cg)
        }
        #expect(rendered.size.width == 340)
    }

    @Test @MainActor func themePackRoundTripsThreeCustomCSSBlocksViaJSONAndShareCode() throws {
        let suite = "test.theme.css.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ThemeCSS-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }

        let manager = ThemeManager(defaults: defaults, storageDirectory: dir)
        var pack = try manager.duplicatePack(ThemePack.builtInPacks[0], name: "CSS+SVG 主题")
        pack.chapterTitleCSS = ReaderCSSTemplates.chapterTitleTemplates[1].css
        pack.commentBubbleCSS = ReaderCSSTemplates.commentBubbleTemplates[0].css
        pack.godCommentCSS = ReaderCSSTemplates.godCommentTemplates[0].css
        #expect(manager.updatePack(pack))

        let code = try manager.exportShareCode(pack)
        let imported = try manager.importShareCode(code)
        #expect(imported.chapterTitleCSS == pack.chapterTitleCSS)
        #expect(imported.commentBubbleCSS == pack.commentBubbleCSS)
        #expect(imported.godCommentCSS == pack.godCommentCSS)

        let archiveURL = try manager.exportPackArchive(pack)
        defer { ThemeArchiveService.cleanupExportedArchive(at: archiveURL) }
        let fromArchive = try manager.importPackArchive(from: archiveURL)
        #expect(fromArchive.chapterTitleCSS == pack.chapterTitleCSS)
        #expect(fromArchive.commentBubbleCSS == pack.commentBubbleCSS)
        #expect(fromArchive.godCommentCSS == pack.godCommentCSS)
    }
}
