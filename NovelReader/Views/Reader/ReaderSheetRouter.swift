import Foundation
import Observation
import SwiftData
import SwiftUI
import UIKit

/// Unified modal sheet route for `ReaderView`, replacing 20+ independent `@State` booleans
/// so sheets stay mutually exclusive, chained transitions never race, and hardware-key capture
/// can check a single `hasActiveSheet` predicate.
enum ReaderSheetRoute: Identifiable {
    case toc
    case sourceSwitch(autoSwitchBest: Bool)
    case inBookSearch
    case settings
    case comments(ReaderViewModel.CommentSelection)
    case quoteCard(ReaderView.SelectedParagraph)
    case illustrationGallery([URL])
    case aiCompanion(initialQuery: String)
    case inlineCorrection(String)
    case vocabulary(term: String, context: String)
    case foreshadowing(seedExcerpt: String)
    case highlightRules
    case contextualTypesetting
    case immersionTools
    case rsvpSpeedReader
    case worldbuildingCodex
    case storyPacingRadar
    case chapterDiff
    case physicalBookBridge
    case focusRitualSetup
    case spacedRepetition
    case completionCard
    case characterGraph
    case spoilerFreeRecall(String)

    var id: String {
        switch self {
        case .toc: return "toc"
        case .sourceSwitch(let auto): return "sourceSwitch-\(auto)"
        case .inBookSearch: return "inBookSearch"
        case .settings: return "settings"
        case .comments(let selection): return "comments-\(selection.id)"
        case .quoteCard(let para): return "quoteCard-\(para.id)"
        case .illustrationGallery: return "illustrationGallery"
        case .aiCompanion: return "aiCompanion"
        case .inlineCorrection(let target): return "inlineCorrection-\(target.hashValue)"
        case .vocabulary: return "vocabulary"
        case .foreshadowing: return "foreshadowing"
        case .highlightRules: return "highlightRules"
        case .contextualTypesetting: return "contextualTypesetting"
        case .immersionTools: return "immersionTools"
        case .rsvpSpeedReader: return "rsvpSpeedReader"
        case .worldbuildingCodex: return "worldbuildingCodex"
        case .storyPacingRadar: return "storyPacingRadar"
        case .chapterDiff: return "chapterDiff"
        case .physicalBookBridge: return "physicalBookBridge"
        case .focusRitualSetup: return "focusRitualSetup"
        case .spacedRepetition: return "spacedRepetition"
        case .completionCard: return "completionCard"
        case .characterGraph: return "characterGraph"
        case .spoilerFreeRecall(let term): return "spoilerFreeRecall-\(term)"
        }
    }

    var isSettings: Bool {
        if case .settings = self { return true }
        return false
    }

    var needsTypographyRefreshOnDismiss: Bool {
        switch self {
        case .settings, .highlightRules, .contextualTypesetting:
            return true
        default:
            return false
        }
    }
}

@MainActor
@Observable
final class ReaderSheetRouter {
    var activeSheet: ReaderSheetRoute? {
        didSet {
            if let old = oldValue, activeSheet == nil {
                lastDismissedRoute = old
            }
        }
    }

    private var pendingSheet: ReaderSheetRoute?
    private(set) var lastDismissedRoute: ReaderSheetRoute?

    var hasActiveSheet: Bool {
        activeSheet != nil
    }

    var isSettingsPresented: Bool {
        activeSheet?.isSettings == true
    }

    /// Presents `route`. If another sheet is already open, dismisses it first and presents `route`
    /// deterministically once `handleSheetDismissed` fires (no fragile `asyncAfter` races).
    func present(_ route: ReaderSheetRoute) {
        if activeSheet != nil, activeSheet?.id != route.id {
            pendingSheet = route
            activeSheet = nil
        } else {
            activeSheet = route
        }
    }

    func dismiss() {
        pendingSheet = nil
        activeSheet = nil
    }

    func dismissSettingsIfNeeded() {
        if isSettingsPresented {
            activeSheet = nil
        }
    }

    /// Invoked from `.sheet(item:onDismiss:)`. Returns the dismissed route for side-effect hooks
    /// (such as typography refresh) and flushes any queued chained sheet.
    @discardableResult
    func handleSheetDismissed() -> ReaderSheetRoute? {
        let dismissed = lastDismissedRoute
        lastDismissedRoute = nil
        if let next = pendingSheet {
            pendingSheet = nil
            activeSheet = next
        }
        return dismissed
    }
}


