import Foundation

// MARK: - Unified ThemePack Model (iOS 27 Liquid Glass Architecture)

/// Origin metadata persisted on themes installed from an online Theme Hub (`catalog.json`).
/// Enables in-app revision checks, one-tap updates, and local-edit conflict protection.
struct ThemeRemoteSourceMetadata: Codable, Hashable, Sendable {
    var catalogBaseURL: String
    var remoteID: String
    var installedRevision: Int
    var installedSHA256: String
    var author: String
    var changelog: String
    var hasLocalEdits: Bool

    init(
        catalogBaseURL: String,
        remoteID: String,
        installedRevision: Int,
        installedSHA256: String,
        author: String = "",
        changelog: String = "",
        hasLocalEdits: Bool = false
    ) {
        self.catalogBaseURL = catalogBaseURL
        self.remoteID = remoteID
        self.installedRevision = installedRevision
        self.installedSHA256 = installedSHA256
        self.author = author
        self.changelog = changelog
        self.hasLocalEdits = hasLocalEdits
    }
}

/// Unified theme package shared by built-in iOS 27 Liquid Glass presets and user-created custom themes.
/// Supports JSON export/import and `.qtheme` archive sharing.
struct ThemePack: Identifiable, Codable, Hashable, Sendable {
    static let schemaVersion = 5

    let id: String
    var version: Int
    var name: String
    var tagline: String
    var isBuiltIn: Bool
    var baseSkin: AppSkinKind
    var chrome: ChromeThemeConfig
    var readerPaper: ReaderPaperThemeConfig
    var chapterTitle: ChapterTitleThemeConfig
    var commentStyle: CommentStyleThemeConfig
    var headerFooter: ReaderHeaderFooterConfig
    var typographyPreset: ThemeTypographyPreset?
    var iconOverrides: [String: ThemeIconOverride]
    var chapterTitleCSS: String?
    var commentBubbleCSS: String?
    var godCommentCSS: String?
    /// Optional Schema v5 semantic surface tokens (backward-compatible with v4 JSON/`.qtheme`).
    var surfaceTokens: ThemeSurfaceTokens?
    /// Optional per-theme Book Detail layout, CSS rules, and sandboxed HTML template.
    var bookDetail: BookDetailThemeConfig?
    /// Optional online Theme Hub metadata for in-app update checks and conflict protection.
    var remoteSource: ThemeRemoteSourceMetadata?

