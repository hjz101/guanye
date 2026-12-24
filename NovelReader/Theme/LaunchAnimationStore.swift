import Foundation
import ImageIO
import Observation
import SwiftUI
import UniformTypeIdentifiers

enum LaunchAnimationKind: String, Codable, CaseIterable, Hashable, Sendable {
    case builtInPageTurn
    case builtInLiquidRipple
    case builtInInkWash
    case video
    case animatedImage
    case htmlBundle

    var badgeTitle: String {
        switch self {
        case .builtInPageTurn, .builtInLiquidRipple, .builtInInkWash:
            return "官方原生"
        case .video:
            return "视频"
        case .animatedImage:
            return "动图"
        case .htmlBundle:
            return "HTML/SVG"
        }
    }

    var systemImage: String {
        switch self {
        case .builtInPageTurn: return "book.pages.fill"
        case .builtInLiquidRipple: return "drop.halffull"
        case .builtInInkWash: return "paintbrush.pointed.fill"
        case .video: return "film.fill"
        case .animatedImage: return "photo.stack.fill"
        case .htmlBundle: return "chevron.left.forwardslash.chevron.right"
        }
    }

    var isBuiltIn: Bool {
        switch self {
        case .builtInPageTurn, .builtInLiquidRipple, .builtInInkWash:
            return true
        case .video, .animatedImage, .htmlBundle:
            return false
        }
    }
}

struct LaunchAnimationItem: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var name: String
    var author: String?
    var tagline: String?
    var kind: LaunchAnimationKind
    /// Relative filename inside `LaunchAnimationStore.directoryURL` (used by `.video` & `.animatedImage`).
    var mediaFilename: String?
    /// Self-contained HTML/CSS/SVG markup (used by `.htmlBundle`).
    var htmlContent: String?
    var suggestedDuration: Double
    var isBuiltIn: Bool
    var createdAt: Date

    static let builtInPageTurnID = "builtin.pageTurn"
    static let builtInLiquidRippleID = "builtin.liquidRipple"
    static let builtInInkWashID = "builtin.inkWash"

    static let builtInItems: [LaunchAnimationItem] = [
        LaunchAnimationItem(
            id: builtInPageTurnID,
            name: "书页启幕",
            author: "观页官方",
            tagline: "立体书页舒展与墨字浮现，随主题配色联动",
            kind: .builtInPageTurn,
            mediaFilename: nil,
            htmlContent: nil,
            suggestedDuration: 2.1,
            isBuiltIn: true,
            createdAt: .distantPast
        ),
        LaunchAnimationItem(
            id: builtInLiquidRippleID,
            name: "液态波纹",
            author: "观页官方",
            tagline: "iOS 27 液态玻璃涟漪扩散与光晕折射",
            kind: .builtInLiquidRipple,
            mediaFilename: nil,
            htmlContent: nil,
            suggestedDuration: 2.2,
            isBuiltIn: true,
            createdAt: .distantPast
        ),
        LaunchAnimationItem(
            id: builtInInkWashID,
            name: "极简墨韵",
            author: "观页官方",
            tagline: "一笔墨痕横扫与朱印落款，清朗克制",
            kind: .builtInInkWash,
            mediaFilename: nil,
            htmlContent: nil,
            suggestedDuration: 2.0,
            isBuiltIn: true,
            createdAt: .distantPast
        )
    ]
}

/// Portable single-file `.guanyesplash` third-party launch animation exchange package.
/// Creators can author HTML/CSS/SVG animations or package a GIF/APNG/short MP4 inside one JSON file.
struct LaunchAnimationPackage: Codable, Sendable {
    var schemaVersion: Int
    var name: String
    var author: String?
    var tagline: String?
    var kind: LaunchAnimationKind
    var suggestedDuration: Double?
    var htmlContent: String?
    var mediaBase64: String?
    var mediaExtension: String?

    init(
        schemaVersion: Int = 1,
        name: String,
        author: String? = nil,
        tagline: String? = nil,
        kind: LaunchAnimationKind,
        suggestedDuration: Double? = nil,
        htmlContent: String? = nil,
        mediaBase64: String? = nil,
        mediaExtension: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.name = name
        self.author = author
        self.tagline = tagline
        self.kind = kind
        self.suggestedDuration = suggestedDuration
        self.htmlContent = htmlContent
        self.mediaBase64 = mediaBase64
        self.mediaExtension = mediaExtension
    }
}

