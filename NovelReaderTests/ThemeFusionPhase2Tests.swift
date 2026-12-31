import Foundation
import UIKit
import XCTest
@testable import NovelReader

final class ThemeFusionPhase2Tests: XCTestCase {

    private func makeTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ThemeFusionPhase2Tests_\(label)_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeTinyPNGData(color: UIColor = .systemTeal) -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24))
        return renderer.pngData { ctx in
            color.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        }
    }

    // MARK: - Typography Switch Guard

    @MainActor
    func testApplyThemeTypographyOnSwitchDefaultFalseAndRespectsToggle() {
        let suiteName = "ThemeFusionPhase2Tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = ReaderSettingsStore(defaults: defaults)
        XCTAssertFalse(store.applyThemeTypographyOnSwitch, "Default must protect user typography")

        let initialSize = store.fontSize
        let preset = ThemeTypographyPreset(fontSize: 26, lineSpacing: 16, paragraphSpacing: 20)

        // When false, applyTypographyPresetIfAllowed must NOT overwrite user font size
        store.applyTypographyPresetIfAllowed(preset)
        XCTAssertEqual(store.fontSize, initialSize, accuracy: 0.01)

        // When enabled, applyTypographyPresetIfAllowed applies the preset
        store.applyThemeTypographyOnSwitch = true
        store.applyTypographyPresetIfAllowed(preset)
        XCTAssertEqual(store.fontSize, 26, accuracy: 0.01)
        XCTAssertEqual(store.lineSpacing, 16, accuracy: 0.01)
    }

    // MARK: - .qipreset Standalone Export & Round-Trip Import

    @MainActor
    func testExportAndReimportTypographyPresetQipreset() throws {
        let dir = try makeTempDir("qipreset_rt")
        defer { try? FileManager.default.removeItem(at: dir) }

        let assetStore = ThemeAssetStore(directoryURL: dir.appendingPathComponent("assets", isDirectory: true))
        let bgFilename = try assetStore.saveImage(from: makeTinyPNGData())

        let typography = ThemeTypographyPreset(
            fontFamily: .songti,
            fontSize: 22,
            lineSpacing: 13,
            paragraphSpacing: 18,
            horizontalMargin: 28,
            leftMargin: 28,
            rightMargin: 28,
            firstLineIndentEnabled: true,
            letterSpacing: 0.6,
            verticalMarginTop: 18,
            verticalMarginBottom: 18,
            textAlignment: .leading
        )
        let paper = ReaderPaperThemeConfig(
            backgroundImageFilename: bgFilename,
            linkPaperColors: true,
            lightBackgroundHex: "#F4ECD8",
            lightTextHex: "#2B241C"
        )

        let exportedURL = try ThemeArchiveService.exportTypographyPreset(
            name: "古籍长读",
            typography: typography,
            readerPaper: paper,
            isDark: false,
            assetStore: assetStore,
            outputDirectory: dir
        )
        XCTAssertEqual(exportedURL.pathExtension.lowercased(), "qipreset")

        let importStore = ThemeAssetStore(directoryURL: dir.appendingPathComponent("import_assets", isDirectory: true))
        let result = try ThemeArchiveService.importArchiveBundle(from: exportedURL, assetStore: importStore)
        XCTAssertEqual(result.pack.name, "古籍长读")
        XCTAssertEqual(result.pack.typographyPreset?.fontSize ?? 0, 22, accuracy: 0.01)
        XCTAssertEqual(result.pack.typographyPreset?.lineSpacing ?? 0, 13, accuracy: 0.01)
        XCTAssertEqual(result.pack.typographyPreset?.textAlignment, .leading)
        XCTAssertEqual(result.pack.readerPaper.lightBackgroundHex, "#F4ECD8")
        XCTAssertEqual(result.pack.readerPaper.lightTextHex, "#2B241C")
        XCTAssertNotNil(result.pack.readerPaper.backgroundImageFilename)
    }

    // MARK: - Per-Tab Wallpaper Overrides

    func testTabWallpaperOverridesAndAssetTracking() throws {
        var pack = ThemePack(name: "分页壁纸测试")
        pack.chrome.backgroundImageFilename = "global_light.png"
        pack.chrome.darkBackgroundImageFilename = "global_dark.png"
        pack.chrome.tabWallpaperOverrides["bookshelf"] = TabWallpaperOverride(
            lightImageFilename: "shelf_light.png",
            darkImageFilename: "shelf_dark.png",
            blur: 8,
            overlayOpacity: 0.4
        )
        pack.chrome.tabWallpaperOverrides["discover"] = TabWallpaperOverride(
            lightImageFilename: "disc_light.png"
        )

        let shelfLight = pack.chrome.resolvedBackgroundImage(forTabKey: "bookshelf", isDark: false)
        XCTAssertEqual(shelfLight.filename, "shelf_light.png")
        XCTAssertEqual(shelfLight.blur, 8, accuracy: 0.01)
        XCTAssertEqual(shelfLight.overlayOpacity, 0.4, accuracy: 0.01)

        let shelfDark = pack.chrome.resolvedBackgroundImage(forTabKey: "bookshelf", isDark: true)
        XCTAssertEqual(shelfDark.filename, "shelf_dark.png")

        // Discover has light only -> dark mode falls back to its light override
        let discDark = pack.chrome.resolvedBackgroundImage(forTabKey: "discover", isDark: true)
        XCTAssertEqual(discDark.filename, "disc_light.png")

        // Unconfigured tab falls back to global wallpaper
        let settingsDark = pack.chrome.resolvedBackgroundImage(forTabKey: "settings", isDark: true)
        XCTAssertEqual(settingsDark.filename, "global_dark.png")

        // Asset references & remapping include tab wallpapers
        let refs = pack.referencedAssetFilenames
        XCTAssertTrue(refs.contains("shelf_light.png"))
        XCTAssertTrue(refs.contains("shelf_dark.png"))
        XCTAssertTrue(refs.contains("disc_light.png"))

        let remapped = pack.remappingAssetFilenames { name, _ in "r_\(name)" }
        XCTAssertEqual(remapped.chrome.tabWallpaperOverrides["bookshelf"]?.lightImageFilename, "r_shelf_light.png")
        XCTAssertEqual(remapped.chrome.tabWallpaperOverrides["bookshelf"]?.darkImageFilename, "r_shelf_dark.png")
    }

    // MARK: - 4-State Bottom Tab Icon Fallback

    func testFourStateTabIconFallbackChainAndRemapping() throws {
        let full = ThemeIconOverride(
            imageFilename: "normal.png",
            selectedImageFilename: "selected.png",
            darkImageFilename: "dark.png",
            darkSelectedImageFilename: "dark_selected.png",
            useOriginalColors: true
        )
        XCTAssertEqual(full.resolvedImageFilename(isDark: false, isSelected: false), "normal.png")
        XCTAssertEqual(full.resolvedImageFilename(isDark: false, isSelected: true), "selected.png")
        XCTAssertEqual(full.resolvedImageFilename(isDark: true, isSelected: false), "dark.png")
        XCTAssertEqual(full.resolvedImageFilename(isDark: true, isSelected: true), "dark_selected.png")

        // Fallback chain: darkSelected -> dark -> selected -> normal
        let noDarkSelected = ThemeIconOverride(
            imageFilename: "normal.png",
            selectedImageFilename: "selected.png",
            darkImageFilename: "dark.png"
        )
        XCTAssertEqual(noDarkSelected.resolvedImageFilename(isDark: true, isSelected: true), "dark.png")

        let normalAndSelected = ThemeIconOverride(
            imageFilename: "normal.png",
            selectedImageFilename: "selected.png"
        )
        XCTAssertEqual(normalAndSelected.resolvedImageFilename(isDark: true, isSelected: true), "selected.png")
        XCTAssertEqual(normalAndSelected.resolvedImageFilename(isDark: true, isSelected: false), "normal.png")

        // Asset references & remapping preserve all 4 icon files
        var pack = ThemePack(name: "四态图标测试")
        pack.iconOverrides[ThemeIconSlot.tabBookshelf.rawValue] = full
        let refs = pack.referencedAssetFilenames
        XCTAssertEqual(refs, Set(["normal.png", "selected.png", "dark.png", "dark_selected.png"]))

        let remapped = pack.remappingAssetFilenames { name, _ in "m_\(name)" }
        let mappedOv = remapped.iconOverrides[ThemeIconSlot.tabBookshelf.rawValue]
        XCTAssertEqual(mappedOv?.imageFilename, "m_normal.png")
        XCTAssertEqual(mappedOv?.selectedImageFilename, "m_selected.png")
        XCTAssertEqual(mappedOv?.darkImageFilename, "m_dark.png")
        XCTAssertEqual(mappedOv?.darkSelectedImageFilename, "m_dark_selected.png")

        // Slot-keyed dictionary lookup (as used in WebDAV theme restore fallback) must keep all 4 variants distinct
        let existingBySlot = Dictionary(
            uniqueKeysWithValues: pack.assetReferences.map { ($0.slot, $0.filename) }
        )
        XCTAssertEqual(existingBySlot.count, 4)

        var incomingMissingFiles = ThemePack(id: pack.id, name: "云端恢复测试")
        incomingMissingFiles.iconOverrides[ThemeIconSlot.tabBookshelf.rawValue] = ThemeIconOverride(
            imageFilename: "missing_normal.png",
            selectedImageFilename: "missing_selected.png",
            darkImageFilename: "missing_dark.png",
            darkSelectedImageFilename: "missing_dark_selected.png",
            useOriginalColors: true
        )
        let fallbackPack = incomingMissingFiles.remappingAssetFilenames(pruneEmptyIconOverrides: true) { _, slot in
            existingBySlot[slot]
        }
        let fallbackOv = fallbackPack.iconOverrides[ThemeIconSlot.tabBookshelf.rawValue]
        XCTAssertEqual(fallbackOv?.imageFilename, "normal.png")
        XCTAssertEqual(fallbackOv?.selectedImageFilename, "selected.png")
        XCTAssertEqual(fallbackOv?.darkImageFilename, "dark.png")
        XCTAssertEqual(fallbackOv?.darkSelectedImageFilename, "dark_selected.png")
    }
}
