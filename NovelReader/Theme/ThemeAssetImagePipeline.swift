import Foundation
import UIKit

/// Concurrency-safe, deduplicated async image decoding & prefetching pipeline for `ThemeAssetStore`.
/// Prevents duplicate ImageIO/CoreImage work when multiple cells or prefetch requests target the same asset.
actor ThemeAssetImagePipeline {
    static let shared = ThemeAssetImagePipeline()

    private var inFlightThumbnails: [String: Task<UIImage?, Never>] = [:]
    private var inFlightBlurs: [String: Task<UIImage?, Never>] = [:]
    private var prefetchTask: Task<Void, Never>?

    /// Deduplicates concurrent thumbnail decodes for the same `(directory, filename, bucket)`.
    func thumbnail(
        named filename: String?,
        maxPixelSize: Int = 320,
        from store: ThemeAssetStore
    ) async -> UIImage? {
        guard let filename, !filename.isEmpty else { return nil }
        if let hit = store.cachedThumbnail(named: filename, maxPixelSize: maxPixelSize) {
            return hit
        }
        let key = "\(store.directoryURL.path)|\(filename)|t\(maxPixelSize)"
        if let existing = inFlightThumbnails[key] {
            return await existing.value
        }
        let task = Task.detached(priority: .userInitiated) {
            await store.loadThumbnail(named: filename, maxPixelSize: maxPixelSize)
        }
        inFlightThumbnails[key] = task
        let result = await task.value
        inFlightThumbnails[key] = nil
        return result
    }

    /// Deduplicates concurrent blurred wallpaper decodes for the same `(directory, filename, roundedRadius)`.
    func blurredBackdrop(
        named filename: String?,
        radius: Double,
        from store: ThemeAssetStore
    ) async -> UIImage? {
        guard let filename, !filename.isEmpty else { return nil }
        if let hit = store.cachedBlurredImage(named: filename, radius: radius) {
            return hit
        }
        let rounded = Int(min(max(radius, 0), 100).rounded())
        let key = "\(store.directoryURL.path)|\(filename)|b\(rounded)"
        if let existing = inFlightBlurs[key] {
            return await existing.value
        }
        let task = Task.detached(priority: .userInitiated) {
            await store.loadBlurredImage(named: filename, radius: radius)
        }
        inFlightBlurs[key] = task
        let result = await task.value
        inFlightBlurs[key] = nil
        return result
    }

    /// Prefetches a bounded batch of upcoming thumbnails at low priority, cancelling any previous prefetch wave.
    func prefetchThumbnails(
        filenames: [String],
        maxPixelSize: Int = 320,
        from store: ThemeAssetStore,
        limit: Int = 24
    ) {
        prefetchTask?.cancel()
        let targets = Array(filenames.prefix(limit))
        guard !targets.isEmpty else { return }
        prefetchTask = Task(priority: .utility) {
            for name in targets {
                if Task.isCancelled { return }
                if store.cachedThumbnail(named: name, maxPixelSize: maxPixelSize) != nil {
                    continue
                }
                _ = await self.thumbnail(named: name, maxPixelSize: maxPixelSize, from: store)
            }
        }
    }

    func cancelPrefetch() {
        prefetchTask?.cancel()
        prefetchTask = nil
    }
}
