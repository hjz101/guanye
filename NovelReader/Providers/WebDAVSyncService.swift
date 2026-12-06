import Foundation
import Observation
import SwiftData

struct WebDAVConfigSnapshot: Sendable {
    let serverURL: String
    let username: String
    let password: String
    let remoteFolder: String
}

@Observable
@MainActor
final class WebDAVConfigStore {
    static let shared = WebDAVConfigStore()

    private enum Keys {
        static let serverURL = "webdav.serverURL"
        static let username = "webdav.username"
        static let remoteFolder = "webdav.remoteFolder"
        static let lastBackupDate = "webdav.lastBackupDate"
        static let autoSyncEnabled = "webdav.autoSyncEnabled"
        static let passwordAccount = "webdav.appPassword"
    }

    private let defaults: UserDefaults

    var serverURL: String {
        didSet { defaults.set(serverURL, forKey: Keys.serverURL) }
    }
    var username: String {
        didSet { defaults.set(username, forKey: Keys.username) }
    }
    var password: String {
        didSet { KeychainHelper.save(password, account: Keys.passwordAccount) }
    }
    var remoteFolder: String {
        didSet { defaults.set(remoteFolder, forKey: Keys.remoteFolder) }
    }
    var autoSyncEnabled: Bool {
        didSet { defaults.set(autoSyncEnabled, forKey: Keys.autoSyncEnabled) }
    }
    var lastAutoSyncStatus: String = ""
    var lastBackupDate: Date? {
        didSet {
            if let d = lastBackupDate {
                defaults.set(d.timeIntervalSince1970, forKey: Keys.lastBackupDate)
            } else {
                defaults.removeObject(forKey: Keys.lastBackupDate)
            }
        }
    }

    var isCredentialsReady: Bool {
        !serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.isEmpty
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.serverURL = defaults.string(forKey: Keys.serverURL) ?? "https://dav.jianguoyun.com/dav/"
        self.username = defaults.string(forKey: Keys.username) ?? ""
        self.password = KeychainHelper.read(account: Keys.passwordAccount)
        let folder = defaults.string(forKey: Keys.remoteFolder) ?? "NovelReader"
        self.remoteFolder = folder.isEmpty ? "NovelReader" : folder
        self.autoSyncEnabled = defaults.object(forKey: Keys.autoSyncEnabled) as? Bool ?? false
        let ts = defaults.double(forKey: Keys.lastBackupDate)
        self.lastBackupDate = ts > 0 ? Date(timeIntervalSince1970: ts) : nil
    }

    var snapshot: WebDAVConfigSnapshot {
        WebDAVConfigSnapshot(
            serverURL: serverURL.trimmingCharacters(in: .whitespacesAndNewlines),
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password,
            remoteFolder: remoteFolder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        )
    }
}

/// Throttled background WebDAV auto-sync coordinator triggered on reader exit / app background.
@MainActor
final class WebDAVAutoSyncCoordinator {
    static let shared = WebDAVAutoSyncCoordinator()

    private var lastAttemptDate: Date = .distantPast
    private var activeTask: Task<Void, Never>?
    let minimumCooldownSeconds: TimeInterval = 30

    private init() {}

    func scheduleSilentSync(modelContext: ModelContext, trigger: String, force: Bool = false) {
        let store = WebDAVConfigStore.shared
        guard store.autoSyncEnabled, store.isCredentialsReady else { return }
        if !force && Date().timeIntervalSince(lastAttemptDate) < minimumCooldownSeconds {
            return
        }
        guard activeTask == nil else { return }

        lastAttemptDate = .now
        let snapshot = store.snapshot

        activeTask = Task { [weak self] in
            defer { self?.activeTask = nil }
            let service = WebDAVSyncService(config: snapshot)
            do {
                let payload = try WebDAVSyncService.buildPayload(from: modelContext)
                try await service.uploadBackup(payload)
                store.lastBackupDate = .now
                store.lastAutoSyncStatus = "静默同步成功（\(trigger)）"
            } catch {
                store.lastAutoSyncStatus = "静默同步失败（\(trigger)）：\(error.localizedDescription)"
            }
        }
    }
}

// MARK: - Portable Backup Schema

