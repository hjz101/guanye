import Foundation
import SwiftData

// MARK: - Full User Preferences & Feature Stores Backup DTOs

struct ReaderSettingsBackupDTO: Codable, Sendable, Equatable {
    var appSkinRaw: String?
    var themeRaw: String?
    var customBackgroundHex: String?
    var customTextHex: String?
    var pageTurnModeRaw: String?
    var fontFamilyRaw: String?
    var customFontPostScriptName: String?
    var fontSize: Double?
    var lineSpacing: Double?
    var paragraphSpacing: Double?
    var topMargin: Double?
    var bottomMargin: Double?
    var leftMargin: Double?
    var rightMargin: Double?
    var letterSpacing: Double?
    var firstLineIndentEnabled: Bool?
    var textAlignmentRaw: String?
    var chineseScriptModeRaw: String?
    var shelfLayoutModeRaw: String?
    var shelfProgressStyleRaw: String?
    var shelfShowcaseFullscreen: Bool?
    var shelfSortOrderRaw: String?
    var shelfPrecacheLatestChapter: Bool?
    var volumeKeyPagingEnabled: Bool?
    var keepScreenAwake: Bool?
    var brightnessGestureEnabled: Bool?
    var swipeUpToExitEnabled: Bool? = nil
    var autoPageIntervalSeconds: Double?
    var pageTurnSpeedScale: Double?
    var pageTurnResponsiveness: Double?
    var pageTurnAnimationIntensity: Double?
    var showInlineComments: Bool?
    var tapPagingLayoutRaw: String?
    var mangaReadingModeRaw: String?
    var mangaDoublePageEnabled: Bool?
    var tapZonesData: Data?
    var showFooterTimeAndBattery: Bool?
    var hideStatusBarWhileReading: Bool?
    var followThemePaperColors: Bool?
    var applyThemeTypographyOnSwitch: Bool?
    var discoverSourceOrder: [String]?
    var discoverRefreshIntervalRaw: Int?
    var bookProfilesData: Data?
    var landscapeDualColumnEnabled: Bool?
    var verticalWritingEnabled: Bool?
    var verticalWritingStandardTapDirection: Bool?
    var autoSilentSourceFailover: Bool?
    var globalFontPresetRaw: String? = nil
    var globalCustomFontPostScriptName: String? = nil
    var hiddenOptionalTabs: [String]? = nil
}

struct ContextualTypesettingBackupDTO: Codable, Sendable, Equatable {
    var overrideTheme: Bool
    var dialogueStyleRaw: String
    var dialogueBubbleStripQuotes: Bool
    var dialogueColorHex: String?
    var immersiveEffects: ImmersiveReadingEffectsConfig
}

struct WebNovelSmartFormatBackupDTO: Codable, Sendable, Equatable {
    var isEnabled: Bool
    var stripAuthorPS: Bool
    var stripSiteWatermarks: Bool
    var cleanEntitiesAndInvisible: Bool
    var splitDialogue: Bool
    var normalizePunctuation: Bool
    var normalizeQuotesAndDashes: Bool
}

struct SceneAutomationBackupDTO: Codable, Sendable, Equatable {
    var isEnabled: Bool
    var dayStartHour: Int
    var nightStartHour: Int
    var dayThemePackID: String
    var nightThemePackID: String
    var dayReaderThemeRaw: String
    var nightReaderThemeRaw: String
    var dayShelfLayoutRaw: String
    var nightShelfLayoutRaw: String
    var dayShelfFullscreen: Bool
    var nightShelfFullscreen: Bool
}

struct BookCharacterBackupDTO: Codable, Sendable, Equatable {
    let id: UUID
    let bookID: UUID
    let bookTitle: String
    let firstSeenChapterIndex: Int
    let lastSeenChapterIndex: Int
    let name: String
    let summary: String
    let aliases: String
    let updatedAt: Date
    var historyJSON: String? = nil
}

struct TTSExtendedBackupDTO: Codable, Sendable, Equatable {
    var multiCharacterEnabled: Bool
    var emotionModulationEnabled: Bool
    var bookCastMap: [String: [String: String]]
    var skipAuthorNotesEnabled: Bool
    var sceneAmbienceAutoEnabled: Bool
    var pronunciation: TTSPronunciationBackupDTO? = nil
}

