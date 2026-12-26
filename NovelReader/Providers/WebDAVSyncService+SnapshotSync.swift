import Foundation
import SwiftData

extension WebDAVSyncService {
    // MARK: - SwiftData Snapshot Export & Merge Restore

    @MainActor
    static func buildPayload(
        from modelContext: ModelContext,
        themeManager: ThemeManager = .shared,
        defaults: UserDefaults = .standard,
        eyeCare: EyeCareSettingsStore = .shared,
        launchAnimations: LaunchAnimationStore = .shared,
        loadingAnimations: LoadingAnimationStore = .shared,
        journalWidgets: JournalWidgetStore = .shared,
        precomputedTXTIdentities: [UUID: TXTDirectoryIdentity]? = nil,
        includeInlineThemeAssets: Bool = true,
        scope: WebDAVBackupScope = .all
    ) throws -> NovelReaderBackupPayload {
        let books: [Book]
        if scope.booksAndProgress {
            books = try modelContext.fetch(FetchDescriptor<Book>()).filter(\.isInBookshelf)
        } else if scope.localBooks {
            books = try modelContext.fetch(FetchDescriptor<Book>())
                .filter { $0.isInBookshelf && Self.isLocalBookSourceType($0.sourceTypeRaw) }
        } else {
            books = []
        }
        let sources = scope.sourcesAndRules ? try modelContext.fetch(FetchDescriptor<BookSourceRecord>()) : []
        let rules = scope.sourcesAndRules ? try modelContext.fetch(FetchDescriptor<ReplaceRule>()) : []
        let notes = scope.notesAndStudy ? try modelContext.fetch(FetchDescriptor<LocalReaderNote>()) : []
        let sessions = scope.notesAndStudy ? try modelContext.fetch(FetchDescriptor<ReadingSession>()) : []

        let bookDTOs = books.map { b in
            b.migrateLegacyAudioProgressIfNeeded()
            let isLocalBook = Self.isLocalBookSourceType(b.sourceTypeRaw)
            let localChapters: [ChapterBackupDTO]? = isLocalBook && !b.chapters.isEmpty
                ? b.chapters.sorted(by: { $0.index < $1.index }).map { ch in
                    ChapterBackupDTO(
                        index: ch.index,
                        title: ch.title,
                        url: ch.url,
                        byteOffset: ch.byteOffset,
                        byteLength: ch.byteLength
                    )
                }
                : nil
            return BookBackupDTO(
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
                audioResumeSeconds: b.audioResumeSeconds,
                audioProgressVersion: b.audioProgressVersion,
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
                        createdAt: $0.createdAt,
                        positionKindRaw: $0.positionKindRaw
                    )
                },
                txtChapterConfiguration: b.txtChapterConfiguration,
                txtDirectoryIdentity: precomputedTXTIdentities?[b.id] ?? TXTDirectoryIdentity.current(for: b),
                coverLocalPath: b.coverLocalPath,
                localChapters: localChapters,
                readingStatusRaw: b.readingStatusRaw,
                fattenTargetChapters: b.fattenTargetChapters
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

        let customPacks = scope.themes ? themeManager.customPacks : []
        let themeDTO: ThemeBackupDTO?
        if scope.themes, (!customPacks.isEmpty || !themeManager.bookThemeBindings.isEmpty || themeManager.readerPackID != nil) {
            var assetsBase64: [String: String] = [:]
            if includeInlineThemeAssets {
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
            }
            themeDTO = ThemeBackupDTO(
                customPacks: customPacks,
                activePackID: themeManager.activePackID,
                readerPackID: themeManager.readerPackID,
                bookThemeBindings: themeManager.bookThemeBindings.isEmpty ? nil : themeManager.bookThemeBindings,
                assetsBase64: assetsBase64.isEmpty ? nil : assetsBase64
            )
        } else {
            themeDTO = nil
        }

        let preferencesDTO: AppPreferencesBackupDTO?
        if scope.readerPreferences {
            let storedPreload = defaults.object(forKey: "reader.chapterPreloadCount") as? Int
            let userCustomWidgets = journalWidgets.customWidgets.filter { !$0.isBuiltInTemplate }
            preferencesDTO = AppPreferencesBackupDTO(
                chapterPreloadCount: ReaderSettingsStore.clampedChapterPreloadCount(storedPreload ?? ReaderSettingsStore.defaultChapterPreloadCount),
                tabBarFourPlusOneEnabled: defaults.object(forKey: "app.tabBarFourPlusOneEnabled") as? Bool ?? false,
                eyeCare: EyeCareBackupDTO(
                    isEnabled: eyeCare.isEnabled,
                    scopeRaw: eyeCare.scope.rawValue,
                    colorTemperature: eyeCare.colorTemperature,
                    tintIntensity: eyeCare.tintIntensity,
                    eInkEnabled: eyeCare.eInkEnabled,
                    eInkContrast: eyeCare.eInkContrast,
                    eInkHighContrastPaper: eyeCare.eInkHighContrastPaper,
                    eInkAutoFlashTransition: eyeCare.eInkAutoFlashTransition
                ),
                animationBindings: AnimationBindingsBackupDTO(
                    launchEnabled: launchAnimations.isEnabled,
                    launchActiveID: launchAnimations.activeAnimationID,
                    launchThemeBindings: launchAnimations.themeBindings,
                    loadingActiveID: loadingAnimations.activeAnimationID,
                    loadingIndicatorSizeRaw: loadingAnimations.indicatorSize.rawValue,
                    loadingCustomText: loadingAnimations.customLoadingText,
                    loadingThemeBindings: loadingAnimations.themeBindings
                ),
                journalBoardEntries: journalWidgets.boardEntries,
                customJournalWidgets: userCustomWidgets.isEmpty ? nil : userCustomWidgets
            )
        } else {
            preferencesDTO = nil
        }

        let hasAnyExtendedScope = scope.booksAndProgress || scope.sourcesAndRules || scope.notesAndStudy || scope.readerPreferences || scope.customTemplates || scope.themes
        let extendedDTO = hasAnyExtendedScope
            ? ExtendedUserBackupCoordinator.export(from: modelContext, scope: scope, defaults: defaults)
            : nil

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
                ReadingSessionBackupDTO(id: $0.id, bookID: $0.bookID, bookTitle: $0.bookTitle, dayKey: $0.dayKey, durationSeconds: $0.durationSeconds, recordedAt: $0.recordedAt, activityKindRaw: $0.activityKindRaw, startedAt: $0.startedAt)
            },
            pendingTXTRecoveries: (scope.booksAndProgress && modelContext.container.schema.entities.contains(where: { $0.name == "PendingTXTRecovery" }))
                ? try modelContext.fetch(FetchDescriptor<PendingTXTRecovery>()).map { try JSONDecoder().decode(PendingTXTRecoveryPayload.self, from: $0.payloadData) } : [],
            preferences: preferencesDTO,
            extendedData: extendedDTO
        )
    }

    @MainActor
    static func matchingRestoreBook(
        _ dto: BookBackupDTO,
        in books: [Book],
        txtIdentities: [UUID: TXTDirectoryIdentity]? = nil
    ) -> Book? {
        if dto.sourceTypeRaw == BookSourceType.localTXT.rawValue, let identity = dto.txtDirectoryIdentity {
            guard identity.rule == (dto.txtChapterConfiguration?.rule ?? .automatic) else { return nil }
            func resolvedIdentity(for book: Book) -> TXTDirectoryIdentity? {
                if let txtIdentities { return txtIdentities[book.id] }
                return TXTDirectoryIdentity.current(for: book)
            }
            // UUID and file names cannot establish a TXT position's directory identity. An old
            // UUID may refer to a rebuilt TOC while a fresh import has the exact original TOC.
            if let exact = books.first(where: { $0.id == dto.id && $0.sourceType == .localTXT
                && resolvedIdentity(for: $0) == identity }) { return exact }
            let candidates = books.filter {
                $0.sourceType == .localTXT && $0.title == dto.title && $0.author == dto.author
                    && resolvedIdentity(for: $0) == identity
            }
            return candidates.count == 1 ? candidates.first : nil
        }
        // Legacy TXT backups may still map history and themes; mergeRestore keeps their
        // positions quarantined until a complete directory identity is available.
        if let exact = books.first(where: { $0.id == dto.id }) { return exact }
        if !dto.bookURL.isEmpty {
            let candidates = books.filter { $0.title == dto.title && $0.author == dto.author
                && $0.sourceTypeRaw == dto.sourceTypeRaw && $0.bookURL == dto.bookURL }
            if candidates.count == 1 { return candidates.first }
        }
        return nil
    }

    @MainActor
    static func mergeRestore(
        _ payload: NovelReaderBackupPayload,
        into modelContext: ModelContext,
        themeManager: ThemeManager = .shared,
        defaults: UserDefaults = .standard,
        eyeCare: EyeCareSettingsStore = .shared,
        launchAnimations: LaunchAnimationStore = .shared,
        loadingAnimations: LoadingAnimationStore = .shared,
        journalWidgets: JournalWidgetStore = .shared,
        precomputedTXTIdentities: [UUID: TXTDirectoryIdentity]? = nil,
        restoredLocalBookIDs: Set<UUID> = [],
        scope: WebDAVBackupScope = .all
    ) throws -> WebDAVRestoreSummary {
        try payload.validateVersion()
        // Preserve the caller's pending edits before starting a recoverable restore.
        try modelContext.save()
        var existingBooks = try modelContext.fetch(FetchDescriptor<Book>())
        let existingSources = try modelContext.fetch(FetchDescriptor<BookSourceRecord>())
        var existingRules = try modelContext.fetch(FetchDescriptor<ReplaceRule>())
        let existingNotes = try modelContext.fetch(FetchDescriptor<LocalReaderNote>())
        let existingSessions = try modelContext.fetch(FetchDescriptor<ReadingSession>())

        // Precompute local TXT identities once to avoid O(N*M) disk hashing inside the restore loop.
        let resolvedTXTIdentities: [UUID: TXTDirectoryIdentity]
        if let precomputedTXTIdentities {
            resolvedTXTIdentities = precomputedTXTIdentities
        } else {
            var computed: [UUID: TXTDirectoryIdentity] = [:]
            for book in existingBooks where book.sourceType == .localTXT && !book.chapters.isEmpty {
                if let identity = TXTDirectoryIdentity.current(for: book) {
                    computed[book.id] = identity
                }
            }
            resolvedTXTIdentities = computed
        }

        var booksUpdated = 0
        var booksAdded = 0
        var localBooksRestored = 0
        var bookmarksAdded = 0
        var bookIDMapping: [UUID: UUID] = [:]
        var localBooksRequiringImport: [String] = []
        var blockedTXTBooks = Set<UUID>()
        var pending = modelContext.container.schema.entities.contains(where: { $0.name == "PendingTXTRecovery" })
            ? try modelContext.fetch(FetchDescriptor<PendingTXTRecovery>()) : []
        var pendingKeys = Set(pending.map { $0.key })
        func retain(_ recovery: PendingTXTRecoveryPayload) throws {
            guard !pendingKeys.contains(recovery.key) else { return }
            guard modelContext.container.schema.entities.contains(where: { $0.name == "PendingTXTRecovery" }) else {
                throw BookProviderError.parseError("本地数据库缺少待恢复定位存储，尚未写入，请更新后重试")
            }
            let record = try PendingTXTRecovery(recovery)
            modelContext.insert(record)
            pending.append(record)
            pendingKeys.insert(record.key)
        }
        for recovery in (scope.booksAndProgress ? payload.pendingTXTRecoveries : []) { try retain(recovery) }

        let booksToRestore: [BookBackupDTO]
        if scope.booksAndProgress {
            booksToRestore = payload.books
        } else if scope.localBooks {
            booksToRestore = payload.books.filter { Self.isLocalBookSourceType($0.sourceTypeRaw) }
        } else {
            booksToRestore = []
        }

        for dto in booksToRestore {
            let matched = matchingRestoreBook(dto, in: existingBooks, txtIdentities: resolvedTXTIdentities)
            // Shelf metadata belongs to the same local book even when its directory changed.
            // Keep this fallback separate from the position identity checked below.
            let metadataOnlyTXTBook = matched == nil && dto.sourceTypeRaw == BookSourceType.localTXT.rawValue
                ? existingBooks.first { $0.id == dto.id && $0.sourceType == .localTXT } : nil

            let targetBook: Book
            let isNewlyRestoredLocalArchive = (matched == nil && metadataOnlyTXTBook == nil && restoredLocalBookIDs.contains(dto.id))
            let safeTXTDirectory = dto.sourceTypeRaw != BookSourceType.localTXT.rawValue
                || isNewlyRestoredLocalArchive
                || (dto.txtDirectoryIdentity != nil
                    && dto.txtDirectoryIdentity?.rule == (dto.txtChapterConfiguration?.rule ?? .automatic)
                    && matched.flatMap { resolvedTXTIdentities[$0.id] } == dto.txtDirectoryIdentity)
            if !safeTXTDirectory {
                blockedTXTBooks.insert(dto.id)
                try retain(PendingTXTRecoveryPayload(book: dto, notes: payload.notes.filter { $0.bookID == dto.id },
                    reason: matched == nil ? "请重新导入 TXT 原文件，再核对目录身份后恢复定位" : "原文件、目录或分章规则不同，等待安全恢复定位"))
            }
            if let existing = matched ?? metadataOnlyTXTBook {
                // Every book inside a WebDAV snapshot came from an active bookshelf; promote any local preview row
                // so restored progress, bookmarks, and notes are never wiped by orphan preview cleanup.
                existing.isPreviewOnly = nil
                if safeTXTDirectory && dto.lastReadAt >= existing.lastReadAt {
                    existing.currentChapterIndex = dto.currentChapterIndex
                    existing.currentCharOffset = dto.currentCharOffset
                    existing.audioResumeSeconds = dto.restoredAudioResumeSeconds
                    existing.audioProgressVersion = 1
                    existing.lastReadAt = dto.lastReadAt
                    let onlineTypes: Set<String> = [BookSourceType.customAPI.rawValue, BookSourceType.legadoSource.rawValue,
                                                    BookSourceType.legadoAudio.rawValue, BookSourceType.legadoManga.rawValue,
                                                    BookSourceType.legadoVideo.rawValue]
                    if onlineTypes.contains(existing.sourceTypeRaw), onlineTypes.contains(dto.sourceTypeRaw),
                       existing.sourceTypeRaw != dto.sourceTypeRaw || existing.sourceIdentifier != dto.sourceIdentifier
                        || existing.bookURL != dto.bookURL || existing.tocURL != dto.tocURL {
                        // Source switched on another device: drop the stale TOC so it re-fetches from the new source.
                        existing.sourceTypeRaw = dto.sourceTypeRaw
                        existing.sourceIdentifier = dto.sourceIdentifier
                        existing.bookURL = dto.bookURL
                        existing.tocURL = dto.tocURL
                        existing.coverRemoteURL = dto.coverRemoteURL
                        existing.totalChapters = dto.totalChapters
                        for chapter in existing.chapters { modelContext.delete(chapter) }
                        existing.chapters.removeAll()
                    }
                    if existing.sourceType == .localTXT, let configuration = dto.txtChapterConfiguration {
                        existing.txtChapterConfigurationData = try JSONEncoder().encode(configuration)
                    }
                }
                existing.isPinned = existing.isPinned || dto.isPinned
                if existing.shelfGroup.isEmpty && !dto.shelfGroup.isEmpty {
                    existing.shelfGroup = dto.shelfGroup
                }
                if existing.readingStatusRaw == nil, let statusRaw = dto.readingStatusRaw {
                    existing.readingStatusRaw = statusRaw
                }
                if existing.fattenTargetChapters == nil, let fatten = dto.fattenTargetChapters {
                    existing.fattenTargetChapters = fatten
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
                    audioResumeSeconds: dto.restoredAudioResumeSeconds,
                    audioProgressVersion: 1,
                    totalChapters: dto.totalChapters,
                    lastReadAt: dto.lastReadAt
                )
                newBook.isPinned = dto.isPinned
                newBook.shelfGroup = dto.shelfGroup
                newBook.readingStatusRaw = dto.readingStatusRaw
                newBook.fattenTargetChapters = dto.fattenTargetChapters
                modelContext.insert(newBook)
                existingBooks.append(newBook)
                targetBook = newBook
                booksAdded += 1
            } else if isNewlyRestoredLocalArchive,
                      let localSourceType = BookSourceType(rawValue: dto.sourceTypeRaw) {
                let newBook = Book(
                    id: dto.id,
                    title: dto.title,
                    author: dto.author,
                    intro: dto.intro,
                    sourceType: localSourceType,
                    sourceIdentifier: dto.sourceIdentifier,
                    bookURL: dto.bookURL,
                    tocURL: dto.tocURL,
                    coverLocalPath: dto.coverLocalPath,
                    coverRemoteURL: dto.coverRemoteURL,
                    currentChapterIndex: dto.currentChapterIndex,
                    currentCharOffset: dto.currentCharOffset,
                    audioResumeSeconds: dto.restoredAudioResumeSeconds,
                    audioProgressVersion: 1,
                    totalChapters: dto.totalChapters,
                    lastReadAt: dto.lastReadAt
                )
                newBook.isPinned = dto.isPinned
                newBook.shelfGroup = dto.shelfGroup
                newBook.readingStatusRaw = dto.readingStatusRaw
                newBook.fattenTargetChapters = dto.fattenTargetChapters
                if let cfg = dto.txtChapterConfiguration {
                    newBook.txtChapterConfigurationData = try? JSONEncoder().encode(cfg)
                }
                modelContext.insert(newBook)
                if let savedChapters = dto.localChapters, !savedChapters.isEmpty {
                    for ch in savedChapters {
                        let chapter = Chapter(
                            index: ch.index,
                            title: ch.title,
                            url: ch.url,
                            byteOffset: ch.byteOffset,
                            byteLength: ch.byteLength,
                            book: newBook
                        )
                        modelContext.insert(chapter)
                    }
                    newBook.totalChapters = savedChapters.count
                }
                existingBooks.append(newBook)
                targetBook = newBook
                booksAdded += 1
                localBooksRestored += 1
            } else {
                // Local TXT/EPUB binary is not in JSON backup; skip creating broken empty shell
                localBooksRequiringImport.append(dto.title)
                continue
            }
            bookIDMapping[dto.id] = targetBook.id

            guard safeTXTDirectory else { continue }
            for bm in dto.bookmarks {
                let duplicate = targetBook.bookmarks.first {
                    if let id = bm.id { return $0.id == id }
                    return $0.chapterIndex == bm.chapterIndex && $0.charOffset == bm.charOffset
                        && $0.excerpt == bm.excerpt && $0.note == bm.note
                }
                if let duplicate {
                    if duplicate.positionKindRaw == nil { duplicate.positionKindRaw = bm.positionKindRaw }
                } else {
                    let record = Bookmark(
                        id: bm.id ?? UUID(),
                        chapterIndex: bm.chapterIndex,
                        chapterTitle: bm.chapterTitle,
                        charOffset: bm.charOffset,
                        excerpt: bm.excerpt,
                        note: bm.note,
                        createdAt: bm.createdAt,
                        book: targetBook,
                        positionKind: bm.positionKindRaw.flatMap(BookmarkPositionKind.init(rawValue:))
                    )
                    modelContext.insert(record)
                    bookmarksAdded += 1
                }
            }
        }

        var sourcesMerged = 0
        var sourcesSkipped = 0
        var sourcesByURL = existingSources.reduce(into: [String: BookSourceRecord]()) { index, source in
            if index[source.sourceURL] == nil { index[source.sourceURL] = source }
        }
        for s in (scope.sourcesAndRules ? payload.bookSources : []) {
            if let existing = sourcesByURL[s.sourceURL] {
                // The portable schema has no source modification timestamp. Preserve local edits.
                if existing.name != s.name || existing.groupName != s.groupName || existing.enabled != s.enabled || existing.rawJSON != s.rawJSON {
                    sourcesSkipped += 1
                }
            } else {
                let record = BookSourceRecord(
                    sourceURL: s.sourceURL,
                    name: s.name,
                    groupName: s.groupName,
                    enabled: s.enabled,
                    rawJSON: s.rawJSON
                )
                modelContext.insert(record)
                sourcesByURL[s.sourceURL] = record
                sourcesMerged += 1
            }
        }

        var rulesMerged = 0
        for r in (scope.sourcesAndRules ? payload.replaceRules : []) {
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
        for note in (scope.notesAndStudy ? payload.notes : []) {
            if blockedTXTBooks.contains(note.bookID) { continue }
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
        for session in (scope.notesAndStudy ? payload.readingSessions : []) {
            if let existing = sessionsByID[session.id] {
                if let bookID = bookIDMapping[session.bookID] { existing.bookID = bookID }
                existing.durationSeconds = max(existing.durationSeconds, session.durationSeconds)
                if existing.activityKindRaw == nil { existing.activityKindRaw = session.activityKindRaw }
                if existing.startedAt == nil { existing.startedAt = session.startedAt }
            } else {
                let record = ReadingSession(id: session.id, bookID: bookIDMapping[session.bookID] ?? session.bookID, bookTitle: session.bookTitle, dayKey: session.dayKey, durationSeconds: max(0, session.durationSeconds), recordedAt: session.recordedAt,
                    startedAt: session.startedAt, activityKind: session.activityKindRaw.flatMap(ReadingActivityKind.init(rawValue:)))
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
        if scope.themes, let themeBackup = payload.themes {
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
                let existingLocal = themeManager.customPacks.first(where: { $0.id == rawPack.id })
                var pack = rawPack
                pack.chrome.backgroundImageFilename = resolveRestoredAsset(rawPack.chrome.backgroundImageFilename)
                    ?? existingLocal?.chrome.backgroundImageFilename
                pack.chrome.darkBackgroundImageFilename = resolveRestoredAsset(rawPack.chrome.darkBackgroundImageFilename)
                    ?? existingLocal?.chrome.darkBackgroundImageFilename
                pack.chrome.settingsCard.backgroundImageFilename = resolveRestoredAsset(rawPack.chrome.settingsCard.backgroundImageFilename)
                    ?? existingLocal?.chrome.settingsCard.backgroundImageFilename
                pack.readerPaper.backgroundImageFilename = resolveRestoredAsset(rawPack.readerPaper.backgroundImageFilename)
                    ?? existingLocal?.readerPaper.backgroundImageFilename
                pack.readerPaper.darkBackgroundImageFilename = resolveRestoredAsset(rawPack.readerPaper.darkBackgroundImageFilename)
                    ?? existingLocal?.readerPaper.darkBackgroundImageFilename
                var icons: [String: ThemeIconOverride] = [:]
                for (slotKey, ov) in rawPack.iconOverrides {
                    var copy = ov
                    copy.imageFilename = resolveRestoredAsset(ov.imageFilename)
                        ?? existingLocal?.iconOverrides[slotKey]?.imageFilename
                    if copy.imageFilename != nil || (copy.symbolName?.isEmpty == false) {
                        icons[slotKey] = copy
                    }
                }
                pack.iconOverrides = icons
                guard themeManager.updatePack(pack, pruneOrphans: false) else {
                    throw themeManager.persistenceFailure
                }
                themesMerged += 1
            }

            if let activeID = themeBackup.activePackID, !activeID.isEmpty,
               themeManager.allPacks.contains(where: { $0.id == activeID }) {
                themeManager.selectPack(activeID)
            }
            if let readerID = themeBackup.readerPackID {
                themeManager.selectReaderPack(readerID)
            }
            if let bindings = themeBackup.bookThemeBindings {
                for (bookKey, packID) in bindings {
                    if let uuid = UUID(uuidString: bookKey) {
                        themeManager.bindTheme(packID, for: bookIDMapping[uuid] ?? uuid)
                    }
                }
            }
        }

        if scope.readerPreferences, let prefs = payload.preferences {
            var didTouchReaderDefaults = false
            if let preload = prefs.chapterPreloadCount {
                defaults.set(ReaderSettingsStore.clampedChapterPreloadCount(preload), forKey: "reader.chapterPreloadCount")
                didTouchReaderDefaults = true
            }
            if let fourPlusOne = prefs.tabBarFourPlusOneEnabled {
                defaults.set(fourPlusOne, forKey: "app.tabBarFourPlusOneEnabled")
                didTouchReaderDefaults = true
            }
            if didTouchReaderDefaults {
                NotificationCenter.default.post(name: ReaderSettingsStore.didRestoreExternalPreferences, object: nil)
            }
            if let ec = prefs.eyeCare {
                eyeCare.scope = EyeCareScope(rawValue: ec.scopeRaw) ?? eyeCare.scope
                eyeCare.colorTemperature = ec.colorTemperature
                eyeCare.tintIntensity = ec.tintIntensity
                eyeCare.eInkContrast = ec.eInkContrast
                eyeCare.eInkHighContrastPaper = ec.eInkHighContrastPaper
                eyeCare.eInkAutoFlashTransition = ec.eInkAutoFlashTransition
                eyeCare.eInkEnabled = ec.eInkEnabled
                eyeCare.isEnabled = ec.isEnabled
            }
            if let anim = prefs.animationBindings {
                launchAnimations.isEnabled = anim.launchEnabled
                if launchAnimations.item(forID: anim.launchActiveID) != nil {
                    launchAnimations.activeAnimationID = anim.launchActiveID
                }
                for (packID, animID) in anim.launchThemeBindings where launchAnimations.item(forID: animID) != nil {
                    launchAnimations.themeBindings[packID] = animID
                }
                if loadingAnimations.item(forID: anim.loadingActiveID) != nil {
                    loadingAnimations.activeAnimationID = anim.loadingActiveID
                }
                if let size = LoadingIndicatorSize(rawValue: anim.loadingIndicatorSizeRaw) {
                    loadingAnimations.indicatorSize = size
                }
                loadingAnimations.customLoadingText = anim.loadingCustomText
                for (packID, animID) in anim.loadingThemeBindings where loadingAnimations.item(forID: animID) != nil {
                    loadingAnimations.themeBindings[packID] = animID
                }
            }
            if let customWidgets = prefs.customJournalWidgets, !customWidgets.isEmpty {
                let existingIDs = Set(journalWidgets.customWidgets.map(\.id))
                let toAdd = customWidgets.filter { !$0.isBuiltInTemplate && !existingIDs.contains($0.id) }
                if !toAdd.isEmpty {
                    journalWidgets.customWidgets.append(contentsOf: toAdd)
                }
            }
            if let entries = prefs.journalBoardEntries, !entries.isEmpty {
                journalWidgets.boardEntries = entries
            }
        }

        if let extended = payload.extendedData {
            ExtendedUserBackupCoordinator.mergeRestore(
                extended,
                into: modelContext,
                bookIDMapping: bookIDMapping,
                scope: scope,
                defaults: defaults
            )
            try modelContext.save()
        }

        return WebDAVRestoreSummary(
            booksUpdated: booksUpdated,
            booksAdded: booksAdded,
            bookmarksAdded: bookmarksAdded,
            sourcesMerged: sourcesMerged,
            sourcesSkipped: sourcesSkipped,
            rulesMerged: rulesMerged,
            themesMerged: themesMerged,
            notesAdded: notesAdded,
            sessionsAdded: sessionsAdded,
            localBooksRequiringImport: localBooksRequiringImport,
            pendingTXTRecoveries: pending.count,
            localBooksRestored: localBooksRestored
        )
    }
}
