import CryptoKit
import Foundation
import Observation

/// A subscribed online Theme Hub source serving the Guanye `catalog.json` v1 protocol.
struct ThemeStoreSource: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var name: String
    var catalogURL: String
    var isBuiltIn: Bool
}

struct ThemeStoreCatalogPayload: Codable, Sendable {
    let catalogVersion: Int
    let hubName: String?
    let updatedAt: String?
    let themes: [ThemeStoreCatalogItem]
}

/// Resource category supported by Guanye Theme Hub `catalog.json` v1+.
enum ThemeStoreResourceKind: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case theme
    case bubble
    case widget
    case bookDetail

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .theme: return "主题"
        case .bubble: return "气泡"
        case .widget: return "手帐小组件"
        case .bookDetail: return "书籍详情页"
        }
    }

    var symbolName: String {
        switch self {
        case .theme: return "paintpalette"
        case .bubble: return "bubble.left"
        case .widget: return "square.grid.2x2"
        case .bookDetail: return "book.pages"
        }
    }

    var defaultFileExtension: String {
        switch self {
        case .theme: return "qtheme"
        case .bubble: return "css"
        case .widget: return "guanyewidget.json"
        case .bookDetail: return "guanyedetail.json"
        }
    }
}

struct ThemeStoreCatalogItem: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let kind: ThemeStoreResourceKind?
    let fileExt: String?
    let name: String
    let tagline: String
    let author: String
    let authorId: String?
    let baseSkin: String?
    let accentHex: String?
    let canvasLightHex: String?
    let canvasDarkHex: String?
    let tags: [String]
    let revision: Int
    let minAppSchema: Int?
    let changelog: String
    let previewImages: [String]
    let downloadURL: String
    let fileSizeBytes: Int
    let sha256: String
    let downloads: Int
    let likesCount: Int?
    let likedByMe: Bool?
    let previewManifest: ThemeStorePreviewManifest?
    let updatedAt: String

    var resolvedKind: ThemeStoreResourceKind { kind ?? .theme }

    var resolvedFileExtension: String {
        let cleaned = (fileExt ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == ".") }
        return cleaned.isEmpty ? resolvedKind.defaultFileExtension : cleaned
    }

    init(
        id: String,
        kind: ThemeStoreResourceKind? = nil,
        fileExt: String? = nil,
        name: String,
        tagline: String,
        author: String,
        authorId: String?,
        baseSkin: String?,
        accentHex: String?,
        canvasLightHex: String?,
        canvasDarkHex: String?,
        tags: [String],
        revision: Int,
        minAppSchema: Int?,
        changelog: String,
        previewImages: [String],
        downloadURL: String,
        fileSizeBytes: Int,
        sha256: String,
        downloads: Int,
        likesCount: Int? = nil,
        likedByMe: Bool? = nil,
        previewManifest: ThemeStorePreviewManifest? = nil,
        updatedAt: String
    ) {
        self.id = id
        self.kind = kind
        self.fileExt = fileExt
        self.name = name
        self.tagline = tagline
        self.author = author
        self.authorId = authorId
        self.baseSkin = baseSkin
        self.accentHex = accentHex
        self.canvasLightHex = canvasLightHex
        self.canvasDarkHex = canvasDarkHex
        self.tags = tags
        self.revision = revision
        self.minAppSchema = minAppSchema
        self.changelog = changelog
        self.previewImages = previewImages
        self.downloadURL = downloadURL
        self.fileSizeBytes = fileSizeBytes
        self.sha256 = sha256
        self.downloads = downloads
        self.likesCount = likesCount
        self.likedByMe = likedByMe
        self.previewManifest = previewManifest
        self.updatedAt = updatedAt
    }
}

struct ThemeStoreRevisionEntry: Identifiable, Codable, Hashable, Sendable {
    var id: Int { revision }
    let revision: Int
    let fileSizeBytes: Int
    let sha256: String
    let changelog: String
    let createdAt: String
}

struct ThemeStoreThemeDetailResponse: Codable, Sendable {
    let theme: ThemeStoreCatalogItem
    let revisions: [ThemeStoreRevisionEntry]
}

struct ThemeStoreAvailableUpdate: Identifiable, Equatable {
    var id: String { localPack.id }
    let localPack: ThemePack
    let remoteItem: ThemeStoreCatalogItem
    let catalogURL: String

