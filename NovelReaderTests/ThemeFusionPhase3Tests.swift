import Foundation
import XCTest
@testable import NovelReader

final class ThemeFusionPhase3Tests: XCTestCase {

    func testDefaultSpecCompilesToValidNativeChapterTitleCSS() {
        let spec = ChapterTitleVisualSpec()
        let css = spec.compileToCSS()

        XCTAssertTrue(css.contains(".chapter-title"))
        XCTAssertTrue(css.contains(".chapter-kicker"))
        XCTAssertTrue(css.contains("border-bottom:"))

        let parsed = ReaderCSSStyleSheet.parse(css, defaultScope: .chapterTitle)
        XCTAssertFalse(parsed.rules.isEmpty)
        XCTAssertTrue(
            parsed.diagnostics.filter { $0.severity == .error }.isEmpty,
            "Compiled CSS should have zero parse errors, got: \(parsed.diagnostics)"
        )
        XCTAssertTrue(
            parsed.diagnostics.isEmpty,
            "Compiled CSS should only emit supported CoreText CSS properties, got: \(parsed.diagnostics)"
        )
    }

    func testAllBuiltInPresetsCompileCleanlyWithZeroDiagnostics() {
        XCTAssertGreaterThanOrEqual(ChapterTitleVisualSpec.presets.count, 4)

        for preset in ChapterTitleVisualSpec.presets {
            let css = preset.spec.compileToCSS()
            let parsed = ReaderCSSStyleSheet.parse(css, defaultScope: .chapterTitle)
            XCTAssertFalse(parsed.rules.isEmpty, "Preset \(preset.name) should emit at least one CSS rule")
            XCTAssertTrue(
                parsed.diagnostics.isEmpty,
                "Preset \(preset.name) emitted diagnostics: \(parsed.diagnostics)"
            )

            let resolved = ReaderCSSStyleSheet.resolve(
                titleCSS: css,
                bubbleCSS: nil,
                godCSS: nil,
                legacyTitle: ChapterTitleThemeConfig(),
                legacyComments: CommentStyleThemeConfig(),
                isDark: false
            )
            XCTAssertTrue(resolved.usesCustomTitleCSS)
            if preset.spec.ornamentPreset != .none {
                XCTAssertNotNil(
                    resolved.chapterTitle.backgroundSVGXML,
                    "Preset \(preset.name) with SVG ornament should resolve backgroundSVGXML"
                )
            }
        }
    }

    func testCardFillAndDarkAdaptationCompileCorrectly() {
        var spec = ChapterTitleVisualSpec()
        spec.alignment = .leading
        spec.dividerStyle = .leftAccentBar
        spec.cardFillEnabled = true
        spec.cardCornerRadius = 12
        spec.kickerEnabled = false
        spec.useAccentColor = true

        let css = spec.compileToCSS()
        XCTAssertTrue(css.contains("border-left:"))
        XCTAssertTrue(css.contains("border-radius: 12px;"))
        XCTAssertTrue(css.contains(".dark .chapter-title"))
        XCTAssertFalse(css.contains(".chapter-kicker"))
        XCTAssertTrue(css.contains("color: var(--accent);"))

        let parsed = ReaderCSSStyleSheet.parse(css, defaultScope: .chapterTitle)
        XCTAssertTrue(parsed.diagnostics.isEmpty, "Diagnostics: \(parsed.diagnostics)")

        let lightResolved = ReaderCSSStyleSheet.resolve(
            titleCSS: css,
            bubbleCSS: nil,
            godCSS: nil,
            legacyTitle: ChapterTitleThemeConfig(),
            legacyComments: CommentStyleThemeConfig(),
            isDark: false
        )
        let darkResolved = ReaderCSSStyleSheet.resolve(
            titleCSS: css,
            bubbleCSS: nil,
            godCSS: nil,
            legacyTitle: ChapterTitleThemeConfig(),
            legacyComments: CommentStyleThemeConfig(),
            isDark: true
        )
        XCTAssertEqual(lightResolved.chapterTitle.borderRadius, 12)
        XCTAssertNotEqual(lightResolved.chapterTitle.backgroundColor, darkResolved.chapterTitle.backgroundColor)
    }

    func testExportStylesFileRoundTripsThroughExternalStylesImporter() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ThemeFusionPhase3-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var spec = ChapterTitleVisualSpec()
        spec.ornamentPreset = .cinnabarSeal
        spec.cardFillEnabled = true

        let exportedURL = try spec.exportStylesFile(name: "古籍朱砂标题", outputDirectory: tempDir)
        XCTAssertEqual(exportedURL.pathExtension, "styles")
        XCTAssertTrue(FileManager.default.fileExists(atPath: exportedURL.path))

        let data = try Data(contentsOf: exportedURL)
        let entries = try ExternalStylesImporter.parse(data: data, defaultName: "古籍朱砂标题")
        XCTAssertFalse(entries.isEmpty)

        let picked = ExternalStylesImporter.pickBestCSS(from: entries, for: .chapterTitle)
        XCTAssertTrue(picked.contains(".chapter-title"))
        XCTAssertTrue(picked.contains("data:image/svg+xml"))

        let parsed = ReaderCSSStyleSheet.parse(picked, defaultScope: .chapterTitle)
        XCTAssertTrue(parsed.diagnostics.isEmpty, "Round-tripped .styles had diagnostics: \(parsed.diagnostics)")
    }
}
