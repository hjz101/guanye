import SwiftUI

/// Persistent in-memory + disk session cache so returning to Discover or cold-launching the app
/// renders instantaneously (0ms) and respects the user's configured `DiscoverRefreshInterval`.
@Observable
@MainActor
final class DiscoverExploreCache {
    static let shared = DiscoverExploreCache()
    static let maxBooksCacheEntries = 64
    static let maxKindsCacheEntries = 48

    private struct DiskSnapshot: Codable {
        var kindsBySource: [String: [LegadoExploreKind]]
        var kindsUpdatedAt: [String: Date]
        var booksByKey: [String: [SearchBookResult]]
        var booksUpdatedAt: [String: Date]
    }

    var kindsBySource: [String: [LegadoExploreKind]] = [:]
    var booksByKey: [String: [SearchBookResult]] = [:]
    var kindsUpdatedAt: [String: Date] = [:]
    var booksUpdatedAt: [String: Date] = [:]
    var revision: Int = 0

    @ObservationIgnored private var sourceSignatures: [String: BookSourceRuleSignature] = [:]
    @ObservationIgnored private let storageURL: URL?
    @ObservationIgnored private var persistTask: Task<Void, Never>?
    @ObservationIgnored private nonisolated(unsafe) var memoryWarningObserver: NSObjectProtocol?