struct ThemeStoreSourcesBackupDTO: Codable, Sendable, Equatable {
    var customSources: [ThemeStoreSource]
    var activeSourceID: String
}

/// Comprehensive non-secret user state synced alongside core bookshelf/notes/sources/themes.
/// Every property is optional so legacy WebDAV snapshots decode cleanly.
struct ExtendedUserBackupDTO: Codable, Sendable {
    var readerSettings: ReaderSettingsBackupDTO? = nil
    var contextualTypesetting: ContextualTypesettingBackupDTO? = nil
    var webNovelSmartFormat: WebNovelSmartFormatBackupDTO? = nil
    var highlightRules: [HighlightRule]? = nil
    var bookDetailTemplates: [BookDetailTemplate]? = nil
    var monthlyReportTemplates: [MonthlyReportHTMLTemplate]? = nil
    var monthlyReportPreferences: MonthlyReportPreferences? = nil
    var sourceSubscriptions: [BookSourceSubscription]? = nil
    var tasteProfile: TasteProfileConfig? = nil
    var bookCollections: [BookCollectionItem]? = nil
    var crossMediaLinks: [CrossMediaLink]? = nil
    var privateBookIDs: [UUID]? = nil
    var vocabularyEntries: [VocabularyEntry]? = nil
    var characterEntries: [BookCharacterBackupDTO]? = nil
    var foreshadowingClues: [ForeshadowingClue]? = nil
    var worldbuildingEntries: [WorldbuildingEntry]? = nil
    var chapterStudyNotesData: Data? = nil
    var chapterDwellHeatData: Data? = nil
    var bookReviewMeta: [String: BookReviewMeta]? = nil
    var sceneAutomation: SceneAutomationBackupDTO? = nil
    var themeAutoRulesEnabled: Bool? = nil
    var themeAutoRules: [ThemeAutoRule]? = nil
    var aiCompanionMemories: [AICompanionBookMemory]? = nil
    var characterAvatarsBase64: [String: String]? = nil
    var characterAvatarGlobalStyleRaw: String? = nil
    var characterAvatarBookStyles: [String: String]? = nil
    var aiMascotBackup: AIMascotBackupDTO? = nil
    var ttsExtended: TTSExtendedBackupDTO? = nil
    var themeStoreSources: ThemeStoreSourcesBackupDTO? = nil
}

// MARK: - Export & Non-Destructive Merge Coordinator

@MainActor
enum ExtendedUserBackupCoordinator {

