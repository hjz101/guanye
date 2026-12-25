import SwiftData
import SwiftUI

/// NotebookLM-style Dual-Host AI Podcast Studio sheet for a single book.
struct AIDualHostPodcastSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var ttsPlayer

    let book: Book

    @State private var podcastEngine = AIDualHostPodcastEngine.shared
    @State private var selectedEpisodeID: UUID?
    @State private var lookbackWindow = 20
    @State private var exportURL: URL?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var bookEpisodes: [AIPodcastEpisode] {
        podcastEngine.episodes(for: book.id)
    }

    private var selectedEpisode: AIPodcastEpisode? {
        if let id = selectedEpisodeID, let hit = bookEpisodes.first(where: { $0.id == id }) {
            return hit
        }
        return bookEpisodes.first
    }

    var body: some View {
        NavigationStack {
            AIDualHostPodcastBody(
                book: book,
                podcastEngine: podcastEngine,
                bookEpisodes: bookEpisodes,
                selectedEpisode: selectedEpisode,
                lookbackWindow: $lookbackWindow,
                palette: palette,
                onGenerate: { useLLM in startGeneration(useLLM: useLLM) },
                onSelectEpisode: { selectedEpisodeID = $0.id },
                onExportEpisode: { ep in
                    exportURL = podcastEngine.audioFileURL(for: ep)
                }
            )
            .studyCanvas(palette)
            .navigationTitle("双人 AI 播客导读")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
            .sheet(isPresented: Binding(
                get: { exportURL != nil },
                set: { if !$0 { exportURL = nil } }
            )) {
                if let url = exportURL {
                    NotesActivityShareSheet(items: [url])
                }
            }
        }
    }

    private func startGeneration(useLLM: Bool) {
        let ceiling = max(0, book.currentChapterIndex)
        let startIdx = max(0, ceiling - lookbackWindow + 1)
        let rangeLabel = "第 \(startIdx + 1) – \(ceiling + 1) 章"

        let digests = AICompanionMemoryStore.shared
            .digests(for: book.id, throughChapterIndex: ceiling)
            .suffix(6)
            .map { "[\($0.rangeLabel)] \($0.summary)" }
        let characters = BookCharacterStore.entries(
            bookID: book.id,
            throughChapterIndex: ceiling,
            in: modelContext
        )
        let charNames = characters.prefix(8).map(\.name)
        let charLines = characters.prefix(10).map { "\($0.name)：\($0.summary)" }
        let clues = ForeshadowingStore.shared.clues
            .filter { $0.bookID == book.id && $0.chapterIndex <= ceiling && $0.status == .pending }
            .prefix(6)
            .map { $0.note.isEmpty ? $0.excerpt : $0.note }

        var materialParts: [String] = []
        if !digests.isEmpty { materialParts.append("【阶段剧情】\n" + digests.joined(separator: "\n")) }
        if !charLines.isEmpty { materialParts.append("【核心人物】\n" + charLines.joined(separator: "\n")) }
        if !clues.isEmpty { materialParts.append("【待回收伏笔】\n" + clues.joined(separator: "\n")) }

        // Fallback to recent cached chapter excerpts if archive is empty
        if materialParts.isEmpty {
            let recentTexts = book.sortedChapters
                .filter { $0.index >= startIdx && $0.index <= ceiling }
                .compactMap { ch -> String? in
                    guard let body = ch.cachedContent, !body.isEmpty else { return nil }
                    return "【\(ch.title)】\(String(body.prefix(500)))"
                }
                .suffix(5)
            if !recentTexts.isEmpty {
                materialParts.append(recentTexts.joined(separator: "\n\n"))
            }
        }
        let contextSummary = materialParts.isEmpty
            ? "书名《\(book.title)》，简介：\(book.intro)"
            : materialParts.joined(separator: "\n\n")

        let baseSnapshot = ttsPlayer.engineConfig.snapshot
        let savedProfiles = ttsPlayer.engineConfig.savedCustomHTTPProfiles
        Task {
            if let ep = try? await podcastEngine.generateEpisode(
                bookID: book.id,
                bookTitle: book.title,
                author: book.author,
                chapterRangeLabel: rangeLabel,
                contextSummary: contextSummary,
                fallbackDigests: digests,
                fallbackCharacters: charNames,
                fallbackClues: clues,
                useLLM: useLLM,
                ttsBaseConfig: baseSnapshot,
                savedCustomProfiles: savedProfiles
            ) {
                selectedEpisodeID = ep.id
            }
        }
    }
}

