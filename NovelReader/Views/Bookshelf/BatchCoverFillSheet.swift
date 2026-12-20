import SwiftData
import SwiftUI
import UIKit

/// Batch cover completion sheet for all bookshelf books missing covers.
struct BatchCoverFillSheet: View {
    enum FillStrategy: String, CaseIterable, Identifiable {
        case bookSourceOnly = "书源搜原封"
        case bookSourceThenWeb = "书源优先 + 全网补漏"
        case bookSourceThenAI = "书源优先 + AI 补漏"
        case aiOnly = "全部 AI 统一生成"

        var id: String { rawValue }

        var subtitle: String {
            switch self {
            case .bookSourceOnly: return "完全免费，仅从已启用书源匹配正版原封面"
            case .bookSourceThenWeb: return "免费，书源搜不到时自动回退图书库与全网图搜"
            case .bookSourceThenAI: return "热门书拿原封，冷门/私藏书自动用 AI 补齐"
            case .aiOnly: return "按统一画风与原生书名排版批量绘制精装书封"
            }
        }

        var requiresAI: Bool {
            self == .bookSourceThenAI || self == .aiOnly
        }
    }

    enum ItemStatus: Equatable {
        case idle
        case working(String)
        case succeeded(String)
        case notFound
        case failed(String)
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager

    @Query(filter: #Predicate<BookSourceRecord> { $0.enabled }, sort: \BookSourceRecord.updatedAt, order: .reverse)
    private var enabledBookSources: [BookSourceRecord]

    let books: [Book]
    var onOpenSingleStudio: ((Book) -> Void)? = nil

    @State private var localOnly = false
    @State private var strategy: FillStrategy = .bookSourceThenWeb
    @State private var selectedIDs: Set<UUID> = []
    @State private var statuses: [UUID: ItemStatus] = [:]
    @State private var isRunning = false
    @State private var completedCount = 0
    @State private var totalPlanned = 0
    @State private var succeededCount = 0
    @State private var runTask: Task<Void, Never>?
    @State private var errorHint: String?

    @State private var aiConfig = AICoverConfigStore.shared
    @State private var aiStyle: AICoverArtStyle = AICoverConfigStore.shared.defaultArtStyle
    @State private var aiOverlay: CoverTitleOverlayStyle = AICoverConfigStore.shared.defaultOverlayStyle

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var missingCoverBooks: [Book] {
        books.filter { book in
            guard BookCoverStudioService.isMissingCover(book) else { return false }
            if localOnly {
                switch book.sourceType {
                case .localTXT, .localEPUB, .localAudio, .localPDF, .localCBZ:
                    return true
                case .customAPI, .legadoSource, .legadoAudio, .legadoManga, .legadoVideo:
                    return false
                }
            }
            return true
        }
    }

    private var activeSelectedBooks: [Book] {
        missingCoverBooks.filter { selectedIDs.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            AnyView(
                ZStack {
                    StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            strategyCard

                            if strategy.requiresAI {
                                aiOptionsCard
                            }

                            if let errorHint {
                                HStack(spacing: 8) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.caption)
                                        .foregroundStyle(palette.accent)
                                    Text(errorHint)
                                        .font(.caption)
                                        .foregroundStyle(palette.inkPrimary)
                                    Spacer(minLength: 0)
                                }
                                .padding(12)
                                .studyCard(palette, cornerRadius: 12)
                            }

                            if isRunning || completedCount > 0 {
                                progressCard
                            }

                            bookListCard
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }
            )
            .navigationTitle("批量补齐封面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        runTask?.cancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isRunning {
                        Button("停止") {
                            runTask?.cancel()
                            isRunning = false
                        }
                    } else if !activeSelectedBooks.isEmpty {
                        Button("开始补齐") {
                            startBatchFill()
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
            .onAppear {
                selectedIDs = Set(missingCoverBooks.map(\.id))
            }
            .onDisappear {
                runTask?.cancel()
            }
        }
    }

    private var strategyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("补齐策略")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Toggle("仅本地导入", isOn: $localOnly)
                    .labelsHidden()
                    .tint(palette.accent)
                    .onChange(of: localOnly) { _, _ in
                        selectedIDs = Set(missingCoverBooks.map(\.id))
                    }
                Text("仅本地")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            }

