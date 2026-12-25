import ImageIO
import SwiftUI
import UIKit

/// Realistic 3D cloth-bound hardcover book casing with spine crease, stacked paper edge thickness,
/// cinnabar publisher seal, vertical serif typography for coverless books, and ivory belly-band progress.
struct HardcoverBookView: View {
    let book: Book
    var showBellyBand: Bool = true
    var cornerRadius: CGFloat = 8
    var showShadow: Bool = true
    var progressStyle: BookshelfProgressStyle = .none
    var palette: AppSkinPalette? = nil

    @Environment(\.colorScheme) private var colorScheme
    private let themeManager = ThemeManager.shared

    private var resolvedPalette: AppSkinPalette {
        palette ?? themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var progressInfo: BookshelfReadingProgressInfo {
        BookshelfReadingProgressInfo(book: book)
    }

    private var themeChrome: ChromeThemeConfig {
        themeManager.effectivePack(for: colorScheme).chrome
    }

    private var themeDefaultCoverFilename: String? {
        themeChrome.resolvedDefaultCoverFilename(
            forBookKey: book.id.uuidString,
            isDark: colorScheme == .dark
        )
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            // Stacked paper page-edge depth peeking out on the right side
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            AppSkinPalette.covers.pageNear,
                            AppSkinPalette.covers.pageMiddle,
                            AppSkinPalette.covers.pageFar
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(AppSkinPalette.covers.shade.opacity(0.08), lineWidth: 0.5)
                )
                .overlay {
                    if progressStyle == .pageEdgeGauge {
                        BookshelfPageEdgeGaugeOverlay(
                            info: progressInfo,
                            palette: resolvedPalette,
                            cornerRadius: cornerRadius
                        )
                    }
                }
                .padding(.vertical, 3)
                .offset(x: 4.5)
                .shadow(
                    color: showShadow ? AppSkinPalette.covers.shadow.opacity(0.24) : .clear,
                    radius: showShadow ? 8 : 0,
                    x: showShadow ? 3 : 0,
                    y: showShadow ? 6 : 0
                )

            // Main front cover surface: lock layout strictly to proposed bounds via Color.clear.overlay
            // so high-res remote/local `.scaledToFill()` images NEVER expand HStack/ScrollView wider than screen.
            Color.clear
                .overlay {
                    coverContent
                }
                .clipped()
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 3,
                        bottomLeadingRadius: 3,
                        bottomTrailingRadius: cornerRadius,
                        topTrailingRadius: cornerRadius
                    )
                )
                .overlay(alignment: .leading) {
                    // Book spine bevel & hinge groove
                    HStack(spacing: 0) {
                        LinearGradient(
                            colors: [AppSkinPalette.covers.shade.opacity(0.32), Color.clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 7)

                        Rectangle()
                            .fill(AppSkinPalette.covers.highlight.opacity(0.22))
                            .frame(width: 1)

                        Rectangle()
                            .fill(AppSkinPalette.covers.shade.opacity(0.22))
                            .frame(width: 1.2)
                    }
                }
                .overlay {
                    UnevenRoundedRectangle(
                        topLeadingRadius: 3,
                        bottomLeadingRadius: 3,
                        bottomTrailingRadius: cornerRadius,
                        topTrailingRadius: cornerRadius
                    )
                    .strokeBorder(AppSkinPalette.covers.highlight.opacity(0.16), lineWidth: 0.6)
                }
                .overlay(alignment: .bottomLeading) {
                    if let badgeIcon = mediaOverlayIcon {
                        Image(systemName: badgeIcon)
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(AppSkinPalette.covers.highlight)
                            .padding(5)
                            .background(AppSkinPalette.covers.shade.opacity(0.55), in: Circle())
                            .padding(.leading, 10)
                            .padding(.bottom, progressStyle == .bottomBarPie ? 13 : 6)
                    }
                }
                .overlay {
                    if progressStyle == .glassRing || progressStyle == .bottomBarPie || progressStyle == .moonPhase {
                        BookshelfCoverProgressOverlay(
                            info: progressInfo,
                            style: progressStyle,
                            palette: resolvedPalette
                        )
                    }
                }
        }
        .padding(.trailing, progressStyle == .pageEdgeGauge ? 6.5 : 4.5)
    }

    @ViewBuilder
    private var coverContent: some View {
        if themeChrome.forceDefaultCover,
           let defaultFilename = themeDefaultCoverFilename,
           !defaultFilename.isEmpty {
            ThemeDefaultCoverAsyncView(
                filename: defaultFilename,
                assetStore: themeManager.assetStore,
                title: book.title,
                author: book.author
            ) {
                modernEditorialCover
            }
        } else if let localRel = book.coverLocalPath, !localRel.isEmpty {
            CachedLocalCoverImage(
                bookID: book.id,
                relativePath: localRel,
                isCBZ: book.sourceType == .localCBZ
            ) {
                if let remoteStr = book.coverRemoteURL, !remoteStr.isEmpty {
                    CachedCoverImage(urlString: remoteStr, referer: book.sourceIdentifier) {
                        clothEditionCover
                    }
                } else {
                    clothEditionCover
                }
            }
        } else if let remoteStr = book.coverRemoteURL, !remoteStr.isEmpty {
            CachedCoverImage(urlString: remoteStr, referer: book.sourceIdentifier) {
                clothEditionCover
            }
        } else {
            clothEditionCover
        }
    }

    @ViewBuilder
    private var clothEditionCover: some View {
        if let defaultFilename = themeDefaultCoverFilename,
           !defaultFilename.isEmpty {
            ThemeDefaultCoverAsyncView(
                filename: defaultFilename,
                assetStore: themeManager.assetStore,
                title: book.title,
                author: book.author
            ) {
                modernEditorialCover
            }
        } else {
            modernEditorialCover
        }
    }

    private var modernEditorialCover: some View {
        let style = clothPalette(for: book.title)
        let paperBg = AppSkinPalette.covers.modernPaper
        let inkPrimary = AppSkinPalette.covers.modernInk
        let inkMuted = AppSkinPalette.covers.modernMuted

        return ZStack {
            paperBg
            VStack(alignment: .leading, spacing: 6) {
                Rectangle()
                    .fill(style.accent)
                    .frame(height: 4)

                Text(shortSourceBadge)
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundStyle(style.accent)
                    .padding(.top, 2)

                Text(book.title)
                    .font(.bookSerif(size: 13.5, weight: .bold))
                    .foregroundStyle(inkPrimary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 4)

                Text(book.author)
                    .font(.system(size: 9))
                    .foregroundStyle(inkMuted)
                    .lineLimit(1)

                if showBellyBand && progressStyle == .none {
                    let clampedProgress = min(max(book.readingProgress, 0.04), 1.0)
                    Capsule()
                        .fill(inkPrimary.opacity(0.10))
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(style.accent)
                                .mask(alignment: .leading) {
                                    Rectangle().scaleEffect(x: clampedProgress, anchor: .leading)
                                }
                        }
                        .frame(height: 2.5)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .padding(.leading, 4)
        }
    }

    private var mediaOverlayIcon: String? {
        switch book.resolvedMediaCategory {
        case .novel: return nil
        case .audio: return "headphones"
        case .manga: return "photo.on.rectangle.angled"
        case .video: return "play.fill"
        }
    }

    private var shortSourceBadge: String {
        switch book.resolvedMediaCategory {
        case .audio: return "听书"
        case .manga: return "漫画"
        case .video: return "短剧"
        case .novel:
            switch book.sourceType {
            case .localTXT: return "TXT"
            case .localEPUB: return "EPUB"
            case .customAPI: return "API"
            default: return "书源"
            }
        }
    }

    private func loadLocalCover(bookID: UUID, relativePath: String) -> UIImage? {
        LocalCoverImageCache.image(
            bookID: bookID,
            relativePath: relativePath,
            isCBZ: book.sourceType == .localCBZ
        )
    }

    private func clothPalette(for seed: String) -> (top: Color, bottom: Color, accent: Color) {
        AppSkinPalette.covers.cloth(for: seed)
    }

}

