import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import NovelReader

struct IPadAdaptationTests {

    @Test func bookshelfAdaptiveColumnsScaleAcrossPhoneSplitAndWideIPad() {
        // iPhone portrait & iPad 1/3 Slide Over
        #expect(AdaptiveLayoutMetrics.woodenPlankColumns(for: 390) == 4)
        #expect(AdaptiveLayoutMetrics.woodenPlankStandingSpineLimit(for: 390) == 11)
        #expect(AdaptiveLayoutMetrics.classicShelfColumns(for: 390) == 3)
        #expect(AdaptiveLayoutMetrics.shelfListColumns(for: 390) == 1)

        // iPad Split View / portrait
        #expect(AdaptiveLayoutMetrics.woodenPlankColumns(for: 768) == 6)
        #expect(AdaptiveLayoutMetrics.woodenPlankStandingSpineLimit(for: 768) == 16)
        #expect(AdaptiveLayoutMetrics.classicShelfColumns(for: 768) == 5)
        #expect(AdaptiveLayoutMetrics.shelfListColumns(for: 768) == 2)

        // iPad 11"/13" landscape
        #expect(AdaptiveLayoutMetrics.woodenPlankColumns(for: 1194) == 8)
        #expect(AdaptiveLayoutMetrics.woodenPlankStandingSpineLimit(for: 1194) == 22)
        #expect(AdaptiveLayoutMetrics.classicShelfColumns(for: 1194) == 7)
        #expect(AdaptiveLayoutMetrics.shelfListColumns(for: 1194) == 2)
    }

    @Test func singleColumnReadingMeasureCentersOnlyWhenWiderThanLimit() {
        // Narrow iPhone screen: margins stay untouched
        let phonePad = AdaptiveLayoutMetrics.singleColumnHorizontalPadding(
            containerWidth: 393, baseLeft: 20, baseRight: 20, mode: .comfortable
        )
        #expect(phonePad.left == 20)
        #expect(phonePad.right == 20)

        // iPad portrait (820pt): comfortable mode constrains usable width to 680pt centered
        let ipadPortraitConfig = ReaderTypographyConfig(
            fontFamily: .system, fontSize: 19, lineSpacing: 8, paragraphSpacing: 10,
            horizontalMargin: 20, verticalInsetTop: 24, verticalInsetBottom: 24,
            theme: .paper, dualColumnInLandscape: true, singleColumnWidthMode: .comfortable
        )
        let rect = TextPaginator.textRenderRect(in: CGSize(width: 820, height: 1180), config: ipadPortraitConfig)
        #expect(rect.width == 680)
        #expect(rect.minX == 70)

        // Full mode uses full width minus base margins
        let fullConfig = ReaderTypographyConfig(
            fontFamily: .system, fontSize: 19, lineSpacing: 8, paragraphSpacing: 10,
            horizontalMargin: 20, verticalInsetTop: 24, verticalInsetBottom: 24,
            theme: .paper, dualColumnInLandscape: true, singleColumnWidthMode: .full
        )
        let fullRect = TextPaginator.textRenderRect(in: CGSize(width: 820, height: 1180), config: fullConfig)
        #expect(fullRect.width == 780)
        #expect(fullRect.minX == 20)

        // Landscape dual-column bypasses single-column measure cap and splits into 2 columns
        let cols = TextPaginator.columnRects(in: CGSize(width: 1180, height: 820), config: ipadPortraitConfig)
        #expect(cols.count == 2)
        #expect(cols[0].minX == 20)
    }

