import Foundation
import SwiftUI
import UIKit

// MARK: - Appearance & Paper Texture Enums

enum AppAppearanceMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "始终浅色"
        case .dark: return "始终深色"
        }
    }

    var shortName: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum ReaderPaperTexture: String, CaseIterable, Identifiable, Codable, Sendable {
    case none
    case xuanPaper
    case kraft
    case parchment
    case gridJournal

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "无纹理"
        case .xuanPaper: return "宣纸纤维"
        case .kraft: return "牛皮纸"
        case .parchment: return "羊皮古卷"
        case .gridJournal: return "护眼方格"
        }
    }

    var deterministicSeed: UInt64 {
        switch self {
        case .none: return 1
        case .xuanPaper: return 0xA11CE501
        case .kraft: return 0xB00C2A47
        case .parchment: return 0xC4A917E3
        case .gridJournal: return 0xD77F0091
        }
    }
}

// MARK: - Sub-Configs

enum ChapterTitleAlignment: String, CaseIterable, Identifiable, Codable, Sendable {
    case left
    case center

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .left: return "左对齐"
        case .center: return "居中"
        }
    }

    var nsTextAlignment: NSTextAlignment {
        self == .center ? .center : .left
    }
}

enum ChapterTitleDecoration: String, CaseIterable, Identifiable, Codable, Sendable {
    case none
    case thinLine
    case doubleBookLine
    case cinnabarStamp

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "无装饰"
        case .thinLine: return "极简细线"
        case .doubleBookLine: return "古籍双线"
        case .cinnabarStamp: return "朱砂印记"
        }
    }
}

enum CommentBubbleStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case brackets
    case capsule
    case stamp
    case minimal

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .brackets: return "古籍括弧"
        case .capsule: return "圆角胶囊"
        case .stamp: return "方形印章"
        case .minimal: return "极简角标"
        }
    }
}

enum GodCommentCardStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case accentBar
    case tintedCard
    case classicBox

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .accentBar: return "竖线引用"
        case .tintedCard: return "淡底卡片"
        case .classicBox: return "古籍批注框"
        }
    }
}

struct ChromeThemeConfig: Codable, Hashable, Sendable {
    var accentHex: String?
    var canvasTintHex: String?
    var darkAccentHex: String?
    var darkCanvasTintHex: String?
    var backgroundImageFilename: String?
    var backgroundBlur: Double
    var backgroundOverlayOpacity: Double
    var cardCornerRadius: Double
    var cardOpacity: Double

    init(
        accentHex: String? = nil,
        canvasTintHex: String? = nil,
        darkAccentHex: String? = nil,
        darkCanvasTintHex: String? = nil,
        backgroundImageFilename: String? = nil,
        backgroundBlur: Double = 0,
        backgroundOverlayOpacity: Double = 0.65,
        cardCornerRadius: Double = 18,
        cardOpacity: Double = 1.0
    ) {
        self.accentHex = accentHex
        self.canvasTintHex = canvasTintHex
        self.darkAccentHex = darkAccentHex
        self.darkCanvasTintHex = darkCanvasTintHex
        self.backgroundImageFilename = backgroundImageFilename
        self.backgroundBlur = backgroundBlur
        self.backgroundOverlayOpacity = backgroundOverlayOpacity
        self.cardCornerRadius = cardCornerRadius
        self.cardOpacity = cardOpacity
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accentHex = try c.decodeIfPresent(String.self, forKey: .accentHex)
        canvasTintHex = try c.decodeIfPresent(String.self, forKey: .canvasTintHex)
        darkAccentHex = try c.decodeIfPresent(String.self, forKey: .darkAccentHex)
        darkCanvasTintHex = try c.decodeIfPresent(String.self, forKey: .darkCanvasTintHex)
        backgroundImageFilename = try c.decodeIfPresent(String.self, forKey: .backgroundImageFilename)
        backgroundBlur = try c.decodeIfPresent(Double.self, forKey: .backgroundBlur) ?? 0
        backgroundOverlayOpacity = try c.decodeIfPresent(Double.self, forKey: .backgroundOverlayOpacity) ?? 0.65
        cardCornerRadius = try c.decodeIfPresent(Double.self, forKey: .cardCornerRadius) ?? 18
        cardOpacity = try c.decodeIfPresent(Double.self, forKey: .cardOpacity) ?? 1.0
    }

