import CoreImage
import Foundation
import Observation
import UIKit

enum MangaInkFilterMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case original
    case crispInk
    case warmPaper

    var id: String { rawValue }

    var label: String {
        switch self {
        case .original: return "原图"
        case .crispInk: return "黑白锐化"
        case .warmPaper: return "暖纸护眼"
        }
    }

    var systemImage: String {
        switch self {
        case .original: return "photo"
        case .crispInk: return "circle.lefthalf.filled"
        case .warmPaper: return "sun.dust"
        }
    }
}

/// Smart spread layout planner that keeps covers & wide double-spreads intact while pairing portrait pages.
enum MangaSpreadLayoutEngine {
    nonisolated static let wideSpreadAspectThreshold: CGFloat = 1.15

    nonisolated static func isWideSpread(size: CGSize) -> Bool {
        guard size.width > 0, size.height > 0 else { return false }
        return (size.width / size.height) > wideSpreadAspectThreshold
    }

    nonisolated static func smartSpreadRows(
        pageSizes: [CGSize],
        doublePage: Bool,
        rightToLeft: Bool,
        preserveCoverSingle: Bool = true
    ) -> [[Int]] {
        let count = pageSizes.count
        guard count > 0 else { return [] }
        guard doublePage else { return (0..<count).map { [$0] } }

        var rows: [[Int]] = []
        var idx = 0

        if preserveCoverSingle && count > 1 {
            rows.append([0])
            idx = 1
        }

        while idx < count {
            if isWideSpread(size: pageSizes[idx]) {
                rows.append([idx])
                idx += 1
                continue
            }
            if idx + 1 < count, !isWideSpread(size: pageSizes[idx + 1]) {
                let h1 = pageSizes[idx].height
                let h2 = pageSizes[idx + 1].height
                let heightsCompatible: Bool = {
                    guard h1 > 0, h2 > 0 else { return true }
                    return abs(h1 - h2) / max(h1, h2) <= 0.05
                }()
                if heightsCompatible {
                    let pair = rightToLeft ? [idx + 1, idx] : [idx, idx + 1]
                    rows.append(pair)
                    idx += 2
                    continue
                }
            }
            rows.append([idx])
            idx += 1
        }
        return rows
    }
}

/// Persisted manga visual enhancement preferences.
@Observable
@MainActor
final class MangaImageEnhancerStore {
    private enum Keys {
        static let filterMode = "manga.enhancer.filterMode.v1"
        static let preserveCoverSingle = "manga.enhancer.preserveCoverSingle.v1"
    }

    static let shared = MangaImageEnhancerStore()
    private let defaults: UserDefaults

    var filterMode: MangaInkFilterMode {
        didSet { defaults.set(filterMode.rawValue, forKey: Keys.filterMode) }
    }

    var preserveCoverSingle: Bool {
        didSet { defaults.set(preserveCoverSingle, forKey: Keys.preserveCoverSingle) }
    }

    /// Cached natural pixel dimensions keyed by `MangaImageCache.cacheKey(for:)` for smart double-spread layout.
    private(set) var pageSizesByKey: [String: CGSize] = [:]

    func recordPageSize(_ size: CGSize, forKey key: String) {
        guard size.width > 0, size.height > 0 else { return }
        if pageSizesByKey[key] != size {
            if pageSizesByKey.count > 400 {
                pageSizesByKey.removeAll(keepingCapacity: true)
            }
            pageSizesByKey[key] = size
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.filterMode = MangaInkFilterMode(rawValue: defaults.string(forKey: Keys.filterMode) ?? "") ?? .original
        self.preserveCoverSingle = defaults.object(forKey: Keys.preserveCoverSingle) as? Bool ?? true
    }
}

/// CoreImage filter pipeline for de-graying & sharpening scanned black-and-white manga,
/// backed by a 60 MB bounded `NSCache`.
final class MangaImageEnhancer: @unchecked Sendable {
    static let shared = MangaImageEnhancer()

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = 60 * 1024 * 1024
        c.countLimit = 40
        nonisolated(unsafe) let cacheRef = c
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { _ in
            cacheRef.removeAllObjects()
        }
        NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: nil
        ) { _ in
            cacheRef.removeAllObjects()
        }
        return c
    }()

    func cachedEnhanced(mode: MangaInkFilterMode, cacheKey: String) -> UIImage? {
        guard mode != .original else { return nil }
        return cache.object(forKey: "\(cacheKey)|\(mode.rawValue)" as NSString)
    }

    func enhanceAsync(_ image: UIImage, mode: MangaInkFilterMode, cacheKey: String) async -> UIImage {
        guard mode != .original else { return image }
        if let hit = cachedEnhanced(mode: mode, cacheKey: cacheKey) {
            return hit
        }
        return await Task.detached(priority: .userInitiated) { [weak self] in
            self?.enhance(image, mode: mode, cacheKey: cacheKey) ?? image
        }.value
    }

    func enhance(_ image: UIImage, mode: MangaInkFilterMode, cacheKey: String) -> UIImage {
        guard mode != .original else { return image }
        let fullKey = "\(cacheKey)|\(mode.rawValue)" as NSString
        if let hit = cache.object(forKey: fullKey) {
            return hit
        }
        guard let ciInput = CIImage(image: image) else { return image }

        let outputCI: CIImage
        switch mode {
        case .original:
            return image
        case .crispInk:
            let contrast = ciInput.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0.0,
                kCIInputContrastKey: 1.24,
                kCIInputBrightnessKey: 0.04
            ])
            outputCI = contrast.applyingFilter("CIUnsharpMask", parameters: [
                kCIInputRadiusKey: 1.6,
                kCIInputIntensityKey: 0.55
            ])
        case .warmPaper:
            let toned = ciInput.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: 1.08,
                kCIInputBrightnessKey: 0.01
            ])
            outputCI = toned.applyingFilter("CISepiaTone", parameters: [
                kCIInputIntensityKey: 0.18
            ])
        }

        guard let cg = ciContext.createCGImage(outputCI, from: outputCI.extent) else {
            return image
        }
        let result = UIImage(cgImage: cg, scale: image.scale, orientation: image.imageOrientation)
        let cost = cg.bytesPerRow * cg.height
        cache.setObject(result, forKey: fullKey, cost: cost)
        return result
    }

    func clearCache() {
        cache.removeAllObjects()
    }
}
