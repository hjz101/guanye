import CryptoKit
import ImageIO
import SwiftUI
import UIKit

/// Owns chapter identity for bootstrap and privacy-resume payloads across view reloads.
@MainActor
final class ChapterMediaResources<Resource> {
    private struct Payload {
        let chapterIndex: Int
        let resource: Resource
    }

    private var initial: Payload?
    private var active: Payload?
    private var privacyResume: Payload?

    init(initial: Resource?, chapterIndex: Int) {
        self.initial = initial.map { Payload(chapterIndex: chapterIndex, resource: $0) }
    }

    func bootstrap(at index: Int, use: (Resource) -> Void, resolve: () async -> Void) async {
        let initial = self.initial
        self.initial = nil
        if let initial, initial.chapterIndex == index {
            use(initial.resource)
            return
        }
        if let resumed = takePrivacyResume(at: index) {
            use(resumed)
            return
        }
        await resolve()
    }

    func beginChapter() {
        active = nil
        privacyResume = nil
    }

    func commit(_ resource: Resource, at index: Int) {
        active = Payload(chapterIndex: index, resource: resource)
    }

    func pauseForPrivacy() {
        if let active { privacyResume = active }
        active = nil
    }

    func takePrivacyResume(at index: Int) -> Resource? {
        guard let saved = privacyResume, saved.chapterIndex == index else { return nil }
        privacyResume = nil
        return saved.resource
    }

    func clear() {
        initial = nil
        active = nil
        privacyResume = nil
    }
}

/// Lightweight memory + disk image cache for manga pages with custom Legado anti-hotlink headers.
final class MangaImageCache: @unchecked Sendable {
    static let shared = MangaImageCache()
    private let memory = NSCache<NSString, UIImage>()
    private let flights = SharedMediaFlights<UIImage>()
    private let disk: MediaDiskStore
    private let session: URLSession
    private let ownershipLock = NSLock()
    private let ownershipPersistQueue = DispatchQueue(label: "NovelReader.manga.ownership.io", qos: .utility)
    private var owners: [String: Set<String>] = [:]
    private var chapterImages: [String: [LegadoProvider.ResolvedMangaImage]] = [:]
    private var ownershipURL: URL { disk.directory.appendingPathComponent(".book-ownership.json") }
    private var chaptersURL: URL { disk.directory.appendingPathComponent(".book-chapters.json") }
    private var memoryWarningObserver: NSObjectProtocol?
    private var backgroundObserver: NSObjectProtocol?