extension ReaderView {
    @ViewBuilder
    func readerSheetContent(for route: ReaderSheetRoute) -> some View {
        switch route {
        case .toc:
            if let vm = viewModel {
                ReaderTOCView(
                    chapters: vm.chapters,
                    currentChapterIndex: vm.currentChapterIndex,
                    isRefreshing: vm.isRefreshingTOC,
                    refreshMessage: vm.tocRefreshMessage,
                    onRefreshTOC: {
                        Task { await vm.refreshTOC() }
                    },
                    preloadTargetCount: (book.sourceType == .customAPI || book.sourceType == .legadoSource)
                        ? settings.chapterPreloadCount : nil,
                    onQuickCacheChapters: (book.sourceType == .customAPI || book.sourceType == .legadoSource)
                        ? { limit in
                            guard !appPrivacyLocked, !vm.isPrivacyLocked else { return }
                            vm.enqueueOfflineChapters(limit: limit)
                        } : nil,
                    lightweightChapterRows: true,
                    bookmarks: appPrivacyLocked || vm.isPrivacyLocked ? [] : book.sortedBookmarks,
                    notes: appPrivacyLocked ? [] : vm.tocNotes,
                    foreshadowingChapterIndices: appPrivacyLocked ? [] : ForeshadowingStore.shared.clueChapterIndices(for: book.id),
                    onSelectBookmark: { bookmark in
                        guard !appPrivacyLocked, !vm.isPrivacyLocked,
                              book.bookmarks.contains(where: { $0.id == bookmark.id }) else { return }
                        sheetRouter.dismiss()
                        showHUD = false
                        Task { await vm.jumpToBookmark(bookmark) }
                    },
                    onDeleteBookmark: { bookmark in
                        guard !appPrivacyLocked, !vm.isPrivacyLocked,
                              book.bookmarks.contains(where: { $0.id == bookmark.id }) else { return }
                        vm.deleteBookmark(bookmark)
                    },
                    onSelectNote: { note in
                        guard !appPrivacyLocked, !vm.isPrivacyLocked else { return }
                        sheetRouter.dismiss()
                        showHUD = false
                        Task { await vm.jumpToLocalNote(note) }
                    },
                    onDeleteNote: { note in
                        guard !appPrivacyLocked, !vm.isPrivacyLocked else { return }
                        vm.deleteLocalNote(note)
                    }
                ) { targetIndex in
                    guard !appPrivacyLocked, !vm.isPrivacyLocked else { return }
                    sheetRouter.dismiss()
                    showHUD = false
                    Task { await vm.loadChapter(at: targetIndex, targetCharOffset: 0, jumpToLastPage: false) }
                }
                .environment(\.appPrivacyLocked, appPrivacyLocked || vm.isPrivacyLocked)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
            }

        case .sourceSwitch(let autoSwitchBest):
            if let vm = viewModel {
                SourceSwitchSheet(
                    book: book,
                    currentChapterTitle: vm.currentChapterTitle,
                    autoSwitchBest: autoSwitchBest
                ) {
                    Task { await vm.reloadAfterSourceSwitch() }
                }
            }

        case .inBookSearch:
            if let vm = viewModel {
                InBookSearchSheet(book: book, chapters: vm.chapters) { match in
                    showHUD = false
                    Task { await vm.loadSearchMatch(match) }
                }
            }

        case .settings:
            ReaderSettingsSheet(
                bookID: book.id,
                bookTitle: book.title,
                isAutoPaging: isAutoPaging,
                onToggleAutoPaging: {
                    sheetRouter.dismiss()
                    if isAutoPaging {
                        stopAutoPaging()
                    } else if let vm = viewModel {
                        startAutoPaging(vm: vm)
                    }
                },
                onOpenInBookSearch: {
                    sheetRouter.present(.inBookSearch)
                },
                onOpenFreeMarginEditor: {
                    sheetRouter.dismiss()
                    showHUD = false
                    withAnimation(AppMotion.snappy) {
                        isEditingFreeMargins = true
                    }
                },
                canBatchCache: book.sourceType == .customAPI || book.sourceType == .legadoSource,
                isBatchCaching: viewModel?.isBatchCaching ?? false,
                batchCacheCompleted: viewModel?.batchCacheCompleted ?? 0,
                batchCacheTotal: viewModel?.batchCacheTotal ?? 0,
                onBatchCache: { limit in
                    guard let vm = viewModel, !appPrivacyLocked, !vm.isPrivacyLocked else { return }
                    vm.enqueueOfflineChapters(limit: limit)
                    sheetRouter.dismiss()
                    showQuickToast(vm.tocRefreshMessage ?? "已加入下载中心")
                },
                onCancelBatchCache: { viewModel?.cancelBatchCache() },
                onPurificationRulesChanged: {
                    if let vm = viewModel {
                        Task {
                            _ = await vm.loadChapter(at: vm.currentChapterIndex, targetCharOffset: vm.currentCharOffset, ignoreCache: true)
                        }
                    }
                }
            ) {
                viewModel?.applyTypographyChange()
            }
            .presentationDetents([.height(550), .large])
            .presentationBackgroundInteraction(.enabled(upThrough: .height(550)))
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)

        case .comments(let selection):
            if let vm = viewModel {
                ChapterCommentsSheet(
                    chapterTitle: vm.currentChapterTitle,
                    anchorID: selection.anchor.id,
                    sourceKey: book.sourceType.isLegadoBacked ? book.sourceIdentifier : nil,
                    chapterGodHighlights: vm.chapterGodHighlights,
                    localNotes: vm.localNotes(for: selection.anchor.paragraphIndex).map {
                        ChapterCommentsSheet.LocalNoteRow(
                            id: $0.id,
                            content: $0.content,
                            paragraphExcerpt: $0.paragraphExcerpt,
                            createdAt: $0.createdAt
                        )
                    },
                    onAddLocalNote: { content in
                        vm.submitLocalNote(content, for: selection)
                    },
                    onDeleteLocalNote: { noteID in
                        guard vm.commentAnchor(for: selection) != nil else { return }
                        guard let note = vm.currentChapterLocalNotes.first(where: { $0.id == noteID }) else { return }
                        vm.deleteLocalNote(note)
                    },
                    commentAnchorProvider: { _ in
                        vm.commentAnchor(for: selection)
                    }
                )
            }

        case .quoteCard(let para):
            QuoteCardSheet(
                excerpt: para.text,
                noteText: viewModel?.localNotes(for: para.index).first(where: { !$0.content.isEmpty })?.content ?? "",
                bookTitle: book.title,
                author: book.author,
                chapterTitle: viewModel?.currentChapterTitle ?? ""
            )

        case .illustrationGallery(let urls):
            EPUBIllustrationGallery(urls: urls, chapterTitle: viewModel?.currentChapterTitle ?? "")
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)

