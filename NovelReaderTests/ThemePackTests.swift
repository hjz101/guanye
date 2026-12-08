import Foundation
import SwiftData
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
        #expect(manager.allPacks.count == 8)

        var custom = try manager.duplicatePack(ThemePack.builtInPacks[0], name: "长安夜雨主题")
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

    @Test @MainActor func exportArchiveUsesUniqueNamesAndCleanupRemovesOnlyItsOwnFile() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("ThemePackArchiveTests-\(UUID().uuidString)", isDirectory: true)
        let customDir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ThemePackArchiveTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: customDir, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: tempDir)
            try? fm.removeItem(at: customDir)
        }

        let pack = ThemePack.builtInPacks[0]
        let first = try ThemeArchiveService.exportArchive(pack: pack, outputDirectory: tempDir)
        let second = try ThemeArchiveService.exportArchive(pack: pack, outputDirectory: tempDir)
        let keptElsewhere = try ThemeArchiveService.exportArchive(pack: pack, outputDirectory: customDir)
        #expect(first != second)
        #expect(FileManager.default.fileExists(atPath: first.path))
        #expect(FileManager.default.fileExists(atPath: second.path))

        ThemeArchiveService.cleanupExportedArchive(at: first)
        #expect(!FileManager.default.fileExists(atPath: first.path))
        #expect(FileManager.default.fileExists(atPath: second.path))

        // Caller-supplied output directories outside temporaryDirectory are not touched.
        ThemeArchiveService.cleanupExportedArchive(at: keptElsewhere)
        #expect(FileManager.default.fileExists(atPath: keptElsewhere.path))
    }

    @Test func malformedThemeJSONFallsBackWithoutLosingPack() throws {
        let json = """
        {
          "id": "malformed-test",
          "name": "外部主题",
          "baseSkin": "futureSkin",
          "chrome": {
            "cardCornerRadius": 1e300,
            "backgroundBlur": 1e300,
            "shelfPlankStyle": "futurePlank"
          },
          "readerPaper": { "backgroundBlur": 1e300, "texture": "futureTexture" },
          "chapterTitle": { "alignment": "futureAlignment" },
          "commentStyle": { "bubbleStyle": "futureBubble" }
        }
        """
        let pack = try JSONDecoder().decode(ThemePack.self, from: Data(json.utf8))
        #expect(pack.name == "外部主题")
        #expect(pack.baseSkin == .tactileBookcraft)
        #expect(pack.chrome.cardCornerRadius <= 100)
        #expect(pack.chrome.backgroundBlur <= 100)
        #expect(pack.readerPaper.backgroundBlur <= 100)
        #expect(pack.readerPaper.texture == .none)
        #expect(pack.chapterTitle.alignment == .left)
        #expect(pack.commentStyle.bubbleStyle == .brackets)

        // The old settings persistence path used try? on an array; this must still decode.
        let list = try JSONDecoder().decode([ThemePack].self, from: Data(("[" + json + "]").utf8))
        #expect(list.count == 1)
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

        var original = try manager.duplicatePack(ThemePack.builtInPacks[0], name: "原始主题")
        original.chrome.backgroundImageFilename = origWallpaper
        manager.updatePack(original)

        // Cloning must deep-copy the wallpaper file to a distinct filename
        let clone = try manager.duplicatePack(original, name: "副本主题")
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
        var custom = try manager.duplicatePack(ThemePack.builtInPacks[3], name: "竹林听雨")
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
        #expect(decoded.chrome.shelfPlankStyle == .warmWood)
        #expect(decoded.chrome.dockStyle == .frostedCapsule)
        #expect(decoded.headerFooter.headerLeft == .chapterTitle)
        #expect(decoded.commentStyle.minHotCommentCount == 1)
    }

    @Test @MainActor func advancedThemePackFeaturesScheduleTitleSplitDialogueAndHotThreshold() throws {
        // 1. Chapter heading splitting
        let s1 = ChapterTitleThemeConfig.splitHeading("第十二章 灰雾之上")
        #expect(s1.kicker == "第十二章")
        #expect(s1.mainTitle == "灰雾之上")

        let s2 = ChapterTitleThemeConfig.splitHeading("第3回：风起长安")
        #expect(s2.kicker == "第3回")
        #expect(s2.mainTitle == "风起长安")

        let s3 = ChapterTitleThemeConfig.splitHeading("序章")
        #expect(s3.kicker == nil)
        #expect(s3.mainTitle == "序章")

        // 2. Dual day/night reader wallpaper resolution
        let paper = ReaderPaperThemeConfig(
            backgroundImageFilename: "day.jpg",
            darkBackgroundImageFilename: "night.jpg",
            backgroundBlur: 8,
            backgroundTileMode: true
        )
        #expect(paper.resolvedBackgroundImageFilename(isDark: false) == "day.jpg")
        #expect(paper.resolvedBackgroundImageFilename(isDark: true) == "night.jpg")

        // 3. Scheduled overnight Day/Night window (22:00 -> 07:00)
        let suiteName = "test.theme.schedule.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let packDir = FileManager.default.temporaryDirectory.appendingPathComponent("ThemeSched-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: packDir)
        }

        let manager = ThemeManager(defaults: defaults, storageDirectory: packDir)
        manager.autoSwitchDayNightPacks = true
        manager.useScheduledDayNight = true
        manager.dayPackID = "builtin.celadonBamboo"
        manager.nightPackID = "builtin.pineSmokeNight"
        manager.nightStartMinutes = 22 * 60
        manager.nightEndMinutes = 7 * 60

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let lateNight = cal.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 23, minute: 30))!
        let earlyMorning = cal.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 6, minute: 15))!
        let noon = cal.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 12, minute: 0))!
        #expect(manager.isScheduledNight(at: lateNight, calendar: cal) == true)
        #expect(manager.isScheduledNight(at: earlyMorning, calendar: cal) == true)
        #expect(manager.isScheduledNight(at: noon, calendar: cal) == false)

        // 4. Dialogue regex & hot-comment threshold in TextPaginator
        let dialogueText = "他低声说：“长安夜雨来了。”随后「轻轻推开门」。"
        #expect(TextPaginator.dialogueRanges(in: dialogueText).count == 2)

        let cfg = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 19,
            lineSpacing: 10,
            paragraphSpacing: 14,
            horizontalMargin: 20,
            verticalInsetTop: 52,
            verticalInsetBottom: 44,
            theme: .paper,
            chapterTitleStyle: ChapterTitleThemeConfig(splitChapterNumber: true, dropCapEnabled: true),
            commentStyle: CommentStyleThemeConfig(bubbleShowIcon: true, minHotCommentCount: 10),
            dialogueColorHex: "#B85D34"
        )
        let bundle = ChapterCommentsBundle(
            anchors: [
                CommentAnchor(id: "p0", paragraphIndex: 0, kind: .paragraph, count: 3),
                CommentAnchor(id: "p1", paragraphIndex: 1, kind: .paragraph, count: 15)
            ]
        )
        let rendered = TextPaginator.buildAttributedChapter(
            title: "第十二章 灰雾之上",
            content: "第一段正文内容。\n第二段正文内容。",
            config: cfg,
            comments: bundle,
            showComments: true
        ).string
        #expect(rendered.contains("第十二章\n灰雾之上"))
        #expect(!rendered.contains("✦3"))
        #expect(rendered.contains("✦15"))

        // 5. Round-trip share code with new headerFooter, shelfPlankStyle, dockStyle, typographyPreset
        var custom = try manager.duplicatePack(ThemePack.builtInPacks[0], name: "全局精装")
        custom.chrome.shelfPlankStyle = .frostedGlass
        custom.chrome.dockStyle = .compactIcons
        custom.headerFooter = ReaderHeaderFooterConfig(
            headerLeft: .bookTitle,
            headerCenter: .none,
            headerRight: .chapterTitle,
            footerLeft: .progressPercent,
            footerCenter: .time,
            footerRight: .pageNumber,
            fontSize: 12.5,
            opacity: 0.7,
            showHeaderDivider: true
        )
        custom.typographyPreset = ThemeTypographyPreset(fontFamily: .kaiti, fontSize: 21, lineSpacing: 12, paragraphSpacing: 16, horizontalMargin: 24, firstLineIndentEnabled: true)
        manager.updatePack(custom)

        let code = try manager.exportShareCode(custom)
        let imported = try manager.importShareCode(code)
        #expect(imported.chrome.shelfPlankStyle == .frostedGlass)
        #expect(imported.chrome.dockStyle == .compactIcons)
        #expect(imported.headerFooter.headerLeft == .bookTitle)
        #expect(imported.headerFooter.showHeaderDivider == true)
        #expect(imported.typographyPreset?.fontFamily == .kaiti)
        #expect(imported.typographyPreset?.fontSize == 21)
    }

    @Test @MainActor func perBookThemeOverrideContrastAuditArtworkAndWebDAVThemeRoundTrip() throws {
        // 1. WCAG contrast audit & auto-fix
        let lowContrast = ThemeContrastAuditor.contrastRatio(
            foreground: UIColor(hexString: "#CCCCCC")!,
            background: UIColor(hexString: "#F6EFE2")!
        )
        #expect(lowContrast < 4.5)
        let fixedLightInk = ThemeContrastAuditor.recommendedReadableInkHex(forBackgroundHex: "#F6EFE2")
        #expect(ThemeContrastAuditor.contrastRatio(foreground: UIColor(hexString: fixedLightInk)!, background: UIColor(hexString: "#F6EFE2")!) >= 7.0)
        let fixedDarkInk = ThemeContrastAuditor.recommendedReadableInkHex(forBackgroundHex: "#181512")
        #expect(ThemeContrastAuditor.contrastRatio(foreground: UIColor(hexString: fixedDarkInk)!, background: UIColor(hexString: "#181512")!) >= 7.0)

        // 2. Built-in vector backdrop & frame rendering across all cases
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 360))
        for art in ReaderBackdropArtwork.allCases where art != .none {
            let rendered = renderer.image { ctx in
                ReaderBackdropArtworkRenderer.draw(
                    art,
                    accent: UIColor(red: 0.72, green: 0.24, blue: 0.17, alpha: 1),
                    ink: UIColor(red: 0.16, green: 0.13, blue: 0.10, alpha: 1),
                    isDark: false,
                    in: CGRect(x: 0, y: 0, width: 240, height: 360),
                    context: ctx.cgContext
                )
            }
            #expect(rendered.size.width == 240)
        }

        // 3. Per-book theme override + WebDAV custom theme & asset backup/restore
        let suiteA = "test.theme.davA.\(UUID().uuidString)"
        let suiteB = "test.theme.davB.\(UUID().uuidString)"
        let defaultsA = UserDefaults(suiteName: suiteA)!
        let defaultsB = UserDefaults(suiteName: suiteB)!
        let dirA = FileManager.default.temporaryDirectory.appendingPathComponent("ThemeDavA-\(UUID().uuidString)", isDirectory: true)
        let dirB = FileManager.default.temporaryDirectory.appendingPathComponent("ThemeDavB-\(UUID().uuidString)", isDirectory: true)
        let assetDirA = dirA.appendingPathComponent("assets", isDirectory: true)
        let assetDirB = dirB.appendingPathComponent("assets", isDirectory: true)
        defer {
            defaultsA.removePersistentDomain(forName: suiteA)
            defaultsB.removePersistentDomain(forName: suiteB)
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }

        let storeA = ThemeAssetStore(directoryURL: assetDirA)
        let managerA = ThemeManager(defaults: defaultsA, storageDirectory: dirA, assetStore: storeA)
        var custom = try managerA.duplicatePack(ThemePack.builtInPacks[0], name: "云端同步古籍")
        custom.readerPaper.backdropArtwork = .classicDoubleFrame
        custom.chrome.coverlessBookStyle = .threadBound
        custom.chrome.audiobookStageStyle = .vinylStudio

        let tinyPNG = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).image { ctx in
            UIColor.brown.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        }.pngData()!
        let savedBg = try storeA.saveImage(from: tinyPNG)
        custom.readerPaper.darkBackgroundImageFilename = savedBg
        managerA.updatePack(custom)

        let bookID = UUID()
        managerA.bindTheme(custom.id, for: bookID)
        managerA.activeBookOverrideID = bookID
        #expect(managerA.effectivePack(for: .light).id == custom.id)
        managerA.activeBookOverrideID = nil

        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, LocalReaderNote.self, ReadingSession.self])
        let modelConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [modelConfig])
        let ctx = ModelContext(container)

        let payload = try WebDAVSyncService.buildPayload(from: ctx, themeManager: managerA)
        #expect(payload.themes?.customPacks.count == 1)
        #expect(payload.themes?.assetsBase64?[savedBg] != nil)
        #expect(payload.themes?.bookThemeBindings?[bookID.uuidString] == custom.id)

        // Restore into a fresh ThemeManager + AssetStore (simulating a brand-new device!)
        let storeB = ThemeAssetStore(directoryURL: assetDirB)
        let managerB = ThemeManager(defaults: defaultsB, storageDirectory: dirB, assetStore: storeB)
        let summary = try WebDAVSyncService.mergeRestore(payload, into: ctx, themeManager: managerB)
        #expect(summary.themesMerged == 1)
        let restoredPack = managerB.customPacks.first(where: { $0.id == custom.id })
        #expect(restoredPack?.readerPaper.backdropArtwork == .classicDoubleFrame)
        #expect(restoredPack?.chrome.coverlessBookStyle == .threadBound)
        #expect(restoredPack?.chrome.audiobookStageStyle == .vinylStudio)
        #expect(storeB.image(named: restoredPack?.readerPaper.darkBackgroundImageFilename) != nil)
        #expect(managerB.boundThemePackID(for: bookID) == custom.id)

        // Deleting bound theme must automatically clear stale per-book binding
        managerB.deletePack(custom.id)
        #expect(managerB.boundThemePackID(for: bookID) == nil)
    }

    @Test @MainActor func themePackV3LiquidGlassAndDualChromeWallpaperRoundTrip() throws {
        let suiteName = "test.theme.v3.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ThemePackV3-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let manager = ThemeManager(defaults: defaults, storageDirectory: tempDir)
        #expect(manager.activePack.baseSkin == .liquidGlass)

        var custom = try manager.duplicatePack(ThemePack.builtInPacks[0], name: "清朗琉璃定制")
        custom.chrome.glassStyle = .clear
        custom.chrome.glassTintHex = "#0EA5E9"
        custom.chrome.glassTintOpacity = 0.22
        custom.chrome.titleFontStyle = .systemModern
        custom.chrome.listDensity = .airy
        custom.headerFooter.chromeStyle = .glassCapsule
        custom.headerFooter.progressBarStyle = .chapterTicks
        custom.headerFooter.hudStyle = .liquidOrbs
        custom.typographyPreset = ThemeTypographyPreset(
            fontFamily: .songti,
            fontSize: 18,
            lineSpacing: 11,
            paragraphSpacing: 14,
            horizontalMargin: 26,
            firstLineIndentEnabled: true,
            letterSpacing: 0.8,
            verticalMarginTop: 18,
            verticalMarginBottom: 18,
            textAlignment: .leading
        )
        manager.updatePack(custom)

        let reloaded = ThemeManager(defaults: defaults, storageDirectory: tempDir)
        let saved = try #require(reloaded.customPacks.first(where: { $0.id == custom.id }))
        #expect(saved.chrome.glassStyle == .clear)
        #expect(saved.chrome.titleFontStyle == .systemModern)
        #expect(saved.chrome.listDensity == .airy)
        #expect(saved.headerFooter.chromeStyle == .glassCapsule)
        #expect(saved.headerFooter.progressBarStyle == .chapterTicks)
        #expect(saved.typographyPreset?.letterSpacing == 0.8)
        #expect(saved.typographyPreset?.textAlignment == .leading)

        let lightPalette = reloaded.resolvedPalette(colorScheme: .light)
        #expect(lightPalette.glassMaterialStyle == .clear)
        #expect(lightPalette.skinKind == .liquidGlass)
    }
}
