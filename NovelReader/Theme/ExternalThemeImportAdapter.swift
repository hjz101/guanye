import Foundation
import UIKit

/// Adapter that detects and converts external third-party theme archives into native Guanye `ThemePack`s:
/// 1. Red Reader `.red` archives (magic header `RED\x04` followed by ZIP payload)
/// 2. Leaflow `.qitheme` archives (ZIP containing `manifest.json` without `theme.json`)
/// 3. Leaflow `.qipreset` reader preset archives (ZIP containing `manifest.json` with `preset` object)
enum ExternalThemeImportAdapter {
    static let redMagicHeader = Data([0x52, 0x45, 0x44, 0x04]) // "RED\x04"
    static let maximumRedArchiveBytes: Int64 = 80 * 1024 * 1024


    // MARK: - Format Detection

    static func isRedThemeFile(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 4) else { return false }
        return header == redMagicHeader
    }

    /// Normalizes `#RGB`, `#RRGGBB`, or `#AARRGGBB` into `#RRGGBB` uppercase.
    static func normalizeHexColor(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard !stripped.isEmpty, stripped.allSatisfy(\.isHexDigit) else { return nil }
        switch stripped.count {
        case 3:
            let expanded = stripped.map { "\($0)\($0)" }.joined()
            return "#" + expanded.uppercased()
        case 6:
            return "#" + stripped.uppercased()
        case 8:
            return "#" + String(stripped.suffix(6)).uppercased()
        default:
            return nil
        }
    }

    // MARK: - Red (.red) Import

    private struct RedThemeJSON: Decodable {
        let name: String
        let light: RedModeColors
        let dark: RedModeColors?
    }

    private struct RedModeColors: Decodable {
        let primaryColor: String?
        let backgroundColor: String?
        let foregroundColor: String?
        let cardColor: String?
        let borderColor: String?
        let accentColor: String?
        let backgroundImage: String?
        let coverGalleryId: String?
        let navbarPackId: String?
        let readerColorSchemaId: String?
        let customSplashId: String?
        let cardRadius: Double?
    }

    private struct RedReaderSchema: Decodable {
        let backgroundColor: String?
        let textColor: String?
        let backgroundImage: String?
    }

    private static let redTabToIconSlot: [(redKey: String, slot: ThemeIconSlot)] = [
        ("bookshelf", .tabBookshelf),
        ("home", .tabDiscover),
        ("feature", .tabSearch),
        ("statistics", .tabJournal),
        ("settings", .tabSettings)
    ]

    @MainActor
    static func importRedArchive(
        from fileURL: URL,
        assetStore: ThemeAssetStore = .shared,
        launchStore: LaunchAnimationStore? = nil,
        activateLaunchStoreImmediately: Bool = true
    ) throws -> ThemeArchiveImportResult {
        let didAccess = fileURL.startAccessingSecurityScopedResource()
        defer { if didAccess { fileURL.stopAccessingSecurityScopedResource() } }

        let fileSize: Int64? = { () -> Int64? in
            if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                return Int64(size)
            }
            if let attrSize = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size]) as? NSNumber {
                return attrSize.int64Value
            }
            return nil
        }()
        if let fileSize, fileSize > maximumRedArchiveBytes {
            throw NSError(
                domain: "ExternalThemeImportAdapter",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: ".red 主题包体积超过 80 MB 限制"]
            )
        }

        var rawData = try Data(contentsOf: fileURL)
        guard Int64(rawData.count) <= maximumRedArchiveBytes else {
            throw NSError(
                domain: "ExternalThemeImportAdapter",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: ".red 主题包体积超过 80 MB 限制"]
            )
        }
        guard rawData.count > 4, rawData.prefix(4) == redMagicHeader else {
            throw NSError(domain: "ExternalThemeImportAdapter", code: 1, userInfo: [NSLocalizedDescriptionKey: "无效的 .red 主题文件头"])
        }
        rawData.removeFirst(4)

        let fm = FileManager.default
        let tempZip = fm.temporaryDirectory.appendingPathComponent("guanye_red_\(UUID().uuidString).zip")
        let extractDir = fm.temporaryDirectory.appendingPathComponent("guanye_red_extract_\(UUID().uuidString)", isDirectory: true)
        try rawData.write(to: tempZip, options: .atomic)
        defer {
            try? fm.removeItem(at: tempZip)
            try? fm.removeItem(at: extractDir)
        }

        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
        try ThemeArchiveService.safelyExtractArchive(at: tempZip, to: extractDir)

        guard let manifestURL = findFile(named: "theme.json", in: extractDir) else {
            throw NSError(domain: "ExternalThemeImportAdapter", code: 2, userInfo: [NSLocalizedDescriptionKey: ".red 主题包缺少 theme.json"])
        }
        let rootDir = manifestURL.deletingLastPathComponent()
        let redTheme = try JSONDecoder().decode(RedThemeJSON.self, from: Data(contentsOf: manifestURL))

        var chrome = ChromeThemeConfig()
        chrome.accentHex = normalizeHexColor(redTheme.light.accentColor ?? redTheme.light.primaryColor)
        chrome.canvasTintHex = normalizeHexColor(redTheme.light.backgroundColor)
        chrome.cardSurfaceHex = normalizeHexColor(redTheme.light.cardColor)
        chrome.inkPrimaryHex = normalizeHexColor(redTheme.light.foregroundColor)
        chrome.cardBorderHex = normalizeHexColor(redTheme.light.borderColor)

        if let dark = redTheme.dark {
            chrome.darkAccentHex = normalizeHexColor(dark.accentColor ?? dark.primaryColor)
            chrome.darkCanvasTintHex = normalizeHexColor(dark.backgroundColor)
            chrome.darkCardSurfaceHex = normalizeHexColor(dark.cardColor)
            chrome.darkInkPrimaryHex = normalizeHexColor(dark.foregroundColor)
            chrome.darkCardBorderHex = normalizeHexColor(dark.borderColor)
        }
        if let radius = redTheme.light.cardRadius, radius.isFinite {
            chrome.cardCornerRadius = min(max(radius, 6), 32)
        }

        // Light & Dark global wallpapers
        let lightBgFile = rootDir.appendingPathComponent("light/theme_bg.img")
        if isSafeFile(lightBgFile, inside: extractDir),
           let data = try? Data(contentsOf: lightBgFile), !data.isEmpty,
           let saved = try? assetStore.saveImage(from: data) {
            chrome.backgroundImageFilename = saved
            chrome.backgroundOverlayOpacity = 0.35
        }
        let darkBgFile = rootDir.appendingPathComponent("dark/theme_bg.img")
        if isSafeFile(darkBgFile, inside: extractDir),
           let data = try? Data(contentsOf: darkBgFile), !data.isEmpty,
           let saved = try? assetStore.saveImage(from: data) {
            chrome.darkBackgroundImageFilename = saved
        }

        // Cover gallery -> default cover pool
        if let coverId = redTheme.light.coverGalleryId,
           let coverDir = resolveAssetSubdir(root: rootDir, extractDir: extractDir, category: "cover_gallery", id: coverId) {
            let covers = importImagesInDirectory(coverDir, inside: extractDir, assetStore: assetStore, limit: 12)
            if !covers.isEmpty { chrome.defaultCoverLightFilenames = covers }
        }
        if let darkCoverId = redTheme.dark?.coverGalleryId,
           let coverDir = resolveAssetSubdir(root: rootDir, extractDir: extractDir, category: "cover_gallery", id: darkCoverId) {
            let covers = importImagesInDirectory(coverDir, inside: extractDir, assetStore: assetStore, limit: 12)
            if !covers.isEmpty { chrome.defaultCoverDarkFilenames = covers }
        }

        // Navbar pack -> Tab icon overrides (normal + selected states)
        var iconOverrides: [String: ThemeIconOverride] = [:]
        if let navId = redTheme.light.navbarPackId,
           let navDir = resolveAssetSubdir(root: rootDir, extractDir: extractDir, category: "navbar_pack", id: navId) {
            for (redKey, slot) in redTabToIconSlot {
                let normalURL = navDir.appendingPathComponent("\(redKey)_normal.png")
                let selectedURL = navDir.appendingPathComponent("\(redKey)_selected.png")
                let savedNormal: String? = {
                    guard isSafeFile(normalURL, inside: extractDir),
                          let data = try? Data(contentsOf: normalURL), !data.isEmpty else { return nil }
                    return try? assetStore.saveIconImage(from: data)
                }()
                let savedSelected: String? = {
                    guard isSafeFile(selectedURL, inside: extractDir),
                          let data = try? Data(contentsOf: selectedURL), !data.isEmpty else { return nil }
                    return try? assetStore.saveIconImage(from: data)
                }()
                if savedNormal != nil || savedSelected != nil {
                    iconOverrides[slot.rawValue] = ThemeIconOverride(
                        symbolName: nil,
                        imageFilename: savedNormal ?? savedSelected,
                        selectedImageFilename: savedSelected,
                        useOriginalColors: true
                    )
                }
            }
        }

        // Reader color schema -> ReaderPaperThemeConfig
        var readerPaper = ReaderPaperThemeConfig()
        if let schemaId = redTheme.light.readerColorSchemaId,
           let schemaDir = resolveAssetSubdir(root: rootDir, extractDir: extractDir, category: "reader_schema", id: schemaId),
           let schema = decodeRedReaderSchema(in: schemaDir, inside: extractDir) {
            readerPaper.linkPaperColors = true
            readerPaper.lightBackgroundHex = normalizeHexColor(schema.backgroundColor)
            readerPaper.lightTextHex = normalizeHexColor(schema.textColor)
            if let imgName = schema.backgroundImage, !imgName.isEmpty {
                let bgURL = schemaDir.appendingPathComponent(imgName)
                if isSafeFile(bgURL, inside: extractDir),
                   let bgData = try? Data(contentsOf: bgURL), !bgData.isEmpty,
                   let saved = try? assetStore.saveImage(from: bgData) {
                    readerPaper.backgroundImageFilename = saved
                    readerPaper.backgroundOverlayOpacity = 0.25
                }
            }
        }
        if let darkSchemaId = redTheme.dark?.readerColorSchemaId,
           let schemaDir = resolveAssetSubdir(root: rootDir, extractDir: extractDir, category: "reader_schema", id: darkSchemaId),
           let schema = decodeRedReaderSchema(in: schemaDir, inside: extractDir) {
            readerPaper.linkPaperColors = true
            readerPaper.darkBackgroundHex = normalizeHexColor(schema.backgroundColor)
            readerPaper.darkTextHex = normalizeHexColor(schema.textColor)
            if let imgName = schema.backgroundImage, !imgName.isEmpty {
                let bgURL = schemaDir.appendingPathComponent(imgName)
                if isSafeFile(bgURL, inside: extractDir),
                   let bgData = try? Data(contentsOf: bgURL), !bgData.isEmpty,
                   let saved = try? assetStore.saveImage(from: bgData) {
                    readerPaper.darkBackgroundImageFilename = saved
                }
            }
        }

        let cleanName = redTheme.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let pack = ThemePack(
            id: UUID().uuidString,
            version: ThemePack.schemaVersion,
            name: cleanName.isEmpty ? "Red 导入主题" : cleanName,
            tagline: "从 .red 主题包转换导入",
            isBuiltIn: false,
            baseSkin: .pureGlass,
            chrome: chrome,
            readerPaper: readerPaper,
            iconOverrides: iconOverrides
        )

        // Optional splash image -> LaunchAnimationStore
        var importedSplashName: String?
        var newlyImportedSplashID: String?
        if let launchStore,
           let splashId = redTheme.light.customSplashId,
           let splashDir = resolveAssetSubdir(root: rootDir, extractDir: extractDir, category: "custom_splash", id: splashId),
           let splashImgURL = firstImageFile(in: splashDir, inside: extractDir),
           let item = try? launchStore.importFile(from: splashImgURL) {
            launchStore.bindAnimation(item.id, forThemePackID: pack.id)
            if activateLaunchStoreImmediately {
                launchStore.isEnabled = true
            }
            importedSplashName = item.name
            newlyImportedSplashID = item.id
        }

        return ThemeArchiveImportResult(
            pack: pack,
            importedSplashName: importedSplashName,
            newlyImportedSplashID: newlyImportedSplashID,
            hasBoundSplash: newlyImportedSplashID != nil
        )
    }

    // MARK: - Leaflow (.qitheme / .qipreset) Import

    private struct LeaflowPresetManifest: Decodable {
        let formatVersion: Int?
        let preset: LeaflowReaderTheme
        let backgroundAssetFileName: String?
    }

    private struct LeaflowReaderTheme: Decodable {
        let name: String
        let textColorHex: String?
        let backgroundColorHex: String?
        let isDark: Bool?
        let fontSize: Double?
        let lineSpacing: Double?
        let paragraphSpacing: Double?
        let leftPageMargin: Double?
        let rightPageMargin: Double?
        let textIndent: Int?
        let letterSpacing: Double?
        let topInsetExtra: Double?
        let bottomInsetExtra: Double?
        let textAlignmentRaw: String?
    }

    private struct LeaflowAppTheme: Decodable {
        struct TabBg: Decodable {
            let lightPrimaryColorHex: String?
            let darkPrimaryColorHex: String?
            let backgroundImageFile: String?
            let backgroundImageOpacity: Double?
            let darkBackgroundImageFile: String?
            let darkBackgroundImageOpacity: Double?
        }

        struct NineSliceInsets: Decodable {
            let top: Double?
            let left: Double?
            let bottom: Double?
            let right: Double?
        }

        struct NineSliceLayout: Decodable {
            let sliceInsets: NineSliceInsets?
            let opacity: Double?
        }

        struct CardBg: Decodable {
            let isEnabled: Bool?
            let backgroundImageFile: String?
            let darkBackgroundImageFile: String?
            let lightLayout: NineSliceLayout?
            let lightImageMode: String?
            let cornerRadius: Double?
            let lightBackgroundColorHex: String?
            let darkBackgroundColorHex: String?
            let backgroundOpacity: Double?
            let lightBorderColorHex: String?
            let darkBorderColorHex: String?
            let borderWidth: Double?
        }

        struct TabIcon: Decodable {
            let type: String?
            let sfSymbolName: String?
            let imageFileName: String?
        }

        struct TabIconSet: Decodable {
            let bookshelf: TabIcon?
            let explore: TabIcon?
            let search: TabIcon?
            let stats: TabIcon?
            let settings: TabIcon?
        }

        let name: String
        let accentColorHex: String?
        let darkAccentColorHex: String?
        let primaryTextColorHex: String?
        let darkPrimaryTextColorHex: String?
        let disableGlassEffect: Bool?
        let enableFrostedGlass: Bool?
        let defaultBackground: TabBg?
        let cardBackground: CardBg?
        let tabIcons: TabIconSet?
        let coverImageFiles: [String]?
        let darkCoverImageFiles: [String]?
        let forceDefaultCover: Bool?
        let splashImageFiles: [String]?
        let fontFiles: [String]?
    }

    /// Imports an already-extracted directory containing Leaflow's `manifest.json` (`.qitheme` or `.qipreset`).
    @MainActor
    static func importLeaflowExtractedDirectory(
        rootDir: URL,
        extractDir: URL,
        assetStore: ThemeAssetStore = .shared,
        launchStore: LaunchAnimationStore? = nil,
        fontDirectory: URL? = nil,
        fontDefaults: UserDefaults = .standard,
        activateLaunchStoreImmediately: Bool = true
    ) throws -> ThemeArchiveImportResult {
        let manifestURL = rootDir.appendingPathComponent("manifest.json")
        let manifestData = try Data(contentsOf: manifestURL)

        // Check if this is a `.qipreset` (contains `"preset"` object)
        if let presetManifest = try? JSONDecoder().decode(LeaflowPresetManifest.self, from: manifestData) {
            return buildPackFromLeaflowPreset(
                presetManifest,
                rootDir: rootDir,
                extractDir: extractDir,
                assetStore: assetStore
            )
        }

        // Otherwise decode as Leaflow `AppTheme` (`.qitheme`)
        let leaflow = try JSONDecoder().decode(LeaflowAppTheme.self, from: manifestData)
        var chrome = ChromeThemeConfig()
        chrome.accentHex = normalizeHexColor(leaflow.accentColorHex)
        chrome.darkAccentHex = normalizeHexColor(leaflow.darkAccentColorHex)
        chrome.inkPrimaryHex = normalizeHexColor(leaflow.primaryTextColorHex)
        chrome.darkInkPrimaryHex = normalizeHexColor(leaflow.darkPrimaryTextColorHex)

        if leaflow.disableGlassEffect == true {
            chrome.glassStyle = .solid
        } else if leaflow.enableFrostedGlass == true {
            chrome.glassStyle = .frosted
        }

        if let bg = leaflow.defaultBackground {
            chrome.canvasTintHex = normalizeHexColor(bg.lightPrimaryColorHex)
            chrome.darkCanvasTintHex = normalizeHexColor(bg.darkPrimaryColorHex)
            if let rel = bg.backgroundImageFile,
               let saved = importRelativeAsset(rel, rootDir: rootDir, extractDir: extractDir, assetStore: assetStore, isIcon: false) {
                chrome.backgroundImageFilename = saved
                if let op = bg.backgroundImageOpacity {
                    chrome.backgroundOverlayOpacity = min(max(1.0 - op, 0.1), 0.9)
                }
            }
            if let rel = bg.darkBackgroundImageFile,
               let saved = importRelativeAsset(rel, rootDir: rootDir, extractDir: extractDir, assetStore: assetStore, isIcon: false) {
                chrome.darkBackgroundImageFilename = saved
            }
        }

        // Card background & Nine-Slice
        if let card = leaflow.cardBackground {
            if let r = card.cornerRadius, r.isFinite {
                chrome.cardCornerRadius = min(max(r, 6), 32)
            }
            chrome.cardSurfaceHex = normalizeHexColor(card.lightBackgroundColorHex)
            chrome.darkCardSurfaceHex = normalizeHexColor(card.darkBackgroundColorHex)
            chrome.cardBorderHex = normalizeHexColor(card.lightBorderColorHex)
            chrome.darkCardBorderHex = normalizeHexColor(card.darkBorderColorHex)

            if card.isEnabled == true {
                let lightNine = card.backgroundImageFile.flatMap {
                    importRelativeAsset($0, rootDir: rootDir, extractDir: extractDir, assetStore: assetStore, isIcon: false)
                }
                let darkNine = card.darkBackgroundImageFile.flatMap {
                    importRelativeAsset($0, rootDir: rootDir, extractDir: extractDir, assetStore: assetStore, isIcon: false)
                }
                if lightNine != nil || darkNine != nil {
                    let insets = CardNineSliceInsets(
                        top: card.lightLayout?.sliceInsets?.top ?? 16,
                        left: card.lightLayout?.sliceInsets?.left ?? 16,
                        bottom: card.lightLayout?.sliceInsets?.bottom ?? 16,
                        right: card.lightLayout?.sliceInsets?.right ?? 16
                    )
                    let mode = CardNineSliceMode(rawValue: card.lightImageMode ?? "") ?? .nineSlice
                    chrome.settingsCard.nineSlice = CardNineSliceConfig(
                        isEnabled: true,
                        lightImageFilename: lightNine,
                        darkImageFilename: darkNine,
                        mode: mode,
                        sliceInsets: insets,
                        opacity: card.lightLayout?.opacity ?? card.backgroundOpacity ?? 0.85
                    )
                }
            }
        }

        // Default cover pools
        if let coverFiles = leaflow.coverImageFiles, !coverFiles.isEmpty {
            let savedCovers = coverFiles.prefix(12).compactMap {
                importRelativeAsset($0, rootDir: rootDir, extractDir: extractDir, assetStore: assetStore, isIcon: false)
            }
            if !savedCovers.isEmpty { chrome.defaultCoverLightFilenames = savedCovers }
        }
        if let darkCoverFiles = leaflow.darkCoverImageFiles, !darkCoverFiles.isEmpty {
            let savedCovers = darkCoverFiles.prefix(12).compactMap {
                importRelativeAsset($0, rootDir: rootDir, extractDir: extractDir, assetStore: assetStore, isIcon: false)
            }
            if !savedCovers.isEmpty { chrome.defaultCoverDarkFilenames = savedCovers }
        }
        if let force = leaflow.forceDefaultCover {
            chrome.forceDefaultCover = force
        }

        // Tab icons
        var iconOverrides: [String: ThemeIconOverride] = [:]
        if let icons = leaflow.tabIcons {
            let mappings: [(LeaflowAppTheme.TabIcon?, ThemeIconSlot)] = [
                (icons.bookshelf, .tabBookshelf),
                (icons.explore, .tabDiscover),
                (icons.search, .tabSearch),
                (icons.stats, .tabJournal),
                (icons.settings, .tabSettings)
            ]
            for (icon, slot) in mappings {
                guard let icon else { continue }
                if icon.type == "custom", let rel = icon.imageFileName,
                   let saved = importRelativeAsset(rel, rootDir: rootDir, extractDir: extractDir, assetStore: assetStore, isIcon: true) {
                    iconOverrides[slot.rawValue] = ThemeIconOverride(symbolName: nil, imageFilename: saved, useOriginalColors: true)
                } else if let sym = icon.sfSymbolName, !sym.isEmpty {
                    iconOverrides[slot.rawValue] = ThemeIconOverride(symbolName: sym, imageFilename: nil, useOriginalColors: false)
                }
            }
        }

        // Optional bundled fonts
        var importedFontNames: [String] = []
        var importedFonts: [ImportedFont] = []
        var newlyImportedFonts: [ImportedFont] = []
        if let fontFiles = leaflow.fontFiles {
            for rel in fontFiles.prefix(4) {
                let url = rootDir.appendingPathComponent(rel)
                if isSafeFile(url, inside: extractDir),
                   let outcome = try? CustomFontManager.importFontIfNew(
                       from: url,
                       directory: fontDirectory,
                       defaults: fontDefaults
                   ) {
                    importedFontNames.append(outcome.font.displayName)
                    importedFonts.append(outcome.font)
                    if outcome.isNewlyImported {
                        newlyImportedFonts.append(outcome.font)
                    }
                }
            }
        }

        let cleanName = leaflow.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let pack = ThemePack(
            id: UUID().uuidString,
            version: ThemePack.schemaVersion,
            name: cleanName.isEmpty ? "Leaflow 导入主题" : cleanName,
            tagline: "从 .qitheme 主题包转换导入",
            isBuiltIn: false,
            baseSkin: .pureGlass,
            chrome: chrome,
            iconOverrides: iconOverrides
        )

        // Optional splash image -> LaunchAnimationStore
        var importedSplashName: String?
        var newlyImportedSplashID: String?
        if let launchStore, let firstSplash = leaflow.splashImageFiles?.first {
            let splashURL = rootDir.appendingPathComponent(firstSplash)
            if isSafeFile(splashURL, inside: extractDir),
               let item = try? launchStore.importFile(from: splashURL) {
                launchStore.bindAnimation(item.id, forThemePackID: pack.id)
                if activateLaunchStoreImmediately {
                    launchStore.isEnabled = true
                }
                importedSplashName = item.name
                newlyImportedSplashID = item.id
            }
        }

        return ThemeArchiveImportResult(
            pack: pack,
            importedSplashName: importedSplashName,
            importedFontNames: importedFontNames,
            importedFonts: importedFonts,
            newlyImportedSplashID: newlyImportedSplashID,
            newlyImportedFonts: newlyImportedFonts,
            hasBoundSplash: newlyImportedSplashID != nil
        )
    }

    private static func buildPackFromLeaflowPreset(
        _ manifest: LeaflowPresetManifest,
        rootDir: URL,
        extractDir: URL,
        assetStore: ThemeAssetStore
    ) -> ThemeArchiveImportResult {
        let p = manifest.preset
        let isDark = p.isDark ?? false
        var readerPaper = ReaderPaperThemeConfig(linkPaperColors: true)
        if isDark {
            readerPaper.darkBackgroundHex = normalizeHexColor(p.backgroundColorHex)
            readerPaper.darkTextHex = normalizeHexColor(p.textColorHex)
        } else {
            readerPaper.lightBackgroundHex = normalizeHexColor(p.backgroundColorHex)
            readerPaper.lightTextHex = normalizeHexColor(p.textColorHex)
        }
        if let assetName = manifest.backgroundAssetFileName {
            let rel = "assets/\(assetName)"
            if let saved = importRelativeAsset(rel, rootDir: rootDir, extractDir: extractDir, assetStore: assetStore, isIcon: false) {
                if isDark {
                    readerPaper.darkBackgroundImageFilename = saved
                } else {
                    readerPaper.backgroundImageFilename = saved
                }
            }
        }

        let typography = ThemeTypographyPreset(
            fontFamily: .songti,
            fontSize: p.fontSize ?? 19,
            lineSpacing: p.lineSpacing ?? 10,
            paragraphSpacing: p.paragraphSpacing ?? 14,
            horizontalMargin: p.leftPageMargin ?? 22,
            leftMargin: p.leftPageMargin,
            rightMargin: p.rightPageMargin,
            firstLineIndentEnabled: (p.textIndent ?? 2) > 0,
            letterSpacing: p.letterSpacing ?? 0.4,
            verticalMarginTop: max(0, p.topInsetExtra ?? 14),
            verticalMarginBottom: max(0, p.bottomInsetExtra ?? 14),
            textAlignment: (p.textAlignmentRaw?.lowercased().contains("left") == true) ? .leading : .justified
        )

        let cleanName = p.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let pack = ThemePack(
            id: UUID().uuidString,
            version: ThemePack.schemaVersion,
            name: cleanName.isEmpty ? "导入阅读预设" : cleanName,
            tagline: "从 .qipreset 阅读预设导入",
            isBuiltIn: false,
            baseSkin: .pureGlass,
            readerPaper: readerPaper,
            typographyPreset: typography
        )
        return ThemeArchiveImportResult(pack: pack)
    }

    // MARK: - Private File Helpers

    private static func isSafeFile(_ candidate: URL, inside root: URL) -> Bool {
        let rootPath = LocalArchiveSafety.canonicalPath(for: root)
        let resolved = LocalArchiveSafety.canonicalPath(for: candidate)
        let normalizedRoot = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard resolved.hasPrefix(normalizedRoot),
              let rv = try? candidate.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              rv.isRegularFile == true,
              rv.isSymbolicLink != true else {
            return false
        }
        return true
    }

    private static func importRelativeAsset(
        _ relativePath: String,
        rootDir: URL,
        extractDir: URL,
        assetStore: ThemeAssetStore,
        isIcon: Bool
    ) -> String? {
        guard !relativePath.isEmpty, !relativePath.contains("..") else { return nil }
        let candidate = rootDir.appendingPathComponent(relativePath)
        guard isSafeFile(candidate, inside: extractDir),
              let bytes = try? Data(contentsOf: candidate), !bytes.isEmpty else {
            return nil
        }
        return isIcon ? (try? assetStore.saveIconImage(from: bytes)) : (try? assetStore.saveImage(from: bytes))
    }

    private static func findFile(named targetName: String, in root: URL) -> URL? {
        let direct = root.appendingPathComponent(targetName)
        if FileManager.default.fileExists(atPath: direct.path) { return direct }
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return nil }
        for case let url as URL in enumerator {
            if url.lastPathComponent.lowercased() == targetName.lowercased() {
                return url
            }
        }
        return nil
    }

    private static func resolveAssetSubdir(root: URL, extractDir: URL, category: String, id: String) -> URL? {
        let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty,
              !trimmedID.contains("/"),
              !trimmedID.contains("\\"),
              !trimmedID.contains(".."),
              !trimmedID.contains("\0") else {
            return nil
        }
        let fm = FileManager.default
        let extractRootPath = LocalArchiveSafety.canonicalPath(for: extractDir)
        let normalizedRoot = extractRootPath.hasSuffix("/") ? extractRootPath : extractRootPath + "/"

        func isSafeDirectory(_ candidate: URL) -> Bool {
            let resolved = LocalArchiveSafety.canonicalPath(for: candidate)
            guard resolved.hasPrefix(normalizedRoot),
                  let rv = try? candidate.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  rv.isDirectory == true,
                  rv.isSymbolicLink != true else {
                return false
            }
            return true
        }

        let direct = root.appendingPathComponent(category).appendingPathComponent(trimmedID)
        if fm.fileExists(atPath: direct.path) {
            return isSafeDirectory(direct) ? direct : nil
        }
        let catDir = root.appendingPathComponent(category)
        guard isSafeDirectory(catDir),
              let items = try? fm.contentsOfDirectory(at: catDir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
            return nil
        }
        return items.first { isSafeDirectory($0) }
    }

    private static func decodeRedReaderSchema(in dir: URL, inside extractDir: URL) -> RedReaderSchema? {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return nil }
        for url in items where url.pathExtension.lowercased() == "json" {
            guard isSafeFile(url, inside: extractDir) else { continue }
            if let data = try? Data(contentsOf: url),
               let schema = try? JSONDecoder().decode(RedReaderSchema.self, from: data) {
                return schema
            }
        }
        return nil
    }

    private static func importImagesInDirectory(_ dir: URL, inside extractDir: URL, assetStore: ThemeAssetStore, limit: Int) -> [String] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        let imageExts: Set<String> = ["png", "jpg", "jpeg", "webp", "img"]
        let sorted = items
            .filter { imageExts.contains($0.pathExtension.lowercased()) && isSafeFile($0, inside: extractDir) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        return sorted.prefix(limit).compactMap { url in
            guard let data = try? Data(contentsOf: url), !data.isEmpty, UIImage(data: data) != nil else { return nil }
            return try? assetStore.saveImage(from: data)
        }
    }

    private static func firstImageFile(in dir: URL, inside extractDir: URL) -> URL? {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey]) else { return nil }
        let imageExts: Set<String> = ["png", "jpg", "jpeg", "webp", "gif", "mp4"]
        return items
            .filter { imageExts.contains($0.pathExtension.lowercased()) && isSafeFile($0, inside: extractDir) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .first
    }
}
