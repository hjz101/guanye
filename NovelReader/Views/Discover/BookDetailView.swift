import SwiftData
import SwiftUI
import UIKit

struct BookDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var ttsPlayer

    let result: SearchBookResult
    let alternateSources: [SearchBookResult]

    @State private var activeResult: SearchBookResult
    @State private var discoveredSources: [SearchBookResult]
    @State private var detailWordCount: String?
    @State private var detailStatus: String?
    @State private var detailRankBadge: String?
    @State private var detailKindTags: [String] = []
    @State private var chapters: [ChapterMeta] = []
    @State private var isLoadingChapters = false
    @State private var errorMessage: String?
    @State private var shelfFeedback: String?
    @State private var readerBook: Book?
    @State private var mangaBook: Book?
    @State private var videoBook: Book?
    @State private var showAudioPlayer = false
    @State private var isStartingTTS = false
    @State private var showSourceLogin = false
    @State private var showSourcePicker = false
    @State private var showFullTOC = false
    @State private var showCustomizer = false
    @State private var introExpanded = false
    @State private var aiAnalysis: BookDetailAIAnalysis?
    @State private var isLoadingAI = false
    @State private var aiErrorMessage: String?
    @State private var tocLoadTask: Task<Void, Never>?
    @State private var tocLoadGeneration = UUID()
    @State private var relatedSeasons: [DramaSeasonItem] = []
    @State private var isLoadingSeasons = false
    @State private var seasonSearchTask: Task<Void, Never>?
    @State private var containerWidth: CGFloat = 390
    @State private var cachedSourceKey: String?
    @State private var cachedLegadoSource: LegadoBookSource?
    @State private var cachedBooksKey: String?
    @State private var cachedMatchedBooks: [Book] = []
    @Namespace private var detailNamespace

    private var isTwoColumnLayout: Bool {
        AdaptiveLayoutMetrics.isBookDetailTwoColumn(width: containerWidth)
    }

    init(result: SearchBookResult, alternateSources: [SearchBookResult] = []) {
        self.result = result
        let merged: [SearchBookResult] = {
            if alternateSources.isEmpty { return [result] }
            if alternateSources.contains(where: { $0.sourceIdentifier == result.sourceIdentifier && $0.bookURL == result.bookURL }) {
                return alternateSources
            }
            return [result] + alternateSources
        }()
        self.alternateSources = merged
        self._activeResult = State(initialValue: result)
        self._discoveredSources = State(initialValue: merged)
        let seedMeta = LegadoBookInfoMetadata(kind: result.kind, wordCount: result.wordCount)
        self._detailWordCount = State(initialValue: result.wordCount)
        self._detailStatus = State(initialValue: seedMeta.parsedStatus)
        self._detailRankBadge = State(initialValue: seedMeta.parsedRankBadge)
        self._detailKindTags = State(initialValue: seedMeta.displayTags)
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var detailConfig: BookDetailThemeConfig {
        themeManager.activePack.resolvedBookDetail
    }

    private var resolvedStyle: ResolvedBookDetailStyle {
        BookDetailCSSResolver.resolve(config: detailConfig, isDark: colorScheme == .dark)
    }

    private var cardRadius: CGFloat {
        resolvedStyle.cardCornerRadius ?? 20
    }

    private var activeLookupKey: String {
        "\(activeResult.sourceIdentifier)|\(activeResult.bookURL)"
    }

    private func refreshCachedLookup() {
        let sourceKey = activeResult.sourceIdentifier
        if activeResult.sourceType.isLegadoBacked, !sourceKey.isEmpty {
            var descriptor = FetchDescriptor<BookSourceRecord>(
                predicate: #Predicate<BookSourceRecord> { $0.sourceURL == sourceKey }
            )
            descriptor.fetchLimit = 1
            cachedLegadoSource = (try? modelContext.fetch(descriptor).first)?.parsedSource
        } else {
            cachedLegadoSource = nil
        }
        cachedSourceKey = sourceKey

        cachedMatchedBooks = fetchMatchingBooksFromStore()
        cachedBooksKey = activeLookupKey
    }

    private var matchingLegadoSource: LegadoBookSource? {
        guard activeResult.sourceType.isLegadoBacked else { return nil }
        if cachedSourceKey == activeResult.sourceIdentifier {
            return cachedLegadoSource
        }
        let targetURL = activeResult.sourceIdentifier
        var descriptor = FetchDescriptor<BookSourceRecord>(
            predicate: #Predicate<BookSourceRecord> { $0.sourceURL == targetURL }
        )
        descriptor.fetchLimit = 1
        return (try? modelContext.fetch(descriptor).first)?.parsedSource
    }

    private var matchingLegadoProvider: LegadoProvider? {
        matchingLegadoSource.map { LegadoProvider(source: $0) }
    }

    private func fetchMatchingBooksFromStore() -> [Book] {
        let targetBookURL = activeResult.bookURL
        let targetSourceID = activeResult.sourceIdentifier
        var descriptor = FetchDescriptor<Book>(
            predicate: #Predicate<Book> {
                $0.bookURL == targetBookURL && $0.sourceIdentifier == targetSourceID
            }
        )
        descriptor.fetchLimit = 4
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    private func fetchMatchingBooks() -> [Book] {
        if cachedBooksKey == activeLookupKey {
            return cachedMatchedBooks.filter { !$0.isDeleted && $0.modelContext != nil }
        }
        return fetchMatchingBooksFromStore()
    }

    private var existingBook: Book? {
        fetchMatchingBooks().first { $0.isInBookshelf && matchesActiveResult($0) }
    }

    private var existingPreviewBook: Book? {
        fetchMatchingBooks().first { !$0.isInBookshelf && matchesActiveResult($0) }
    }

    private func matchesActiveResult(_ book: Book) -> Bool {
        let compatibleType = book.sourceType == activeResult.sourceType
            || (book.sourceType.isLegadoBacked && activeResult.sourceType.isLegadoBacked)
        return compatibleType
            && book.sourceIdentifier == activeResult.sourceIdentifier
            && book.bookURL == activeResult.bookURL
    }

    private var isAudioTarget: Bool {
        activeResult.sourceType.isAudio
            || matchingLegadoSource?.isAudioSource == true
            || existingBook?.isAudioBook == true
            || LegadoProvider.isAudioBookResult(activeResult, chapters: chapters)
    }

    private var isMangaTarget: Bool {
        !isAudioTarget && (
            activeResult.sourceType.isManga
                || matchingLegadoSource?.isMangaSource == true
                || existingBook?.isMangaBook == true
                || LegadoProvider.isMangaBookResult(activeResult, chapters: chapters)
        )
    }

    private var isVideoTarget: Bool {
        !isAudioTarget && !isMangaTarget && (
            activeResult.sourceType.isVideo
                || matchingLegadoSource?.isVideoSource == true
                || existingBook?.isVideoBook == true
                || LegadoProvider.isVideoBookResult(activeResult, chapters: chapters)
        )
    }

    private var resolvedTargetSourceType: BookSourceType {
        guard activeResult.sourceType.isLegadoBacked else { return activeResult.sourceType }
        if isAudioTarget { return .legadoAudio }
        if isMangaTarget { return .legadoManga }
        if isVideoTarget { return .legadoVideo }
        return activeResult.sourceType
    }

    private var expectedMediaCategory: BookMediaCategory {
        if isAudioTarget { return .audio }
        if isMangaTarget { return .manga }
        if isVideoTarget { return .video }
        return .novel
    }

    private var mediaKindLabel: String {
        if isAudioTarget { return "有声" }
        if isMangaTarget { return "漫画" }
        if isVideoTarget { return "影视" }
        return "小说"
    }

    private var primaryOpenLabel: String {
        if isAudioTarget { return "立即听书" }
        if isMangaTarget { return "开始看漫" }
        if isVideoTarget { return "立即追剧" }
        if let book = existingBook, (book.currentChapterIndex > 0 || book.currentCharOffset > 0) {
            return "继续阅读"
        }
        return "立即阅读"
    }

    private var primaryOpenIcon: String {
        if isAudioTarget { return "headphones" }
        if isMangaTarget { return "photo.on.rectangle.angled" }
        if isVideoTarget { return "play.rectangle.fill" }
        return "book.pages.fill"
    }

    private var supportsCommentsCard: Bool {
        matchingLegadoProvider?.supportsCustomButtonAction == true
    }

    private var aiCacheKey: String {
        "\(activeResult.sourceIdentifier)|\(activeResult.bookURL)|\(activeResult.title)"
    }

    private var primaryCategorySubtitle: String {
        let nonRank = detailKindTags.filter { $0 != detailRankBadge }
        if !nonRank.isEmpty {
            return nonRank.prefix(2).joined(separator: " · ")
        }
        return mediaKindLabel
    }

    private var latestChapterDisplay: String {
        if let last = chapters.last?.title, !last.isEmpty { return last }
        if let latest = activeResult.latestChapter, !latest.isEmpty { return latest }
        return isLoadingChapters ? "正在解析最新章…" : "查看全部章节"
    }

    private var templateValues: BookDetailTemplateValues {
        BookDetailTemplateValues(
            title: activeResult.title,
            author: activeResult.author.isEmpty ? "佚名" : activeResult.author,
            wordCount: detailWordCount ?? "",
            status: detailStatus ?? mediaKindLabel,
            chapterCount: chapters.isEmpty ? "" : "\(chapters.count)\(expectedMediaCategory.unitLabel)",
            latestChapter: latestChapterDisplay,
            sourceName: activeResult.sourceName,
            sourceCount: "\(discoveredSources.count)个书源",
            rankBadge: detailRankBadge ?? "",
            tags: detailKindTags,
            intro: BookDetailUseWebIntroHelper.plainText(from: activeResult.intro),
            coverDataURL: ""
        )
    }

    var body: some View {
        let content = AnyView(
            ZStack {
                StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

                if isTwoColumnLayout {
                    HStack(alignment: .top, spacing: 20) {
                        ScrollView(showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 14) {
                                renderModule(.hero, style: resolvedStyle)
                                if let shelfFeedback {
                                    shelfFeedbackPill(shelfFeedback)
                                }
                                bottomLiquidGlassDock
                            }
                            .padding(.top, 12)
                            .padding(.bottom, 24)
                        }
                        .frame(width: 344)

                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                moduleFeed(excludingHero: true)
                            }
                            .padding(.top, 12)
                            .padding(.bottom, 36)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .adaptiveCenteredContent(maxWidth: 1080)
                    .padding(.horizontal, 20)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            moduleFeed(excludingHero: false)
                            if let shelfFeedback {
                                shelfFeedbackPill(shelfFeedback)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 32)
                    }
                }
            }
            .animation(AppMotion.snappy, value: shelfFeedback)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { newWidth in
                if newWidth > 0, abs(containerWidth - newWidth) > 2 {
                    containerWidth = newWidth
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !isTwoColumnLayout {
                    bottomLiquidGlassDock
                }
            }
            .navigationTitle("书籍详情")
            .navigationBarTitleDisplayMode(.inline)
            .hidesMainDock()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    topMoreMenu
                }
            }
            .task(id: "\(activeResult.sourceIdentifier)|\(activeResult.bookURL)") {
                refreshCachedLookup()
                aiAnalysis = BookDetailAICharacterService.shared.cached(for: aiCacheKey)
                aiErrorMessage = nil
                tocLoadTask?.cancel()
                tocLoadTask = nil
                discoverRelatedSeasonsIfNeeded()
                if let existing = existingBook, !existing.chapters.isEmpty {
                    tocLoadGeneration = UUID()
                    isLoadingChapters = false
                    chapters = existing.sortedChapters.map {
                        ChapterMeta(index: $0.index, title: $0.title, url: $0.url, byteOffset: $0.byteOffset, byteLength: $0.byteLength)
                    }
                    if detailWordCount == nil && detailKindTags.isEmpty && detailConfig.autoPreloadTOC {
                        await loadChapters(preserveExistingChaptersOnError: true)
                    }
                } else if detailConfig.autoPreloadTOC {
                    await loadChapters(preserveExistingChaptersOnError: false)
                }
            }
            .onDisappear {
                tocLoadTask?.cancel()
                tocLoadTask = nil
                seasonSearchTask?.cancel()
                seasonSearchTask = nil
            }
        )

        let detailZoomID = "detail-cover-\(activeResult.id)"
        return content
            .fullScreenCover(item: $readerBook, onDismiss: { refreshCachedLookup() }) { book in
                ReaderView(book: book, onRequestClose: {
                    if UIAccessibility.isReduceMotionEnabled {
                        readerBook = nil
                    } else {
                        BookTransitionOverlayStore.shared.startClosing(
                            book: book,
                            zoomSourceID: detailZoomID,
                            isManga: false,
                            to3DSpine: false
                        ) {
                            var tx = Transaction()
                            tx.disablesAnimations = true
                            withTransaction(tx) { readerBook = nil }
                        }
                    }
                })
                .id(book.id)
                .navigationTransition(.zoom(sourceID: detailZoomID, in: detailNamespace))
            }
            .fullScreenCover(item: $mangaBook, onDismiss: { refreshCachedLookup() }) { book in
                MangaReaderView(book: book, onRequestClose: {
                    if UIAccessibility.isReduceMotionEnabled {
                        mangaBook = nil
                    } else {
                        BookTransitionOverlayStore.shared.startClosing(
                            book: book,
                            zoomSourceID: detailZoomID,
                            isManga: true,
                            to3DSpine: false
                        ) {
                            var tx = Transaction()
                            tx.disablesAnimations = true
                            withTransaction(tx) { mangaBook = nil }
                        }
                    }
                })
                .navigationTransition(.zoom(sourceID: detailZoomID, in: detailNamespace))
            }
            .fullScreenCover(item: $videoBook, onDismiss: { refreshCachedLookup() }) { book in
                VideoPlayerView(book: book)
                    .navigationTransition(.zoom(sourceID: detailZoomID, in: detailNamespace))
            }
            .fullScreenCover(isPresented: $showAudioPlayer) {
                AudiobookPlayerView { showAudioPlayer = false }
                    .navigationTransition(.zoom(sourceID: detailZoomID, in: detailNamespace))
            }
            .sheet(isPresented: $showFullTOC) {
                BookDetailFullTOCSheet(
                    bookTitle: activeResult.title,
                    chapters: chapters,
                    currentChapterIndex: existingBook?.currentChapterIndex,
                    palette: palette,
                    onSelectChapter: { openAtChapter($0) },
                    onReload: { triggerManualTOCReload() }
                )
            }
            .sheet(isPresented: $showCustomizer) {
                BookDetailCustomizeSheet(
                    initialConfig: detailConfig,
                    palette: palette
                )
            }
            .sheet(isPresented: $showSourcePicker) {
                BookDetailSourcePickerSheet(
                    currentResult: activeResult,
                    initialCandidates: discoveredSources,
                    expectedCategory: expectedMediaCategory,
                    palette: palette
                ) { selected, allDiscovered in
                    discoveredSources = allDiscovered
                    if selected.sourceIdentifier != activeResult.sourceIdentifier || selected.bookURL != activeResult.bookURL {
                        switchSource(to: selected)
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showSourceLogin) {
                if let src = matchingLegadoSource {
                    NavigationStack {
                        BookSourceLoginView(source: src)
                            .toolbar {
                                ToolbarItem(placement: .topBarTrailing) {
                                    Button("完成") {
                                        showSourceLogin = false
                                        triggerManualTOCReload()
                                    }
                                    .foregroundStyle(palette.accent)
                                }
                            }
                    }
                }
            }
    }

    // MARK: - Dynamic Module Feed (Driven by Plan 1 / Plan 3 + Native CSS Order & Visibility)

    @ViewBuilder
    private func shelfFeedbackPill(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(palette.accent)
            Text(message)
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(palette.cardElevated, in: Capsule())
        .transition(.opacity)
    }

    @ViewBuilder
    private func moduleFeed(excludingHero: Bool) -> some View {
        let style = resolvedStyle
        let modules = excludingHero
            ? style.orderedVisibleModules.filter { $0 != .hero }
            : style.orderedVisibleModules
        let pairTOCAndComments: Bool = {
            guard style.layoutStyle == .bento || style.layoutStyle == .centered,
                  supportsCommentsCard,
                  let tocIdx = modules.firstIndex(of: .toc),
                  let comIdx = modules.firstIndex(of: .comments),
                  abs(tocIdx - comIdx) == 1,
                  style.tocPreviewCount == 0 else {
                return false
            }
            return true
        }()

        ForEach(Array(modules.enumerated()), id: \.element) { idx, module in
            if pairTOCAndComments && module == .comments {
                EmptyView()
            } else if pairTOCAndComments && module == .toc {
                HStack(alignment: .top, spacing: 10) {
                    compactTOCBentoTile
                    compactCommentsBentoTile
                }
            } else {
                renderModule(module, style: style)
            }
        }
    }

    @ViewBuilder
    private func renderModule(_ module: BookDetailModuleID, style: ResolvedBookDetailStyle) -> some View {
        switch module {
        case .hero:
            if style.layoutStyle == .centered {
                centeredHeroSection(style: style)
            } else {
                bentoHeroCard(style: style)
            }

        case .customCard:
            if let html = detailConfig.htmlTemplate,
               !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                BookDetailSandboxedHTMLCard(
                    htmlTemplate: html,
                    css: detailConfig.customCSS ?? "",
                    values: templateValues,
                    coverURL: activeResult.coverURL,
                    referer: activeResult.sourceIdentifier,
                    height: style.htmlHeight,
                    palette: palette,
                    isDark: colorScheme == .dark
                )
            }

        case .metrics:
            // In centered layout, metrics sit right below the centered title as a sleek glass pill;
            // in bento layout, metrics render as a structured 4-column card.
            if !style.visibleMetrics.isEmpty {
                if style.layoutStyle == .centered {
                    centeredMetricsPill(style: style)
                } else {
                    bentoMetricsCard(style: style)
                }
            }

        case .tags:
            if !detailKindTags.isEmpty {
                tagsHorizontalStrip(style: style)
            }

        case .toc:
            if isVideoTarget && relatedSeasons.count > 1 {
                relatedSeasonsCard
            }
            tocModuleCard(style: style)

        case .comments:
            if supportsCommentsCard {
                commentsExtensionCard
            }

        case .intro:
            if !activeResult.intro.isEmpty {
                introModuleCard(style: style)
            }

        case .characters:
            aiCharactersModuleCard

        case .sources:
            if discoveredSources.count > 1 {
                alternateSourcesCard
            }
        }
    }

    // MARK: - Plan 1: Centered Editorial Hero

    private func centeredHeroSection(style: ResolvedBookDetailStyle) -> some View {
        VStack(spacing: 12) {
            detailCover
                .frame(width: 128, height: 176)
                .matchedTransitionSource(id: "detail-cover-\(activeResult.id)", in: detailNamespace)
                .bookTransitionAnchor(
                    sourceID: "detail-cover-\(activeResult.id)",
                    bookID: existingBook?.id ?? UUID(),
                    landingStyle: .pushForward,
                    isActive: existingBook != nil,
                    hideDuringTransition: false
                )
                .overlay(alignment: .leading) {
                    LinearGradient(
                        colors: [.white.opacity(0.22), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 7)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .shadow(color: palette.shelfShadow, radius: 14, y: 8)
                .padding(.top, 4)

            VStack(spacing: 5) {
                Text(activeResult.title)
                    .font(.bookSerif(size: 22, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                    .multilineTextAlignment(.center)

                HStack(spacing: 6) {
                    authorActionLabel
                    Text("·")
                        .foregroundStyle(palette.inkMuted)
                    Text(primaryCategorySubtitle)
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    private func centeredMetricsPill(style: ResolvedBookDetailStyle) -> some View {
        let items = metricDisplayItems(style: style)
        return Group {
            if !items.isEmpty {
                HStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                        if idx > 0 {
                            Rectangle()
                                .fill(palette.cardBorder.opacity(0.7))
                                .frame(width: 0.7, height: 14)
                                .padding(.horizontal, 10)
                        }
                        metricItemView(item, centered: true)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .liquidGlassSurface(palette, in: Capsule())
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }

    // MARK: - Plan 3: Modular Bento Identity Card

    private func bentoHeroCard(style: ResolvedBookDetailStyle) -> some View {
        styledCardContainer {
            HStack(alignment: .top, spacing: 14) {
                detailCover
                    .frame(width: 90, height: 124)
                    .matchedTransitionSource(id: "detail-cover-\(activeResult.id)", in: detailNamespace)
                    .bookTransitionAnchor(
                        sourceID: "detail-cover-\(activeResult.id)",
                        bookID: existingBook?.id ?? UUID(),
                        landingStyle: .pushForward,
                        isActive: existingBook != nil,
                        hideDuringTransition: false
                    )

                VStack(alignment: .leading, spacing: 6) {
                    if let badge = detailRankBadge {
                        rankBadgePill(badge, style: style)
                    } else {
                        Text(activeResult.sourceName)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                    }

                    Text(activeResult.title)
                        .font(.bookSerif(size: 20, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(2)

                    HStack(spacing: 5) {
                        authorActionLabel
                        if !primaryCategorySubtitle.isEmpty {
                            Text("·")
                                .foregroundStyle(palette.inkMuted)
                            Text(primaryCategorySubtitle)
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 2)

                    HStack(spacing: 6) {
                        if detailRankBadge != nil {
                            Button {
                                showSourcePicker = true
                            } label: {
                                compactChip(activeResult.sourceName, highlighted: false)
                            }
                            .buttonStyle(.plain)
                        }
                        if let words = detailWordCount, style.isMetricVisible(.words) {
                            compactChip(words, highlighted: false)
                        }
                        if let status = detailStatus, style.isMetricVisible(.status) {
                            compactChip(status, highlighted: false)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func bentoMetricsCard(style: ResolvedBookDetailStyle) -> some View {
        let items = metricDisplayItems(style: style)
        return Group {
            if !items.isEmpty {
                styledCardContainer(padding: 12) {
                    HStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                            if idx > 0 {
                                Rectangle()
                                    .fill(palette.cardBorder.opacity(0.65))
                                    .frame(width: 0.6, height: 26)
                            }
                            metricItemView(item, centered: false)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func metricItemView(_ item: MetricDisplayItem, centered: Bool) -> some View {
        let label = Group {
            if centered {
                HStack(spacing: 3) {
                    Text(item.primary)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(item.id == .sources ? palette.accent : palette.inkPrimary)
                    if let sub = item.inlineNote {
                        Text(sub)
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    if item.id == .sources {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(palette.accent.opacity(0.8))
                    }
                }
                .lineLimit(1)
            } else {
                VStack(spacing: 3) {
                    HStack(spacing: 2) {
                        Text(item.primary)
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(item.id == .sources ? palette.accent : palette.inkPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        if item.id == .sources {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(palette.accent.opacity(0.8))
                        }
                    }
                    Text(item.secondary)
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
            }
        }

        switch item.id {
        case .sources:
            Button {
                showSourcePicker = true
            } label: {
                label.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("切换备选书源")
        case .chapters:
            Button {
                if chapters.isEmpty && !isLoadingChapters {
                    triggerManualTOCReload()
                } else if !chapters.isEmpty {
                    showFullTOC = true
                }
            } label: {
                label.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        default:
            label
        }
    }

    // MARK: - Tags, Intro, TOC, Comments, Sources, AI Characters

    private func tagsHorizontalStrip(style: ResolvedBookDetailStyle) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(detailKindTags, id: \.self) { tag in
                    if tag == detailRankBadge {
                        rankBadgePill(tag, style: style)
                    } else {
                        Text(tag)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5.5)
                            .background(palette.cardElevated, in: Capsule())
                            .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.6))
                    }
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private func introModuleCard(style: ResolvedBookDetailStyle) -> some View {
        let isUseWeb = BookDetailUseWebIntroHelper.isUseWeb(activeResult.intro)
        return styledCardContainer {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("简介")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    if !isUseWeb && activeResult.intro.count > 72 {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { introExpanded.toggle() }
                        } label: {
                            HStack(spacing: 3) {
                                Text(introExpanded ? "收起" : "展开")
                                    .font(.caption.weight(.medium))
                                Image(systemName: introExpanded ? "chevron.up" : "chevron.down")
                                    .font(.caption2.weight(.semibold))
                            }
                            .foregroundStyle(palette.accent)
                            .frame(minWidth: 44, minHeight: 28, alignment: .trailing)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                if isUseWeb {
                    BookDetailUseWebIntroView(
                        rawIntro: activeResult.intro,
                        palette: palette,
                        isDark: colorScheme == .dark
                    )
                } else {
                    Text(activeResult.intro)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkSecondary)
                        .lineSpacing(5)
                        .lineLimit(introExpanded ? nil : style.introLineLimit)
                        .onTapGesture {
                            if activeResult.intro.count > 72 {
                                withAnimation(.easeInOut(duration: 0.2)) { introExpanded.toggle() }
                            }
                        }
                }
            }
        }
    }

    private func tocModuleCard(style: ResolvedBookDetailStyle) -> some View {
        styledCardContainer {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    if chapters.isEmpty && !isLoadingChapters {
                        triggerManualTOCReload()
                    } else if !chapters.isEmpty {
                        showFullTOC = true
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text(isVideoTarget ? "选集" : "目录")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        if !chapters.isEmpty {
                            Text("共 \(chapters.count) \(expectedMediaCategory.unitLabel)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(palette.inkMuted)
                        }
                        Spacer(minLength: 6)
                        if isLoadingChapters {
                            AppLoadingIndicator(compact: true)
                        } else {
                            Text(latestChapterDisplay)
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                                .lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if let errorMessage {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                        HStack(spacing: 8) {
                            Button("重试解析") { triggerManualTOCReload() }
                                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                            if let src = matchingLegadoSource,
                               !(src.loginUi?.isEmpty ?? true) || !(src.loginUrl?.isEmpty ?? true) {
                                Button("书源登录") { showSourceLogin = true }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 36)
                                    .background(palette.accent.opacity(0.12), in: Capsule())
                            }
                        }
                    }
                } else if style.tocPreviewCount > 0 && !chapters.isEmpty {
                    let previewItems = quickTOCPreviewEntries(limit: style.tocPreviewCount)
                    Divider().opacity(0.35)
                    VStack(spacing: 0) {
                        ForEach(previewItems, id: \.position) { item in
                            Button {
                                openAtChapter(item.position)
                            } label: {
                                HStack(spacing: 8) {
                                    Text(item.badge)
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(item.isLatest ? palette.accent : palette.inkMuted)
                                        .frame(minWidth: 28, alignment: .leading)
                                    Text(item.chapter.title)
                                        .font(.caption)
                                        .foregroundStyle(palette.inkPrimary)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(palette.inkMuted.opacity(0.6))
                                }
                                .frame(minHeight: 34)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private var compactTOCBentoTile: some View {
        Button {
            if chapters.isEmpty && !isLoadingChapters {
                triggerManualTOCReload()
            } else if !chapters.isEmpty {
                showFullTOC = true
            }
        } label: {
            styledCardContainer(padding: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("目录")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)
                    }
                    Text(chapters.isEmpty ? (isLoadingChapters ? "加载中…" : "点击拉取") : "共 \(chapters.count) 章")
                        .font(.headline.weight(.bold).monospacedDigit())
                        .foregroundStyle(palette.inkPrimary)
                    Text(latestChapterDisplay)
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
    }

    private var compactCommentsBentoTile: some View {
        Button {
            triggerDetailCallback(event: "clickCustomButton")
        } label: {
            styledCardContainer(padding: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.accent)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)
                    }
                    Text("书评与源站")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("原站讨论与扩展")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
    }

    private var commentsExtensionCard: some View {
        Button {
            triggerDetailCallback(event: "clickCustomButton")
        } label: {
            styledCardContainer(padding: 14) {
                HStack(spacing: 12) {
                    Image(systemName: "bubble.left.and.bubble.right.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(palette.accent)
                        .frame(width: 34, height: 34)
                        .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("书评与源站扩展")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("查看原站书评与读者讨论")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
    }

    private var aiCharactersModuleCard: some View {
        styledCardContainer(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("人物与看点", systemImage: "sparkles")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    if isLoadingAI {
                        ProgressView().controlSize(.small)
                    } else {
                        Button {
                            triggerAICharacterAnalysis()
                        } label: {
                            Text(aiAnalysis == nil ? "AI 梳理" : "重新生成")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(palette.accent.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                if let analysis = aiAnalysis {
                    if !analysis.characters.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(analysis.characters) { person in
                                    HStack(spacing: 9) {
                                        Text(String(person.name.prefix(1)))
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(palette.accent)
                                            .frame(width: 34, height: 34)
                                            .background(palette.accent.opacity(0.14), in: Circle())
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 5) {
                                                Text(person.name)
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(palette.inkPrimary)
                                                Text(person.role)
                                                    .font(.system(size: 10, weight: .medium))
                                                    .foregroundStyle(palette.inkMuted)
                                            }
                                            if !person.trait.isEmpty {
                                                Text(person.trait)
                                                    .font(.caption2)
                                                    .foregroundStyle(palette.inkSecondary)
                                                    .lineLimit(1)
                                            }
                                        }
                                    }
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 8)
                                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(palette.cardBorder, lineWidth: 0.6))
                                }
                            }
                        }
                    }

                    if !analysis.highlights.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(analysis.highlights, id: \.self) { point in
                                HStack(alignment: .top, spacing: 6) {
                                    Circle()
                                        .fill(palette.accent)
                                        .frame(width: 4.5, height: 4.5)
                                        .padding(.top, 6)
                                    Text(point)
                                        .font(.caption)
                                        .foregroundStyle(palette.inkSecondary)
                                }
                            }
                        }
                    }
                } else if let aiErrorMessage {
                    Text(aiErrorMessage)
                        .font(.caption)
                        .foregroundStyle(palette.accent)
                } else {
                    Text("按需点击「AI 梳理」，根据简介与目录提炼主要角色和核心看点（不自动消耗额度）。")
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                }
            }
        }
    }

    private var relatedSeasonsCard: some View {
        styledCardContainer(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("同系列选季（共 \(relatedSeasons.count) 季）", systemImage: "film.stack")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    if isLoadingSeasons {
                        ProgressView().controlSize(.mini)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(relatedSeasons) { season in
                            Button {
                                guard !season.isCurrent else { return }
                                switchToSeason(season.result)
                            } label: {
                                Text(season.isCurrent ? "\(season.displayLabel) · 当前" : season.displayLabel)
                                    .font(.caption.weight(season.isCurrent ? .semibold : .medium))
                                    .foregroundStyle(season.isCurrent ? palette.primaryButtonFg : palette.inkPrimary)
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 34)
                                    .background(
                                        season.isCurrent ? palette.primaryButtonBg : palette.cardElevated,
                                        in: Capsule()
                                    )
                                    .overlay(
                                        Capsule().strokeBorder(
                                            season.isCurrent ? .clear : palette.cardBorder,
                                            lineWidth: 0.7
                                        )
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func switchToSeason(_ seasonResult: SearchBookResult) {
        let normalized = SearchBookResult(
            id: seasonResult.id,
            title: seasonResult.title,
            author: seasonResult.author,
            intro: seasonResult.intro,
            coverURL: seasonResult.coverURL,
            bookURL: seasonResult.bookURL,
            tocURL: seasonResult.tocURL,
            latestChapter: seasonResult.latestChapter,
            sourceName: seasonResult.sourceName,
            sourceIdentifier: seasonResult.sourceIdentifier,
            sourceType: seasonResult.sourceType.isVideo ? seasonResult.sourceType : resolvedTargetSourceType,
            wordCount: seasonResult.wordCount,
            kind: seasonResult.kind
        )
        activeResult = normalized
        chapters = []
        errorMessage = nil
        shelfFeedback = nil
        relatedSeasons = relatedSeasons.map { item in
            DramaSeasonItem(
                id: item.id,
                result: item.result,
                parsed: item.parsed,
                isCurrent: item.result.sourceIdentifier == normalized.sourceIdentifier
                    && item.result.bookURL == normalized.bookURL
            )
        }
    }

    private func discoverRelatedSeasonsIfNeeded() {
        seasonSearchTask?.cancel()
        guard isVideoTarget else {
            relatedSeasons = []
            return
        }
        let target = activeResult
        let parsed = DramaSeriesSeasonMatcher.parse(target.title)
        guard parsed.normalizedBaseKey.count >= 2,
              let provider = matchingLegadoProvider else {
            return
        }
        if let first = relatedSeasons.first,
           first.parsed.normalizedBaseKey == parsed.normalizedBaseKey,
           relatedSeasons.contains(where: { $0.result.bookURL == target.bookURL && $0.result.sourceIdentifier == target.sourceIdentifier }) {
            return
        }
        isLoadingSeasons = true
        seasonSearchTask = Task {
            defer { isLoadingSeasons = false }
            let candidates = (try? await provider.search(keyword: parsed.baseTitle)) ?? []
            guard !Task.isCancelled,
                  activeResult.bookURL == target.bookURL,
                  activeResult.sourceIdentifier == target.sourceIdentifier else { return }
            relatedSeasons = DramaSeriesSeasonMatcher.extractRelatedSeasons(for: target, from: candidates)
        }
    }

    private var alternateSourcesCard: some View {
        styledCardContainer(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("切换书源（已聚合 \(discoveredSources.count) 个）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)
                    Spacer()
                    Button("全网找源 ›") {
                        showSourcePicker = true
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .buttonStyle(.plain)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(discoveredSources) { candidate in
                            let isSelected = candidate.sourceIdentifier == activeResult.sourceIdentifier
                                && candidate.bookURL == activeResult.bookURL
                            Button {
                                guard !isSelected else { return }
                                switchSource(to: candidate)
                            } label: {
                                Text(candidate.sourceName)
                                    .font(.caption.weight(isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkPrimary)
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 32)
                                    .background(isSelected ? palette.primaryButtonBg : palette.cardElevated, in: Capsule())
                                    .overlay(Capsule().strokeBorder(isSelected ? .clear : palette.cardBorder, lineWidth: 0.7))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Bottom Floating iOS 27 Liquid Glass Dock

    private var bottomLiquidGlassDock: some View {
        HStack(spacing: 8) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                if ensureBookInShelf() != nil {
                    withAnimation(AppMotion.snappy) { shelfFeedback = "已加入书架" }
                }
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: existingBook == nil ? "books.vertical.fill" : "checkmark.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                    Text(existingBook == nil ? "加入书架" : "已在书架")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundStyle(existingBook == nil ? palette.inkPrimary : palette.accent)
                .frame(minWidth: 58, minHeight: 46)
                .contentShape(Rectangle())
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.94))
            .disabled(existingBook != nil)

            if !isMangaTarget && !isVideoTarget && !isAudioTarget {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                    launchTTSFromDetail()
                } label: {
                    VStack(spacing: 2) {
                        if isStartingTTS {
                            ProgressView().controlSize(.mini).frame(height: 18)
                        } else {
                            Image(systemName: "headphones")
                                .font(.system(size: 16, weight: .semibold))
                        }
                        Text("听书")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(palette.inkPrimary)
                    .frame(minWidth: 50, minHeight: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.94))
                .disabled(isStartingTTS)
            }

            Button {
                openPrimaryDestination()
            } label: {
                Label(primaryOpenLabel, systemImage: primaryOpenIcon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(palette.primaryButtonBg, in: Capsule())
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.97))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .liquidGlassSurface(palette, in: Capsule())
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private var topMoreMenu: some View {
        Menu {
            Button {
                showCustomizer = true
            } label: {
                Label("自定义详情页（CSS / 模板）", systemImage: "slider.horizontal.3")
            }

            Button {
                toggleQuickLayoutPreset()
            } label: {
                let next: BookDetailLayoutStyle = resolvedStyle.layoutStyle == .bento ? .centered : .bento
                Label("切换为「\(next.displayName)」", systemImage: next.systemIcon)
            }

            Button {
                triggerManualTOCReload()
            } label: {
                Label("刷新详情与目录", systemImage: "arrow.clockwise")
            }

            Button {
                UIPasteboard.general.string = "\(activeResult.title) - \(activeResult.author)"
                withAnimation(AppMotion.snappy) { shelfFeedback = "已复制书名与作者" }
            } label: {
                Label("复制书名与作者", systemImage: "doc.on.doc")
            }

            if let src = matchingLegadoSource,
               !(src.loginUi?.isEmpty ?? true) || !(src.loginUrl?.isEmpty ?? true) {
                Divider()
                Button {
                    showSourceLogin = true
                } label: {
                    Label("书源登录 / 配置", systemImage: "person.badge.key")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.body.weight(.medium))
                .foregroundStyle(palette.inkPrimary)
        }
        .accessibilityLabel("更多详情页操作")
    }

    // MARK: - Shared UI Sub-helpers

    @ViewBuilder
    private var authorActionLabel: some View {
        let name = activeResult.author.isEmpty ? "佚名" : activeResult.author
        if matchingLegadoProvider?.supportsAuthorCallback == true {
            Button {
                triggerDetailCallback(event: "clickAuthor")
            } label: {
                HStack(spacing: 3) {
                    Text(name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.accent)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.accent.opacity(0.75))
                }
            }
            .buttonStyle(.plain)
        } else {
            Text(name)
                .font(.subheadline)
                .foregroundStyle(palette.inkSecondary)
        }
    }

    private func rankBadgePill(_ text: String, style: ResolvedBookDetailStyle) -> some View {
        let bg = BookDetailCSSResolver.color(from: style.rankBadgeBackgroundHex) ?? palette.accent.opacity(0.15)
        let fg = BookDetailCSSResolver.color(from: style.rankBadgeTextHex) ?? palette.accent
        return Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .background(bg, in: Capsule())
    }

    private func compactChip(_ text: String, highlighted: Bool) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(highlighted ? palette.accent : palette.inkSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(highlighted ? palette.accent.opacity(0.12) : palette.cardElevated, in: Capsule())
            .lineLimit(1)
    }

    private func styledCardContainer<Content: View>(
        padding: CGFloat = 16,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let customBg = BookDetailCSSResolver.color(from: resolvedStyle.cardBackgroundHex)
        let customBorder = BookDetailCSSResolver.color(from: resolvedStyle.cardBorderHex)
        let customBorderWidth = resolvedStyle.cardBorderWidth

        return Group {
            if let customBg {
                content()
                    .padding(padding)
                    .background(customBg, in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                            .strokeBorder(customBorder ?? palette.cardBorder, lineWidth: customBorderWidth ?? 0.7)
                    )
            } else {
                content()
                    .padding(padding)
                    .studyCard(palette, cornerRadius: cardRadius, showOrnament: false)
                    .overlay {
                        if let customBorder {
                            RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                                .strokeBorder(customBorder, lineWidth: customBorderWidth ?? 1.0)
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
    }

    private struct MetricDisplayItem {
        let id: BookDetailMetricID
        let primary: String
        let secondary: String
        let inlineNote: String?
    }

    private func metricDisplayItems(style: ResolvedBookDetailStyle) -> [MetricDisplayItem] {
        var items: [MetricDisplayItem] = []
        if style.isMetricVisible(.words), let words = detailWordCount, !words.isEmpty {
            items.append(MetricDisplayItem(id: .words, primary: words, secondary: detailStatus ?? "字数", inlineNote: detailStatus))
        }
        if style.isMetricVisible(.chapters) {
            let countText = chapters.isEmpty ? (isLoadingChapters ? "…" : "--") : "\(chapters.count)章"
            items.append(MetricDisplayItem(id: .chapters, primary: countText, secondary: "全部目录", inlineNote: nil))
        }
        if style.isMetricVisible(.sources) {
            let srcPrimary = discoveredSources.count > 1 ? "\(discoveredSources.count)个书源" : activeResult.sourceName
            items.append(MetricDisplayItem(id: .sources, primary: srcPrimary, secondary: "点击换源", inlineNote: nil))
        }
        if style.isMetricVisible(.status) {
            if let book = existingBook, book.currentChapterIndex > 0 {
                items.append(MetricDisplayItem(id: .status, primary: "第\(book.currentChapterIndex + 1)章", secondary: "阅读进度", inlineNote: nil))
            } else {
                items.append(MetricDisplayItem(id: .status, primary: detailStatus ?? mediaKindLabel, secondary: existingBook == nil ? "未入架" : "已在书架", inlineNote: nil))
            }
        }
        return items
    }

    private struct QuickTOCItem {
        let position: Int
        let badge: String
        let chapter: ChapterMeta
        let isLatest: Bool
    }

    private func quickTOCPreviewEntries(limit: Int) -> [QuickTOCItem] {
        guard limit > 0, !chapters.isEmpty else { return [] }
        if chapters.count <= limit {
            return chapters.enumerated().map { idx, ch in
                QuickTOCItem(position: idx, badge: String(format: "%02d", idx + 1), chapter: ch, isLatest: idx == chapters.count - 1)
            }
        }
        let headCount = max(1, limit - 1)
        var result: [QuickTOCItem] = chapters.prefix(headCount).enumerated().map { idx, ch in
            QuickTOCItem(position: idx, badge: String(format: "%02d", idx + 1), chapter: ch, isLatest: false)
        }
        let lastIdx = chapters.count - 1
        result.append(QuickTOCItem(position: lastIdx, badge: "最新", chapter: chapters[lastIdx], isLatest: true))
        return result
    }

    private var detailCover: some View {
        Color.clear
            .overlay {
                if let cover = activeResult.coverURL, !cover.isEmpty {
                    CachedCoverImage(urlString: cover, referer: activeResult.sourceIdentifier) {
                        detailCoverPlaceholder
                    }
                } else {
                    detailCoverPlaceholder
                }
            }
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(AppSkinPalette.covers.highlight.opacity(0.18), lineWidth: 0.6)
            )
            .shadow(color: palette.shelfShadow, radius: 8, y: 4)
    }

    private var detailCoverPlaceholder: some View {
        let cloth = AppSkinPalette.covers.cloth(for: activeResult.title)
        return LinearGradient(colors: [cloth.top, cloth.bottom], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                Text(String(activeResult.title.prefix(1)))
                    .font(.bookSerif(size: 30, weight: .bold))
                    .foregroundStyle(AppSkinPalette.covers.titleInk)
            }
    }

    // MARK: - Actions & Data Loading

    private func switchSource(to candidate: SearchBookResult) {
        tocLoadTask?.cancel()
        tocLoadGeneration = UUID()
        withAnimation(AppMotion.snappy) {
            activeResult = candidate
            let seedMeta = LegadoBookInfoMetadata(kind: candidate.kind, wordCount: candidate.wordCount)
            detailWordCount = candidate.wordCount
            detailStatus = seedMeta.parsedStatus
            detailRankBadge = seedMeta.parsedRankBadge
            detailKindTags = seedMeta.displayTags
            chapters = []
            errorMessage = nil
            shelfFeedback = nil
            isLoadingChapters = false
        }
    }

    private func toggleQuickLayoutPreset() {
        withAnimation(AppMotion.fluid) {
            var config = detailConfig
            config.layoutStyle = resolvedStyle.layoutStyle == .bento ? .centered : .bento
            var targetPack = themeManager.activePack
            if targetPack.isBuiltIn {
                guard let cloned = try? themeManager.duplicatePack(
                    targetPack,
                    name: "\(targetPack.name)·详情定制",
                    activateGlobal: true
                ) else { return }
                targetPack = cloned
            }
            targetPack.bookDetail = config
            _ = themeManager.updatePack(targetPack, pruneOrphans: false)
        }
    }

    private func triggerAICharacterAnalysis() {
        guard !isLoadingAI else { return }
        isLoadingAI = true
        aiErrorMessage = nil
        let key = aiCacheKey
        let title = activeResult.title
        let author = activeResult.author
        let intro = activeResult.intro
        let tags = detailKindTags
        let titles = chapters.prefix(12).map(\.title)

        Task {
            do {
                let analysis = try await BookDetailAICharacterService.shared.analyze(
                    cacheKey: key,
                    title: title,
                    author: author,
                    intro: intro,
                    tags: tags,
                    chapterTitles: titles
                )
                aiAnalysis = analysis
            } catch {
                aiErrorMessage = error.localizedDescription
            }
            isLoadingAI = false
        }
    }

    private func openPrimaryDestination() {
        guard let book = prepareBookForOpen() else { return }
        if book.isAudioBook || isAudioTarget {
            ttsPlayer.startAudioBook(
                book: book,
                modelContext: modelContext,
                settings: settings,
                apiConfig: apiConfig.snapshot
            )
            showAudioPlayer = true
        } else if book.isMangaBook || isMangaTarget {
            mangaBook = book
        } else if book.isVideoBook || isVideoTarget {
            videoBook = book
        } else {
            readerBook = book
        }
    }

    private func launchTTSFromDetail() {
        guard !isStartingTTS, let book = prepareBookForOpen() else { return }
        isStartingTTS = true
        Task {
            defer { isStartingTTS = false }
            if book.chapters.isEmpty && !chapters.isEmpty {
                attachChapters(chapters, to: book)
            }
            if book.chapters.isEmpty {
                await loadChapters(preserveExistingChaptersOnError: false)
                if !chapters.isEmpty { attachChapters(chapters, to: book) }
            }
            let ordered = book.sortedChapters
            let idx = min(max(0, book.currentChapterIndex), max(0, ordered.count - 1))
            guard ordered.indices.contains(idx) else {
                shelfFeedback = "暂未获取到可朗读的章节"
                return
            }
            let targetChapter = ordered[idx]
            var text = targetChapter.cachedContent ?? ""
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let descriptor = BookDescriptor(book: book)
                let meta = ChapterMeta(index: targetChapter.index, title: targetChapter.title, url: targetChapter.url, byteOffset: targetChapter.byteOffset, byteLength: targetChapter.byteLength)
                do {
                    switch book.sourceType {
                    case .customAPI:
                        text = try await CustomAPIProvider(config: apiConfig.snapshot).fetchContent(for: descriptor, chapter: meta)
                    case .legadoSource, .legadoAudio, .legadoManga, .legadoVideo:
                        if let provider = matchingLegadoProvider {
                            text = try await provider.fetchContent(for: descriptor, chapter: meta)
                        }
                    default:
                        break
                    }
                    if !text.isEmpty {
                        targetChapter.cachedContent = text
                        try? modelContext.save()
                    }
                } catch {
                    shelfFeedback = "拉取朗读正文失败：\(error.localizedDescription)"
                    return
                }
            }
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                shelfFeedback = "本章正文为空，无法开始听书"
                return
            }
            ttsPlayer.startBookPlayback(
                book: book,
                chapters: ordered,
                chapterIndex: idx,
                chapterTitle: targetChapter.title,
                text: text,
                modelContext: modelContext,
                settings: settings,
                apiConfigSnapshot: apiConfig.snapshot,
                startingAt: 0
            )
            showAudioPlayer = true
        }
    }

    private func triggerDetailCallback(event: String) {
        guard let provider = matchingLegadoProvider else { return }
        let descriptor = BookDescriptor(
            id: existingBook?.id ?? existingPreviewBook?.id ?? UUID(),
            title: activeResult.title,
            sourceType: resolvedTargetSourceType,
            sourceIdentifier: activeResult.sourceIdentifier,
            bookURL: activeResult.bookURL,
            tocURL: activeResult.tocURL.isEmpty ? (existingBook?.tocURL ?? existingPreviewBook?.tocURL ?? "") : activeResult.tocURL
        )
        Task {
            _ = try? await provider.runContentCallback(event: event, book: descriptor)
        }
    }

    private func openAtChapter(_ index: Int) {
        guard let book = prepareBookForOpen() else { return }
        let safeIdx = max(0, min(index, max(0, book.totalChapters - 1)))
        book.currentChapterIndex = safeIdx
        book.currentCharOffset = 0
        book.lastReadAt = .now
        try? modelContext.save()
        if book.isAudioBook {
            ttsPlayer.startAudioBook(
                book: book,
                chapterIndex: safeIdx,
                resumeSeconds: 0,
                modelContext: modelContext,
                settings: settings,
                apiConfig: apiConfig.snapshot
            )
            showAudioPlayer = true
        } else if book.isMangaBook {
            mangaBook = book
        } else if book.isVideoBook {
            videoBook = book
        } else {
            readerBook = book
        }
    }

    private func triggerManualTOCReload() {
        tocLoadTask?.cancel()
        tocLoadTask = Task {
            await loadChapters(preserveExistingChaptersOnError: false)
        }
    }

    private func loadChapters(preserveExistingChaptersOnError: Bool) async {
        let generation = UUID()
        tocLoadGeneration = generation
        isLoadingChapters = true
        errorMessage = nil
        defer {
            if tocLoadGeneration == generation {
                isLoadingChapters = false
            }
        }

        let target = activeResult
        let descriptor = BookDescriptor(
            id: UUID(),
            title: target.title,
            sourceType: target.sourceType,
            sourceIdentifier: target.sourceIdentifier,
            bookURL: target.bookURL,
            tocURL: target.tocURL
        )

        do {
            let fetched: [ChapterMeta]
            var fetchedBookInfo: LegadoBookInfoMetadata?
            switch target.sourceType {
            case .customAPI:
                fetched = try await CustomAPIProvider(config: apiConfig.snapshot).fetchChapters(for: descriptor)
            case .legadoSource, .legadoAudio, .legadoManga, .legadoVideo:
                guard let source = matchingLegadoSource else {
                    throw BookProviderError.notConfigured("未找到对应的书源 3.0 配置")
                }
                let loaded = try await LegadoProvider(source: source).fetchChaptersAndBookInfo(for: descriptor)
                fetched = loaded.chapters
                fetchedBookInfo = loaded.bookInfo
            case .localTXT, .localEPUB, .localAudio, .localPDF, .localCBZ:
                fetched = []
            }
            guard !Task.isCancelled, tocLoadGeneration == generation else { return }
            if !fetched.isEmpty || !preserveExistingChaptersOnError {
                chapters = fetched
            }
            if let info = fetchedBookInfo {
                let mergedIntro = (info.intro?.isEmpty == false) ? info.intro! : activeResult.intro
                let mergedAuthor = (info.author?.isEmpty == false) ? info.author! : activeResult.author
                let mergedLatest = (info.lastChapter?.isEmpty == false) ? info.lastChapter : activeResult.latestChapter
                let mergedCover = (info.coverURL?.isEmpty == false) ? info.coverURL : activeResult.coverURL
                let mergedTocURL = (info.tocURL?.isEmpty == false) ? info.tocURL! : activeResult.tocURL
                activeResult = SearchBookResult(
                    id: activeResult.id,
                    title: activeResult.title,
                    author: mergedAuthor,
                    intro: mergedIntro,
                    coverURL: mergedCover,
                    bookURL: activeResult.bookURL,
                    tocURL: mergedTocURL,
                    latestChapter: mergedLatest,
                    sourceName: activeResult.sourceName,
                    sourceIdentifier: activeResult.sourceIdentifier,
                    sourceType: resolvedTargetSourceType
                )
                if let words = info.wordCount, !words.isEmpty {
                    detailWordCount = words
                }
                if let status = info.parsedStatus {
                    detailStatus = status
                }
                if let badge = info.parsedRankBadge {
                    detailRankBadge = badge
                }
                if !info.displayTags.isEmpty {
                    detailKindTags = info.displayTags
                }
            }

            if let existing = existingBook ?? existingPreviewBook {
                syncMetadataIfNeeded(existing)
            }
        } catch is CancellationError {
            // View dismissed or switched source before completion
        } catch {
            guard tocLoadGeneration == generation else { return }
            if !preserveExistingChaptersOnError {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func prepareBookForOpen() -> Book? {
        if let existing = existingBook {
            syncMetadataIfNeeded(existing)
            return existing
        }
        if let preview = existingPreviewBook {
            syncMetadataIfNeeded(preview)
            return preview
        }
        let created = createBookRecord(isPreviewOnly: true)
        refreshCachedLookup()
        return created
    }

    private func ensureBookInShelf() -> Book? {
        if let existing = existingBook {
            syncMetadataIfNeeded(existing)
            return existing
        }
        if let preview = existingPreviewBook {
            syncMetadataIfNeeded(preview)
            BookshelfPreviewCoordinator.promoteToBookshelf(preview, in: modelContext)
            refreshCachedLookup()
            return preview
        }
        if let created = createBookRecord(isPreviewOnly: nil) {
            BookshelfPreviewCoordinator.notifyLegadoShelfEvent("addBookShelf", for: created, in: modelContext)
            refreshCachedLookup()
            return created
        }
        return nil
    }

    private func syncMetadataIfNeeded(_ book: Book) {
        var didMutate = false
        let targetType = resolvedTargetSourceType
        if targetType != book.sourceType && targetType != .legadoSource {
            book.sourceType = targetType
            didMutate = true
        }
        if book.sourceType == .legadoSource && resolvedTargetSourceType != .legadoSource {
            book.sourceType = resolvedTargetSourceType
            didMutate = true
        }
        if book.tocURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !activeResult.tocURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            book.tocURL = activeResult.tocURL
            didMutate = true
        }
        if book.author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !activeResult.author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            book.author = activeResult.author
            didMutate = true
        }
        let persistedIntro = BookDetailUseWebIntroHelper.plainText(from: activeResult.intro)
        if book.intro.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !persistedIntro.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            book.intro = persistedIntro
            didMutate = true
        }
        if (book.coverRemoteURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true),
           let cover = activeResult.coverURL,
           !cover.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            book.coverRemoteURL = cover
            didMutate = true
        }
        if book.chapters.isEmpty && !chapters.isEmpty {
            attachChapters(chapters, to: book)
        } else if didMutate {
            try? modelContext.save()
        }
    }

    private func createBookRecord(isPreviewOnly: Bool?) -> Book? {
        let book = Book(
            title: activeResult.title,
            author: activeResult.author,
            intro: BookDetailUseWebIntroHelper.plainText(from: activeResult.intro),
            sourceType: resolvedTargetSourceType,
            sourceIdentifier: activeResult.sourceIdentifier,
            bookURL: activeResult.bookURL,
            tocURL: activeResult.tocURL,
            coverRemoteURL: activeResult.coverURL,
            totalChapters: chapters.count,
            isPreviewOnly: isPreviewOnly
        )
        modelContext.insert(book)
        for meta in chapters {
            let chapter = Chapter(
                index: meta.index,
                title: meta.title,
                url: meta.url,
                byteOffset: meta.byteOffset,
                byteLength: meta.byteLength,
                book: book
            )
            modelContext.insert(chapter)
        }
        do {
            try modelContext.save()
            return book
        } catch {
            modelContext.delete(book)
            shelfFeedback = "打开书籍失败：\(error.localizedDescription)"
            return nil
        }
    }

    private func attachChapters(_ metas: [ChapterMeta], to book: Book) {
        for meta in metas {
            let chapter = Chapter(
                index: meta.index,
                title: meta.title,
                url: meta.url,
                byteOffset: meta.byteOffset,
                byteLength: meta.byteLength,
                book: book
            )
            modelContext.insert(chapter)
        }
        book.totalChapters = metas.count
        book.recalculateUnreadChapters()
        try? modelContext.save()
    }
}
