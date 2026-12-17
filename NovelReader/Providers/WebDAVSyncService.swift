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

    /// 唯一的上传入口：快照与版本基线都在串行所有权内生成，
    /// 因此快照必然晚于任何已完成的恢复，If-Match 用的也是快照所基于的版本。
    @MainActor
    func uploadCurrentSnapshot(
        from context: ModelContext,
        themeManager: ThemeManager = .shared
    ) async throws -> NovelReaderBackupPayload {
        await WebDAVOperationGate.shared.acquire(operationKey)
        do {
            let shelfBooks = (try? context.fetch(FetchDescriptor<Book>()).filter(\.isInBookshelf)) ?? []
            let precomputedIdentities = await TXTDirectoryIdentity.precomputeMap(for: shelfBooks)
            let payload = try Self.buildPayload(
                from: context,
                themeManager: themeManager,
                precomputedTXTIdentities: precomputedIdentities
            )
            try await uploadBackup(payload)
            if let packs = payload.themes?.customPacks, !packs.isEmpty {
                await syncThemeAssetsUp(for: packs, assetStore: themeManager.assetStore)
            }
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
        themeManager: ThemeManager = .shared
    ) async throws -> NovelReaderBackupPayload {
        do {
            let payload = try await uploadCurrentSnapshot(from: context, themeManager: themeManager)
            await writeRotatingHistorySnapshot(payload)
            return payload
        } catch {
            // Only attempt merge-retry when remote already exists with a newer/unknown version.
            let msg = error.localizedDescription
            guard msg.contains("云端") || msg.contains("412") || msg.contains("变更") else { throw error }
            _ = try await restoreBackup(into: context, themeManager: themeManager)
            let mergedPayload = try await uploadCurrentSnapshot(from: context, themeManager: themeManager)
            await writeRotatingHistorySnapshot(mergedPayload)
            return mergedPayload
        }
    }

    private func writeRotatingHistorySnapshot(_ payload: NovelReaderBackupPayload) async {
        guard let backupURL = try? backupFileURL() else { return }
        let dirURL = backupURL.deletingLastPathComponent()
        let slotKey = "webdav.historySlot"
        let slot = UserDefaults.standard.integer(forKey: slotKey) % 5
        let historyURL = dirURL.appendingPathComponent("history-\(slot).json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload) else { return }
        var req = authorizedRequest(url: historyURL, method: "PUT")
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = data
        if let (_, resp) = try? await session.data(for: req, delegate: SameOriginAuthRedirectDelegate()),
           let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
            UserDefaults.standard.set((slot + 1) % 5, forKey: slotKey)
        }
    }

    func uploadBackup(_ payload: NovelReaderBackupPayload) async throws {
        try payload.validateVersion()
        try await ensureRemoteDirectory()
        let fileURL = try backupFileURL()
        let scope = versionScope(for: fileURL)
        let base = await versionStore.version(for: scope)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(payload)

        var req = authorizedRequest(url: fileURL, method: "GET")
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

        req.setValue(nil, forHTTPHeaderField: "Depth")
        req.setValue(nil, forHTTPHeaderField: "Accept-Encoding")
        req.httpMethod = "PUT"
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = data

        let (_, putResponse) = try await session.data(for: req, delegate: SameOriginAuthRedirectDelegate())
        guard let putHTTP = putResponse as? HTTPURLResponse else {
            throw BookProviderError.networkError("无效的上传响应")
        }
        guard putHTTP.statusCode != 412, putHTTP.statusCode != 428 else {
            throw BookProviderError.networkError("云端备份已被其他设备更新，已取消覆盖以避免数据丢失")
        }
        guard (200...299).contains(putHTTP.statusCode) else {
            throw BookProviderError.networkError("备份上传失败（HTTP \(putHTTP.statusCode)）")
        }
        await versionStore.replace(WebDAVRemoteVersion.from(putHTTP), for: scope, expected: base)
    }

    static func mergeSnapshots(local: NovelReaderBackupPayload, remote: NovelReaderBackupPayload) throws -> NovelReaderBackupPayload {
        try local.validateVersion()
        try remote.validateVersion()
        var books = local.books
        var pending = local.pendingTXTRecoveries
        for item in remote.pendingTXTRecoveries where !pending.contains(where: { $0.key == item.key }) { pending.append(item) }
        var blockedRemoteBooks = Set<UUID>()
        for other in remote.books {
            if let index = books.firstIndex(where: { $0.id == other.id }) {
                let current = books[index]
                if other.sourceTypeRaw == BookSourceType.localTXT.rawValue,
                   other.txtDirectoryIdentity == nil || current.txtDirectoryIdentity != other.txtDirectoryIdentity
                    || other.txtDirectoryIdentity?.rule != (other.txtChapterConfiguration?.rule ?? .automatic) {
                    let recovery = PendingTXTRecoveryPayload(book: other, notes: remote.notes.filter { $0.bookID == other.id }, reason: "同步双方的 TXT 目录不同或缺少身份信息，等待安全恢复")
                    if !pending.contains(where: { $0.key == recovery.key }) { pending.append(recovery) }
                    blockedRemoteBooks.insert(other.id)
                    continue
                }
                var merged = other.lastReadAt > current.lastReadAt ? other : current
                merged.isPinned = current.isPinned || other.isPinned
                if merged.shelfGroup.isEmpty { merged.shelfGroup = current.shelfGroup.isEmpty ? other.shelfGroup : current.shelfGroup }
                merged.bookmarks = current.bookmarks
                for bookmark in other.bookmarks {
                    if let index = merged.bookmarks.firstIndex(where: {
                        if let id = bookmark.id { return $0.id == id }
                        return $0.chapterIndex == bookmark.chapterIndex && $0.charOffset == bookmark.charOffset && $0.excerpt == bookmark.excerpt && $0.note == bookmark.note
                    }) {
                        if merged.bookmarks[index].positionKindRaw == nil { merged.bookmarks[index].positionKindRaw = bookmark.positionKindRaw }
                    } else { merged.bookmarks.append(bookmark) }
                }
                books[index] = merged
            } else {
                books.append(other)
            }
        }
        var sources = local.bookSources
        for source in remote.bookSources where !sources.contains(where: { $0.sourceURL == source.sourceURL }) { sources.append(source) }
        var rules = local.replaceRules
        for rule in remote.replaceRules where !rules.contains(rule) { rules.append(rule) }
        var notes = local.notes
        for note in remote.notes where !blockedRemoteBooks.contains(note.bookID) && !notes.contains(where: { $0.id == note.id }) { notes.append(note) }
        var sessions = local.readingSessions
        for session in remote.readingSessions {
            if let index = sessions.firstIndex(where: { $0.id == session.id }) {
                let current = sessions[index]
                var merged = session.durationSeconds > current.durationSeconds ? session : current
                merged.activityKindRaw = current.activityKindRaw ?? session.activityKindRaw
                merged.startedAt = current.startedAt ?? session.startedAt
                sessions[index] = merged
            } else { sessions.append(session) }
        }
        var themes = local.themes ?? remote.themes
        if let current = themes, let other = remote.themes {
            var packs = current.customPacks
            for pack in other.customPacks where !packs.contains(where: { $0.id == pack.id }) { packs.append(pack) }
            themes = ThemeBackupDTO(
                customPacks: packs, activePackID: current.activePackID,
                readerPackID: current.readerPackID ?? other.readerPackID,
                bookThemeBindings: (other.bookThemeBindings ?? [:]).merging(current.bookThemeBindings ?? [:]) { _, local in local },
                assetsBase64: (other.assetsBase64 ?? [:]).merging(current.assetsBase64 ?? [:]) { _, local in local }
            )
        }
        let preferences = local.preferences ?? remote.preferences
        return NovelReaderBackupPayload(schemaVersion: NovelReaderBackupPayload.currentSchemaVersion, exportedAt: .now, books: books, bookSources: sources, replaceRules: rules, themes: themes, notes: notes, readingSessions: sessions, pendingTXTRecoveries: pending, preferences: preferences)
    }

    func downloadBackup() async throws -> NovelReaderBackupPayload {
        try await downloadVersionedBackup().payload
    }

    @MainActor
    func restoreBackup(into context: ModelContext, themeManager: ThemeManager = .shared) async throws -> WebDAVRestoreSummary {
        await WebDAVOperationGate.shared.acquire(operationKey)
        do {
            let downloaded = try await downloadVersionedBackup()
            if let packs = downloaded.payload.themes?.customPacks, !packs.isEmpty {
                await syncThemeAssetsDown(for: packs, assetStore: themeManager.assetStore)
            }
            let existingBooks = (try? context.fetch(FetchDescriptor<Book>())) ?? []
            let precomputedIdentities = await TXTDirectoryIdentity.precomputeMap(for: existingBooks)
            let summary = try Self.mergeRestore(
                downloaded.payload,
                into: context,
                themeManager: themeManager,
                precomputedTXTIdentities: precomputedIdentities
            )
            await versionStore.replace(downloaded.version, for: downloaded.scope, expected: downloaded.base)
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

    private func authorizedRequest(url: URL, method: String) -> URLRequest {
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

    @MainActor
    func syncThemeAssetsUp(for packs: [ThemePack], assetStore: ThemeAssetStore) async {
        guard let assetsDirURL = try? themeAssetsFolderURL() else { return }
        var filenames = Set<String>()
        for pack in packs {
            filenames.formUnion(pack.referencedAssetFilenames)
        }
        guard !filenames.isEmpty else { return }

        let mkcol = authorizedRequest(url: assetsDirURL, method: "MKCOL")
        _ = try? await session.data(for: mkcol, delegate: SameOriginAuthRedirectDelegate())

        for rawName in filenames {
            let cleanName = URL(fileURLWithPath: rawName).lastPathComponent
            guard !cleanName.isEmpty,
                  let localURL = assetStore.fileURL(for: cleanName),
                  let data = try? Data(contentsOf: localURL),
                  data.count <= 12 * 1024 * 1024 else { continue }

            let remoteURL = assetsDirURL.appendingPathComponent(cleanName)
            let headReq = authorizedRequest(url: remoteURL, method: "HEAD")
            if let (_, headResp) = try? await session.data(for: headReq, delegate: SameOriginAuthRedirectDelegate()),
               let http = headResp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                continue
            }

            var putReq = authorizedRequest(url: remoteURL, method: "PUT")
            let ext = localURL.pathExtension.lowercased()
            let mime = (ext == "png") ? "image/png" : "image/jpeg"
            putReq.setValue(mime, forHTTPHeaderField: "Content-Type")
            putReq.httpBody = data
            _ = try? await session.data(for: putReq, delegate: SameOriginAuthRedirectDelegate())
        }
    }

    @MainActor
    func syncThemeAssetsDown(for packs: [ThemePack], assetStore: ThemeAssetStore) async {
        guard let assetsDirURL = try? themeAssetsFolderURL() else { return }
        var filenames = Set<String>()
        for pack in packs {
            filenames.formUnion(pack.referencedAssetFilenames)
        }
        guard !filenames.isEmpty else { return }

        for rawName in filenames {
            let cleanName = URL(fileURLWithPath: rawName).lastPathComponent
            guard !cleanName.isEmpty, assetStore.fileURL(for: cleanName) == nil else { continue }
            let remoteURL = assetsDirURL.appendingPathComponent(cleanName)
            let getReq = authorizedRequest(url: remoteURL, method: "GET")
            if let (data, resp) = try? await session.data(for: getReq, delegate: SameOriginAuthRedirectDelegate()),
               let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
               !data.isEmpty {
                let ext = URL(fileURLWithPath: cleanName).pathExtension
                _ = try? assetStore.saveRawAssetData(data, preferredExtension: ext, exactFilename: cleanName)
            }
        }
    }
}
