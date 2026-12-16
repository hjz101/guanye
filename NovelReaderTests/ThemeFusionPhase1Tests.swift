import Foundation
import UIKit
import XCTest
import ZIPFoundation
@testable import NovelReader

final class ThemeFusionPhase1Tests: XCTestCase {

    private func makeTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ThemeFusionPhase1Tests_\(label)_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeTinyPNGData(color: UIColor = .systemBlue) -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24))
        return renderer.pngData { ctx in
            color.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        }
    }

    // MARK: - Nine-Slice Insets & Config

    func testNineSliceCapInsetsClampingEdgeCases() {
        let normal = CardNineSliceInsets(top: 10, left: 12, bottom: 14, right: 16)
        let normalCaps = normal.clampedCapInsets(for: CGSize(width: 100, height: 100))
        XCTAssertEqual(normalCaps.top, 10, accuracy: 0.01)
        XCTAssertEqual(normalCaps.left, 12, accuracy: 0.01)
        XCTAssertEqual(normalCaps.bottom, 14, accuracy: 0.01)
        XCTAssertEqual(normalCaps.right, 16, accuracy: 0.01)

        // Oversized insets must leave at least 1x1 pt stretchable center
        let huge = CardNineSliceInsets(top: 80, left: 90, bottom: 80, right: 90)
        let clamped = huge.clampedCapInsets(for: CGSize(width: 40, height: 30))
        XCTAssertLessThanOrEqual(clamped.top + clamped.bottom, 29.001)
        XCTAssertLessThanOrEqual(clamped.left + clamped.right, 39.001)

        // Zero size returns .zero safely
        let zeroCaps = normal.clampedCapInsets(for: .zero)
        XCTAssertEqual(zeroCaps, .zero)
    }

    func testNineSliceConfigResolutionAndLegacyCompatibility() throws {
        let cfg = CardNineSliceConfig(
            isEnabled: true,
            lightImageFilename: "light9.png",
            darkImageFilename: "dark9.png",
            mode: .nineSlice,
            sliceInsets: CardNineSliceInsets(top: 16, left: 16, bottom: 16, right: 16),
            opacity: 0.85
        )
        XCTAssertEqual(cfg.resolvedImageFilename(isDark: false), "light9.png")
        XCTAssertEqual(cfg.resolvedImageFilename(isDark: true), "dark9.png")
        XCTAssertTrue(cfg.hasAnyImage)

        let lightOnly = CardNineSliceConfig(isEnabled: true, lightImageFilename: "light9.png")
        XCTAssertEqual(lightOnly.resolvedImageFilename(isDark: true), "light9.png")

        // Legacy SettingsCardThemeConfig JSON without nineSlice decodes cleanly
        let legacyJSON = #"{"iconBadgeStyle":"tintedRounded","cardOpacity":0.95}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(SettingsCardThemeConfig.self, from: legacyJSON)
        XCTAssertNil(decoded.nineSlice)
        XCTAssertEqual(decoded.cardOpacity, 0.95, accuracy: 0.001)
    }

    // MARK: - Default Cover Pool & Determinism

    func testDefaultCoverPoolDeterministicHashAndFallback() throws {
        var chrome = ChromeThemeConfig.default
        XCTAssertNil(chrome.resolvedDefaultCoverFilename(forBookKey: "book-1", isDark: false))

        chrome.defaultCoverLightFilenames = ["c1.png", "c2.png", "c3.png"]
        chrome.defaultCoverDarkFilenames = ["d1.png", "d2.png"]

        let first = chrome.resolvedDefaultCoverFilename(forBookKey: "book-alpha", isDark: false)
        let second = chrome.resolvedDefaultCoverFilename(forBookKey: "book-alpha", isDark: false)
        XCTAssertNotNil(first)
        XCTAssertEqual(first, second, "Same bookKey must map deterministically to the same cover")
        XCTAssertTrue(chrome.defaultCoverLightFilenames.contains(first!))

        let darkPick = chrome.resolvedDefaultCoverFilename(forBookKey: "book-alpha", isDark: true)
        XCTAssertNotNil(darkPick)
        XCTAssertTrue(chrome.defaultCoverDarkFilenames.contains(darkPick!))

        // Dark mode falls back to light pool if dark pool is empty
        chrome.defaultCoverDarkFilenames = []
        let fallbackPick = chrome.resolvedDefaultCoverFilename(forBookKey: "book-alpha", isDark: true)
        XCTAssertEqual(fallbackPick, first)

        // Legacy ChromeThemeConfig JSON without cover pool fields decodes with empty defaults
        let legacyJSON = #"{"cardCornerRadius":18}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(ChromeThemeConfig.self, from: legacyJSON)
        XCTAssertTrue(decoded.defaultCoverLightFilenames.isEmpty)
        XCTAssertTrue(decoded.defaultCoverDarkFilenames.isEmpty)
        XCTAssertFalse(decoded.forceDefaultCover)
    }

    // MARK: - ThemePack Asset References & Remapping

    func testThemePackAssetReferencesIncludeNineSliceAndCoverPools() {
        var pack = ThemePack.minimalDefault
        pack.chrome.settingsCard.nineSlice = CardNineSliceConfig(
            isEnabled: true,
            lightImageFilename: "ns_light.png",
            darkImageFilename: "ns_dark.png"
        )
        pack.chrome.defaultCoverLightFilenames = ["cov_l1.png", "cov_l2.png"]
        pack.chrome.defaultCoverDarkFilenames = ["cov_d1.png"]

        let refs = pack.assetReferences
        XCTAssertTrue(refs.contains("ns_light.png"))
        XCTAssertTrue(refs.contains("ns_dark.png"))
        XCTAssertTrue(refs.contains("cov_l1.png"))
        XCTAssertTrue(refs.contains("cov_l2.png"))
        XCTAssertTrue(refs.contains("cov_d1.png"))

        let remapped = pack.remappingAssetFilenames { name, _ in
            guard let name else { return nil }
            return "mapped_\(name)"
        }
        XCTAssertEqual(remapped.chrome.settingsCard.nineSlice?.lightImageFilename, "mapped_ns_light.png")
        XCTAssertEqual(remapped.chrome.settingsCard.nineSlice?.darkImageFilename, "mapped_ns_dark.png")
        XCTAssertEqual(remapped.chrome.defaultCoverLightFilenames, ["mapped_cov_l1.png", "mapped_cov_l2.png"])
        XCTAssertEqual(remapped.chrome.defaultCoverDarkFilenames, ["mapped_cov_d1.png"])
    }

    // MARK: - External Import Adapter (.red / .qitheme / .qipreset)

    func testNormalizeHexColor() {
        XCTAssertEqual(ExternalThemeImportAdapter.normalizeHexColor("#FF336699"), "#336699")
        XCTAssertEqual(ExternalThemeImportAdapter.normalizeHexColor("336699"), "#336699")
        XCTAssertEqual(ExternalThemeImportAdapter.normalizeHexColor("#abc"), "#AABBCC")
        XCTAssertNil(ExternalThemeImportAdapter.normalizeHexColor("not-a-color"))
    }

    @MainActor
    func testImportRedArchiveFormat() throws {
        let dir = try makeTempDir("red")
        defer { try? FileManager.default.removeItem(at: dir) }

        let assetDir = dir.appendingPathComponent("asset_store", isDirectory: true)
        let assetStore = ThemeAssetStore(directoryURL: assetDir)

        // Build inner ZIP directory matching .red layout
        let staging = dir.appendingPathComponent("red_staging", isDirectory: true)
        let lightDir = staging.appendingPathComponent("light", isDirectory: true)
        let coverDir = staging.appendingPathComponent("cover_gallery/set1", isDirectory: true)
        let navDir = staging.appendingPathComponent("navbar_pack/nav1", isDirectory: true)
        try FileManager.default.createDirectory(at: lightDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: coverDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: navDir, withIntermediateDirectories: true)

        let redThemeJSON = """
        {
          "name": "松烟墨韵",
          "light": {
            "primaryColor": "#FF3B6E5C",
            "backgroundColor": "#FFF4EFE6",
            "cardColor": "#FFFAF7F2",
            "foregroundColor": "#FF2A241E",
            "coverGalleryId": "set1",
            "navbarPackId": "nav1"
          },
          "dark": {
            "primaryColor": "#FF6BB59C",
            "backgroundColor": "#FF161A18"
          }
        }
        """
        try redThemeJSON.data(using: .utf8)!.write(to: staging.appendingPathComponent("theme.json"))
        let png = makeTinyPNGData()
        try png.write(to: lightDir.appendingPathComponent("theme_bg.img"))
        try png.write(to: coverDir.appendingPathComponent("cover1.png"))
        try png.write(to: navDir.appendingPathComponent("bookshelf_normal.png"))

        let innerZip = dir.appendingPathComponent("inner.zip")
        try FileManager.default.zipItem(at: staging, to: innerZip, shouldKeepParent: false)

        // Prepend RED\x04 magic bytes
        var redBytes = Data([0x52, 0x45, 0x44, 0x04])
        redBytes.append(try Data(contentsOf: innerZip))
        let redFile = dir.appendingPathComponent("sample.red")
        try redBytes.write(to: redFile)

        XCTAssertTrue(ExternalThemeImportAdapter.isRedThemeFile(redFile))

        let result = try ThemeArchiveService.importArchiveBundle(from: redFile, assetStore: assetStore)
        XCTAssertEqual(result.pack.name, "松烟墨韵")
        XCTAssertEqual(result.pack.chrome.accentHex, "#3B6E5C")
        XCTAssertEqual(result.pack.chrome.canvasTintHex, "#F4EFE6")
        XCTAssertEqual(result.pack.chrome.darkAccentHex, "#6BB59C")
        XCTAssertNotNil(result.pack.chrome.backgroundImageFilename)
        XCTAssertEqual(result.pack.chrome.defaultCoverLightFilenames.count, 1)
        XCTAssertNotNil(result.pack.iconOverrides[ThemeIconSlot.tabBookshelf.rawValue]?.imageFilename)
    }

    @MainActor
    func testImportLeaflowQithemeArchive() throws {
        let dir = try makeTempDir("qitheme")
        defer { try? FileManager.default.removeItem(at: dir) }

        let assetStore = ThemeAssetStore(directoryURL: dir.appendingPathComponent("asset_store", isDirectory: true))
        let staging = dir.appendingPathComponent("leaflow_staging", isDirectory: true)
        let assetsSubdir = staging.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assetsSubdir, withIntermediateDirectories: true)

        let manifestJSON = """
        {
          "name": "青瓷微雨",
          "accentColorHex": "#4A7C7E",
          "darkAccentColorHex": "#76B2B4",
          "defaultBackground": {
            "lightPrimaryColorHex": "#F2F5F4",
            "darkPrimaryColorHex": "#121818",
            "backgroundImageFile": "assets/bg_light.png"
          },
          "cardBackground": {
            "isEnabled": true,
            "backgroundImageFile": "assets/card9.png",
            "lightImageMode": "nineSlice",
            "lightLayout": {
              "sliceInsets": { "top": 14, "left": 14, "bottom": 14, "right": 14 },
              "opacity": 0.9
            }
          }
        }
        """
        try manifestJSON.data(using: .utf8)!.write(to: staging.appendingPathComponent("manifest.json"))
        let png = makeTinyPNGData()
        try png.write(to: assetsSubdir.appendingPathComponent("bg_light.png"))
        try png.write(to: assetsSubdir.appendingPathComponent("card9.png"))

        let qithemeURL = dir.appendingPathComponent("qingci.qitheme")
        try FileManager.default.zipItem(at: staging, to: qithemeURL, shouldKeepParent: false)

        let result = try ThemeArchiveService.importArchiveBundle(from: qithemeURL, assetStore: assetStore)
        XCTAssertEqual(result.pack.name, "青瓷微雨")
        XCTAssertEqual(result.pack.chrome.accentHex, "#4A7C7E")
        XCTAssertEqual(result.pack.chrome.darkAccentHex, "#76B2B4")
        XCTAssertNotNil(result.pack.chrome.backgroundImageFilename)
        XCTAssertEqual(result.pack.chrome.settingsCard.nineSlice?.isEnabled, true)
        XCTAssertNotNil(result.pack.chrome.settingsCard.nineSlice?.lightImageFilename)
    }

    @MainActor
    func testImportLeaflowQipresetArchive() throws {
        let dir = try makeTempDir("qipreset")
        defer { try? FileManager.default.removeItem(at: dir) }

        let assetStore = ThemeAssetStore(directoryURL: dir.appendingPathComponent("asset_store", isDirectory: true))
        let staging = dir.appendingPathComponent("preset_staging", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

        let manifestJSON = """
        {
          "formatVersion": 1,
          "preset": {
            "name": "护眼纸感排版",
            "fontSize": 21,
            "lineSpacing": 12,
            "paragraphSpacing": 16,
            "leftPageMargin": 26,
            "rightPageMargin": 26,
            "textIndent": 2,
            "backgroundColorHex": "#F5EEDB",
            "textColorHex": "#2E261E",
            "isDark": false
          }
        }
        """
        try manifestJSON.data(using: .utf8)!.write(to: staging.appendingPathComponent("manifest.json"))

        let qipresetURL = dir.appendingPathComponent("paper.qipreset")
        try FileManager.default.zipItem(at: staging, to: qipresetURL, shouldKeepParent: false)

        let result = try ThemeArchiveService.importArchiveBundle(from: qipresetURL, assetStore: assetStore)
        XCTAssertEqual(result.pack.name, "护眼纸感排版")
        XCTAssertEqual(result.pack.typographyPreset?.fontSize ?? 0, 21, accuracy: 0.01)
        XCTAssertEqual(result.pack.typographyPreset?.lineSpacing ?? 0, 12, accuracy: 0.01)
        XCTAssertEqual(result.pack.typographyPreset?.horizontalMargin ?? 0, 26, accuracy: 0.01)
        XCTAssertEqual(result.pack.readerPaper.lightBackgroundHex, "#F5EEDB")
        XCTAssertEqual(result.pack.readerPaper.lightTextHex, "#2E261E")
    }
}
