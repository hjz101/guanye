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
}

// MARK: - Export & Non-Destructive Merge Coordinator

@MainActor
enum ExtendedUserBackupCoordinator {

    static func export(
        from modelContext: ModelContext,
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
        themeAutoRules: ThemeAutoRuleStore = .shared
    ) -> ExtendedUserBackupDTO {
        let characterDTOs: [BookCharacterBackupDTO]
        if modelContext.container.schema.entities.contains(where: { $0.name == "BookCharacterEntry" }),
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

        let studyData = studyNotes.exportAllBooksBundleData()
        let dwellData = dwellHeat.exportJSONData()

        return ExtendedUserBackupDTO(
            readerSettings: ReaderSettingsStore.exportBackupSnapshot(from: defaults),
            contextualTypesetting: ContextualTypesettingBackupDTO(
                overrideTheme: contextualTypesetting.overrideTheme,
                dialogueStyleRaw: contextualTypesetting.dialogueHighlightStyle.rawValue,
                dialogueBubbleStripQuotes: contextualTypesetting.dialogueBubbleStripQuotes,
                dialogueColorHex: contextualTypesetting.dialogueColorHex,
                immersiveEffects: contextualTypesetting.immersiveEffects
            ),
            webNovelSmartFormat: WebNovelSmartFormatBackupDTO(
                isEnabled: smartFormat.isEnabled,
                stripAuthorPS: smartFormat.stripAuthorPS,
                stripSiteWatermarks: smartFormat.stripSiteWatermarks,
                cleanEntitiesAndInvisible: smartFormat.cleanEntitiesAndInvisible,
                splitDialogue: smartFormat.splitDialogue,
                normalizePunctuation: smartFormat.normalizePunctuation,
                normalizeQuotesAndDashes: smartFormat.normalizeQuotesAndDashes
            ),
            highlightRules: highlightRules.rules.isEmpty ? nil : highlightRules.rules,
            bookDetailTemplates: bookDetailTemplates.userTemplates.isEmpty ? nil : bookDetailTemplates.userTemplates,
            monthlyReportTemplates: monthlyReports.userTemplates.isEmpty ? nil : monthlyReports.userTemplates,
            monthlyReportPreferences: monthlyReports.preferences,
            sourceSubscriptions: sourceSubscriptions.subscriptions.isEmpty ? nil : sourceSubscriptions.subscriptions,
            tasteProfile: tasteProfile.config,
            bookCollections: bookCollections.collections.isEmpty ? nil : bookCollections.collections,
            crossMediaLinks: crossMediaLinks.links.isEmpty ? nil : crossMediaLinks.links,
            privateBookIDs: privateShelf.privateBookIDs.isEmpty ? nil : Array(privateShelf.privateBookIDs),
            vocabularyEntries: vocabulary.entries.isEmpty ? nil : vocabulary.entries,
            characterEntries: characterDTOs.isEmpty ? nil : characterDTOs,
            foreshadowingClues: foreshadowing.clues.isEmpty ? nil : foreshadowing.clues,
            worldbuildingEntries: worldbuilding.allEntries.isEmpty ? nil : worldbuilding.allEntries,
            chapterStudyNotesData: studyData.count > 2 ? studyData : nil,
            chapterDwellHeatData: dwellData.count > 2 ? dwellData : nil,
            bookReviewMeta: reviewMeta.entries.isEmpty ? nil : reviewMeta.entries,
            sceneAutomation: SceneAutomationBackupDTO(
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
            ),
            themeAutoRulesEnabled: themeAutoRules.isEnabled,
            themeAutoRules: themeAutoRules.rules.isEmpty ? nil : themeAutoRules.rules
        )
    }