            ForEach(FillStrategy.allCases) { item in
                let isSelected = strategy == item
                Button {
                    strategy = item
                    errorHint = nil
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.rawValue)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Text(item.subtitle)
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(minHeight: 44)
                    .background(
                        isSelected ? palette.accent.opacity(0.10) : palette.cardElevated.opacity(0.6),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .disabled(isRunning)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var aiOptionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("AI 统一风格与排版", systemImage: "sparkles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text(aiConfig.isConfigured ? aiConfig.modelName : "未配置生图 API")
                    .font(.caption2)
                    .foregroundStyle(aiConfig.isConfigured ? palette.accent : palette.inkMuted)
            }

            if !aiConfig.isConfigured {
                Text("请先在任意单本「封面工坊 → AI 生成」里配置生图接口或一键复用 AI 伴读密钥。")
                    .font(.caption2)
                    .foregroundStyle(palette.inkSecondary)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(AICoverArtStyle.allCases) { item in
                        let selected = aiStyle == item
                        Button {
                            aiStyle = item
                        } label: {
                            Text(item.rawValue)
                                .font(.caption2.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                .padding(.horizontal, 10)
                                .frame(minHeight: 34)
                                .background(selected ? palette.primaryButtonBg : palette.cardElevated, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(isRunning)
                    }
                }
            }

            HStack(spacing: 6) {
                ForEach(CoverTitleOverlayStyle.allCases) { item in
                    let selected = aiOverlay == item
                    Button {
                        aiOverlay = item
                    } label: {
                        Text(item.rawValue)
                            .font(.caption2.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(
                                selected ? palette.primaryButtonBg : palette.cardElevated,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(isRunning)
                }
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(isRunning ? "正在补齐封面（\(completedCount)/\(totalPlanned)）" : "本轮完成：成功补齐 \(succeededCount)/\(totalPlanned) 本")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                if isRunning {
                    ProgressView().controlSize(.small).tint(palette.accent)
                }
            }
            ProgressView(value: Double(completedCount), total: Double(max(totalPlanned, 1)))
                .tint(palette.accent)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 14)
    }

    private var bookListCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("待补齐书籍（\(missingCoverBooks.count) 本）")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                if !missingCoverBooks.isEmpty && !isRunning {
                    Button {
                        if selectedIDs.count == missingCoverBooks.count {
                            selectedIDs.removeAll()
                        } else {
                            selectedIDs = Set(missingCoverBooks.map(\.id))
                        }
                    } label: {
                        Text(selectedIDs.count == missingCoverBooks.count ? "全不选" : "全选")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                    .buttonStyle(.plain)
                }
            }

            if missingCoverBooks.isEmpty && completedCount == 0 {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.title2)
                        .foregroundStyle(palette.accent)
                    Text("书架所有书籍都已有封面")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            } else {
                ForEach(missingCoverBooks, id: \.id) { book in
                    batchBookRow(book)
                }
            }

            if !activeSelectedBooks.isEmpty && !isRunning {
                Button {
                    startBatchFill()
                } label: {
                    Label("一键补齐选中的 \(activeSelectedBooks.count) 本", systemImage: "sparkles.rectangle.stack")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private func batchBookRow(_ book: Book) -> some View {
        let checked = selectedIDs.contains(book.id)
        let status = statuses[book.id] ?? .idle
        return HStack(spacing: 10) {
            Button {
                if checked {
                    selectedIDs.remove(book.id)
                } else {
                    selectedIDs.insert(book.id)
                }
            } label: {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .font(.body)
                    .foregroundStyle(checked ? palette.accent : palette.inkMuted)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .disabled(isRunning)

            VStack(alignment: .leading, spacing: 2) {
                Text(book.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                statusLabel(status)
            }

            Spacer(minLength: 6)

            if let onOpenSingleStudio, !isRunning {
                Button {
                    onOpenSingleStudio(book)
                } label: {
                    Text("单本选")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 32)
                        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func statusLabel(_ status: ItemStatus) -> some View {
        switch status {
        case .idle:
            Text("待补齐")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
        case .working(let phase):
            Text(phase)
                .font(.caption2)
                .foregroundStyle(palette.accent)
        case .succeeded(let source):
            Text("已补齐 · \(source)")
                .font(.caption2.weight(.medium))
                .foregroundStyle(palette.accent)
        case .notFound:
            Text("未命中候选，可点右侧「单本选」")
                .font(.caption2)
                .foregroundStyle(palette.inkSecondary)
        case .failed(let reason):
            Text("失败：\(reason)")
                .font(.caption2)
                .foregroundStyle(palette.inkSecondary)
                .lineLimit(1)
        }
    }

    // MARK: - Batch Execution

    private func startBatchFill() {
        let targets = activeSelectedBooks
        guard !targets.isEmpty else { return }

        let resolvedAI = aiConfig.resolvedConfig()
        if strategy == .aiOnly && resolvedAI == nil {
            errorHint = BookCoverStudioError.aiNotConfigured.localizedDescription
            return
        }
        if strategy == .bookSourceThenAI && resolvedAI == nil {
            errorHint = "尚未配置 AI 生图接口，本轮仅执行书源搜索；如需 AI 补漏请先在单本「封面工坊 → AI 生成」中配置。"
        } else {
            errorHint = nil
        }

        runTask?.cancel()
        isRunning = true
        totalPlanned = targets.count
        completedCount = 0
        succeededCount = 0
        for b in targets { statuses[b.id] = .idle }

        let parsedSources = enabledBookSources.compactMap(\.parsedSource)
        let currentStrategy = strategy
        let chosenStyle = aiStyle
        let chosenOverlay = aiOverlay

        runTask = Task {
            defer { isRunning = false }

            for book in targets {
                if Task.isCancelled { break }
                let cleaned = BookCoverQueryCleaner.cleanTitle(book.title)
                var applied = false

                // Step A: Book source original cover
                if currentStrategy != .aiOnly && !parsedSources.isEmpty {
                    statuses[book.id] = .working("正在书源搜索原封面…")
                    let candidates = await BookCoverStudioService.searchBookSourceCovers(
                        keyword: cleaned,
                        bookAuthor: book.author,
                        sources: parsedSources,
                        maxSources: 8
                    )
                    if let best = candidates.first(where: { $0.matchScore >= 55 }) ?? candidates.first,
                       let img = try? await BookCoverStudioService.downloadImage(from: best.imageURL, referer: best.referer) {
                        if (try? BookCoverStudioService.applyCoverImage(img, to: book, modelContext: modelContext)) != nil {
                            statuses[book.id] = .succeeded(best.sourceLabel)
                            succeededCount += 1
                            applied = true
                        }
                    }
                }

                // Step B: Web / Book database fallback
                if !applied && !Task.isCancelled && currentStrategy == .bookSourceThenWeb {
                    statuses[book.id] = .working("书源未命中，正在全网搜图…")
                    let webCandidates = await BookCoverStudioService.searchWebCovers(
                        keyword: cleaned,
                        bookAuthor: book.author
                    )
                    for cand in webCandidates.prefix(3) {
                        if Task.isCancelled { break }
                        if let img = try? await BookCoverStudioService.downloadImage(from: cand.imageURL, referer: cand.referer) {
                            if (try? BookCoverStudioService.applyCoverImage(img, to: book, modelContext: modelContext)) != nil {
                                statuses[book.id] = .succeeded(cand.sourceLabel)
                                succeededCount += 1
                                applied = true
                                break
                            }
                        }
                    }
                }

                // Step C: AI cover generation fallback / primary
                if !applied && !Task.isCancelled && (currentStrategy == .aiOnly || currentStrategy == .bookSourceThenAI),
                   let resolvedAI {
                    statuses[book.id] = .working("正在 AI 绘制封面…")
                    let excerpt = BookCoverStudioService.extractSafeBookExcerpt(for: book)
                    let prompt = await BookCoverStudioService.distillVisualPromptIfAvailable(
                        title: book.title,
                        author: book.author,
                        excerpt: excerpt,
                        style: chosenStyle,
                        extraHint: "",
                        useCompanionAI: true
                    )
                    let fallback = BookCoverStudioService.buildFallbackVisualPrompt(
                        title: book.title,
                        style: chosenStyle,
                        extraHint: "",
                        styleOnly: true
                    )
                    do {
                        let art = try await BookCoverStudioService.generateAICoverArtwork(
                            prompt: prompt,
                            styleOnlyFallbackPrompt: fallback,
                            config: resolvedAI
                        )
                        let composed = chosenOverlay == .artworkOnly
                            ? art
                            : BookCoverStudioService.renderCompositeCover(
                                artwork: art,
                                title: book.title,
                                author: book.author,
                                style: chosenOverlay
                            )
                        _ = try BookCoverStudioService.applyCoverImage(composed, to: book, modelContext: modelContext)
                        statuses[book.id] = .succeeded("AI \(chosenStyle.rawValue)")
                        succeededCount += 1
                        applied = true
                    } catch {
                        statuses[book.id] = .failed(error.localizedDescription)
                        applied = true
                    }
                }

                if !applied && !Task.isCancelled {
                    statuses[book.id] = .notFound
                }
                completedCount += 1
            }

            if !Task.isCancelled {
                LegadoUIBridge.shared.showToast("封面补齐完成：成功 \(succeededCount)/\(totalPlanned) 本", long: true)
            }
        }
    }
}