        case .aiCompanion(let initialQuery):
            if let vm = viewModel {
                AIReadingCompanionSheet(
                    book: book,
                    currentChapterIndex: vm.currentChapterIndex,
                    currentChapterTitle: vm.currentChapterTitle,
                    currentChapterText: vm.aiReadContextText,
                    initialQuery: initialQuery,
                    onJumpToChapter: { chapterIndex in
                        Task {
                            await vm.loadChapter(at: chapterIndex, targetCharOffset: 0, jumpToLastPage: false)
                        }
                    }
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }

        case .inlineCorrection(let target):
            if let vm = viewModel {
                InlineTextCorrectionSheet(
                    originalText: target,
                    previewStats: vm.previewInlineCorrectionMatchCount(for: target),
                    onApply: { orig, repl, scope in
                        let hits = vm.applyInlineTextCorrection(original: orig, replacement: repl, scope: scope)
                        showQuickToast(scope == .bookReplaceRule ? "已写入本书替换规则（命中 \(hits) 处）" : "已修正当前章正文")
                        return hits
                    }
                )
            }

        case .vocabulary(let term, let context):
            VocabularySheet(
                initialText: term,
                contextSentence: context,
                bookTitle: book.title
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)

        case .foreshadowing(let seedExcerpt):
            if let vm = viewModel {
                ForeshadowingTrackerSheet(
                    bookID: book.id,
                    bookTitle: book.title,
                    currentChapterIndex: vm.currentChapterIndex,
                    currentChapterTitle: vm.currentChapterTitle,
                    seedExcerpt: seedExcerpt
                ) { targetChapterIdx in
                    showHUD = false
                    Task {
                        _ = await vm.loadChapter(at: targetChapterIdx, targetCharOffset: 0, jumpToLastPage: false)
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }

        case .highlightRules:
            HighlightRulesView(
                currentBookID: book.id,
                currentBookTitle: book.title,
                sampleTextForScan: viewModel?.aiReadContextText ?? "",
                isSheet: true
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)

        case .contextualTypesetting:
            ContextualTypesettingView(isSheet: true)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)

        case .immersionTools:
            ReadingImmersionToolsSheet(
                store: ReadingEnhancementStore.shared,
                onTypographyChanged: { viewModel?.applyTypographyChange() },
                onOpenRSVP: { sheetRouter.present(.rsvpSpeedReader) },
                onOpenFocusRitual: { sheetRouter.present(.focusRitualSetup) },
                onActivatePanicScreen: {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        PanicScreenStore.shared.isActive = true
                    }
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)

        case .rsvpSpeedReader:
            if let vm = viewModel {
                RSVPSpeedReaderSheet(
                    chapterTitle: vm.currentChapterTitle,
                    chapterText: vm.currentChapterText
                ) { offset in
                    Task {
                        _ = await vm.loadChapter(at: vm.currentChapterIndex, targetCharOffset: offset, jumpToLastPage: false)
                    }
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }

        case .worldbuildingCodex:
            let readSoFar = viewModel?.aiReadContextText ?? ""
            WorldbuildingCodexSheet(
                bookID: book.id,
                bookTitle: book.title,
                currentChapterText: readSoFar,
                book: book,
                currentChapterIndex: viewModel?.currentChapterIndex ?? book.currentChapterIndex,
                currentChapterVisibleText: viewModel != nil ? readSoFar : nil,
                onJumpToChapter: { targetIdx, charOffset in
                    showHUD = false
                    if let vm = viewModel {
                        Task {
                            _ = await vm.loadChapter(at: targetIdx, targetCharOffset: charOffset, jumpToLastPage: false)
                        }
                    }
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)

        case .storyPacingRadar:
            if let vm = viewModel {
                StoryPacingRadarSheet(
                    bookID: book.id,
                    bookTitle: book.title,
                    chapters: vm.chapters.map {
                        ChapterMeta(index: $0.index, title: $0.title, url: $0.url, byteOffset: $0.byteOffset, byteLength: $0.byteLength)
                    },
                    bookmarks: book.sortedBookmarks,
                    currentChapterIndex: vm.currentChapterIndex,
                    currentChapterTitle: vm.currentChapterTitle
                ) { targetIdx in
                    Task {
                        _ = await vm.loadChapter(at: targetIdx, targetCharOffset: 0, jumpToLastPage: false)
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }

        case .chapterDiff:
            if let vm = viewModel {
                ChapterDiffSheet(
                    chapterTitle: vm.currentChapterTitle,
                    currentText: vm.currentChapterText
                ) { adoptedText in
                    if vm.chapters.indices.contains(vm.currentChapterIndex) {
                        let chapter = vm.chapters[vm.currentChapterIndex]
                        chapter.cachedContent = adoptedText
                        try? modelContext.save()
                        vm.prepaginatedNeighbors.removeValue(forKey: chapter.id)
                        Task {
                            _ = await vm.loadChapter(
                                at: vm.currentChapterIndex,
                                targetCharOffset: 0,
                                jumpToLastPage: false,
                                ignoreCache: false
                            )
                        }
                        showQuickToast("已采用对比版本覆盖本章缓存")
                    }
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }

        case .physicalBookBridge:
            if let vm = viewModel {
                PhysicalBookBridgeSheet(
                    bookTitle: book.title,
                    onLocateTextInBook: { anchor in
                        if !anchor.isEmpty {
                            UIPasteboard.general.string = anchor
                            showQuickToast("已复制识别锚点，可直接粘贴定位")
                        }
                        sheetRouter.present(.inBookSearch)
                    },
                    onSaveAsQuoteNote: { quoteText in
                        let bm = Bookmark(
                            chapterIndex: vm.currentChapterIndex,
                            chapterTitle: vm.currentChapterTitle,
                            charOffset: vm.currentCharOffset,
                            excerpt: quoteText
                        )
                        book.bookmarks.append(bm)
                        try? modelContext.save()
                        showQuickToast("已将纸书摘录存入本书书签")
                    }
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }

        case .focusRitualSetup:
            FocusRitualSetupSheet()
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)

        case .spacedRepetition:
            let bookHighlights = book.sortedBookmarks.map { bm in
                (id: bm.id.uuidString, excerpt: bm.excerpt, note: "", bookTitle: book.title)
            }
            SpacedRepetitionReviewSheet(extraHighlights: bookHighlights)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)

        case .completionCard:
            BookCompletionCardSheet(book: book)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)

        case .characterGraph:
            if let vm = viewModel {
                CharacterRelationGraphSheet(
                    book: book,
                    currentChapterIndex: vm.currentChapterIndex,
                    currentChapterVisibleText: vm.aiReadContextText
                ) { targetChapterIdx, charOffset in
                    showHUD = false
                    Task {
                        _ = await vm.loadChapter(at: targetChapterIdx, targetCharOffset: charOffset, jumpToLastPage: false)
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }

        case .spoilerFreeRecall(let term):
            if let vm = viewModel {
                SpoilerFreeRecallSheet(
                    query: term,
                    book: book,
                    chapters: vm.chapters,
                    currentChapterIndex: vm.currentChapterIndex,
                    currentChapterVisibleText: vm.aiReadContextText
                ) { targetChapterIndex, charOffset in
                    showHUD = false
                    Task {
                        _ = await vm.loadChapter(at: targetChapterIndex, targetCharOffset: charOffset, jumpToLastPage: false)
                    }
                }
            }
        }
    }
}