    init(storageURL: URL? = DiscoverExploreCache.defaultStorageURL(), loadSynchronously: Bool? = nil) {
        self.storageURL = storageURL
        let syncLoad = loadSynchronously ?? (storageURL != DiscoverExploreCache.defaultStorageURL())
        if syncLoad {
            loadFromDiskIfAvailable()
        } else {
            loadFromDiskAsynchronously()
        }
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.trimForMemoryPressure()
            }
        }
    }

    deinit {
        if let observer = memoryWarningObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// Evicts oldest cached storefronts under memory pressure while keeping disk snapshots intact.
    func trimForMemoryPressure(keepRecentBookKeys: Int = 16) {
        guard booksByKey.count > keepRecentBookKeys else { return }
        let sortedKeys = booksByKey.keys.sorted {
            (booksUpdatedAt[$0] ?? .distantPast) > (booksUpdatedAt[$1] ?? .distantPast)
        }
        for staleKey in sortedKeys.dropFirst(keepRecentBookKeys) {
            booksByKey.removeValue(forKey: staleKey)
            booksUpdatedAt.removeValue(forKey: staleKey)
        }
    }

    private func evictOldestIfNeeded() {
        if booksByKey.count > Self.maxBooksCacheEntries {
            let sortedKeys = booksByKey.keys.sorted {
                (booksUpdatedAt[$0] ?? .distantPast) < (booksUpdatedAt[$1] ?? .distantPast)
            }
            let dropCount = booksByKey.count - Self.maxBooksCacheEntries
            for staleKey in sortedKeys.prefix(dropCount) {
                booksByKey.removeValue(forKey: staleKey)
                booksUpdatedAt.removeValue(forKey: staleKey)
            }
        }
        if kindsBySource.count > Self.maxKindsCacheEntries {
            let sortedSources = kindsBySource.keys.sorted {
                (kindsUpdatedAt[$0] ?? .distantPast) < (kindsUpdatedAt[$1] ?? .distantPast)
            }
            let dropCount = kindsBySource.count - Self.maxKindsCacheEntries
            for staleSource in sortedSources.prefix(dropCount) {
                kindsBySource.removeValue(forKey: staleSource)
                kindsUpdatedAt.removeValue(forKey: staleSource)
            }
        }
    }

    private static func defaultStorageURL() -> URL? {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        return base.appendingPathComponent("NovelReader/DiscoverCache/explore_snapshot_v1.json")
    }

    /// Invalidate URL-keyed results when the exact rules change, including invalid JSON.
    @discardableResult
    func synchronizeSources(_ signatures: [BookSourceRuleSignature]) -> Set<String> {
        var next: [String: BookSourceRuleSignature] = [:]
        for signature in signatures where next[signature.sourceURL] == nil {
            next[signature.sourceURL] = signature
        }
        // Only invalidate sources whose rules actually mutated after the initial baseline sync.
        if sourceSignatures.isEmpty {
            sourceSignatures = next
            return []
        }
        let changed = Set(sourceSignatures.keys).union(next.keys).filter { sourceSignatures[$0] != next[$0] }
        for url in changed { invalidate(sourceURL: url, notify: false) }
        sourceSignatures = next
        return changed
    }

    func cacheKey(sourceURL: String, kindID: String) -> String {
        "\(sourceURL)::\(kindID)"
    }

    func storeKinds(_ kinds: [LegadoExploreKind], for sourceURL: String, at now: Date = .now) {
        kindsBySource[sourceURL] = kinds
        kindsUpdatedAt[sourceURL] = now
        evictOldestIfNeeded()
        scheduleDiskPersist()
    }

    func storeBooks(_ books: [SearchBookResult], forKey key: String, at now: Date = .now) {
        guard !books.isEmpty else { return }
        booksByKey[key] = books
        booksUpdatedAt[key] = now
        evictOldestIfNeeded()
        scheduleDiskPersist()
    }

    func isFreshKinds(for sourceURL: String, interval: DiscoverRefreshInterval, now: Date = .now) -> Bool {
        guard let list = kindsBySource[sourceURL], !list.isEmpty else { return false }
        return Self.isTimestampFresh(kindsUpdatedAt[sourceURL], interval: interval, now: now)
    }

    func isFreshBooks(forKey key: String, interval: DiscoverRefreshInterval, now: Date = .now) -> Bool {
        guard let list = booksByKey[key], !list.isEmpty else { return false }
        return Self.isTimestampFresh(booksUpdatedAt[key], interval: interval, now: now)
    }

    static func isTimestampFresh(_ updatedAt: Date?, interval: DiscoverRefreshInterval, now: Date = .now) -> Bool {
        guard let seconds = interval.intervalSeconds else {
            // `.manualOnly`: any existing cached payload stays fresh until explicitly refreshed.
            return true
        }
        guard let updatedAt else { return false }
        return now.timeIntervalSince(updatedAt) < seconds
    }

    var latestUpdatedAt: Date? {
        let all = Array(booksUpdatedAt.values) + Array(kindsUpdatedAt.values)
        return all.max()
    }

    var lastUpdatedSummaryText: String {
        guard let latest = latestUpdatedAt else { return "尚未缓存" }
        let elapsed = max(0, Int(Date().timeIntervalSince(latest)))
        if elapsed < 60 { return "刚刚更新" }
        if elapsed < 3600 { return "\(elapsed / 60) 分钟前更新" }
        if elapsed < 86400 { return "\(elapsed / 3600) 小时前更新" }
        return "\(elapsed / 86400) 天前更新"
    }

    func invalidate(sourceURL: String? = nil, notify: Bool = true) {
        if let sourceURL {
            kindsBySource.removeValue(forKey: sourceURL)
            kindsUpdatedAt.removeValue(forKey: sourceURL)
            let prefix = "\(sourceURL)::"
            booksByKey = booksByKey.filter { !$0.key.hasPrefix(prefix) }
            booksUpdatedAt = booksUpdatedAt.filter { !$0.key.hasPrefix(prefix) }
        } else {
            kindsBySource.removeAll()
            kindsUpdatedAt.removeAll()
            booksByKey.removeAll()
            booksUpdatedAt.removeAll()
        }
        scheduleDiskPersist()
        if notify {
            revision &+= 1
        }
    }

    /// Clears only cached book lists for `sourceURL` while keeping `kindsBySource` intact so the
    /// quick filter bar and multi-mode source detection stay stable while fresh kinds/books stream in.
    func invalidateBooks(sourceURL: String) {
        let prefix = "\(sourceURL)::"
        booksByKey = booksByKey.filter { !$0.key.hasPrefix(prefix) }
        booksUpdatedAt = booksUpdatedAt.filter { !$0.key.hasPrefix(prefix) }
        scheduleDiskPersist()
    }

    /// Optimistically reflects a user's selected filter option in cached kinds for 0ms UI feedback.
    func optimisticallySelectFilter(sourceURL: String, filterID: String, option: String) {
        guard var list = kindsBySource[sourceURL],
              let idx = list.firstIndex(where: { $0.id == filterID }) else { return }
        let old = list[idx]
        list[idx] = LegadoExploreKind(
            id: old.id,
            title: old.title,
            url: old.url,
            isHeader: old.isHeader,
            kindType: old.kindType,
            options: old.options,
            selectedValue: option,
            action: old.action,
            flexBasisPercent: old.flexBasisPercent
        )
        kindsBySource[sourceURL] = list
        kindsUpdatedAt[sourceURL] = .now
        scheduleDiskPersist()
    }

    private func loadFromDiskAsynchronously() {
        guard let url = storageURL else { return }
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let data = try? Data(contentsOf: url),
                  let snap = try? JSONDecoder().decode(DiskSnapshot.self, from: data) else { return }
            await MainActor.run {
                guard let self else { return }
                if self.kindsBySource.isEmpty {
                    self.kindsBySource = snap.kindsBySource
                    self.kindsUpdatedAt = snap.kindsUpdatedAt
                }
                if self.booksByKey.isEmpty {
                    self.booksByKey = snap.booksByKey
                    self.booksUpdatedAt = snap.booksUpdatedAt
                }
                self.revision &+= 1
            }
        }
    }

    private func loadFromDiskIfAvailable() {
        guard let url = storageURL,
              let data = try? Data(contentsOf: url),
              let snap = try? JSONDecoder().decode(DiskSnapshot.self, from: data) else { return }
        kindsBySource = snap.kindsBySource
        kindsUpdatedAt = snap.kindsUpdatedAt
        booksByKey = snap.booksByKey
        booksUpdatedAt = snap.booksUpdatedAt
    }

    func flushDiskPersistenceNow() {
        persistTask?.cancel()
        persistTask = nil
        writeSnapshotToDisk(synchronously: true)
    }

    private func scheduleDiskPersist() {
        guard storageURL != nil else { return }
        persistTask?.cancel()
        persistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            self.persistTask = nil
            self.writeSnapshotToDisk(synchronously: false)
        }
    }

    private func writeSnapshotToDisk(synchronously: Bool) {
        guard let url = storageURL else { return }
        // Cap persisted book lists to the 80 most recently updated shelves to keep cold-start decode fast.
        let recentKeys = booksUpdatedAt.sorted { $0.value > $1.value }.prefix(80).map(\.key)
        let allowedKeys = Set(recentKeys)
        let trimmedBooks = booksByKey.filter { allowedKeys.isEmpty || allowedKeys.contains($0.key) }
        let trimmedBooksDates = booksUpdatedAt.filter { allowedKeys.isEmpty || allowedKeys.contains($0.key) }
        let snap = DiskSnapshot(
            kindsBySource: kindsBySource,
            kindsUpdatedAt: kindsUpdatedAt,
            booksByKey: trimmedBooks,
            booksUpdatedAt: trimmedBooksDates
        )
        let writeBlock: @Sendable () -> Void = {
            do {
                let dir = url.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let data = try JSONEncoder().encode(snap)
                try data.write(to: url, options: .atomic)
            } catch {
                // Best-effort cache write; safe to ignore on storage pressure.
            }
        }
        if synchronously {
            writeBlock()
        } else {
            Task.detached(priority: .utility, operation: writeBlock)
        }
    }
}

