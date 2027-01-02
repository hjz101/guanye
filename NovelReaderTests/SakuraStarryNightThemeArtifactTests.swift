import Foundation
import Testing
@testable import NovelReader

@Suite("樱雪星夜主题包")
struct SakuraStarryNightThemeArtifactTests {
    @Test @MainActor func qthemeImportsFullSchemaV5FourStateTabsFontAndCompanions() throws {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let archiveURL = repositoryRoot
            .appendingPathComponent("Themes/SakuraStarryNight/樱雪星夜.qtheme")
        let temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("sakura-starry-theme-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryRoot) }

        let suiteName = "test.sakura-starry-theme.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let assetStore = ThemeAssetStore(directoryURL: temporaryRoot.appendingPathComponent("assets"))
        let launchStore = LaunchAnimationStore(defaults: defaults, directoryURL: temporaryRoot.appendingPathComponent("launch"))
        let loadingStore = LoadingAnimationStore(defaults: defaults, directoryURL: temporaryRoot.appendingPathComponent("loader"))
        let ambientStore = AmbientSoundStore(defaults: defaults, directoryURL: temporaryRoot.appendingPathComponent("ambient"))
        let widgetStore = JournalWidgetStore(defaults: defaults, storageDirectory: temporaryRoot.appendingPathComponent("widgets"))
        let fontDir = temporaryRoot.appendingPathComponent("fonts", isDirectory: true)

        let imported = try ThemeArchiveService.importArchiveBundle(
            from: archiveURL,
            assetStore: assetStore,
            launchStore: launchStore,
            loadingStore: loadingStore,
            ambientStore: ambientStore,
            widgetStore: widgetStore,
            fontDirectory: fontDir,
            fontDefaults: defaults
        )

        #expect(imported.pack.version == ThemePack.schemaVersion)
        #expect(imported.pack.name == "樱雪星夜")
        #expect(!imported.pack.isBuiltIn)
        #expect(imported.pack.surfaceTokens != nil)
        #expect(imported.pack.chrome.backgroundImageFilename != nil)
        #expect(imported.pack.chrome.darkBackgroundImageFilename != nil)
        #expect(imported.pack.chrome.defaultCoverLightFilenames.count == 1)
        #expect(imported.pack.chrome.defaultCoverDarkFilenames.count == 1)
        #expect(imported.pack.readerPaper.backgroundImageFilename != nil)
        #expect(imported.pack.readerPaper.darkBackgroundImageFilename != nil)
        #expect(imported.pack.chrome.canvasGlowIntensity > 0)
        #expect(imported.pack.chrome.settingsCard.ornamentCSS != nil)
        #expect(imported.pack.chrome.settingsCard.iconBadgeCSS != nil)
        #expect(imported.pack.chrome.settingsCard.decorationSVG == nil)
        #expect(imported.pack.commentStyle.chapterBar.customCSS != nil)
        #expect(imported.pack.commentStyle.chapterBar.decorationSVG == nil)
        #expect(imported.pack.iconOverrides.count >= 69)
        #expect(imported.pack.referencedAssetFilenames.count == 26)
        #expect(imported.pack.referencedAssetFilenames.allSatisfy { assetStore.image(named: $0) != nil })

        // Verify all 5 bundled bottom tab slots have full 4-state PNG icons and all SF symbol overrides/defaults are valid.
        let bundledFourStateTabSlots: Set<ThemeIconSlot> = [
            .tabBookshelf, .tabDiscover, .tabJournal, .tabSettings, .tabSearch
        ]
        for slot in ThemeIconSlot.allCases {
            if bundledFourStateTabSlots.contains(slot) {
                let override = try #require(imported.pack.iconOverrides[slot.rawValue])
                #expect(override.imageFilename != nil)
                #expect(override.selectedImageFilename != nil)
                #expect(override.darkImageFilename != nil)
                #expect(override.darkSelectedImageFilename != nil)
                for fn in [override.imageFilename, override.selectedImageFilename, override.darkImageFilename, override.darkSelectedImageFilename].compactMap({ $0 }) {
                    #expect(assetStore.image(named: fn) != nil, "Missing 4-state tab icon \(fn) for \(slot.rawValue)")
                }
            } else if let override = imported.pack.iconOverrides[slot.rawValue], let sym = override.symbolName {
                #expect(ThemeIconSlot.isValidSystemSymbol(sym), "Invalid SF Symbol \(sym) for \(slot.rawValue)")
            } else {
                #expect(ThemeIconSlot.isValidSystemSymbol(slot.resolvedSymbolName(in: imported.pack)))
            }
        }

        // Verify dual-mode chapter title emblems, transparent PNG cat-ear bubbles & god-comment stickers parse cleanly.
        let lightCSS = imported.pack.resolvedReaderCSS(isDark: false)
        let darkCSS = imported.pack.resolvedReaderCSS(isDark: true)
        #expect(lightCSS.chapterTitle.backgroundImageData != nil)
        #expect(darkCSS.chapterTitle.backgroundImageData != nil)
        #expect(lightCSS.chapterTitle.backgroundImageData != darkCSS.chapterTitle.backgroundImageData)
        #expect(lightCSS.commentBubble.backgroundImageData != nil)
        #expect(darkCSS.commentBubble.backgroundImageData != nil)
        #expect(lightCSS.commentBubble.backgroundImageData != darkCSS.commentBubble.backgroundImageData)
        #expect(lightCSS.godComment.backgroundImageData != nil)
        #expect(darkCSS.godComment.backgroundImageData != nil)

        // Verify bundled font + splash + customSticker loader + ambient + widget.
        #expect(!imported.importedFontNames.isEmpty)
        #expect(imported.pack.typographyPreset?.customFontPostScriptName == "Huiwen-mincho")
        #expect(imported.importedSplashName == "樱雪星夜启幕")
        #expect(imported.importedLoaderName == "樱猫捧书加载")
        #expect(loadingStore.customItems.first(where: { $0.name == "樱猫捧书加载" })?.kind == .customSticker)
        #expect(imported.importedAmbientName != nil)
        #expect(imported.importedWidgetNames.isEmpty)
        #expect(widgetStore.boardEntries.allSatisfy { $0.customWidgetID == nil })
    }
}
