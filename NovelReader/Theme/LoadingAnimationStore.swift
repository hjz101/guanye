import Foundation
import ImageIO
import Observation
import SwiftUI
import UIKit

enum LoadingAnimationKind: String, Codable, CaseIterable, Hashable, Sendable {
    case systemSpinner
    case builtInFlipBook
    case builtInInkDots
    case builtInOrbitRing
    case animatedImage
    case customSticker
    case htmlBundle

    var badgeTitle: String {
        switch self {
        case .systemSpinner: return "系统"
        case .builtInFlipBook, .builtInInkDots, .builtInOrbitRing: return "官方"
        case .animatedImage: return "动图"
        case .customSticker: return "贴纸动效"
        case .htmlBundle: return "HTML/SVG"
        }
    }

    var systemImage: String {
        switch self {
        case .systemSpinner: return "progress.indicator"
        case .builtInFlipBook: return "book.pages.fill"
        case .builtInInkDots: return "ellipsis"
        case .builtInOrbitRing: return "rays"
        case .animatedImage: return "photo.stack.fill"
        case .customSticker: return "face.smiling"
        case .htmlBundle: return "chevron.left.forwardslash.chevron.right"
        }
    }

    var isBuiltIn: Bool {
        switch self {
        case .systemSpinner, .builtInFlipBook, .builtInInkDots, .builtInOrbitRing:
            return true
        case .animatedImage, .customSticker, .htmlBundle:
            return false
        }
    }
}

enum LoadingStickerMotion: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case bounce
    case pulse
    case spin

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .bounce: return "轻盈弹跳"
        case .pulse: return "呼吸缩放"
        case .spin: return "顺时针旋转"
        }
    }
}

enum LoadingIndicatorSize: String, Codable, CaseIterable, Identifiable, Sendable {
    case compact
    case regular
    case large

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .compact: return "小巧"
        case .regular: return "标准"
        case .large: return "醒目"
        }
    }

    var dimension: CGFloat {
        switch self {
        case .compact: return 30
        case .regular: return 44
        case .large: return 60
        }
    }
}

struct LoadingAnimationItem: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var name: String
    var author: String?
    var kind: LoadingAnimationKind
    /// Relative filename inside `LoadingAnimationStore.directoryURL` (for `.animatedImage` & `.customSticker`).
    var mediaFilename: String?
    /// Optional motion applied to `.customSticker` (bounce / pulse / spin).
    var stickerMotion: LoadingStickerMotion?
    /// Self-contained HTML/CSS/SVG markup (for `.htmlBundle`).
    var htmlContent: String?
    var isBuiltIn: Bool
    var createdAt: Date

    static let systemSpinnerID = "builtin.loader.system"
    static let builtInFlipBookID = "builtin.loader.flipBook"
    static let builtInInkDotsID = "builtin.loader.inkDots"
    static let builtInOrbitRingID = "builtin.loader.orbitRing"

    static let builtInItems: [LoadingAnimationItem] = [
        LoadingAnimationItem(
            id: builtInFlipBookID,
            name: "翻页书卷",
            author: "观页官方",
            kind: .builtInFlipBook,
            mediaFilename: nil,
            stickerMotion: nil,
            htmlContent: nil,
            isBuiltIn: true,
            createdAt: .distantPast
        ),
        LoadingAnimationItem(
            id: builtInInkDotsID,
            name: "水墨涟漪",
            author: "观页官方",
            kind: .builtInInkDots,
            mediaFilename: nil,
            stickerMotion: nil,
            htmlContent: nil,
            isBuiltIn: true,
            createdAt: .distantPast
        ),
        LoadingAnimationItem(
            id: builtInOrbitRingID,
            name: "液态光环",
            author: "观页官方",
            kind: .builtInOrbitRing,
            mediaFilename: nil,
            stickerMotion: nil,
            htmlContent: nil,
            isBuiltIn: true,
            createdAt: .distantPast
        ),
        LoadingAnimationItem(
            id: systemSpinnerID,
            name: "系统默认",
            author: "iOS 原生",
            kind: .systemSpinner,
            mediaFilename: nil,
            stickerMotion: nil,
            htmlContent: nil,
            isBuiltIn: true,
            createdAt: .distantPast
        )
    ]
}