struct BookCardView: View {
    let book: Book
    let palette: AppSkinPalette
    var progressStyle: BookshelfProgressStyle = .glassRing
    var transitionSourceID: String? = nil

    private var showsCaptionProgress: Bool {
        progressStyle == .bottomBarPie
            || progressStyle == .fiveNodeBamboo
            || progressStyle == .pageEdgeGauge
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                HardcoverBookView(
                    book: book,
                    progressStyle: progressStyle,
                    palette: palette
                )
                .aspectRatio(0.70, contentMode: .fit)
                .bookTransitionAnchor(
                    sourceID: transitionSourceID ?? "shelf-\(book.id)",
                    bookID: book.id,
                    landingStyle: .pushForward,
                    isActive: transitionSourceID != nil
                )

                if book.isFattenGoalReached {
                    Text("已肥可宰")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(AppSkinPalette.covers.highlight)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(palette.accent, in: Capsule())
                        .fixedSize()
                } else if book.unreadUpdateCount > 0 {
                    BookUnreadBadge(count: book.unreadUpdateCount)
                } else if let fattenLabel = book.fattenStatusBadgeText {
                    Text(fattenLabel)
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.inkPrimary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(palette.cardSurface.opacity(0.92), in: Capsule())
                        .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.5))
                        .fixedSize()
                } else if let hiatusLabel = BookReviewMetaStore.shared.hiatusBadgeText(for: book) {
                    Text(hiatusLabel)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(palette.inkMuted)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(palette.cardElevated.opacity(0.92), in: Capsule())
                        .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.5))
                        .fixedSize()
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 3) {
                    if book.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(palette.accent)
                    }
                    Text(book.title)
                        .font(.bookSerif(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(palette.inkPrimary)
                }

                if showsCaptionProgress {
                    BookshelfCaptionProgressRow(
                        info: BookshelfReadingProgressInfo(book: book),
                        style: progressStyle,
                        palette: palette
                    )
                    .frame(height: 14, alignment: .leading)
                }
            }
        }
    }
}