    init(directory: URL? = nil, session: URLSession = .shared) {
        self.session = session
        memory.countLimit = 60
        memory.totalCostLimit = 128 * 1024 * 1024
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        disk = MediaDiskStore(
            directory: directory ?? caches.appendingPathComponent("NovelReader/MangaCache", isDirectory: true),
            byteLimit: 1024 * 1024 * 1024,
            fileLimit: 6_000
        ) { $0.pathExtension == "img" }
        if let data = try? Data(contentsOf: ownershipURL),
           let saved = try? JSONDecoder().decode([String: Set<String>].self, from: data) { owners = saved }
        if let data = try? Data(contentsOf: chaptersURL),
           let saved = try? JSONDecoder().decode([String: [LegadoProvider.ResolvedMangaImage]].self, from: data) { chapterImages = saved }
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.trimMemoryCache()
        }
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.trimMemoryCache()
        }
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
        if let backgroundObserver {
            NotificationCenter.default.removeObserver(backgroundObserver)
        }
    }

    func trimMemoryCache() {
        memory.removeAllObjects()
    }

    private func request(for item: LegadoProvider.ResolvedMangaImage) -> URLRequest {
        var request = URLRequest(url: item.url, timeoutInterval: 25)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpShouldHandleCookies = false
        for key in item.headers.keys.sorted() { request.setValue(item.headers[key], forHTTPHeaderField: key) }
        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue(
                "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148",
                forHTTPHeaderField: "User-Agent"
            )
        }
        return request
    }

    func cacheKey(for item: LegadoProvider.ResolvedMangaImage) -> String { mediaRequestKey(request(for: item)) }
    func memoryImage(for item: LegadoProvider.ResolvedMangaImage) -> UIImage? { memory.object(forKey: cacheKey(for: item) as NSString) }

    func evict(for item: LegadoProvider.ResolvedMangaImage) {
        let key = cacheKey(for: item)
        memory.removeObject(forKey: key as NSString)
        disk.remove(disk.directory.appendingPathComponent(key + ".img"))
    }

    func fetchImage(_ item: LegadoProvider.ResolvedMangaImage,
                    sourceURL: String? = nil,
                    beforeCommit: (@MainActor @Sendable () throws -> Void)? = nil) async throws -> UIImage {
        try Task.checkCancellation()
        let effectiveSourceURL = sourceURL ?? item.sourceURL
        if !item.url.isFileURL {
            let scheme = item.url.scheme?.lowercased() ?? ""
            guard (scheme == "http" || scheme == "https"),
                  WebArticleImporter.isAllowedBookSourceURL(item.url, sourceBaseURL: effectiveSourceURL) else {
                throw NSError(domain: "MangaImageCache", code: NSURLErrorBadURL, userInfo: [NSLocalizedDescriptionKey: "已拦截不安全或非 HTTP(S) 的漫画图片地址"])
            }
        }
        let request = request(for: item)
        let key = mediaRequestKey(request)
        if let image = memory.object(forKey: key as NSString) { return image }
        let flightKey = key + (beforeCommit == nil ? "" : "|\(UUID())")
        return try await flights.value(for: flightKey) { [self] token in
            try token.check()
            if let image = memory.object(forKey: key as NSString) { return image }
            if item.url.isFileURL {
                let data = try Data(contentsOf: item.url)
                try token.check()
                guard let image = Self.decode(data, url: item.url) else {
                    throw NSError(domain: "MangaImageCache", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法解码漫画图片"])
                }
                try token.commit { memory.setObject(image, forKey: key as NSString, cost: Self.memoryCost(for: image)) }
                return image
            }
            let file = disk.directory.appendingPathComponent(key + ".img")
            if let data = disk.read(file) {
                if let image = Self.decode(data, url: item.url) {
                    try token.commit { memory.setObject(image, forKey: key as NSString, cost: Self.memoryCost(for: image)) }
                    return image
                }
                try token.commit { disk.remove(file) }
            }
            let maxMangaImageBytes = 32 * 1024 * 1024
            let redirectDelegate = WebArticleImporter.SafeRedirectDelegate(sourceBaseURL: effectiveSourceURL)
            let (data, response) = try await session.data(for: request, delegate: redirectDelegate)
            try token.check()
            if redirectDelegate.didBlockRedirect {
                throw NSError(domain: "MangaImageCache", code: NSURLErrorBadURL, userInfo: [NSLocalizedDescriptionKey: "已拦截漫画图片的不安全重定向"])
            }
            guard data.count <= maxMangaImageBytes else {
                throw NSError(domain: "MangaImageCache", code: NSURLErrorDataLengthExceedsMaximum, userInfo: [NSLocalizedDescriptionKey: "漫画单页体积超过 32 MB 安全上限"])
            }
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                throw NSError(domain: "MangaImageCache", code: code, userInfo: [NSLocalizedDescriptionKey: "图片加载失败（HTTP \(code)）"])
            }
            guard let image = Self.decode(data, url: item.url) else {
                throw NSError(domain: "MangaImageCache", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法解码漫画图片"])
            }
            let imageCost = Self.memoryCost(for: image)
            if let beforeCommit {
                try await MainActor.run {
                    try beforeCommit()
                    try token.commit {
                        _ = try disk.write(data, to: file)
                        memory.setObject(image, forKey: key as NSString, cost: imageCost)
                    }
                }
            } else {
                try token.commit {
                    _ = try? disk.write(data, to: file)
                    memory.setObject(image, forKey: key as NSString, cost: imageCost)
                }
            }
            return image
        }
    }

    private static func decode(_ data: Data, url: URL? = nil) -> UIImage? {
        if let url, let strips = JMMangaImageUnscrambler.stripCount(for: url), strips > 1 {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
                  let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
                  JMMangaImageUnscrambler.isWithinPixelBounds(width: w, height: h) else {
                return nil
            }
            if let fullCG = CGImageSourceCreateImageAtIndex(source, 0, nil),
               let restored = JMMangaImageUnscrambler.unscramble(fullCG, stripCount: strips, maxPixelSize: 2400) {
                let image = UIImage(cgImage: restored)
                return image.preparingForDisplay() ?? image
            }
            return nil
        }
        if let source = CGImageSourceCreateWithData(data as CFData, nil) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: 2400
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                let thumb = UIImage(cgImage: cg)
                return thumb.preparingForDisplay() ?? thumb
            }
        }
        guard let image = UIImage(data: data) else { return nil }
        return image.preparingForDisplay() ?? image
    }

    static func memoryCost(for image: UIImage) -> Int {
        if let cg = image.cgImage {
            return max(1, cg.bytesPerRow * cg.height)
        }
        let width = Int((image.size.width * image.scale).rounded())
        let height = Int((image.size.height * image.scale).rounded())
        return max(1, width * height * 4)
    }

    func clearCache() {
        ownershipLock.withLock {
            owners.removeAll()
            chapterImages.removeAll()
            flights.clear { memory.removeAllObjects(); disk.clear() }
            saveOwnership()
        }
    }

    /// Completion is recorded only after every page reaches disk. Raw chapter URL/index
    /// alone is insufficient: source switches and changed chapter metadata invalidate it.
    func registerChapter(_ images: [LegadoProvider.ResolvedMangaImage], for book: BookDescriptor, chapter: ChapterMeta) throws {
        try ownershipLock.withLock {
            chapterImages[MangaOfflineSupport.chapterKey(book: book, chapter: chapter)] = images
            let data = try JSONEncoder().encode(chapterImages)
            try FileManager.default.createDirectory(at: disk.directory, withIntermediateDirectories: true)
            try data.write(to: chaptersURL, options: .atomic)
        }
    }

    func cachedPageCount(_ images: [LegadoProvider.ResolvedMangaImage]) -> Int {
        images.filter { image in
            let file = image.url.isFileURL ? image.url : disk.directory.appendingPathComponent(cacheKey(for: image) + ".img")
            // Query FileManager attributes directly instead of `URL.resourceValues`, which caches stale sizes across deletions.
            let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? 0
            return size > 0
        }.count
    }

    func cachedChapterImages(for book: BookDescriptor, chapter: ChapterMeta) -> [LegadoProvider.ResolvedMangaImage]? {
        let images = ownershipLock.withLock {
            chapterImages[MangaOfflineSupport.chapterKey(book: book, chapter: chapter)]
        }
        guard let images, !images.isEmpty, cachedPageCount(images) == images.count else { return nil }
        return images
    }

    /// One header-aware image can be shared by several books; ownership is persisted separately.
    func register(_ images: [LegadoProvider.ResolvedMangaImage], for bookID: UUID) {
        let keys = Set(images.filter { !$0.url.isFileURL }.map { cacheKey(for: $0) })
        guard !keys.isEmpty else { return }
        ownershipLock.withLock {
            owners[bookID.uuidString, default: []].formUnion(keys)
            saveOwnership()
        }
    }

    func diskCacheSizeBytes(for bookID: UUID) -> Int64 {
        ownershipLock.withLock {
            let keys = owners[bookID.uuidString] ?? []
            return disk.allFiles().filter { keys.contains($0.deletingPathExtension().lastPathComponent) }.reduce(0) {
                $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
    }

    /// Counts a chapter's unique remote pages, rather than the entire book on each job.
    func diskCacheSizeBytes(for images: [LegadoProvider.ResolvedMangaImage]) -> Int64 {
        let keys = Set(images.filter { !$0.url.isFileURL }.map { cacheKey(for: $0) })
        return disk.allFiles().filter { keys.contains($0.deletingPathExtension().lastPathComponent) }.reduce(0) {
            $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    func clearCache(for bookID: UUID) {
        ownershipLock.withLock {
            chapterImages = chapterImages.filter { !$0.key.hasPrefix(bookID.uuidString + ":") }
            let removed = owners.removeValue(forKey: bookID.uuidString) ?? []
            let retained = owners.values.reduce(into: Set<String>()) { $0.formUnion($1) }
            let exclusive = removed.subtracting(retained)
            flights.clear(where: { exclusive.contains(String($0.prefix(64))) }) {
                for key in exclusive {
                    memory.removeObject(forKey: key as NSString)
                    disk.remove(disk.directory.appendingPathComponent(key + ".img"))
                }
            }
            saveOwnership()
        }
    }

    private func saveOwnership() {
        let ownersSnapshot = owners
        let chaptersSnapshot = chapterImages
        let ownersTarget = ownershipURL
        let chaptersTarget = chaptersURL
        ownershipPersistQueue.async {
            if let data = try? JSONEncoder().encode(ownersSnapshot) {
                try? data.write(to: ownersTarget, options: .atomic)
            }
            if let chapters = try? JSONEncoder().encode(chaptersSnapshot) {
                try? chapters.write(to: chaptersTarget, options: .atomic)
            }
        }
    }
}

struct MangaPageTileView: View {
    let item: LegadoProvider.ResolvedMangaImage
    let palette: AppSkinPalette
    var onToast: ((String) -> Void)? = nil

    @State private var loadedImage: UIImage?
    @State private var enhancedImage: UIImage?
    @State private var loadError: String?
    @State private var loadedKey: String?
    @State private var loads = MediaLoadSession()
    @State private var retryTask: Task<Void, Never>?

    private var requestKey: String { MangaImageCache.shared.cacheKey(for: item) }

    var body: some View {
        Group {
            if loadedKey == requestKey, let img = loadedImage {
                let filterMode = MangaImageEnhancerStore.shared.filterMode
                let displayImg: UIImage = {
                    if filterMode == .original { return img }
                    if let enhancedImage { return enhancedImage }
                    return MangaImageEnhancer.shared.cachedEnhanced(mode: filterMode, cacheKey: requestKey) ?? img
                }()
                Image(uiImage: displayImg)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .overlay {
                        MangaBubbleTranslationOverlayView(
                            image: img,
                            cacheKey: requestKey,
                            palette: palette
                        )
                    }
                    .contextMenu {
                        Button {
                            UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
                            onToast?("已保存第 \(item.index + 1) 页到相册")
                        } label: {
                            Label("保存原图到相册", systemImage: "square.and.arrow.down")
                        }
                        Button {
                            MangaImageCache.shared.evict(for: item)
                            retryTask?.cancel()
                            retryTask = Task { await load() }
                        } label: {
                            Label("重新加载此页", systemImage: "arrow.clockwise")
                        }
                    }
            } else if loadedKey == requestKey, let loadError {
                VStack(spacing: 8) {
                    Image(systemName: "photo")
                        .font(.title3)
                        .foregroundStyle(palette.inkMuted)
                    Text("第 \(item.index + 1) 页加载失败：\(loadError)")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .multilineTextAlignment(.center)
                    Button("重试") {
                        retryTask?.cancel()
                        retryTask = Task { await load() }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.accent)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 220)
                .background(palette.cardElevated)
            } else {
                VStack(spacing: 8) {
                    ProgressView()
                        .tint(palette.accent)
                    Text("第 \(item.index + 1) 页")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.inkMuted)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 360)
                .background(palette.cardSurface.opacity(0.6))
            }
        }
        .task(id: requestKey) {
            enhancedImage = nil
            await load()
            if let img = loadedImage {
                MangaImageEnhancerStore.shared.recordPageSize(img.size, forKey: requestKey)
            }
        }
        .task(id: "\(requestKey)|\(loadedKey ?? "")|\(MangaImageEnhancerStore.shared.filterMode.rawValue)") {
            guard loadedKey == requestKey, let img = loadedImage else { return }
            let filterMode = MangaImageEnhancerStore.shared.filterMode
            if filterMode == .original {
                enhancedImage = nil
            } else {
                let result = await MangaImageEnhancer.shared.enhanceAsync(img, mode: filterMode, cacheKey: requestKey)
                if !Task.isCancelled {
                    enhancedImage = result
                }
            }
        }
        .onDisappear {
            _ = loads.begin()
            retryTask?.cancel()
            retryTask = nil
            loadedImage = nil
            enhancedImage = nil
            loadedKey = nil
        }
    }

    private func load() async {
        guard !Task.isCancelled else { return }
        let epoch = loads.begin()
        let key = requestKey
        loadedKey = key
        loadedImage = nil
        loadError = nil
        if let hit = MangaImageCache.shared.memoryImage(for: item) {
            loadedImage = hit
            return
        }
        await loads.load(epoch: epoch, resolve: {
            try await MangaImageCache.shared.fetchImage(item)
        }, success: { image in
            loadedImage = image
        }, failure: { error in
            loadError = error.localizedDescription
        })
    }
}

/// Native CoreGraphics unscrambler for JMComic3 vertical-strip-scrambled manga pages
/// (`/media/photos/<aid>/<page>.(webp|jpg|jpeg|png)` with `aid >= 220980`), matching
/// the official client strip-count and remainder-at-first-strip layout.
enum JMMangaImageUnscrambler {
    private static let scrambleStartAlbumID = 220_980
    private static let photoPathRegex = try? NSRegularExpression(
        pattern: #"/media/photos/(\d+)/(\d+)\.(?:webp|jpe?g|png)$"#,
        options: [.caseInsensitive]
    )
    private static let stripCounts = [2, 4, 6, 8, 10, 12, 14, 16, 18, 20]

    static func stripCount(for url: URL) -> Int? {
        guard url.pathExtension.lowercased() != "gif",
              let regex = photoPathRegex else { return nil }
        let path = url.path
        let nsRange = NSRange(path.startIndex..<path.endIndex, in: path)
        guard let match = regex.firstMatch(in: path, range: nsRange),
              match.numberOfRanges >= 3,
              let aidRange = Range(match.range(at: 1), in: path),
              let pageRange = Range(match.range(at: 2), in: path) else {
            return nil
        }
        let aidStr = String(path[aidRange])
        let pageStr = String(path[pageRange])
        guard let aid = Int(aidStr), aid >= scrambleStartAlbumID else { return nil }

        let digest = Insecure.MD5.hash(data: Data((aidStr + pageStr).utf8))
        guard let lastByte = Array(digest).last else { return 10 }
        let lastNibble = lastByte & 0x0F
        let lastHexASCII = Int(lastNibble < 10 ? (48 + lastNibble) : (87 + lastNibble))
        let bucket: Int
        if aid >= 268_850 && aid <= 421_925 {
            bucket = lastHexASCII % 10
        } else if aid >= 421_926 {
            bucket = lastHexASCII % 8
        } else {
            return 10
        }
        guard (0..<stripCounts.count).contains(bucket) else { return 10 }
        return stripCounts[bucket]
    }

    static let maxScrambleWidth = 8_192
    static let maxScrambleHeight = 24_576
    static let maxScramblePixels: Int64 = 40_000_000

    static func isWithinPixelBounds(width w: Int, height h: Int) -> Bool {
        w > 0 && h > 0 && w <= maxScrambleWidth && h <= maxScrambleHeight && Int64(w) * Int64(h) <= maxScramblePixels
    }

    static func unscramble(_ cgImage: CGImage, stripCount num: Int, maxPixelSize: Int = 2400) -> CGImage? {
        let w = cgImage.width
        let h = cgImage.height
        guard isWithinPixelBounds(width: w, height: h) else { return nil }
        guard num > 1, h >= num else { return cgImage }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }

        let copyH = h / num
        let rem = h % num
        var dy = 0
        for i in 0..<num {
            autoreleasepool {
                let sh = (i == 0) ? (copyH + rem) : copyH
                // `cropping(to:)` uses top-left origin (`srcTopY`), while `ctx.draw` uses bottom-left origin
                // (`dstBottomY = h - dstTopY - sh`). Because `dstTopY == dy` and `srcTopY == h - dy - sh`,
                // both rects share the exact same Y coordinate in opposite coordinate systems.
                let y = h - dy - sh
                if let strip = cgImage.cropping(to: CGRect(x: 0, y: y, width: w, height: sh)) {
                    ctx.draw(strip, in: CGRect(x: 0, y: y, width: w, height: sh))
                }
                dy += sh
            }
        }

        guard let fullRestored = ctx.makeImage() else { return nil }
        let longest = max(w, h)
        guard maxPixelSize > 0, longest > maxPixelSize else { return fullRestored }

        let scale = Double(maxPixelSize) / Double(longest)
        let targetW = max(1, Int((Double(w) * scale).rounded()))
        let targetH = max(1, Int((Double(h) * scale).rounded()))
        guard let scaledCtx = CGContext(
            data: nil,
            width: targetW,
            height: targetH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return fullRestored }
        scaledCtx.interpolationQuality = .high
        scaledCtx.draw(fullRestored, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
        return scaledCtx.makeImage() ?? fullRestored
    }
}