    var installedRevision: Int { localPack.remoteSource?.installedRevision ?? 0 }
    var hasLocalEdits: Bool { localPack.remoteSource?.hasLocalEdits ?? false }
}

enum ThemeStoreError: LocalizedError {
    case invalidURL
    case badHTTPStatus(Int)
    case archiveTooLarge
    case sha256Mismatch(expected: String, actual: String)
    case emptyCatalog
    case serverMessage(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "无效的主题源或下载地址"
        case .badHTTPStatus(let code): return "主题服务返回错误（HTTP \(code)）"
        case .archiveTooLarge: return "远端主题包超过 25 MB 安全上限"
        case .sha256Mismatch: return "主题包校验失败（SHA-256 不一致），已中止安装"
        case .emptyCatalog: return "主题源返回空列表"
        case .serverMessage(let msg): return msg
        }
    }
}

/// Manages online Theme Hub catalog subscriptions, `.qtheme` streaming downloads with SHA-256 verification,
/// and revision-based update checks for installed remote themes.
@Observable
@MainActor
final class ThemeStoreClient {
    static let shared = ThemeStoreClient()
    static let maxArchiveBytes = 25 * 1024 * 1024
    static let defaultOfficialSource = ThemeStoreSource(
        id: "official-guanye-hub",
        name: "观页官方主题广场",
        catalogURL: "https://themes.huaiju.xyz/catalog.json",
        isBuiltIn: true
    )

    private enum Keys {
        static let sources = "themeStore.sources.v1"
        static let activeSourceID = "themeStore.activeSourceID.v1"
        static let cachedCatalogs = "themeStore.cachedCatalogs.v1"
        static let lastSilentCheckAt = "themeStore.lastSilentCheckAt.v1"
    }

    private let defaults: UserDefaults
    private let session: URLSession
    var apiSession: URLSession { session }

    var sources: [ThemeStoreSource] = [] {
        didSet { persistSources() }
    }
    var activeSourceID: String = "" {
        didSet { defaults.set(activeSourceID, forKey: Keys.activeSourceID) }
    }

    /// Cached catalog items keyed by normalized catalog URL.
    var catalogsByURL: [String: ThemeStoreCatalogPayload] = [:]
    var hubUser: ThemeStoreHubUser? = nil
    var isRefreshing: Bool = false
    var installingThemeID: String? = nil
    var lastErrorMessage: String? = nil

    init(defaults: UserDefaults = .standard, session: URLSession = .shared) {
        self.defaults = defaults
        self.session = session
        var loaded: [ThemeStoreSource] = []
        if let data = defaults.data(forKey: Keys.sources),
           let decoded = try? JSONDecoder().decode([ThemeStoreSource].self, from: data) {
            loaded = decoded
        }
        let hasOfficial = loaded.contains {
            $0.id == Self.defaultOfficialSource.id
            || $0.catalogURL.caseInsensitiveCompare(Self.defaultOfficialSource.catalogURL) == .orderedSame
        }
        if !hasOfficial {
            loaded.insert(Self.defaultOfficialSource, at: 0)
        }
        self.sources = loaded
        self.activeSourceID = defaults.string(forKey: Keys.activeSourceID) ?? loaded.first?.id ?? ""
        if !loaded.contains(where: { $0.id == self.activeSourceID }) {
            self.activeSourceID = loaded.first?.id ?? ""
        }
        if let cacheData = defaults.data(forKey: Keys.cachedCatalogs),
           let decoded = try? JSONDecoder().decode([String: ThemeStoreCatalogPayload].self, from: cacheData) {
            self.catalogsByURL = decoded
        }
    }

    var activeSource: ThemeStoreSource? {
        sources.first(where: { $0.id == activeSourceID }) ?? sources.first
    }

    var activeItems: [ThemeStoreCatalogItem] {
        guard let source = activeSource else { return [] }
        return catalogsByURL[source.catalogURL]?.themes ?? []
    }

    func exportCustomSourcesForBackup() -> [ThemeStoreSource] {
        sources.filter { !$0.isBuiltIn }
    }

