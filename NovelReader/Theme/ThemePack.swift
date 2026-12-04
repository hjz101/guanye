import Foundation
import SwiftUI
import UIKit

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
    var backgroundImageFilename: String?
    var backgroundBlur: Double
    var backgroundOverlayOpacity: Double
    var cardCornerRadius: Double
    var cardOpacity: Double

    static let `default` = ChromeThemeConfig(
        accentHex: nil,
        canvasTintHex: nil,
        backgroundImageFilename: nil,
        backgroundBlur: 0,
        backgroundOverlayOpacity: 0.65,
        cardCornerRadius: 18,
        cardOpacity: 1.0
    )
}

struct ReaderPaperThemeConfig: Codable, Hashable, Sendable {
    var backgroundImageFilename: String?
    var backgroundOverlayOpacity: Double

    static let `default` = ReaderPaperThemeConfig(
        backgroundImageFilename: nil,
        backgroundOverlayOpacity: 0.65
    )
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
    static let schemaVersion = 1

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
                accentHex: nil,
                canvasTintHex: nil,
                backgroundImageFilename: nil,
                backgroundBlur: 0,
                backgroundOverlayOpacity: 0.65,
                cardCornerRadius: 16,
                cardOpacity: 1.0
            ),
            readerPaper: .default,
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
                accentHex: nil,
                canvasTintHex: nil,
                backgroundImageFilename: nil,
                backgroundBlur: 0,
                backgroundOverlayOpacity: 0.65,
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
        )
    ]
}

// MARK: - Downsampled Image Asset Cache (120Hz Safe)

/// Manages downsampled theme background images & custom icons on disk with an in-memory NSCache
/// so CoreText `draw(_:)` and SwiftUI views never decode full-resolution photos during scrolling/curling.
final class ThemeAssetStore: @unchecked Sendable {
    static let shared = ThemeAssetStore()

    private let cache = NSCache<NSString, UIImage>()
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
        let fileURL = directoryURL.appendingPathComponent(filename)
        try? fileManager.removeItem(at: fileURL)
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