    init(
        id: String = UUID().uuidString,
        version: Int = ThemePack.schemaVersion,
        name: String,
        tagline: String = "自定义液态玻璃主题",
        isBuiltIn: Bool = false,
        baseSkin: AppSkinKind = .pureGlass,
        chrome: ChromeThemeConfig = .default,
        readerPaper: ReaderPaperThemeConfig = .default,
        chapterTitle: ChapterTitleThemeConfig = .default,
        commentStyle: CommentStyleThemeConfig = .default,
        headerFooter: ReaderHeaderFooterConfig = .default,
        typographyPreset: ThemeTypographyPreset? = nil,
        iconOverrides: [String: ThemeIconOverride] = [:],
        chapterTitleCSS: String? = nil,
        commentBubbleCSS: String? = nil,
        godCommentCSS: String? = nil,
        surfaceTokens: ThemeSurfaceTokens? = nil,
        bookDetail: BookDetailThemeConfig? = nil,
        remoteSource: ThemeRemoteSourceMetadata? = nil
    ) {
        self.id = id
        self.version = version
        self.name = name
        self.tagline = tagline
        self.isBuiltIn = isBuiltIn
        self.baseSkin = baseSkin
        self.chrome = chrome
        self.readerPaper = readerPaper
        self.chapterTitle = chapterTitle
        self.commentStyle = commentStyle
        self.headerFooter = headerFooter
        self.typographyPreset = typographyPreset
        self.iconOverrides = iconOverrides
        self.chapterTitleCSS = chapterTitleCSS
        self.commentBubbleCSS = commentBubbleCSS
        self.godCommentCSS = godCommentCSS
        self.surfaceTokens = surfaceTokens
        self.bookDetail = bookDetail
        self.remoteSource = remoteSource
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let identifying: [CodingKeys] = [.baseSkin, .chrome, .readerPaper, .chapterTitle, .commentStyle, .headerFooter,
                                         .typographyPreset, .iconOverrides, .chapterTitleCSS, .commentBubbleCSS, .godCommentCSS, .surfaceTokens, .bookDetail]
        guard identifying.contains(where: { c.contains($0) }) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "JSON 不含任何主题包字段"))
        }
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? ThemePack.schemaVersion
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "自定义主题"
        tagline = try c.decodeIfPresent(String.self, forKey: .tagline) ?? "自定义液态玻璃主题"
        isBuiltIn = try c.decodeIfPresent(Bool.self, forKey: .isBuiltIn) ?? false
        baseSkin = decodeLenientEnum(AppSkinKind.self, c, key: .baseSkin, fallback: .pureGlass)
        chrome = try c.decodeIfPresent(ChromeThemeConfig.self, forKey: .chrome) ?? .default
        readerPaper = try c.decodeIfPresent(ReaderPaperThemeConfig.self, forKey: .readerPaper) ?? .default
        chapterTitle = try c.decodeIfPresent(ChapterTitleThemeConfig.self, forKey: .chapterTitle) ?? .default
        commentStyle = try c.decodeIfPresent(CommentStyleThemeConfig.self, forKey: .commentStyle) ?? .default
        headerFooter = try c.decodeIfPresent(ReaderHeaderFooterConfig.self, forKey: .headerFooter) ?? .default
        typographyPreset = try? c.decodeIfPresent(ThemeTypographyPreset.self, forKey: .typographyPreset)
        iconOverrides = try c.decodeIfPresent([String: ThemeIconOverride].self, forKey: .iconOverrides) ?? [:]
        chapterTitleCSS = try c.decodeIfPresent(String.self, forKey: .chapterTitleCSS)
        commentBubbleCSS = try c.decodeIfPresent(String.self, forKey: .commentBubbleCSS)
        godCommentCSS = try c.decodeIfPresent(String.self, forKey: .godCommentCSS)
        surfaceTokens = try? c.decodeIfPresent(ThemeSurfaceTokens.self, forKey: .surfaceTokens)
        bookDetail = try? c.decodeIfPresent(BookDetailThemeConfig.self, forKey: .bookDetail)
        remoteSource = try? c.decodeIfPresent(ThemeRemoteSourceMetadata.self, forKey: .remoteSource)
    }

    var resolvedBookDetail: BookDetailThemeConfig {
        bookDetail ?? .default
    }

    var resolvedSurfaceTokens: ThemeSurfaceTokens {
        ThemeSurfaceTokens.resolved(from: self)
    }

    func resolvedReaderCSS(isDark: Bool) -> ResolvedReaderCSS {
        ReaderCSSStyleSheet.resolve(
            titleCSS: chapterTitleCSS,
            bubbleCSS: commentBubbleCSS,
            godCSS: godCommentCSS,
            legacyTitle: chapterTitle,
            legacyComments: commentStyle,
            isDark: isDark
        )
    }

    enum IconVariant: String, Codable, Hashable, Sendable {
        case normal
        case selected
        case dark
        case darkSelected
    }

    /// Typed slot identifier for every image asset field stored inside a `ThemePack`.
    enum AssetSlot: Hashable, Sendable {
        case globalLightWallpaper
        case globalDarkWallpaper
        case globalLandscapeLightWallpaper
        case globalLandscapeDarkWallpaper
        case themeBadge
        case tabWallpaperLight(tabKey: String)
        case tabWallpaperDark(tabKey: String)
        case settingsCardTexture
        case settingsCardNineSliceLight
        case settingsCardNineSliceDark
        case defaultCoverLight(index: Int)
        case defaultCoverDark(index: Int)
        case readerLightWallpaper
        case readerDarkWallpaper
        case icon(slotKey: String, variant: IconVariant)

        var isIcon: Bool {
            if case .icon = self { return true }
            return false
        }

        var assetKind: ThemeAssetKind {
            switch self {
            case .globalLightWallpaper, .globalDarkWallpaper,
                 .globalLandscapeLightWallpaper, .globalLandscapeDarkWallpaper,
                 .tabWallpaperLight, .tabWallpaperDark,
                 .readerLightWallpaper, .readerDarkWallpaper,
                 .defaultCoverLight, .defaultCoverDark:
                return .wallpaper
            case .settingsCardTexture, .settingsCardNineSliceLight, .settingsCardNineSliceDark:
                return .texture
            case .icon, .themeBadge:
                return .icon
            }
        }

        var displayLabel: String {
            switch self {
            case .globalLightWallpaper: return "全局浅色壁纸"
            case .globalDarkWallpaper: return "全局深色壁纸"
            case .globalLandscapeLightWallpaper: return "横屏浅色壁纸"
            case .globalLandscapeDarkWallpaper: return "横屏深色壁纸"
            case .themeBadge: return "主题徽章封面图"
            case .tabWallpaperLight(let tabKey): return "分页(\(tabKey))浅色壁纸"
            case .tabWallpaperDark(let tabKey): return "分页(\(tabKey))深色壁纸"
            case .settingsCardTexture: return "栏目卡片底纹"
            case .settingsCardNineSliceLight: return "卡片九宫格浅色背景"
            case .settingsCardNineSliceDark: return "卡片九宫格深色背景"
            case .defaultCoverLight(let index): return "默认浅色封面 #\(index + 1)"
            case .defaultCoverDark(let index): return "默认深色封面 #\(index + 1)"
            case .readerLightWallpaper: return "阅读日间壁纸"
            case .readerDarkWallpaper: return "阅读夜间壁纸"
            case .icon(let slotKey, let variant):
                let base = ThemeIconSlot(rawValue: slotKey)?.displayName ?? slotKey
                switch variant {
                case .normal: return base
                case .selected: return "\(base)（选中）"
                case .dark: return "\(base)（深色）"
                case .darkSelected: return "\(base)（深色选中）"
                }
            }
        }
    }

    struct AssetReference: Hashable, Sendable {
        let slot: AssetSlot
        let filename: String
    }

    /// Single source of truth enumerating every non-empty image asset referenced by this pack.
    var assetReferences: [AssetReference] {
        var refs: [AssetReference] = []
        if let bg = chrome.backgroundImageFilename, !bg.isEmpty {
            refs.append(AssetReference(slot: .globalLightWallpaper, filename: bg))
        }
        if let dbg = chrome.darkBackgroundImageFilename, !dbg.isEmpty {
            refs.append(AssetReference(slot: .globalDarkWallpaper, filename: dbg))
        }
        if let lbg = chrome.landscapeBackgroundImageFilename, !lbg.isEmpty {
            refs.append(AssetReference(slot: .globalLandscapeLightWallpaper, filename: lbg))
        }
        if let dlbg = chrome.darkLandscapeBackgroundImageFilename, !dlbg.isEmpty {
            refs.append(AssetReference(slot: .globalLandscapeDarkWallpaper, filename: dlbg))
        }
        if let badge = chrome.themeBadgeImageFilename, !badge.isEmpty {
            refs.append(AssetReference(slot: .themeBadge, filename: badge))
        }
        for tabKey in chrome.tabWallpaperOverrides.keys.sorted() {
            if let ov = chrome.tabWallpaperOverrides[tabKey] {
                if let l = ov.lightImageFilename, !l.isEmpty {
                    refs.append(AssetReference(slot: .tabWallpaperLight(tabKey: tabKey), filename: l))
                }
                if let d = ov.darkImageFilename, !d.isEmpty {
                    refs.append(AssetReference(slot: .tabWallpaperDark(tabKey: tabKey), filename: d))
                }
            }
        }
        if let scbg = chrome.settingsCard.backgroundImageFilename, !scbg.isEmpty {
            refs.append(AssetReference(slot: .settingsCardTexture, filename: scbg))
        }
        if let nsLight = chrome.settingsCard.nineSlice?.lightImageFilename, !nsLight.isEmpty {
            refs.append(AssetReference(slot: .settingsCardNineSliceLight, filename: nsLight))
        }
        if let nsDark = chrome.settingsCard.nineSlice?.darkImageFilename, !nsDark.isEmpty {
            refs.append(AssetReference(slot: .settingsCardNineSliceDark, filename: nsDark))
        }
        for (idx, cover) in chrome.defaultCoverLightFilenames.enumerated() where !cover.isEmpty {
            refs.append(AssetReference(slot: .defaultCoverLight(index: idx), filename: cover))
        }
        for (idx, cover) in chrome.defaultCoverDarkFilenames.enumerated() where !cover.isEmpty {
            refs.append(AssetReference(slot: .defaultCoverDark(index: idx), filename: cover))
        }
        if let pbg = readerPaper.backgroundImageFilename, !pbg.isEmpty {
            refs.append(AssetReference(slot: .readerLightWallpaper, filename: pbg))
        }
        if let dpbg = readerPaper.darkBackgroundImageFilename, !dpbg.isEmpty {
            refs.append(AssetReference(slot: .readerDarkWallpaper, filename: dpbg))
        }
        for slotKey in iconOverrides.keys.sorted() {
            if let ov = iconOverrides[slotKey] {
                if let img = ov.imageFilename, !img.isEmpty {
                    refs.append(AssetReference(slot: .icon(slotKey: slotKey, variant: .normal), filename: img))
                }
                if let img = ov.selectedImageFilename, !img.isEmpty {
                    refs.append(AssetReference(slot: .icon(slotKey: slotKey, variant: .selected), filename: img))
                }
                if let img = ov.darkImageFilename, !img.isEmpty {
                    refs.append(AssetReference(slot: .icon(slotKey: slotKey, variant: .dark), filename: img))
                }
                if let img = ov.darkSelectedImageFilename, !img.isEmpty {
                    refs.append(AssetReference(slot: .icon(slotKey: slotKey, variant: .darkSelected), filename: img))
                }
            }
        }
        return refs
    }

    /// Returns all asset filenames referenced by this pack (wallpapers + custom icon PNGs).
    var referencedAssetFilenames: Set<String> {
        Set(assetReferences.map(\.filename))
    }

    /// Returns a copy of this pack with every image asset filename transformed through a single mapping closure.
    func remappingAssetFilenames(
        pruneEmptyIconOverrides: Bool = false,
        _ transform: (_ filename: String, _ slot: AssetSlot) -> String?
    ) -> ThemePack {
        func mapField(_ value: String?, _ slot: AssetSlot) -> String? {
            guard let value, !value.isEmpty else { return nil }
            return transform(value, slot)
        }

        var copy = self
        copy.chrome.backgroundImageFilename = mapField(chrome.backgroundImageFilename, .globalLightWallpaper)
        copy.chrome.darkBackgroundImageFilename = mapField(chrome.darkBackgroundImageFilename, .globalDarkWallpaper)
        copy.chrome.landscapeBackgroundImageFilename = mapField(chrome.landscapeBackgroundImageFilename, .globalLandscapeLightWallpaper)
        copy.chrome.darkLandscapeBackgroundImageFilename = mapField(chrome.darkLandscapeBackgroundImageFilename, .globalLandscapeDarkWallpaper)
        copy.chrome.themeBadgeImageFilename = mapField(chrome.themeBadgeImageFilename, .themeBadge)

        var remappedTabs: [String: TabWallpaperOverride] = [:]
        for (tabKey, ov) in chrome.tabWallpaperOverrides {
            var ovCopy = ov
            ovCopy.lightImageFilename = mapField(ov.lightImageFilename, .tabWallpaperLight(tabKey: tabKey))
            ovCopy.darkImageFilename = mapField(ov.darkImageFilename, .tabWallpaperDark(tabKey: tabKey))
            if ovCopy.hasAnyImage || ovCopy.blur != nil || ovCopy.overlayOpacity != nil {
                remappedTabs[tabKey] = ovCopy
            }
        }
        copy.chrome.tabWallpaperOverrides = remappedTabs

        copy.chrome.settingsCard.backgroundImageFilename = mapField(chrome.settingsCard.backgroundImageFilename, .settingsCardTexture)
        if var ns = copy.chrome.settingsCard.nineSlice {
            ns.lightImageFilename = mapField(ns.lightImageFilename, .settingsCardNineSliceLight)
            ns.darkImageFilename = mapField(ns.darkImageFilename, .settingsCardNineSliceDark)
            copy.chrome.settingsCard.nineSlice = ns
        }
        copy.chrome.defaultCoverLightFilenames = chrome.defaultCoverLightFilenames.enumerated().compactMap { idx, name in
            mapField(name, .defaultCoverLight(index: idx))
        }
        copy.chrome.defaultCoverDarkFilenames = chrome.defaultCoverDarkFilenames.enumerated().compactMap { idx, name in
            mapField(name, .defaultCoverDark(index: idx))
        }
        copy.readerPaper.backgroundImageFilename = mapField(readerPaper.backgroundImageFilename, .readerLightWallpaper)
        copy.readerPaper.darkBackgroundImageFilename = mapField(readerPaper.darkBackgroundImageFilename, .readerDarkWallpaper)

        var remappedIcons: [String: ThemeIconOverride] = [:]
        for (slotKey, ov) in iconOverrides {
            var ovCopy = ov
            ovCopy.imageFilename = mapField(ov.imageFilename, .icon(slotKey: slotKey, variant: .normal))
            ovCopy.selectedImageFilename = mapField(ov.selectedImageFilename, .icon(slotKey: slotKey, variant: .selected))
            ovCopy.darkImageFilename = mapField(ov.darkImageFilename, .icon(slotKey: slotKey, variant: .dark))
            ovCopy.darkSelectedImageFilename = mapField(ov.darkSelectedImageFilename, .icon(slotKey: slotKey, variant: .darkSelected))
            if !pruneEmptyIconOverrides || ovCopy.hasAnyImage || (ovCopy.symbolName?.isEmpty == false) {
                remappedIcons[slotKey] = ovCopy
            }
        }
        copy.iconOverrides = remappedIcons
        return copy
    }

    /// Strips all local file-backed image references while preserving SF Symbol icon overrides.
    func strippingLocalAssetFilenames() -> ThemePack {
        var copy = remappingAssetFilenames(pruneEmptyIconOverrides: true) { _, _ in nil }
        for (slotKey, ov) in copy.iconOverrides {
            if let sym = ov.symbolName, !sym.isEmpty {
                copy.iconOverrides[slotKey] = ThemeIconOverride(symbolName: sym, imageFilename: nil, useOriginalColors: false)
            }
        }
        return copy
    }

    static func builtInID(for skin: AppSkinKind) -> String {
        "builtin.\(skin.rawValue)"
    }

    static let builtInPacks: [ThemePack] = [
        ThemePack(
            id: builtInID(for: .pureGlass),
            name: AppSkinKind.pureGlass.displayName,
            tagline: AppSkinKind.pureGlass.tagline,
            isBuiltIn: true,
            baseSkin: .pureGlass,
            chrome: ChromeThemeConfig(
                cardCornerRadius: 20,
                cardOpacity: 1.0,
                glassStyle: .clear,
                titleFontStyle: .systemModern,
                listDensity: .standard
            ),
            readerPaper: ReaderPaperThemeConfig(
                texture: .none,
                textureIntensity: 0.0,
                linkPaperColors: true,
                lightBackgroundHex: "#FFFFFF",
                lightTextHex: "#1A1A1D",
                darkBackgroundHex: "#0D0F12",
                darkTextHex: "#DCE2EC"
            ),
            chapterTitle: ChapterTitleThemeConfig(
                alignment: .left,
                sizeDelta: 5,
                colorHex: nil,
                decoration: .none,
                topSpacing: 8,
                bottomSpacing: 20,
                splitChapterNumber: true
            ),
            commentStyle: CommentStyleThemeConfig(
                bubbleStyle: .capsule,
                bubbleCornerRadius: 8,
                godCommentStyle: .tintedCard
            ),
            headerFooter: ReaderHeaderFooterConfig(
                headerLeft: .chapterTitle,
                headerCenter: .none,
                headerRight: .progressPercent,
                footerLeft: .progressPercent,
                footerCenter: .none,
                footerRight: .timeAndBattery,
                fontSize: 11,
                opacity: 0.45,
                showHeaderDivider: false,
                chromeStyle: .minimal,
                progressBarStyle: .hairline
            )
        ),
        ThemePack(
            id: builtInID(for: .mistCeladon),
            name: AppSkinKind.mistCeladon.displayName,
            tagline: AppSkinKind.mistCeladon.tagline,
            isBuiltIn: true,
            baseSkin: .mistCeladon,
            chrome: ChromeThemeConfig(
                cardCornerRadius: 20,
                cardOpacity: 1.0,
                glassStyle: .regular,
                glassTintHex: "#0D9488",
                darkGlassTintHex: "#2DD4BF",
                glassTintOpacity: 0.10,
                titleFontStyle: .systemModern,
                listDensity: .standard
            ),
            readerPaper: ReaderPaperThemeConfig(
                texture: .none,
                textureIntensity: 0.0,
                linkPaperColors: true,
                lightBackgroundHex: "#EFF6F2",
                lightTextHex: "#182822",
                darkBackgroundHex: "#0A1411",
                darkTextHex: "#CBE0D8"
            ),
            chapterTitle: ChapterTitleThemeConfig(
                alignment: .left,
                sizeDelta: 5,
                colorHex: nil,
                decoration: .thinLine,
                topSpacing: 8,
                bottomSpacing: 20,
                splitChapterNumber: true
            ),
            commentStyle: CommentStyleThemeConfig(
                bubbleStyle: .capsule,
                bubbleCornerRadius: 8,
                godCommentStyle: .tintedCard
            ),
            headerFooter: ReaderHeaderFooterConfig(
                headerLeft: .chapterTitle,
                headerCenter: .none,
                headerRight: .progressPercent,
                footerLeft: .progressPercent,
                footerCenter: .none,
                footerRight: .timeAndBattery,
                fontSize: 11,
                opacity: 0.48,
                showHeaderDivider: false,
                chromeStyle: .glassCapsule,
                progressBarStyle: .hairline
            )
        ),
        ThemePack(
            id: builtInID(for: .midnightPrism),
            name: AppSkinKind.midnightPrism.displayName,
            tagline: AppSkinKind.midnightPrism.tagline,
            isBuiltIn: true,
            baseSkin: .midnightPrism,
            chrome: ChromeThemeConfig(
                cardCornerRadius: 22,
                cardOpacity: 1.0,
                glassStyle: .regular,
                glassTintHex: "#4F46E5",
                darkGlassTintHex: "#38BDF8",
                glassTintOpacity: 0.12,
                titleFontStyle: .systemModern,
                listDensity: .standard
            ),
            readerPaper: ReaderPaperThemeConfig(
                texture: .none,
                textureIntensity: 0.0,
                linkPaperColors: true,
                lightBackgroundHex: "#F5F7FB",
                lightTextHex: "#181E2B",
                darkBackgroundHex: "#090E16",
                darkTextHex: "#D4E0EE"
            ),
            chapterTitle: ChapterTitleThemeConfig(
                alignment: .left,
                sizeDelta: 5,
                colorHex: nil,
                decoration: .none,
                topSpacing: 8,
                bottomSpacing: 20,
                splitChapterNumber: true
            ),
            commentStyle: CommentStyleThemeConfig(
                bubbleStyle: .minimal,
                bubbleCornerRadius: 8,
                godCommentStyle: .accentBar
            ),
            headerFooter: ReaderHeaderFooterConfig(
                headerLeft: .chapterTitle,
                headerCenter: .none,
                headerRight: .progressPercent,
                footerLeft: .progressPercent,
                footerCenter: .none,
                footerRight: .timeAndBattery,
                fontSize: 11,
                opacity: 0.48,
                showHeaderDivider: false,
                chromeStyle: .glassCapsule,
                progressBarStyle: .chapterTicks
            )
        ),
        ThemePack(
            id: "builtin.warmIvoryGlass",
            name: "暖玉玻璃",
            tagline: "象牙护眼纸与柔光液态玻璃",
            isBuiltIn: true,
            baseSkin: .pureGlass,
            chrome: ChromeThemeConfig(
                accentHex: "#B4532A",
                canvasTintHex: "#FBF8F3",
                darkAccentHex: "#E8875A",
                darkCanvasTintHex: "#110F0D",
                cardCornerRadius: 20,
                cardOpacity: 1.0,
                glassStyle: .clear,
                titleFontStyle: .bookSerif,
                listDensity: .standard
            ),
            readerPaper: ReaderPaperThemeConfig(
                texture: .xuanPaper,
                textureIntensity: 0.25,
                linkPaperColors: true,
                lightBackgroundHex: "#F7F2E7",
                lightTextHex: "#241D15",
                darkBackgroundHex: "#14110E",
                darkTextHex: "#D8CEC0"
            ),
            chapterTitle: ChapterTitleThemeConfig(
                alignment: .center,
                sizeDelta: 5,
                colorHex: nil,
                decoration: .thinLine,
                topSpacing: 8,
                bottomSpacing: 20,
                splitChapterNumber: true
            ),
            commentStyle: CommentStyleThemeConfig(
                bubbleStyle: .brackets,
                bubbleCornerRadius: 7,
                godCommentStyle: .tintedCard
            ),
            headerFooter: ReaderHeaderFooterConfig(
                headerLeft: .chapterTitle,
                headerCenter: .none,
                headerRight: .progressPercent,
                footerLeft: .progressPercent,
                footerCenter: .none,
                footerRight: .timeAndBattery,
                fontSize: 11,
                opacity: 0.48,
                showHeaderDivider: false,
                chromeStyle: .minimal,
                progressBarStyle: .hairline
            )
        )
    ]
}