struct NovelReaderBackupPayload: Codable, Sendable {
    static let currentSchemaVersion = 3
    let schemaVersion: Int
    let exportedAt: Date
    let books: [BookBackupDTO]
    let bookSources: [BookSourceBackupDTO]
    let replaceRules: [ReplaceRuleBackupDTO]
    let themes: ThemeBackupDTO?
    let notes: [ReaderNoteBackupDTO]
    let readingSessions: [ReadingSessionBackupDTO]

    init(
        schemaVersion: Int,
        exportedAt: Date,
        books: [BookBackupDTO],
        bookSources: [BookSourceBackupDTO],
        replaceRules: [ReplaceRuleBackupDTO],
        themes: ThemeBackupDTO? = nil,
        notes: [ReaderNoteBackupDTO] = [],
        readingSessions: [ReadingSessionBackupDTO] = []
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.books = books
        self.bookSources = bookSources
        self.replaceRules = replaceRules
        self.themes = themes
        self.notes = notes
        self.readingSessions = readingSessions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        exportedAt = try c.decode(Date.self, forKey: .exportedAt)
        books = try c.decodeIfPresent([BookBackupDTO].self, forKey: .books) ?? []
        bookSources = try c.decodeIfPresent([BookSourceBackupDTO].self, forKey: .bookSources) ?? []
        replaceRules = try c.decodeIfPresent([ReplaceRuleBackupDTO].self, forKey: .replaceRules) ?? []
        themes = try c.decodeIfPresent(ThemeBackupDTO.self, forKey: .themes)
        notes = try c.decodeIfPresent([ReaderNoteBackupDTO].self, forKey: .notes) ?? []
        readingSessions = try c.decodeIfPresent([ReadingSessionBackupDTO].self, forKey: .readingSessions) ?? []
        try validateVersion()
    }

    func validateVersion() throws {
        guard (1...Self.currentSchemaVersion).contains(schemaVersion) else {
            throw BookProviderError.parseError("不支持备份版本 \(schemaVersion)，请更新应用后再恢复或同步")
        }
    }
}

struct ReaderNoteBackupDTO: Codable, Sendable, Equatable {
    let id: UUID
    let bookID: UUID
    let chapterIndex: Int
    let paragraphIndex: Int
    let paragraphExcerpt: String
    let content: String
    let highlightColorHex: String
    let bookTitle: String
    let chapterTitle: String
    let createdAt: Date
}

struct ReadingSessionBackupDTO: Codable, Sendable {
    let id: UUID
    let bookID: UUID
    let bookTitle: String
    let dayKey: String
    let durationSeconds: Int
    let recordedAt: Date
}

struct ThemeBackupDTO: Codable, Sendable {
    let customPacks: [ThemePack]
    let activePackID: String?
    let bookThemeBindings: [String: String]?
    /// Referenced custom wallpaper & icon files encoded as base64 (capped for fast JSON sync).
    let assetsBase64: [String: String]?
}

struct BookBackupDTO: Codable, Sendable {
    let id: UUID
    let title: String
    let author: String
    let intro: String
    let sourceTypeRaw: String
    let sourceIdentifier: String
    let bookURL: String
    let tocURL: String
    let coverRemoteURL: String?
    let currentChapterIndex: Int
    let currentCharOffset: Int
    let totalChapters: Int
    var isPinned: Bool
    var shelfGroup: String
    let lastReadAt: Date
    var bookmarks: [BookmarkBackupDTO]
}

struct BookmarkBackupDTO: Codable, Sendable, Equatable {
    var id: UUID? = nil
    let chapterIndex: Int
    let chapterTitle: String
    let charOffset: Int
    let excerpt: String
    let note: String
    let createdAt: Date
}

struct BookSourceBackupDTO: Codable, Sendable {
    let sourceURL: String
    let name: String
    let groupName: String
    let enabled: Bool
    let rawJSON: String
}

struct ReplaceRuleBackupDTO: Codable, Sendable, Equatable {
    let name: String
    let pattern: String
    let replacement: String
    let isRegex: Bool
    let isEnabled: Bool
    let scope: String
}

struct WebDAVRestoreSummary: Sendable {
    let booksUpdated: Int
    let booksAdded: Int
    let bookmarksAdded: Int
    let sourcesMerged: Int
    let rulesMerged: Int
    let themesMerged: Int
    let notesAdded: Int
    let sessionsAdded: Int
    let localBooksRequiringImport: [String]
}

