import Foundation

// MARK: - Unified ThemePack Model

/// Unified theme package shared by built-in skins and user-created custom themes.
/// Supports JSON export/import and future `.qtheme` archive sharing.
struct ThemePack: Identifiable, Codable, Hashable, Sendable {
    static let schemaVersion = 3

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

    init(
        id: String = UUID().uuidString,
        version: Int = ThemePack.schemaVersion,
        name: String,
        tagline: String = "自定义书房主题",
        isBuiltIn: Bool = false,
        baseSkin: AppSkinKind = .tactileBookcraft,
        chrome: ChromeThemeConfig = .default,
        readerPaper: ReaderPaperThemeConfig = .default,
        chapterTitle: ChapterTitleThemeConfig = .default,
        commentStyle: CommentStyleThemeConfig = .default,
        headerFooter: ReaderHeaderFooterConfig = .default,
        typographyPreset: ThemeTypographyPreset? = nil,
        iconOverrides: [String: ThemeIconOverride] = [:]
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
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? ThemePack.schemaVersion
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "自定义主题"
        tagline = try c.decodeIfPresent(String.self, forKey: .tagline) ?? "自定义书房主题"
        isBuiltIn = try c.decodeIfPresent(Bool.self, forKey: .isBuiltIn) ?? false
        baseSkin = decodeLenientEnum(AppSkinKind.self, c, key: .baseSkin, fallback: .tactileBookcraft)
        chrome = try c.decodeIfPresent(ChromeThemeConfig.self, forKey: .chrome) ?? .default
        readerPaper = try c.decodeIfPresent(ReaderPaperThemeConfig.self, forKey: .readerPaper) ?? .default
        chapterTitle = try c.decodeIfPresent(ChapterTitleThemeConfig.self, forKey: .chapterTitle) ?? .default
        commentStyle = try c.decodeIfPresent(CommentStyleThemeConfig.self, forKey: .commentStyle) ?? .default
        headerFooter = try c.decodeIfPresent(ReaderHeaderFooterConfig.self, forKey: .headerFooter) ?? .default
        typographyPreset = try? c.decodeIfPresent(ThemeTypographyPreset.self, forKey: .typographyPreset)
        iconOverrides = try c.decodeIfPresent([String: ThemeIconOverride].self, forKey: .iconOverrides) ?? [:]
    }

    /// Returns all asset filenames referenced by this pack (wallpapers + custom icon PNGs).
    var referencedAssetFilenames: Set<String> {
        var names: Set<String> = []
        if let bg = chrome.backgroundImageFilename, !bg.isEmpty { names.insert(bg) }
        if let dbg = chrome.darkBackgroundImageFilename, !dbg.isEmpty { names.insert(dbg) }
        if let pbg = readerPaper.backgroundImageFilename, !pbg.isEmpty { names.insert(pbg) }
        if let dpbg = readerPaper.darkBackgroundImageFilename, !dpbg.isEmpty { names.insert(dpbg) }
        for ov in iconOverrides.values {
            if let img = ov.imageFilename, !img.isEmpty { names.insert(img) }
        }
        return names
    }

    static func builtInID(for skin: AppSkinKind) -> String {
        "builtin.\(skin.rawValue)"
    }