/// Portable single-file `.guanyeloader` third-party loading animation package.
struct LoadingAnimationPackage: Codable, Sendable {
    var schemaVersion: Int
    var name: String
    var author: String?
    var kind: LoadingAnimationKind
    var stickerMotion: LoadingStickerMotion?
    var htmlContent: String?
    var mediaBase64: String?
    var mediaExtension: String?

    init(
        schemaVersion: Int = 1,
        name: String,
        author: String? = nil,
        kind: LoadingAnimationKind,
        stickerMotion: LoadingStickerMotion? = nil,
        htmlContent: String? = nil,
        mediaBase64: String? = nil,
        mediaExtension: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.name = name
        self.author = author
        self.kind = kind
        self.stickerMotion = stickerMotion
        self.htmlContent = htmlContent
        self.mediaBase64 = mediaBase64
        self.mediaExtension = mediaExtension
    }
}

enum LoadingAnimationError: LocalizedError {
    case unsupportedFormat(String)
    case fileTooLarge(String)
    case invalidPackage(String)
    case missingMediaFile

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext):
            return "暂不支持的加载动画格式（.\(ext)），支持 GIF/APNG/WebP、PNG/JPG 贴纸、HTML/SVG 与 .guanyeloader"
        case .fileTooLarge(let limit):
            return "加载动画文件体积超过上限（\(limit)）"
        case .invalidPackage(let reason):
            return "加载动画包解析失败：\(reason)"
        case .missingMediaFile:
            return "加载动画关联的本地媒体文件不存在"
        }
    }
}

@Observable
@MainActor
final class LoadingAnimationStore {
    static let shared = LoadingAnimationStore()

    static let maxMediaBytes = 8 * 1024 * 1024
    static let maxHTMLBytes = 128 * 1024
    static let maxPackageBytes = 12 * 1024 * 1024

    private enum Keys {
        static let activeAnimationID = "loadingAnim.activeID"
        static let indicatorSize = "loadingAnim.indicatorSize"
        static let customLoadingText = "loadingAnim.customText"
        static let themeBindings = "loadingAnim.themeBindings"
    }

    private let defaults: UserDefaults
    private let fileManager = FileManager.default
    let directoryURL: URL
    @ObservationIgnored private let imageCache = NSCache<NSString, UIImage>()
    private(set) var mediaCacheRevision: Int = 0

    var activeAnimationID: String {
        didSet {
            defaults.set(activeAnimationID, forKey: Keys.activeAnimationID)
            prewarmActiveMedia()
        }
    }

    var indicatorSize: LoadingIndicatorSize {
        didSet { defaults.set(indicatorSize.rawValue, forKey: Keys.indicatorSize) }
    }

    /// Optional custom loading hint text; empty means each screen displays its own contextual message.
    var customLoadingText: String {
        didSet { defaults.set(customLoadingText, forKey: Keys.customLoadingText) }
    }

    /// Optional per-theme loading animation binding: `[ThemePack.id: LoadingAnimationItem.id]`.
    var themeBindings: [String: String] {
        didSet { persistThemeBindings() }
    }

    private(set) var customItems: [LoadingAnimationItem] = []

    var allItems: [LoadingAnimationItem] {
        LoadingAnimationItem.builtInItems + customItems
    }

    @ObservationIgnored private var prewarmingFilenames: Set<String> = []
    @ObservationIgnored private var failedMediaFilenames: Set<String> = []
    @ObservationIgnored nonisolated(unsafe) private var memoryWarningObserver: NSObjectProtocol?

    private var manifestURL: URL {
        directoryURL.appendingPathComponent("manifest.json")
    }

    deinit {
        if let token = memoryWarningObserver {
            NotificationCenter.default.removeObserver(token)
        }
    }

    init(defaults: UserDefaults = .standard, directoryURL: URL? = nil) {
        self.defaults = defaults
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directoryURL = appSupport.appendingPathComponent("LoadingAnimations", isDirectory: true)
        }
        try? fileManager.createDirectory(at: self.directoryURL, withIntermediateDirectories: true)
        imageCache.countLimit = 32
        imageCache.totalCostLimit = 24 * 1024 * 1024

