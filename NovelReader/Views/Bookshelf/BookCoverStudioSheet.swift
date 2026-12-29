import ImageIO
import PhotosUI
import SwiftData
import SwiftUI
import UIKit

/// Unified Cover Studio for a single book:
/// 1) Book Source original covers, 2) Web / Book DB image search,
/// 3) Pasteboard / Image URL / Photo Library, 4) AI cover art + native title typography.
struct BookCoverStudioSheet: View {
    enum ModeTab: String, CaseIterable, Identifiable {
        case bookSource = "书源原封"
        case webSearch = "全网搜图"
        case pasteAndAlbum = "贴图/相册"
        case aiGenerate = "AI 生成"

        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager

    @Query(filter: #Predicate<BookSourceRecord> { $0.enabled }, sort: \BookSourceRecord.updatedAt, order: .reverse)
    private var enabledBookSources: [BookSourceRecord]

    let book: Book

    @State private var selectedTab: ModeTab = .bookSource
    @State private var searchQuery: String = ""
    @State private var sourceCandidates: [CoverCandidate] = []
    @State private var webCandidates: [CoverCandidate] = []
    @State private var isSearchingSource = false
    @State private var isSearchingWeb = false
    @State private var hasSearchedSource = false
    @State private var hasSearchedWeb = false

    @State private var stagedRawImage: UIImage?
    @State private var stagedOverlayStyle: CoverTitleOverlayStyle = .artworkOnly
    @State private var stagedSourceNote: String = ""
    @State private var isDownloadingCandidate = false
    @State private var statusBanner: String?
    @State private var errorMessage: String?

    @State private var urlInput: String = ""
    @State private var selectedPhotoItem: PhotosPickerItem?

    @State private var aiConfig = AICoverConfigStore.shared
    @State private var aiArtStyle: AICoverArtStyle = AICoverConfigStore.shared.defaultArtStyle
    @State private var aiOverlayStyle: CoverTitleOverlayStyle = AICoverConfigStore.shared.defaultOverlayStyle
    @State private var aiExtraHint: String = ""
    @State private var aiUseCompanionDistill = true
    @State private var isGeneratingAI = false
    @State private var aiTask: Task<Void, Never>?
    @State private var showAIConfigPanel = false
    @State private var stagedImageToken = UUID()
    @State private var cachedCompositePreview: UIImage?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var renderedPreviewImage: UIImage? {
        guard let raw = stagedRawImage else { return nil }
        if stagedOverlayStyle == .artworkOnly {
            return raw
        }
        return cachedCompositePreview ?? raw
    }

    private var compositePreviewKey: String {
        "\(stagedImageToken.uuidString)|\(stagedOverlayStyle.rawValue)"
    }

    var body: some View {
        NavigationStack {
            AnyView(
                ZStack {
                    StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            previewHeaderCard

                            if let statusBanner {
                                statusBannerView(statusBanner, isError: false)
                            }
                            if let errorMessage {
                                statusBannerView(errorMessage, isError: true)
                            }

                            modePickerStrip

                            activeTabContent
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }
            )
            .navigationTitle("封面工坊")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        aiTask?.cancel()
                        dismiss()
                    }
                }
                if stagedRawImage != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("应用封面") {
                            applyStagedCover()
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
            .task {
                if searchQuery.isEmpty {
                    searchQuery = BookCoverQueryCleaner.cleanTitle(book.title)
                }
                if !hasSearchedSource {
                    await runBookSourceSearch()
                }
            }
            .onChange(of: selectedTab) { _, newTab in
                if newTab == .webSearch && !hasSearchedWeb {
                    Task { await runWebSearch() }
                }
                if newTab == .aiGenerate && !aiConfig.isConfigured {
                    showAIConfigPanel = true
                }
            }
            .task(id: compositePreviewKey) {
                guard let raw = stagedRawImage, stagedOverlayStyle != .artworkOnly else {
                    cachedCompositePreview = nil
                    return
                }
                let title = book.title
                let author = book.author
                let style = stagedOverlayStyle
                let rendered = await Task.detached(priority: .userInitiated) {
                    BookCoverStudioService.renderCompositeCover(
                        artwork: raw,
                        title: title,
                        author: author,
                        style: style
                    )
                }.value
                if !Task.isCancelled {
                    cachedCompositePreview = rendered
                }
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let img = await Task.detached(priority: .userInitiated, operation: {
                           Self.downsampledCoverImage(from: data, maxPixelSize: 1200)
                       }).value {
                        stageImage(img, overlay: .artworkOnly, note: "相册图片")
                    } else {
                        errorMessage = "无法读取所选相册图片"
                    }
                    selectedPhotoItem = nil
                }
            }
            .onDisappear {
                aiTask?.cancel()
            }
        }
    }