    static func mergeRestore(
        _ ext: ExtendedUserBackupDTO,
        into modelContext: ModelContext,
        bookIDMapping: [UUID: UUID],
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
        themeAutoRules: ThemeAutoRuleStore = .shared
    ) {
        // 1. Reader typography, page-turn feel & shelf layout
        if let rs = ext.readerSettings {
            ReaderSettingsStore.applyBackupSnapshot(rs, to: defaults)
            NotificationCenter.default.post(name: ReaderSettingsStore.didRestoreExternalPreferences, object: nil)
        }

        // 2. Contextual typesetting & web novel smart formatting
        if let ct = ext.contextualTypesetting {
            contextualTypesetting.overrideTheme = ct.overrideTheme
            if let style = DialogueHighlightStyle(rawValue: ct.dialogueStyleRaw) {
                contextualTypesetting.dialogueHighlightStyle = style
            }
            contextualTypesetting.dialogueBubbleStripQuotes = ct.dialogueBubbleStripQuotes
            contextualTypesetting.dialogueColorHex = ct.dialogueColorHex
            contextualTypesetting.immersiveEffects = ct.immersiveEffects
        }
        if let sf = ext.webNovelSmartFormat {
            smartFormat.isEnabled = sf.isEnabled
            smartFormat.stripAuthorPS = sf.stripAuthorPS
            smartFormat.stripSiteWatermarks = sf.stripSiteWatermarks
            smartFormat.cleanEntitiesAndInvisible = sf.cleanEntitiesAndInvisible
            smartFormat.splitDialogue = sf.splitDialogue
            smartFormat.normalizePunctuation = sf.normalizePunctuation
            smartFormat.normalizeQuotesAndDashes = sf.normalizeQuotesAndDashes
        }

        // 3. Highlight rules (non-destructive merge by id/pattern)
        if let incomingRules = ext.highlightRules, !incomingRules.isEmpty {
            var merged = highlightRules.rules
            for rule in incomingRules {
                if !merged.contains(where: { $0.id == rule.id || ($0.pattern == rule.pattern && $0.name == rule.name) }) {
                    merged.append(rule)
                }
            }
            highlightRules.rules = merged
        }

        // 4. Custom Book Detail & Monthly Report templates
        if let incomingDetail = ext.bookDetailTemplates {
            let existingIDs = Set(bookDetailTemplates.userTemplates.map(\.id))
            let existingNames = Set(bookDetailTemplates.userTemplates.map(\.name))
            for tpl in incomingDetail where !existingIDs.contains(tpl.id) && !existingNames.contains(tpl.name) {
                _ = bookDetailTemplates.saveNewTemplate(name: tpl.name, tagline: tpl.tagline, config: tpl.config)
            }
        }
        if let incomingReport = ext.monthlyReportTemplates {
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
        if let prefs = ext.monthlyReportPreferences {
            monthlyReports.preferences = prefs
        }

        // 5. Book source subscriptions & taste profile
        if let incomingSubs = ext.sourceSubscriptions, !incomingSubs.isEmpty {
            var merged = sourceSubscriptions.subscriptions
            for sub in incomingSubs {
                if !merged.contains(where: { $0.id == sub.id || $0.urlString == sub.urlString }) {
                    merged.append(sub)
                }
            }
            sourceSubscriptions.subscriptions = merged
        }
        if let taste = ext.tasteProfile {
            tasteProfile.config = taste
        }

        // 6. Collections, Cross-Media Links & Private Bookshelf
        if let incomingCollections = ext.bookCollections {
            bookCollections.mergeFromBackup(incomingCollections)
        }
        if let incomingLinks = ext.crossMediaLinks {
            crossMediaLinks.mergeFromBackup(incomingLinks)
        }
        if let incomingPrivate = ext.privateBookIDs {
            for id in incomingPrivate {
                privateShelf.hide(bookIDMapping[id] ?? id)
            }
        }

        // 7. Vocabulary, Foreshadowing, Worldbuilding, Study Notes, Dwell Heat, Review Meta
        if let incomingVocab = ext.vocabularyEntries {
            vocabulary.mergeFromBackup(incomingVocab)
        }
        if let incomingClues = ext.foreshadowingClues {
            foreshadowing.mergeFromBackup(incomingClues)
        }
        if let incomingCodex = ext.worldbuildingEntries {
            worldbuilding.mergeFromBackup(incomingCodex)
        }
        if let notesData = ext.chapterStudyNotesData {
            studyNotes.restoreFromBackupBundleData(notesData)
        }
        if let dwellData = ext.chapterDwellHeatData {
            dwellHeat.restoreFromBackupData(dwellData)
        }
        if let incomingReviews = ext.bookReviewMeta, !incomingReviews.isEmpty {
            var merged = reviewMeta.entries
            for (k, v) in incomingReviews where merged[k] == nil {
                merged[k] = v
            }
            reviewMeta.replaceAll(merged)
        }

        // 8. SwiftData BookCharacterEntry (merge by id or bookID + name)
        if let incomingChars = ext.characterEntries, !incomingChars.isEmpty,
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
        if let sa = ext.sceneAutomation {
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
        if let enabled = ext.themeAutoRulesEnabled {
            themeAutoRules.isEnabled = enabled
        }
        if let incomingAutoRules = ext.themeAutoRules, !incomingAutoRules.isEmpty {
            var merged = themeAutoRules.rules
            for r in incomingAutoRules where !merged.contains(where: { $0.id == r.id }) {
                merged.append(r)
            }
            themeAutoRules.rules = merged
        }
    }
}