// MARK: - Native URLSession WebDAV Client

struct WebDAVSyncService: Sendable {
    static let backupFileName = "novelreader_backup.json"

    let config: WebDAVConfigSnapshot
    let session: URLSession

    init(config: WebDAVConfigSnapshot, session: URLSession = .shared) {
        self.config = config
        self.session = session
    }

    static func buildBasicAuthHeader(username: String, password: String) -> String {
        let token = Data("\(username):\(password)".utf8).base64EncodedString()
        return "Basic \(token)"
    }

    func folderURL() throws -> URL {
        guard !config.serverURL.isEmpty,
              let base = URL(string: config.serverURL.hasSuffix("/") ? config.serverURL : config.serverURL + "/"),
              let scheme = base.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw BookProviderError.notConfigured("请填写有效的 WebDAV 服务器地址（如 https://dav.jianguoyun.com/dav/）")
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

    func testConnection() async throws -> String {
        let url = try folderURL()
        var req = authorizedRequest(url: url, method: "PROPFIND")
        req.setValue("0", forHTTPHeaderField: "Depth")
        let (_, response) = try await session.data(for: req)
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
        let (_, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { return }
        // 201 Created, 405 Method Not Allowed (already exists), 301/200 are all acceptable
        if !(200...299).contains(http.statusCode) && http.statusCode != 405 && http.statusCode != 301 {
            throw BookProviderError.networkError("创建目录失败（HTTP \(http.statusCode)）")
        }
    }

    func uploadBackup(_ payload: NovelReaderBackupPayload) async throws {
        try payload.validateVersion()
        try await ensureRemoteDirectory()
        let fileURL = try backupFileURL()
        // Require conditional writes so concurrent devices cannot silently overwrite one another.
        for _ in 0..<3 {
            try Task.checkCancellation()
            let (remoteData, response) = try await session.data(for: authorizedRequest(url: fileURL, method: "GET"))
            guard let http = response as? HTTPURLResponse else {
                throw BookProviderError.networkError("无效的备份版本响应")
            }
            var merged = payload
            var req = authorizedRequest(url: fileURL, method: "PUT")
            switch http.statusCode {
            case 404:
                req.setValue("*", forHTTPHeaderField: "If-None-Match")
            case 200:
                guard let etag = http.value(forHTTPHeaderField: "ETag"),
                      etag.hasPrefix("\""), etag.hasSuffix("\""), etag.count > 2 else {
                    throw BookProviderError.networkError("服务器未提供强 ETag，已停止覆盖云端备份。请使用支持版本校验的 WebDAV 服务。")
                }
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                let remote = try decoder.decode(NovelReaderBackupPayload.self, from: remoteData)
                merged = try Self.mergeSnapshots(local: payload, remote: remote)
                req.setValue(etag, forHTTPHeaderField: "If-Match")
                // Five rotating minute slots bound storage without server-specific listing APIs.
                let slot = Int(Date().timeIntervalSince1970 / 60) % 5
                let historyURL = fileURL.deletingLastPathComponent().appendingPathComponent("novelreader_backup.history-\(slot).json")
                var historyRequest = authorizedRequest(url: historyURL, method: "PUT")
                historyRequest.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
                historyRequest.httpBody = remoteData
                let (_, historyResponse) = try await session.data(for: historyRequest)
                guard let historyHTTP = historyResponse as? HTTPURLResponse,
                      (200...299).contains(historyHTTP.statusCode) else {
                    throw BookProviderError.networkError("无法保存历史快照，已停止覆盖云端备份")
                }
            default:
                throw BookProviderError.networkError("读取云端备份失败（HTTP \(http.statusCode)）")
            }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = try encoder.encode(merged)
            let (_, uploadResponse) = try await session.data(for: req)
            guard let uploadHTTP = uploadResponse as? HTTPURLResponse else {
                throw BookProviderError.networkError("无效的上传响应")
            }
            if uploadHTTP.statusCode == 412 { continue }
            guard (200...299).contains(uploadHTTP.statusCode) else {
                throw BookProviderError.networkError("备份上传失败（HTTP \(uploadHTTP.statusCode)）")
            }
            return
        }
        throw BookProviderError.networkError("云端备份持续变化，已停止覆盖，请稍后重试")
    }

    static func mergeSnapshots(local: NovelReaderBackupPayload, remote: NovelReaderBackupPayload) throws -> NovelReaderBackupPayload {
        try local.validateVersion()
        try remote.validateVersion()
        var books = local.books
        for other in remote.books {
            if let index = books.firstIndex(where: { $0.id == other.id }) {
                let current = books[index]
                var merged = other.lastReadAt > current.lastReadAt ? other : current
                merged.isPinned = current.isPinned || other.isPinned
                if merged.shelfGroup.isEmpty { merged.shelfGroup = current.shelfGroup.isEmpty ? other.shelfGroup : current.shelfGroup }
                merged.bookmarks = current.bookmarks
                for bookmark in other.bookmarks where !merged.bookmarks.contains(where: {
                    if let id = bookmark.id { return $0.id == id }
                    return $0.chapterIndex == bookmark.chapterIndex && $0.charOffset == bookmark.charOffset && $0.excerpt == bookmark.excerpt && $0.note == bookmark.note
                }) {
                    merged.bookmarks.append(bookmark)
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
        for note in remote.notes where !notes.contains(where: { $0.id == note.id }) { notes.append(note) }
        var sessions = local.readingSessions
        for session in remote.readingSessions {
            if let index = sessions.firstIndex(where: { $0.id == session.id }) {
                if session.durationSeconds > sessions[index].durationSeconds { sessions[index] = session }
            } else { sessions.append(session) }
        }
        var themes = local.themes ?? remote.themes
        if let current = themes, let other = remote.themes {
            var packs = current.customPacks
            for pack in other.customPacks where !packs.contains(where: { $0.id == pack.id }) { packs.append(pack) }
            themes = ThemeBackupDTO(
                customPacks: packs, activePackID: current.activePackID,
                bookThemeBindings: (other.bookThemeBindings ?? [:]).merging(current.bookThemeBindings ?? [:]) { _, local in local },
                assetsBase64: (other.assetsBase64 ?? [:]).merging(current.assetsBase64 ?? [:]) { _, local in local }
            )
        }
        return NovelReaderBackupPayload(schemaVersion: NovelReaderBackupPayload.currentSchemaVersion, exportedAt: .now, books: books, bookSources: sources, replaceRules: rules, themes: themes, notes: notes, readingSessions: sessions)
    }

    func downloadBackup() async throws -> NovelReaderBackupPayload {
        let fileURL = try backupFileURL()
        let req = authorizedRequest(url: fileURL, method: "GET")
        let (data, response) = try await session.data(for: req)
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
        return try decoder.decode(NovelReaderBackupPayload.self, from: data)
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

    // MARK: - SwiftData Snapshot Export & Merge Restore

    @MainActor
    static func buildPayload(
        from modelContext: ModelContext,
        themeManager: ThemeManager = .shared
    ) throws -> NovelReaderBackupPayload {
        let books = try modelContext.fetch(FetchDescriptor<Book>())
        let sources = try modelContext.fetch(FetchDescriptor<BookSourceRecord>())
        let rules = try modelContext.fetch(FetchDescriptor<ReplaceRule>())
        let notes = try modelContext.fetch(FetchDescriptor<LocalReaderNote>())
        let sessions = try modelContext.fetch(FetchDescriptor<ReadingSession>())

        let bookDTOs = books.map { b in
            BookBackupDTO(
                id: b.id,
                title: b.title,
                author: b.author,
                intro: b.intro,
                sourceTypeRaw: b.sourceTypeRaw,
                sourceIdentifier: b.sourceIdentifier,
                bookURL: b.bookURL,
                tocURL: b.tocURL,
                coverRemoteURL: b.coverRemoteURL,
                currentChapterIndex: b.currentChapterIndex,
                currentCharOffset: b.currentCharOffset,
                totalChapters: b.totalChapters,
                isPinned: b.isPinned,
                shelfGroup: b.shelfGroup,
                lastReadAt: b.lastReadAt,
                bookmarks: b.bookmarks.map {
                    BookmarkBackupDTO(
                        id: $0.id,
                        chapterIndex: $0.chapterIndex,
                        chapterTitle: $0.chapterTitle,
                        charOffset: $0.charOffset,
                        excerpt: $0.excerpt,
                        note: $0.note,
                        createdAt: $0.createdAt
                    )
                }
            )
        }

        let sourceDTOs = sources.map {
            BookSourceBackupDTO(
                sourceURL: $0.sourceURL,
                name: $0.name,
                groupName: $0.groupName,
                enabled: $0.enabled,
                rawJSON: $0.rawJSON
            )
        }

        let ruleDTOs = rules.map {
            ReplaceRuleBackupDTO(
                name: $0.name,
                pattern: $0.pattern,
                replacement: $0.replacement,
                isRegex: $0.isRegex,
                isEnabled: $0.isEnabled,
                scope: $0.scope
            )
        }

        let customPacks = themeManager.customPacks
        let themeDTO: ThemeBackupDTO?
        if !customPacks.isEmpty || !themeManager.bookThemeBindings.isEmpty {
            var assetsBase64: [String: String] = [:]
            var totalAssetBytes = 0
            let maxSingleFileBytes = 4 * 1024 * 1024
            let maxTotalBytes = 16 * 1024 * 1024
            for pack in customPacks {
                for filename in pack.referencedAssetFilenames {
                    guard assetsBase64[filename] == nil,
                          let fileURL = themeManager.assetStore.fileURL(for: filename),
                          let raw = try? Data(contentsOf: fileURL),
                          raw.count <= maxSingleFileBytes,
                          totalAssetBytes + raw.count <= maxTotalBytes else { continue }
                    assetsBase64[filename] = raw.base64EncodedString()
                    totalAssetBytes += raw.count
                }
            }
            themeDTO = ThemeBackupDTO(
                customPacks: customPacks,
                activePackID: themeManager.activePackID,
                bookThemeBindings: themeManager.bookThemeBindings.isEmpty ? nil : themeManager.bookThemeBindings,
                assetsBase64: assetsBase64.isEmpty ? nil : assetsBase64
            )
        } else {
            themeDTO = nil
        }

        return NovelReaderBackupPayload(
            schemaVersion: NovelReaderBackupPayload.currentSchemaVersion,
            exportedAt: .now,
            books: bookDTOs,
            bookSources: sourceDTOs,
            replaceRules: ruleDTOs,
            themes: themeDTO,
            notes: notes.map {
                ReaderNoteBackupDTO(id: $0.id, bookID: $0.bookID, chapterIndex: $0.chapterIndex, paragraphIndex: $0.paragraphIndex, paragraphExcerpt: $0.paragraphExcerpt, content: $0.content, highlightColorHex: $0.highlightColorHex, bookTitle: $0.bookTitle, chapterTitle: $0.chapterTitle, createdAt: $0.createdAt)
            },
            readingSessions: sessions.map {
                ReadingSessionBackupDTO(id: $0.id, bookID: $0.bookID, bookTitle: $0.bookTitle, dayKey: $0.dayKey, durationSeconds: $0.durationSeconds, recordedAt: $0.recordedAt)
            }
        )
    }

    @MainActor
    static func mergeRestore(
        _ payload: NovelReaderBackupPayload,
        into modelContext: ModelContext,
        themeManager: ThemeManager = .shared
    ) throws -> WebDAVRestoreSummary {
        try payload.validateVersion()
        // Preserve the caller's pending edits before starting a recoverable restore.
        try modelContext.save()
        var existingBooks = try modelContext.fetch(FetchDescriptor<Book>())
        var existingSources = try modelContext.fetch(FetchDescriptor<BookSourceRecord>())
        var existingRules = try modelContext.fetch(FetchDescriptor<ReplaceRule>())
        let existingNotes = try modelContext.fetch(FetchDescriptor<LocalReaderNote>())
        let existingSessions = try modelContext.fetch(FetchDescriptor<ReadingSession>())

        var booksUpdated = 0
        var booksAdded = 0
        var bookmarksAdded = 0
        var bookIDMapping: [UUID: UUID] = [:]
        var localBooksRequiringImport: [String] = []

        for dto in payload.books {
            let matched = existingBooks.first(where: {
                $0.id == dto.id ||
                (!dto.bookURL.isEmpty && $0.title == dto.title && $0.author == dto.author && $0.sourceTypeRaw == dto.sourceTypeRaw && $0.bookURL == dto.bookURL)
            })

            let targetBook: Book
            if let existing = matched {
                if dto.lastReadAt >= existing.lastReadAt {
                    existing.currentChapterIndex = dto.currentChapterIndex
                    existing.currentCharOffset = dto.currentCharOffset
                    existing.lastReadAt = dto.lastReadAt
                }
                existing.isPinned = existing.isPinned || dto.isPinned
                if existing.shelfGroup.isEmpty && !dto.shelfGroup.isEmpty {
                    existing.shelfGroup = dto.shelfGroup
                }
                targetBook = existing
                booksUpdated += 1
            } else if dto.sourceTypeRaw == BookSourceType.customAPI.rawValue
                        || dto.sourceTypeRaw == BookSourceType.legadoSource.rawValue
                        || dto.sourceTypeRaw == BookSourceType.legadoAudio.rawValue
                        || dto.sourceTypeRaw == BookSourceType.legadoManga.rawValue
                        || dto.sourceTypeRaw == BookSourceType.legadoVideo.rawValue {
                let newBook = Book(
                    id: dto.id,
                    title: dto.title,
                    author: dto.author,
                    intro: dto.intro,
                    sourceType: BookSourceType(rawValue: dto.sourceTypeRaw) ?? .customAPI,
                    sourceIdentifier: dto.sourceIdentifier,
                    bookURL: dto.bookURL,
                    tocURL: dto.tocURL,
                    coverRemoteURL: dto.coverRemoteURL,
                    currentChapterIndex: dto.currentChapterIndex,
                    currentCharOffset: dto.currentCharOffset,
                    totalChapters: dto.totalChapters,
                    lastReadAt: dto.lastReadAt
                )
                newBook.isPinned = dto.isPinned
                newBook.shelfGroup = dto.shelfGroup
                modelContext.insert(newBook)
                existingBooks.append(newBook)
                targetBook = newBook
                booksAdded += 1
            } else {
                // Local TXT/EPUB binary is not in JSON backup; skip creating broken empty shell
                localBooksRequiringImport.append(dto.title)
                continue
            }
            bookIDMapping[dto.id] = targetBook.id

            for bm in dto.bookmarks {
                let duplicate = targetBook.bookmarks.contains {
                    if let id = bm.id { return $0.id == id }
                    return $0.chapterIndex == bm.chapterIndex && $0.charOffset == bm.charOffset
                        && $0.excerpt == bm.excerpt && $0.note == bm.note
                }
                if !duplicate {
                    let record = Bookmark(
                        id: bm.id ?? UUID(),
                        chapterIndex: bm.chapterIndex,
                        chapterTitle: bm.chapterTitle,
                        charOffset: bm.charOffset,
                        excerpt: bm.excerpt,
                        note: bm.note,
                        createdAt: bm.createdAt,
                        book: targetBook
                    )
                    modelContext.insert(record)
                    bookmarksAdded += 1
                }
            }
        }

        var sourcesMerged = 0
        for s in payload.bookSources {
            if let existing = existingSources.first(where: { $0.sourceURL == s.sourceURL }) {
                existing.name = s.name
                existing.groupName = s.groupName
                existing.enabled = s.enabled
                existing.rawJSON = s.rawJSON
                existing.updatedAt = .now
            } else {
                let record = BookSourceRecord(
                    sourceURL: s.sourceURL,
                    name: s.name,
                    groupName: s.groupName,
                    enabled: s.enabled,
                    rawJSON: s.rawJSON
                )
                modelContext.insert(record)
                existingSources.append(record)
            }
            sourcesMerged += 1
        }

        var rulesMerged = 0
        for r in payload.replaceRules {
            let exists = existingRules.contains { $0.pattern == r.pattern && $0.replacement == r.replacement && $0.scope == r.scope && $0.isRegex == r.isRegex }
            if !exists {
                let record = ReplaceRule(
                    name: r.name,
                    pattern: r.pattern,
                    replacement: r.replacement,
                    isRegex: r.isRegex,
                    isEnabled: r.isEnabled,
                    scope: r.scope
                )
                modelContext.insert(record)
                existingRules.append(record)
                rulesMerged += 1
            }
        }

        var notesByID = Dictionary(existingNotes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var notesAdded = 0
        for note in payload.notes {
            if let existing = notesByID[note.id] {
                if let bookID = bookIDMapping[note.bookID] { existing.bookID = bookID }
            } else {
                let record = LocalReaderNote(id: note.id, bookID: bookIDMapping[note.bookID] ?? note.bookID, chapterIndex: note.chapterIndex, paragraphIndex: note.paragraphIndex, paragraphExcerpt: note.paragraphExcerpt, content: note.content, highlightColorHex: note.highlightColorHex, bookTitle: note.bookTitle, chapterTitle: note.chapterTitle, createdAt: note.createdAt)
                modelContext.insert(record)
                notesByID[note.id] = record
                notesAdded += 1
            }
        }
        var sessionsByID = Dictionary(existingSessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var sessionsAdded = 0
        for session in payload.readingSessions {
            if let existing = sessionsByID[session.id] {
                if let bookID = bookIDMapping[session.bookID] { existing.bookID = bookID }
                existing.durationSeconds = max(existing.durationSeconds, session.durationSeconds)
            } else {
                let record = ReadingSession(id: session.id, bookID: bookIDMapping[session.bookID] ?? session.bookID, bookTitle: session.bookTitle, dayKey: session.dayKey, durationSeconds: max(0, session.durationSeconds), recordedAt: session.recordedAt)
                modelContext.insert(record)
                sessionsByID[session.id] = record
                sessionsAdded += 1
            }
        }
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }

        var themesMerged = 0
        if let themeBackup = payload.themes {
            var remappedAssets: [String: String] = [:]
            if let assetsMap = themeBackup.assetsBase64 {
                for (origName, b64) in assetsMap {
                    let cleanName = URL(fileURLWithPath: origName).lastPathComponent
                    if themeManager.assetStore.fileURL(for: cleanName) != nil {
                        remappedAssets[cleanName] = cleanName
                    } else if let data = Data(base64Encoded: b64) {
                        let ext = URL(fileURLWithPath: cleanName).pathExtension
                        if let saved = try? themeManager.assetStore.saveRawAssetData(data, preferredExtension: ext) {
                            remappedAssets[cleanName] = saved
                        }
                    }
                }
            }

            func resolveRestoredAsset(_ ref: String?) -> String? {
                guard let ref, !ref.isEmpty else { return nil }
                let clean = URL(fileURLWithPath: ref).lastPathComponent
                if let mapped = remappedAssets[clean] { return mapped }
                return themeManager.assetStore.fileURL(for: clean) != nil ? clean : nil
            }

            for rawPack in themeBackup.customPacks where !rawPack.isBuiltIn {
                var pack = rawPack
                pack.chrome.backgroundImageFilename = resolveRestoredAsset(rawPack.chrome.backgroundImageFilename)
                pack.readerPaper.backgroundImageFilename = resolveRestoredAsset(rawPack.readerPaper.backgroundImageFilename)
                pack.readerPaper.darkBackgroundImageFilename = resolveRestoredAsset(rawPack.readerPaper.darkBackgroundImageFilename)
                var icons: [String: ThemeIconOverride] = [:]
                for (slotKey, ov) in rawPack.iconOverrides {
                    var copy = ov
                    copy.imageFilename = resolveRestoredAsset(ov.imageFilename)
                    if copy.imageFilename != nil || (copy.symbolName?.isEmpty == false) {
                        icons[slotKey] = copy
                    }
                }
                pack.iconOverrides = icons
                themeManager.updatePack(pack, pruneOrphans: false)
                themesMerged += 1
            }

            if let bindings = themeBackup.bookThemeBindings {
                for (bookKey, packID) in bindings {
                    if let uuid = UUID(uuidString: bookKey) {
                        themeManager.bindTheme(packID, for: bookIDMapping[uuid] ?? uuid)
                    }
                }
            }
        }

        return WebDAVRestoreSummary(
            booksUpdated: booksUpdated,
            booksAdded: booksAdded,
            bookmarksAdded: bookmarksAdded,
            sourcesMerged: sourcesMerged,
            rulesMerged: rulesMerged,
            themesMerged: themesMerged,
            notesAdded: notesAdded,
            sessionsAdded: sessionsAdded,
            localBooksRequiringImport: localBooksRequiringImport
        )
    }
}
