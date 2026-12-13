import Foundation
import Testing
@testable import NovelReader

@Suite("小鲤鱼历险记主题包")
struct LittleCarpThemeArtifactTests {
    @Test @MainActor func qthemeImportsManifestAssetsAndCompanionMaterials() throws {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let archiveURL = repositoryRoot
            .appendingPathComponent("Themes/LittleCarpAdventure/小鲤鱼历险记.qtheme")
        let temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("little-carp-theme-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryRoot) }

        let suiteName = "test.little-carp-theme.\(UUID().uuidString)"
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
        #expect(imported.pack.name == "小鲤鱼历险记")
        #expect(!imported.pack.isBuiltIn)
        #expect(imported.pack.iconOverrides.count == ThemeIconSlot.allCases.count)
        #expect(imported.pack.referencedAssetFilenames.allSatisfy { assetStore.image(named: $0) != nil })
        #expect(imported.importedSplashName == "鲤跃龙门")
        #expect(imported.importedLoaderName == "泡泡巡游")
        #expect(imported.importedAmbientName != nil)
        #expect(imported.importedWidgetNames.contains("今日冒险日志"))
    }
}