    static func export(
        from modelContext: ModelContext,
        scope: WebDAVBackupScope = .all,
        defaults: UserDefaults = .standard,
        contextualTypesetting: ContextualTypesettingStore = .shared,
        smartFormat: WebNovelSmartFormatStore = .shared,
        highlightRules: HighlightRuleStore = .shared,
        bookDetailTemplates: BookDetailTemplateStore = .shared,
        monthlyReports: MonthlyReportTemplateStore = .shared,
        sourceSubscriptions: BookSourceSubscriptionStore = .shared,
        tasteProfile: TasteProfileStore = .shared,
        bookCollections: BookCollectionStore = .shared,
        crossMediaLinks: CrossMediaLinkStore = .shared,
        privateShelf: PrivateBookshelfStore = .shared,
        vocabulary: VocabularyStore = .shared,
        foreshadowing: ForeshadowingStore = .shared,
        worldbuilding: WorldbuildingCodexStore = .shared,
        studyNotes: ChapterStudyNotesStore = .shared,
        dwellHeat: ChapterDwellHeatStore = .shared,
        reviewMeta: BookReviewMetaStore = .shared,
        sceneAutomation: SceneAutomationStore = .shared,
        themeAutoRules: ThemeAutoRuleStore = .shared,
        ttsCastStore: TTSMultiCharacterCastStore = .shared,
        ttsPronunciationStore: TTSPronunciationStore = .shared,
        readingEnhancement: ReadingEnhancementStore = .shared,
        themeStoreClient: ThemeStoreClient = .shared
    ) -> ExtendedUserBackupDTO {
        let characterDTOs: [BookCharacterBackupDTO]
        if scope.notesAndStudy,
           modelContext.container.schema.entities.contains(where: { $0.name == "BookCharacterEntry" }),
           let rows = try? modelContext.fetch(FetchDescriptor<BookCharacterEntry>()) {
            characterDTOs = rows.map {
                BookCharacterBackupDTO(
                    id: $0.id,
                    bookID: $0.bookID,
                    bookTitle: $0.bookTitle,
                    firstSeenChapterIndex: $0.firstSeenChapterIndex,
                    lastSeenChapterIndex: $0.lastSeenChapterIndex,
                    name: $0.name,
                    summary: $0.summary,
                    aliases: $0.aliases,
                    updatedAt: $0.updatedAt,
                    historyJSON: $0.historyJSON
                )
            }
        } else {
            characterDTOs = []
        }

        let studyData = scope.notesAndStudy ? studyNotes.exportAllBooksBundleData() : Data()
        let dwellData = scope.notesAndStudy ? dwellHeat.exportJSONData() : Data()
        let aiMemories = scope.notesAndStudy ? AICompanionMemoryStore.shared.exportAllMemories() : []
        let charAvatars = scope.notesAndStudy ? CharacterAvatarStore.shared.exportAvatarsBase64() : [:]
        let charStyles = scope.notesAndStudy ? CharacterAvatarStore.shared.bookStyleOverrides : [:]

        return ExtendedUserBackupDTO(
            readerSettings: scope.readerPreferences ? ReaderSettingsStore.exportBackupSnapshot(from: defaults) : nil,
            contextualTypesetting: scope.readerPreferences ? ContextualTypesettingBackupDTO(
                overrideTheme: contextualTypesetting.overrideTheme,
                dialogueStyleRaw: contextualTypesetting.dialogueHighlightStyle.rawValue,
                dialogueBubbleStripQuotes: contextualTypesetting.dialogueBubbleStripQuotes,
                dialogueColorHex: contextualTypesetting.dialogueColorHex,
                immersiveEffects: contextualTypesetting.immersiveEffects
            ) : nil,
            webNovelSmartFormat: scope.readerPreferences ? WebNovelSmartFormatBackupDTO(
                isEnabled: smartFormat.isEnabled,
                stripAuthorPS: smartFormat.stripAuthorPS,
                stripSiteWatermarks: smartFormat.stripSiteWatermarks,
                cleanEntitiesAndInvisible: smartFormat.cleanEntitiesAndInvisible,
                splitDialogue: smartFormat.splitDialogue,
                normalizePunctuation: smartFormat.normalizePunctuation,
                normalizeQuotesAndDashes: smartFormat.normalizeQuotesAndDashes
            ) : nil,
            highlightRules: (scope.sourcesAndRules && !highlightRules.rules.isEmpty) ? highlightRules.rules : nil,
            bookDetailTemplates: (scope.customTemplates && !bookDetailTemplates.userTemplates.isEmpty) ? bookDetailTemplates.userTemplates : nil,
            monthlyReportTemplates: (scope.customTemplates && !monthlyReports.userTemplates.isEmpty) ? monthlyReports.userTemplates : nil,
            monthlyReportPreferences: scope.customTemplates ? monthlyReports.preferences : nil,
            sourceSubscriptions: (scope.sourcesAndRules && !sourceSubscriptions.subscriptions.isEmpty) ? sourceSubscriptions.subscriptions : nil,
            tasteProfile: scope.sourcesAndRules ? tasteProfile.config : nil,
            bookCollections: (scope.booksAndProgress && !bookCollections.collections.isEmpty) ? bookCollections.collections : nil,
            crossMediaLinks: (scope.booksAndProgress && !crossMediaLinks.links.isEmpty) ? crossMediaLinks.links : nil,
            privateBookIDs: (scope.booksAndProgress && !privateShelf.privateBookIDs.isEmpty) ? Array(privateShelf.privateBookIDs) : nil,
            vocabularyEntries: (scope.notesAndStudy && !vocabulary.entries.isEmpty) ? vocabulary.entries : nil,
            characterEntries: (scope.notesAndStudy && !characterDTOs.isEmpty) ? characterDTOs : nil,
            foreshadowingClues: (scope.notesAndStudy && !foreshadowing.clues.isEmpty) ? foreshadowing.clues : nil,
            worldbuildingEntries: (scope.notesAndStudy && !worldbuilding.allEntries.isEmpty) ? worldbuilding.allEntries : nil,
            chapterStudyNotesData: studyData.count > 2 ? studyData : nil,
            chapterDwellHeatData: dwellData.count > 2 ? dwellData : nil,
            bookReviewMeta: (scope.notesAndStudy && !reviewMeta.entries.isEmpty) ? reviewMeta.entries : nil,
            sceneAutomation: scope.readerPreferences ? SceneAutomationBackupDTO(
                isEnabled: sceneAutomation.isEnabled,
                dayStartHour: sceneAutomation.dayStartHour,
                nightStartHour: sceneAutomation.nightStartHour,
                dayThemePackID: sceneAutomation.dayThemePackID,
                nightThemePackID: sceneAutomation.nightThemePackID,
                dayReaderThemeRaw: sceneAutomation.dayReaderTheme.rawValue,
                nightReaderThemeRaw: sceneAutomation.nightReaderTheme.rawValue,
                dayShelfLayoutRaw: sceneAutomation.dayShelfLayout.rawValue,
                nightShelfLayoutRaw: sceneAutomation.nightShelfLayout.rawValue,
                dayShelfFullscreen: sceneAutomation.dayShelfFullscreen,
                nightShelfFullscreen: sceneAutomation.nightShelfFullscreen
            ) : nil,
            themeAutoRulesEnabled: scope.readerPreferences ? themeAutoRules.isEnabled : nil,
            themeAutoRules: (scope.readerPreferences && !themeAutoRules.rules.isEmpty) ? themeAutoRules.rules : nil,
            aiCompanionMemories: (scope.notesAndStudy && !aiMemories.isEmpty) ? aiMemories : nil,
            characterAvatarsBase64: (scope.notesAndStudy && !charAvatars.isEmpty) ? charAvatars : nil,
            characterAvatarGlobalStyleRaw: scope.notesAndStudy ? CharacterAvatarStore.shared.globalStyle.rawValue : nil,
            characterAvatarBookStyles: (scope.notesAndStudy && !charStyles.isEmpty) ? charStyles : nil,
            aiMascotBackup: scope.readerPreferences ? AICompanionMascotStore.shared.exportBackupSnapshot() : nil,
            ttsExtended: scope.readerPreferences ? TTSExtendedBackupDTO(
                multiCharacterEnabled: ttsCastStore.isEnabled,
                emotionModulationEnabled: ttsCastStore.isEmotionModulationEnabled,
                bookCastMap: ttsCastStore.bookCastMap,
                skipAuthorNotesEnabled: defaults.bool(forKey: "tts.skipAuthorNotes.v1"),
                sceneAmbienceAutoEnabled: readingEnhancement.sceneAmbienceAutoEnabled,
                pronunciation: ttsPronunciationStore.exportBackup()
            ) : nil,
            themeStoreSources: scope.themes ? ThemeStoreSourcesBackupDTO(
                customSources: themeStoreClient.exportCustomSourcesForBackup(),
                activeSourceID: themeStoreClient.activeSourceID
            ) : nil
        )
    }

