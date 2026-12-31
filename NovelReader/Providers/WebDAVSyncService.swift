import CryptoKit
import Foundation
import SwiftData

// MARK: - Native URLSession WebDAV Client

struct WebDAVSyncService: Sendable {
    static let backupFileName = "novelreader_backup.json"

    let config: WebDAVConfigSnapshot
    let session: URLSession
    let versionStore: WebDAVVersionStore

    init(config: WebDAVConfigSnapshot, session: URLSession = .shared, versionStore: WebDAVVersionStore = .shared) {
        self.config = config
        self.session = session
        self.versionStore = versionStore
    }

    static func buildBasicAuthHeader(username: String, password: String) -> String {
        let token = Data("\(username):\(password)".utf8).base64EncodedString()
        return "Basic \(token)"
    }

    func folderURL() throws -> URL {
        if let error = config.credentialFailure { throw error }
        guard !config.serverURL.isEmpty,
              let base = URL(string: config.serverURL.hasSuffix("/") ? config.serverURL : config.serverURL + "/"),
              let scheme = base.scheme?.lowercased(),
              // Basic credentials must not be sent in cleartext.
              scheme == "https" else {
            throw BookProviderError.notConfigured("请填写有效的 HTTPS WebDAV 服务器地址（如 https://dav.jianguoyun.com/dav/）")
        }
        guard !config.username.isEmpty, !config.password.isEmpty else {
            throw BookProviderError.notConfigured("请填写 WebDAV 账号与应用密码")
        }
        if config.remoteFolder.isEmpty {
            return base
        }
        return base.appendingPathComponent(config.remoteFolder, isDirectory: true)
    }

    func backupFileURL() throws -> URL {
        try folderURL().appendingPathComponent(Self.backupFileName)
    }

    func themeAssetsFolderURL() throws -> URL {
        try folderURL().appendingPathComponent("ThemeAssets", isDirectory: true)
    }

    func testConnection() async throws -> String {
        let url = try folderURL()
        var req = authorizedRequest(url: url, method: "PROPFIND")
        req.setValue("0", forHTTPHeaderField: "Depth")
        let (_, response) = try await session.data(for: req, delegate: SameOriginAuthRedirectDelegate())
        guard let http = response as? HTTPURLResponse else {
            throw BookProviderError.networkError("无效的服务器响应")
        }
        switch http.statusCode {
        case 200...299:
            return "连接成功，备份目录已就绪（HTTP \(http.statusCode)）"
        case 404:
            try await ensureRemoteDirectory()
            return "连接成功，已自动创建目录「\(config.remoteFolder)」"
        case 401, 403:
            throw BookProviderError.networkError("账号或应用密码认证失败（HTTP \(http.statusCode)）")
        default:
            throw BookProviderError.networkError("服务器返回 HTTP \(http.statusCode)")
        }
    }

    func ensureRemoteDirectory() async throws {
        guard !config.remoteFolder.isEmpty else { return }
        let dirURL = try folderURL()
        let req = authorizedRequest(url: dirURL, method: "MKCOL")
        let (_, response) = try await session.data(for: req, delegate: SameOriginAuthRedirectDelegate())
        guard let http = response as? HTTPURLResponse else {
            throw BookProviderError.networkError("无效的目录响应")
        }
        // 201 Created, 405 Method Not Allowed (already exists), 301/200 are all acceptable
        if !(200...299).contains(http.statusCode) && http.statusCode != 405 && http.statusCode != 301 {
            throw BookProviderError.networkError("创建目录失败（HTTP \(http.statusCode)）")
        }
    }

