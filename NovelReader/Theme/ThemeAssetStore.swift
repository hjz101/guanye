import CoreImage
import Foundation
import ImageIO
import UIKit

// MARK: - Downsampled Image Asset Cache (120Hz Safe)

/// Manages downsampled theme background images & custom icons on disk with a byte-capped NSCache
/// so CoreText `draw(_:)` and SwiftUI views never decode full-resolution photos during
/// scrolling/curling.
final class ThemeAssetStore: @unchecked Sendable {
    static let shared = ThemeAssetStore()

    private let cache = NSCache<NSString, UIImage>()
    private let thumbnailCache = NSCache<NSString, UIImage>()
    private let tabBarCache = NSCache<NSString, UIImage>()
    let fileManager = FileManager.default
    let directoryURL: URL
    private let resolvedBasePath: String
    let libraryLock = NSLock()
    var cachedLibraryManifest: [ThemeLibraryAsset]? = nil
    var cachedProtectedFilenameSet: Set<String>? = nil
    private var memoryWarningToken: NSObjectProtocol?

    init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directoryURL = appSupport.appendingPathComponent("ThemeAssets", isDirectory: true)
        }
        cache.countLimit = 28
        cache.totalCostLimit = 48 * 1024 * 1024 // 48 MB decoded full wallpaper budget
        thumbnailCache.countLimit = 260
        thumbnailCache.totalCostLimit = 18 * 1024 * 1024 // 18 MB for ~260 crisp grid thumbnails
        tabBarCache.countLimit = 160
        tabBarCache.totalCostLimit = 6 * 1024 * 1024
        try? fileManager.createDirectory(at: self.directoryURL, withIntermediateDirectories: true)
        self.resolvedBasePath = self.directoryURL.standardizedFileURL.resolvingSymlinksInPath().path

        memoryWarningToken = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.clearMemoryCaches()
        }
    }

    deinit {
        if let token = memoryWarningToken {
            NotificationCenter.default.removeObserver(token)
        }
    }

    func clearMemoryCaches() {
        cache.removeAllObjects()
        thumbnailCache.removeAllObjects()
        tabBarCache.removeAllObjects()
    }

    private static func imageByteCost(_ image: UIImage) -> Int {
        if let cg = image.cgImage {
            return max(1, cg.bytesPerRow * cg.height)
        }
        let w = Int(image.size.width * image.scale)
        let h = Int(image.size.height * image.scale)
        return max(1, w * h * 4)
    }

    /// Downsamples raw image data via ImageIO without decoding full-resolution bitmaps into RAM.
    func saveImage(from rawData: Data, maxDimension: CGFloat = 1600) throws -> String {
        let resized: UIImage
        if let thumb = Self.downsampledImage(from: rawData, maxPixelSize: Int(maxDimension)) {
            resized = thumb
        } else if let original = UIImage(data: rawData) {
            resized = downsample(original, maxDimension: maxDimension)
        } else {
            throw NSError(domain: "ThemeAssetStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法解析所选图片"])
        }
        guard let jpegData = resized.jpegData(compressionQuality: 0.82) else {
            throw NSError(domain: "ThemeAssetStore", code: 2, userInfo: [NSLocalizedDescriptionKey: "图片压缩失败"])
        }
        let filename = "bg_\(UUID().uuidString).jpg"
        let dest = directoryURL.appendingPathComponent(filename)
        try jpegData.write(to: dest, options: .atomic)
        cache.setObject(resized, forKey: filename as NSString, cost: Self.imageByteCost(resized))
        return filename
    }

    /// Downsamples a custom icon image to at most `maxDimension` px and saves as PNG to preserve alpha transparency.
    func saveIconImage(from rawData: Data, maxDimension: CGFloat = 192) throws -> String {
        let resized: UIImage
        if let thumb = Self.downsampledImage(from: rawData, maxPixelSize: Int(maxDimension)) {
            resized = thumb
        } else if let original = UIImage(data: rawData) {
            resized = downsample(original, maxDimension: maxDimension, opaque: false)
        } else {
            throw NSError(domain: "ThemeAssetStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法解析所选图标图片"])
        }
        guard let pngData = resized.pngData() else {
            throw NSError(domain: "ThemeAssetStore", code: 2, userInfo: [NSLocalizedDescriptionKey: "图标编码失败"])
        }
        let filename = "icon_\(UUID().uuidString).png"
        let dest = directoryURL.appendingPathComponent(filename)
        try pngData.write(to: dest, options: .atomic)
        cache.setObject(resized, forKey: filename as NSString, cost: Self.imageByteCost(resized))
        return filename
    }

    /// Saves raw already-encoded asset bytes (used when extracting bundled images from a `.qtheme` ZIP archive or WebDAV).
    func saveRawAssetData(_ data: Data, preferredExtension: String, exactFilename: String? = nil) throws -> String {
        let ext = preferredExtension.isEmpty ? "png" : preferredExtension.lowercased()
        let filename: String
        if let exact = exactFilename, !exact.isEmpty, confinedURL(for: exact) != nil {
            filename = exact
        } else {
            let prefix = ext == "png" ? "icon_" : "bg_"
            filename = "\(prefix)\(UUID().uuidString).\(ext)"
        }
        let dest = directoryURL.appendingPathComponent(filename)
        try data.write(to: dest, options: .atomic)
        // Defer decoding until needed so importing multi-asset .qtheme archives does not spike RAM.
        cache.removeObject(forKey: filename as NSString)
        return filename
    }

    /// Re-compresses oversized legacy background assets (> 450 KB) in-place to save disk space and RAM.
    @discardableResult
    func compressOversizedAssets(
        maxDimension: CGFloat = 1600,
        jpegQuality: CGFloat = 0.78,
        minBytesThreshold: Int = 450 * 1024
    ) -> (compressedCount: Int, savedBytes: Int64) {
        guard let contents = try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else {
            return (0, 0)
        }

        var count = 0
        var saved: Int64 = 0
        for url in contents {
            let name = url.lastPathComponent
            if name == Self.libraryManifestFilename || name.hasPrefix("icon_") { continue }
            let ext = url.pathExtension.lowercased()
            guard ext == "jpg" || ext == "jpeg" || ext == "png" else { continue }
            let origSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard origSize >= minBytesThreshold else { continue }
            guard let img = Self.downsampledImage(at: url, maxPixelSize: Int(maxDimension)),
                  let reencoded = (ext == "png" ? img.pngData() : img.jpegData(compressionQuality: jpegQuality)),
                  reencoded.count < origSize - 16 * 1024 else {
                continue
            }
            if (try? reencoded.write(to: url, options: .atomic)) != nil {
                cache.removeObject(forKey: name as NSString)
                count += 1
                saved += Int64(origSize - reencoded.count)
            }
        }
        return (count, saved)
    }

    private static func isSafeFilename(_ filename: String) -> Bool {
        !filename.isEmpty
            && !filename.contains("/")
            && !filename.contains("\\")
            && !filename.contains("..")
            && !filename.contains("\0")
            && URL(fileURLWithPath: filename).lastPathComponent == filename
    }

    /// Resolves a single safe asset filename strictly inside `directoryURL`, rejecting path traversal.
    private func confinedURL(for filename: String?) -> URL? {
        guard let filename, Self.isSafeFilename(filename) else { return nil }
        let candidate = directoryURL.appendingPathComponent(filename)
        let resolvedPath = candidate.standardizedFileURL.resolvingSymlinksInPath().path
        guard resolvedPath.hasPrefix(resolvedBasePath + "/") else { return nil }
        return candidate
    }

    func fileURL(for filename: String?) -> URL? {
        guard let url = confinedURL(for: filename) else { return nil }
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    func image(named filename: String?) -> UIImage? {
        guard let filename, Self.isSafeFilename(filename) else { return nil }
        if let cached = cache.object(forKey: filename as NSString) {
            return cached
        }
        guard let fileURL = confinedURL(for: filename),
              fileManager.fileExists(atPath: fileURL.path) else { return nil }
        // Decode with ImageIO thumbnail cap (2048px) so legacy full-res wallpapers never blow up RAM.
        if let img = Self.downsampledImage(at: fileURL, maxPixelSize: 2048) {
            cache.setObject(img, forKey: filename as NSString, cost: Self.imageByteCost(img))
            return img
        }
        guard let data = try? Data(contentsOf: fileURL),
              let img = UIImage(data: data) else {
            return nil
        }
        cache.setObject(img, forKey: filename as NSString, cost: Self.imageByteCost(img))
        return img
    }

    /// Fast O(1) synchronous memory-cache lookup for grid/card thumbnails (never touches disk).
    func cachedThumbnail(named filename: String?, maxPixelSize: Int) -> UIImage? {
        guard let filename, !filename.isEmpty else { return nil }
        let bucket = Self.normalizedThumbnailBucket(maxPixelSize)
        let key = "\(filename)_t\(bucket)" as NSString
        if let thumb = thumbnailCache.object(forKey: key) {
            return thumb
        }
        if let full = cache.object(forKey: filename as NSString) {
            return full
        }
        return nil
    }

    /// Decodes a memory-light thumbnail off the main thread using ImageIO so scrolling 500+ assets stays at 120Hz.
    func loadThumbnail(named filename: String?, maxPixelSize: Int = 320) async -> UIImage? {
        guard let filename, !filename.isEmpty else { return nil }
        if let hit = cachedThumbnail(named: filename, maxPixelSize: maxPixelSize) {
            return hit
        }
        guard let fileURL = confinedURL(for: filename) else { return nil }
        let bucket = Self.normalizedThumbnailBucket(maxPixelSize)
        let key = "\(filename)_t\(bucket)" as NSString
        return await Task.detached(priority: .userInitiated) { [weak self] () -> UIImage? in
            guard let self else { return nil }
            if let hit = self.thumbnailCache.object(forKey: key) {
                return hit
            }
            guard let img = Self.downsampledImage(at: fileURL, maxPixelSize: bucket) else {
                return nil
            }
            self.thumbnailCache.setObject(img, forKey: key, cost: Self.imageByteCost(img))
            return img
        }.value
    }

    private static func normalizedThumbnailBucket(_ requested: Int) -> Int {
        if requested <= 96 { return 96 }
        if requested <= 180 { return 180 }
        if requested <= 360 { return 360 }
        return 540
    }

    /// Fast O(1) synchronous memory-cache lookup for blurred wallpapers (never runs CoreImage on main thread).
    func cachedBlurredImage(named filename: String?, radius: Double) -> UIImage? {
        guard let filename, !filename.isEmpty else { return nil }
        guard radius.isFinite, radius >= 0.5 else {
            return cache.object(forKey: filename as NSString)
        }
        let rounded = Int(min(radius, 100).rounded())
        let cacheKey = "\(filename)_blur_\(rounded)" as NSString
        return cache.object(forKey: cacheKey)
    }

    /// Loads and optionally Gaussian-blurs a wallpaper off the main thread for zero-hitch Theme Studio scrolling.
    func loadBlurredImage(named filename: String?, radius: Double) async -> UIImage? {
        guard let filename, !filename.isEmpty else { return nil }
        if let hit = cachedBlurredImage(named: filename, radius: radius) {
            return hit
        }
        return await Task.detached(priority: .userInitiated) { [weak self] () -> UIImage? in
            self?.blurredImage(named: filename, radius: radius)
        }.value
    }

    /// Returns a cached Gaussian-blurred wallpaper for 120Hz CoreText & SwiftUI rendering without per-frame filter cost.
    func blurredImage(named filename: String?, radius: Double) -> UIImage? {
        guard let filename, Self.isSafeFilename(filename) else { return nil }
        guard radius.isFinite, radius >= 0.5 else { return image(named: filename) }
        let rounded = Int(min(radius, 100).rounded())
        let cacheKey = "\(filename)_blur_\(rounded)" as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }
        guard let fileURL = confinedURL(for: filename),
              fileManager.fileExists(atPath: fileURL.path) else { return nil }
        guard let raw = Self.downsampledImage(at: fileURL, maxPixelSize: 900) ?? image(named: filename),
              let ciInput = CIImage(image: raw) else {
            return image(named: filename)
        }
        let clamped = ciInput.clampedToExtent()
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return raw }
        filter.setValue(clamped, forKey: kCIInputImageKey)
        filter.setValue(Double(rounded), forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: ciInput.extent),
              let cg = Self.ciContext.createCGImage(output, from: ciInput.extent) else {
            return raw
        }
        let blurred = UIImage(cgImage: cg, scale: raw.scale, orientation: raw.imageOrientation)
        cache.setObject(blurred, forKey: cacheKey, cost: Self.imageByteCost(blurred))
        return blurred
    }

    /// Background-thread synchronous thumbnail warmer populating `thumbnailCache` without hopping actors.
    @discardableResult
    func warmThumbnailSynchronously(named filename: String?, maxPixelSize: Int) -> UIImage? {
        guard let filename, Self.isSafeFilename(filename) else { return nil }
        let bucket = Self.normalizedThumbnailBucket(maxPixelSize)
        let key = "\(filename)_t\(bucket)" as NSString
        if let hit = thumbnailCache.object(forKey: key) {
            return hit
        }
        guard let fileURL = confinedURL(for: filename),
              fileManager.fileExists(atPath: fileURL.path),
              let img = Self.downsampledImage(at: fileURL, maxPixelSize: bucket) else {
            return nil
        }
        thumbnailCache.setObject(img, forKey: key, cost: Self.imageByteCost(img))
        return img
    }

    /// Pre-decodes a theme pack's global/tab/reader wallpapers, card nine-slice frames, textures,
    /// and custom PNG icon overrides off the main thread so navigation pushes and HUD reveals hit
    /// synchronous memory cache on Frame 0 with zero `.task` pop-in storms.
    func prewarmWallpapers(for pack: ThemePack) {
        var wallpaperTargets: [(filename: String?, blurRadius: Double)] = [
            (pack.chrome.backgroundImageFilename, pack.chrome.backgroundBlur),
            (pack.chrome.darkBackgroundImageFilename, pack.chrome.backgroundBlur),
            (pack.chrome.landscapeBackgroundImageFilename, pack.chrome.backgroundBlur),
            (pack.chrome.darkLandscapeBackgroundImageFilename, pack.chrome.backgroundBlur),
            (pack.readerPaper.backgroundImageFilename, pack.readerPaper.backgroundBlur),
            (pack.readerPaper.darkBackgroundImageFilename, pack.readerPaper.backgroundBlur)
        ]
        for tabOverride in pack.chrome.tabWallpaperOverrides.values {
            let blur = tabOverride.blur ?? pack.chrome.backgroundBlur
            wallpaperTargets.append((tabOverride.lightImageFilename, blur))
            wallpaperTargets.append((tabOverride.darkImageFilename, blur))
        }
        let filteredWallpapers = wallpaperTargets.filter { $0.filename?.isEmpty == false }

        let nineSlice = pack.chrome.settingsCard.nineSlice
        let cardBgFilename = pack.chrome.settingsCard.backgroundImageFilename
        let badgeFilename = pack.chrome.themeBadgeImageFilename
        let defaultCoverFilenames = (pack.chrome.defaultCoverLightFilenames + pack.chrome.defaultCoverDarkFilenames)
            .filter { !$0.isEmpty }

        var iconFilenames: [String] = []
        iconFilenames.reserveCapacity(pack.iconOverrides.count * 2)
        var seenIcons = Set<String>()
        for ov in pack.iconOverrides.values {
            for candidate in [ov.imageFilename, ov.selectedImageFilename, ov.darkImageFilename, ov.darkSelectedImageFilename] {
                if let name = candidate, !name.isEmpty, seenIcons.insert(name).inserted {
                    iconFilenames.append(name)
                }
            }
        }

        let hasCardAssets = (nineSlice?.isEnabled == true && nineSlice?.hasAnyImage == true)
            || (cardBgFilename?.isEmpty == false)
            || (badgeFilename?.isEmpty == false)
            || !defaultCoverFilenames.isEmpty
        guard !filteredWallpapers.isEmpty || hasCardAssets || !iconFilenames.isEmpty else { return }

        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            // 1. Prewarm nine-slice card skins & custom icon stickers FIRST (tiny, visible across every screen).
            if let ns = nineSlice, ns.isEnabled {
                for name in [ns.lightImageFilename, ns.darkImageFilename].compactMap({ $0 }) where !name.isEmpty {
                    _ = self.warmThumbnailSynchronously(named: name, maxPixelSize: 720)
                    if ns.mode == .nineSlice {
                        _ = CardNineSliceImageCache.cachedResizableImage(filename: name, insets: ns.sliceInsets, assetStore: self)
                    }
                }
            }
            if let cardBgFilename, !cardBgFilename.isEmpty {
                _ = self.warmThumbnailSynchronously(named: cardBgFilename, maxPixelSize: 540)
            }
            if let badgeFilename, !badgeFilename.isEmpty {
                _ = self.warmThumbnailSynchronously(named: badgeFilename, maxPixelSize: 180)
            }
            for coverName in defaultCoverFilenames {
                _ = self.warmThumbnailSynchronously(named: coverName, maxPixelSize: 540)
            }
            for iconName in iconFilenames {
                _ = self.warmThumbnailSynchronously(named: iconName, maxPixelSize: 96)
            }

            // 2. Prewarm full & blurred wallpapers.
            var seenWallpaperKeys = Set<String>()
            for item in filteredWallpapers {
                guard let name = item.filename else { continue }
                let roundedBlur = Int(min(max(item.blurRadius, 0), 100).rounded())
                let dedupeKey = "\(name)|\(roundedBlur)"
                guard seenWallpaperKeys.insert(dedupeKey).inserted else { continue }
                _ = self.image(named: name)
                if item.blurRadius >= 0.5 {
                    _ = self.blurredImage(named: name, radius: item.blurRadius)
                }
            }
        }
    }

    private static func downsampledImage(from data: Data, maxPixelSize: Int) -> UIImage? {
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOpts as CFDictionary) else {
            return nil
        }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    private static func downsampledImage(at url: URL, maxPixelSize: Int) -> UIImage? {
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOpts as CFDictionary) else {
            return nil
        }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    func deleteImage(named filename: String?) {
        guard let filename, let fileURL = confinedURL(for: filename) else { return }
        cache.removeObject(forKey: filename as NSString)
        for bucket in [96, 180, 360, 540] {
            thumbnailCache.removeObject(forKey: "\(filename)_t\(bucket)" as NSString)
        }
        tabBarCache.removeObject(forKey: "\(filename)_orig" as NSString)
        tabBarCache.removeObject(forKey: "\(filename)_tmpl" as NSString)
        try? fileManager.removeItem(at: fileURL)
        libraryLock.lock()
        cachedLibraryManifest = nil
        cachedProtectedFilenameSet = nil
        libraryLock.unlock()
    }

    /// Copies an asset to a brand-new filename for duplicated themes so deleting either
    /// pack never damages the other one's file.
    func duplicateImage(named filename: String?) -> String? {
        guard let filename, !filename.isEmpty,
              let sourceURL = fileURL(for: filename),
              let data = try? Data(contentsOf: sourceURL) else {
            return nil
        }
        let ext = sourceURL.pathExtension
        return try? saveRawAssetData(data, preferredExtension: ext)
    }

    /// Removes all asset files in storage that are NOT present in `referencedFilenames`
    /// and NOT protected by the shared Theme Asset Library manifest.
    @discardableResult
    func pruneUnreferencedAssets(keeping referencedFilenames: Set<String>) -> Int {
        guard let contents = try? fileManager.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil) else {
            return 0
        }
        let protected = referencedFilenames.union(protectedLibraryFilenames())
        var removed = 0
        for url in contents {
            let name = url.lastPathComponent
            if name == Self.libraryManifestFilename { continue }
            if !protected.contains(name) {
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
        guard let rawImage: UIImage = {
            if let hit = cachedThumbnail(named: filename, maxPixelSize: 96) { return hit }
            if let url = confinedURL(for: filename),
               let downsampled = Self.downsampledImage(at: url, maxPixelSize: 96) {
                return downsampled
            }
            return image(named: filename)
        }() else { return nil }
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
        tabBarCache.setObject(result, forKey: key, cost: Self.imageByteCost(result))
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
