import CryptoKit
import Foundation
import SwiftData
import UIKit
import ZIPFoundation

extension LocalBackupSnapshotService {
    // MARK: - Preview & Verified Restore

    /// Decrypts (if needed), runs path-traversal preflight, validates all SHA-256 checksums,
    /// and returns a pre-restore diff preview without mutating any app state.
    func previewRestore(
        from backupURL: URL,
        password: String? = nil,
        fileManager: FileManager = .default
    ) throws -> BackupRestoreDiffPreview {
        let extracted = try extractAndVerify(
            from: backupURL,
            password: password,
            localBookStagingDir: nil,
            fileManager: fileManager
        )
        let full = extracted.fullPayload
        return BackupRestoreDiffPreview(
            fileURL: backupURL,
            manifest: extracted.manifest,
            booksToRestore: extracted.manifest.moduleCounts["books"] ?? full?.books.count ?? extracted.booksPayload.books.count,
            bookmarksToRestore: extracted.manifest.moduleCounts["bookmarks"] ?? extracted.booksPayload.bookmarks.count,
            templatesToRestore: extracted.manifest.moduleCounts["templates"] ?? 0,
            replaceRulesToRestore: extracted.manifest.moduleCounts["replaceRules"] ?? full?.replaceRules.count ?? extracted.replaceRules.count,
            highlightRulesToRestore: extracted.manifest.moduleCounts["highlightRules"] ?? 0,
            bookSourcesToRestore: extracted.manifest.moduleCounts["bookSources"] ?? full?.bookSources.count ?? 0,
            notesToRestore: extracted.manifest.moduleCounts["notes"] ?? full?.notes.count ?? 0,
            readingSessionsToRestore: extracted.manifest.moduleCounts["readingSessions"] ?? full?.readingSessions.count ?? 0,
            themesToRestore: extracted.manifest.moduleCounts["themes"] ?? full?.themes?.customPacks.count ?? 0,
            localBooksToRestore: extracted.manifest.moduleCounts["localBooks"] ?? extracted.localBookIDs.count,
            hasFullPayload: full != nil
        )
    }

