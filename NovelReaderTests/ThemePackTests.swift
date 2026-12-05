import Foundation
import Testing
import UIKit
@testable import NovelReader

struct ThemePackTests {
    @Test @MainActor func themeManagerDuplicatePersistExportAndImportRoundTrip() throws {
        let suiteName = "test.theme.manager.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ThemePackTests-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let manager = ThemeManager(defaults: defaults, storageDirectory: tempDir)
        #expect(manager.allPacks.count == 6)

        var custom = manager.duplicatePack(ThemePack.builtInPacks[0], name: "长安夜雨主题")
        custom.chrome.accentHex = "#2A6F5B"
        custom.chrome.cardCornerRadius = 14
        custom.chrome.cardOpacity = 0.85
        custom.chapterTitle.alignment = .center
        custom.chapterTitle.decoration = .doubleBookLine
        custom.commentStyle.bubbleStyle = .capsule
        custom.commentStyle.bubbleCornerRadius = 9
        custom.commentStyle.godCommentStyle = .classicBox
        manager.updatePack(custom)

        // Reload in a fresh ThemeManager instance to verify disk persistence
        let reloaded = ThemeManager(defaults: defaults, storageDirectory: tempDir)
        #expect(reloaded.customPacks.count == 1)
        #expect(reloaded.activePack.name == "长安夜雨主题")
        #expect(reloaded.activePack.chapterTitle.decoration == .doubleBookLine)
        #expect(reloaded.activePack.commentStyle.bubbleStyle == .capsule)

        let palette = reloaded.resolvedPalette(colorScheme: .light)
        #expect(palette.cardCornerRadius == 14)
        #expect(abs(palette.cardOpacity - 0.85) < 0.001)

        // JSON Export -> Import round-trip
        let exportedData = try reloaded.exportPackJSON(reloaded.activePack)
        let imported = try reloaded.importPackJSON(exportedData)
        #expect(imported.id != custom.id)
        #expect(imported.name == "长安夜雨主题")
        #expect(imported.commentStyle.godCommentStyle == .classicBox)
        #expect(reloaded.customPacks.count == 2)
    }

    @Test func paginatorAppliesCustomChapterTitleAndCommentBubbleStyles() {
        let titleStyle = ChapterTitleThemeConfig(
            alignment: .center,
            sizeDelta: 8,
            colorHex: "#8B2500",
            decoration: .cinnabarStamp,
            bottomSpacing: 24
        )
        let commentStyle = CommentStyleThemeConfig(
            bubbleStyle: .capsule,
            bubbleFillHex: "#FCE8E6",
            bubbleTextHex: "#B83D2B",
            bubbleBorderHex: "#B83D2B",
            bubbleCornerRadius: 8,
            godCommentStyle: .tintedCard
        )
        let config = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 18,
            lineSpacing: 8,
            paragraphSpacing: 12,
            horizontalMargin: 20,
            verticalInsetTop: 40,
            verticalInsetBottom: 40,
            theme: .paper,
            chapterTitleStyle: titleStyle,
            commentStyle: commentStyle
        )
        let bundle = MockCustomAPIProvider.comments(bookID: "mock-changan", chapterIndex: 0)
        let attr = TextPaginator.buildAttributedChapter(
            title: "第一章 朱雀街的灯笼",
            content: "第一段正文。\n第二段正文。\n第三段正文。",
            config: config,
            comments: bundle,
            showComments: true
        )

        #expect(attr.string.hasPrefix("▍ 第一章 朱雀街的灯笼"))

