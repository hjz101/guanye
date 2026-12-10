import CoreImage
import Foundation
import ImageIO
import UIKit

// MARK: - Downsampled Image Asset Cache (120Hz Safe)

/// Manages downsampled theme background images & custom icons on disk with an in-memory NSCache
/// so CoreText `draw(_:)` and SwiftUI views never decode full-resolution photos during scrolling/curling.
final class ThemeAssetStore: @unchecked Sendable {
    static let shared = ThemeAssetStore()

    private let cache = NSCache<NSString, UIImage>()
    private let tabBarCache = NSCache<NSString, UIImage>()
    let fileManager = FileManager.default
    let directoryURL: URL
    let libraryLock = NSLock()
    var cachedLibraryManifest: [ThemeLibraryAsset]? = nil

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

    /// Resolves a single safe asset filename strictly inside `directoryURL`, rejecting path traversal.
    private func confinedURL(for filename: String?) -> URL? {
        guard let filename, !filename.isEmpty else { return nil }
        guard !filename.contains("/"),
              !filename.contains("\\"),
              !filename.contains(".."),
              !filename.contains("\0"),
              URL(fileURLWithPath: filename).lastPathComponent == filename else {
            return nil
        }
        let basePath = directoryURL.standardizedFileURL.resolvingSymlinksInPath().path
        let candidate = directoryURL.appendingPathComponent(filename)
        let resolvedPath = candidate.standardizedFileURL.resolvingSymlinksInPath().path
        guard resolvedPath.hasPrefix(basePath + "/") else { return nil }
        return candidate
    }

    func fileURL(for filename: String?) -> URL? {
        guard let url = confinedURL(for: filename) else { return nil }
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    func image(named filename: String?) -> UIImage? {
        guard let filename, let fileURL = confinedURL(for: filename) else { return nil }
        if let cached = cache.object(forKey: filename as NSString) {
            return cached
        }
        // Decode with ImageIO thumbnail cap (2048px) so legacy full-res wallpapers never blow up RAM.
        if let img = Self.downsampledImage(at: fileURL, maxPixelSize: 2048) {
            cache.setObject(img, forKey: filename as NSString)
            return img
        }
        guard let data = try? Data(contentsOf: fileURL),
              let img = UIImage(data: data) else {
            return nil
        }
        cache.setObject(img, forKey: filename as NSString)
        return img
    }

    /// Returns a cached Gaussian-blurred wallpaper for 120Hz CoreText & SwiftUI rendering without per-frame filter cost.
    func blurredImage(named filename: String?, radius: Double) -> UIImage? {
        guard let filename, let fileURL = confinedURL(for: filename) else { return nil }
        guard radius.isFinite, radius >= 0.5 else { return image(named: filename) }
        let rounded = Int(min(radius, 100).rounded())
        let cacheKey = "\(filename)_blur_\(rounded)" as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }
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
        cache.setObject(blurred, forKey: cacheKey)
        return blurred
    }

    /// Pre-decodes and blurs a theme pack's light/dark global & reader wallpapers off the main thread
    /// so theme switching and first-frame reader rendering never stall on CoreImage or disk decode.
    func prewarmWallpapers(for pack: ThemePack) {
        let targets: [(filename: String?, blurRadius: Double)] = [
            (pack.chrome.backgroundImageFilename, pack.chrome.backgroundBlur),
            (pack.chrome.darkBackgroundImageFilename, pack.chrome.backgroundBlur),
            (pack.readerPaper.backgroundImageFilename, pack.readerPaper.backgroundBlur),
            (pack.readerPaper.darkBackgroundImageFilename, pack.readerPaper.backgroundBlur)
        ].filter { $0.filename?.isEmpty == false }
        guard !targets.isEmpty else { return }

        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            for item in targets {
                _ = self.image(named: item.filename)
                if item.blurRadius >= 0.5 {
                    _ = self.blurredImage(named: item.filename, radius: item.blurRadius)
                }
            }
        }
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
        tabBarCache.removeObject(forKey: "\(filename)_orig" as NSString)
        tabBarCache.removeObject(forKey: "\(filename)_tmpl" as NSString)
        try? fileManager.removeItem(at: fileURL)
        libraryLock.lock()
        cachedLibraryManifest = nil
        libraryLock.unlock()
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