    static let `default` = ChromeThemeConfig()
}

struct ReaderPaperThemeConfig: Codable, Hashable, Sendable {
    var backgroundImageFilename: String?
    var backgroundOverlayOpacity: Double
    var texture: ReaderPaperTexture
    var textureIntensity: Double
    var linkPaperColors: Bool
    var lightBackgroundHex: String?
    var lightTextHex: String?
    var darkBackgroundHex: String?
    var darkTextHex: String?

    init(
        backgroundImageFilename: String? = nil,
        backgroundOverlayOpacity: Double = 0.65,
        texture: ReaderPaperTexture = .none,
        textureIntensity: Double = 0.45,
        linkPaperColors: Bool = false,
        lightBackgroundHex: String? = nil,
        lightTextHex: String? = nil,
        darkBackgroundHex: String? = nil,
        darkTextHex: String? = nil
    ) {
        self.backgroundImageFilename = backgroundImageFilename
        self.backgroundOverlayOpacity = backgroundOverlayOpacity
        self.texture = texture
        self.textureIntensity = textureIntensity
        self.linkPaperColors = linkPaperColors
        self.lightBackgroundHex = lightBackgroundHex
        self.lightTextHex = lightTextHex
        self.darkBackgroundHex = darkBackgroundHex
        self.darkTextHex = darkTextHex
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        backgroundImageFilename = try c.decodeIfPresent(String.self, forKey: .backgroundImageFilename)
        backgroundOverlayOpacity = try c.decodeIfPresent(Double.self, forKey: .backgroundOverlayOpacity) ?? 0.65
        texture = try c.decodeIfPresent(ReaderPaperTexture.self, forKey: .texture) ?? .none
        textureIntensity = try c.decodeIfPresent(Double.self, forKey: .textureIntensity) ?? 0.45
        linkPaperColors = try c.decodeIfPresent(Bool.self, forKey: .linkPaperColors) ?? false
        lightBackgroundHex = try c.decodeIfPresent(String.self, forKey: .lightBackgroundHex)
        lightTextHex = try c.decodeIfPresent(String.self, forKey: .lightTextHex)
        darkBackgroundHex = try c.decodeIfPresent(String.self, forKey: .darkBackgroundHex)
        darkTextHex = try c.decodeIfPresent(String.self, forKey: .darkTextHex)
    }

    func resolvedPaperHexPair(isDark: Bool) -> (backgroundHex: String, textHex: String)? {
        guard linkPaperColors else { return nil }
        if isDark {
            guard let bg = darkBackgroundHex, !bg.isEmpty,
                  let txt = darkTextHex, !txt.isEmpty else { return nil }
            return (bg, txt)
        } else {
            guard let bg = lightBackgroundHex, !bg.isEmpty,
                  let txt = lightTextHex, !txt.isEmpty else { return nil }
            return (bg, txt)
        }
    }

    static let `default` = ReaderPaperThemeConfig()
}

struct ChapterTitleThemeConfig: Codable, Hashable, Sendable {
    var alignment: ChapterTitleAlignment
    var sizeDelta: Double
    var colorHex: String?
    var decoration: ChapterTitleDecoration
    var bottomSpacing: Double

    static let `default` = ChapterTitleThemeConfig(
        alignment: .left,
        sizeDelta: 4,
        colorHex: nil,
        decoration: .none,
        bottomSpacing: 18
    )
}

struct CommentStyleThemeConfig: Codable, Hashable, Sendable {
    var bubbleStyle: CommentBubbleStyle
    var bubbleFillHex: String?
    var bubbleTextHex: String?
    var bubbleBorderHex: String?
    var bubbleCornerRadius: Double
    var godCommentStyle: GodCommentCardStyle