        var foundTitleMark = false
        var foundParagraphBubble = false
        var foundGodBubble = false
        attr.enumerateAttributes(in: NSRange(location: 0, length: attr.length)) { attrs, _, _ in
            if attrs[.novelChapterTitleLine] != nil { foundTitleMark = true }
            if let kind = attrs[.novelCommentBubbleKind] as? String {
                if kind == "paragraph" { foundParagraphBubble = true }
                if kind == "god" { foundGodBubble = true }
            }
        }
        #expect(foundTitleMark)
        #expect(foundParagraphBubble)
        #expect(foundGodBubble)
    }

    @Test func qthemeZIPArchiveBundlesAndRestoresWallpapersAndCustomPNGIcons() throws {
        let exportAssetsDir = FileManager.default.temporaryDirectory.appendingPathComponent("qtheme-src-\(UUID().uuidString)", isDirectory: true)
        let importAssetsDir = FileManager.default.temporaryDirectory.appendingPathComponent("qtheme-dst-\(UUID().uuidString)", isDirectory: true)
        let archiveOutDir = FileManager.default.temporaryDirectory.appendingPathComponent("qtheme-out-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: archiveOutDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: exportAssetsDir)
            try? FileManager.default.removeItem(at: importAssetsDir)
            try? FileManager.default.removeItem(at: archiveOutDir)
        }

        let srcStore = ThemeAssetStore(directoryURL: exportAssetsDir)
        let dstStore = ThemeAssetStore(directoryURL: importAssetsDir)

        // Generate tiny synthetic wallpaper & transparent PNG icon in memory
        let sampleImage = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { ctx in
            UIColor(red: 0.72, green: 0.24, blue: 0.17, alpha: 1).setFill()
            ctx.fill(CGRect(x: 8, y: 8, width: 48, height: 48))
        }
        let pngBytes = sampleImage.pngData()!
        let wallpaperFilename = try srcStore.saveImage(from: pngBytes)
        let iconFilename = try srcStore.saveIconImage(from: pngBytes)

        var pack = ThemePack(
            name: "山河手札包",
            baseSkin: .songInk
        )
        pack.chrome.backgroundImageFilename = wallpaperFilename
        pack.readerPaper.backgroundImageFilename = wallpaperFilename
        pack.iconOverrides[ThemeIconSlot.tabBookshelf.rawValue] = ThemeIconOverride(
            symbolName: nil,
            imageFilename: iconFilename,
            useOriginalColors: true
        )
        pack.iconOverrides[ThemeIconSlot.readerComments.rawValue] = ThemeIconOverride(
            symbolName: "quote.bubble.fill"
        )

        // Export to self-contained `.qtheme` ZIP archive
        let archiveURL = try ThemeArchiveService.exportArchive(
            pack: pack,
            assetStore: srcStore,
            outputDirectory: archiveOutDir
        )
        #expect(archiveURL.pathExtension == "qtheme")
        #expect(FileManager.default.fileExists(atPath: archiveURL.path))

        // Import into a completely clean destination ThemeAssetStore
        let restored = try ThemeArchiveService.importArchive(from: archiveURL, assetStore: dstStore)
        #expect(restored.name == "山河手札包")
        #expect(restored.baseSkin == .songInk)
        #expect(restored.chrome.backgroundImageFilename != nil)
        #expect(restored.readerPaper.backgroundImageFilename != nil)
        #expect(dstStore.image(named: restored.chrome.backgroundImageFilename) != nil)

        let restoredTabIcon = restored.iconOverrides[ThemeIconSlot.tabBookshelf.rawValue]
        #expect(restoredTabIcon?.useOriginalColors == true)
        #expect(dstStore.image(named: restoredTabIcon?.imageFilename) != nil)
        #expect(restored.iconOverrides[ThemeIconSlot.readerComments.rawValue]?.symbolName == "quote.bubble.fill")
    }

    @Test func dualModeContrastProtectionPreventsWhiteOnWhiteAndFixesButtonForeground() {
        var pack = ThemePack(name: "亮色护眼测试", baseSkin: .tactileBookcraft)
        pack.chrome.canvasTintHex = "#F8F4EA"
        pack.chrome.accentHex = "#F4E04D" // bright yellow accent

        let lightPalette = AppSkinPalette.palette(for: pack, colorScheme: .light)
        let darkPalette = AppSkinPalette.palette(for: pack, colorScheme: .dark)

        // Bright light canvas must automatically harmonize to a dark canvas in Dark Mode
        #expect(UIColor(darkPalette.canvasTop).isPerceivedDark)
        #expect(!UIColor(lightPalette.canvasTop).isPerceivedDark)

        // Bright yellow accent must pick dark text for primaryButtonFg instead of hardcoded .white
        #expect(UIColor(lightPalette.primaryButtonFg).isPerceivedDark)
    }

    @Test @MainActor func duplicateIsolatesAssetsAndDeletePrunesOrphans() throws {
        let suiteName = "test.theme.assets.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let packDir = FileManager.default.temporaryDirectory.appendingPathComponent("ThemePacks-\(UUID().uuidString)", isDirectory: true)
        let assetDir = FileManager.default.temporaryDirectory.appendingPathComponent("ThemeAssets-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: packDir)
            try? FileManager.default.removeItem(at: assetDir)
        }

        let store = ThemeAssetStore(directoryURL: assetDir)
        let manager = ThemeManager(defaults: defaults, storageDirectory: packDir, assetStore: store)

        let img = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 48)).image { ctx in
            UIColor(red: 0.2, green: 0.55, blue: 0.42, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
        }
        let origWallpaper = try store.saveImage(from: img.pngData()!)

        var original = manager.duplicatePack(ThemePack.builtInPacks[0], name: "原始主题")
        original.chrome.backgroundImageFilename = origWallpaper
        manager.updatePack(original)

        // Cloning must deep-copy the wallpaper file to a distinct filename
        let clone = manager.duplicatePack(original, name: "副本主题")
        let cloneWallpaper = clone.chrome.backgroundImageFilename
        #expect(cloneWallpaper != nil)
        #expect(cloneWallpaper != origWallpaper)
        #expect(store.image(named: cloneWallpaper) != nil)

        // Deleting clone must remove cloneWallpaper on disk while preserving origWallpaper
        manager.deletePack(clone.id)
        #expect(store.fileURL(for: cloneWallpaper) == nil)
        #expect(store.fileURL(for: origWallpaper) != nil)

        // Deleting original must prune origWallpaper too
        manager.deletePack(original.id)
        #expect(store.fileURL(for: origWallpaper) == nil)
    }

    @Test @MainActor func dayNightAutoSwitchAndClipboardShareCodeRoundTrip() throws {
        let suiteName = "test.theme.share.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let packDir = FileManager.default.temporaryDirectory.appendingPathComponent("ThemeShare-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: packDir)
        }

        let manager = ThemeManager(defaults: defaults, storageDirectory: packDir)
        manager.appearanceMode = .dark
        manager.autoSwitchDayNightPacks = true
        manager.dayPackID = "builtin.celadonBamboo"
        manager.nightPackID = "builtin.pineSmokeNight"

        #expect(manager.effectivePack(for: .light).id == "builtin.celadonBamboo")
        #expect(manager.effectivePack(for: .dark).id == "builtin.pineSmokeNight")

        // Share code export -> import round-trip with surrounding chat prose
        var custom = manager.duplicatePack(ThemePack.builtInPacks[3], name: "竹林听雨")
        custom.readerPaper.texture = .parchment
        custom.readerPaper.linkPaperColors = true
        custom.iconOverrides[ThemeIconSlot.tabBookshelf.rawValue] = ThemeIconOverride(symbolName: "book.closed.fill")
        manager.updatePack(custom)

        let code = try manager.exportShareCode(custom)
        #expect(code.hasPrefix(ThemeManager.shareCodePrefix))

        let imported = try manager.importShareCode("好友分享给你一套观页主题：\n\(code)\n快试试！")
        #expect(imported.name == "竹林听雨")
        #expect(imported.readerPaper.texture == .parchment)
        #expect(imported.readerPaper.linkPaperColors == true)
        #expect(imported.iconOverrides[ThemeIconSlot.tabBookshelf.rawValue]?.symbolName == "book.closed.fill")
    }

    @Test func wallpaperExtractionTexturesAndLegacyV1Decoding() throws {
        let sampleImg = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { ctx in
            UIColor(red: 0.16, green: 0.48, blue: 0.36, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        let extracted = ThemeColorExtractor.extractPalette(from: sampleImg)
        #expect(extracted != nil)
        #expect(UIColor(hexString: extracted!.darkCanvasHex)?.isPerceivedDark == true)
        #expect(UIColor(hexString: extracted!.lightCanvasHex)?.isPerceivedDark == false)

        for texture in ReaderPaperTexture.allCases where texture != .none {
            #expect(PaperTextureRenderer.shared.tileImage(for: texture, isDark: false) != nil)
            #expect(PaperTextureRenderer.shared.tileImage(for: texture, isDark: true) != nil)
        }

        // Legacy v1 JSON (missing darkAccentHex, darkCanvasTintHex, texture, linkPaperColors) must still decode cleanly
        let legacyJSON = """
        {
          "id": "legacy-1",
          "version": 1,
          "name": "旧版主题",
          "tagline": "v1",
          "isBuiltIn": false,
          "baseSkin": "songInk",
          "chrome": {
            "accentHex": "#2A6F5B",
            "backgroundBlur": 4,
            "backgroundOverlayOpacity": 0.65,
            "cardCornerRadius": 16,
            "cardOpacity": 0.95
          },
          "readerPaper": {
            "backgroundOverlayOpacity": 0.7
          },
          "chapterTitle": {
            "alignment": "center",
            "sizeDelta": 4,
            "decoration": "none",
            "bottomSpacing": 18
          },
          "commentStyle": {
            "bubbleStyle": "brackets",
            "bubbleCornerRadius": 7,
            "godCommentStyle": "accentBar"
          },
          "iconOverrides": {}
        }
        """
        let decoded = try JSONDecoder().decode(ThemePack.self, from: Data(legacyJSON.utf8))
        #expect(decoded.name == "旧版主题")
        #expect(decoded.readerPaper.texture == .none)
        #expect(decoded.readerPaper.linkPaperColors == false)
        #expect(decoded.chrome.darkAccentHex == nil)
    }
}