enum LaunchAnimationError: LocalizedError {
    case unsupportedFormat(String)
    case fileTooLarge(String)
    case invalidPackage(String)
    case missingMediaFile

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext):
            return "暂不支持的启动动画格式（.\(ext)），支持 MP4/MOV、GIF/APNG/WebP、HTML/SVG 与 .guanyesplash"
        case .fileTooLarge(let limit):
            return "启动动画文件体积超过上限（\(limit)）"
        case .invalidPackage(let reason):
            return "启动动画包解析失败：\(reason)"
        case .missingMediaFile:
            return "启动动画关联的本地媒体文件不存在"
        }
    }
}

@Observable
@MainActor
final class LaunchAnimationStore {
    static let shared = LaunchAnimationStore()

    static let maxVideoBytes = 25 * 1024 * 1024
    static let maxAnimatedImageBytes = 12 * 1024 * 1024
    static let maxHTMLBytes = 256 * 1024
    static let maxPackageBytes = 32 * 1024 * 1024

    private enum Keys {
        static let isEnabled = "launchAnim.isEnabled"
        static let activeAnimationID = "launchAnim.activeID"
        static let durationSeconds = "launchAnim.durationSeconds"
        static let allowSkip = "launchAnim.allowSkip"
        static let playOnWarmResume = "launchAnim.playOnWarmResume"
        static let muteVideoAudio = "launchAnim.muteVideoAudio"
        static let themeBindings = "launchAnim.themeBindings"
    }

