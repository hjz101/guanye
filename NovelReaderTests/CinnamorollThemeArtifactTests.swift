import Foundation
import Testing
@testable import NovelReader

@Suite("玉桂狗主题包")
struct CinnamorollThemeArtifactTests {
    @Test @MainActor func qthemeImportsFullSchemaV5AssetsAndCompanionMaterials() throws {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let archiveURL = repositoryRoot
            .appendingPathComponent("Themes/CinnamorollCloud/玉桂狗.qtheme")
        let temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("cinnamoroll-theme-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryRoot) }

        let suiteName = "test.cinnamoroll-theme.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let assetStore = ThemeAssetStore(directoryURL: temporaryRoot.appendingPathComponent("assets"))
        let launchStore = LaunchAnimationStore(defaults: defaults, directoryURL: temporaryRoot.appendingPathComponent("launch"))
        let loadingStore = LoadingAnimationStore(defaults: defaults, directoryURL: temporaryRoot.appendingPathComponent("loader"))
        let ambientStore = AmbientSoundStore(defaults: defaults, directoryURL: temporaryRoot.appendingPathComponent("ambient"))
        let widgetStore = JournalWidgetStore(defaults: defaults, storageDirectory: temporaryRoot.appendingPathComponent("widgets"))

        let imported = try ThemeArchiveService.importArchiveBundle(
            from: archiveURL,
            assetStore: assetStore,
            launchStore: launchStore,
            loadingStore: loadingStore,
            ambientStore: ambientStore,
            widgetStore: widgetStore
        )

        #expect(imported.pack.version == ThemePack.schemaVersion)
        #expect(imported.pack.name == "玉桂狗")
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

        for slot in ThemeIconSlot.allCases {
            if let override = imported.pack.iconOverrides[slot.rawValue] {
                if let sym = override.symbolName {
                    #expect(ThemeIconSlot.isValidSystemSymbol(sym), "Invalid SF Symbol \(sym) for \(slot.rawValue)")
                } else {
                    let imgName = try #require(override.imageFilename)
                    #expect(assetStore.image(named: imgName) != nil, "Missing icon asset \(imgName) for \(slot.rawValue)")
                }
            } else {
                #expect(ThemeIconSlot.isValidSystemSymbol(slot.resolvedSymbolName(in: imported.pack)))
            }
        }

        let lightCSS = imported.pack.resolvedReaderCSS(isDark: false)
        let darkCSS = imported.pack.resolvedReaderCSS(isDark: true)
        #expect(lightCSS.chapterTitle.backgroundImageData != nil)
        #expect(lightCSS.commentBubble.backgroundImageData != nil)
        #expect(darkCSS.commentBubble.backgroundImageData != nil)
        #expect(lightCSS.godComment.backgroundImageData != nil)
        #expect(darkCSS.godComment.backgroundImageData != nil)

        #expect(imported.importedSplashName == "云朵礼盒启幕")
        #expect(imported.importedLoaderName == "玉桂狗爱心加载")
        #expect(imported.importedAmbientName != nil)
        #expect(imported.importedWidgetNames.isEmpty)
        #expect(widgetStore.boardEntries.allSatisfy { $0.customWidgetID == nil })
    }
}
