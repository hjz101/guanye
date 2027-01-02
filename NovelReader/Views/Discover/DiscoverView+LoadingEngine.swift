import SwiftUI

extension DiscoverView {
    /// Bounds concurrent source fetches during aggregated Discover loads so scrolling stays 120Hz smooth.
    static let maxConcurrentAggregatedShelves = 4
    /// Short visibility dwell before fetching off-screen single-source shelves so rapid scroll flings don't spawn request storms.
    static let lazyShelfDwellMilliseconds = 70

    // MARK: - Concurrent Loading Engine

    /// Cancels any previous reload (immediately freeing blocked Legado workers) and runs a fresh tracked reload.
    func runManagedReload(forceRefresh: Bool) async {
        activeReloadTask?.cancel()
        let token = UUID()
        activeReloadToken = token
        let task = Task { @MainActor in
            defer {
                if activeReloadToken == token {
                    activeReloadTask = nil
                }
            }
            await triggerReload(forceRefresh: forceRefresh)
        }
        activeReloadTask = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    func launchBackgroundReload(forceRefresh: Bool) {
        activeReloadTask?.cancel()
        let token = UUID()
        activeReloadToken = token
        activeReloadTask = Task { @MainActor in
            defer {
                if activeReloadToken == token {
                    activeReloadTask = nil
                }
            }
            await triggerReload(forceRefresh: forceRefresh)
        }
    }

    func triggerReload(forceRefresh: Bool) async {
        switch selection {
        case .allAggregated:
            await loadAllAggregatedShelves(forceRefresh: forceRefresh)
        case .singleSource:
            if let source = activeSingleSource {
                if let kind = focusedKind {
                    // Refresh classifications too: JS filters can change both URLs and options.
                    var activeKind = kind
                    if forceRefresh || !DiscoverExploreCache.shared.isFreshKinds(for: source.bookSourceUrl, interval: settings.discoverRefreshInterval) {
                        let gen = UUID()
                        loadGeneration = gen
                        do {
                            let kinds = try await LegadoProvider(source: source).fetchExploreKinds()
                            guard !Task.isCancelled,
                                  loadGeneration == gen,
                                  activeSingleSource?.bookSourceUrl == source.bookSourceUrl else { return }
                            singleSourceKinds = kinds
                            DiscoverExploreCache.shared.storeKinds(kinds, for: source.bookSourceUrl)
                            guard let refreshed = kinds.first(where: { $0.id == kind.id || $0.title == kind.title }) else {
                                focusedKind = nil
                                await loadSingleSourceStorefront(for: source, forceRefresh: forceRefresh)
                                return
                            }
                            activeKind = refreshed
                            focusedKind = refreshed
                        } catch {
                            guard !Task.isCancelled,
                                  loadGeneration == gen,
                                  activeSingleSource?.bookSourceUrl == source.bookSourceUrl else { return }
                            focusedError = error.localizedDescription
                            return
                        }
                    }
                    focusedPage = 1
                    await loadFocusedBooks(kind: activeKind, source: source, page: 1, append: false, forceRefresh: forceRefresh)
                } else {
                    await loadSingleSourceStorefront(for: source, forceRefresh: forceRefresh)
                }
            }
        case .customAPI:
            await loadCustomAPIBooks(forceRefresh: forceRefresh)
        }
    }

    private func loadAllAggregatedShelves(forceRefresh: Bool) async {
        let gen = UUID()
        loadGeneration = gen
        let cache = DiscoverExploreCache.shared
        let activeMode = aggregatedMediaMode
        let sources: [LegadoBookSource] = {
            guard let activeMode else { return exploreSources }
            let matched = exploreSources.filter { src in
                sourceMatchesAggregatedMode(src, mode: activeMode, cachedKinds: cache.kindsBySource[src.bookSourceUrl] ?? [])
            }
            return matched.isEmpty ? exploreSources : matched
        }()

        // Build initial skeleton shelves immediately so UI renders instantaneously
        var initialShelves: [DiscoverShelfState] = sources.map { src in
            let cachedKinds = cache.kindsBySource[src.bookSourceUrl] ?? []
            let firstKind = Self.preferredInitialKind(in: cachedKinds)
            let cachedBooks: [SearchBookResult]
            if !forceRefresh, let k = firstKind {
                cachedBooks = cache.booksByKey[cache.cacheKey(sourceURL: src.bookSourceUrl, kindID: k.id)] ?? []
            } else {
                cachedBooks = []
            }
            let title = firstKind != nil
                ? "\(Self.shortSourceTitle(src.bookSourceName)) · \(firstKind!.title)"
                : Self.shortSourceTitle(src.bookSourceName)
            return DiscoverShelfState(
                id: src.bookSourceUrl,
                sourceURL: src.bookSourceUrl,
                sourceName: src.bookSourceName,
                kind: firstKind,
                title: title,
                books: cachedBooks,
                isLoading: cachedBooks.isEmpty,
                hasLoaded: !cachedBooks.isEmpty,
                errorMessage: nil
            )
        }

        let includeCustomAPI = hasRealCustomAPI && (activeMode == nil || activeMode == .novel)
        if includeCustomAPI {
            let cachedAPI = !forceRefresh ? customAPIBooks : []
            initialShelves.append(
                DiscoverShelfState(
                    id: "__custom_api__",
                    sourceURL: "__custom_api__",
                    sourceName: "自有书库",
                    kind: nil,
                    title: "自有书库 · 站长精选",
                    books: cachedAPI,
                    isLoading: cachedAPI.isEmpty,
                    hasLoaded: !cachedAPI.isEmpty,
                    errorMessage: nil
                )
            )
        }

        aggregatedShelves = initialShelves

        // Stream sources with bounded concurrency so JS/network bursts never starve scrolling frames.
        var pendingSources = sources[...]
        var pendingCustomAPI = includeCustomAPI
        await withTaskGroup(of: Void.self) { group in
            func enqueueNext() {
                if let nextSource = pendingSources.popFirst() {
                    group.addTask {
                        await self.fetchAndUpdateAggregatedShelf(for: nextSource, generation: gen, forceRefresh: forceRefresh)
                    }
                } else if pendingCustomAPI {
                    pendingCustomAPI = false
                    group.addTask {
                        await self.fetchAndUpdateCustomAPIAggregatedShelf(generation: gen, forceRefresh: forceRefresh)
                    }
                }
            }

            for _ in 0..<Self.maxConcurrentAggregatedShelves {
                enqueueNext()
            }
            while await group.next() != nil {
                if Task.isCancelled || loadGeneration != gen { break }
                enqueueNext()
            }
        }
    }

    private func fetchAndUpdateAggregatedShelf(
        for source: LegadoBookSource,
        generation: UUID,
        forceRefresh: Bool
    ) async {
        let cache = DiscoverExploreCache.shared
        let refreshInterval = settings.discoverRefreshInterval
        do {
            let kinds: [LegadoExploreKind]
            if !forceRefresh,
               cache.isFreshKinds(for: source.bookSourceUrl, interval: refreshInterval),
               let cached = cache.kindsBySource[source.bookSourceUrl], !cached.isEmpty {
                kinds = cached
            } else {
                kinds = try await LegadoProvider(source: source).fetchExploreKinds()
                guard !Task.isCancelled, loadGeneration == generation else { return }
                cache.storeKinds(kinds, for: source.bookSourceUrl)
            }

            guard loadGeneration == generation else { return }
            guard let targetKind = Self.preferredInitialKind(in: kinds) else {
                updateAggregatedShelf(id: source.bookSourceUrl) {
                    $0.isLoading = false
                    $0.hasLoaded = true
                    $0.errorMessage = "该书源暂无可解析榜单"
                }
                return
            }

            let key = cache.cacheKey(sourceURL: source.bookSourceUrl, kindID: targetKind.id)
            let fetchedBooks: [SearchBookResult]
            if !forceRefresh,
               cache.isFreshBooks(forKey: key, interval: refreshInterval),
               let cached = cache.booksByKey[key], !cached.isEmpty {
                fetchedBooks = cached
            } else {
                fetchedBooks = try await LegadoProvider(source: source).explore(urlSpec: targetKind.url, page: 1)
                guard !Task.isCancelled, loadGeneration == generation else { return }
                if !fetchedBooks.isEmpty {
                    cache.storeBooks(fetchedBooks, forKey: key)
                }
            }

            guard loadGeneration == generation else { return }
            updateAggregatedShelf(id: source.bookSourceUrl) {
                $0.title = "\(Self.shortSourceTitle(source.bookSourceName)) · \(targetKind.title)"
                $0.books = fetchedBooks
                $0.isLoading = false
                $0.hasLoaded = true
                $0.errorMessage = nil
            }
        } catch where Self.isCancellationError(error) {
            if loadGeneration == generation {
                updateAggregatedShelf(id: source.bookSourceUrl) {
                    if !$0.hasLoaded { $0.isLoading = false }
                }
            }
            return
        } catch {
            guard loadGeneration == generation else { return }
            updateAggregatedShelf(id: source.bookSourceUrl) {
                $0.isLoading = false
                $0.hasLoaded = true
                $0.errorMessage = error.localizedDescription
            }
        }
    }

    private func fetchAndUpdateCustomAPIAggregatedShelf(generation: UUID, forceRefresh: Bool) async {
        if !forceRefresh && !customAPIBooks.isEmpty {
            updateAggregatedShelf(id: "__custom_api__") {
                $0.books = customAPIBooks
                $0.isLoading = false
                $0.hasLoaded = true
            }
            return
        }
        let provider = CustomAPIProvider(config: apiConfig.snapshot)
        let fetched = (try? await provider.search(keyword: "")) ?? []
        guard loadGeneration == generation else { return }
        customAPIBooks = fetched
        updateAggregatedShelf(id: "__custom_api__") {
            $0.books = fetched
            $0.isLoading = false
            $0.hasLoaded = true
        }
    }

    func reloadSingleAggregatedShelf(shelfID: String, forceRefresh: Bool) async {
        let gen = loadGeneration
        if shelfID == "__custom_api__" {
            updateAggregatedShelf(id: shelfID) { $0.isLoading = true; $0.errorMessage = nil }
            await fetchAndUpdateCustomAPIAggregatedShelf(generation: gen, forceRefresh: forceRefresh)
        } else if let src = exploreSources.first(where: { $0.bookSourceUrl == shelfID }) {
            updateAggregatedShelf(id: shelfID) { $0.isLoading = true; $0.errorMessage = nil }
            await fetchAndUpdateAggregatedShelf(for: src, generation: gen, forceRefresh: forceRefresh)
        }
    }

    private func updateAggregatedShelf(id: String, mutate: (inout DiscoverShelfState) -> Void) {
        if let idx = aggregatedShelves.firstIndex(where: { $0.id == id }) {
            mutate(&aggregatedShelves[idx])
        }
    }

    // MARK: - Single-Source Multi-Shelf Loading (Plan 5)

    func loadSingleSourceStorefront(for source: LegadoBookSource, forceRefresh: Bool) async {
        let gen = UUID()
        loadGeneration = gen
        let cache = DiscoverExploreCache.shared
        let refreshInterval = settings.discoverRefreshInterval
        singleKindsError = nil

        let loadedKinds: [LegadoExploreKind]
        if !forceRefresh,
           cache.isFreshKinds(for: source.bookSourceUrl, interval: refreshInterval),
           let cached = cache.kindsBySource[source.bookSourceUrl], !cached.isEmpty {
            loadedKinds = cached
            singleSourceKinds = cached
        } else {
            isLoadingSingleKinds = true
            do {
                loadedKinds = try await LegadoProvider(source: source).fetchExploreKinds()
                guard !Task.isCancelled, loadGeneration == gen else { return }
                cache.storeKinds(loadedKinds, for: source.bookSourceUrl)
                singleSourceKinds = loadedKinds
                isLoadingSingleKinds = false
            } catch where Self.isCancellationError(error) {
                guard loadGeneration == gen else { return }
                isLoadingSingleKinds = false
                return
            } catch {
                guard !Task.isCancelled, loadGeneration == gen else { return }
                isLoadingSingleKinds = false
                singleKindsError = error.localizedDescription
                singleSourceKinds = []
                singleSourceShelves = []
                return
            }
        }

        cancelAllLazySingleStoreShelfLoads()
        let allRankingKinds = Self.rankingKinds(in: loadedKinds)
        guard !allRankingKinds.isEmpty else {
            singleSourceShelves = []
            return
        }

        let eagerCount = 3
        // Seed all ranking shelves directly so scrolling expands every ranking smoothly without a redundant picker;
        // top 3 fetch immediately while deeper shelves lazy-load on appear (or render at 0ms if cached).
        singleSourceShelves = allRankingKinds.enumerated().map { idx, kind in
            let key = cache.cacheKey(sourceURL: source.bookSourceUrl, kindID: kind.id)
            let cached = !forceRefresh ? (cache.booksByKey[key] ?? []) : []
            let isEager = idx < eagerCount
            return DiscoverShelfState(
                id: kind.id,
                sourceURL: source.bookSourceUrl,
                sourceName: source.bookSourceName,
                kind: kind,
                title: kind.title,
                books: cached,
                isLoading: isEager && cached.isEmpty,
                hasLoaded: !cached.isEmpty,
                errorMessage: nil
            )
        }

        // Concurrently populate the initial top 3 ranking shelves immediately!
        await withTaskGroup(of: Void.self) { group in
            for kind in allRankingKinds.prefix(eagerCount) {
                group.addTask {
                    await self.fetchSingleStoreShelf(kind: kind, source: source, generation: gen, forceRefresh: forceRefresh)
                }
            }
        }
    }

    func ensureSingleStoreShelfLoaded(shelfID: String, source: LegadoBookSource) {
        guard let shelf = singleSourceShelves.first(where: { $0.id == shelfID }),
              !shelf.hasLoaded,
              !shelf.isLoading,
              lazyShelfTasks[shelfID] == nil,
              let kind = shelf.kind else { return }
        let gen = loadGeneration
        lazyShelfTasks[shelfID] = Task { @MainActor in
            defer { lazyShelfTasks.removeValue(forKey: shelfID) }
            try? await Task.sleep(for: .milliseconds(Self.lazyShelfDwellMilliseconds))
            guard !Task.isCancelled, loadGeneration == gen else { return }
            updateSingleStoreShelf(id: shelfID) { $0.isLoading = true; $0.errorMessage = nil }
            await fetchSingleStoreShelf(kind: kind, source: source, generation: gen, forceRefresh: false)
        }
    }

    static func isCancellationError(_ error: Error) -> Bool {
        if error is CancellationError || Task.isCancelled { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
    }

    func cancelLazySingleStoreShelfLoad(shelfID: String) {
        // Only cancel during the pre-fetch dwell window; never abort an already-running HTTP fetch
        // when a shelf above expands and shifts LazyVStack layout.
        guard let shelf = singleSourceShelves.first(where: { $0.id == shelfID }),
              !shelf.isLoading else { return }
        lazyShelfTasks.removeValue(forKey: shelfID)?.cancel()
    }

    func cancelAllLazySingleStoreShelfLoads() {
        for task in lazyShelfTasks.values {
            task.cancel()
        }
        lazyShelfTasks.removeAll()
    }

    private func fetchSingleStoreShelf(
        kind: LegadoExploreKind,
        source: LegadoBookSource,
        generation: UUID,
        forceRefresh: Bool
    ) async {
        let cache = DiscoverExploreCache.shared
        let refreshInterval = settings.discoverRefreshInterval
        let key = cache.cacheKey(sourceURL: source.bookSourceUrl, kindID: kind.id)

        if !forceRefresh,
           cache.isFreshBooks(forKey: key, interval: refreshInterval),
           let cached = cache.booksByKey[key], !cached.isEmpty {
            updateSingleStoreShelf(id: kind.id) {
                $0.books = cached
                $0.isLoading = false
                $0.hasLoaded = true
                $0.errorMessage = nil
            }
            return
        }

        do {
            let fetched = try await LegadoProvider(source: source).explore(urlSpec: kind.url, page: 1)
            guard !Task.isCancelled, loadGeneration == generation else { return }
            if !fetched.isEmpty {
                cache.storeBooks(fetched, forKey: key)
            }
            updateSingleStoreShelf(id: kind.id) {
                $0.books = fetched
                $0.isLoading = false
                $0.hasLoaded = true
                $0.errorMessage = nil
            }
        } catch where Self.isCancellationError(error) {
            if loadGeneration == generation {
                updateSingleStoreShelf(id: kind.id) {
                    if !$0.hasLoaded { $0.isLoading = false }
                }
            }
            return
        } catch {
            guard loadGeneration == generation else { return }
            updateSingleStoreShelf(id: kind.id) {
                $0.isLoading = false
                $0.hasLoaded = true
                $0.errorMessage = error.localizedDescription
            }
        }
    }

    func reloadSingleStoreShelf(shelfID: String, source: LegadoBookSource, forceRefresh: Bool) async {
        guard let shelf = singleSourceShelves.first(where: { $0.id == shelfID }),
              let kind = shelf.kind else { return }
        updateSingleStoreShelf(id: shelfID) { $0.isLoading = true; $0.errorMessage = nil }
        await fetchSingleStoreShelf(kind: kind, source: source, generation: loadGeneration, forceRefresh: forceRefresh)
    }

    private func updateSingleStoreShelf(id: String, mutate: (inout DiscoverShelfState) -> Void) {
        if let idx = singleSourceShelves.firstIndex(where: { $0.id == id }) {
            mutate(&singleSourceShelves[idx])
        }
    }

    func openFocusedCategory(_ kind: LegadoExploreKind, from source: LegadoBookSource) {
        focusedLoadTask?.cancel()
        let nextGen = UUID()
        focusedLoadGeneration = nextGen
        focusedKind = kind
        focusedPage = 1
        focusedHasMore = true
        focusedError = nil
        isLoadingFocused = true
        focusedLoadTask = Task {
            await loadFocusedBooks(
                kind: kind,
                source: source,
                page: 1,
                append: false,
                forceRefresh: false,
                focusedGeneration: nextGen
            )
        }
    }

    func loadNextFocusedPage(kind: LegadoExploreKind, source: LegadoBookSource) {
        guard !isLoadingFocused, focusedHasMore else { return }
        let nextPage = focusedPage + 1
        focusedLoadTask?.cancel()
        let nextGen = UUID()
        focusedLoadGeneration = nextGen
        isLoadingFocused = true
        focusedError = nil
        focusedLoadTask = Task {
            await loadFocusedBooks(
                kind: kind,
                source: source,
                page: nextPage,
                append: true,
                forceRefresh: true,
                focusedGeneration: nextGen
            )
        }
    }

    func loadFocusedBooks(
        kind: LegadoExploreKind,
        source: LegadoBookSource,
        page: Int,
        append: Bool,
        forceRefresh: Bool,
        focusedGeneration: UUID? = nil
    ) async {
        let cache = DiscoverExploreCache.shared
        let key = cache.cacheKey(sourceURL: source.bookSourceUrl, kindID: kind.id)
        let generation = loadGeneration
        let focusedGen = focusedGeneration ?? (append ? focusedLoadGeneration : UUID())
        focusedLoadGeneration = focusedGen

        if !append && !forceRefresh,
           cache.isFreshBooks(forKey: key, interval: settings.discoverRefreshInterval),
           let cached = cache.booksByKey[key], !cached.isEmpty {
            focusedBooks = Self.mergeUniqueBooks(existing: [], incoming: cached).merged
            focusedPage = 1
            focusedHasMore = true
            focusedError = nil
            isLoadingFocused = false
            return
        }

        isLoadingFocused = true
        focusedError = nil
        if !append {
            focusedBooks = []
            focusedHasMore = true
        }
        defer {
            if loadGeneration == generation && focusedLoadGeneration == focusedGen {
                isLoadingFocused = false
            }
        }

        do {
            let fetched = try await LegadoProvider(source: source).explore(urlSpec: kind.url, page: page)
            guard !Task.isCancelled,
                  loadGeneration == generation,
                  focusedLoadGeneration == focusedGen,
                  focusedKind?.id == kind.id else { return }
            if append {
                let result = Self.mergeUniqueBooks(existing: focusedBooks, incoming: fetched)
                if result.addedCount > 0 {
                    focusedBooks = result.merged
                    focusedPage = page
                    focusedHasMore = true
                } else {
                    focusedHasMore = false
                }
            } else {
                let result = Self.mergeUniqueBooks(existing: [], incoming: fetched)
                focusedBooks = result.merged
                focusedPage = page
                focusedHasMore = !result.merged.isEmpty
                if !result.merged.isEmpty { cache.storeBooks(result.merged, forKey: key) }
            }
        } catch where Self.isCancellationError(error) {
            return
        } catch {
            guard !Task.isCancelled,
                  loadGeneration == generation,
                  focusedLoadGeneration == focusedGen,
                  focusedKind?.id == kind.id else { return }
            focusedError = error.localizedDescription
        }
    }

    private func loadCustomAPIBooks(forceRefresh: Bool) async {
        guard hasRealCustomAPI else {
            customAPIBooks = []
            return
        }
        if !forceRefresh && !customAPIBooks.isEmpty { return }
        isLoadingCustomAPI = true
        defer { isLoadingCustomAPI = false }
        let provider = CustomAPIProvider(config: apiConfig.snapshot)
        do {
            let fetched = try await provider.search(keyword: "")
            guard !Task.isCancelled else { return }
            customAPIBooks = fetched
        } catch is CancellationError {
            return
        } catch {
            if let urlErr = error as? URLError, urlErr.code == .cancelled { return }
            if customAPIBooks.isEmpty {
                customAPIBooks = []
            }
        }
    }

    // MARK: - Helpers

    static func mergeUniqueBooks(
        existing: [SearchBookResult],
        incoming: [SearchBookResult]
    ) -> (merged: [SearchBookResult], addedCount: Int) {
        var seen = Set<String>(existing.map(\.id))
        var merged = existing
        var addedCount = 0
        for item in incoming {
            if seen.insert(item.id).inserted {
                merged.append(item)
                addedCount += 1
            }
        }
        return (merged, addedCount)
    }

    static func isSettingsActionKind(_ kind: LegadoExploreKind) -> Bool {
        if kind.isSelectFilter || kind.isActionButton || kind.isTextInput { return true }
        let u = kind.url.trimmingCharacters(in: .whitespacesAndNewlines)
        let t = kind.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if u.contains("setVariable")
            || u.contains("putVariable")
            || u.contains("refreshExplore")
            || u.contains("startBrowser")
            || u.contains("longToast") {
            return true
        }
        // Real bookshelf endpoints (e.g. "番茄个人中心" -> /bookshelf, "大灰狼个人中心" -> /get_book_shelf)
        // must remain in Discover shelves; only treat "个人中心" as an action when it has no HTTP/template URL.
        let lowerURL = u.lowercased()
        let isBookListEndpoint = !u.isEmpty && !isPureJSActionURL(u) && (
            lowerURL.hasPrefix("http://")
                || lowerURL.hasPrefix("https://")
                || u.contains("}}/")
        )
        if t.contains("个人中心") {
            return !isBookListEndpoint
        }
        return t.hasPrefix("登录") || t.hasPrefix("登陆")
    }

    static func isPureJSActionURL(_ rawURL: String) -> Bool {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{{") && trimmed.hasSuffix("}}") else { return false }
        // URL templates like `{{jmBase()}}/latest?page={{page}}` contain `}}/` before the end;
        // pure JS action items like `{{java.startBrowser(...)}}` have no path segment outside `{{...}}`.
        if let close = trimmed.range(of: "}}"), close.upperBound < trimmed.endIndex {
            return false
        }
        return true
    }

    static func rankingKinds(in loaded: [LegadoExploreKind]) -> [LegadoExploreKind] {
        let primary = loaded.filter {
            !$0.isHeader
                && !$0.isSelectFilter
                && !$0.isActionButton
                && !$0.isTextInput
                && !isSettingsActionKind($0)
                && !isPureJSActionURL($0.url)
        }
        if !primary.isEmpty { return primary }
        return loaded.filter { !$0.isHeader && !$0.isSelectFilter && !$0.isActionButton && !$0.isTextInput && !isSettingsActionKind($0) }
    }

    static func preferredInitialKind(in loaded: [LegadoExploreKind]) -> LegadoExploreKind? {
        let ranked = rankingKinds(in: loaded)
        let nonEmptyPersonal = ranked.first(where: { kind in
            let t = kind.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return !t.contains("未登录")
                && !t.contains("取不到")
                && !t.hasSuffix("· 0")
                && !t.hasSuffix("·0")
        })
        return nonEmptyPersonal
            ?? ranked.first
            ?? loaded.first(where: { !$0.isHeader && !$0.isSelectFilter && !$0.isActionButton && !$0.isTextInput && !$0.url.isEmpty })
    }

    /// Trims noisy emoji/version suffixes from long Legado source names for crisp pills and shelf titles.
    static func shortSourceTitle(_ raw: String) -> String {
        let stripped = raw
            .replacingOccurrences(of: #"[\(\（][^)\）]*[\)\）]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*\d+\.\d+(\.\d+)*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = stripped.isEmpty ? raw : stripped
        return candidate.count > 12 ? String(candidate.prefix(12)) : candidate
    }
}