private struct BookUnreadBadge: View {
    let count: Int

    var body: some View {
        Text(count > 99 ? "99+" : "+\(count)")
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .foregroundStyle(AppSkinPalette.covers.highlight)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(AppSkinPalette.covers.updateBadge, in: Capsule())
            .fixedSize()
            .accessibilityLabel("\(count)章未读")
    }
}

struct BookListRowView: View {
    let book: Book
    let palette: AppSkinPalette
    var progressStyle: BookshelfProgressStyle = .glassRing
    var transitionSourceID: String? = nil

    var body: some View {
        let progressInfo = BookshelfReadingProgressInfo(book: book)
        HStack(spacing: 14) {
            HardcoverBookView(
                book: book,
                showBellyBand: false,
                cornerRadius: 5,
                progressStyle: progressStyle == .pageEdgeGauge ? .pageEdgeGauge : .none,
                palette: palette
            )
            .frame(width: 52, height: 74)
            .bookTransitionAnchor(
                sourceID: transitionSourceID ?? "list-\(book.id)",
                bookID: book.id,
                landingStyle: .pushForward,
                isActive: transitionSourceID != nil
            )

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(book.title)
                        .font(.bookSerif(size: 16, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    if book.unreadUpdateCount > 0 {
                        BookUnreadBadge(count: book.unreadUpdateCount)
                    }
                }

                Text(book.author)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)

                HStack(spacing: 7) {
                    let category = book.resolvedMediaCategory
                    Text(category == .novel ? book.sourceType.displayName : category.label)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(palette.accent.opacity(0.12), in: Capsule())

                    if progressStyle != .none {
                        BookshelfListProgressGlyph(
                            info: progressInfo,
                            style: progressStyle,
                            palette: palette
                        )
                    }

                    if book.totalChapters > 0 {
                        let summaryText = progressInfo.isUnread
                            ? "共 \(book.totalChapters) \(category.unitLabel) · 未读"
                            : "第 \(book.currentChapterIndex + 1)/\(book.totalChapters) \(category.unitLabel) · \(progressInfo.shortLabel)"
                        Text(summaryText)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(progressInfo.isFinished ? palette.accent : palette.inkMuted)
                            .lineLimit(1)
                    } else if progressStyle != .none {
                        Text(progressInfo.shortLabel)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(palette.inkMuted)
                            .lineLimit(1)
                    }
                }
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.inkMuted)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: 0.8)
        )
    }
}


/// Async local cover view: paints synchronously on memory cache hit and decodes off-thread on miss.
private struct CachedLocalCoverImage<Placeholder: View>: View {
    let bookID: UUID
    let relativePath: String
    let isCBZ: Bool
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var loadedImage: UIImage?
    @State private var loadedKey: String = ""

    private var requestKey: String {
        "\(bookID.uuidString)|\(relativePath)|\(isCBZ)"
    }

    private var activeImage: UIImage? {
        let key = requestKey
        if loadedKey == key, let loadedImage {
            return loadedImage
        }
        return LocalCoverImageCache.memoryImage(bookID: bookID, relativePath: relativePath)
    }

    var body: some View {
        let key = requestKey
        Group {
            if let img = activeImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder()
            }
        }
        .task(id: key) {
            if let mem = LocalCoverImageCache.memoryImage(bookID: bookID, relativePath: relativePath) {
                loadedImage = mem
                loadedKey = key
                return
            }
            let img = await LocalCoverImageCache.loadImage(bookID: bookID, relativePath: relativePath, isCBZ: isCBZ)
            guard !Task.isCancelled else { return }
            loadedImage = img
            loadedKey = key
        }
    }
}