struct DiscoverShelfState: Identifiable, Equatable {
    let id: String
    let sourceURL: String
    let sourceName: String
    let kind: LegadoExploreKind?
    var title: String
    var books: [SearchBookResult]
    var isLoading: Bool
    var hasLoaded: Bool = true
    var errorMessage: String?

    static func == (lhs: DiscoverShelfState, rhs: DiscoverShelfState) -> Bool {
        lhs.id == rhs.id
            && lhs.sourceURL == rhs.sourceURL
            && lhs.sourceName == rhs.sourceName
            && lhs.title == rhs.title
            && lhs.isLoading == rhs.isLoading
            && lhs.hasLoaded == rhs.hasLoaded
            && lhs.errorMessage == rhs.errorMessage
            && lhs.books.count == rhs.books.count
            && zip(lhs.books, rhs.books).allSatisfy { $0.id == $1.id && $0.coverURL == $1.coverURL }
    }
}

// MARK: - Tactile 3D Hardcover Thumbnail for Discover Books (Layout-Isolated, Zero Overflow)

struct DiscoverHardcoverThumb: View, Equatable {
    let title: String
    let author: String
    let coverURL: String?
    var referer: String? = nil
    var badge: String? = nil
    let palette: AppSkinPalette
    var compact: Bool = false