    // MARK: - Top Preview Card

    private var previewHeaderCard: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                if let preview = renderedPreviewImage {
                    Image(uiImage: preview)
                        .resizable()
                        .scaledToFill()
                } else {
                    BookCardCoverPreview(book: book, palette: palette)
                }

                if isDownloadingCandidate || isGeneratingAI {
                    Rectangle()
                        .fill(palette.cardSurface.opacity(0.68))
                    ProgressView()
                        .tint(palette.accent)
                }
            }
            .frame(width: 88, height: 118)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(palette.cardBorder, lineWidth: max(0.8, palette.cardBorderWidth))
            )

            VStack(alignment: .leading, spacing: 6) {
                Text(book.title)
                    .font(.headline)
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(2)

                Text(book.author.isEmpty ? "本地导入书籍" : book.author)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)

                if !stagedSourceNote.isEmpty {
                    Text("待应用：\(stagedSourceNote)")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.accent)
                        .lineLimit(1)
                } else {
                    Text(BookCoverStudioService.isMissingCover(book) ? "当前无封面，可从下方一键补齐" : "已有封面，选择新图即可预览替换")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(2)
                }

                Spacer(minLength: 2)

                HStack(spacing: 8) {
                    if stagedRawImage != nil {
                        Button {
                            applyStagedCover()
                        } label: {
                            Text("应用此封面")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.primaryButtonFg)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 36)
                                .background(palette.primaryButtonBg, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    if book.coverLocalPath != nil {
                        Button {
                            BookCoverStudioService.clearCustomCover(for: book, modelContext: modelContext)
                            stagedRawImage = nil
                            stagedSourceNote = ""
                            statusBanner = "已恢复默认精装书封"
                        } label: {
                            Text("恢复默认")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.inkSecondary)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 36)
                                .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    private func statusBannerView(_ text: String, isError: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(isError ? palette.inkPrimary : palette.accent)
            Text(text)
                .font(.caption)
                .foregroundStyle(palette.inkPrimary)
                .lineLimit(3)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .studyCard(palette, cornerRadius: 12)
    }

    private var modePickerStrip: some View {
        HStack(spacing: 6) {
            ForEach(ModeTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    withAnimation(AppMotion.snappy) {
                        selectedTab = tab
                    }
                } label: {
                    Text(tab.rawValue)
                        .font(.caption.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background {
                            if isSelected {
                                Capsule().fill(palette.primaryButtonBg)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .liquidGlassSurface(palette, in: Capsule())
    }

    @ViewBuilder
    private var activeTabContent: some View {
        switch selectedTab {
        case .bookSource:
            CoverCandidateSearchSection(
                query: $searchQuery,
                placeholder: "输入书名搜索已启用书源封面",
                candidates: sourceCandidates,
                isLoading: isSearchingSource,
                emptyTitle: enabledBookSources.isEmpty ? "尚未启用任何书源" : "未在已启用书源搜到封面",
                emptySubtitle: enabledBookSources.isEmpty
                    ? "可先在「设置 → 开源书源」导入书源，或切换「全网搜图 / AI 生成」"
                    : "可精简书名重试，或切换「全网搜图」「AI 生成」",
                palette: palette,
                onSearch: { Task { await runBookSourceSearch() } },
                onSelect: { candidate in Task { await selectCandidate(candidate) } }
            )
        case .webSearch:
            CoverCandidateSearchSection(
                query: $searchQuery,
                placeholder: "输入书名搜全网封面（图搜 + 图书库）",
                candidates: webCandidates,
                isLoading: isSearchingWeb,
                emptyTitle: "暂未检索到网络封面",
                emptySubtitle: "部分网络图源可能限流，可改用「贴图/相册」直接粘贴图片或链接",
                palette: palette,
                onSearch: { Task { await runWebSearch() } },
                onSelect: { candidate in Task { await selectCandidate(candidate) } }
            )
        case .pasteAndAlbum:
            CoverPasteAndAlbumSection(
                urlInput: $urlInput,
                selectedPhotoItem: $selectedPhotoItem,
                isDownloading: isDownloadingCandidate,
                palette: palette,
                onPasteImage: handlePasteboardImage,
                onPasteURLAndFetch: handlePasteboardURL,
                onDownloadTypedURL: { Task { await downloadTypedURL() } }
            )
        case .aiGenerate:
            CoverAIGenerateSection(
                config: aiConfig,
                artStyle: $aiArtStyle,
                overlayStyle: $aiOverlayStyle,
                extraHint: $aiExtraHint,
                useCompanionDistill: $aiUseCompanionDistill,
                showConfigPanel: $showAIConfigPanel,
                isGenerating: isGeneratingAI,
                hasGeneratedArtwork: stagedRawImage != nil,
                palette: palette,
                onOverlayChanged: { newOverlay in
                    aiConfig.defaultOverlayStyle = newOverlay
                    if stagedRawImage != nil {
                        stagedOverlayStyle = newOverlay
                    }
                },
                onGenerate: startAIGeneration,
                onCancel: {
                    aiTask?.cancel()
                    isGeneratingAI = false
                }
            )
        }
    }

    // MARK: - Actions

    private func stageImage(_ image: UIImage, overlay: CoverTitleOverlayStyle, note: String) {
        stagedRawImage = image
        stagedOverlayStyle = overlay
        stagedImageToken = UUID()
        cachedCompositePreview = nil
        stagedSourceNote = note
        errorMessage = nil
        statusBanner = nil
    }

    private func applyStagedCover() {
        guard let finalImage = renderedPreviewImage else { return }
        do {
            _ = try BookCoverStudioService.applyCoverImage(finalImage, to: book, modelContext: modelContext)
            LegadoUIBridge.shared.showToast("已更新《\(book.title)》封面", long: false)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func runBookSourceSearch() async {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isSearchingSource = true
        hasSearchedSource = true
        errorMessage = nil
        let parsed = enabledBookSources.compactMap(\.parsedSource)
        let results = await BookCoverStudioService.searchBookSourceCovers(
            keyword: q,
            bookAuthor: book.author,
            sources: parsed,
            maxSources: 10
        )
        sourceCandidates = results
        isSearchingSource = false
    }

    private func runWebSearch() async {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isSearchingWeb = true
        hasSearchedWeb = true
        errorMessage = nil
        let results = await BookCoverStudioService.searchWebCovers(
            keyword: q,
            bookAuthor: book.author
        )
        webCandidates = results
        isSearchingWeb = false
    }

    private func selectCandidate(_ candidate: CoverCandidate) async {
        isDownloadingCandidate = true
        errorMessage = nil
        defer { isDownloadingCandidate = false }
        do {
            let img = try await BookCoverStudioService.downloadImage(
                from: candidate.imageURL,
                referer: candidate.referer
            )
            stageImage(img, overlay: .artworkOnly, note: "\(candidate.sourceLabel) · \(candidate.title)")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func handlePasteboardImage() {
        if let img = UIPasteboard.general.image {
            stageImage(img, overlay: .artworkOnly, note: "剪贴板图片")
            statusBanner = "已读取剪贴板图片，点右上角「应用封面」即可保存"
        } else if let str = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                  str.hasPrefix("http://") || str.hasPrefix("https://") {
            urlInput = str
            Task { await downloadTypedURL() }
        } else {
            errorMessage = "剪贴板里没有图片或图片链接，请先在浏览器/相册中复制图片"
        }
    }

    private func handlePasteboardURL() {
        guard let str = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !str.isEmpty else {
            errorMessage = "剪贴板为空"
            return
        }
        urlInput = str
        Task { await downloadTypedURL() }
    }

    private func downloadTypedURL() async {
        let trimmed = urlInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "请先输入或粘贴图片链接"
            return
        }
        isDownloadingCandidate = true
        errorMessage = nil
        defer { isDownloadingCandidate = false }
        do {
            let img = try await BookCoverStudioService.downloadImage(from: trimmed)
            stageImage(img, overlay: .artworkOnly, note: "网络图片链接")
            statusBanner = "图片已拉取，点「应用封面」即可生效"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func startAIGeneration() {
        guard let resolved = aiConfig.resolvedConfig() else {
            showAIConfigPanel = true
            errorMessage = BookCoverStudioError.aiNotConfigured.localizedDescription
            return
        }
        aiConfig.defaultArtStyle = aiArtStyle
        aiConfig.defaultOverlayStyle = aiOverlayStyle
        aiTask?.cancel()
        isGeneratingAI = true
        errorMessage = nil
        statusBanner = nil

        let title = book.title
        let author = book.author
        let style = aiArtStyle
        let overlay = aiOverlayStyle
        let hint = aiExtraHint
        let distill = aiUseCompanionDistill
        let excerpt = BookCoverStudioService.extractSafeBookExcerpt(for: book)

        aiTask = Task {
            defer { isGeneratingAI = false }
            let prompt = await BookCoverStudioService.distillVisualPromptIfAvailable(
                title: title,
                author: author,
                excerpt: excerpt,
                style: style,
                extraHint: hint,
                useCompanionAI: distill
            )
            let safeFallback = BookCoverStudioService.buildFallbackVisualPrompt(
                title: title,
                style: style,
                extraHint: "",
                styleOnly: true
            )
            guard !Task.isCancelled else { return }
            do {
                let artwork = try await BookCoverStudioService.generateAICoverArtwork(
                    prompt: prompt,
                    styleOnlyFallbackPrompt: safeFallback,
                    config: resolved
                )
                guard !Task.isCancelled else { return }
                stageImage(artwork, overlay: overlay, note: "AI \(style.rawValue) · \(overlay.rawValue)")
                statusBanner = "底图生成完成，可自由切换下方排版模板，满意后点「应用封面」"
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
        }
    }
    nonisolated private static func downsampledCoverImage(from data: Data, maxPixelSize: Int) -> UIImage? {
        if let source = CGImageSourceCreateWithData(data as CFData, nil) {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceShouldCacheImmediately: true
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) {
                return UIImage(cgImage: cg)
            }
        }
        return UIImage(data: data)
    }
}

// MARK: - Subviews (kept as separate structs so Body stack frames stay tiny)

private struct BookCardCoverPreview: View {
    let book: Book
    let palette: AppSkinPalette

    @State private var localCoverImage: UIImage?

    var body: some View {
        Group {
            if let localImg = localCoverImage {
                Image(uiImage: localImg)
                    .resizable()
                    .scaledToFill()
            } else if let remote = book.coverRemoteURL, !remote.isEmpty {
                CachedCoverImage(urlString: remote, referer: book.sourceIdentifier) {
                    placeholder
                }
            } else {
                placeholder
            }
        }
        .task(id: "\(book.id.uuidString)|\(book.coverLocalPath ?? "")") {
            guard let localRel = book.coverLocalPath, !localRel.isEmpty else {
                localCoverImage = nil
                return
            }
            if let cached = LocalCoverImageCache.memoryImage(bookID: book.id, relativePath: localRel) {
                localCoverImage = cached
                return
            }
            let loaded = await LocalCoverImageCache.loadImage(
                bookID: book.id,
                relativePath: localRel,
                isCBZ: book.sourceType == .localCBZ
            )
            if !Task.isCancelled {
                localCoverImage = loaded
            }
        }
    }

    private var placeholder: some View {
        VStack(spacing: 6) {
            Image(systemName: "book.closed")
                .font(.title2)
                .foregroundStyle(palette.inkMuted)
            Text("暂无封面")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.cardElevated)
    }
}

private struct CoverCandidateSearchSection: View {
    @Binding var query: String
    let placeholder: String
    let candidates: [CoverCandidate]
    let isLoading: Bool
    let emptyTitle: String
    let emptySubtitle: String
    let palette: AppSkinPalette
    let onSearch: () -> Void
    let onSelect: (CoverCandidate) -> Void

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                    TextField(placeholder, text: $query)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                        .submitLabel(.search)
                        .onSubmit(onSearch)
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .studyCard(palette, cornerRadius: 12)

                Button(action: onSearch) {
                    Text("搜索")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isLoading)
            }

            if isLoading {
                HStack(spacing: 10) {
                    ProgressView().tint(palette.accent)
                    Text("正在检索高清封面候选…")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
                .studyCard(palette, cornerRadius: 16)
            } else if candidates.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.title2)
                        .foregroundStyle(palette.inkMuted)
                    Text(emptyTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text(emptySubtitle)
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 30)
                .padding(.horizontal, 16)
                .studyCard(palette, cornerRadius: 16)
            } else {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(candidates) { item in
                        Button {
                            onSelect(item)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                CachedCoverImage(urlString: item.imageURL, referer: item.referer) {
                                    ZStack {
                                        palette.cardElevated
                                        ProgressView().controlSize(.small)
                                    }
                                }
                                .frame(height: 146)
                                .frame(maxWidth: .infinity)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(palette.cardBorder, lineWidth: 0.7)
                                )

                                Text(item.title)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)

                                Text(item.sourceLabel)
                                    .font(.system(size: 10))
                                    .foregroundStyle(palette.inkMuted)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
                .lightweightStudySurface(palette, cornerRadius: 16)
            }
        }
    }
}

private struct CoverPasteAndAlbumSection: View {
    @Binding var urlInput: String
    @Binding var selectedPhotoItem: PhotosPickerItem?
    let isDownloading: Bool
    let palette: AppSkinPalette
    let onPasteImage: () -> Void
    let onPasteURLAndFetch: () -> Void
    let onDownloadTypedURL: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button(action: onPasteImage) {
                    VStack(spacing: 8) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.title3)
                            .foregroundStyle(palette.accent)
                        Text("粘贴剪贴板图片")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("浏览器长按复制即可贴")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    .frame(maxWidth: .infinity, minHeight: 92)
                    .padding(10)
                    .studyCard(palette, cornerRadius: 14)
                }
                .buttonStyle(.plain)

                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    VStack(spacing: 8) {
                        Image(systemName: "photo.on.rectangle")
                            .font(.title3)
                            .foregroundStyle(palette.accent)
                        Text("从相册选取")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("支持 JPG / PNG / HEIC")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    .frame(maxWidth: .infinity, minHeight: 92)
                    .padding(10)
                    .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(palette.cardBorder, lineWidth: max(0.7, palette.cardBorderWidth))
                    )
                }
                .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("粘贴图片链接直下")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)

                TextField("https://example.com/cover.jpg", text: $urlInput)
                    .font(.caption)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .foregroundStyle(palette.inkPrimary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                HStack(spacing: 10) {
                    Button(action: onPasteURLAndFetch) {
                        Label("粘贴并拉取", systemImage: "link")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 12, style: .continuous), interactive: true)
                    }
                    .buttonStyle(.plain)

                    Button(action: onDownloadTypedURL) {
                        Text(isDownloading ? "拉取中…" : "下载预览")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isDownloading)
                }
            }
            .padding(14)
            .studyCard(palette, cornerRadius: 16)
        }
    }
}