    private let defaults: UserDefaults
    private let fileManager = FileManager.default
    let directoryURL: URL
    @ObservationIgnored private let animatedImageCache = NSCache<NSString, UIImage>()

    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Keys.isEnabled) }
    }

    var activeAnimationID: String {
        didSet { defaults.set(activeAnimationID, forKey: Keys.activeAnimationID) }
    }

    /// Clamped playback duration (`1.0...5.0` seconds).
    var durationSeconds: Double {
        didSet {
            let clamped = min(max(durationSeconds, 1.0), 5.0)
            if clamped != durationSeconds { durationSeconds = clamped; return }
            defaults.set(clamped, forKey: Keys.durationSeconds)
        }
    }

    var allowSkip: Bool {
        didSet { defaults.set(allowSkip, forKey: Keys.allowSkip) }
    }

    var playOnWarmResume: Bool {
        didSet { defaults.set(playOnWarmResume, forKey: Keys.playOnWarmResume) }
    }

    var muteVideoAudio: Bool {
        didSet { defaults.set(muteVideoAudio, forKey: Keys.muteVideoAudio) }
    }

    /// Optional per-theme launch animation binding: `[ThemePack.id: LaunchAnimationItem.id]`.
    var themeBindings: [String: String] {
        didSet { persistThemeBindings() }
    }

    private(set) var customItems: [LaunchAnimationItem] = []

    var allItems: [LaunchAnimationItem] {
        LaunchAnimationItem.builtInItems + customItems
    }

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
            self.directoryURL = appSupport.appendingPathComponent("LaunchAnimations", isDirectory: true)
        }
        try? fileManager.createDirectory(at: self.directoryURL, withIntermediateDirectories: true)
        animatedImageCache.countLimit = 4
        animatedImageCache.totalCostLimit = 24 * 1024 * 1024

        self.isEnabled = defaults.object(forKey: Keys.isEnabled) as? Bool ?? true
        self.activeAnimationID = defaults.string(forKey: Keys.activeAnimationID) ?? LaunchAnimationItem.builtInPageTurnID
        let rawDur = defaults.object(forKey: Keys.durationSeconds) as? Double ?? 2.2
        self.durationSeconds = min(max(rawDur, 1.0), 5.0)
        self.allowSkip = defaults.object(forKey: Keys.allowSkip) as? Bool ?? true
        self.playOnWarmResume = defaults.object(forKey: Keys.playOnWarmResume) as? Bool ?? false
        self.muteVideoAudio = defaults.object(forKey: Keys.muteVideoAudio) as? Bool ?? true
        self.themeBindings = Self.loadThemeBindings(from: defaults)
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.animatedImageCache.removeAllObjects()
            }
        }

        loadCustomItems()
        if item(forID: activeAnimationID) == nil {
            activeAnimationID = LaunchAnimationItem.builtInPageTurnID
        }
    }

    // MARK: - Resolution & Theme Bindings

    func item(forID id: String) -> LaunchAnimationItem? {
        allItems.first(where: { $0.id == id })
    }

    func mediaURL(for item: LaunchAnimationItem) -> URL? {
        guard let filename = item.mediaFilename, !filename.isEmpty else { return nil }
        let url = directoryURL.appendingPathComponent(filename)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    func cachedAnimatedImage(forFilename filename: String) -> UIImage? {
        animatedImageCache.object(forKey: filename as NSString)
    }

    func storeCachedAnimatedImage(_ image: UIImage, forFilename filename: String) {
        let frames = image.images ?? [image]
        let totalCost = frames.reduce(0) { sum, frame in
            if let cg = frame.cgImage {
                return sum + max(1, cg.bytesPerRow * cg.height)
            }
            let w = Int(frame.size.width * frame.scale)
            let h = Int(frame.size.height * frame.scale)
            return sum + max(1, w * h * 4)
        }
        animatedImageCache.setObject(image, forKey: filename as NSString, cost: max(1, totalCost))
    }

    /// Resolves the effective launch animation for the given active `ThemePack.id`,
    /// preferring an explicit theme binding before falling back to the global selection.
    func resolvedAnimation(forThemePackID packID: String?) -> LaunchAnimationItem {
        if let packID, let boundID = themeBindings[packID], let bound = item(forID: boundID) {
            return bound
        }
        if let active = item(forID: activeAnimationID) {
            return active
        }
        return LaunchAnimationItem.builtInItems[0]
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

    func statusBadgeText(forThemePackID packID: String?) -> String {
        guard isEnabled else { return "已关闭" }
        let resolved = resolvedAnimation(forThemePackID: packID)
        return resolved.name
    }

    // MARK: - Import (Video / Animated Image / HTML / SVG / .guanyesplash)

    @discardableResult
    func importFile(from url: URL) throws -> LaunchAnimationItem {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.lowercased()
        let baseName = url.deletingPathExtension().lastPathComponent
        let attrs = try? fileManager.attributesOfItem(atPath: url.path)
        let fileSize = (attrs?[.size] as? NSNumber)?.intValue ?? 0

        switch ext {
        case "mp4", "mov", "m4v":
            if fileSize > Self.maxVideoBytes {
                throw LaunchAnimationError.fileTooLarge("25 MB")
            }
            let data = try Data(contentsOf: url)
            return try importVideoData(data, fileExtension: ext, name: baseName)

        case "gif", "apng", "png", "webp":
            if fileSize > Self.maxAnimatedImageBytes {
                throw LaunchAnimationError.fileTooLarge("12 MB")
            }
            let data = try Data(contentsOf: url)
            return try importAnimatedImageData(data, fileExtension: ext, name: baseName)

        case "html", "htm":
            if fileSize > Self.maxHTMLBytes {
                throw LaunchAnimationError.fileTooLarge("256 KB")
            }
            let data = try Data(contentsOf: url)
            guard let html = String(data: data, encoding: .utf8), !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw LaunchAnimationError.invalidPackage("HTML 文件编码无效或内容为空")
            }
            return try importHTMLAnimation(name: baseName, htmlContent: html)

        case "svg":
            if fileSize > Self.maxHTMLBytes {
                throw LaunchAnimationError.fileTooLarge("256 KB")
            }
            let data = try Data(contentsOf: url)
            guard let svg = String(data: data, encoding: .utf8), svg.lowercased().contains("<svg") else {
                throw LaunchAnimationError.invalidPackage("未检测到有效的 <svg> 标签")
            }
            let wrappedHTML = Self.wrapStandaloneSVGAsHTML(svg)
            return try importHTMLAnimation(name: baseName, htmlContent: wrappedHTML)

        case "guanyesplash", "json":
            if fileSize > Self.maxPackageBytes {
                throw LaunchAnimationError.fileTooLarge("32 MB")
            }
            let data = try Data(contentsOf: url)
            return try importPackageData(data, fallbackName: baseName)

        default:
            throw LaunchAnimationError.unsupportedFormat(ext.isEmpty ? "unknown" : ext)
        }
    }

    @discardableResult
    func importVideoFile(at sourceURL: URL, fileExtension: String = "mp4", name: String? = nil) throws -> LaunchAnimationItem {
        let size = (try? sourceURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size > 0 else { throw LaunchAnimationError.invalidPackage("视频数据为空") }
        guard size <= Self.maxVideoBytes else { throw LaunchAnimationError.fileTooLarge("25 MB") }
        let safeExt = ["mp4", "mov", "m4v"].contains(fileExtension.lowercased()) ? fileExtension.lowercased() : "mp4"
        let id = "custom.\(UUID().uuidString)"
        let filename = "splash_vid_\(UUID().uuidString).\(safeExt)"
        let dest = directoryURL.appendingPathComponent(filename)
        if fileManager.fileExists(atPath: dest.path) {
            try? fileManager.removeItem(at: dest)
        }
        try fileManager.copyItem(at: sourceURL, to: dest)

        let cleanName = sanitizedName(name, fallback: "自定义视频启动")
        let item = LaunchAnimationItem(
            id: id,
            name: cleanName,
            author: nil,
            tagline: "本地视频启动动画",
            kind: .video,
            mediaFilename: filename,
            htmlContent: nil,
            suggestedDuration: 2.8,
            isBuiltIn: false,
            createdAt: Date()
        )
        insertCustomItem(item)
        return item
    }

    @discardableResult
    func importVideoData(_ data: Data, fileExtension: String = "mp4", name: String? = nil) throws -> LaunchAnimationItem {
        guard !data.isEmpty else { throw LaunchAnimationError.invalidPackage("视频数据为空") }
        guard data.count <= Self.maxVideoBytes else { throw LaunchAnimationError.fileTooLarge("25 MB") }
        let safeExt = ["mp4", "mov", "m4v"].contains(fileExtension.lowercased()) ? fileExtension.lowercased() : "mp4"
        let id = "custom.\(UUID().uuidString)"
        let filename = "splash_vid_\(UUID().uuidString).\(safeExt)"
        let dest = directoryURL.appendingPathComponent(filename)
        try data.write(to: dest, options: .atomic)

        let cleanName = sanitizedName(name, fallback: "自定义视频启动")
        let item = LaunchAnimationItem(
            id: id,
            name: cleanName,
            author: nil,
            tagline: "本地视频启动动画",
            kind: .video,
            mediaFilename: filename,
            htmlContent: nil,
            suggestedDuration: 2.8,
            isBuiltIn: false,
            createdAt: Date()
        )
        insertCustomItem(item)
        return item
    }

    @discardableResult
    func importAnimatedImageData(_ data: Data, fileExtension: String = "gif", name: String? = nil) throws -> LaunchAnimationItem {
        guard !data.isEmpty else { throw LaunchAnimationError.invalidPackage("动图数据为空") }
        guard data.count <= Self.maxAnimatedImageBytes else { throw LaunchAnimationError.fileTooLarge("12 MB") }
        guard let imgSource = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(imgSource) > 0 else {
            throw LaunchAnimationError.invalidPackage("无法解码所选动图/图片文件")
        }
        let safeExt = ["gif", "apng", "png", "webp"].contains(fileExtension.lowercased()) ? fileExtension.lowercased() : "gif"
        let id = "custom.\(UUID().uuidString)"
        let filename = "splash_img_\(UUID().uuidString).\(safeExt)"
        let dest = directoryURL.appendingPathComponent(filename)
        try data.write(to: dest, options: .atomic)

        let cleanName = sanitizedName(name, fallback: "自定义动图启动")
        let item = LaunchAnimationItem(
            id: id,
            name: cleanName,
            author: nil,
            tagline: "GIF / APNG 动图启动动画",
            kind: .animatedImage,
            mediaFilename: filename,
            htmlContent: nil,
            suggestedDuration: 2.4,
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
        tagline: String? = nil,
        htmlContent: String,
        suggestedDuration: Double = 2.4
    ) throws -> LaunchAnimationItem {
        let trimmed = htmlContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LaunchAnimationError.invalidPackage("HTML/SVG 动画代码为空") }
        guard trimmed.utf8.count <= Self.maxHTMLBytes else { throw LaunchAnimationError.fileTooLarge("256 KB") }

        let id = "custom.\(UUID().uuidString)"
        let item = LaunchAnimationItem(
            id: id,
            name: sanitizedName(name, fallback: "第三方 HTML/SVG 动画"),
            author: author?.trimmingCharacters(in: .whitespacesAndNewlines),
            tagline: tagline?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "离线 HTML/CSS/SVG 启动包",
            kind: .htmlBundle,
            mediaFilename: nil,
            htmlContent: trimmed,
            suggestedDuration: min(max(suggestedDuration, 1.0), 5.0),
            isBuiltIn: false,
            createdAt: Date()
        )
        insertCustomItem(item)
        return item
    }

    @discardableResult
    func importPackageData(_ data: Data, fallbackName: String? = nil) throws -> LaunchAnimationItem {
        guard data.count <= Self.maxPackageBytes else { throw LaunchAnimationError.fileTooLarge("32 MB") }
        let pkg: LaunchAnimationPackage
        do {
            pkg = try JSONDecoder().decode(LaunchAnimationPackage.self, from: data)
        } catch {
            throw LaunchAnimationError.invalidPackage("JSON 结构不符合 .guanyesplash 规范")
        }

        let resolvedName = sanitizedName(pkg.name, fallback: fallbackName ?? "第三方启动包")
        let suggested = min(max(pkg.suggestedDuration ?? 2.4, 1.0), 5.0)

        switch pkg.kind {
        case .htmlBundle:
            guard let html = pkg.htmlContent, !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw LaunchAnimationError.invalidPackage("htmlBundle 缺少 htmlContent")
            }
            return try importHTMLAnimation(
                name: resolvedName,
                author: pkg.author,
                tagline: pkg.tagline,
                htmlContent: html,
                suggestedDuration: suggested
            )

        case .animatedImage:
            guard let b64 = pkg.mediaBase64, let raw = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) else {
                throw LaunchAnimationError.invalidPackage("animatedImage 缺少有效的 mediaBase64")
            }
            var item = try importAnimatedImageData(raw, fileExtension: pkg.mediaExtension ?? "gif", name: resolvedName)
            item.author = pkg.author
            item.tagline = pkg.tagline ?? item.tagline
            item.suggestedDuration = suggested
            updateCustomItem(item)
            return item

        case .video:
            guard let b64 = pkg.mediaBase64, let raw = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) else {
                throw LaunchAnimationError.invalidPackage("video 缺少有效的 mediaBase64")
            }
            var item = try importVideoData(raw, fileExtension: pkg.mediaExtension ?? "mp4", name: resolvedName)
            item.author = pkg.author
            item.tagline = pkg.tagline ?? item.tagline
            item.suggestedDuration = suggested
            updateCustomItem(item)
            return item

        case .builtInPageTurn, .builtInLiquidRipple, .builtInInkWash:
            throw LaunchAnimationError.invalidPackage("第三方包不支持内置动画类型")
        }
    }

    // MARK: - Export & Starter Sample

    func exportPackageData(for item: LaunchAnimationItem) throws -> Data {
        let pkg: LaunchAnimationPackage
        switch item.kind {
        case .htmlBundle:
            pkg = LaunchAnimationPackage(
                name: item.name,
                author: item.author,
                tagline: item.tagline,
                kind: .htmlBundle,
                suggestedDuration: item.suggestedDuration,
                htmlContent: item.htmlContent
            )
        case .animatedImage, .video:
            guard let url = mediaURL(for: item) else { throw LaunchAnimationError.missingMediaFile }
            let raw = try Data(contentsOf: url)
            pkg = LaunchAnimationPackage(
                name: item.name,
                author: item.author,
                tagline: item.tagline,
                kind: item.kind,
                suggestedDuration: item.suggestedDuration,
                mediaBase64: raw.base64EncodedString(),
                mediaExtension: url.pathExtension.lowercased()
            )
        case .builtInPageTurn, .builtInLiquidRipple, .builtInInkWash:
            // Export a ready-to-edit third-party starter template if user exports from a built-in item
            pkg = Self.starterThirdPartyPackage
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(pkg)
    }

    func exportPackageFile(for item: LaunchAnimationItem) throws -> URL {
        let encoded = try exportPackageData(for: item)
        let safeBase = item.name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let filename = "\(safeBase.isEmpty ? "guanye-splash" : safeBase).guanyesplash"
        let outURL = fileManager.temporaryDirectory.appendingPathComponent(filename)
        try encoded.write(to: outURL, options: .atomic)
        return outURL
    }

    func exportStarterTemplateFile() throws -> URL {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(Self.starterThirdPartyPackage)
        let outURL = fileManager.temporaryDirectory.appendingPathComponent("星辰翻页示例.guanyesplash")
        try data.write(to: outURL, options: .atomic)
        return outURL
    }

    static let starterThirdPartyPackage = LaunchAnimationPackage(
        name: "星辰书页 · 第三方示例",
        author: "观页创作者模板",
        tagline: "支持 CSS 动画、SVG 描边与 {{accent}} / {{bg}} / {{ink}} 主题联动变量",
        kind: .htmlBundle,
        suggestedDuration: 2.4,
        htmlContent: """
        <style>
          html, body {
            margin: 0; padding: 0; width: 100%; height: 100%;
            background: var(--bg); color: var(--ink);
            display: flex; align-items: center; justify-content: center;
            overflow: hidden; font-family: -apple-system, "PingFang SC", serif;
          }
          .stage { text-align: center; animation: rise 0.9s cubic-bezier(.22,1,.36,1) both; }
          .ring {
            width: 112px; height: 112px; margin: 0 auto 22px;
            border-radius: 50%; border: 1.5px solid var(--accent);
            display: flex; align-items: center; justify-content: center;
            box-shadow: 0 0 36px color-mix(in srgb, var(--accent) 26%, transparent);
            animation: pulse 1.8s ease-in-out infinite;
          }
          .title { font-size: 30px; font-weight: 700; letter-spacing: 0.24em; margin-left: 0.24em; }
          .sub { margin-top: 8px; font-size: 12px; opacity: 0.62; letter-spacing: 0.16em; }
          @keyframes rise {
            from { opacity: 0; transform: translateY(18px) scale(0.95); }
            to { opacity: 1; transform: translateY(0) scale(1); }
          }
          @keyframes pulse {
            0%, 100% { transform: scale(0.96); opacity: 0.85; }
            50% { transform: scale(1.04); opacity: 1; }
          }
        </style>
        <div class="stage">
          <div class="ring">
            <svg width="46" height="46" viewBox="0 0 48 48" fill="none">
              <path d="M24 6L27.8 18.2L40 22L27.8 25.8L24 38L20.2 25.8L8 22L20.2 18.2Z"
                    stroke="var(--accent)" stroke-width="2.2" fill="color-mix(in srgb, var(--accent) 18%, transparent)"/>
            </svg>
          </div>
          <div class="title">{{appName}}</div>
          <div class="sub">开卷有益 · 静候落墨</div>
        </div>
        """
    )

    // MARK: - Manage Custom Items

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
            animatedImageCache.removeObject(forKey: filename as NSString)
            try? fileManager.removeItem(at: directoryURL.appendingPathComponent(filename))
        }
        if activeAnimationID == id {
            activeAnimationID = LaunchAnimationItem.builtInPageTurnID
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

    private func insertCustomItem(_ item: LaunchAnimationItem) {
        customItems.insert(item, at: 0)
        saveManifest()
    }

    private func updateCustomItem(_ item: LaunchAnimationItem) {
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
              let decoded = try? JSONDecoder().decode([LaunchAnimationItem].self, from: data) else {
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

    private static func wrapStandaloneSVGAsHTML(_ svg: String) -> String {
        """
        <style>
          html, body {
            margin: 0; padding: 0; width: 100%; height: 100%;
            background: var(--bg);
            display: flex; align-items: center; justify-content: center;
            overflow: hidden;
          }
          svg { max-width: 82vw; max-height: 70vh; animation: svgIn 0.8s ease-out both; }
          @keyframes svgIn {
            from { opacity: 0; transform: scale(0.92); }
            to { opacity: 1; transform: scale(1); }
          }
        </style>
        \(svg)
        """
    }
}