    nonisolated static func == (lhs: DiscoverHardcoverThumb, rhs: DiscoverHardcoverThumb) -> Bool {
        lhs.title == rhs.title
            && lhs.author == rhs.author
            && lhs.coverURL == rhs.coverURL
            && lhs.referer == rhs.referer
            && lhs.badge == rhs.badge
            && lhs.compact == rhs.compact
            && lhs.palette.isDarkAppearance == rhs.palette.isDarkAppearance
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            // Subtle stacked paper page-edge depth; shadow lives on this solid shape so CoreAnimation avoids offscreen passes.
            RoundedRectangle(cornerRadius: compact ? 5 : 8, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            AppSkinPalette.covers.pageNear,
                            AppSkinPalette.covers.thumbnailPageFar
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .padding(.vertical, 2)
                .offset(x: compact ? 2 : 3)
                .shadow(color: AppSkinPalette.covers.shade.opacity(0.18), radius: compact ? 4 : 7, x: 2, y: compact ? 2 : 4)

            // Layout-neutral cover box: Color.clear.overlay guarantees `.scaledToFill()` NEVER expands parent bounds
            Color.clear
                .overlay {
                    coverSurface
                }
                .clipped()
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 2.5,
                        bottomLeadingRadius: 2.5,
                        bottomTrailingRadius: compact ? 5 : 8,
                        topTrailingRadius: compact ? 5 : 8
                    )
                )
                .overlay(alignment: .leading) {
                    HStack(spacing: 0) {
                        LinearGradient(
                            colors: [AppSkinPalette.covers.shade.opacity(0.28), Color.clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: compact ? 4 : 6)
                        Rectangle()
                            .fill(AppSkinPalette.covers.highlight.opacity(0.20))
                            .frame(width: 0.8)
                    }
                    .allowsHitTesting(false)
                }
                .overlay(alignment: .topLeading) {
                    if let badge, !badge.isEmpty {
                        Text(badge)
                            .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(AppSkinPalette.covers.highlight)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 2.5)
                            .background(AppSkinPalette.covers.shade.opacity(0.55), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .padding(5)
                    }
                }
        }
        .padding(.trailing, compact ? 2 : 3)
    }

    @ViewBuilder
    private var coverSurface: some View {
        if let coverURL, !coverURL.isEmpty {
            CachedCoverImage(urlString: coverURL, referer: referer) {
                clothFallback
            }
        } else {
            clothFallback
        }
    }

    private var clothFallback: some View {
        let style = clothColors(for: title)
        return ZStack {
            LinearGradient(
                colors: [style.top, style.bottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: compact ? 2 : 4) {
                Spacer(minLength: 4)
                Text(title)
                    .font(.bookSerif(size: compact ? 10 : 12.5, weight: .bold))
                    .foregroundStyle(AppSkinPalette.covers.thumbnailTitleInk)
                    .multilineTextAlignment(.center)
                    .lineLimit(compact ? 2 : 3)
                    .padding(.horizontal, compact ? 4 : 7)
                if !compact && !author.isEmpty {
                    Text(author)
                        .font(.system(size: 8.5))
                        .foregroundStyle(AppSkinPalette.covers.highlight.opacity(0.72))
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                }
                Spacer(minLength: 4)
            }
        }
    }

    private func clothColors(for seed: String) -> (top: Color, bottom: Color) {
        AppSkinPalette.covers.thumbnailCloth(for: seed)
    }
}