    static func mergeRestore(
        _ ext: ExtendedUserBackupDTO,
        into modelContext: ModelContext,
        bookIDMapping: [UUID: UUID],
        scope: WebDAVBackupScope = .all,
        defaults: UserDefaults = .standard,
        contextualTypesetting: ContextualTypesettingStore = .shared,
        smartFormat: WebNovelSmartFormatStore = .shared,
        highlightRules: HighlightRuleStore = .shared,
        bookDetailTemplates: BookDetailTemplateStore = .shared,
        monthlyReports: MonthlyReportTemplateStore = .shared,
        sourceSubscriptions: BookSourceSubscriptionStore = .shared,
        tasteProfile: TasteProfileStore = .shared,
        bookCollections: BookCollectionStore = .shared,
        crossMediaLinks: CrossMediaLinkStore = .shared,
        privateShelf: PrivateBookshelfStore = .shared,
        vocabulary: VocabularyStore = .shared,
        foreshadowing: ForeshadowingStore = .shared,
        worldbuilding: WorldbuildingCodexStore = .shared,
        studyNotes: ChapterStudyNotesStore = .shared,
        dwellHeat: ChapterDwellHeatStore = .shared,
        reviewMeta: BookReviewMetaStore = .shared,
        sceneAutomation: SceneAutomationStore = .shared,
        themeAutoRules: ThemeAutoRuleStore = .shared,
        ttsCastStore: TTSMultiCharacterCastStore = .shared,
        ttsPronunciationStore: TTSPronunciationStore = .shared,
        readingEnhancement: ReadingEnhancementStore = .shared,
        themeStoreClient: ThemeStoreClient = .shared
    ) {
        // 1. Reader typography, page-turn feel & shelf layout
        if scope.readerPreferences, let rs = ext.readerSettings {
            ReaderSettingsStore.applyBackupSnapshot(rs, to: defaults)
            NotificationCenter.default.post(name: ReaderSettingsStore.didRestoreExternalPreferences, object: nil)
        }

        // 2. Contextual typesetting & web novel smart formatting
        if scope.readerPreferences, let ct = ext.contextualTypesetting {
            contextualTypesetting.overrideTheme = ct.overrideTheme
            if let style = DialogueHighlightStyle(rawValue: ct.dialogueStyleRaw) {
                contextualTypesetting.dialogueHighlightStyle = style
            }
            contextualTypesetting.dialogueBubbleStripQuotes = ct.dialogueBubbleStripQuotes
            contextualTypesetting.dialogueColorHex = ct.dialogueColorHex
            contextualTypesetting.immersiveEffects = ct.immersiveEffects
        }
        if scope.readerPreferences, let sf = ext.webNovelSmartFormat {
            smartFormat.isEnabled = sf.isEnabled
            smartFormat.stripAuthorPS = sf.stripAuthorPS
            smartFormat.stripSiteWatermarks = sf.stripSiteWatermarks
            smartFormat.cleanEntitiesAndInvisible = sf.cleanEntitiesAndInvisible
            smartFormat.splitDialogue = sf.splitDialogue
            smartFormat.normalizePunctuation = sf.normalizePunctuation
            smartFormat.normalizeQuotesAndDashes = sf.normalizeQuotesAndDashes
        }

        // 3. Highlight rules (non-destructive merge by id/pattern)
        if scope.sourcesAndRules, let incomingRules = ext.highlightRules, !incomingRules.isEmpty {
            var merged = highlightRules.rules
            for rule in incomingRules {
                if !merged.contains(where: { $0.id == rule.id || ($0.pattern == rule.pattern && $0.name == rule.name) }) {
                    merged.append(rule)
                }
            }
            highlightRules.rules = merged
        }

        // 4. Custom Book Detail & Monthly Report templates
        if scope.customTemplates, let incomingDetail = ext.bookDetailTemplates {
            let existingIDs = Set(bookDetailTemplates.userTemplates.map(\.id))
            let existingNames = Set(bookDetailTemplates.userTemplates.map(\.name))
            for tpl in incomingDetail where !existingIDs.contains(tpl.id) && !existingNames.contains(tpl.name) {
                bookDetailTemplates.importRestoredTemplate(tpl)
            }
        }
        if scope.customTemplates, let incomingReport = ext.monthlyReportTemplates {
            let existingIDs = Set(monthlyReports.userTemplates.map(\.id))
            let existingNames = Set(monthlyReports.userTemplates.map(\.name))
            for tpl in incomingReport where !existingIDs.contains(tpl.id) && !existingNames.contains(tpl.name) {
                _ = monthlyReports.saveNewTemplate(
                    name: tpl.name,
                    tagline: tpl.tagline,
                    htmlTemplate: tpl.htmlTemplate,
                    cssTemplate: tpl.cssTemplate
                )
            }
        }
        if scope.customTemplates, let prefs = ext.monthlyReportPreferences {
            monthlyReports.preferences = prefs
        }

        // 5. Book source subscriptions & taste profile
        if scope.sourcesAndRules, let incomingSubs = ext.sourceSubscriptions, !incomingSubs.isEmpty {
            var merged = sourceSubscriptions.subscriptions
            for sub in incomingSubs {
                if !merged.contains(where: { $0.id == sub.id || $0.urlString == sub.urlString }) {
                    merged.append(sub)
                }
            }
            sourceSubscriptions.subscriptions = merged
        }
        if scope.sourcesAndRules, let taste = ext.tasteProfile {
            tasteProfile.config = taste
        }

        // 6. Collections, Cross-Media Links & Private Bookshelf
        if scope.booksAndProgress, let incomingCollections = ext.bookCollections {
            let remapped = incomingCollections.map { col -> BookCollectionItem in
                var copy = col
                copy.memberBookIDs = col.memberBookIDs.map { bookIDMapping[$0] ?? $0 }
                return copy
            }
            bookCollections.mergeFromBackup(remapped)
        }
        if scope.booksAndProgress, let incomingLinks = ext.crossMediaLinks {
            let remapped = incomingLinks.map { link -> CrossMediaLink in
                CrossMediaLink(
                    textBookID: bookIDMapping[link.textBookID] ?? link.textBookID,
                    audioBookID: bookIDMapping[link.audioBookID] ?? link.audioBookID,
                    chapterOffset: link.chapterOffset,
                    updatedAt: link.updatedAt
                )
            }
            crossMediaLinks.mergeFromBackup(remapped)
        }
        if scope.booksAndProgress, let incomingPrivate = ext.privateBookIDs {
            for id in incomingPrivate {
                privateShelf.hide(bookIDMapping[id] ?? id)
            }
        }

        // 7. Vocabulary, Foreshadowing, Worldbuilding, Study Notes, Dwell Heat, Review Meta
        if scope.notesAndStudy, let incomingVocab = ext.vocabularyEntries {
            vocabulary.mergeFromBackup(incomingVocab)
        }
        if scope.notesAndStudy, let incomingClues = ext.foreshadowingClues {
            let remapped = incomingClues.map { clue -> ForeshadowingClue in
                var copy = clue
                copy.bookID = bookIDMapping[clue.bookID] ?? clue.bookID
                return copy
            }
            foreshadowing.mergeFromBackup(remapped)
        }
        if scope.notesAndStudy, let incomingCodex = ext.worldbuildingEntries {
            let remapped = incomingCodex.map { entry -> WorldbuildingEntry in
                WorldbuildingEntry(
                    id: entry.id,
                    bookID: bookIDMapping[entry.bookID] ?? entry.bookID,
                    category: entry.category,
                    name: entry.name,
                    summary: entry.summary,
                    tierRank: entry.tierRank,
                    firstSeenChapterIndex: entry.firstSeenChapterIndex,
                    createdAt: entry.createdAt
                )
            }
            worldbuilding.mergeFromBackup(remapped)
        }
        if scope.notesAndStudy, let notesData = ext.chapterStudyNotesData {
            studyNotes.restoreFromBackupBundleData(notesData, bookIDMapping: bookIDMapping)
        }
        if scope.notesAndStudy, let dwellData = ext.chapterDwellHeatData {
            dwellHeat.restoreFromBackupData(dwellData, bookIDMapping: bookIDMapping)
        }
        if scope.notesAndStudy, let incomingReviews = ext.bookReviewMeta, !incomingReviews.isEmpty {
            var merged = reviewMeta.entries
            for (k, v) in incomingReviews {
                let mappedKey: String
                if let uuid = UUID(uuidString: k), let mapped = bookIDMapping[uuid] {
                    mappedKey = mapped.uuidString
                } else {
                    mappedKey = k
                }
                if merged[mappedKey] == nil {
                    merged[mappedKey] = v
                }
            }
            reviewMeta.replaceAll(merged)
        }

        // 8. SwiftData BookCharacterEntry (merge by id or bookID + name)
        if scope.notesAndStudy, let incomingChars = ext.characterEntries, !incomingChars.isEmpty,
           modelContext.container.schema.entities.contains(where: { $0.name == "BookCharacterEntry" }),
           let existingChars = try? modelContext.fetch(FetchDescriptor<BookCharacterEntry>()) {
            for dto in incomingChars {
                let mappedBookID = bookIDMapping[dto.bookID] ?? dto.bookID
                if let existing = existingChars.first(where: { $0.id == dto.id || ($0.bookID == mappedBookID && $0.name == dto.name) }) {
                    if dto.updatedAt > existing.updatedAt {
                        existing.summary = dto.summary
                        existing.aliases = dto.aliases
                        existing.firstSeenChapterIndex = min(existing.firstSeenChapterIndex, dto.firstSeenChapterIndex)
                        existing.lastSeenChapterIndex = max(existing.lastSeenChapterIndex, dto.lastSeenChapterIndex)
                        existing.updatedAt = dto.updatedAt
                        if let h = dto.historyJSON { existing.historyJSON = h }
                    }
                } else {
                    let row = BookCharacterEntry(
                        id: dto.id,
                        bookID: mappedBookID,
                        bookTitle: dto.bookTitle,
                        firstSeenChapterIndex: dto.firstSeenChapterIndex,
                        lastSeenChapterIndex: dto.lastSeenChapterIndex,
                        name: dto.name,
                        summary: dto.summary,
                        aliases: dto.aliases,
                        updatedAt: dto.updatedAt
                    )
                    row.historyJSON = dto.historyJSON
                    modelContext.insert(row)
                }
            }
        }

        // 9. Day/Night Scene Automation & Theme Auto Rules
        if scope.readerPreferences, let sa = ext.sceneAutomation {
            sceneAutomation.isEnabled = sa.isEnabled
            sceneAutomation.dayStartHour = sa.dayStartHour
            sceneAutomation.nightStartHour = sa.nightStartHour
            sceneAutomation.dayThemePackID = sa.dayThemePackID
            sceneAutomation.nightThemePackID = sa.nightThemePackID
            if let t = ReaderTheme(rawValue: sa.dayReaderThemeRaw) { sceneAutomation.dayReaderTheme = t }
            if let t = ReaderTheme(rawValue: sa.nightReaderThemeRaw) { sceneAutomation.nightReaderTheme = t }
            if let l = BookshelfLayoutMode(rawValue: sa.dayShelfLayoutRaw) { sceneAutomation.dayShelfLayout = l }
            if let l = BookshelfLayoutMode(rawValue: sa.nightShelfLayoutRaw) { sceneAutomation.nightShelfLayout = l }
            sceneAutomation.dayShelfFullscreen = sa.dayShelfFullscreen
            sceneAutomation.nightShelfFullscreen = sa.nightShelfFullscreen
        }
        if scope.readerPreferences, let enabled = ext.themeAutoRulesEnabled {
            themeAutoRules.isEnabled = enabled
        }
        if scope.readerPreferences, let incomingAutoRules = ext.themeAutoRules, !incomingAutoRules.isEmpty {
            var merged = themeAutoRules.rules
            for r in incomingAutoRules where !merged.contains(where: { $0.id == r.id }) {
                merged.append(r)
            }
            themeAutoRules.rules = merged
        }
        // 10. AI Companion Memories (watermarks/digests/sessions), Character Portraits & Mascot Config
        if scope.notesAndStudy, let incomingMemories = ext.aiCompanionMemories, !incomingMemories.isEmpty {
            AICompanionMemoryStore.shared.mergeFromBackup(incomingMemories, bookIDMapping: bookIDMapping)
        }
        if scope.notesAndStudy {
            CharacterAvatarStore.shared.mergeAvatarsFromBackup(
                ext.characterAvatarsBase64 ?? [:],
                bookStyleOverrides: ext.characterAvatarBookStyles,
                globalStyleRaw: ext.characterAvatarGlobalStyleRaw,
                bookIDMapping: bookIDMapping
            )
        }
        if scope.readerPreferences, let mascotDTO = ext.aiMascotBackup {
            AICompanionMascotStore.shared.restoreFromBackup(mascotDTO)
        }
        // 11. TTS Multi-Character Cast, Pronunciation Dictionary, Author-PS Skip & Dynamic Ambience
        if scope.readerPreferences, let ttsDTO = ext.ttsExtended {
            ttsCastStore.mergeFromBackup(
                isEnabled: ttsDTO.multiCharacterEnabled,
                emotionModulationEnabled: ttsDTO.emotionModulationEnabled,
                bookCastMap: ttsDTO.bookCastMap,
                bookIDMapping: bookIDMapping
            )
            defaults.set(ttsDTO.skipAuthorNotesEnabled, forKey: "tts.skipAuthorNotes.v1")
            readingEnhancement.sceneAmbienceAutoEnabled = ttsDTO.sceneAmbienceAutoEnabled
            if let pron = ttsDTO.pronunciation {
                ttsPronunciationStore.mergeBackup(pron, bookIDMapping: bookIDMapping)
            }
        }
        // 12. Theme Store Custom Hub Sources
        if scope.themes, let storeSources = ext.themeStoreSources {
            themeStoreClient.mergeBackupSources(
                storeSources.customSources,
                activeSourceID: storeSources.activeSourceID
            )
        }
    }
}