private struct AIDualHostPodcastBody: View {
    let book: Book
    let podcastEngine: AIDualHostPodcastEngine
    let bookEpisodes: [AIPodcastEpisode]
    let selectedEpisode: AIPodcastEpisode?
    @Binding var lookbackWindow: Int
    let palette: AppSkinPalette
    let onGenerate: (Bool) -> Void
    let onSelectEpisode: (AIPodcastEpisode) -> Void
    let onExportEpisode: (AIPodcastEpisode) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                generatorCard
                if let ep = selectedEpisode {
                    playerCard(ep)
                    scriptCard(ep)
                }
                if bookEpisodes.count > 1 {
                    historyCard
                }
            }
            .padding(16)
        }
    }

    private var generatorCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("观页书房电台 · 防剧透双人对谈", systemImage: "mic.and.signal.meter.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Picker("范围", selection: $lookbackWindow) {
                    Text("近 10 章").tag(10)
                    Text("近 20 章").tag(20)
                    Text("近 50 章").tag(50)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .tint(palette.accent)
            }

            Text("林晓（女主播）× 陈墨（男嘉宾）对谈复盘已读剧情、人物与伏笔，直接合成可后台收听与导出的 .m4a 节目。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)

            HStack(spacing: 8) {
                Button {
                    onGenerate(true)
                } label: {
                    Label(podcastEngine.isGenerating ? "制作中…" : "AI 生成播客节目", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background(palette.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(podcastEngine.isGenerating)

                Button {
                    onGenerate(false)
                } label: {
                    Label("极速合成", systemImage: "bolt.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(minWidth: 96, minHeight: 42)
                        .padding(.horizontal, 12)
                        .background(palette.cardElevated, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(podcastEngine.isGenerating)
            }

            if podcastEngine.isGenerating && podcastEngine.totalTurns > 0 {
                ProgressView(
                    value: Double(podcastEngine.completedTurns),
                    total: Double(max(1, podcastEngine.totalTurns))
                )
                .tint(palette.accent)
            }

            if !podcastEngine.statusMessage.isEmpty {
                Text(podcastEngine.statusMessage)
                    .font(.caption2)
                    .foregroundStyle(palette.accent)
            }
            if let err = podcastEngine.errorMessage {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(palette.inkSecondary)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    private func playerCard(_ ep: AIPodcastEpisode) -> some View {
        let isCurrent = podcastEngine.playingEpisodeID == ep.id
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(ep.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(2)
                    Text("\(ep.turns.count) 轮对谈 · 时长 \(ep.formattedDuration)")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
                Spacer()
                Button {
                    onExportEpisode(ep)
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 40, height: 40)
                        .background(palette.cardElevated, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("导出播客 .m4a 文件")
            }

            if isCurrent && podcastEngine.duration > 0 {
                Slider(
                    value: Binding(
                        get: { podcastEngine.currentTime },
                        set: { podcastEngine.seek(to: $0) }
                    ),
                    in: 0...max(1, podcastEngine.duration)
                )
                .tint(palette.accent)
            }

            HStack(spacing: 12) {
                Button {
                    podcastEngine.togglePlayback(for: ep)
                } label: {
                    Label(isCurrent && podcastEngine.isPlaying ? "暂停播放" : "开始收听", systemImage: isCurrent && podcastEngine.isPlaying ? "pause.fill" : "play.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 40)
                        .background(palette.accent, in: Capsule())
                }
                .buttonStyle(.plain)

                Menu {
                    ForEach([Float(1.0), 1.25, 1.5], id: \.self) { rate in
                        Button(String(format: "%.2g× 倍速", rate)) {
                            podcastEngine.playbackRate = rate
                        }
                    }
                } label: {
                    Text(String(format: "%.2g×", podcastEngine.playbackRate))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 38)
                        .background(palette.cardElevated, in: Capsule())
                }

                Spacer()

                Button("删除", role: .destructive) {
                    podcastEngine.deleteEpisode(ep)
                }
                .font(.caption)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    private func scriptCard(_ ep: AIPodcastEpisode) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("对谈逐字稿")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkMuted)
            ForEach(ep.turns) { turn in
                HStack(alignment: .top, spacing: 8) {
                    Text(turn.speakerName)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(turn.host == .hostA ? palette.primaryButtonFg : palette.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            turn.host == .hostA ? palette.accent : palette.accent.opacity(0.14),
                            in: Capsule()
                        )
                    Text(turn.text)
                        .font(.caption)
                        .foregroundStyle(palette.inkPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    private var historyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("历史播客节目（\(bookEpisodes.count) 期）")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkMuted)
            ForEach(bookEpisodes) { ep in
                Button {
                    onSelectEpisode(ep)
                } label: {
                    HStack {
                        Text(ep.title)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)
                        Spacer()
                        Text(ep.formattedDuration)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                    }
                    .padding(10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }
}