    @Test func mangaAutoDoublePageActivatesOnWideLandscapeOnly() {
        #expect(AdaptiveLayoutMetrics.effectiveMangaDoublePage(
            containerSize: CGSize(width: 1180, height: 820),
            manualEnabled: false,
            autoInLandscape: true
        ) == true)

        // Portrait iPad stays single page when manual override is off
        #expect(AdaptiveLayoutMetrics.effectiveMangaDoublePage(
            containerSize: CGSize(width: 820, height: 1180),
            manualEnabled: false,
            autoInLandscape: true
        ) == false)

        // Narrow landscape phone stays single page
        #expect(AdaptiveLayoutMetrics.effectiveMangaDoublePage(
            containerSize: CGSize(width: 667, height: 375),
            manualEnabled: false,
            autoInLandscape: true
        ) == false)

        // Manual override always wins
        #expect(AdaptiveLayoutMetrics.effectiveMangaDoublePage(
            containerSize: CGSize(width: 390, height: 844),
            manualEnabled: true,
            autoInLandscape: false
        ) == true)
    }

    @Test func landscapeWallpaperAmbientExtendDetectsPortraitArtInWideViewport() {
        let portraitArt = CGSize(width: 1170, height: 2532)
        let landscapeArt = CGSize(width: 2388, height: 1668)
        let ipadLandscape = CGSize(width: 1194, height: 834)
        let iphonePortrait = CGSize(width: 393, height: 852)

        #expect(AdaptiveLayoutMetrics.shouldUseAmbientLandscapeExtend(
            imageSize: portraitArt, viewportSize: ipadLandscape, mode: .ambientExtend
        ) == true)

        #expect(AdaptiveLayoutMetrics.shouldUseAmbientLandscapeExtend(
            imageSize: landscapeArt, viewportSize: ipadLandscape, mode: .ambientExtend
        ) == false)

        #expect(AdaptiveLayoutMetrics.shouldUseAmbientLandscapeExtend(
            imageSize: portraitArt, viewportSize: iphonePortrait, mode: .ambientExtend
        ) == false)

        #expect(AdaptiveLayoutMetrics.shouldUseAmbientLandscapeExtend(
            imageSize: portraitArt, viewportSize: ipadLandscape, mode: .focalCenter
        ) == false)
    }

    @Test func chromeThemeConfigResolvesOptionalLandscapeWallpapersAndDecodesLegacyJSON() throws {
        var chrome = ChromeThemeConfig()
        chrome.backgroundImageFilename = "portrait_light.jpg"
        chrome.darkBackgroundImageFilename = "portrait_dark.jpg"
        chrome.landscapeBackgroundImageFilename = "land_light.jpg"
        chrome.darkLandscapeBackgroundImageFilename = "land_dark.jpg"

        #expect(chrome.resolvedBackgroundImageFilename(isDark: false, isLandscape: false) == "portrait_light.jpg")
        #expect(chrome.resolvedBackgroundImageFilename(isDark: true, isLandscape: false) == "portrait_dark.jpg")
        #expect(chrome.resolvedBackgroundImageFilename(isDark: false, isLandscape: true) == "land_light.jpg")
        #expect(chrome.resolvedBackgroundImageFilename(isDark: true, isLandscape: true) == "land_dark.jpg")

        // Legacy theme JSON without landscape keys must decode cleanly
        let legacyJSON = #"{"backgroundImageFilename":"old_bg.png","backgroundBlur":4}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(ChromeThemeConfig.self, from: legacyJSON)
        #expect(decoded.backgroundImageFilename == "old_bg.png")
        #expect(decoded.landscapeBackgroundImageFilename == nil)
        #expect(decoded.resolvedBackgroundImageFilename(isDark: false, isLandscape: true) == "old_bg.png")
    }

    @Test @MainActor func readerSettingsStorePersistsAndClampsIPadPreferences() {
        let suiteName = "IPadAdaptationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = ReaderSettingsStore(defaults: defaults)
        #expect(store.readerSingleColumnWidthMode == .comfortable)
        #expect(store.mangaAutoDoublePageInLandscape == true)
        #expect(store.ipadNavigationStyle == .topCapsule)
        #expect(store.landscapeWallpaperFitMode == .ambientExtend)
        #expect(store.pencilDirectHighlightEnabled == true)

        store.readerCompanionSidebarWidth = 999
        #expect(store.readerCompanionSidebarWidth == Double(AdaptiveLayoutMetrics.companionSidebarMaxWidth))
        store.readerCompanionSidebarWidth = 50
        #expect(store.readerCompanionSidebarWidth == Double(AdaptiveLayoutMetrics.companionSidebarMinWidth))
    }

    @Test @MainActor func studyNotesStoreAppendsQuotedExcerptAsMarkdownBlockquote() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StudyNotesTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ChapterStudyNotesStore(baseDirectory: tempDir)
        let bookID = UUID()
        store.appendQuotedExcerpt("第一行摘录\n第二行摘录", for: bookID, chapterIndex: 3, chapterTitle: "第四章")
        let first = store.markdown(for: bookID, chapterIndex: 3)
        #expect(first.contains("> 第一行摘录\n> 第二行摘录"))

        store.appendQuotedExcerpt("补充金句", for: bookID, chapterIndex: 3, chapterTitle: "第四章")
        let second = store.markdown(for: bookID, chapterIndex: 3)
        #expect(second.contains("> 第一行摘录"))
        #expect(second.contains("> 补充金句"))
    }

    @Test @MainActor func windowSceneResolverReturnsValidDisplayScaleForDetachedViews() {
        let detached = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let scale = WindowSceneResolver.displayScale(for: detached)
        #expect(scale >= 1.0 && scale <= 4.0)

        let nilScale = WindowSceneResolver.displayScale(for: nil)
        #expect(nilScale >= 1.0 && nilScale <= 4.0)

        #expect(AdaptiveLayoutMetrics.isWideSplitEligible(width: 820) == true)
        #expect(AdaptiveLayoutMetrics.isWideSplitEligible(width: 819) == false)
    }
}