    static let builtInPacks: [ThemePack] = [
        ThemePack(
            id: builtInID(for: .liquidGlass),
            name: AppSkinKind.liquidGlass.displayName,
            tagline: AppSkinKind.liquidGlass.tagline,
            isBuiltIn: true,
            baseSkin: .liquidGlass,
            chrome: ChromeThemeConfig(
                cardCornerRadius: 20,
                cardOpacity: 1.0,
                shelfPlankStyle: .none,
                dockStyle: .liquidGlass,
                coverlessBookStyle: .modernMinimal,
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
                progressBarStyle: .hairline,
                hudStyle: .liquidOrbs
            )
        ),
        ThemePack(
            id: "builtin.midnightGlass",
            name: "深海琉璃",
            tagline: "靛青液态玻璃与深海护眼纸",
            isBuiltIn: true,
            baseSkin: .liquidGlass,
            chrome: ChromeThemeConfig(
                accentHex: "#0D9488",
                darkAccentHex: "#38BDF8",
                cardCornerRadius: 22,
                cardOpacity: 1.0,
                shelfPlankStyle: .none,
                dockStyle: .liquidGlass,
                coverlessBookStyle: .modernMinimal,
                glassStyle: .regular,
                glassTintHex: "#0D9488",
                darkGlassTintHex: "#38BDF8",
                glassTintOpacity: 0.14,
                titleFontStyle: .systemModern,
                listDensity: .standard
            ),
            readerPaper: ReaderPaperThemeConfig(
                texture: .none,
                textureIntensity: 0.0,
                linkPaperColors: true,
                lightBackgroundHex: "#F2F7F5",
                lightTextHex: "#172721",
                darkBackgroundHex: "#0B111A",
                darkTextHex: "#D6E2EE"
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
                opacity: 0.48,
                showHeaderDivider: false,
                chromeStyle: .glassCapsule,
                progressBarStyle: .hairline,
                hudStyle: .liquidOrbs
            )
        ),
        ThemePack(
            id: builtInID(for: .tactileBookcraft),
            name: AppSkinKind.tactileBookcraft.displayName,
            tagline: AppSkinKind.tactileBookcraft.tagline,
            isBuiltIn: true,
            baseSkin: .tactileBookcraft,
            chrome: .default,
            readerPaper: .default,
            chapterTitle: .default,
            commentStyle: .default
        ),
        ThemePack(
            id: builtInID(for: .songInk),
            name: AppSkinKind.songInk.displayName,
            tagline: AppSkinKind.songInk.tagline,
            isBuiltIn: true,
            baseSkin: .songInk,
            chrome: ChromeThemeConfig(
                cardCornerRadius: 16,
                cardOpacity: 1.0
            ),
            readerPaper: ReaderPaperThemeConfig(
                texture: .xuanPaper,
                textureIntensity: 0.40
            ),
            chapterTitle: ChapterTitleThemeConfig(
                alignment: .center,
                sizeDelta: 5,
                colorHex: nil,
                decoration: .doubleBookLine,
                bottomSpacing: 20
            ),
            commentStyle: CommentStyleThemeConfig(
                bubbleStyle: .stamp,
                bubbleFillHex: nil,
                bubbleTextHex: nil,
                bubbleBorderHex: nil,
                bubbleCornerRadius: 4,
                godCommentStyle: .classicBox
            )
        ),
        ThemePack(
            id: builtInID(for: .eInkGeek),
            name: AppSkinKind.eInkGeek.displayName,
            tagline: AppSkinKind.eInkGeek.tagline,
            isBuiltIn: true,
            baseSkin: .eInkGeek,
            chrome: ChromeThemeConfig(
                cardCornerRadius: 12,
                cardOpacity: 1.0
            ),
            readerPaper: .default,
            chapterTitle: ChapterTitleThemeConfig(
                alignment: .left,
                sizeDelta: 4,
                colorHex: nil,
                decoration: .thinLine,
                bottomSpacing: 16
            ),
            commentStyle: CommentStyleThemeConfig(
                bubbleStyle: .capsule,
                bubbleFillHex: nil,
                bubbleTextHex: nil,
                bubbleBorderHex: nil,
                bubbleCornerRadius: 8,
                godCommentStyle: .tintedCard
            )
        ),
        ThemePack(
            id: "builtin.celadonBamboo",
            name: "青瓷竹韵",
            tagline: "竹青护眼纸与宣纸纤维",
            isBuiltIn: true,
            baseSkin: .songInk,
            chrome: ChromeThemeConfig(
                accentHex: "#2D6A56",
                canvasTintHex: "#EEF4F0",
                darkAccentHex: "#5AB090",
                darkCanvasTintHex: "#0E1614",
                cardCornerRadius: 18,
                cardOpacity: 1.0
            ),
            readerPaper: ReaderPaperThemeConfig(
                texture: .xuanPaper,
                textureIntensity: 0.45,
                linkPaperColors: true,
                lightBackgroundHex: "#EBF2EC",
                lightTextHex: "#1F2D26",
                darkBackgroundHex: "#101815",
                darkTextHex: "#C0D0C7"
            ),
            chapterTitle: ChapterTitleThemeConfig(
                alignment: .center,
                sizeDelta: 5,
                colorHex: nil,
                decoration: .doubleBookLine,
                bottomSpacing: 20
            ),
            commentStyle: CommentStyleThemeConfig(
                bubbleStyle: .capsule,
                bubbleFillHex: nil,
                bubbleTextHex: nil,
                bubbleBorderHex: nil,
                bubbleCornerRadius: 8,
                godCommentStyle: .tintedCard
            )
        ),
        ThemePack(
            id: "builtin.parchmentScroll",
            name: "羊皮古卷",
            tagline: "古卷羊皮纸与朱砂批注",
            isBuiltIn: true,
            baseSkin: .tactileBookcraft,
            chrome: ChromeThemeConfig(
                accentHex: "#9E4F28",
                canvasTintHex: "#F4E9D8",
                darkAccentHex: "#DC8A58",
                darkCanvasTintHex: "#1B140F",
                cardCornerRadius: 16,
                cardOpacity: 1.0
            ),
            readerPaper: ReaderPaperThemeConfig(
                texture: .parchment,
                textureIntensity: 0.50,
                linkPaperColors: true,
                lightBackgroundHex: "#F2E5CE",
                lightTextHex: "#342416",
                darkBackgroundHex: "#1C1510",
                darkTextHex: "#D2C0AA"
            ),
            chapterTitle: ChapterTitleThemeConfig(
                alignment: .left,
                sizeDelta: 5,
                colorHex: nil,
                decoration: .cinnabarStamp,
                bottomSpacing: 20
            ),
            commentStyle: CommentStyleThemeConfig(
                bubbleStyle: .stamp,
                bubbleFillHex: nil,
                bubbleTextHex: nil,
                bubbleBorderHex: nil,
                bubbleCornerRadius: 4,
                godCommentStyle: .classicBox
            )
        ),
        ThemePack(
            id: "builtin.pineSmokeNight",
            name: "松烟夜读",
            tagline: "静谧松烟靛青与低眩光护眼",
            isBuiltIn: true,
            baseSkin: .songInk,
            chrome: ChromeThemeConfig(
                accentHex: "#35536B",
                canvasTintHex: "#EEF1F3",
                darkAccentHex: "#6FA3C7",
                darkCanvasTintHex: "#0D1116",
                cardCornerRadius: 16,
                cardOpacity: 1.0
            ),
            readerPaper: ReaderPaperThemeConfig(
                texture: .kraft,
                textureIntensity: 0.35,
                linkPaperColors: true,
                lightBackgroundHex: "#ECEFF2",
                lightTextHex: "#1E262E",
                darkBackgroundHex: "#0E1318",
                darkTextHex: "#C0CBD4"
            ),
            chapterTitle: ChapterTitleThemeConfig(
                alignment: .left,
                sizeDelta: 4,
                colorHex: nil,
                decoration: .thinLine,
                bottomSpacing: 18
            ),
            commentStyle: CommentStyleThemeConfig(
                bubbleStyle: .minimal,
                bubbleFillHex: nil,
                bubbleTextHex: nil,
                bubbleBorderHex: nil,
                bubbleCornerRadius: 6,
                godCommentStyle: .accentBar
            )
        )
    ]
}