    /// Re-serializes embedded JSON blobs with sorted keys so dictionary ordering never changes the hash.
    static func canonicalJSONData(_ data: Data?) -> Data? {
        guard let data, let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let sorted = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .fragmentsAllowed]) else {
            return data
        }
        return sorted
    }

    /// Deterministic content hash of a backup payload (ignoring `exportedAt`) for incremental uploads.
    static func normalizedPayloadHash(_ payload: NovelReaderBackupPayload) -> String? {
        var ext = payload.extendedData
        let studyNotes = canonicalJSONData(payload.extendedData?.chapterStudyNotesData)
        let dwellHeat = canonicalJSONData(payload.extendedData?.chapterDwellHeatData)
        ext?.chapterStudyNotesData = studyNotes
        ext?.chapterDwellHeatData = dwellHeat
        let normalized = NovelReaderBackupPayload(
            schemaVersion: payload.schemaVersion,
            exportedAt: Date(timeIntervalSince1970: 0),
            books: payload.books,
            bookSources: payload.bookSources,
            replaceRules: payload.replaceRules,
            themes: payload.themes,
            notes: payload.notes,
            readingSessions: payload.readingSessions,
            pendingTXTRecoveries: payload.pendingTXTRecoveries,
            preferences: payload.preferences,
            extendedData: ext
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(normalized) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private enum RemoteBackupHeadState: Sendable {
        case missing
        case exists(version: WebDAVRemoteVersion?)
        case methodNotAllowed
        case unreachableOrError
    }

    private func probeRemoteBackupHead(at url: URL) async -> RemoteBackupHeadState {
        var req = authorizedRequest(url: url, method: "HEAD")
        req.timeoutInterval = 12
        guard let (_, resp) = try? await session.data(for: req, delegate: SameOriginAuthRedirectDelegate()),
              let http = resp as? HTTPURLResponse else {
            return .unreachableOrError
        }
        if http.statusCode == 404 {
            return .missing
        }
        if (200...299).contains(http.statusCode) {
            return .exists(version: WebDAVRemoteVersion.from(http))
        }
        if http.statusCode == 405 {
            return .methodNotAllowed
        }
        return .unreachableOrError
    }

    private func remoteHeadMatchesKnownVersion(_ head: RemoteBackupHeadState, expectedVersion: WebDAVRemoteVersion?) -> Bool {
        guard case .exists(let actual) = head else {
            return false
        }
        if let expectedVersion, let actual {
            return actual == expectedVersion
        }
        return expectedVersion != nil
    }

    /// 唯一的上传入口：支持增量跳过未变更的快照/主题素材/本地书籍，并默认允许本地覆盖云端。
    @MainActor
    func uploadCurrentSnapshot(
        from context: ModelContext,
        themeManager: ThemeManager = .shared,
        scope: WebDAVBackupScope = .all,
        syncThemeAssets: Bool? = nil,
        syncLocalBooks: Bool? = nil,
        forceOverwrite: Bool = false,
        incremental: Bool = true,
        forceReuploadAllFiles: Bool = false,
        isSilentAutoSync: Bool = false,
        onProgress: (@MainActor @Sendable (String) -> Void)? = nil,
        onDetailedProgress: (@MainActor @Sendable (WebDAVSyncProgress) -> Void)? = nil
    ) async throws -> NovelReaderBackupPayload {
        if scope.isEmpty {
            throw BookProviderError.notConfigured("请至少在「备份内容」中开启一项要备份的数据")
        }
        let effectiveSyncThemeAssets = (syncThemeAssets ?? scope.themes) && scope.themes
        let effectiveSyncLocalBooks = (syncLocalBooks ?? scope.localBooks) && scope.localBooks

        func emit(_ p: WebDAVSyncProgress) {
            onDetailedProgress?(p)
            onProgress?("\(p.phase.rawValue)：\(p.currentItem)")
        }

        emit(WebDAVSyncProgress(phase: .queuing, currentItem: "等待同步队列…", overallFraction: 0.02))
        try await WebDAVOperationGate.shared.acquire(operationKey)
        do {
            emit(WebDAVSyncProgress(phase: .snapshotting, currentItem: "按已选备份范围打包数据…", overallFraction: 0.08))
            let shelfBooks = (scope.booksAndProgress || effectiveSyncLocalBooks)
                ? ((try? context.fetch(FetchDescriptor<Book>()).filter(\.isInBookshelf)) ?? [])
                : []
            let precomputedIdentities = (scope.booksAndProgress || effectiveSyncLocalBooks)
                ? await TXTDirectoryIdentity.precomputeMap(for: shelfBooks)
                : [:]
            try Task.checkCancellation()
            // WebDAV syncs theme images incrementally into ThemeAssets/, so keep the main JSON compact and fast.
            var payload = try Self.buildPayload(
                from: context,
                themeManager: themeManager,
                precomputedTXTIdentities: precomputedIdentities,
                includeInlineThemeAssets: false,
                scope: scope
            )

            let fileURL = try backupFileURL()
            let scopeKey = versionScope(for: fileURL)
            let lastHash = incremental ? await versionStore.snapshotHash(for: scopeKey) : nil
            let lastVersion = await versionStore.version(for: scopeKey)
            var cachedHeadProbe: RemoteBackupHeadState? = nil

            // Fast path for silent background auto-sync with narrowed scope: if local scoped payload already matches
            // `lastHash` and remote exists (even with a newer ETag from another device), skip immediately without
            // downloading remote JSON or overwriting another device's newer cloud backup.
            var fastSkippedSilentSync = false
            var remoteKnownMissing = false
            if !scope.isFullSnapshot, isSilentAutoSync, incremental, let lastHash {
                let initialPayload = payload
                let initialHash = await Task.detached(priority: .userInitiated) {
                    Self.normalizedPayloadHash(initialPayload)
                }.value
                if initialHash == lastHash {
                    let head = await probeRemoteBackupHead(at: fileURL)
                    cachedHeadProbe = head
                    switch head {
                    case .missing:
                        remoteKnownMissing = true
                    case .exists, .methodNotAllowed, .unreachableOrError:
                        fastSkippedSilentSync = true
                    }
                }
            }

            var fetchedExistingRemote: (payload: NovelReaderBackupPayload, version: WebDAVRemoteVersion?)? = nil
            var didFetchExistingRemote = false
            var didArchiveExistingRemote = false

            // When uploading a narrowed backup scope, preserve unchecked categories from the existing remote
            // snapshot in memory (never mutating local SwiftData).
            if !scope.isFullSnapshot && !fastSkippedSilentSync && !remoteKnownMissing {
                if !forceOverwrite {
                    emit(WebDAVSyncProgress(
                        phase: .snapshotting,
                        currentItem: "保留云端未勾选分类并归档旧版快照…",
                        overallFraction: 0.12
                    ))
                    didFetchExistingRemote = true
                    if let existingRemote = try await fetchExistingRemoteSnapshotIfPresent() {
                        fetchedExistingRemote = existingRemote
                        let archived = await writeRotatingHistorySnapshot(existingRemote.payload)
                        if !archived {
                            throw BookProviderError.networkError("覆盖前保存云端旧版快照失败，已中止本次局部备份以防丢失未勾选数据")
                        }
                        didArchiveExistingRemote = true
                        payload = payload.preservingUnselectedCategories(from: existingRemote.payload, scope: scope)
                    }
                } else {
                    didFetchExistingRemote = true
                    if let existingRemote = try await fetchExistingRemoteSnapshotIfPresent() {
                        fetchedExistingRemote = existingRemote
                        payload = payload.preservingUnselectedCategories(from: existingRemote.payload, scope: scope)
                    }
                }
            }

            let snapshotEndFraction: Double = (effectiveSyncThemeAssets || effectiveSyncLocalBooks) ? 0.30 : 0.96
            var completedStages: [String] = []
            let initialCompletedStages = completedStages
            let payloadForHash = payload
            let contentHash: String?
            if fastSkippedSilentSync {
                contentHash = lastHash
            } else {
                contentHash = await Task.detached(priority: .userInitiated) {
                    Self.normalizedPayloadHash(payloadForHash)
                }.value
            }

            let shouldSkipUnchangedSnapshot: Bool
            if fastSkippedSilentSync {
                shouldSkipUnchangedSnapshot = true
            } else if incremental, let contentHash, lastHash == contentHash {
                let head: RemoteBackupHeadState
                if let cachedHeadProbe {
                    head = cachedHeadProbe
                } else {
                    let probed = await probeRemoteBackupHead(at: fileURL)
                    cachedHeadProbe = probed
                    head = probed
                }
                if isSilentAutoSync {
                    switch head {
                    case .missing:
                        shouldSkipUnchangedSnapshot = false
                    case .exists, .unreachableOrError:
                        shouldSkipUnchangedSnapshot = true
                    case .methodNotAllowed:
                        shouldSkipUnchangedSnapshot = didFetchExistingRemote ? (fetchedExistingRemote != nil) : true
                    }
                } else {
                    shouldSkipUnchangedSnapshot = remoteHeadMatchesKnownVersion(
                        head,
                        expectedVersion: incremental ? lastVersion : nil
                    )
                }
            } else {
                shouldSkipUnchangedSnapshot = false
            }

            if shouldSkipUnchangedSnapshot {
                emit(WebDAVSyncProgress(
                    phase: .uploadingSnapshot,
                    currentItem: "核心数据无变更，增量跳过重复上传",
                    overallFraction: snapshotEndFraction,
                    completedStages: initialCompletedStages
                ))
                completedStages.append("数据快照（无变更 · 增量跳过）")
            } else {
                if forceOverwrite && !didArchiveExistingRemote && !remoteKnownMissing {
                    if didFetchExistingRemote {
                        if let existingRemote = fetchedExistingRemote {
                            let remoteDiffersFromBase = (lastVersion == nil || existingRemote.version == nil || existingRemote.version != lastVersion)
                            if remoteDiffersFromBase {
                                await writeRotatingHistorySnapshot(existingRemote.payload)
                            }
                        }
                    } else {
                        let head: RemoteBackupHeadState
                        if let cachedHeadProbe {
                            head = cachedHeadProbe
                        } else {
                            let probed = await probeRemoteBackupHead(at: fileURL)
                            cachedHeadProbe = probed
                            head = probed
                        }
                        let shouldArchiveRemote: Bool
                        switch head {
                        case .missing, .unreachableOrError:
                            shouldArchiveRemote = false
                        case .exists(let remoteVersion):
                            shouldArchiveRemote = (lastVersion == nil || remoteVersion == nil || remoteVersion != lastVersion)
                        case .methodNotAllowed:
                            shouldArchiveRemote = true
                        }
                        if shouldArchiveRemote,
                           let existingRemote = try? await fetchExistingRemoteSnapshotIfPresent() {
                            let remoteDiffersFromBase = (lastVersion == nil || existingRemote.version == nil || existingRemote.version != lastVersion)
                            if remoteDiffersFromBase {
                                await writeRotatingHistorySnapshot(existingRemote.payload)
                            }
                        }
                    }
                }

                try await uploadBackup(
                    payload,
                    forceOverwrite: forceOverwrite,
                    onProgress: { step in
                        emit(WebDAVSyncProgress(
                            phase: .uploadingSnapshot,
                            currentItem: step,
                            overallFraction: 0.20,
                            completedStages: initialCompletedStages
                        ))
                    }
                )
                if let contentHash {
                    await versionStore.setSnapshotHash(contentHash, for: scopeKey)
                }
                var snapshotParts: [String] = []
                if scope.booksAndProgress { snapshotParts.append("\(payload.books.count) 本进度") }
                if scope.sourcesAndRules { snapshotParts.append("\(payload.bookSources.count) 书源") }
                if scope.notesAndStudy { snapshotParts.append("\(payload.notes.count) 批注") }
                if scope.readerPreferences { snapshotParts.append("排版与偏好") }
                if scope.customTemplates { snapshotParts.append("自定义模板") }
                completedStages.append("数据快照（\(snapshotParts.isEmpty ? "已同步" : snapshotParts.joined(separator: " · "))）")
            }

            if effectiveSyncThemeAssets, let packs = payload.themes?.customPacks, !packs.isEmpty {
                let themeEndFraction: Double = effectiveSyncLocalBooks ? 0.62 : 0.98
                let themeCount = await syncThemeAssetsUp(
                    for: packs,
                    assetStore: themeManager.assetStore,
                    baseFraction: snapshotEndFraction,
                    spanFraction: themeEndFraction - snapshotEndFraction,
                    completedStages: completedStages,
                    forceReuploadAll: forceReuploadAllFiles,
                    onDetailedProgress: emit
                )
                completedStages.append("自定义主题（\(packs.count) 套 · 新增/更新 \(themeCount.uploaded) 项 / 跳过未变 \(themeCount.skipped) 项）")
            }

            var hasWarnings = false
            var warningReasons: [String] = []
            if effectiveSyncLocalBooks {
                let booksBase = (effectiveSyncThemeAssets && !(payload.themes?.customPacks.isEmpty ?? true)) ? 0.62 : snapshotEndFraction
                let bookResult = await syncLocalBooksUp(
                    for: shelfBooks,
                    baseFraction: booksBase,
                    spanFraction: 0.98 - booksBase,
                    completedStages: completedStages,
                    forceOverwrite: forceReuploadAllFiles,
                    onProgress: emit
                )
                var parts = ["增量上传 \(bookResult.uploadedCount) 本", "跳过未变 \(bookResult.skippedExistingCount) 本"]
                if bookResult.skippedOversizedCount > 0 {
                    let preview = bookResult.oversizedTitles.prefix(3).joined(separator: "、")
                    let detail = preview.isEmpty ? "" : "：\(preview)"
                    parts.append("超限跳过 \(bookResult.skippedOversizedCount) 本（>120 MiB\(detail)）")
                    warningReasons.append("\(bookResult.skippedOversizedCount) 本超限跳过")
                }
                if bookResult.failedCount > 0 {
                    let preview = bookResult.failedTitles.prefix(3).joined(separator: "、")
                    let detail = preview.isEmpty ? "" : "：\(preview)"
                    parts.append("上传失败 \(bookResult.failedCount) 本\(detail)")
                    warningReasons.append("\(bookResult.failedCount) 本上传失败")
                }
                if bookResult.hasIncompleteBooks {
                    hasWarnings = true
                }
                completedStages.append("本地书籍（\(parts.joined(separator: " / "))）")
            }

            let finishSummary = hasWarnings
                ? "备份未完整（\(warningReasons.joined(separator: "，"))）"
                : "全部同步完成"
            emit(WebDAVSyncProgress(
                phase: .uploadingSnapshot,
                currentItem: finishSummary,
                overallFraction: 1.0,
                completedStages: completedStages,
                hasWarnings: hasWarnings
            ))
            await WebDAVOperationGate.shared.release(operationKey)
            return payload
        } catch {
            await WebDAVOperationGate.shared.release(operationKey)
            throw error
        }
    }

    /// Automatic multi-device sync: uploads directly when remote is unchanged; on remote version conflict,
    /// downloads & merges remote into local before retrying upload once, and writes a rotating history slot.
    @MainActor
    func syncCurrentSnapshotWithMerge(
        from context: ModelContext,
        themeManager: ThemeManager = .shared,
        scope: WebDAVBackupScope = .all,
        syncThemeAssets: Bool? = nil,
        syncLocalBooks: Bool? = nil,
        onProgress: (@MainActor @Sendable (String) -> Void)? = nil,
        onDetailedProgress: (@MainActor @Sendable (WebDAVSyncProgress) -> Void)? = nil
    ) async throws -> NovelReaderBackupPayload {
        do {
            let payload = try await uploadCurrentSnapshot(
                from: context,
                themeManager: themeManager,
                scope: scope,
                syncThemeAssets: syncThemeAssets,
                syncLocalBooks: syncLocalBooks,
                onProgress: onProgress,
                onDetailedProgress: onDetailedProgress
            )
            await writeRotatingHistorySnapshot(payload)
            return payload
        } catch {
            if error is CancellationError { throw error }
            // Only attempt merge-retry when remote already exists with a newer/unknown version.
            let msg = error.localizedDescription
            guard msg.contains("云端") || msg.contains("412") || msg.contains("变更") else { throw error }
            _ = try await restoreBackup(
                into: context,
                themeManager: themeManager,
                scope: scope,
                syncThemeAssets: syncThemeAssets,
                syncLocalBooks: syncLocalBooks,
                onProgress: onProgress,
                onDetailedProgress: onDetailedProgress
            )
            let mergedPayload = try await uploadCurrentSnapshot(
                from: context,
                themeManager: themeManager,
                scope: scope,
                syncThemeAssets: syncThemeAssets,
                syncLocalBooks: syncLocalBooks,
                onProgress: onProgress,
                onDetailedProgress: onDetailedProgress
            )
            await writeRotatingHistorySnapshot(mergedPayload)
            return mergedPayload
        }
    }

    @discardableResult
    private func writeRotatingHistorySnapshot(_ payload: NovelReaderBackupPayload) async -> Bool {
        guard let backupURL = try? backupFileURL() else { return false }
        let dirURL = backupURL.deletingLastPathComponent()
        let slotKey = "webdav.historySlot"
        let rawSlot = UserDefaults.standard.integer(forKey: slotKey)
        let slot = ((rawSlot % 5) + 5) % 5
        let historyURL = dirURL.appendingPathComponent("history-\(slot).json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload) else { return false }
        var req = authorizedRequest(url: historyURL, method: "PUT")
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = data
        if let (_, resp) = try? await session.data(for: req, delegate: SameOriginAuthRedirectDelegate()),
           let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
            UserDefaults.standard.set((slot + 1) % 5, forKey: slotKey)
            return true
        }
        return false
    }

    /// Reads the existing remote snapshot when present; returns `nil` on HTTP 404 and throws on transport/auth/parse errors.
    private func fetchExistingRemoteSnapshotIfPresent() async throws -> (payload: NovelReaderBackupPayload, version: WebDAVRemoteVersion?)? {
        let fileURL = try backupFileURL()
        let req = authorizedRequest(url: fileURL, method: "GET")
        let (data, response) = try await session.data(for: req, delegate: SameOriginAuthRedirectDelegate())
        guard let http = response as? HTTPURLResponse else {
            throw BookProviderError.networkError("读取云端现有备份失败：无效响应")
        }
        if http.statusCode == 404 {
            return nil
        }
        guard (200...299).contains(http.statusCode) else {
            throw BookProviderError.networkError("读取云端现有备份失败（HTTP \(http.statusCode)），已中止局部覆盖")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(NovelReaderBackupPayload.self, from: data)
        try payload.validateVersion()
        return (payload, WebDAVRemoteVersion.from(http))
    }

    func uploadBackup(
        _ payload: NovelReaderBackupPayload,
        forceOverwrite: Bool = false,
        onProgress: (@MainActor @Sendable (String) -> Void)? = nil
    ) async throws {
        try payload.validateVersion()
        try Task.checkCancellation()
        if let onProgress { await onProgress("确认云端目录…") }
        try await ensureRemoteDirectory()
        let fileURL = try backupFileURL()
        let scope = versionScope(for: fileURL)
        let base = await versionStore.version(for: scope)

        let data = try await Task.detached(priority: .userInitiated) {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            return try encoder.encode(payload)
        }.value
        try Task.checkCancellation()

        let skipLock = config.skipConditionalWriteHeaders || forceOverwrite
        var req = authorizedRequest(url: fileURL, method: "GET")
        if !skipLock {
            if let onProgress { await onProgress("校验云端版本…") }
            req.setValue("0", forHTTPHeaderField: "Depth")
            req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            let (bytes, response) = try await session.bytes(for: req, delegate: SameOriginAuthRedirectDelegate())
            bytes.task.cancel()
            guard let http = response as? HTTPURLResponse else {
                throw BookProviderError.networkError("无效的上传响应")
            }
            switch http.statusCode {
            case 200:
                guard let base, WebDAVRemoteVersion.from(http) == base else {
                    throw BookProviderError.networkError("云端版本未知或已变更，请先从云端恢复并合并后再备份")
                }
                base.apply(to: &req)
            case 404:
                req.setValue("*", forHTTPHeaderField: "If-None-Match")
            default:
                throw BookProviderError.networkError("读取云端版本失败（HTTP \(http.statusCode)），未执行覆盖")
            }
        }

        let sizeDesc = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
        if let onProgress { await onProgress("上传核心数据快照（\(sizeDesc)）…") }
        req.setValue(nil, forHTTPHeaderField: "Depth")
        req.setValue(nil, forHTTPHeaderField: "Accept-Encoding")
        req.httpMethod = "PUT"
        req.timeoutInterval = 60
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = data

        let (_, putResponse) = try await session.data(for: req, delegate: SameOriginAuthRedirectDelegate())
        guard let putHTTP = putResponse as? HTTPURLResponse else {
            throw BookProviderError.networkError("无效的上传响应")
        }
        guard putHTTP.statusCode != 412, putHTTP.statusCode != 428 else {
            throw BookProviderError.networkError("云端备份已被其他设备更新或服务器拒绝条件锁（HTTP \(putHTTP.statusCode)）")
        }
        guard (200...299).contains(putHTTP.statusCode) else {
            throw BookProviderError.networkError("备份上传失败（HTTP \(putHTTP.statusCode)）")
        }
        await versionStore.replace(WebDAVRemoteVersion.from(putHTTP), for: scope, expected: base)
    }

    func downloadBackup() async throws -> NovelReaderBackupPayload {
        try await downloadVersionedBackup().payload
    }

    @MainActor
    func restoreBackup(
        into context: ModelContext,
        themeManager: ThemeManager = .shared,
        scope: WebDAVBackupScope = .all,
        syncThemeAssets: Bool? = nil,
        syncLocalBooks: Bool? = nil,
        onProgress: (@MainActor @Sendable (String) -> Void)? = nil,
        onDetailedProgress: (@MainActor @Sendable (WebDAVSyncProgress) -> Void)? = nil
    ) async throws -> WebDAVRestoreSummary {
        if scope.isEmpty {
            throw BookProviderError.notConfigured("请至少在「备份内容」中开启一项要恢复的数据")
        }
        let effectiveSyncThemeAssets = (syncThemeAssets ?? scope.themes) && scope.themes
        let effectiveSyncLocalBooks = (syncLocalBooks ?? scope.localBooks) && scope.localBooks

        func emit(_ p: WebDAVSyncProgress) {
            onDetailedProgress?(p)
            onProgress?("\(p.phase.rawValue)：\(p.currentItem)")
        }

        emit(WebDAVSyncProgress(phase: .queuing, currentItem: "准备恢复队列…", overallFraction: 0.03))
        try await WebDAVOperationGate.shared.acquire(operationKey)
        do {
            emit(WebDAVSyncProgress(phase: .downloadingSnapshot, currentItem: "下载云端核心快照…", overallFraction: 0.14))
            let downloaded = try await downloadVersionedBackup()
            var completedStages = ["下载云端快照（\(downloaded.payload.books.count) 本书）"]

            if effectiveSyncThemeAssets, let packs = downloaded.payload.themes?.customPacks, !packs.isEmpty {
                await syncThemeAssetsDown(
                    for: packs,
                    assetStore: themeManager.assetStore,
                    baseFraction: 0.25,
                    spanFraction: effectiveSyncLocalBooks ? 0.30 : 0.60,
                    completedStages: completedStages,
                    onDetailedProgress: emit
                )
                completedStages.append("同步主题素材（\(packs.count) 套主题）")
            }

            var restoredLocalBookIDs = Set<UUID>()
            var restoreHasWarnings = false
            if effectiveSyncLocalBooks {
                let manifestLocalBooks = downloaded.payload.books.filter { Self.isLocalBookSourceType($0.sourceTypeRaw) }
                if manifestLocalBooks.isEmpty {
                    restoreHasWarnings = true
                    completedStages.append("云端清单缺少本地书籍记录，无法定位原文件")
                } else {
                    restoredLocalBookIDs = await syncLocalBooksDown(
                        for: manifestLocalBooks,
                        baseFraction: 0.55,
                        spanFraction: 0.35,
                        completedStages: completedStages,
                        onProgress: emit
                    )
                    if !restoredLocalBookIDs.isEmpty {
                        completedStages.append("恢复本地书籍原文件（\(restoredLocalBookIDs.count) 本）")
                    }
                }
            }

            emit(WebDAVSyncProgress(
                phase: .mergingData,
                currentItem: "按已选范围合并云端数据…",
                overallFraction: 0.94,
                completedStages: completedStages
            ))
            let needsBooks = scope.booksAndProgress || effectiveSyncLocalBooks
            let existingBooks = needsBooks ? ((try? context.fetch(FetchDescriptor<Book>())) ?? []) : []
            let precomputedIdentities = needsBooks ? await TXTDirectoryIdentity.precomputeMap(for: existingBooks) : [:]
            let summary = try Self.mergeRestore(
                downloaded.payload,
                into: context,
                themeManager: themeManager,
                precomputedTXTIdentities: precomputedIdentities,
                restoredLocalBookIDs: restoredLocalBookIDs,
                scope: scope
            )
            await versionStore.replace(downloaded.version, for: downloaded.scope, expected: downloaded.base)
            await versionStore.setSnapshotHash(nil, for: downloaded.scope)
            emit(WebDAVSyncProgress(
                phase: .mergingData,
                currentItem: restoreHasWarnings ? "恢复完成（云端清单缺少本地书籍记录）" : "恢复完成",
                overallFraction: 1.0,
                completedStages: completedStages,
                hasWarnings: restoreHasWarnings
            ))
            await WebDAVOperationGate.shared.release(operationKey)
            return summary
        } catch {
            await WebDAVOperationGate.shared.release(operationKey)
            throw error
        }
    }

    private func downloadVersionedBackup() async throws -> (payload: NovelReaderBackupPayload, version: WebDAVRemoteVersion?, base: WebDAVRemoteVersion?, scope: String) {
        let fileURL = try backupFileURL()
        let scope = versionScope(for: fileURL)
        let base = await versionStore.version(for: scope)
        let req = authorizedRequest(url: fileURL, method: "GET")
        let (data, response) = try await session.data(for: req, delegate: SameOriginAuthRedirectDelegate())
        guard let http = response as? HTTPURLResponse else {
            throw BookProviderError.networkError("无效的下载响应")
        }
        if http.statusCode == 404 {
            throw BookProviderError.fileNotFound("云端尚无备份文件 \(Self.backupFileName)")
        }
        guard (200...299).contains(http.statusCode) else {
            throw BookProviderError.networkError("备份下载失败（HTTP \(http.statusCode)）")
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(NovelReaderBackupPayload.self, from: data)
        return (payload, WebDAVRemoteVersion.from(http), base, scope)
    }

    private func versionScope(for url: URL) -> String { url.absoluteString + "\n" + config.username }

    /// 与版本基线同一分组：同一备份文件的端点 + 账号，即同一份串行所有权。
    private var operationKey: String {
        guard let fileURL = try? backupFileURL() else { return config.username }
        return versionScope(for: fileURL)
    }

    func authorizedRequest(url: URL, method: String) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 20
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue(
            Self.buildBasicAuthHeader(username: config.username, password: config.password),
            forHTTPHeaderField: "Authorization"
        )
        return req
    }

    // MARK: - Incremental WebDAV ThemeAssets/ Sync

    static func parsePropfindChildFilenames(from xmlData: Data, excludingFolderName: String = "ThemeAssets") -> Set<String> {
        guard let xml = String(data: xmlData, encoding: .utf8), !xml.isEmpty,
              let regex = try? NSRegularExpression(
                pattern: #"<(?:[a-zA-Z0-9_-]+:)?href>([^<]+)</(?:[a-zA-Z0-9_-]+:)?href>"#,
                options: [.caseInsensitive]
              ) else {
            return []
        }
        var names = Set<String>()
        let range = NSRange(xml.startIndex..., in: xml)
        for match in regex.matches(in: xml, range: range) {
            guard let r = Range(match.range(at: 1), in: xml) else { continue }
            let rawHref = String(xml[r]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawHref.isEmpty, !rawHref.hasSuffix("/") else { continue }
            let decoded = rawHref.removingPercentEncoding ?? rawHref
            let leaf = URL(fileURLWithPath: decoded).lastPathComponent
            if !leaf.isEmpty && leaf != excludingFolderName {
                names.insert(leaf)
            }
        }
        return names
    }

    func fetchRemoteChildFilenames(in dirURL: URL, folderLeafName: String) async -> Set<String>? {
        var propReq = authorizedRequest(url: dirURL, method: "PROPFIND")
        propReq.setValue("1", forHTTPHeaderField: "Depth")
        propReq.timeoutInterval = 15
        guard let (data, resp) = try? await session.data(for: propReq, delegate: SameOriginAuthRedirectDelegate()),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            return nil
        }
        return Self.parsePropfindChildFilenames(from: data, excludingFolderName: folderLeafName)
    }

    static func fileFingerprint(at url: URL) -> String? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize else { return nil }
        let mtime = Int((values.contentModificationDate ?? .distantPast).timeIntervalSince1970)
        return "\(size):\(mtime)"
    }

    @MainActor
    @discardableResult
    func syncThemeAssetsUp(
        for packs: [ThemePack],
        assetStore: ThemeAssetStore,
        baseFraction: Double = 0.30,
        spanFraction: Double = 0.65,
        completedStages: [String] = [],
        forceReuploadAll: Bool = false,
        onProgress: (@MainActor @Sendable (String) -> Void)? = nil,
        onDetailedProgress: (@MainActor @Sendable (WebDAVSyncProgress) -> Void)? = nil
    ) async -> (uploaded: Int, skipped: Int) {
        guard let assetsDirURL = try? themeAssetsFolderURL() else { return (0, 0) }
        var localItems: [(name: String, url: URL, fingerprint: String)] = []
        var seen = Set<String>()
        for pack in packs {
            for rawName in pack.referencedAssetFilenames {
                let cleanName = URL(fileURLWithPath: rawName).lastPathComponent
                guard !cleanName.isEmpty, seen.insert(cleanName).inserted,
                      let localURL = assetStore.fileURL(for: cleanName) else { continue }
                localItems.append((cleanName, localURL, Self.fileFingerprint(at: localURL) ?? ""))
            }
        }
        guard !localItems.isEmpty else { return (0, 0) }

        onProgress?("正在检查云端主题素材目录…")
        onDetailedProgress?(WebDAVSyncProgress(
            phase: .syncingThemes,
            currentItem: "检查云端 ThemeAssets 目录…",
            overallFraction: baseFraction,
            stageCompleted: 0,
            stageTotal: localItems.count,
            completedStages: completedStages
        ))
        let mkcol = authorizedRequest(url: assetsDirURL, method: "MKCOL")
        _ = try? await session.data(for: mkcol, delegate: SameOriginAuthRedirectDelegate())
        guard !Task.isCancelled else { return (0, 0) }

        // One PROPFIND (Depth: 1) + local content fingerprints: skip unchanged files, upload new or modified ones.
        let scopeKey = operationKey
        let storedFingerprints = await versionStore.fileFingerprints(bucket: "themeAssets", for: scopeKey)
        let remoteNames = forceReuploadAll ? nil : await fetchRemoteChildFilenames(in: assetsDirURL, folderLeafName: "ThemeAssets")
        var pendingItems: [(name: String, url: URL, fingerprint: String, isModified: Bool)] = []
        for item in localItems {
            let existsRemotely = remoteNames?.contains(item.name) ?? false
            let previousFP = storedFingerprints[item.name]
            let isModified = (previousFP != nil && !item.fingerprint.isEmpty && previousFP != item.fingerprint)
            if !forceReuploadAll && existsRemotely && !isModified {
                if previousFP == nil && !item.fingerprint.isEmpty {
                    await versionStore.setFileFingerprint(item.fingerprint, for: item.name, bucket: "themeAssets", scope: scopeKey)
                }
                continue
            }
            pendingItems.append((item.name, item.url, item.fingerprint, isModified))
        }
        let skipped = localItems.count - pendingItems.count
        guard !pendingItems.isEmpty, !Task.isCancelled else { return (0, skipped) }

        let total = pendingItems.count
        let needHeadCheck = (!forceReuploadAll && remoteNames == nil)
        onProgress?("正在增量同步主题素材（0/\(total)）…")

        let maxConcurrent = 6
        var nextIndex = 0
        var finished = 0
        var uploadedCount = 0
        var consecutiveFailures = 0

        await withTaskGroup(of: (String, String, Bool).self) { group in
            func enqueue(_ item: (name: String, url: URL, fingerprint: String, isModified: Bool)) {
                group.addTask {
                    guard !Task.isCancelled else { return (item.name, item.fingerprint, false) }
                    if let fileSize = (try? item.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
                       fileSize > 12 * 1024 * 1024 {
                        return (item.name, item.fingerprint, false)
                    }
                    guard let data = try? Data(contentsOf: item.url, options: .mappedIfSafe),
                          data.count <= 12 * 1024 * 1024 else { return (item.name, item.fingerprint, false) }
                    let remoteURL = assetsDirURL.appendingPathComponent(item.name)
                    if needHeadCheck && !item.isModified {
                        let headReq = authorizedRequest(url: remoteURL, method: "HEAD")
                        if let (_, headResp) = try? await session.data(for: headReq, delegate: SameOriginAuthRedirectDelegate()),
                           let http = headResp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                            return (item.name, item.fingerprint, true)
                        }
                    }
                    guard !Task.isCancelled else { return (item.name, item.fingerprint, false) }
                    var putReq = authorizedRequest(url: remoteURL, method: "PUT")
                    let ext = item.url.pathExtension.lowercased()
                    putReq.setValue((ext == "png") ? "image/png" : "image/jpeg", forHTTPHeaderField: "Content-Type")
                    putReq.httpBody = data
                    if let (_, putResp) = try? await session.data(for: putReq, delegate: SameOriginAuthRedirectDelegate()),
                       let http = putResp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                        return (item.name, item.fingerprint, true)
                    }
                    return (item.name, item.fingerprint, false)
                }
            }

            while nextIndex < min(maxConcurrent, pendingItems.count) {
                enqueue(pendingItems[nextIndex])
                nextIndex += 1
            }

            while let (name, fp, ok) = await group.next() {
                finished += 1
                if ok {
                    uploadedCount += 1
                    consecutiveFailures = 0
                    if !fp.isEmpty {
                        await versionStore.setFileFingerprint(fp, for: name, bucket: "themeAssets", scope: scopeKey)
                    }
                } else {
                    consecutiveFailures += 1
                }
                onProgress?("正在增量同步主题素材（\(finished)/\(total)）…")
                onDetailedProgress?(WebDAVSyncProgress(
                    phase: .syncingThemes,
                    currentItem: name,
                    overallFraction: min(0.99, baseFraction + spanFraction * (Double(finished) / Double(max(total, 1)))),
                    stageCompleted: finished,
                    stageTotal: total,
                    completedStages: completedStages
                ))
                // Circuit-breaker: stop hammering a broken or read-only ThemeAssets directory.
                if consecutiveFailures >= 4 || Task.isCancelled {
                    group.cancelAll()
                    break
                }
                if nextIndex < pendingItems.count {
                    enqueue(pendingItems[nextIndex])
                    nextIndex += 1
                }
            }
        }
        return (uploadedCount, skipped)
    }

    @MainActor
    func syncThemeAssetsDown(
        for packs: [ThemePack],
        assetStore: ThemeAssetStore,
        baseFraction: Double = 0.25,
        spanFraction: Double = 0.30,
        completedStages: [String] = [],
        onProgress: (@MainActor @Sendable (String) -> Void)? = nil,
        onDetailedProgress: (@MainActor @Sendable (WebDAVSyncProgress) -> Void)? = nil
    ) async {
        guard let assetsDirURL = try? themeAssetsFolderURL() else { return }
        var missingNames: [String] = []
        var seen = Set<String>()
        for pack in packs {
            for rawName in pack.referencedAssetFilenames {
                let cleanName = URL(fileURLWithPath: rawName).lastPathComponent
                guard !cleanName.isEmpty, seen.insert(cleanName).inserted,
                      assetStore.fileURL(for: cleanName) == nil else { continue }
                missingNames.append(cleanName)
            }
        }
        guard !missingNames.isEmpty else { return }

        let total = missingNames.count
        onProgress?("正在拉取缺失的主题素材（0/\(total)）…")
        let maxConcurrent = 6
        var nextIndex = 0
        var finished = 0
        var consecutiveFailures = 0

        await withTaskGroup(of: (String, Data?).self) { group in
            func enqueue(_ name: String) {
                group.addTask {
                    guard !Task.isCancelled else { return (name, nil) }
                    let remoteURL = assetsDirURL.appendingPathComponent(name)
                    let getReq = authorizedRequest(url: remoteURL, method: "GET")
                    guard let (data, resp) = try? await session.data(for: getReq, delegate: SameOriginAuthRedirectDelegate()),
                          let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                          !data.isEmpty else {
                        return (name, nil)
                    }
                    return (name, data)
                }
            }

            while nextIndex < min(maxConcurrent, missingNames.count) {
                enqueue(missingNames[nextIndex])
                nextIndex += 1
            }

            while let (name, data) = await group.next() {
                finished += 1
                if let data {
                    consecutiveFailures = 0
                    let ext = URL(fileURLWithPath: name).pathExtension
                    _ = try? assetStore.saveRawAssetData(data, preferredExtension: ext, exactFilename: name)
                } else {
                    consecutiveFailures += 1
                }
                onProgress?("正在拉取缺失的主题素材（\(finished)/\(total)）…")
                onDetailedProgress?(WebDAVSyncProgress(
                    phase: .restoringThemes,
                    currentItem: name,
                    overallFraction: min(0.95, baseFraction + spanFraction * (Double(finished) / Double(max(total, 1)))),
                    stageCompleted: finished,
                    stageTotal: total,
                    completedStages: completedStages
                ))
                if consecutiveFailures >= 6 || Task.isCancelled {
                    group.cancelAll()
                    break
                }
                if nextIndex < missingNames.count {
                    enqueue(missingNames[nextIndex])
                    nextIndex += 1
                }
            }
        }
    }
}
