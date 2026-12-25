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
        #expect(manager.allPacks.count == 4)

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
        #expect(pack.baseSkin == .pureGlass)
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
        let bundle = ChapterCommentsBundle(anchors: [
            CommentAnchor(id: "p0", paragraphIndex: 0, kind: .paragraph, count: 12, previewText: "段评测试", title: "段评"),
            CommentAnchor(id: "g1", paragraphIndex: 1, kind: .godComment, count: 1, previewText: "神评测试", title: "神评")
        ])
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
            baseSkin: .mistCeladon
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
        #expect(restored.baseSkin == .mistCeladon)
        #expect(restored.chrome.backgroundImageFilename != nil)
        #expect(restored.readerPaper.backgroundImageFilename != nil)
        #expect(dstStore.image(named: restored.chrome.backgroundImageFilename) != nil)

        let restoredTabIcon = restored.iconOverrides[ThemeIconSlot.tabBookshelf.rawValue]
        #expect(restoredTabIcon?.useOriginalColors == true)
        #expect(dstStore.image(named: restoredTabIcon?.imageFilename) != nil)
        #expect(restored.iconOverrides[ThemeIconSlot.readerComments.rawValue]?.symbolName == "quote.bubble.fill")
    }

    @Test func dualModeContrastProtectionPreventsWhiteOnWhiteAndFixesButtonForeground() {
        var pack = ThemePack(name: "亮色护眼测试", baseSkin: .pureGlass)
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
        manager.dayPackID = "builtin.mistCeladon"
        manager.nightPackID = "builtin.midnightPrism"

        #expect(manager.effectivePack(for: .light).id == "builtin.mistCeladon")
        #expect(manager.effectivePack(for: .dark).id == "builtin.midnightPrism")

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
        #expect(decoded.chrome.glassStyle == .clear)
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
        manager.dayPackID = "builtin.mistCeladon"
        manager.nightPackID = "builtin.midnightPrism"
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

        // 5. Round-trip share code with headerFooter, glassStyle, and typographyPreset
        var custom = try manager.duplicatePack(ThemePack.builtInPacks[0], name: "全局精装")
        custom.chrome.glassStyle = .frosted
        custom.chrome.listDensity = .airy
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
        #expect(imported.chrome.glassStyle == .frosted)
        #expect(imported.chrome.listDensity == .airy)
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

        // 2. Per-book theme override + independent reader pack + WebDAV custom theme & asset backup/restore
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
        var custom = try managerA.duplicatePack(ThemePack.builtInPacks[0], name: "云端同步琉璃")
        custom.chrome.glassStyle = .frosted
        custom.chrome.titleFontStyle = .rounded

        let tinyPNG = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).image { ctx in
            UIColor.brown.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        }.pngData()!
        let savedBg = try storeA.saveImage(from: tinyPNG)
        let savedDarkChrome = try storeA.saveImage(from: tinyPNG)
        custom.chrome.darkBackgroundImageFilename = savedDarkChrome
        custom.readerPaper.darkBackgroundImageFilename = savedBg
        managerA.updatePack(custom)
        managerA.selectReaderPack(custom.id)

        let bookID = UUID()
        managerA.bindTheme(custom.id, for: bookID)
        managerA.activeBookOverrideID = bookID
        #expect(managerA.effectivePack(for: .light).id == custom.id)
        managerA.activeBookOverrideID = nil
        #expect(managerA.effectiveReaderPack(for: .light).id == custom.id)

        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, LocalReaderNote.self, ReadingSession.self])
        let modelConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [modelConfig])
        let ctx = ModelContext(container)

        let payload = try WebDAVSyncService.buildPayload(from: ctx, themeManager: managerA)
        #expect(payload.themes?.customPacks.count == 1)
        #expect(payload.themes?.readerPackID == custom.id)
        #expect(payload.themes?.assetsBase64?[savedBg] != nil)
        #expect(payload.themes?.assetsBase64?[savedDarkChrome] != nil)
        #expect(payload.themes?.bookThemeBindings?[bookID.uuidString] == custom.id)

        // Restore into a fresh ThemeManager + AssetStore (simulating a brand-new device!)
        let storeB = ThemeAssetStore(directoryURL: assetDirB)
        let managerB = ThemeManager(defaults: defaultsB, storageDirectory: dirB, assetStore: storeB)
        let summary = try WebDAVSyncService.mergeRestore(payload, into: ctx, themeManager: managerB)
        #expect(summary.themesMerged == 1)
        let restoredPack = managerB.customPacks.first(where: { $0.id == custom.id })
        #expect(restoredPack?.chrome.glassStyle == .frosted)
        #expect(restoredPack?.chrome.titleFontStyle == .rounded)
        #expect(storeB.image(named: restoredPack?.chrome.darkBackgroundImageFilename) != nil)
        #expect(storeB.image(named: restoredPack?.readerPaper.darkBackgroundImageFilename) != nil)
        #expect(managerB.readerPackID == custom.id)
        #expect(managerB.boundThemePackID(for: bookID) == custom.id)

        // Deleting bound theme must automatically clear stale per-book & reader-pack bindings
        managerB.deletePack(custom.id)
        #expect(managerB.boundThemePackID(for: bookID) == nil)
        #expect(managerB.readerPackID == nil)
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
        #expect(manager.activePack.baseSkin == .pureGlass)

        var custom = try manager.duplicatePack(ThemePack.builtInPacks[0], name: "清朗琉璃定制")
        custom.chrome.glassStyle = .clear
        custom.chrome.glassTintHex = "#0EA5E9"
        custom.chrome.glassTintOpacity = 0.22
        custom.chrome.titleFontStyle = .systemModern
        custom.chrome.listDensity = .airy
        custom.headerFooter.chromeStyle = .glassCapsule
        custom.headerFooter.progressBarStyle = .chapterTicks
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
        #expect(lightPalette.skinKind == .pureGlass)
    }

    @Test @MainActor func independentReaderThemeSelectionAndAll28IconSlots() throws {
        let suiteName = "test.theme.split.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ThemeSplit-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let manager = ThemeManager(defaults: defaults, storageDirectory: tempDir)
        manager.selectPack(ThemePack.builtInID(for: .pureGlass))
        #expect(manager.readerPack == nil)
        #expect(manager.effectiveReaderPack(for: .light).id == ThemePack.builtInID(for: .pureGlass))

        // Select an independent reader pack without changing global UI pack
        manager.selectReaderPack("builtin.warmIvoryGlass")
        #expect(manager.activePackID == ThemePack.builtInID(for: .pureGlass))
        #expect(manager.effectivePack(for: .light).id == ThemePack.builtInID(for: .pureGlass))
        #expect(manager.effectiveReaderPack(for: .light).id == "builtin.warmIvoryGlass")

        // Per-book binding still overrides independent reader pack
        let bookID = UUID()
        manager.bindTheme(ThemePack.builtInID(for: .midnightPrism), for: bookID)
        manager.activeBookOverrideID = bookID
        #expect(manager.effectiveReaderPack(for: .light).id == ThemePack.builtInID(for: .midnightPrism))
        manager.activeBookOverrideID = nil

        // Persists across reload
        let reloaded = ThemeManager(defaults: defaults, storageDirectory: tempDir)
        #expect(reloaded.readerPackID == "builtin.warmIvoryGlass")
        #expect(reloaded.effectiveReaderPack(for: .light).id == "builtin.warmIvoryGlass")

        // All 100 app-wide icon slots are registered across 5 groups and every default SF Symbol is valid
        #expect(ThemeIconSlot.allCases.count == 100)
        for group in ThemeIconGroup.allCases {
            #expect(!ThemeIconSlot.slots(in: group).isEmpty)
        }
        for slot in ThemeIconSlot.allCases {
            #expect(ThemeIconSlot.isValidSystemSymbol(slot.defaultSymbol), "Invalid default SF Symbol \(slot.defaultSymbol) for \(slot.rawValue)")
        }
        let bundledGuide = ThemeAIPromptHelper.loadBundledFullGuide()
        for slot in ThemeIconSlot.allCases {
            #expect(bundledGuide.contains("`\(slot.rawValue)`"), "AI_THEME_PROMPT_GUIDE.md missing icon slot \(slot.rawValue)")
        }

        // Verify newer slots fall back to matching legacy slots and invalid AI-hallucinated SF Symbols never go blank
        var legacyPack = ThemePack(name: "旧主题兜底")
        legacyPack.iconOverrides[ThemeIconSlot.bookshelfStats.rawValue] = ThemeIconOverride(symbolName: "calendar")
        legacyPack.iconOverrides[ThemeIconSlot.settingsICloud.rawValue] = ThemeIconOverride(symbolName: "cloud.fill")
        legacyPack.iconOverrides[ThemeIconSlot.themeImportPack.rawValue] = ThemeIconOverride(symbolName: "tray.and.arrow.down")
        legacyPack.iconOverrides[ThemeIconSlot.settingsLaunchAnimation.rawValue] = ThemeIconOverride(symbolName: "film.fill")
        #expect(ThemeIconSlot.tabJournal.resolvedSymbolName(in: legacyPack) == "calendar")
        #expect(ThemeIconSlot.settingsReadingStats.resolvedSymbolName(in: legacyPack) == "calendar")
        #expect(ThemeIconSlot.settingsCloudSpace.resolvedSymbolName(in: legacyPack) == "cloud.fill")
        #expect(ThemeIconSlot.themeOnlineStore.resolvedSymbolName(in: legacyPack) == "tray.and.arrow.down")
        #expect(ThemeIconSlot.themeVibeBundle.resolvedSymbolName(in: legacyPack) == "film.fill")

        var invalidPack = ThemePack(name: "AI错名兜底")
        invalidPack.iconOverrides[ThemeIconSlot.tabJournal.rawValue] = ThemeIconOverride(symbolName: "not.a.real.sf.symbol.xyz")
        #expect(ThemeIconSlot.tabJournal.resolvedSymbolName(in: invalidPack) == ThemeIconSlot.tabJournal.defaultSymbol)
    }

    @Test @MainActor func globalCardInkBorderOverridesScaledCornerRadiusAndDisplayFontBridge() throws {
        let suiteName = "test.theme.global231.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("Theme231-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let manager = ThemeManager(defaults: defaults, storageDirectory: tempDir)
        var pack = try manager.duplicatePack(ThemePack.builtInPacks[0], name: "全局精调")
        pack.chrome.cardSurfaceHex = "#F8F1E7"
        pack.chrome.darkCardSurfaceHex = "#1A1B24"
        pack.chrome.inkPrimaryHex = "#2A1F18"
        pack.chrome.darkInkPrimaryHex = "#E6EDF7"
        pack.chrome.cardBorderHex = "#D2C3B1"
        pack.chrome.darkCardBorderHex = "#343B4F"
        pack.chrome.cardCornerRadius = 10
        pack.chrome.titleFontStyle = .rounded
        #expect(manager.updatePack(pack))
        manager.selectPack(pack.id)

        let lightPal = manager.resolvedPalette(colorScheme: .light)
        #expect(ThemeDisplayFontBridge.current == .rounded)
        #expect(UIColor(lightPal.cardSurface).hexString == "#F8F1E7")
        #expect(UIColor(lightPal.inkPrimary).hexString == "#2A1F18")
        #expect(UIColor(lightPal.cardBorder).hexString == "#D2C3B1")
        // Default 20pt -> 10pt scales a 16pt base card proportionally to 8pt
        #expect(abs(lightPal.scaledCornerRadius(base: 16) - 8.0) < 0.01)

        let darkPal = manager.resolvedPalette(colorScheme: .dark)
        #expect(UIColor(darkPal.cardSurface).hexString == "#1A1B24")
        #expect(UIColor(darkPal.inkPrimary).hexString == "#E6EDF7")
        #expect(UIColor(darkPal.cardBorder).hexString == "#343B4F")

        // Round-trip through share code
        let code = try manager.exportShareCode(pack)
        let imported = try manager.importShareCode(code)
        #expect(imported.chrome.cardSurfaceHex == "#F8F1E7")
        #expect(imported.chrome.darkInkPrimaryHex == "#E6EDF7")
        #expect(imported.chrome.cardBorderHex == "#D2C3B1")
    }

    @Test @MainActor func settingsCardThemeConfigRoundTripAssetTrackingAndPaletteResolution() throws {
        var pack = ThemePack.builtInPacks[0]
        pack.isBuiltIn = false
        pack.chrome.settingsCard = SettingsCardThemeConfig(
            iconBadgeStyle: .glassCircle,
            titleColorHex: "#304868",
            subtitleColorHex: "#6B82A1",
            cardTintHex: "#F0F7FF",
            cardOpacity: 0.85,
            borderColorHex: "#A6C8EC",
            borderWidth: 1.4,
            backgroundImageFilename: "card_bg_cinnamoroll.png",
            backgroundImageOpacity: 0.35,
            decorationSVG: SettingsCardThemeConfig.starterCornerSVGs[0].xml,
            decorationPosition: .bottomTrailing,
            customCSS: ".card { border-radius: 24px; border: 2px solid #A6C8EC; background: #F5FAFF; }"
        )

        #expect(pack.referencedAssetFilenames.contains("card_bg_cinnamoroll.png"))

        let encoded = try JSONEncoder().encode(pack)
        let decoded = try JSONDecoder().decode(ThemePack.self, from: encoded)
        #expect(decoded.chrome.settingsCard == pack.chrome.settingsCard)

        let palette = AppSkinPalette.palette(for: decoded, colorScheme: .light)
        #expect(palette.settingsCard.iconBadgeStyle == .glassCircle)
        #expect(UIColor(palette.settingsTitleColor).hexString == "#304868")
        #expect(UIColor(palette.settingsSubtitleColor).hexString == "#6B82A1")

        let cssBox = ReaderCSSStyleSheet.resolveCardBox(css: decoded.chrome.settingsCard.customCSS, isDark: false)
        #expect(cssBox?.borderRadius == 24)
        #expect(cssBox?.borders.top.width == 2)
        #expect(cssBox?.borders.top.color != nil)
        #expect(cssBox?.backgroundColor != nil)

        // Verify card background & custom SVG ornament collect cleanly into ThemeAssetLibrary with deduplication
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ThemeCardLib-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = ThemeAssetStore(directoryURL: tempDir)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8))
        let imgData = renderer.pngData { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let savedBg = try store.saveImage(from: imgData)
        var collectPack = decoded
        collectPack.chrome.settingsCard.backgroundImageFilename = savedBg
        collectPack.chrome.settingsCard.decorationSVG = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 24 24\"><circle cx=\"12\" cy=\"12\" r=\"6\" fill=\"{{accent}}\"/></svg>"

        let addedFirst = store.collectAssets(from: collectPack)
        #expect(addedFirst == 2)
        #expect(store.protectedLibraryFilenames().contains(savedBg))
        #expect(store.libraryAssets(kind: .texture, includeBuiltInSVG: false).count == 1)
        #expect(store.libraryAssets(kind: .svg, includeBuiltInSVG: false).count == 1)
        #expect(store.libraryAssets(kind: .svg, includeBuiltInSVG: false).first?.svgContent?.contains("var(--accent)") == true)
        #expect(store.collectAssets(from: collectPack) == 0)
    }

    @Test @MainActor func eyeCareSettingsStoreEInkAndColorTemperatureBehavior() throws {
        let suiteName = "test.eyecare.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let eyeCare = EyeCareSettingsStore(defaults: defaults)
        #expect(eyeCare.isEnabled == false)
        #expect(eyeCare.resolvedTintOverlay(isDark: false) == nil)
        #expect(eyeCare.isActive(for: .global) == false)

        // Color temperature Kelvin mapping & optical tint behavior
        eyeCare.isEnabled = true
        eyeCare.colorTemperature = 1.0
        eyeCare.tintIntensity = 0.30
        #expect(eyeCare.resolvedKelvin == 2700)
        let warmLight = eyeCare.resolvedTintOverlay(isDark: false)
        let warmDark = eyeCare.resolvedTintOverlay(isDark: true)
        #expect(warmLight?.usesMultiply == true)
        #expect(warmDark?.usesMultiply == false)
        #expect((warmDark?.opacity ?? 1) < (warmLight?.opacity ?? 0))

        eyeCare.colorTemperature = -1.0
        #expect(eyeCare.resolvedKelvin == 7800)
        #expect(eyeCare.resolvedTintOverlay(isDark: false) != nil)

        eyeCare.colorTemperature = 0.0
        #expect(eyeCare.resolvedKelvin == 6500)
        #expect(eyeCare.resolvedTintOverlay(isDark: false) == nil)

        // Scope filtering
        eyeCare.scope = .readerOnly
        #expect(eyeCare.isActive(for: .global) == false)
        #expect(eyeCare.isActive(for: .reader) == true)

        // Turning on E-Ink auto-enables Eye Care & overrides ReaderSettingsStore cleanly
        eyeCare.resetToDefault()
        #expect(eyeCare.isEnabled == false)
        eyeCare.eInkEnabled = true
        #expect(eyeCare.isEnabled == true)

        let readerSuite = "test.eyecare.reader.\(UUID().uuidString)"
        let readerDefaults = UserDefaults(suiteName: readerSuite)!
        defer { readerDefaults.removePersistentDomain(forName: readerSuite) }
        let readerSettings = ReaderSettingsStore(defaults: readerDefaults, eyeCare: eyeCare)
        readerSettings.theme = .paper
        readerSettings.pageTurnMode = .curl

        #expect(readerSettings.isEInkHighContrastPaperActive == true)
        #expect(readerSettings.effectivePageTurnMode == .eInkFlash)
        #expect(readerSettings.effectiveBackgroundUIColor.hexString == EyeCareSettingsStore.eInkLightPaperHex)
        #expect(readerSettings.effectiveTextUIColor.hexString == EyeCareSettingsStore.eInkLightInkHex)
        #expect(readerSettings.typographyConfig.paperBackgroundImageFilename == nil)

        // Turning E-Ink off restores user's original page turn mode
        eyeCare.eInkEnabled = false
        #expect(readerSettings.isEInkHighContrastPaperActive == false)
        #expect(readerSettings.effectivePageTurnMode == .curl)

        // Persistence round-trip
        eyeCare.applyPreset(.eInkWarm)
        let reloaded = EyeCareSettingsStore(defaults: defaults)
        #expect(reloaded.isEnabled == true)
        #expect(reloaded.eInkEnabled == true)
        #expect(abs(reloaded.colorTemperature - 0.45) < 0.001)
    }

    @Test @MainActor func launchAnimationStoreImportExportThemeBindingAndDeletion() throws {
        let suiteName = "test.launch.anim.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("LaunchAnim-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let store = LaunchAnimationStore(defaults: defaults, directoryURL: tempDir)
        #expect(store.isEnabled == true)
        #expect(store.allItems.count == 3)
        #expect(store.resolvedAnimation(forThemePackID: "any.pack").id == LaunchAnimationItem.builtInPageTurnID)

        // Import third-party .guanyesplash package (HTML/CSS/SVG)
        let starterURL = try store.exportStarterTemplateFile()
        defer { try? FileManager.default.removeItem(at: starterURL) }
        let importedHTML = try store.importFile(from: starterURL)
        #expect(importedHTML.kind == .htmlBundle)
        #expect(importedHTML.name.contains("星辰"))
        #expect(store.customItems.count == 1)

        // Import animated image (PNG/GIF) and export back as .guanyesplash round-trip
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 12))
        let pngData = renderer.pngData { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 12, height: 12))
        }
        let importedImg = try store.importAnimatedImageData(pngData, fileExtension: "png", name: "测试动图")
        #expect(importedImg.kind == .animatedImage)
        #expect(store.mediaURL(for: importedImg) != nil)

        let exportedPkgURL = try store.exportPackageFile(for: importedImg)
        defer { try? FileManager.default.removeItem(at: exportedPkgURL) }
        let reimported = try store.importFile(from: exportedPkgURL)
        #expect(reimported.kind == .animatedImage)
        #expect(reimported.name == "测试动图")

        // Per-theme binding overrides global active animation
        store.activeAnimationID = LaunchAnimationItem.builtInLiquidRippleID
        store.bindAnimation(importedHTML.id, forThemePackID: "theme.cinnamoroll")
        #expect(store.resolvedAnimation(forThemePackID: "theme.cinnamoroll").id == importedHTML.id)
        #expect(store.resolvedAnimation(forThemePackID: "theme.other").id == LaunchAnimationItem.builtInLiquidRippleID)

        // Persistence across reload
        store.durationSeconds = 3.4
        let reloaded = LaunchAnimationStore(defaults: defaults, directoryURL: tempDir)
        #expect(reloaded.customItems.count == 3)
        #expect(abs(reloaded.durationSeconds - 3.4) < 0.001)
        #expect(reloaded.resolvedAnimation(forThemePackID: "theme.cinnamoroll").id == importedHTML.id)

        // Deleting a bound custom animation cleans up bindings & falls back safely
        reloaded.deleteCustomItem(id: importedHTML.id)
        #expect(reloaded.boundAnimationID(forThemePackID: "theme.cinnamoroll") == nil)
        #expect(reloaded.resolvedAnimation(forThemePackID: "theme.cinnamoroll").id == LaunchAnimationItem.builtInLiquidRippleID)
    }

    @Test @MainActor func loadingAnimationStoreImportExportThemeBindingAndStickerMotion() throws {
        let suiteName = "test.loading.anim.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("LoadAnim-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let store = LoadingAnimationStore(defaults: defaults, directoryURL: tempDir)
        #expect(store.allItems.count == 4)
        #expect(store.resolvedAnimation(forThemePackID: "any").id == LoadingAnimationItem.builtInFlipBookID)

        // Import third-party .guanyeloader starter template
        let starterURL = try store.exportStarterTemplateFile()
        defer { try? FileManager.default.removeItem(at: starterURL) }
        let importedHTML = try store.importFile(from: starterURL)
        #expect(importedHTML.kind == .htmlBundle)

        // Import transparent PNG sticker, switch motion to spin, and round-trip .guanyeloader
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16))
        let pngData = renderer.pngData { ctx in
            UIColor.systemCyan.setFill()
            ctx.fill(CGRect(x: 2, y: 2, width: 12, height: 12))
        }
        let sticker = try store.importStickerImageData(pngData, fileExtension: "png", name: "玉桂狗贴纸", motion: .bounce)
        #expect(sticker.kind == .customSticker)
        #expect(store.cachedMediaImage(for: sticker) != nil)
        store.updateStickerMotion(id: sticker.id, motion: .spin)

        let exportedStickerPkg = try store.exportPackageFile(for: sticker)
        defer { try? FileManager.default.removeItem(at: exportedStickerPkg) }
        let reimportedSticker = try store.importFile(from: exportedStickerPkg)
        #expect(reimportedSticker.kind == .customSticker)
        #expect(reimportedSticker.stickerMotion == .spin)

        // Custom loading caption & per-theme binding
        store.customLoadingText = "正在翻找书页…"
        #expect(store.resolvedLoadingCaption(fallback: "加载中") == "正在翻找书页…")
        store.activeAnimationID = LoadingAnimationItem.builtInOrbitRingID
        store.bindAnimation(sticker.id, forThemePackID: "theme.cinnamoroll")
        #expect(store.resolvedAnimation(forThemePackID: "theme.cinnamoroll").id == sticker.id)
        #expect(store.resolvedAnimation(forThemePackID: "theme.default").id == LoadingAnimationItem.builtInOrbitRingID)

        // Reload persistence & deletion cleanup
        let reloaded = LoadingAnimationStore(defaults: defaults, directoryURL: tempDir)
        #expect(reloaded.customItems.count == 3)
        #expect(reloaded.customLoadingText == "正在翻找书页…")
        #expect(reloaded.resolvedAnimation(forThemePackID: "theme.cinnamoroll").id == sticker.id)

        reloaded.deleteCustomItem(id: sticker.id)
        #expect(reloaded.boundAnimationID(forThemePackID: "theme.cinnamoroll") == nil)
        #expect(reloaded.resolvedAnimation(forThemePackID: "theme.cinnamoroll").id == LoadingAnimationItem.builtInOrbitRingID)
    }

    @Test @MainActor func markdownFencedAIThemePasteAndQThemeCardTextureRoundTrip() throws {
        let suiteName = "test.theme.aiPaste.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ThemeAIPaste-\(UUID().uuidString)", isDirectory: true)
        let importDir = FileManager.default.temporaryDirectory.appendingPathComponent("ThemeAIPasteIn-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
            try? FileManager.default.removeItem(at: importDir)
        }

        let manager = ThemeManager(defaults: defaults, storageDirectory: tempDir)
        let aiReply = """
        这是为你生成的「青瓷烟雨」主题，直接复制即可导入：
        ```json
        {
          "version": 4,
          "name": "青瓷烟雨",
          "tagline": "AI 全量生成测试",
          "isBuiltIn": false,
          "baseSkin": "mistCeladon",
          "chrome": {
            "accentHex": "#0F766E",
            "settingsCard": {
              "backgroundImageFilename": "dangling_local.png",
              "iconBadgeStyle": "glassCircle"
            }
          }
        }
        ```
        希望你喜欢！
        """
        let pasted = try manager.importShareCode(aiReply)
        #expect(pasted.name == "青瓷烟雨")
        #expect(pasted.chrome.accentHex == "#0F766E")
        #expect(pasted.chrome.settingsCard.iconBadgeStyle == .glassCircle)
        #expect(pasted.chrome.settingsCard.backgroundImageFilename == nil)

        // `.qtheme` archive round-trips `settingsCard.backgroundImageFilename` cleanly
        let pngData = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 12)).pngData { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 12, height: 12))
        }
        let texFile = try manager.assetStore.saveImage(from: pngData)
        var withTex = pasted
        withTex.chrome.settingsCard.backgroundImageFilename = texFile
        let archiveURL = try ThemeArchiveService.exportArchive(pack: withTex, assetStore: manager.assetStore)
        defer { try? FileManager.default.removeItem(at: archiveURL) }

        let targetAssets = ThemeAssetStore(directoryURL: importDir)
        let restored = try ThemeArchiveService.importArchive(from: archiveURL, assetStore: targetAssets)
        let restoredFile = try #require(restored.chrome.settingsCard.backgroundImageFilename)
        #expect(targetAssets.fileURL(for: restoredFile) != nil)
    }

    @Test @MainActor func unifiedQThemeBundleRoundTripsSplashLoaderAndWidgets() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("qtheme-unified-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let srcSuite = "qtheme.unified.src.\(UUID().uuidString)"
        let dstSuite = "qtheme.unified.dst.\(UUID().uuidString)"
        let srcDefaults = UserDefaults(suiteName: srcSuite)!
        let dstDefaults = UserDefaults(suiteName: dstSuite)!
        defer {
            srcDefaults.removePersistentDomain(forName: srcSuite)
            dstDefaults.removePersistentDomain(forName: dstSuite)
        }

        let srcAssets = ThemeAssetStore(directoryURL: root.appendingPathComponent("srcAssets", isDirectory: true))
        let dstAssets = ThemeAssetStore(directoryURL: root.appendingPathComponent("dstAssets", isDirectory: true))
        let srcLaunch = LaunchAnimationStore(defaults: srcDefaults, directoryURL: root.appendingPathComponent("srcLaunch", isDirectory: true))
        let dstLaunch = LaunchAnimationStore(defaults: dstDefaults, directoryURL: root.appendingPathComponent("dstLaunch", isDirectory: true))
        let srcLoader = LoadingAnimationStore(defaults: srcDefaults, directoryURL: root.appendingPathComponent("srcLoader", isDirectory: true))
        let dstLoader = LoadingAnimationStore(defaults: dstDefaults, directoryURL: root.appendingPathComponent("dstLoader", isDirectory: true))
        let srcWidgets = JournalWidgetStore(defaults: srcDefaults, storageDirectory: root.appendingPathComponent("srcWidgets", isDirectory: true))
        let dstWidgets = JournalWidgetStore(defaults: dstDefaults, storageDirectory: root.appendingPathComponent("dstWidgets", isDirectory: true))

        let srcManager = ThemeManager(defaults: srcDefaults, storageDirectory: root.appendingPathComponent("srcPacks", isDirectory: true), assetStore: srcAssets)
        let dstManager = ThemeManager(defaults: dstDefaults, storageDirectory: root.appendingPathComponent("dstPacks", isDirectory: true), assetStore: dstAssets)

        // 1. Create theme + custom splash + custom loader + custom journal widget
        let pack = try srcManager.duplicatePack(ThemePack.builtInPacks[0], name: "一体测试主题", activateGlobal: false)
        let splash = try srcLaunch.importHTMLAnimation(
            name: "测试启动页",
            author: "Tester",
            tagline: "Unit test splash",
            htmlContent: "<div>Hello {{appName}}</div>",
            suggestedDuration: 2.0
        )
        srcLaunch.bindAnimation(splash.id, forThemePackID: pack.id)

        let loader = try srcLoader.importHTMLAnimation(
            name: "测试加载器",
            author: "Tester",
            htmlContent: "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><circle cx='12' cy='12' r='8'/></svg>"
        )
        srcLoader.bindAnimation(loader.id, forThemePackID: pack.id)

        let customWidget = JournalWidgetDefinition(
            id: "widget.test.unified.\(UUID().uuidString.lowercased())",
            name: "测试手帐卡",
            author: "Tester",
            summary: "一体包测试",
            engine: .html,
            supportedSizes: [.medium],
            defaultSize: .medium,
            htmlTemplate: "<div>今日阅读 {{todayMinutes}} 分钟</div>",
            isBuiltInTemplate: false
        )
        try srcWidgets.saveCustomWidget(customWidget)

        // 2. Build unified bundle and export single .qtheme
        let exportBundle = srcManager.buildExportBundle(
            for: pack,
            widgets: [customWidget],
            launchStore: srcLaunch,
            loadingStore: srcLoader,
            widgetStore: srcWidgets
        )
        let archiveURL = try srcManager.exportPackArchive(pack, bundle: exportBundle, assetStore: srcAssets)
        defer { ThemeArchiveService.cleanupExportedArchive(at: archiveURL) }

        // 3. Import into clean destination stores
        let result = try dstManager.importPackArchiveBundle(
            from: archiveURL,
            assetStore: dstAssets,
            activateGlobal: true,
            launchStore: dstLaunch,
            loadingStore: dstLoader,
            widgetStore: dstWidgets
        )

        #expect(result.pack.name == "一体测试主题")
        #expect(result.importedSplashName == "测试启动页")
        #expect(result.importedLoaderName == "测试加载器")
        #expect(result.importedWidgetNames.isEmpty)
        #expect(result.extrasSummaryText?.contains("测试启动页") == true)
        #expect(result.extrasSummaryText?.contains("测试加载器") == true)

        // Verify splash & loader are automatically bound to the newly imported pack ID
        let boundSplashID = try #require(dstLaunch.boundAnimationID(forThemePackID: result.pack.id))
        #expect(dstLaunch.item(forID: boundSplashID)?.name == "测试启动页")
        let boundLoaderID = try #require(dstLoader.boundAnimationID(forThemePackID: result.pack.id))
        #expect(dstLoader.item(forID: boundLoaderID)?.name == "测试加载器")

        // Verify theme import no longer pollutes the user's Reading Journal with bundled widgets
        #expect(!dstWidgets.customWidgets.contains(where: { $0.name == "测试手帐卡" }))
        #expect(!dstWidgets.boardEntries.contains(where: { entry in
            entry.customWidgetID.flatMap { dstWidgets.widget(for: $0)?.name } == "测试手帐卡"
        }))
    }

    @Test @MainActor func unifiedQThemePreservesBuiltInAnimationBindings() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("qtheme-builtin-bind-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let srcSuite = "qtheme.builtin.src.\(UUID().uuidString)"
        let dstSuite = "qtheme.builtin.dst.\(UUID().uuidString)"
        let srcDefaults = UserDefaults(suiteName: srcSuite)!
        let dstDefaults = UserDefaults(suiteName: dstSuite)!
        defer {
            srcDefaults.removePersistentDomain(forName: srcSuite)
            dstDefaults.removePersistentDomain(forName: dstSuite)
        }

        let srcLaunch = LaunchAnimationStore(defaults: srcDefaults, directoryURL: root.appendingPathComponent("srcL", isDirectory: true))
        let dstLaunch = LaunchAnimationStore(defaults: dstDefaults, directoryURL: root.appendingPathComponent("dstL", isDirectory: true))
        let srcLoader = LoadingAnimationStore(defaults: srcDefaults, directoryURL: root.appendingPathComponent("srcD", isDirectory: true))
        let dstLoader = LoadingAnimationStore(defaults: dstDefaults, directoryURL: root.appendingPathComponent("dstD", isDirectory: true))
        let srcAssets = ThemeAssetStore(directoryURL: root.appendingPathComponent("srcA", isDirectory: true))
        let dstAssets = ThemeAssetStore(directoryURL: root.appendingPathComponent("dstA", isDirectory: true))
        let srcManager = ThemeManager(defaults: srcDefaults, storageDirectory: root.appendingPathComponent("srcPacks", isDirectory: true), assetStore: srcAssets)

        let builtInSplash = try #require(LaunchAnimationItem.builtInItems.last)
        let builtInLoader = try #require(LoadingAnimationItem.builtInItems.last)
        let pack = ThemePack(name: "内置绑定主题")
        srcLaunch.bindAnimation(builtInSplash.id, forThemePackID: pack.id)
        srcLoader.bindAnimation(builtInLoader.id, forThemePackID: pack.id)

        let bundle = srcManager.buildExportBundle(
            for: pack,
            launchStore: srcLaunch,
            loadingStore: srcLoader
        )
        let archiveURL = try ThemeArchiveService.exportArchive(pack: pack, assetStore: srcAssets, bundle: bundle)
        defer { ThemeArchiveService.cleanupExportedArchive(at: archiveURL) }

        let result = try ThemeArchiveService.importArchiveBundle(
            from: archiveURL,
            assetStore: dstAssets,
            launchStore: dstLaunch,
            loadingStore: dstLoader
        )

        #expect(dstLaunch.boundAnimationID(forThemePackID: result.pack.id) == builtInSplash.id)
        #expect(dstLoader.boundAnimationID(forThemePackID: result.pack.id) == builtInLoader.id)
    }

    @Test @MainActor func chapterCommentGlassBarConfigPreviewsPaginationAndFullBoxHitTesting() throws {
        // 1. Config round-trip & clamping
        let customBar = ChapterCommentBarThemeConfig(
            isEnabled: true,
            style: .liquidGlass,
            previewCount: 3,
            cornerRadius: 20,
            fillOpacity: 0.7,
            fillColorHex: "#FFF8F0",
            borderColorHex: "#B83D2B",
            borderWidth: 1.2,
            accentColorHex: "#B83D2B",
            textColorHex: "#2C2621",
            showAuthorAndLikes: true,
            headerTitle: "书友热议",
            decorationSVG: "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><circle cx='12' cy='12' r='6' stroke='var(--accent)'/></svg>"
        )
        var pack = ThemePack(name: "章末玻璃测试")
        pack.commentStyle.chapterBar = customBar
        let encoded = try JSONEncoder().encode(pack)
        let decoded = try JSONDecoder().decode(ThemePack.self, from: encoded)
        #expect(decoded.commentStyle.chapterBar == customBar)

        // 2. Hot comment previews strictly use real chapter comments (never inline paragraph god-comments) and support up to 5 items
        let bundle = ChapterCommentsBundle(anchors: [
            CommentAnchor(
                id: "god-1",
                paragraphIndex: 0,
                kind: .godComment,
                count: 520,
                previewText: "马蹄南去人北望，气势磅礴。",
                title: "悬赏神评"
            ),
            CommentAnchor(
                id: "chapter-main",
                paragraphIndex: -1,
                kind: .chapter,
                count: 2403,
                previewText: "查看本章说",
                title: "本章说",
                nativeComments: [
                    ChapterCommentItem(author: "书友甲", content: "这一章写得太好了", likes: 88, isGodComment: false),
                    ChapterCommentItem(author: "书友乙", content: "伏笔回收神来之笔", likes: 310, isGodComment: true),
                    ChapterCommentItem(author: "书友丙", content: "朱雀街这一段描写绝了", likes: 210, isGodComment: false),
                    ChapterCommentItem(author: "书友丁", content: "铜鱼符终于亮相", likes: 150, isGodComment: false),
                    ChapterCommentItem(author: "书友戊", content: "熬夜追更停不下来", likes: 64, isGodComment: false)
                ]
            )
        ])
        let previews = bundle.hotCommentPreviews(limit: 5)
        #expect(previews.count == 5)
        #expect(previews[0].content == "伏笔回收神来之笔")
        #expect(previews[1].content == "朱雀街这一段描写绝了")
        #expect(!previews.contains(where: { $0.content.contains("马蹄南去人北望") }))
        #expect(ChapterEndCommentsGlassCard.samplePreviews.count == 5)

        // 2b. Remote 本章说 JSON & HTML parser extracts real chapter comments cleanly
        let sampleJSON = #"{"data":{"list":[{"nickName":"清风","content":"本章说第一条","likeCount":42},{"nickName":"明月","content":"本章说第二条","likeCount":18}]}}"#
        let parsedJSON = RemoteChapterCommentFetcher.parseComments(from: sampleJSON, limit: 5)
        #expect(parsedJSON.count == 2)
        #expect(parsedJSON[0].author == "清风")
        #expect(parsedJSON[0].content == "本章说第一条")
        #expect(parsedJSON[0].likes == 42)

        let sampleHTML = #"<div class="comment-list"><div class="comment-item"><span class="nickname">墨客</span><p class="comment-content">这章转折太丝滑了</p><span class="like-count">99</span></div></div>"#
        let parsedHTML = RemoteChapterCommentFetcher.parseComments(from: sampleHTML, limit: 5)
        #expect(parsedHTML.count == 1)
        #expect(parsedHTML[0].author == "墨客")
        #expect(parsedHTML[0].content == "这章转折太丝滑了")

        // 2c. God comment maxLines config round-trips & truncates long text cleanly
        pack.commentStyle.godCommentMaxLines = 2
        let encodedGod = try JSONEncoder().encode(pack)
        let decodedGod = try JSONDecoder().decode(ThemePack.self, from: encodedGod)
        #expect(decodedGod.commentStyle.godCommentMaxLines == 2)
        let truncatedGod = TextPaginator.truncateGodCommentText(
            String(repeating: "长安夜雨配半枚铜鱼符，朱雀街灯笼渐次亮起，伏笔与氛围同时拉满。", count: 5),
            font: UIFont.systemFont(ofSize: 13),
            firstLineUsedWidth: 36,
            lineWidth: 260,
            maxLines: 1
        )
        #expect(truncatedGod.hasSuffix("…"))
        #expect(truncatedGod.count < 40)

        // 3. TextPaginator embeds hot previews inside the customizable chapter glass bar & CoreText renders + hit-tests full box
        let config = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 18,
            lineSpacing: 8,
            paragraphSpacing: 12,
            horizontalMargin: 20,
            verticalInsetTop: 40,
            verticalInsetBottom: 40,
            theme: .paper,
            commentStyle: pack.commentStyle
        )
        let attributed = TextPaginator.buildAttributedChapter(
            title: "第33章 星汉",
            content: "张宪重重颔首不及。",
            config: config,
            comments: bundle,
            showComments: true
        )
        let fullText = attributed.string
        #expect(fullText.contains("书友热议"))
        #expect(fullText.contains("2403 条热评"))
        #expect(fullText.contains("伏笔回收神来之笔"))
        #expect(fullText.contains("马蹄南去人北望"))

        let pageSize = CGSize(width: 390, height: 760)
        let slices = TextPaginator.paginate(attributedText: attributed, pageSize: pageSize, config: config)
        let lastSlice = try #require(slices.last)
        let pageText = TextPaginator.pageAttributedSubstring(from: attributed, range: lastSlice.range)
        let entry = ReaderPageRenderCache.shared.renderSynchronously(
            cacheKey: "chapter-bar-test-\(UUID().uuidString)",
            attributedText: pageText,
            config: config,
            size: pageSize,
            scale: 2,
            safeTop: 48,
            safeBottom: 34,
            highlightedParagraphIndex: nil,
            paragraphHighlights: [:],
            ttsSpokenParagraphIndex: nil
        )
        #expect(entry.image.cgImage != nil)

        // Tap on the far right side of the glass bar (empty trailing area inside full card width) still hits chapter-main
        let lines = CTFrameGetLines(entry.ctFrame) as NSArray
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(entry.ctFrame, CFRange(location: 0, length: 0), &origins)
        let lastOrigin = origins[lines.count - 1]
        let tapY = (entry.safeTop + entry.drawRect.minY + entry.drawRect.height) - lastOrigin.y
        let farRightPoint = CGPoint(x: entry.drawRect.maxX - 8, y: tapY)
        let hitID = CoreTextPageRenderer.commentAnchorID(
            at: farRightPoint,
            frame: entry.ctFrame,
            attributedText: pageText,
            drawRect: entry.drawRect,
            safeTop: entry.safeTop
        )
        #expect(hitID == "chapter-main")
    }

    @Test @MainActor func themeAssetStoreAndJSONImportBlockPathTraversalAndCorruptAnimatedImages() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("audit-security-\(UUID().uuidString)", isDirectory: true)
        let assetsDir = root.appendingPathComponent("ThemeAssets", isDirectory: true)
        try fm.createDirectory(at: assetsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let outsideSecret = root.appendingPathComponent("secret.txt")
        try Data("sensitive".utf8).write(to: outsideSecret)

        let store = ThemeAssetStore(directoryURL: assetsDir)
        #expect(store.fileURL(for: "../secret.txt") == nil)
        #expect(store.image(named: "../secret.txt") == nil)
        store.deleteImage(named: "../secret.txt")
        #expect(fm.fileExists(atPath: outsideSecret.path))

        let suite = "audit.theme.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = ThemeManager(defaults: defaults, storageDirectory: root.appendingPathComponent("Packs", isDirectory: true), assetStore: store)

        var crafted = ThemePack.builtInPacks[0]
        crafted.name = "路径测试"
        crafted.chrome.settingsCard.backgroundImageFilename = "../secret.txt"
        let jsonData = try JSONEncoder().encode(crafted)
        let imported = try manager.importPackJSON(jsonData, activateGlobal: false)
        #expect(imported.chrome.settingsCard.backgroundImageFilename == nil)

        // Corrupt non-image bytes renamed .gif must be rejected by both animation stores
        let launchStore = LaunchAnimationStore(defaults: defaults, directoryURL: root.appendingPathComponent("Launch", isDirectory: true))
        let loaderStore = LoadingAnimationStore(defaults: defaults, directoryURL: root.appendingPathComponent("Loader", isDirectory: true))
        let bogus = Data("not a real gif".utf8)
        #expect(throws: Error.self) {
            _ = try launchStore.importAnimatedImageData(bogus, fileExtension: "gif", name: "坏图")
        }
        #expect(throws: Error.self) {
            _ = try loaderStore.importAnimatedImageData(bogus, fileExtension: "gif", name: "坏图")
        }
    }

    @Test func cardVisualBackgroundModeMutualExclusionAndCanvasGlowDecode() throws {
        var card = SettingsCardThemeConfig()
        #expect(card.visualBackgroundMode == .glass)

        card.backgroundImageFilename = "tile.png"
        #expect(card.visualBackgroundMode == .texture)

        card.setVisualBackgroundMode(.nineSlice)
        #expect(card.visualBackgroundMode == .nineSlice)
        #expect(card.backgroundImageFilename == nil)
        #expect(card.nineSlice?.isEnabled == true)

        card.setVisualBackgroundMode(.texture)
        #expect(card.nineSlice?.isEnabled == false)

        card.setVisualBackgroundMode(.glass)
        #expect(card.visualBackgroundMode == .glass)
        #expect(card.backgroundImageFilename == nil)
        #expect(card.nineSlice?.isEnabled == false)

        // Legacy Schema v5 JSON omitting canvasGlowIntensity defaults cleanly to 0.0
        let legacyJSON = #"{"id":"legacy-v5","name":"旧包","baseSkin":"pureGlass","chrome":{"cardCornerRadius":16}}"#
        let decoded = try JSONDecoder().decode(ThemePack.self, from: Data(legacyJSON.utf8))
        #expect(decoded.chrome.canvasGlowIntensity == 0.0)

        // Out-of-range canvasGlowIntensity clamps to [0, 1]
        let clampedJSON = #"{"id":"glow-v5","name":"光晕","baseSkin":"pureGlass","chrome":{"canvasGlowIntensity":3.5}}"#
        let decodedGlow = try JSONDecoder().decode(ThemePack.self, from: Data(clampedJSON.utf8))
        #expect(decodedGlow.chrome.canvasGlowIntensity == 1.0)
    }

    @Test func cardOrnamentAndIconBadgeCSSResolutionAndRoundTrip() throws {
        var card = SettingsCardThemeConfig()
        card.ornamentCSS = ".card-ornament { width: 20px; height: 20px; border-top: 2px solid var(--accent); border-right: 2px solid var(--accent); }"
        card.iconBadgeCSS = ".icon-badge { background: linear-gradient(135deg, var(--accent), #222222); border-radius: 10px; color: #FFFFFF; }"

        let data = try JSONEncoder().encode(card)
        let decoded = try JSONDecoder().decode(SettingsCardThemeConfig.self, from: data)
        #expect(decoded.ornamentCSS == card.ornamentCSS)
        #expect(decoded.iconBadgeCSS == card.iconBadgeCSS)
        #expect(decoded.hasVisualCustomization)

        let compiled = CompiledCardSurfaceStyle.compile(
            settingsCard: decoded,
            isDarkAppearance: false,
            accent: .blue,
            inkPrimary: .black,
            inkSecondary: .gray,
            cardSurface: .white,
            cardBorder: .gray,
            cardBorderWidth: 0.8,
            cardOpacity: 1.0
        )
        #expect(compiled.ornamentCSSBlock?.borders.top.width == 2)
        #expect(compiled.ornamentCSSBlock?.borders.right.width == 2)
        #expect(compiled.iconBadgeCSSBlock?.backgroundGradient?.stops.count == 2)
        #expect(compiled.iconBadgeCSSBlock?.borderRadius == 10)
        #expect(compiled.iconBadgeCSSBlock?.color != nil)

        // Library CSS snippet with .god-comment scope still works when applied directly to iconBadgeCSS.
        let libBadge = ReaderCSSStyleSheet.resolveIconBadge(
            css: ".god-comment { border: 1.5px dashed var(--accent); border-radius: 999px; }",
            isDark: false
        )
        #expect(libBadge?.borders.top.style == .dashed)
        #expect(libBadge?.borderRadiusIsCapsule == true)

        // Unified customCSS: .card rules must not leak into ornament/badge unless explicit selectors exist.
        let cardOnly = ".card { border-radius: 22px; background: #F7FBFF; }"
        #expect(ReaderCSSStyleSheet.resolveCardOrnament(css: nil, fallbackCardCSS: cardOnly, isDark: false) == nil)
        #expect(ReaderCSSStyleSheet.resolveIconBadge(css: nil, fallbackCardCSS: cardOnly, isDark: false) == nil)

        let combined = cardOnly + "\n.card-ornament { width: 16px; height: 16px; border-top: 2px solid var(--accent); }\n.icon-badge { border-radius: 8px; border: 1px solid var(--accent); }"
        #expect(ReaderCSSStyleSheet.resolveCardOrnament(css: nil, fallbackCardCSS: combined, isDark: false)?.width == 16)
        #expect(ReaderCSSStyleSheet.resolveIconBadge(css: nil, fallbackCardCSS: combined, isDark: false)?.borderRadius == 8)

        // Transparent PNG data URI sticker embedded directly in ornamentCSS & iconBadgeCSS must decode cleanly.
        let stickerPNG = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { ctx in
            UIColor.systemCyan.withAlphaComponent(0.85).setFill()
            ctx.fill(CGRect(x: 2, y: 2, width: 12, height: 12))
        }.pngData()!
        let b64 = stickerPNG.base64EncodedString()
        let stickerOrnamentCSS = """
        .card-ornament { width: 44px; height: 44px; background-image: url("data:image/png;base64,\(b64)"); background-size: contain; background-position: center; background-repeat: no-repeat; }
        """
        let resolvedSticker = try #require(ReaderCSSStyleSheet.resolveCardOrnament(css: stickerOrnamentCSS, isDark: false))
        #expect(resolvedSticker.backgroundImageData == stickerPNG)
        #expect(resolvedSticker.backgroundSize == .contain)
        #expect(resolvedSticker.width == 44)

        let stickerBadgeCSS = """
        .icon-badge { background-image: url("data:image/png;base64,\(b64)"); background-size: contain; background-repeat: no-repeat; color: var(--accent); }
        """
        let resolvedBadge = try #require(ReaderCSSStyleSheet.resolveIconBadge(css: stickerBadgeCSS, isDark: false))
        #expect(resolvedBadge.backgroundImageData == stickerPNG)
        #expect(resolvedBadge.backgroundSize == .contain)

        // Verify the JSON template embedded in ThemeAIPromptHelper decodes as a valid Schema v5 ThemePack.
        let prompt = ThemeAIPromptHelper.buildGenerationPrompt()
        let startMarker = "```json\n"
        let endMarker = "\n```"
        let startIdx = try #require(prompt.range(of: startMarker)?.upperBound)
        let endIdx = try #require(prompt.range(of: endMarker, range: startIdx..<prompt.endIndex)?.lowerBound)
        let templateJSON = String(prompt[startIdx..<endIdx])
        let decodedPromptPack = try JSONDecoder().decode(ThemePack.self, from: Data(templateJSON.utf8))
        #expect(decodedPromptPack.version == ThemePack.schemaVersion)
        #expect(ReaderCSSStyleSheet.resolveCardOrnament(css: decodedPromptPack.chrome.settingsCard.ornamentCSS, isDark: false)?.backgroundSVGXML != nil)
        #expect(decodedPromptPack.resolvedReaderCSS(isDark: false).commentBubble.backgroundSVGXML != nil)

        // Verify full AI_THEME_PROMPT_GUIDE.md is bundled in app resources and exports cleanly.
        let fullGuide = ThemeAIPromptHelper.loadBundledFullGuide()
        #expect(fullGuide.contains("Schema v5"))
        #expect(fullGuide.contains("themeAIGuide"))
        #expect(fullGuide.count > 10_000)
        let exportedURL = try ThemeAIPromptHelper.exportGuideMarkdownFile()
        defer { try? FileManager.default.removeItem(at: exportedURL) }
        #expect(FileManager.default.fileExists(atPath: exportedURL.path))
    }

    @MainActor
    @Test func deletePackOptionallyDeletesImportedAssetsWhileProtectingSharedFiles() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("theme-delete-assets-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let store = ThemeAssetStore(directoryURL: root.appendingPathComponent("Assets", isDirectory: true))
        let suite = "theme.delete.assets.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = ThemeManager(defaults: defaults, storageDirectory: root.appendingPathComponent("Packs", isDirectory: true), assetStore: store)

        let png = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let exclusiveWall = try store.saveImage(from: png)
        let sharedWall = try store.saveImage(from: png)
        let unrelatedWall = try store.saveImage(from: png)

        var packA = try manager.duplicatePack(ThemePack.builtInPacks[0], name: "主题A")
        packA.chrome.backgroundImageFilename = exclusiveWall
        packA.chrome.darkBackgroundImageFilename = sharedWall
        var packB = try manager.duplicatePack(ThemePack.builtInPacks[0], name: "主题B")
        packB.chrome.backgroundImageFilename = sharedWall
        var packKeep = try manager.duplicatePack(ThemePack.builtInPacks[0], name: "保留素材主题")
        packKeep.chrome.backgroundImageFilename = unrelatedWall

        #expect(manager.updatePack(packA, pruneOrphans: false))
        #expect(manager.updatePack(packB, pruneOrphans: false))
        #expect(manager.updatePack(packKeep, pruneOrphans: false))

        _ = manager.collectAssetsIntoLibrary(from: packA)
        _ = manager.collectAssetsIntoLibrary(from: packKeep)
        let summaryA = manager.associatedAssetsSummary(for: packA, attachmentProviders: [])
        #expect(summaryA.libraryAssetIDs.count == 2)

        // 1) Keep imported assets when deleteImportedAssets == false
        #expect(manager.deletePack(packKeep.id, deleteImportedAssets: false, attachmentProviders: []))
        let afterKeep = store.libraryAssets(kind: nil, includeBuiltInSVG: false)
        #expect(afterKeep.contains { $0.filename == unrelatedWall })
        #expect(store.fileURL(for: unrelatedWall) != nil)

        // 2) Delete imported assets when deleteImportedAssets == true, preserving disk files still referenced by Pack B
        #expect(manager.deletePack(packA.id, deleteImportedAssets: true, attachmentProviders: []))
        let afterDelete = store.libraryAssets(kind: nil, includeBuiltInSVG: false)
        #expect(!afterDelete.contains { $0.sourcePackID == packA.id })
        #expect(afterDelete.contains { $0.filename == unrelatedWall })
        #expect(store.fileURL(for: exclusiveWall) == nil)
        #expect(store.fileURL(for: sharedWall) != nil)
    }

    @MainActor
    @Test func deferredPackUpdateFlushesCleanlyAndCardAndTabClampsMatchSliders() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("theme-defer-flush-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let store = ThemeAssetStore(directoryURL: root.appendingPathComponent("Assets", isDirectory: true))
        let suite = "theme.defer.flush.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = ThemeManager(defaults: defaults, storageDirectory: root.appendingPathComponent("Packs", isDirectory: true), assetStore: store)

        var pack = try manager.duplicatePack(ThemePack.builtInPacks[0], name: "顺滑测试")
        pack.chrome.cardCornerRadius = 30
        pack.chrome.cardOpacity = 0.45
        pack.chrome.backgroundImageFilename = "global.jpg"
        pack.chrome.backgroundBlur = 32
        pack.chrome.backgroundOverlayOpacity = 0.0
        pack.chrome.tabWallpaperOverrides["bookshelf"] = TabWallpaperOverride(blur: 14, overlayOpacity: 0.35)

        // Deferred live drag update reflects immediately in memory without sync disk write, then persists on flush.
        #expect(manager.updatePack(pack, pruneOrphans: false, deferDiskWrite: true))
        let livePalette = manager.resolvedPalette(colorScheme: .light)
        #expect(livePalette.cardCornerRadius == 30)
        #expect(abs(livePalette.cardOpacity - 0.45) < 0.001)
        #expect(livePalette.backgroundBlur == 32)
        #expect(abs(livePalette.backgroundOverlayOpacity - 0.0) < 0.001)

        // Per-tab blur/overlay overrides apply even when the tab reuses the global wallpaper image.
        let resolvedTab = pack.chrome.resolvedBackgroundImage(forTabKey: "bookshelf", isDark: false)
        #expect(resolvedTab.filename == "global.jpg")
        #expect(resolvedTab.blur == 14)
        #expect(abs(resolvedTab.overlayOpacity - 0.35) < 0.001)

        manager.flushPendingPackPersistence()
        let reloaded = ThemeManager(defaults: defaults, storageDirectory: root.appendingPathComponent("Packs", isDirectory: true), assetStore: store)
        let saved = try #require(reloaded.customPacks.first(where: { $0.id == pack.id }))
        #expect(saved.chrome.cardCornerRadius == 30)
        #expect(abs(saved.chrome.cardOpacity - 0.45) < 0.001)
    }

    @MainActor
    @Test func themeManagerCacheHitAndImmediateInvalidationOnRoutingMutations() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("theme-cache-inv-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let store = ThemeAssetStore(directoryURL: root.appendingPathComponent("Assets", isDirectory: true))
        let suite = "theme.cache.inv.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let manager = ThemeManager(defaults: defaults, storageDirectory: root.appendingPathComponent("Packs", isDirectory: true), assetStore: store)
        let pureGlassID = ThemePack.builtInID(for: .pureGlass)
        let celadonID = ThemePack.builtInID(for: .mistCeladon)
        let midnightID = ThemePack.builtInID(for: .midnightPrism)

        // 1. Repeated lookups hit cache and stay identical to compiledSnapshot(for:).
        manager.selectPack(pureGlassID)
        let purePack = manager.effectivePack(for: .light)
        let snap1 = manager.compiledSnapshot(for: purePack).appearance(for: .light)
        let pal1 = manager.resolvedPalette(colorScheme: .light)
        let readerPal1 = manager.resolvedReaderPalette(colorScheme: .light)
        #expect(purePack.id == pureGlassID)
        #expect(manager.effectivePack(for: .light).id == pureGlassID)
        #expect(pal1.skinKind == snap1.palette.skinKind)
        #expect(UIColor(pal1.accent).hexString == UIColor(snap1.palette.accent).hexString)
        #expect(readerPal1.skinKind == snap1.palette.skinKind)
        #expect(UIColor(readerPal1.accent).hexString == UIColor(snap1.palette.accent).hexString)
        #expect(manager.resolvedReaderCSS(colorScheme: .light) == snap1.readerCSS)

        // 2. Changing activePackID invalidates global & default reader cache immediately.
        manager.activePackID = celadonID
        let celadonPack = manager.effectivePack(for: .light)
        let snap2 = manager.compiledSnapshot(for: celadonPack).appearance(for: .light)
        let pal2 = manager.resolvedPalette(colorScheme: .light)
        #expect(celadonPack.id == celadonID)
        #expect(manager.effectiveReaderPack(for: .light).id == celadonID)
        #expect(pal2.skinKind == snap2.palette.skinKind)
        #expect(UIColor(pal2.accent).hexString == UIColor(snap2.palette.accent).hexString)

        // 3. Changing readerPackID invalidates reader route without altering global pack.
        manager.readerPackID = midnightID
        let midnightPack = manager.effectiveReaderPack(for: .dark)
        let snap3 = manager.compiledSnapshot(for: midnightPack).appearance(for: .dark)
        let readerPal3 = manager.resolvedReaderPalette(colorScheme: .dark)
        #expect(manager.effectivePack(for: .light).id == celadonID)
        #expect(manager.effectiveReaderPack(for: .light).id == midnightID)
        #expect(readerPal3.skinKind == snap3.palette.skinKind)
        #expect(UIColor(readerPal3.accent).hexString == UIColor(snap3.palette.accent).hexString)

        // 4. Changing activeBookOverrideID invalidates immediately for bound book.
        let bookID = UUID()
        manager.bindTheme(pureGlassID, for: bookID)
        manager.activeBookOverrideID = bookID
        #expect(manager.effectivePack(for: .light).id == pureGlassID)
        #expect(manager.effectiveReaderPack(for: .light).id == pureGlassID)
        manager.activeBookOverrideID = nil
        #expect(manager.effectivePack(for: .light).id == celadonID)
        #expect(manager.effectiveReaderPack(for: .light).id == midnightID)

        // 5. Updating customPacks invalidates cachedAllPacks, palette, and CSS immediately.
        var custom = try manager.duplicatePack(ThemePack.builtInPacks[0], name: "缓存测试主题")
        custom.chrome.cardCornerRadius = 12
        custom.chrome.accentHex = "#2A6F5B"
        #expect(manager.updatePack(custom, pruneOrphans: false))
        manager.selectPack(custom.id)
        manager.readerPackID = nil
        #expect(manager.allPacks.contains(where: { $0.id == custom.id }))
        #expect(manager.resolvedPalette(colorScheme: .light).cardCornerRadius == 12)

        custom.chrome.cardCornerRadius = 26
        custom.chrome.accentHex = "#B83D2B"
        #expect(manager.updatePack(custom, pruneOrphans: false))
        #expect(manager.resolvedPalette(colorScheme: .light).cardCornerRadius == 26)
        #expect(manager.resolvedReaderPalette(colorScheme: .light).cardCornerRadius == 26)
    }

    @Test func ornamentDisplayModeDefaultsToCornerPerchOnLegacyJSONAndRoundTrips() throws {
        // Legacy JSON missing `ornamentDisplayMode` must decode safely to `.cornerPerch`
        let legacyJSON = #"{"decorationPosition":"topTrailing","cardOpacity":0.9}"#
        let legacy = try JSONDecoder().decode(SettingsCardThemeConfig.self, from: Data(legacyJSON.utf8))
        #expect(legacy.ornamentDisplayMode == .cornerPerch)

        // All 3 modes round-trip through Codable and compile into CompiledCardSurfaceStyle
        for mode in SettingsCardOrnamentDisplayMode.allCases {
            var cfg = SettingsCardThemeConfig(decorationPosition: .topTrailing, ornamentDisplayMode: mode)
            let encoded = try JSONEncoder().encode(cfg)
            let decoded = try JSONDecoder().decode(SettingsCardThemeConfig.self, from: encoded)
            #expect(decoded.ornamentDisplayMode == mode)

            let compiled = CompiledCardSurfaceStyle.compile(
                settingsCard: cfg,
                isDarkAppearance: false,
                accent: .accentColor,
                inkPrimary: .primary,
                inkSecondary: .secondary,
                cardSurface: .white,
                cardBorder: .gray,
                cardBorderWidth: 0.8,
                cardOpacity: 1.0
            )
            #expect(compiled.ornamentDisplayMode == mode)
            cfg.ornamentDisplayMode = .cornerPerch
        }
    }

    @Test @MainActor func themeBadgeImageFilenameRoundTripsThroughArchiveAndAssetTracking() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("theme-badge-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let srcAssets = ThemeAssetStore(directoryURL: root.appendingPathComponent("src", isDirectory: true))
        let dstAssets = ThemeAssetStore(directoryURL: root.appendingPathComponent("dst", isDirectory: true))

        let png = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).pngData { ctx in
            UIColor.systemRed.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        }
        let saved = try srcAssets.saveImage(from: png)

        var pack = ThemePack.builtInPacks[0]
        pack.isBuiltIn = false
        pack.chrome.themeBadgeImageFilename = saved
        #expect(pack.referencedAssetFilenames.contains(saved))

        let archiveURL = try ThemeArchiveService.exportArchive(pack: pack, assetStore: srcAssets)
        defer { try? FileManager.default.removeItem(at: archiveURL) }

        let restored = try ThemeArchiveService.importArchive(from: archiveURL, assetStore: dstAssets)
        let restoredBadge = try #require(restored.chrome.themeBadgeImageFilename)
        #expect(dstAssets.fileURL(for: restoredBadge) != nil)
    }

    @Test @MainActor func onlineThemeStoreInPlaceUpdatePreservesPackIDDetectsLocalEditsAndParsesDeepLink() throws {
        // 1. Catalog URL normalization & deep link route parsing
        #expect(ThemeStoreClient.normalizedCatalogURL(from: "themes.example.com") == "https://themes.example.com/catalog.json")
        #expect(ThemeStoreClient.normalizedCatalogURL(from: "https://themes.example.com/catalog.json") == "https://themes.example.com/catalog.json")
        #expect(ThemeStoreClient.normalizedCatalogURL(from: "ftp://invalid.host") == nil)

        let deepURL = URL(string: "guanye://theme/install?catalog=https%3A%2F%2Fthemes.example.com%2Fcatalog.json&id=hanmei-01")!
        let parsedRoute = try #require(AppIntentRoute.themeInstallRequest(from: deepURL))
        #expect(parsedRoute.catalogURL == "https://themes.example.com/catalog.json")
        #expect(parsedRoute.themeID == "hanmei-01")

        // 2. Export v1 & v2 archives and verify in-place update keeps ThemePack.id + tracks local edits
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("theme-hub-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let suite = "theme.hub.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let srcAssets = ThemeAssetStore(directoryURL: root.appendingPathComponent("srcAssets", isDirectory: true))
        let dstAssets = ThemeAssetStore(directoryURL: root.appendingPathComponent("dstAssets", isDirectory: true))
        let manager = ThemeManager(defaults: defaults, storageDirectory: root.appendingPathComponent("packs", isDirectory: true), assetStore: dstAssets)

        var v1Source = ThemePack.builtInPacks[0]
        v1Source.isBuiltIn = false
        v1Source.name = "寒梅映雪"
        v1Source.tagline = "第一版"
        let v1URL = try ThemeArchiveService.exportArchive(pack: v1Source, assetStore: srcAssets)
        defer { try? FileManager.default.removeItem(at: v1URL) }

        var v2Source = v1Source
        v2Source.tagline = "第二版优化对比度"
        let v2URL = try ThemeArchiveService.exportArchive(pack: v2Source, assetStore: srcAssets)
        defer { try? FileManager.default.removeItem(at: v2URL) }

        let catalogURL = "https://themes.example.com/catalog.json"
        let v1Meta = ThemeRemoteSourceMetadata(
            catalogBaseURL: catalogURL,
            remoteID: "hanmei-01",
            installedRevision: 1,
            installedSHA256: try ThemeStoreClient.computeSHA256Hex(fileURL: v1URL),
            author: "槐橘",
            changelog: "首次发布"
        )
        let installedV1 = try manager.installOrUpdateRemotePackArchive(
            from: v1URL,
            remoteMetadata: v1Meta,
            replaceExistingPackID: nil,
            assetStore: dstAssets,
            activateGlobal: true
        )
        let originalLocalID = installedV1.pack.id
        #expect(installedV1.pack.remoteSource?.installedRevision == 1)
        #expect(installedV1.pack.remoteSource?.hasLocalEdits == false)

        // Simulate user editing the installed remote theme locally -> hasLocalEdits flips to true
        var edited = installedV1.pack
        edited.tagline = "用户自己微调的简介"
        #expect(manager.updatePack(edited))
        let afterEdit = try #require(manager.customPacks.first(where: { $0.id == originalLocalID }))
        #expect(afterEdit.remoteSource?.hasLocalEdits == true)

        // Simulate remote catalog advertising v2 -> ThemeStoreClient detects update
        let storeClient = ThemeStoreClient(defaults: defaults)
        #expect(storeClient.activeSource?.catalogURL == "https://themes.huaiju.xyz/catalog.json")
        #expect(storeClient.activeSource?.isBuiltIn == true)
        storeClient.removeSource(id: ThemeStoreClient.defaultOfficialSource.id)
        #expect(storeClient.sources.contains(where: { $0.id == ThemeStoreClient.defaultOfficialSource.id }))
        storeClient.catalogsByURL[catalogURL] = ThemeStoreCatalogPayload(
            catalogVersion: 1,
            hubName: "测试广场",
            updatedAt: "2026-12-24T12:00:00Z",
            themes: [
                ThemeStoreCatalogItem(
                    id: "hanmei-01",
                    name: "寒梅映雪",
                    tagline: "第二版优化对比度",
                    author: "槐橘",
                    authorId: "u1",
                    baseSkin: "pureGlass",
                    accentHex: "#B43E32",
                    canvasLightHex: "#F7F5F0",
                    canvasDarkHex: "#141518",
                    tags: ["国风"],
                    revision: 2,
                    minAppSchema: 5,
                    changelog: "优化深色模式对比度",
                    previewImages: [],
                    downloadURL: "https://themes.example.com/api/v1/themes/hanmei-01/download?rev=2",
                    fileSizeBytes: 1024,
                    sha256: try ThemeStoreClient.computeSHA256Hex(fileURL: v2URL),
                    downloads: 12,
                    updatedAt: "2026-12-24T12:00:00Z"
                )
            ]
        )
        let updates = storeClient.availableUpdates(for: manager.customPacks)
        #expect(updates.count == 1)
        #expect(updates[0].installedRevision == 1)
        #expect(updates[0].remoteItem.revision == 2)
        #expect(updates[0].hasLocalEdits == true)

        // In-place update must preserve originalLocalID and reset hasLocalEdits = false
        let v2Meta = ThemeRemoteSourceMetadata(
            catalogBaseURL: catalogURL,
            remoteID: "hanmei-01",
            installedRevision: 2,
            installedSHA256: try ThemeStoreClient.computeSHA256Hex(fileURL: v2URL),
            author: "槐橘",
            changelog: "优化深色模式对比度"
        )
        let updatedV2 = try manager.installOrUpdateRemotePackArchive(
            from: v2URL,
            remoteMetadata: v2Meta,
            replaceExistingPackID: originalLocalID,
            assetStore: dstAssets,
            activateGlobal: true
        )
        #expect(updatedV2.pack.id == originalLocalID)
        #expect(updatedV2.pack.tagline == "第二版优化对比度")
        #expect(updatedV2.pack.remoteSource?.installedRevision == 2)
        #expect(updatedV2.pack.remoteSource?.hasLocalEdits == false)
        #expect(storeClient.availableUpdates(for: manager.customPacks).isEmpty)
    }

    @Test @MainActor func onlineThemeStoreDecodesAndInstallsBubbleWidgetAndBookDetailResources() throws {
        // 1. Decode catalog JSON with mixed categories + legacy omitted kind
        let catalogJSON = """
        {
          "catalogVersion": 1,
          "hubName": "观页主题广场",
          "updatedAt": "2026-12-24T12:00:00Z",
          "themes": [
            {
              "id": "legacy-theme",
              "name": "旧版主题",
              "tagline": "",
              "author": "A",
              "tags": [],
              "revision": 1,
              "changelog": "init",
              "previewImages": [],
              "downloadURL": "https://themes.huaiju.xyz/api/v1/themes/legacy-theme/download",
              "fileSizeBytes": 128,
              "sha256": "",
              "downloads": 0,
              "updatedAt": "2026-12-24T12:00:00Z"
            },
            {
              "id": "cloud-bubble",
              "kind": "bubble",
              "fileExt": "css",
              "name": "云朵气泡",
              "tagline": "透明云朵",
              "author": "A",
              "tags": ["气泡"],
              "revision": 1,
              "changelog": "init",
              "previewImages": [],
              "downloadURL": "https://themes.huaiju.xyz/api/v1/themes/cloud-bubble/download",
              "fileSizeBytes": 64,
              "sha256": "",
              "downloads": 0,
              "updatedAt": "2026-12-24T12:00:00Z"
            },
            {
              "id": "daily-card",
              "kind": "widget",
              "fileExt": "guanyewidget.json",
              "name": "书斋打卡签",
              "tagline": "今日阅读",
              "author": "A",
              "tags": ["手帐小组件"],
              "revision": 1,
              "changelog": "init",
              "previewImages": [],
              "downloadURL": "https://themes.huaiju.xyz/api/v1/themes/daily-card/download",
              "fileSizeBytes": 256,
              "sha256": "",
              "downloads": 0,
              "updatedAt": "2026-12-24T12:00:00Z"
            },
            {
              "id": "classic-detail",
              "kind": "bookDetail",
              "fileExt": "guanyedetail.json",
              "name": "古籍函套详情卡",
              "tagline": "经典布局",
              "author": "A",
              "tags": ["书籍详情页"],
              "revision": 1,
              "changelog": "init",
              "previewImages": [],
              "downloadURL": "https://themes.huaiju.xyz/api/v1/themes/classic-detail/download",
              "fileSizeBytes": 256,
              "sha256": "",
              "downloads": 0,
              "updatedAt": "2026-12-24T12:00:00Z"
            }
          ]
        }
        """
        let decoded = try JSONDecoder().decode(ThemeStoreCatalogPayload.self, from: Data(catalogJSON.utf8))
        #expect(decoded.themes.count == 4)
        #expect(decoded.themes[0].resolvedKind == .theme)
        #expect(decoded.themes[0].resolvedFileExtension == "qtheme")
        #expect(decoded.themes[1].resolvedKind == .bubble)
        #expect(decoded.themes[2].resolvedKind == .widget)
        #expect(decoded.themes[3].resolvedKind == .bookDetail)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hub-res-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let suite = "hub.res.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let assetStore = ThemeAssetStore(directoryURL: root.appendingPathComponent("assets", isDirectory: true))
        let manager = ThemeManager(defaults: defaults, storageDirectory: root.appendingPathComponent("packs", isDirectory: true), assetStore: assetStore)
        let settings = ReaderSettingsStore(defaults: defaults)
        let widgetStore = JournalWidgetStore(defaults: defaults, storageDirectory: root.appendingPathComponent("widgets", isDirectory: true))
        let detailStore = BookDetailTemplateStore(storageURL: root.appendingPathComponent("detail/templates.json"))

        // 2. Bubble CSS install -> ThemeAssetStore (.commentBubble)
        let bubbleURL = root.appendingPathComponent("cloud.css")
        try ".comment-bubble { background: #eef4ff; border-radius: 12px; }".write(to: bubbleURL, atomically: true, encoding: .utf8)
        let bubbleMsg = try ThemeStoreClient.commitDownloadedResource(
            at: bubbleURL,
            item: decoded.themes[1],
            catalogURL: "https://themes.huaiju.xyz/catalog.json",
            themeManager: manager,
            settings: settings,
            widgetStore: widgetStore,
            bookDetailStore: detailStore
        )
        #expect(bubbleMsg.contains("云朵气泡"))
        let savedBubbles = assetStore.libraryAssets(kind: .css, includeBuiltInSVG: false)
        #expect(savedBubbles.contains(where: { $0.cssScope == .commentBubble }))

        // 3. Journal widget install -> JournalWidgetStore
        let widgetURL = root.appendingPathComponent("daily.guanyewidget.json")
        let starterWidget = try #require(JournalWidgetStore.starterWidgets.first)
        var customWidget = starterWidget
        customWidget.id = "remote.test.daily.\(UUID().uuidString)"
        customWidget.name = "书斋打卡签"
        let widgetData = try JSONEncoder().encode(customWidget)
        try widgetData.write(to: widgetURL)
        let widgetMsg = try ThemeStoreClient.commitDownloadedResource(
            at: widgetURL,
            item: decoded.themes[2],
            catalogURL: "https://themes.huaiju.xyz/catalog.json",
            themeManager: manager,
            settings: settings,
            widgetStore: widgetStore,
            bookDetailStore: detailStore
        )
        #expect(widgetMsg.contains("书斋打卡签"))
        #expect(widgetStore.customWidgets.contains(where: { $0.name == "书斋打卡签" }))

        // 4. Book detail template install -> BookDetailTemplateStore
        let detailURL = root.appendingPathComponent("classic.guanyedetail.json")
        let detailJSON = """
        {
          "format": "guanye.bookDetailTemplate.v1",
          "name": "古籍函套详情卡",
          "tagline": "经典布局",
          "config": {
            "layoutStyle": "editorial"
          }
        }
        """
        try detailJSON.write(to: detailURL, atomically: true, encoding: .utf8)
        let detailMsg = try ThemeStoreClient.commitDownloadedResource(
            at: detailURL,
            item: decoded.themes[3],
            catalogURL: "https://themes.huaiju.xyz/catalog.json",
            themeManager: manager,
            settings: settings,
            widgetStore: widgetStore,
            bookDetailStore: detailStore
        )
        #expect(detailMsg.contains("古籍函套详情卡"))
        #expect(detailStore.userTemplates.contains(where: { $0.name == "古籍函套详情卡" }))
    }

    @Test @MainActor func onlineThemeStoreSecurityGuardsAndShareCodeBombCapAndBundledGuide() async throws {
        // 1. Public HTTP and private LAN URLs are rejected; HTTPS public and localhost dev are accepted.
        #expect(ThemeStoreClient.normalizedCatalogURL(from: "http://evil.example/catalog.json") == nil)
        #expect(ThemeStoreClient.normalizedCatalogURL(from: "https://192.168.1.1/catalog.json") == nil)
        #expect(ThemeStoreClient.normalizedCatalogURL(from: "http://127.0.0.1:8787") == "http://127.0.0.1:8787/catalog.json")
        #expect(ThemeStoreClient.normalizedCatalogURL(from: "https://themes.huaiju.xyz") == "https://themes.huaiju.xyz/catalog.json")

        // 2. Empty SHA-256 fails closed before network download.
        let suite = "theme.sec.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = ThemeStoreClient(defaults: defaults)
        let missingHashItem = ThemeStoreCatalogItem(
            id: "bad-hash",
            name: "测试",
            tagline: "",
            author: "a",
            authorId: nil,
            baseSkin: "pureGlass",
            accentHex: nil,
            canvasLightHex: nil,
            canvasDarkHex: nil,
            tags: [],
            revision: 1,
            minAppSchema: 5,
            changelog: "",
            previewImages: [],
            downloadURL: "https://themes.huaiju.xyz/api/v1/themes/bad/download",
            fileSizeBytes: 100,
            sha256: "",
            downloads: 0,
            updatedAt: "2026-12-25T00:00:00Z"
        )
        do {
            _ = try await client.downloadVerifiedArchive(for: missingHashItem)
            Issue.record("Expected empty SHA-256 to be rejected")
        } catch let err as ThemeStoreError {
            if case .sha256Mismatch = err { } else {
                Issue.record("Unexpected error: \(err)")
            }
        }

        // 3. Oversized share-code zlib bomb is rejected.
        let bombPlain = Data(repeating: 0x41, count: 4 * 1024 * 1024)
        let bombCompressed = try (bombPlain as NSData).compressed(using: .zlib) as Data
        let bombCode = ThemePackagePipeline.shareCodePrefix + bombCompressed.base64EncodedString()
        #expect(throws: Error.self) {
            _ = try ThemePackagePipeline.stageShareCode(bombCode)
        }

        // 4. Canonical AI Theme Guide is bundled and readable.
        let guide = ThemeAIPromptHelper.loadBundledFullGuide()
        #expect(guide.count > 10_000)
    }

    @Test @MainActor func hubAccountCookieParsingPreviewManifestAndMultipartPublishBuilder() {
        let token = ThemeStoreClient.extractSessionToken(
            fromSetCookie: "guanye_hub_session=abc123token; Path=/; HttpOnly; Secure; SameSite=Lax"
        )
        #expect(token == "abc123token")
        #expect(ThemeStoreClient.extractSessionToken(fromSetCookie: "other=1") == nil)

        let pack = ThemePack.builtInPacks[0]
        let manifest = ThemeStoreClient.buildPreviewManifest(for: pack)
        #expect(manifest.lightBg?.hasPrefix("#") == true)
        #expect(manifest.darkBg?.hasPrefix("#") == true)
        #expect(manifest.lightAccent?.hasPrefix("#") == true)

        let body = ThemeStoreClient.buildMultipartBody(
            fields: [("kind", "theme"), ("name", "测试主题")],
            files: [
                ThemeStoreMultipartFile(
                    fieldName: "archive",
                    fileName: "test.qtheme",
                    mimeType: "application/octet-stream",
                    data: Data("PK\u{03}\u{04}".utf8)
                )
            ],
            boundary: "TestBoundary123"
        )
        let text = String(decoding: body, as: UTF8.self)
        #expect(text.contains("--TestBoundary123"))
        #expect(text.contains("name=\"kind\"\r\n\r\ntheme"))
        #expect(text.contains("filename=\"test.qtheme\""))
        #expect(text.contains("--TestBoundary123--"))

        let shareURL = ThemeStoreClient.sharePageURL(
            themeID: "song-ink",
            catalogURL: "https://themes.huaiju.xyz/catalog.json"
        )
        #expect(shareURL?.absoluteString == "https://themes.huaiju.xyz/t/song-ink")
    }
}