    /// Restores a verified snapshot (both v1 lightweight and v2 full scoped backups),
    /// automatically taking a pre-restore safety-point snapshot first when `createSafetyPoint` is `true`.
    func restoreSnapshot(
        from backupURL: URL,
        password: String? = nil,
        modelContext: ModelContext,
        settings: ReaderSettingsStore,
        themeManager: ThemeManager,
        backupsDirectory: URL? = nil,
        localBooksRoot: URL? = nil,
        defaults: UserDefaults = .standard,
        fileManager: FileManager = .default,
        createSafetyPoint: Bool = true
    ) throws -> BackupRestoreSummary {
        let localBookStagingDir = fileManager.temporaryDirectory
            .appendingPathComponent("guanye_restore_books_\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: localBookStagingDir) }

        let extracted = try extractAndVerify(
            from: backupURL,
            password: password,
            localBookStagingDir: localBookStagingDir,
            fileManager: fileManager
        )

        // Mandatory safety-point snapshot before mutating current state (preserve encryption password & protect restore target from rolling prune).
        // Skipped when restoring into a freshly reset recovery container so an empty DB snapshot never prunes user backups.
        let safetyURL: URL?
        if createSafetyPoint {
            safetyURL = try createSnapshot(
                label: "safety_point",
                password: password,
                modelContext: modelContext,
                settings: settings,
                themeManager: themeManager,
                backupsDirectory: backupsDirectory,
                excludingFromPrune: backupURL,
                fileManager: fileManager
            )
        } else {
            safetyURL = nil
        }

        let effectiveScope = extracted.manifest.includedScope ?? .all
        var restoredBooks = 0
        var restoredBookmarks = 0
        var restoredRules = 0
        var restoredBookSources = 0
        var restoredNotes = 0
        var restoredSessions = 0
        var restoredThemes = 0
        var restoredLocalBooks = 0
        var localBooksRequiringImport: [String] = []

        // 0. Restore sandboxed local book archives first so WebDAVSyncService.mergeRestore sees them on disk.
        var restoredLocalBookIDs = Set<UUID>()
        if effectiveScope.localBooks, !extracted.stagedLocalBookZips.isEmpty {
            for (bookID, zipURL) in extracted.stagedLocalBookZips {
                let destDir: URL
                if let localBooksRoot {
                    destDir = WebDAVSyncService.localBookDirectory(for: bookID, root: localBooksRoot)
                    try fileManager.createDirectory(at: destDir, withIntermediateDirectories: true)
                } else {
                    destDir = try LocalFileStorage.bookDirectory(for: bookID)
                }
                guard WebDAVSyncService.directorySizeBytes(at: destDir) == 0 else { continue }
                let bookArchive = try Archive(url: zipURL, accessMode: .read)
                try LocalArchiveSafety.preflight(bookArchive, destination: destDir)
                try LocalArchiveSafety.extract(bookArchive, to: destDir)
                restoredLocalBookIDs.insert(bookID)
            }
            restoredLocalBooks = restoredLocalBookIDs.count
        }

        if let fullPayload = extracted.fullPayload {
            let webdavSummary = try WebDAVSyncService.mergeRestore(
                fullPayload,
                into: modelContext,
                themeManager: themeManager,
                defaults: defaults,
                restoredLocalBookIDs: restoredLocalBookIDs,
                scope: effectiveScope
            )
            restoredBooks = webdavSummary.booksUpdated + webdavSummary.booksAdded
            restoredBookmarks = webdavSummary.bookmarksAdded
            restoredRules = webdavSummary.rulesMerged
            restoredBookSources = webdavSummary.sourcesMerged
            restoredNotes = webdavSummary.notesAdded
            restoredSessions = webdavSummary.sessionsAdded
            restoredThemes = webdavSummary.themesMerged
            restoredLocalBooks = max(restoredLocalBooks, webdavSummary.localBooksRestored)
            localBooksRequiringImport = webdavSummary.localBooksRequiringImport
        } else {
            // Legacy v1 restore path
            let existingBooks = (try? modelContext.fetch(FetchDescriptor<Book>())) ?? []
            let booksByID = Dictionary(uniqueKeysWithValues: existingBooks.map { ($0.id, $0) })
            for rec in extracted.booksPayload.books {
                if let book = booksByID[rec.id] {
                    book.currentChapterIndex = rec.currentChapterIndex
                    book.currentCharOffset = rec.currentCharOffset
                    book.audioResumeSeconds = rec.audioResumeSeconds
                    book.readingStatusRaw = rec.readingStatusRaw
                    book.shelfGroup = rec.shelfGroup
                    book.isPinned = rec.isPinned
                    book.fattenTargetChapters = rec.fattenTargetChapters
                    book.lastReadAt = rec.lastReadAt
                    restoredBooks += 1
                }
            }

            let existingBookmarks = (try? modelContext.fetch(FetchDescriptor<Bookmark>())) ?? []
            let existingBookmarkIDs = Set(existingBookmarks.map(\.id))
            for bm in extracted.booksPayload.bookmarks where !existingBookmarkIDs.contains(bm.id) {
                if let book = booksByID[bm.bookID] {
                    modelContext.insert(Bookmark(
                        id: bm.id,
                        chapterIndex: bm.chapterIndex,
                        chapterTitle: bm.chapterTitle,
                        charOffset: bm.charOffset,
                        excerpt: bm.excerpt,
                        note: bm.note,
                        createdAt: bm.createdAt,
                        book: book
                    ))
                    restoredBookmarks += 1
                }
            }

            let existingRules = (try? modelContext.fetch(FetchDescriptor<ReplaceRule>())) ?? []
            let existingRuleIDs = Set(existingRules.map(\.id))
            for rule in extracted.replaceRules where !existingRuleIDs.contains(rule.id) {
                modelContext.insert(ReplaceRule(
                    id: rule.id,
                    name: rule.name,
                    pattern: rule.pattern,
                    replacement: rule.replacement,
                    isRegex: rule.isRegex,
                    isEnabled: rule.isEnabled,
                    scope: rule.scope
                ))
                restoredRules += 1
            }

            try modelContext.save()
        }

        if extracted.fullPayload == nil {
            // Legacy v1 auxiliary side-table restore (v2 snapshots merge these non-destructively inside WebDAVSyncService.mergeRestore)
            if effectiveScope.notesAndStudy, !extracted.booksPayload.reviewMeta.isEmpty {
                var mergedReviews = BookReviewMetaStore.shared.entries
                for (id, meta) in extracted.booksPayload.reviewMeta where mergedReviews[id] == nil {
                    mergedReviews[id] = meta
                }
                BookReviewMetaStore.shared.replaceAll(mergedReviews)
            }
            if effectiveScope.notesAndStudy, let codexData = extracted.codexData,
               let decoded = try? JSONDecoder().decode([WorldbuildingEntry].self, from: codexData), !decoded.isEmpty {
                WorldbuildingCodexStore.shared.mergeFromBackup(decoded)
            }
            if effectiveScope.sourcesAndRules, let highlightData = extracted.highlightData,
               let decoded = try? JSONDecoder().decode([HighlightRule].self, from: highlightData), !decoded.isEmpty {
                var merged = HighlightRuleStore.shared.rules
                for rule in decoded where !merged.contains(where: { $0.id == rule.id || ($0.pattern == rule.pattern && $0.name == rule.name) }) {
                    merged.append(rule)
                }
                HighlightRuleStore.shared.rules = merged
            }
            if effectiveScope.customTemplates, let templatesData = extracted.templatesData {
                let tplDecoder = JSONDecoder()
                tplDecoder.dateDecodingStrategy = .iso8601
                if let templates = try? tplDecoder.decode([BookDetailTemplate].self, from: templatesData),
                   !templates.isEmpty {
                    let existingIDs = Set(BookDetailTemplateStore.shared.userTemplates.map(\.id))
                    for tpl in templates where !existingIDs.contains(tpl.id) {
                        BookDetailTemplateStore.shared.importRestoredTemplate(tpl)
                    }
                }
            }
            if effectiveScope.booksAndProgress,
               let privateData = extracted.privateShelfData,
               let idStrings = try? JSONDecoder().decode([String].self, from: privateData) {
                for raw in idStrings {
                    if let uuid = UUID(uuidString: raw) {
                        PrivateBookshelfStore.shared.hide(uuid)
                    }
                }
            }
            if effectiveScope.notesAndStudy, let dwellData = extracted.chapterDwellData {
                ChapterDwellHeatStore.shared.restoreFromBackupData(dwellData)
            }
            if effectiveScope.notesAndStudy, let studyNotesData = extracted.studyNotesBundleData {
                ChapterStudyNotesStore.shared.restoreFromBackupBundleData(studyNotesData)
            }
            if effectiveScope.notesAndStudy, let aiBundleData = extracted.aiCompanionBundleData {
                Self.restoreAICompanionBundleData(aiBundleData)
            }
            if effectiveScope.readerPreferences, let s = extracted.readerSettings {
                settings.fontSize = s.fontSize
                settings.lineSpacing = s.lineSpacing
                settings.paragraphSpacing = s.paragraphSpacing
                settings.verticalWritingEnabled = s.verticalWritingEnabled
                settings.verticalWritingStandardTapDirection = s.verticalWritingStandardTapDirection
                settings.chapterPreloadCount = s.chapterPreloadCount
                if let layout = BookshelfLayoutMode(rawValue: s.shelfLayoutModeRaw) {
                    settings.shelfLayoutMode = layout
                }
            }
        }
        if effectiveScope.readerPreferences, let featurePrefsData = extracted.featurePrefsData {
            Self.restoreFeaturePrefsData(featurePrefsData, defaults: defaults)
        }
        if effectiveScope.readerPreferences, let ttsConfigData = extracted.ttsConfigData {
            Self.restoreNonSecretTTSConfigData(ttsConfigData, defaults: defaults)
        }

        lastStatusMessage = createSafetyPoint
            ? "已恢复本地备份（已自动留存安全点）"
            : "已恢复本地备份"
        return BackupRestoreSummary(
            safetyPointURL: safetyURL,
            restoredBooksCount: restoredBooks,
            restoredBookmarksCount: restoredBookmarks,
            restoredReplaceRulesCount: restoredRules,
            restoredBookSourcesCount: restoredBookSources,
            restoredNotesCount: restoredNotes,
            restoredSessionsCount: restoredSessions,
            restoredThemesCount: restoredThemes,
            restoredLocalBooksCount: restoredLocalBooks,
            localBooksRequiringImport: localBooksRequiringImport
        )
    }

    private struct ExtractedSnapshot {
        let manifest: BackupSnapshotManifest
        let fullPayload: NovelReaderBackupPayload?
        let booksPayload: BackupBooksProgressPayload
        let replaceRules: [BackupReplaceRuleRecord]
        let readerSettings: BackupReaderSettingsPayload?
        let codexData: Data?
        let highlightData: Data?
        let templatesData: Data?
        let privateShelfData: Data?
        let chapterDwellData: Data?
        let studyNotesBundleData: Data?
        let featurePrefsData: Data?
        let aiCompanionBundleData: Data?
        let ttsConfigData: Data?
        let localBookIDs: [UUID]
        let stagedLocalBookZips: [UUID: URL]
    }

    private struct NonSecretTTSConfigBackup: Codable {
        var activeEngineRaw: String? = nil
        var edgeVoiceID: String? = nil
        var openAIBaseURL: String? = nil
        var openAIModel: String? = nil
        var openAIVoice: String? = nil
        var openAIResponseFormat: String? = nil
        var autoFallback: Bool? = nil
        var dualVoiceEnabled: Bool? = nil
        var systemDialogueVoiceID: String? = nil
        var edgeDialogueVoiceID: String? = nil
        var openAIDialogueVoice: String? = nil
        var dialogueRateScale: Double? = nil
        var selectedCustomHTTPProfileID: String? = nil
        var activeCustomHTTP: CustomHTTPTTSConfig? = nil
        var savedCustomHTTPProfiles: [CustomHTTPTTSConfig] = []
    }

    static func exportNonSecretTTSConfigData(defaults: UserDefaults) -> Data {
        func sanitized(_ cfg: CustomHTTPTTSConfig) -> CustomHTTPTTSConfig {
            var copy = cfg
            copy.headersJSON = "" // Never write API keys / auth headers into backup files
            return copy
        }
        let activeCustom: CustomHTTPTTSConfig? = defaults.data(forKey: "tts.engine.customHTTP")
            .flatMap { try? JSONDecoder().decode(CustomHTTPTTSConfig.self, from: $0) }
            .map(sanitized)
        let savedProfiles: [CustomHTTPTTSConfig] = defaults.data(forKey: "tts.engine.customHTTP.profiles")
            .flatMap { try? JSONDecoder().decode([CustomHTTPTTSConfig].self, from: $0) }?
            .map(sanitized) ?? []

        let blob = NonSecretTTSConfigBackup(
            activeEngineRaw: defaults.string(forKey: "tts.engine.active"),
            edgeVoiceID: defaults.string(forKey: "tts.engine.edgeVoiceID"),
            openAIBaseURL: defaults.string(forKey: "tts.engine.openai.baseURL"),
            openAIModel: defaults.string(forKey: "tts.engine.openai.model"),
            openAIVoice: defaults.string(forKey: "tts.engine.openai.voice"),
            openAIResponseFormat: defaults.string(forKey: "tts.engine.openai.format"),
            autoFallback: defaults.object(forKey: "tts.engine.autoFallback") as? Bool,
            dualVoiceEnabled: defaults.object(forKey: "tts.engine.dualVoice.enabled") as? Bool,
            systemDialogueVoiceID: defaults.string(forKey: "tts.engine.dualVoice.systemVoiceID"),
            edgeDialogueVoiceID: defaults.string(forKey: "tts.engine.dualVoice.edgeVoiceID"),
            openAIDialogueVoice: defaults.string(forKey: "tts.engine.dualVoice.openAIVoice"),
            dialogueRateScale: defaults.object(forKey: "tts.engine.dualVoice.rateScale") as? Double,
            selectedCustomHTTPProfileID: defaults.string(forKey: "tts.engine.customHTTP.selectedID"),
            activeCustomHTTP: activeCustom,
            savedCustomHTTPProfiles: savedProfiles
        )
        return (try? JSONEncoder().encode(blob)) ?? Data("{}".utf8)
    }

    private static func restoreNonSecretTTSConfigData(_ data: Data, defaults: UserDefaults) {
        guard let blob = try? JSONDecoder().decode(NonSecretTTSConfigBackup.self, from: data) else { return }
        if let v = blob.activeEngineRaw { defaults.set(v, forKey: "tts.engine.active") }
        if let v = blob.edgeVoiceID { defaults.set(v, forKey: "tts.engine.edgeVoiceID") }
        if let v = blob.openAIBaseURL { defaults.set(v, forKey: "tts.engine.openai.baseURL") }
        if let v = blob.openAIModel { defaults.set(v, forKey: "tts.engine.openai.model") }
        if let v = blob.openAIVoice { defaults.set(v, forKey: "tts.engine.openai.voice") }
        if let v = blob.openAIResponseFormat { defaults.set(v, forKey: "tts.engine.openai.format") }
        if let v = blob.autoFallback { defaults.set(v, forKey: "tts.engine.autoFallback") }
        if let v = blob.dualVoiceEnabled { defaults.set(v, forKey: "tts.engine.dualVoice.enabled") }
        if let v = blob.systemDialogueVoiceID { defaults.set(v, forKey: "tts.engine.dualVoice.systemVoiceID") }
        if let v = blob.edgeDialogueVoiceID { defaults.set(v, forKey: "tts.engine.dualVoice.edgeVoiceID") }
        if let v = blob.openAIDialogueVoice { defaults.set(v, forKey: "tts.engine.dualVoice.openAIVoice") }
        if let v = blob.dialogueRateScale { defaults.set(v, forKey: "tts.engine.dualVoice.rateScale") }
        if let v = blob.selectedCustomHTTPProfileID { defaults.set(v, forKey: "tts.engine.customHTTP.selectedID") }
        if var active = blob.activeCustomHTTP {
            active.headersJSON = ""
            if let encoded = try? JSONEncoder().encode(active) {
                defaults.set(encoded, forKey: "tts.engine.customHTTP")
            }
        }
        if !blob.savedCustomHTTPProfiles.isEmpty {
            var existing: [CustomHTTPTTSConfig] = defaults.data(forKey: "tts.engine.customHTTP.profiles")
                .flatMap { try? JSONDecoder().decode([CustomHTTPTTSConfig].self, from: $0) } ?? []
            let existingIDs = Set(existing.map(\.id))
            for var profile in blob.savedCustomHTTPProfiles where !existingIDs.contains(profile.id) {
                profile.headersJSON = ""
                existing.append(profile)
            }
            if let encoded = try? JSONEncoder().encode(existing) {
                defaults.set(encoded, forKey: "tts.engine.customHTTP.profiles")
            }
        }
    }

    private struct AICompanionSnapshotBundle: Codable {
        var memories: [AICompanionBookMemory] = []
        var foreshadowingClues: [ForeshadowingClue] = []
        var characterAvatarsBase64: [String: String] = [:]
        var characterAvatarGlobalStyleRaw: String? = nil
        var characterAvatarBookStyles: [String: String] = [:]
        var mascot: AIMascotBackupDTO? = nil
    }

    static func exportAICompanionBundleData() -> Data {
        let bundle = AICompanionSnapshotBundle(
            memories: AICompanionMemoryStore.shared.exportAllMemories(),
            foreshadowingClues: ForeshadowingStore.shared.clues,
            characterAvatarsBase64: CharacterAvatarStore.shared.exportAvatarsBase64(),
            characterAvatarGlobalStyleRaw: CharacterAvatarStore.shared.globalStyle.rawValue,
            characterAvatarBookStyles: CharacterAvatarStore.shared.bookStyleOverrides,
            mascot: AICompanionMascotStore.shared.exportBackupSnapshot()
        )
        return (try? JSONEncoder().encode(bundle)) ?? Data("{}".utf8)
    }

    private static func restoreAICompanionBundleData(_ data: Data) {
        guard let bundle = try? JSONDecoder().decode(AICompanionSnapshotBundle.self, from: data) else { return }
        AICompanionMemoryStore.shared.mergeFromBackup(bundle.memories)
        ForeshadowingStore.shared.mergeFromBackup(bundle.foreshadowingClues)
        CharacterAvatarStore.shared.mergeAvatarsFromBackup(
            bundle.characterAvatarsBase64,
            bookStyleOverrides: bundle.characterAvatarBookStyles,
            globalStyleRaw: bundle.characterAvatarGlobalStyleRaw
        )
        if let mascot = bundle.mascot {
            AICompanionMascotStore.shared.restoreFromBackup(mascot)
        }
    }

    private struct FeaturePrefsBackupBlob: Codable {
        var dataBlobsBase64: [String: String] = [:]
        var stringValues: [String: String] = [:]
        var boolValues: [String: Bool] = [:]
        var intValues: [String: Int] = [:]
        var doubleValues: [String: Double] = [:]
    }

    static func exportFeaturePrefsData(defaults: UserDefaults) -> Data {
        var blob = FeaturePrefsBackupBlob()
        let dataKeys = [
            "discover.tasteProfile.config.v1",
            "theme.autoRules.v1"
        ]
        for key in dataKeys {
            if let raw = defaults.data(forKey: key) {
                blob.dataBlobsBase64[key] = raw.base64EncodedString()
            }
        }
        let stringKeys = [
            "tts.shadowing.mode.v1",
            "manga.enhancer.filterMode.v1"
        ]
        for key in stringKeys {
            if let val = defaults.string(forKey: key) {
                blob.stringValues[key] = val
            }
        }
        let boolKeys = [
            "reader.autoSilentSourceFailover",
            "audio.smartSpeed.enabled.v1",
            "manga.enhancer.preserveCoverSingle.v1",
            "theme.autoRules.enabled.v1",
            "reader.recap.enabled.v1"
        ]
        for key in boolKeys where defaults.object(forKey: key) != nil {
            blob.boolValues[key] = defaults.bool(forKey: key)
        }
        let intKeys = [
            "tts.shadowing.repeatCount.v1",
            "reader.recap.thresholdDays.v1",
            "bookshelf.dailyDigest.maxPerBook.v1"
        ]
        for key in intKeys where defaults.object(forKey: key) != nil {
            blob.intValues[key] = defaults.integer(forKey: key)
        }
        let doubleKeys = [
            "tts.shadowing.pauseFactor.v1"
        ]
        for key in doubleKeys where defaults.object(forKey: key) != nil {
            blob.doubleValues[key] = defaults.double(forKey: key)
        }
        return (try? JSONEncoder().encode(blob)) ?? Data("{}".utf8)
    }

    private static let allowedFeaturePrefDataKeys: Set<String> = [
        "discover.tasteProfile.config.v1",
        "theme.autoRules.v1"
    ]
    private static let allowedFeaturePrefStringKeys: Set<String> = [
        "tts.shadowing.mode.v1",
        "manga.enhancer.filterMode.v1"
    ]
    private static let allowedFeaturePrefBoolKeys: Set<String> = [
        "reader.autoSilentSourceFailover",
        "audio.smartSpeed.enabled.v1",
        "manga.enhancer.preserveCoverSingle.v1",
        "theme.autoRules.enabled.v1",
        "reader.recap.enabled.v1"
    ]
    private static let allowedFeaturePrefIntKeys: Set<String> = [
        "tts.shadowing.repeatCount.v1",
        "reader.recap.thresholdDays.v1",
        "bookshelf.dailyDigest.maxPerBook.v1"
    ]
    private static let allowedFeaturePrefDoubleKeys: Set<String> = [
        "tts.shadowing.pauseFactor.v1"
    ]

    private static func restoreFeaturePrefsData(_ data: Data, defaults: UserDefaults) {
        guard let blob = try? JSONDecoder().decode(FeaturePrefsBackupBlob.self, from: data) else { return }
        for (key, b64) in blob.dataBlobsBase64 where allowedFeaturePrefDataKeys.contains(key) {
            if let raw = Data(base64Encoded: b64) {
                defaults.set(raw, forKey: key)
            }
        }
        for (key, val) in blob.stringValues where allowedFeaturePrefStringKeys.contains(key) {
            defaults.set(val, forKey: key)
        }
        for (key, val) in blob.boolValues where allowedFeaturePrefBoolKeys.contains(key) {
            defaults.set(val, forKey: key)
        }
        for (key, val) in blob.intValues where allowedFeaturePrefIntKeys.contains(key) {
            defaults.set(val, forKey: key)
        }
        for (key, val) in blob.doubleValues where allowedFeaturePrefDoubleKeys.contains(key) {
            defaults.set(val, forKey: key)
        }
    }

    private func extractAndVerify(
        from backupURL: URL,
        password: String?,
        localBookStagingDir: URL?,
        fileManager: FileManager
    ) throws -> ExtractedSnapshot {
        let tempDir = fileManager.temporaryDirectory
            .appendingPathComponent("guanye_restore_\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: tempDir) }

        let head = Self.readHeaderBytes(from: backupURL, maxCount: LocalBackupCrypto.magicHeader.count + 20)
        let archiveSourceURL: URL
        if LocalBackupCrypto.isEncryptedEnvelope(head) {
            let tempZip = tempDir.appendingPathComponent("payload.zip")
            try LocalBackupCrypto.decryptFile(at: backupURL, to: tempZip, password: password ?? "")
            archiveSourceURL = tempZip
        } else {
            archiveSourceURL = backupURL
        }

        let extractDir = tempDir.appendingPathComponent("extracted", isDirectory: true)
        let archive: Archive
        do {
            archive = try Archive(url: archiveSourceURL, accessMode: .read)
        } catch {
            throw LocalBackupError.invalidArchive("无法读取 ZIP 归档")
        }

        // Strict path-traversal & zip-bomb preflight
        try LocalArchiveSafety.preflight(archive, destination: extractDir)
        try LocalArchiveSafety.extract(archive, to: extractDir)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let manifestURL = extractDir.appendingPathComponent("manifest.json")
        guard let manifestData = try? Data(contentsOf: manifestURL),
              let manifest = try? decoder.decode(BackupSnapshotManifest.self, from: manifestData) else {
            throw LocalBackupError.invalidArchive("缺少或损坏的 manifest.json")
        }
        guard (1...BackupSnapshotManifest.currentSchemaVersion).contains(manifest.schemaVersion) else {
            throw LocalBackupError.invalidArchive("不支持备份版本 v\(manifest.schemaVersion)，请更新应用后再恢复")
        }

        // Enforce converse manifest integrity so an empty `sha256Checksums` cannot bypass payload verification
        guard manifest.sha256Checksums["books_progress.json"] != nil else {
            throw LocalBackupError.invalidArchive("校验清单缺少 books_progress.json 摘要")
        }
        let fullPayloadURL = extractDir.appendingPathComponent("full_payload.json")
        let hasFullPayloadFile = fileManager.fileExists(atPath: fullPayloadURL.path)
        if hasFullPayloadFile && manifest.sha256Checksums["full_payload.json"] == nil {
            throw LocalBackupError.invalidArchive("校验清单缺少 full_payload.json 摘要")
        }

        // Verify SHA-256 checksum for every file recorded in manifest
        for (relPath, expectedHex) in manifest.sha256Checksums {
            guard let targetURL = ShareInboxPathSafety.validatedFileURL(
                baseDirectory: extractDir,
                relativePath: relPath
            ),
            let fileData = try? Data(contentsOf: targetURL, options: [.mappedIfSafe]) else {
                throw LocalBackupError.invalidArchive("校验清单路径无效：\(relPath)")
            }
            let actualHex = LocalBackupCrypto.sha256Hex(of: fileData)
            guard actualHex == expectedHex else {
                throw LocalBackupError.checksumMismatch(relPath)
            }
        }

        let fullPayload: NovelReaderBackupPayload?
        if hasFullPayloadFile {
            let fullData = try Data(contentsOf: fullPayloadURL)
            fullPayload = try decoder.decode(NovelReaderBackupPayload.self, from: fullData)
        } else {
            fullPayload = nil
        }

        let booksURL = extractDir.appendingPathComponent("books_progress.json")
        let booksData = try Data(contentsOf: booksURL)
        let booksPayload = try decoder.decode(BackupBooksProgressPayload.self, from: booksData)

        let replaceURL = extractDir.appendingPathComponent("replace_rules.json")
        let replaceRules = (try? Data(contentsOf: replaceURL))
            .flatMap { try? decoder.decode([BackupReplaceRuleRecord].self, from: $0) } ?? []

        let settingsURL = extractDir.appendingPathComponent("reader_settings.json")
        let readerSettings = (try? Data(contentsOf: settingsURL))
            .flatMap { try? decoder.decode(BackupReaderSettingsPayload.self, from: $0) }

        let codexData = try? Data(contentsOf: extractDir.appendingPathComponent("worldbuilding_codex.json"))
        let highlightData = try? Data(contentsOf: extractDir.appendingPathComponent("highlight_rules.json"))
        let templatesData = try? Data(contentsOf: extractDir.appendingPathComponent("book_detail_templates.json"))
        let privateShelfData = try? Data(contentsOf: extractDir.appendingPathComponent("private_bookshelf.json"))
        let chapterDwellData = try? Data(contentsOf: extractDir.appendingPathComponent("chapter_dwell.json"))
        let studyNotesBundleData = try? Data(contentsOf: extractDir.appendingPathComponent("study_notes_bundle.json"))
        let featurePrefsData = try? Data(contentsOf: extractDir.appendingPathComponent("feature_prefs.json"))
        let aiCompanionBundleData = try? Data(contentsOf: extractDir.appendingPathComponent("ai_companion_bundle.json"))
        let ttsConfigData = try? Data(contentsOf: extractDir.appendingPathComponent("tts_config.json"))

        var localBookIDs: [UUID] = []
        var stagedLocalBookZips: [UUID: URL] = [:]
        let localBooksDir = extractDir.appendingPathComponent("local_books", isDirectory: true)
        if let entries = try? fileManager.contentsOfDirectory(at: localBooksDir, includingPropertiesForKeys: nil) {
            if let localBookStagingDir, !entries.isEmpty {
                try fileManager.createDirectory(at: localBookStagingDir, withIntermediateDirectories: true)
            }
            for url in entries where url.pathExtension.lowercased() == "zip" {
                guard manifest.sha256Checksums["local_books/\(url.lastPathComponent)"] != nil else {
                    throw LocalBackupError.invalidArchive("校验清单缺少 local_books/\(url.lastPathComponent) 摘要")
                }
                let stem = url.deletingPathExtension().lastPathComponent
                guard let bookID = UUID(uuidString: stem) else { continue }
                localBookIDs.append(bookID)
                if let localBookStagingDir {
                    let staged = localBookStagingDir.appendingPathComponent(url.lastPathComponent)
                    try fileManager.copyItem(at: url, to: staged)
                    stagedLocalBookZips[bookID] = staged
                }
            }
        }

        return ExtractedSnapshot(
            manifest: manifest,
            fullPayload: fullPayload,
            booksPayload: booksPayload,
            replaceRules: replaceRules,
            readerSettings: readerSettings,
            codexData: codexData,
            highlightData: highlightData,
            templatesData: templatesData,
            privateShelfData: privateShelfData,
            chapterDwellData: chapterDwellData,
            studyNotesBundleData: studyNotesBundleData,
            featurePrefsData: featurePrefsData,
            aiCompanionBundleData: aiCompanionBundleData,
            ttsConfigData: ttsConfigData,
            localBookIDs: localBookIDs,
            stagedLocalBookZips: stagedLocalBookZips
        )
    }
}