private struct CoverAIGenerateSection: View {
    @Bindable var config: AICoverConfigStore
    @Binding var artStyle: AICoverArtStyle
    @Binding var overlayStyle: CoverTitleOverlayStyle
    @Binding var extraHint: String
    @Binding var useCompanionDistill: Bool
    @Binding var showConfigPanel: Bool
    let isGenerating: Bool
    let hasGeneratedArtwork: Bool
    let palette: AppSkinPalette
    let onOverlayChanged: (CoverTitleOverlayStyle) -> Void
    let onGenerate: () -> Void
    let onCancel: () -> Void

    private let companionStore = AIReadingCompanionStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 1. Collapsible API Config Card
            AICoverConfigCard(
                config: config,
                showConfigPanel: $showConfigPanel,
                palette: palette
            )

            // 2. Art Style Selector
            VStack(alignment: .leading, spacing: 10) {
                Text("画面风格（AI 只画无字底图，杜绝中文错字）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(AICoverArtStyle.allCases) { item in
                            let selected = artStyle == item
                            Button {
                                artStyle = item
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: item.iconName)
                                        .font(.caption2)
                                    Text(item.rawValue)
                                        .font(.caption.weight(selected ? .semibold : .medium))
                                }
                                .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 38)
                                .background {
                                    if selected {
                                        Capsule().fill(palette.primaryButtonBg)
                                    } else {
                                        Capsule().fill(palette.cardElevated)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                TextField("可选补充画面元素（如：雨夜孤塔、青衫剑客、红月古堡）", text: $extraHint)
                    .font(.caption)
                    .foregroundStyle(palette.inkPrimary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Toggle(isOn: $useCompanionDistill) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("结合简介与开头提炼视觉意象")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Text(companionStore.isConfigured ? "自动过滤敏感词，避免触发安全拒画" : "未配置 AI 伴读，将自动按书名与所选画风生成")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                .tint(palette.accent)
            }
            .padding(14)
            .studyCard(palette, cornerRadius: 16)

            // 3. Native Title Overlay Selector
            VStack(alignment: .leading, spacing: 10) {
                Text("原生书名排版（切换实时生效，不重耗额度）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)

                HStack(spacing: 8) {
                    ForEach(CoverTitleOverlayStyle.allCases) { item in
                        let selected = overlayStyle == item
                        Button {
                            overlayStyle = item
                            onOverlayChanged(item)
                        } label: {
                            Text(item.rawValue)
                                .font(.caption2.weight(selected ? .semibold : .medium))
                                .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity, minHeight: 38)
                                .background {
                                    if selected {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.primaryButtonBg)
                                    } else {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.cardElevated)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .studyCard(palette, cornerRadius: 16)

            // 4. Generate CTA
            HStack(spacing: 10) {
                Button(action: onGenerate) {
                    HStack(spacing: 8) {
                        if isGenerating {
                            ProgressView().tint(palette.primaryButtonFg)
                        } else {
                            Image(systemName: "sparkles")
                        }
                        Text(isGenerating ? "正在绘制封面底图…" : (hasGeneratedArtwork ? "重新生成一张" : "AI 生成封面"))
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(palette.primaryButtonFg)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isGenerating)

                if isGenerating {
                    Button(action: onCancel) {
                        Text("取消")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 48)
                            .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: true)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// Shared collapsible image-generation API configuration card used by Book Cover Studio and Character Avatar Studio.
struct AICoverConfigCard: View {
    @Bindable var config: AICoverConfigStore
    @Binding var showConfigPanel: Bool
    let palette: AppSkinPalette
    var fallbackStatusText: String? = nil

    private let companionStore = AIReadingCompanionStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(AppMotion.snappy) {
                    showConfigPanel.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Label("生图接口配置", systemImage: "key.horizontal")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer(minLength: 6)
                    Text(config.isConfigured ? config.modelName : (fallbackStatusText ?? "未配置"))
                        .font(.caption)
                        .foregroundStyle(config.isConfigured ? palette.accent : palette.inkMuted)
                        .lineLimit(1)
                    Image(systemName: showConfigPanel ? "chevron.up" : "chevron.down")
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showConfigPanel {
                aiConfigFields
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .studyCard(palette, cornerRadius: 16)
    }

    @ViewBuilder
    private var aiConfigFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            let validProfiles = companionStore.profiles.filter { companionStore.isProfileConfigured($0) }
            if !validProfiles.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Button {
                            config.linkedCompanionProfileID = ""
                        } label: {
                            Text("独立配置 Key")
                                .font(.caption2.weight(config.linkedCompanionProfileID.isEmpty ? .semibold : .regular))
                                .foregroundStyle(config.linkedCompanionProfileID.isEmpty ? palette.primaryButtonFg : palette.inkPrimary)
                                .padding(.horizontal, 10)
                                .frame(minHeight: 36)
                                .background(
                                    config.linkedCompanionProfileID.isEmpty ? palette.primaryButtonBg : palette.cardElevated,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)

                        ForEach(validProfiles) { profile in
                            let linked = config.linkedCompanionProfileID == profile.id
                            Button {
                                config.linkCompanionProfile(profile)
                            } label: {
                                Text("复用：\(profile.name)")
                                    .font(.caption2.weight(linked ? .semibold : .regular))
                                    .foregroundStyle(linked ? palette.primaryButtonFg : palette.inkPrimary)
                                    .padding(.horizontal, 10)
                                    .frame(minHeight: 36)
                                    .background(linked ? palette.primaryButtonBg : palette.cardElevated, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            Picker("生图协议", selection: $config.apiProtocol) {
                ForEach(AICoverProviderProtocol.allCases) { p in
                    Text(p.displayName).tag(p)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: config.apiProtocol) { _, newProto in
                if config.customBaseURL.isEmpty || config.customBaseURL == AICoverProviderProtocol.openAIImages.defaultBaseURL || config.customBaseURL == AICoverProviderProtocol.geminiNative.defaultBaseURL {
                    config.customBaseURL = newProto.defaultBaseURL
                }
                if config.modelName.isEmpty || config.modelName == AICoverProviderProtocol.openAIImages.defaultModelName || config.modelName == AICoverProviderProtocol.geminiNative.defaultModelName {
                    config.modelName = newProto.defaultModelName
                }
            }

            if config.linkedCompanionProfileID.isEmpty {
                TextField("接口地址（\(config.apiProtocol.endpointHint)）", text: $config.customBaseURL)
                    .font(.caption)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                SecureField("生图 API Key（存入系统 Keychain）", text: Binding(
                    get: { config.customAPIKey },
                    set: { config.customAPIKey = $0 }
                ))
                .font(.caption)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                Text("已复用 AI 伴读接口地址与 Keychain 密钥，只需填写支持生图的模型名（纯文本接口如 DeepSeek 请改用「独立配置 Key」）")
                    .font(.caption2)
                    .foregroundStyle(palette.inkSecondary)
            }

            TextField("生图模型（如 gpt-image-1 / gemini-2.5-flash-image）", text: $config.modelName)
                .font(.caption)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(.bottom, 6)
    }
}