    func mergeBackupSources(_ incoming: [ThemeStoreSource], activeSourceID incomingActiveID: String?) {
        var merged = sources
        for src in incoming where !src.isBuiltIn {
            let duplicate = merged.contains {
                $0.id == src.id || $0.catalogURL.caseInsensitiveCompare(src.catalogURL) == .orderedSame
            }
            if !duplicate {
                merged.append(src)
            }
        }
        sources = merged
        if let incomingActiveID, merged.contains(where: { $0.id == incomingActiveID }) {
            activeSourceID = incomingActiveID
        }
    }

    /// Normalizes a user-pasted hub domain (`https://themes.example.com`) into its `catalog.json` URL.
    nonisolated static func normalizedCatalogURL(from raw: String) -> String? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") {
            trimmed = "https://" + trimmed
        }
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(), !host.isEmpty else {
            return nil
        }
        let isLocalhost = (host == "localhost" || host == "127.0.0.1")
        guard scheme == "https" || (scheme == "http" && isLocalhost) else {
            return nil
        }
        let path = components.path
        if path.isEmpty || path == "/" {
            components.path = "/catalog.json"
        } else if !path.hasSuffix(".json") {
            components.path = path.hasSuffix("/") ? path + "catalog.json" : path + "/catalog.json"
        }
        guard let finalURL = components.url else { return nil }
        if !isLocalhost && !WebArticleImporter.isSafePublicURL(finalURL) {
            return nil
        }
        return finalURL.absoluteString
    }

    nonisolated static func baseOriginURL(from catalogURL: String) -> String {
        guard let url = URL(string: catalogURL),
              let scheme = url.scheme,
              let host = url.host else {
            return catalogURL
        }
        let port = url.port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(host)\(port)"
    }

    @discardableResult
    func addOrSelectSource(name: String, rawURL: String) -> ThemeStoreSource? {
        guard let normalized = Self.normalizedCatalogURL(from: rawURL) else { return nil }
        if let existing = sources.first(where: { $0.catalogURL.caseInsensitiveCompare(normalized) == .orderedSame }) {
            activeSourceID = existing.id
            return existing
        }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let hostTitle = URL(string: normalized)?.host ?? "自定义主题源"
        let created = ThemeStoreSource(
            id: UUID().uuidString,
            name: cleanName.isEmpty ? hostTitle : cleanName,
            catalogURL: normalized,
            isBuiltIn: false
        )
        sources.append(created)
        activeSourceID = created.id
        return created
    }

    func removeSource(id: String) {
        if let removed = sources.first(where: { $0.id == id }) {
            guard !removed.isBuiltIn else { return }
            catalogsByURL.removeValue(forKey: removed.catalogURL)
            persistCachedCatalogs()
        }
        sources.removeAll { $0.id == id && !$0.isBuiltIn }
        if activeSourceID == id {
            activeSourceID = sources.first?.id ?? ""
        }
    }

    func refreshActiveCatalog() async {
        guard let source = activeSource else { return }
        await refreshCatalog(urlString: source.catalogURL)
    }

    func refreshAllSubscribedCatalogs(installedPacks: [ThemePack]) async {
        var urls = Set(sources.map(\.catalogURL))
        for pack in installedPacks {
            if let raw = pack.remoteSource?.catalogBaseURL,
               let normalized = Self.normalizedCatalogURL(from: raw) {
                urls.insert(normalized)
            }
        }
        guard !urls.isEmpty else { return }
        isRefreshing = true
        lastErrorMessage = nil
        defer { isRefreshing = false }

        for url in urls {
            await fetchCatalogSilently(urlString: url)
        }
        defaults.set(Date().timeIntervalSince1970, forKey: Keys.lastSilentCheckAt)
    }

    /// Throttled silent update check (default 6h interval) so Theme Studio surfaces update badges without spamming network.
    func refreshUpdatesSilentlyIfStale(installedPacks: [ThemePack], minIntervalSeconds: TimeInterval = 6 * 3600) async {
        let lastTs = defaults.double(forKey: Keys.lastSilentCheckAt)
        if lastTs > 0 && Date().timeIntervalSince1970 - lastTs < minIntervalSeconds && !catalogsByURL.isEmpty {
            return
        }
        await refreshAllSubscribedCatalogs(installedPacks: installedPacks)
    }

    func refreshCatalog(urlString: String) async {
        guard let normalized = Self.normalizedCatalogURL(from: urlString),
              let url = URL(string: normalized) else {
            lastErrorMessage = ThemeStoreError.invalidURL.localizedDescription
            return
        }
        isRefreshing = true
        lastErrorMessage = nil
        defer { isRefreshing = false }

        do {
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await session.data(for: req)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw ThemeStoreError.badHTTPStatus(http.statusCode)
            }
            let payload = try JSONDecoder().decode(ThemeStoreCatalogPayload.self, from: data)
            catalogsByURL[normalized] = payload
            if let hubName = payload.hubName, !hubName.isEmpty,
               let idx = sources.firstIndex(where: { $0.catalogURL == normalized && !$0.isBuiltIn }) {
                sources[idx].name = hubName
            }
            persistCachedCatalogs()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    private func fetchCatalogSilently(urlString: String) async {
        guard let normalized = Self.normalizedCatalogURL(from: urlString),
              let url = URL(string: normalized) else { return }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await session.data(for: req),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let payload = try? JSONDecoder().decode(ThemeStoreCatalogPayload.self, from: data) else {
            return
        }
        catalogsByURL[normalized] = payload
        persistCachedCatalogs()
    }

    func fetchThemeDetail(id: String, catalogURL: String) async -> ThemeStoreThemeDetailResponse? {
        let origin = Self.baseOriginURL(from: catalogURL)
        guard let encodedID = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "\(origin)/api/v1/themes/\(encodedID)") else {
            return nil
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await session.data(for: req),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            return nil
        }
        return try? JSONDecoder().decode(ThemeStoreThemeDetailResponse.self, from: data)
    }

    /// Computes all installed remote themes that have a newer revision in the cached catalogs.
    func availableUpdates(for customPacks: [ThemePack]) -> [ThemeStoreAvailableUpdate] {
        var result: [ThemeStoreAvailableUpdate] = []
        for pack in customPacks {
            guard let remote = pack.remoteSource,
                  let normalizedCatalog = Self.normalizedCatalogURL(from: remote.catalogBaseURL),
                  let catalog = catalogsByURL[normalizedCatalog],
                  let remoteItem = catalog.themes.first(where: { $0.id == remote.remoteID && $0.resolvedKind == .theme }),
                  remoteItem.revision > remote.installedRevision else {
                continue
            }
            result.append(ThemeStoreAvailableUpdate(
                localPack: pack,
                remoteItem: remoteItem,
                catalogURL: normalizedCatalog
            ))
        }
        return result
    }

    func installedPack(for remoteItem: ThemeStoreCatalogItem, catalogURL: String, in customPacks: [ThemePack]) -> ThemePack? {
        guard let normalized = Self.normalizedCatalogURL(from: catalogURL) else { return nil }
        return customPacks.first { pack in
            guard let remote = pack.remoteSource,
                  let packCatalog = Self.normalizedCatalogURL(from: remote.catalogBaseURL) else {
                return false
            }
            return remote.remoteID == remoteItem.id && packCatalog.caseInsensitiveCompare(normalized) == .orderedSame
        }
    }

    struct BatchUpdateOutcome: Sendable, Equatable {
        let updatedCount: Int
        let failedCount: Int
        let skippedEditedCount: Int

        var summaryMessage: String {
            if updatedCount == 0 && failedCount == 0 && skippedEditedCount > 0 {
                return "\(skippedEditedCount) 套主题含本地修改，请前往在线广场单独确认更新"
            }
            if failedCount > 0 {
                return "已更新 \(updatedCount) 套，失败 \(failedCount) 套" + (skippedEditedCount > 0 ? "，\(skippedEditedCount) 套含本地修改" : "")
            }
            if skippedEditedCount > 0 {
                return "已更新 \(updatedCount) 套主题，\(skippedEditedCount) 套含本地修改请单独确认"
            }
            return "已全部更新 \(updatedCount) 套主题"
        }
    }

    /// Force-refreshes every catalog referenced by installed remote packs (plus active source)
    /// and returns the list of available updates.
    func checkAllInstalledUpdatesNow(installedPacks: [ThemePack]) async -> [ThemeStoreAvailableUpdate] {
        var targetURLs = Set<String>()
        for pack in installedPacks {
            if let base = pack.remoteSource?.catalogBaseURL,
               let normalized = Self.normalizedCatalogURL(from: base) {
                targetURLs.insert(normalized)
            }
        }
        if let activeURL = activeSource?.catalogURL,
           let normalized = Self.normalizedCatalogURL(from: activeURL) {
            targetURLs.insert(normalized)
        } else if let normalized = Self.normalizedCatalogURL(from: Self.defaultOfficialSource.catalogURL) {
            targetURLs.insert(normalized)
        }
        for url in targetURLs {
            _ = try? await refreshCatalog(urlString: url)
        }
        return availableUpdates(for: installedPacks)
    }

    /// Updates all unmodified installed remote themes in place, preserving local pack IDs.
    func batchUpdateCleanThemes(
        themeManager: ThemeManager,
        settings: ReaderSettingsStore
    ) async -> BatchUpdateOutcome {
        let updates = availableUpdates(for: themeManager.customPacks)
        guard !updates.isEmpty else {
            return BatchUpdateOutcome(updatedCount: 0, failedCount: 0, skippedEditedCount: 0)
        }
        var updatedCount = 0
        var failedCount = 0
        var skippedEdited = 0
        for upd in updates {
            if upd.hasLocalEdits {
                skippedEdited += 1
                continue
            }
            do {
                _ = try await installResource(
                    item: upd.remoteItem,
                    catalogURL: upd.catalogURL,
                    themeManager: themeManager,
                    settings: settings,
                    replaceExistingPackID: upd.localPack.id,
                    activateGlobal: themeManager.activePackID == upd.localPack.id
                )
                updatedCount += 1
            } catch {
                failedCount += 1
            }
        }
        return BatchUpdateOutcome(
            updatedCount: updatedCount,
            failedCount: failedCount,
            skippedEditedCount: skippedEdited
        )
    }

    /// Downloads a `.qtheme` archive with a strict streaming 25 MB cap and mandatory SHA-256 verification.
    func downloadVerifiedArchive(for item: ThemeStoreCatalogItem) async throws -> URL {
        guard let url = URL(string: item.downloadURL),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased() else {
            throw ThemeStoreError.invalidURL
        }
        let isLocalhost = (host == "localhost" || host == "127.0.0.1")
        guard scheme == "https" || (scheme == "http" && isLocalhost),
              isLocalhost || WebArticleImporter.isSafePublicURL(url) else {
            throw ThemeStoreError.invalidURL
        }
        let expectedSHA = item.sha256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard expectedSHA.count == 64,
              expectedSHA.allSatisfy({ ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "f") }) else {
            throw ThemeStoreError.sha256Mismatch(expected: expectedSHA, actual: "<missing>")
        }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 45)
        req.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ThemeStoreError.badHTTPStatus(http.statusCode)
        }
        if let finalURL = response.url,
           let finalHost = finalURL.host?.lowercased(),
           finalHost != "localhost", finalHost != "127.0.0.1",
           !WebArticleImporter.isSafePublicURL(finalURL) {
            throw ThemeStoreError.invalidURL
        }

        let stagedURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("guanye_remote_\(UUID().uuidString).\(item.resolvedFileExtension)")
        FileManager.default.createFile(atPath: stagedURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: stagedURL)
        var succeeded = false
        defer {
            try? handle.close()
            if !succeeded {
                try? FileManager.default.removeItem(at: stagedURL)
            }
        }

        var hasher = SHA256()
        var buffer = Data()
        buffer.reserveCapacity(65_536)
        var totalBytes = 0
        for try await byte in bytes {
            buffer.append(byte)
            totalBytes += 1
            if totalBytes > Self.maxArchiveBytes {
                throw ThemeStoreError.archiveTooLarge
            }
            if buffer.count >= 65_536 {
                hasher.update(data: buffer)
                try handle.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)
            }
        }
        if !buffer.isEmpty {
            hasher.update(data: buffer)
            try handle.write(contentsOf: buffer)
        }
        guard totalBytes > 0 else {
            throw ThemeStoreError.archiveTooLarge
        }

        let actualSHA = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard actualSHA == expectedSHA else {
            throw ThemeStoreError.sha256Mismatch(expected: expectedSHA, actual: actualSHA)
        }
        succeeded = true
        return stagedURL
    }

    /// Downloads, SHA-256 verifies, and installs any catalog resource into its corresponding module
    /// (`.theme` → ThemeManager, `.bubble` → ThemeAssetStore, `.widget` → JournalWidgetStore,
    /// `.bookDetail` → BookDetailTemplateStore).
    @discardableResult
    func installResource(
        item: ThemeStoreCatalogItem,
        catalogURL: String,
        themeManager: ThemeManager,
        settings: ReaderSettingsStore,
        replaceExistingPackID: String? = nil,
        activateGlobal: Bool = true
    ) async throws -> String {
        installingThemeID = item.id
        lastErrorMessage = nil
        defer { installingThemeID = nil }

        let fileURL = try await downloadVerifiedArchive(for: item)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        return try Self.commitDownloadedResource(
            at: fileURL,
            item: item,
            catalogURL: catalogURL,
            themeManager: themeManager,
            settings: settings,
            replaceExistingPackID: replaceExistingPackID,
            activateGlobal: activateGlobal
        )
    }

    @discardableResult
    static func commitDownloadedResource(
        at fileURL: URL,
        item: ThemeStoreCatalogItem,
        catalogURL: String,
        themeManager: ThemeManager,
        settings: ReaderSettingsStore,
        widgetStore: JournalWidgetStore? = nil,
        bookDetailStore: BookDetailTemplateStore? = nil,
        replaceExistingPackID: String? = nil,
        activateGlobal: Bool = true
    ) throws -> String {
        switch item.resolvedKind {
        case .theme:
            let normalizedCatalog = Self.normalizedCatalogURL(from: catalogURL) ?? catalogURL
            let metadata = ThemeRemoteSourceMetadata(
                catalogBaseURL: normalizedCatalog,
                remoteID: item.id,
                installedRevision: item.revision,
                installedSHA256: item.sha256.lowercased(),
                author: item.author,
                changelog: item.changelog,
                hasLocalEdits: false
            )
            let result = try themeManager.installOrUpdateRemotePackArchive(
                from: fileURL,
                remoteMetadata: metadata,
                replaceExistingPackID: replaceExistingPackID,
                activateGlobal: activateGlobal
            )
            if activateGlobal {
                settings.appSkin = result.pack.baseSkin
                settings.applyTypographyPresetIfAllowed(result.pack.typographyPreset, includeFont: false)
            }
            return replaceExistingPackID != nil
                ? "已将「\(result.pack.name)」更新至 v\(item.revision) 并应用"
                : "已下载并应用主题「\(result.pack.name)」"

        case .bubble:
            let ext = item.resolvedFileExtension.lowercased()
            let data = try Data(contentsOf: fileURL)
            if ext == "svg", let rawSVG = String(data: data, encoding: .utf8) {
                let saved = try themeManager.assetStore.saveLibrarySVG(name: item.name, rawSVG: rawSVG)
                return "已导入气泡素材「\(saved.name)」至主题素材库"
            }
            let entries = try ExternalStylesImporter.parse(data: data, defaultName: item.name)
            var savedCount = 0
            for entry in entries {
                _ = try themeManager.assetStore.saveLibraryCSS(
                    name: entry.name,
                    rawCSS: entry.css,
                    scope: entry.scope ?? .commentBubble,
                    groupName: entries.count > 1 ? item.name : nil
                )
                savedCount += 1
            }
            return "已导入气泡样式「\(item.name)」（\(savedCount) 条至主题素材库）"

        case .widget:
            let data = try Data(contentsOf: fileURL)
            let store = widgetStore ?? JournalWidgetStore.shared
            let widget = try store.importWidget(from: data, addToBoard: true)
            return "已导入并添加手帐小组件「\(widget.name)」至阅读手帐"

        case .bookDetail:
            let data = try Data(contentsOf: fileURL)
            let store = bookDetailStore ?? BookDetailTemplateStore.shared
            let imported = try store.importTemplates(from: data, defaultName: item.name)
            if imported.count == 1, let first = imported.first {
                return "已导入书籍详情页模板「\(first.name)」至模板库"
            }
            return "已导入 \(imported.count) 套书籍详情页模板至模板库"
        }
    }

    nonisolated static func computeSHA256Hex(fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = handle.readData(ofLength: 65_536)
            if chunk.isEmpty { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func persistSources() {
        if let data = try? JSONEncoder().encode(sources) {
            defaults.set(data, forKey: Keys.sources)
        }
    }

    private func persistCachedCatalogs() {
        if let data = try? JSONEncoder().encode(catalogsByURL) {
            defaults.set(data, forKey: Keys.cachedCatalogs)
        }
    }
}