    static let `default` = CommentStyleThemeConfig(
        bubbleStyle: .brackets,
        bubbleFillHex: nil,
        bubbleTextHex: nil,
        bubbleBorderHex: nil,
        bubbleCornerRadius: 7,
        godCommentStyle: .accentBar
    )
}

/// Forward-compatible icon slot override schema (activated in Phase 2 Icon Slot Engine).
struct ThemeIconOverride: Codable, Hashable, Sendable {
    var symbolName: String?
    var imageFilename: String?
    var useOriginalColors: Bool

    init(symbolName: String? = nil, imageFilename: String? = nil, useOriginalColors: Bool = false) {
        self.symbolName = symbolName
        self.imageFilename = imageFilename
        self.useOriginalColors = useOriginalColors
    }
}

// MARK: - Unified ThemePack Model

/// Unified theme package shared by built-in skins and user-created custom themes.
/// Supports JSON export/import and future `.qtheme` archive sharing.
struct ThemePack: Identifiable, Codable, Hashable, Sendable {
    static let schemaVersion = 2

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
        self.iconOverrides = iconOverrides
    }

    /// Returns all asset filenames referenced by this pack (wallpapers + custom icon PNGs).
    var referencedAssetFilenames: Set<String> {
        var names: Set<String> = []
        if let bg = chrome.backgroundImageFilename, !bg.isEmpty { names.insert(bg) }
        if let pbg = readerPaper.backgroundImageFilename, !pbg.isEmpty { names.insert(pbg) }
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

// MARK: - Downsampled Image Asset Cache (120Hz Safe)

/// Manages downsampled theme background images & custom icons on disk with an in-memory NSCache
/// so CoreText `draw(_:)` and SwiftUI views never decode full-resolution photos during scrolling/curling.
final class ThemeAssetStore: @unchecked Sendable {
    static let shared = ThemeAssetStore()

    private let cache = NSCache<NSString, UIImage>()
    private let tabBarCache = NSCache<NSString, UIImage>()
    private let fileManager = FileManager.default
    private let directoryURL: URL

    init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directoryURL = appSupport.appendingPathComponent("ThemeAssets", isDirectory: true)
        }
        cache.countLimit = 24
        tabBarCache.countLimit = 32
        try? fileManager.createDirectory(at: self.directoryURL, withIntermediateDirectories: true)
    }

    /// Downsamples raw image data to at most `maxDimension` px on the longest side and saves as JPEG.
    func saveImage(from rawData: Data, maxDimension: CGFloat = 1600) throws -> String {
        guard let original = UIImage(data: rawData) else {
            throw NSError(domain: "ThemeAssetStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法解析所选图片"])
        }
        let resized = downsample(original, maxDimension: maxDimension)
        guard let jpegData = resized.jpegData(compressionQuality: 0.82) else {
            throw NSError(domain: "ThemeAssetStore", code: 2, userInfo: [NSLocalizedDescriptionKey: "图片压缩失败"])
        }
        let filename = "bg_\(UUID().uuidString).jpg"
        let dest = directoryURL.appendingPathComponent(filename)
        try jpegData.write(to: dest, options: .atomic)
        cache.setObject(resized, forKey: filename as NSString)
        return filename
    }

    /// Downsamples a custom icon image to at most `maxDimension` px and saves as PNG to preserve alpha transparency.
    func saveIconImage(from rawData: Data, maxDimension: CGFloat = 192) throws -> String {
        guard let original = UIImage(data: rawData) else {
            throw NSError(domain: "ThemeAssetStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法解析所选图标图片"])
        }
        let resized = downsample(original, maxDimension: maxDimension, opaque: false)
        guard let pngData = resized.pngData() else {
            throw NSError(domain: "ThemeAssetStore", code: 2, userInfo: [NSLocalizedDescriptionKey: "图标编码失败"])
        }
        let filename = "icon_\(UUID().uuidString).png"
        let dest = directoryURL.appendingPathComponent(filename)
        try pngData.write(to: dest, options: .atomic)
        cache.setObject(resized, forKey: filename as NSString)
        return filename
    }

    /// Saves raw already-encoded asset bytes (used when extracting bundled images from a `.qtheme` ZIP archive).
    func saveRawAssetData(_ data: Data, preferredExtension: String) throws -> String {
        let ext = preferredExtension.isEmpty ? "png" : preferredExtension.lowercased()
        let prefix = ext == "png" ? "icon_" : "bg_"
        let filename = "\(prefix)\(UUID().uuidString).\(ext)"
        let dest = directoryURL.appendingPathComponent(filename)
        try data.write(to: dest, options: .atomic)
        if let img = UIImage(data: data) {
            cache.setObject(img, forKey: filename as NSString)
        }
        return filename
    }

    func fileURL(for filename: String?) -> URL? {
        guard let filename, !filename.isEmpty else { return nil }
        let url = directoryURL.appendingPathComponent(filename)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    func image(named filename: String?) -> UIImage? {
        guard let filename, !filename.isEmpty else { return nil }
        if let cached = cache.object(forKey: filename as NSString) {
            return cached
        }
        let fileURL = directoryURL.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: fileURL),
              let img = UIImage(data: data) else {
            return nil
        }
        cache.setObject(img, forKey: filename as NSString)
        return img
    }

    func deleteImage(named filename: String?) {
        guard let filename, !filename.isEmpty else { return }
        cache.removeObject(forKey: filename as NSString)
        tabBarCache.removeObject(forKey: "\(filename)_orig" as NSString)
        tabBarCache.removeObject(forKey: "\(filename)_tmpl" as NSString)
        let fileURL = directoryURL.appendingPathComponent(filename)
        try? fileManager.removeItem(at: fileURL)
    }

    /// Creates an independent on-disk copy of an asset file so duplicated themes never share mutable files.
    func duplicateImage(named filename: String?) -> String? {
        guard let filename, !filename.isEmpty,
              let sourceURL = fileURL(for: filename),
              let data = try? Data(contentsOf: sourceURL) else {
            return nil
        }
        let ext = sourceURL.pathExtension
        return try? saveRawAssetData(data, preferredExtension: ext)
    }

    /// Removes all asset files in storage that are NOT present in `referencedFilenames`.
    @discardableResult
    func pruneUnreferencedAssets(keeping referencedFilenames: Set<String>) -> Int {
        guard let contents = try? fileManager.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil) else {
            return 0
        }
        var removed = 0
        for url in contents {
            let name = url.lastPathComponent
            if !referencedFilenames.contains(name) {
                deleteImage(named: name)
                removed += 1
            }
        }
        return removed
    }

    /// Computes total disk bytes occupied by stored theme assets.
    func totalStorageBytes() -> Int64 {
        guard let contents = try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else {
            return 0
        }
        return contents.reduce(Int64(0)) { acc, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return acc + Int64(size)
        }
    }

    /// Cached 24×24pt UIKit tab bar icon renderer so SwiftUI body updates never re-draw every frame.
    func tabBarImage(named filename: String?, originalColors: Bool) -> UIImage? {
        guard let filename, !filename.isEmpty else { return nil }
        let key = "\(filename)_\(originalColors ? "orig" : "tmpl")" as NSString
        if let cached = tabBarCache.object(forKey: key) {
            return cached
        }
        guard let rawImage = image(named: filename) else { return nil }
        let target = CGSize(width: 24, height: 24)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        let drawn = renderer.image { _ in
            let scale = min(target.width / max(1, rawImage.size.width), target.height / max(1, rawImage.size.height))
            let w = rawImage.size.width * scale
            let h = rawImage.size.height * scale
            rawImage.draw(in: CGRect(x: (target.width - w) * 0.5, y: (target.height - h) * 0.5, width: w, height: h))
        }
        let result = drawn.withRenderingMode(originalColors ? .alwaysOriginal : .alwaysTemplate)
        tabBarCache.setObject(result, forKey: key)
        return result
    }

    private func downsample(_ image: UIImage, maxDimension: CGFloat, opaque: Bool = true) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxDimension, longest > 0 else { return image }
        let scale = maxDimension / longest
        let newSize = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = opaque
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}