        self.activeAnimationID = defaults.string(forKey: Keys.activeAnimationID) ?? LoadingAnimationItem.builtInFlipBookID
        self.indicatorSize = LoadingIndicatorSize(rawValue: defaults.string(forKey: Keys.indicatorSize) ?? "") ?? .regular
        self.customLoadingText = defaults.string(forKey: Keys.customLoadingText) ?? ""
        self.themeBindings = Self.loadThemeBindings(from: defaults)
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.imageCache.removeAllObjects()
            }
        }

        loadCustomItems()
        if item(forID: activeAnimationID) == nil {
            activeAnimationID = LoadingAnimationItem.builtInFlipBookID
        }
        prewarmActiveMedia()
    }

    // MARK: - Resolution & Cached Media

    func item(forID id: String) -> LoadingAnimationItem? {
        allItems.first(where: { $0.id == id })
    }

    func mediaURL(for item: LoadingAnimationItem) -> URL? {
        guard let filename = item.mediaFilename, !filename.isEmpty else { return nil }
        let url = directoryURL.appendingPathComponent(filename)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    func cachedMediaImage(for item: LoadingAnimationItem) -> UIImage? {
        _ = mediaCacheRevision
        guard let filename = item.mediaFilename, !filename.isEmpty else { return nil }
        let key = filename as NSString
        if let hit = imageCache.object(forKey: key) {
            return hit
        }
        // Never decode synchronously on MainActor; trigger async prewarm and let mediaCacheRevision update view.
        prewarmMedia(for: item)
        return nil
    }

    func prewarmActiveMedia() {
        if let active = item(forID: activeAnimationID) {
            prewarmMedia(for: active)
        }
        for boundID in Set(themeBindings.values) {
            if let bound = item(forID: boundID) {
                prewarmMedia(for: bound)
            }
        }
    }

    func prewarmMedia(for item: LoadingAnimationItem) {
        guard item.kind == .animatedImage || item.kind == .customSticker,
              let filename = item.mediaFilename, !filename.isEmpty,
              imageCache.object(forKey: filename as NSString) == nil,
              !prewarmingFilenames.contains(filename),
              !failedMediaFilenames.contains(filename),
              let url = mediaURL(for: item) else { return }
        prewarmingFilenames.insert(filename)
        let isAnimated = (item.kind == .animatedImage)
        Task.detached(priority: .utility) { [weak self] in
            let decoded = isAnimated
                ? Self.decodeCompactAnimatedImage(at: url, maxPixelSize: 160)
                : Self.decodeStaticThumbnail(at: url, maxPixelSize: 180)
            await MainActor.run {
                guard let self else { return }
                self.prewarmingFilenames.remove(filename)
                if let decoded {
                    let cost = Self.decodedImageByteCost(decoded)
                    self.imageCache.setObject(decoded, forKey: filename as NSString, cost: cost)
                    self.mediaCacheRevision &+= 1
                } else {
                    self.failedMediaFilenames.insert(filename)
                }
            }
        }
    }

    func resolvedAnimation(forThemePackID packID: String?) -> LoadingAnimationItem {
        if let packID, let boundID = themeBindings[packID], let bound = item(forID: boundID) {
            return bound
        }
        if let active = item(forID: activeAnimationID) {
            return active
        }
        return LoadingAnimationItem.builtInItems[0]
    }

    func boundAnimationID(forThemePackID packID: String) -> String? {
        guard let id = themeBindings[packID], item(forID: id) != nil else { return nil }
        return id
    }

    func bindAnimation(_ animationID: String?, forThemePackID packID: String) {
        if let animationID, item(forID: animationID) != nil {
            themeBindings[packID] = animationID
        } else {
            themeBindings.removeValue(forKey: packID)
        }
    }

    func resolvedLoadingCaption(fallback: String?) -> String? {
        let custom = customLoadingText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty { return custom }
        return fallback
    }

    // MARK: - Import (GIF/APNG/WebP, Sticker PNG/JPG, HTML/SVG, .guanyeloader)

    @discardableResult
    func importFile(from url: URL) throws -> LoadingAnimationItem {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.lowercased()
        let baseName = url.deletingPathExtension().lastPathComponent
        let attrs = try? fileManager.attributesOfItem(atPath: url.path)
        let fileSize = (attrs?[.size] as? NSNumber)?.intValue ?? 0

        switch ext {
        case "gif", "apng", "webp":
            if fileSize > Self.maxMediaBytes { throw LoadingAnimationError.fileTooLarge("8 MB") }
            let data = try Data(contentsOf: url)
            return try importAnimatedImageData(data, fileExtension: ext, name: baseName)

        case "png", "jpg", "jpeg":
            if fileSize > Self.maxMediaBytes { throw LoadingAnimationError.fileTooLarge("8 MB") }
            let data = try Data(contentsOf: url)
            // Automatically treat multi-frame APNG as animatedImage; single-frame PNG/JPG as sticker with bounce motion.
            if let src = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(src) > 1 {
                return try importAnimatedImageData(data, fileExtension: "png", name: baseName)
            }
            return try importStickerImageData(data, fileExtension: ext, name: baseName, motion: .bounce)

        case "html", "htm":
            if fileSize > Self.maxHTMLBytes { throw LoadingAnimationError.fileTooLarge("128 KB") }
            let data = try Data(contentsOf: url)
            guard let html = String(data: data, encoding: .utf8), !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw LoadingAnimationError.invalidPackage("HTML 文件编码无效或内容为空")
            }
            return try importHTMLAnimation(name: baseName, htmlContent: html)

        case "svg":
            if fileSize > Self.maxHTMLBytes { throw LoadingAnimationError.fileTooLarge("128 KB") }
            let data = try Data(contentsOf: url)
            guard let svg = String(data: data, encoding: .utf8), svg.lowercased().contains("<svg") else {
                throw LoadingAnimationError.invalidPackage("未检测到有效的 <svg> 标签")
            }
            return try importHTMLAnimation(name: baseName, htmlContent: Self.wrapStandaloneSVGLoader(svg))

        case "guanyeloader", "json":
            if fileSize > Self.maxPackageBytes { throw LoadingAnimationError.fileTooLarge("12 MB") }
            let data = try Data(contentsOf: url)
            return try importPackageData(data, fallbackName: baseName)

        default:
            throw LoadingAnimationError.unsupportedFormat(ext.isEmpty ? "unknown" : ext)
        }
    }

    @discardableResult
    func importAnimatedImageData(_ data: Data, fileExtension: String = "gif", name: String? = nil) throws -> LoadingAnimationItem {
        guard !data.isEmpty else { throw LoadingAnimationError.invalidPackage("动图数据为空") }
        guard data.count <= Self.maxMediaBytes else { throw LoadingAnimationError.fileTooLarge("8 MB") }
        guard let imgSource = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(imgSource) > 0 else {
            throw LoadingAnimationError.invalidPackage("无法解码所选动图")
        }
        let safeExt = ["gif", "apng", "png", "webp"].contains(fileExtension.lowercased()) ? fileExtension.lowercased() : "gif"
        let filename = "loader_anim_\(UUID().uuidString).\(safeExt)"
        try data.write(to: directoryURL.appendingPathComponent(filename), options: .atomic)

        let item = LoadingAnimationItem(
            id: "custom.loader.\(UUID().uuidString)",
            name: sanitizedName(name, fallback: "自定义动图加载"),
            author: nil,
            kind: .animatedImage,
            mediaFilename: filename,
            stickerMotion: nil,
            htmlContent: nil,
            isBuiltIn: false,
            createdAt: Date()
        )
        insertCustomItem(item)
        return item
    }

    @discardableResult
    func importStickerImageData(
        _ data: Data,
        fileExtension: String = "png",
        name: String? = nil,
        motion: LoadingStickerMotion = .bounce
    ) throws -> LoadingAnimationItem {
        guard !data.isEmpty else { throw LoadingAnimationError.invalidPackage("贴纸图片数据为空") }
        guard data.count <= Self.maxMediaBytes else { throw LoadingAnimationError.fileTooLarge("8 MB") }
        let safeExt = ["png", "jpg", "jpeg", "webp"].contains(fileExtension.lowercased()) ? fileExtension.lowercased() : "png"
        let filename = "loader_sticker_\(UUID().uuidString).\(safeExt)"
        let destURL = directoryURL.appendingPathComponent(filename)
        try data.write(to: destURL, options: .atomic)
        guard let thumb = Self.decodeStaticThumbnail(at: destURL, maxPixelSize: 240) else {
            try? fileManager.removeItem(at: destURL)
            throw LoadingAnimationError.invalidPackage("无法解析所选贴纸图片")
        }
        imageCache.setObject(thumb, forKey: filename as NSString, cost: Self.decodedImageByteCost(thumb))

        let item = LoadingAnimationItem(
            id: "custom.loader.\(UUID().uuidString)",
            name: sanitizedName(name, fallback: "自定义贴纸加载"),
            author: nil,
            kind: .customSticker,
            mediaFilename: filename,
            stickerMotion: motion,
            htmlContent: nil,
            isBuiltIn: false,
            createdAt: Date()
        )
        insertCustomItem(item)
        return item
    }

    @discardableResult
    func importHTMLAnimation(
        name: String?,
        author: String? = nil,
        htmlContent: String
    ) throws -> LoadingAnimationItem {
        let trimmed = htmlContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LoadingAnimationError.invalidPackage("HTML/SVG 加载代码为空") }
        guard trimmed.utf8.count <= Self.maxHTMLBytes else { throw LoadingAnimationError.fileTooLarge("128 KB") }

        let item = LoadingAnimationItem(
            id: "custom.loader.\(UUID().uuidString)",
            name: sanitizedName(name, fallback: "第三方 HTML 加载"),
            author: author?.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: .htmlBundle,
            mediaFilename: nil,
            stickerMotion: nil,
            htmlContent: trimmed,
            isBuiltIn: false,
            createdAt: Date()
        )
        insertCustomItem(item)
        return item
    }

    @discardableResult
    func importPackageData(_ data: Data, fallbackName: String? = nil) throws -> LoadingAnimationItem {
        guard data.count <= Self.maxPackageBytes else { throw LoadingAnimationError.fileTooLarge("12 MB") }
        let pkg: LoadingAnimationPackage
        do {
            pkg = try JSONDecoder().decode(LoadingAnimationPackage.self, from: data)
        } catch {
            throw LoadingAnimationError.invalidPackage("JSON 结构不符合 .guanyeloader 规范")
        }

        let resolvedName = sanitizedName(pkg.name, fallback: fallbackName ?? "第三方加载包")
        switch pkg.kind {
        case .htmlBundle:
            guard let html = pkg.htmlContent, !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw LoadingAnimationError.invalidPackage("htmlBundle 缺少 htmlContent")
            }
            return try importHTMLAnimation(name: resolvedName, author: pkg.author, htmlContent: html)

        case .animatedImage:
            guard let b64 = pkg.mediaBase64, let raw = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) else {
                throw LoadingAnimationError.invalidPackage("animatedImage 缺少有效的 mediaBase64")
            }
            var item = try importAnimatedImageData(raw, fileExtension: pkg.mediaExtension ?? "gif", name: resolvedName)
            item.author = pkg.author
            updateCustomItem(item)
            return item

        case .customSticker:
            guard let b64 = pkg.mediaBase64, let raw = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) else {
                throw LoadingAnimationError.invalidPackage("customSticker 缺少有效的 mediaBase64")
            }
            var item = try importStickerImageData(
                raw,
                fileExtension: pkg.mediaExtension ?? "png",
                name: resolvedName,
                motion: pkg.stickerMotion ?? .bounce
            )
            item.author = pkg.author
            updateCustomItem(item)
            return item

        case .systemSpinner, .builtInFlipBook, .builtInInkDots, .builtInOrbitRing:
            throw LoadingAnimationError.invalidPackage("第三方包不支持内置类型")
        }
    }

    // MARK: - Export & Starter Template

    func exportPackageData(for rawItem: LoadingAnimationItem) throws -> Data {
        let item = self.item(forID: rawItem.id) ?? rawItem
        let pkg: LoadingAnimationPackage
        switch item.kind {
        case .htmlBundle:
            pkg = LoadingAnimationPackage(
                name: item.name,
                author: item.author,
                kind: .htmlBundle,
                htmlContent: item.htmlContent
            )
        case .animatedImage, .customSticker:
            guard let url = mediaURL(for: item) else { throw LoadingAnimationError.missingMediaFile }
            let raw = try Data(contentsOf: url)
            pkg = LoadingAnimationPackage(
                name: item.name,
                author: item.author,
                kind: item.kind,
                stickerMotion: item.stickerMotion,
                mediaBase64: raw.base64EncodedString(),
                mediaExtension: url.pathExtension.lowercased()
            )
        case .systemSpinner, .builtInFlipBook, .builtInInkDots, .builtInOrbitRing:
            pkg = Self.starterThirdPartyPackage
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(pkg)
    }

    func exportPackageFile(for rawItem: LoadingAnimationItem) throws -> URL {
        let item = self.item(forID: rawItem.id) ?? rawItem
        let encoded = try exportPackageData(for: item)
        let safeBase = item.name.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        let outURL = fileManager.temporaryDirectory.appendingPathComponent("\(safeBase.isEmpty ? "guanye-loader" : safeBase).guanyeloader")
        try encoded.write(to: outURL, options: .atomic)
        return outURL
    }

    func exportStarterTemplateFile() throws -> URL {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(Self.starterThirdPartyPackage)
        let outURL = fileManager.temporaryDirectory.appendingPathComponent("星轨加载示例.guanyeloader")
        try data.write(to: outURL, options: .atomic)
        return outURL
    }

    static let starterThirdPartyPackage = LoadingAnimationPackage(
        name: "星轨旋转 · 第三方示例",
        author: "观页创作者模板",
        kind: .htmlBundle,
        htmlContent: """
        <style>
          html, body {
            margin: 0; padding: 0; width: 100%; height: 100%;
            background: transparent; display: flex; align-items: center; justify-content: center;
            overflow: hidden;
          }
          svg { width: 88%; height: 88%; animation: spin 1.3s linear infinite; }
          @keyframes spin { from { transform: rotate(0deg); } to { transform: rotate(360deg); } }
        </style>
        <svg viewBox="0 0 48 48" fill="none">
          <circle cx="24" cy="24" r="18" stroke="var(--accent)" stroke-width="2.5" stroke-opacity="0.22"/>
          <path d="M24 6 A18 18 0 0 1 42 24" stroke="var(--accent)" stroke-width="3" stroke-linecap="round"/>
          <circle cx="42" cy="24" r="3" fill="var(--accent)"/>
        </svg>
        """
    )

    // MARK: - Manage Custom Items

    func updateStickerMotion(id: String, motion: LoadingStickerMotion) {
        guard let idx = customItems.firstIndex(where: { $0.id == id && $0.kind == .customSticker }) else { return }
        customItems[idx].stickerMotion = motion
        saveManifest()
    }

    func renameCustomItem(id: String, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = customItems.firstIndex(where: { $0.id == id }) else { return }
        customItems[idx].name = trimmed
        saveManifest()
    }

    func deleteCustomItem(id: String) {
        guard let idx = customItems.firstIndex(where: { $0.id == id }) else { return }
        let removed = customItems.remove(at: idx)
        if let filename = removed.mediaFilename {
            imageCache.removeObject(forKey: filename as NSString)
            try? fileManager.removeItem(at: directoryURL.appendingPathComponent(filename))
        }
        if activeAnimationID == id {
            activeAnimationID = LoadingAnimationItem.builtInFlipBookID
        }
        var updatedBindings = themeBindings
        for (packID, boundID) in themeBindings where boundID == id {
            updatedBindings.removeValue(forKey: packID)
        }
        if updatedBindings != themeBindings {
            themeBindings = updatedBindings
        }
        saveManifest()
    }

    // MARK: - Private Helpers

    private func insertCustomItem(_ item: LoadingAnimationItem) {
        customItems.insert(item, at: 0)
        saveManifest()
        prewarmMedia(for: item)
    }

    private func updateCustomItem(_ item: LoadingAnimationItem) {
        if let idx = customItems.firstIndex(where: { $0.id == item.id }) {
            customItems[idx] = item
            saveManifest()
        }
    }

    private func sanitizedName(_ raw: String?, fallback: String) -> String {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : String(trimmed.prefix(32))
    }

    private func loadCustomItems() {
        guard let data = try? Data(contentsOf: manifestURL),
              let decoded = try? JSONDecoder().decode([LoadingAnimationItem].self, from: data) else {
            customItems = []
            return
        }
        customItems = decoded.filter { item in
            if item.kind == .htmlBundle {
                return !(item.htmlContent?.isEmpty ?? true)
            }
            guard let filename = item.mediaFilename else { return false }
            return fileManager.fileExists(atPath: directoryURL.appendingPathComponent(filename).path)
        }
    }

    private func saveManifest() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(customItems) else { return }
        try? data.write(to: manifestURL, options: .atomic)
    }

    private static func loadThemeBindings(from defaults: UserDefaults) -> [String: String] {
        guard let data = defaults.data(forKey: Keys.themeBindings),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func persistThemeBindings() {
        if let data = try? JSONEncoder().encode(themeBindings) {
            defaults.set(data, forKey: Keys.themeBindings)
        }
    }

    private static func wrapStandaloneSVGLoader(_ svg: String) -> String {
        """
        <style>
          html, body {
            margin: 0; padding: 0; width: 100%; height: 100%;
            background: transparent; display: flex; align-items: center; justify-content: center;
            overflow: hidden;
          }
          svg { width: 88%; height: 88%; animation: pulse 1.2s ease-in-out infinite; }
          @keyframes pulse { 0%, 100% { transform: scale(0.9); opacity: 0.78; } 50% { transform: scale(1.06); opacity: 1; } }
        </style>
        \(svg)
        """
    }

    nonisolated private static func decodeStaticThumbnail(at url: URL, maxPixelSize: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) {
            return UIImage(cgImage: cg)
        }
        return UIImage(contentsOfFile: url.path)
    }

    nonisolated private static func decodeCompactAnimatedImage(at url: URL, maxPixelSize: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        if count == 1 {
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else { return nil }
            return UIImage(cgImage: cg)
        }
        let maxFrames = 24
        let step = max(1, (count + maxFrames - 1) / maxFrames)
        var frames: [UIImage] = []
        var totalDuration: Double = 0
        for idx in Swift.stride(from: 0, to: count, by: step) {
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, idx, opts as CFDictionary) else { continue }
            frames.append(UIImage(cgImage: cg))
            totalDuration += frameDelay(source: source, index: idx) * Double(step)
        }
        guard !frames.isEmpty else { return nil }
        return UIImage.animatedImage(with: frames, duration: max(totalDuration, 0.4))
    }

    nonisolated static func decodedImageByteCost(_ image: UIImage) -> Int {
        let frames = image.images ?? [image]
        let total = frames.reduce(0) { sum, frame in
            if let cg = frame.cgImage {
                return sum + max(1, cg.bytesPerRow * cg.height)
            }
            let w = Int(frame.size.width * frame.scale)
            let h = Int(frame.size.height * frame.scale)
            return sum + max(1, w * h * 4)
        }
        return max(1, total)
    }

    nonisolated private static func frameDelay(source: CGImageSource, index: Int) -> Double {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else { return 0.08 }
        if let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            if let unclamped = gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double, unclamped > 0.01 { return unclamped }
            if let delay = gif[kCGImagePropertyGIFDelayTime] as? Double, delay > 0.01 { return delay }
        }
        if let png = props[kCGImagePropertyPNGDictionary] as? [CFString: Any],
           let delay = png[kCGImagePropertyAPNGDelayTime] as? Double, delay > 0.01 { return delay }
        if let webp = props[kCGImagePropertyWebPDictionary] as? [CFString: Any],
           let delay = webp[kCGImagePropertyWebPDelayTime] as? Double, delay > 0.01 { return delay }
        return 0.08
    }
}
