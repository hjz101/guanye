import Foundation
import SwiftUI
import Testing
@testable import NovelReader

@Suite("Audit Batch 6 Theme & UI Regression Tests")
struct AuditBatch6ThemeAndUITests {

    @Test("Staging and discarding a .qtheme archive rolls back newly imported font, splash, loader, and ambient items without mutating launchStore.isEnabled")
    @MainActor
    func stagedQThemeDiscardRollsBackNewlyImportedAttachmentsAndPreservesLaunchToggle() throws {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let archiveURL = repositoryRoot
            .appendingPathComponent("Themes/SakuraStarryNight/樱雪星夜.qtheme")
        let carpArchiveURL = repositoryRoot
            .appendingPathComponent("Themes/LittleCarpAdventure/小鲤鱼历险记.qtheme")
        let bundledFontURL = repositoryRoot
            .appendingPathComponent("Themes/SakuraStarryNight/fonts/Huiwen-mincho.ttf")

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("batch6-qtheme-rollback-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let suiteName = "test.batch6.qtheme.rollback.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let assetStore = ThemeAssetStore(directoryURL: tempRoot.appendingPathComponent("assets", isDirectory: true))
        let launchStore = LaunchAnimationStore(defaults: defaults, directoryURL: tempRoot.appendingPathComponent("launch", isDirectory: true))
        let loadingStore = LoadingAnimationStore(defaults: defaults, directoryURL: tempRoot.appendingPathComponent("loader", isDirectory: true))
        let ambientStore = AmbientSoundStore(defaults: defaults, directoryURL: tempRoot.appendingPathComponent("ambient", isDirectory: true))
        let fontDir = tempRoot.appendingPathComponent("fonts", isDirectory: true)
        let manager = ThemeManager(
            defaults: defaults,
            storageDirectory: tempRoot.appendingPathComponent("packs", isDirectory: true),
            assetStore: assetStore
        )

        launchStore.isEnabled = false
        #expect(launchStore.customItems.isEmpty)
        #expect(loadingStore.customItems.isEmpty)
        #expect(ambientStore.customItems.isEmpty)
        #expect(CustomFontManager.listImportedFonts(defaults: defaults, directory: fontDir).isEmpty)

        // 1. Stage preview (SakuraStarryNight: bundled font + splash + loader + builtInAmbientID):
        // must NOT mutate launchStore.isEnabled prematurely
        let staged = try manager.stageImportArchiveBundle(
            from: archiveURL,
            launchStore: launchStore,
            loadingStore: loadingStore,
            ambientStore: ambientStore,
            fontDirectory: fontDir,
            fontDefaults: defaults
        )
        #expect(!launchStore.isEnabled, "Staging a .qtheme preview must not enable LaunchAnimationStore before commit")
        #expect(staged.hasBoundSplash)
        #expect(staged.newlyImportedSplashID != nil)
        #expect(staged.newlyImportedLoaderID != nil)
        #expect(staged.newlyImportedAmbientID == nil)
        #expect(ambientStore.boundSoundID(forThemePackID: staged.pack.id) == "builtin.ambient.nightRain")
        #expect(staged.newlyImportedFonts.count == 1)
        #expect(launchStore.customItems.count == 1)
        #expect(loadingStore.customItems.count == 1)
        #expect(ambientStore.customItems.isEmpty)
        #expect(CustomFontManager.listImportedFonts(defaults: defaults, directory: fontDir).count == 1)

        // 2. Discard preview: all newly imported attachments, bindings, assets, and fonts must be cleaned up
        manager.discardStagedImport(
            staged,
            launchStore: launchStore,
            loadingStore: loadingStore,
            ambientStore: ambientStore,
            fontDirectory: fontDir,
            fontDefaults: defaults
        )
        #expect(!launchStore.isEnabled)
        #expect(launchStore.customItems.isEmpty)
        #expect(loadingStore.customItems.isEmpty)
        #expect(ambientStore.customItems.isEmpty)
        #expect(launchStore.boundAnimationID(forThemePackID: staged.pack.id) == nil)
        #expect(loadingStore.boundAnimationID(forThemePackID: staged.pack.id) == nil)
        #expect(ambientStore.boundSoundID(forThemePackID: staged.pack.id) == nil)
        #expect(CustomFontManager.listImportedFonts(defaults: defaults, directory: fontDir).isEmpty)
        #expect(staged.newlyAddedAssets.allSatisfy { assetStore.fileURL(for: $0) == nil })

        // 2b. Stage & discard LittleCarpAdventure (bundles custom ambient/underwater_glimmer.wav):
        // custom ambient audio item must also be deleted on discard
        let stagedCarp = try manager.stageImportArchiveBundle(
            from: carpArchiveURL,
            launchStore: launchStore,
            loadingStore: loadingStore,
            ambientStore: ambientStore,
            fontDirectory: fontDir,
            fontDefaults: defaults
        )
        #expect(stagedCarp.newlyImportedAmbientID != nil)
        #expect(ambientStore.customItems.count == 1)
        manager.discardStagedImport(
            stagedCarp,
            launchStore: launchStore,
            loadingStore: loadingStore,
            ambientStore: ambientStore,
            fontDirectory: fontDir,
            fontDefaults: defaults
        )
        #expect(ambientStore.customItems.isEmpty)
        #expect(ambientStore.boundSoundID(forThemePackID: stagedCarp.pack.id) == nil)

        // 3. Pre-installed user font must NOT be deleted when discarding a staged .qtheme that bundles the same font
        let preInstalledFont = try CustomFontManager.importFont(
            from: bundledFontURL,
            directory: fontDir,
            defaults: defaults
        )
        let stagedWithPreInstalledFont = try manager.stageImportArchiveBundle(
            from: archiveURL,
            launchStore: launchStore,
            loadingStore: loadingStore,
            ambientStore: ambientStore,
            fontDirectory: fontDir,
            fontDefaults: defaults
        )
        #expect(stagedWithPreInstalledFont.newlyImportedFonts.isEmpty)
        manager.discardStagedImport(
            stagedWithPreInstalledFont,
            launchStore: launchStore,
            loadingStore: loadingStore,
            ambientStore: ambientStore,
            fontDirectory: fontDir,
            fontDefaults: defaults
        )
        let remainingFonts = CustomFontManager.listImportedFonts(defaults: defaults, directory: fontDir)
        #expect(remainingFonts.count == 1)
        #expect(remainingFonts.first?.postScriptName == preInstalledFont.postScriptName)

        // 4. Committing a staged .qtheme with a bound splash enables launchStore.isEnabled
        let stagedForCommit = try manager.stageImportArchiveBundle(
            from: archiveURL,
            launchStore: launchStore,
            loadingStore: loadingStore,
            ambientStore: ambientStore,
            fontDirectory: fontDir,
            fontDefaults: defaults
        )
        #expect(!launchStore.isEnabled)
        let committed = try manager.commitStagedImport(
            stagedForCommit,
            launchStore: launchStore,
            loadingStore: loadingStore,
            ambientStore: ambientStore,
            fontDirectory: fontDir,
            fontDefaults: defaults
        )
        #expect(launchStore.isEnabled)
        #expect(manager.activePackID == committed.id)
    }

    @Test("ThemePack.remappingAssetFilenames preserves blur-only/overlayOpacity-only tabWallpaperOverrides and AppSkinPalette exposes hasCustomCanvasBackdrop")
    func tabWallpaperOverridePreservationAndCustomCanvasBackdropFlags() {
        var pack = ThemePack(name: "画布与分页壁纸回归测试")
        pack.chrome.tabWallpaperOverrides["bookshelf"] = TabWallpaperOverride(
            blur: 14.0,
            overlayOpacity: nil
        )
        pack.chrome.tabWallpaperOverrides["aiCompanion"] = TabWallpaperOverride(
            blur: nil,
            overlayOpacity: 0.48
        )
        pack.chrome.tabWallpaperOverrides["empty"] = TabWallpaperOverride()

        let remapped = pack.remappingAssetFilenames { name, _ in name }
        #expect(remapped.chrome.tabWallpaperOverrides["bookshelf"]?.blur == 14.0)
        #expect(remapped.chrome.tabWallpaperOverrides["aiCompanion"]?.overlayOpacity == 0.48)
        #expect(remapped.chrome.tabWallpaperOverrides["empty"] == nil)

        // Clean pureGlass has neither custom wallpaper nor extra canvas backdrop
        let purePalette = AppSkinPalette.palette(for: .pureGlass, colorScheme: .light)
        #expect(!purePalette.hasCustomWallpaper)
        #expect(!purePalette.hasCustomCanvasBackdrop)

        // Landscape-only wallpaper sets hasCustomCanvasBackdrop = true
        var landscapePack = ThemePack(name: "仅横屏壁纸")
        landscapePack.chrome.landscapeBackgroundImageFilename = "ipad_landscape.jpg"
        let landscapePalette = AppSkinPalette.palette(for: landscapePack, colorScheme: .light)
        #expect(!landscapePalette.hasCustomWallpaper)
        #expect(landscapePalette.hasCustomCanvasBackdrop)

        // Wallpaper-less top canvas glow sets hasCustomCanvasBackdrop = true
        var glowPack = ThemePack(name: "顶部混色光晕")
        glowPack.chrome.canvasGlowIntensity = 0.45
        let glowPalette = AppSkinPalette.palette(for: glowPack, colorScheme: .dark)
        #expect(!glowPalette.hasCustomWallpaper)
        #expect(glowPalette.hasCustomCanvasBackdrop)

        // Per-tab wallpaper override on "aiCompanion" sets hasCustomCanvasBackdrop globally and hasCustomWallpaper on that tab
        var perTabPack = ThemePack(name: "伴读独立壁纸")
        perTabPack.chrome.tabWallpaperOverrides["aiCompanion"] = TabWallpaperOverride(
            lightImageFilename: "companion_light.jpg",
            blur: 10,
            overlayOpacity: 0.36
        )
        let globalPalette = AppSkinPalette.palette(for: perTabPack, colorScheme: .light)
        #expect(!globalPalette.hasCustomWallpaper)
        #expect(globalPalette.hasCustomCanvasBackdrop)

        let companionPalette = AppSkinPalette.palette(for: perTabPack, colorScheme: .light, tabKey: "aiCompanion")
        #expect(companionPalette.hasCustomWallpaper)
        #expect(companionPalette.hasCustomCanvasBackdrop)
        #expect(companionPalette.resolvedBackgroundImageFilename == "companion_light.jpg")
        #expect(abs(Double(companionPalette.backgroundBlur) - 10.0) < 0.01)
        #expect(abs(companionPalette.backgroundOverlayOpacity - 0.36) < 0.01)
    }
}