/// Downsampled, pre-decoded, memory-cached local covers with async background decoding and memory-warning trimming.
enum LocalCoverImageCache {
    nonisolated(unsafe) private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 140
        cache.totalCostLimit = 48 * 1024 * 1024 // 48 MB
        _ = memoryWarningObserver
        return cache
    }()

    nonisolated(unsafe) private static let memoryWarningObserver: NSObjectProtocol = NotificationCenter.default.addObserver(
        forName: UIApplication.didReceiveMemoryWarningNotification,
        object: nil,
        queue: nil
    ) { _ in
        cache.removeAllObjects()
    }

    static func invalidate(bookID: UUID, relativePath: String? = nil) {
        if let relativePath {
            cache.removeObject(forKey: cacheKey(bookID: bookID, relativePath: relativePath))
        } else {
            cache.removeAllObjects()
        }
    }

    static func trimMemory() {
        cache.removeAllObjects()
    }

    static func memoryImage(bookID: UUID, relativePath: String) -> UIImage? {
        cache.object(forKey: cacheKey(bookID: bookID, relativePath: relativePath))
    }

    static func loadImage(bookID: UUID, relativePath: String, isCBZ: Bool = false) async -> UIImage? {
        let key = cacheKey(bookID: bookID, relativePath: relativePath)
        if let hit = cache.object(forKey: key) { return hit }
        return await Task.detached(priority: .userInitiated) {
            decodeAndStore(bookID: bookID, relativePath: relativePath, isCBZ: isCBZ)
        }.value
    }

    static func image(bookID: UUID, relativePath: String, isCBZ: Bool = false) -> UIImage? {
        let key = cacheKey(bookID: bookID, relativePath: relativePath)
        if let hit = cache.object(forKey: key) { return hit }
        return decodeAndStore(bookID: bookID, relativePath: relativePath, isCBZ: isCBZ)
    }

    private static func decodeAndStore(bookID: UUID, relativePath: String, isCBZ: Bool) -> UIImage? {
        let key = cacheKey(bookID: bookID, relativePath: relativePath)
        if let hit = cache.object(forKey: key) { return hit }
        let dir = LocalFileStorage.booksRootDirectory.appendingPathComponent(bookID.uuidString, isDirectory: true)
        var url = dir.appendingPathComponent(relativePath)
        if isCBZ, !FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("cbz", isDirectory: true).appendingPathComponent(relativePath)
        }
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOpts as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 540
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: cg)
        let cost = max(1, cg.bytesPerRow * cg.height)
        cache.setObject(image, forKey: key, cost: cost)
        return image
    }

    private static func cacheKey(bookID: UUID, relativePath: String) -> NSString {
        "\(bookID.uuidString)|\(relativePath)" as NSString
    }
}

/// Async theme default cover renderer: hits `ThemeAssetStore.thumbnailCache` synchronously
/// and decodes off-thread via `ThemeAssetImagePipeline` on cold cache miss.
private struct ThemeDefaultCoverAsyncView<Fallback: View>: View {
    let filename: String
    let assetStore: ThemeAssetStore
    let title: String
    let author: String
    @ViewBuilder let fallback: () -> Fallback

    @State private var loadedImage: UIImage?
    @State private var loadedFilename: String = ""

    private var activeImage: UIImage? {
        if loadedFilename == filename, let loadedImage {
            return loadedImage
        }
        return assetStore.cachedThumbnail(named: filename, maxPixelSize: 540)
    }

    var body: some View {
        Group {
            if let img = activeImage {
                ZStack(alignment: .bottomLeading) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()

                    LinearGradient(
                        colors: [
                            Color.clear,
                            AppSkinPalette.covers.shade.opacity(0.68)
                        ],
                        startPoint: .center,
                        endPoint: .bottom
                    )

                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.bookSerif(size: 12.5, weight: .bold))
                            .foregroundStyle(AppSkinPalette.covers.highlight)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        if !author.isEmpty {
                            Text(author)
                                .font(.system(size: 9))
                                .foregroundStyle(AppSkinPalette.covers.highlight.opacity(0.82))
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .padding(.leading, 4)
                }
            } else {
                fallback()
            }
        }
        .task(id: filename) {
            if let hit = assetStore.cachedThumbnail(named: filename, maxPixelSize: 540) {
                loadedImage = hit
                loadedFilename = filename
                return
            }
            let decoded = await ThemeAssetImagePipeline.shared.thumbnail(
                named: filename,
                maxPixelSize: 540,
                from: assetStore
            )
            guard !Task.isCancelled else { return }
            loadedImage = decoded
            loadedFilename = filename
        }
    }
}
