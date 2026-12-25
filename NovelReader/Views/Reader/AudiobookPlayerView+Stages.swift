import SwiftData
import SwiftUI
import UIKit

extension AudiobookPlayerView {
    // MARK: - Stage 1 (Default): Cover Studio

    var coverStudioStage: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 10)

            // Hardcover Book Showcase (tapping flips straight into Synced Transcript)
            ZStack {
                if let book = player.activeBook {
                    HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 12)
                        .frame(width: 192, height: 256)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(palette.cardSurface)
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(palette.cardBorder, lineWidth: 1)
                            )
                        VStack(spacing: 12) {
                            Image(systemName: "headphones")
                                .font(.system(size: 42))
                                .foregroundStyle(palette.accent)
                            Text(player.currentBookTitle.isEmpty ? "观页听书" : player.currentBookTitle)
                                .font(.bookSerif(size: 18, weight: .bold))
                                .foregroundStyle(palette.inkPrimary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 16)
                        }
                    }
                    .frame(width: 192, height: 256)
                }
            }
            .scaleEffect(player.isPlaying ? 1.0 : 0.94)
            .animation(.spring(response: 0.42, dampingFraction: 0.78), value: player.isPlaying)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    if player.isAudioStreamMode {
                        audioPage = .comments
                    } else {
                        stageMode = .transcript
                    }
                }
            }
            .accessibilityHint(player.isAudioStreamMode ? "轻点书封或左滑查看听友评论" : "轻点书封切换到同步文稿视图")

            Spacer(minLength: 18)

            // Book & Chapter Titles
            VStack(spacing: 5) {
                Text(player.currentBookTitle.isEmpty ? "正在朗读" : player.currentBookTitle)
                    .font(.bookSerif(size: 22, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)

                Text(player.currentChapterTitle.isEmpty ? "当前章节" : player.currentChapterTitle)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 24)

            // Live Spoken Excerpt Card (TTS -> Synced Transcript; Real Audiobook -> Swipe-left Comments)
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    if player.isAudioStreamMode {
                        audioPage = .comments
                    } else {
                        stageMode = .transcript
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    TTSWaveformView(isPlaying: player.isPlaying && audiobookTOCSnapshot == nil, color: palette.accent, height: 14)

                    Text(
                        player.isLoadingChapter
                            ? "正在加载章节内容..."
                            : (player.isAudioStreamMode
                               ? (player.currentChapterTitle.isEmpty ? "左滑查看本集与专辑听友评论" : player.currentChapterTitle)
                               : (player.currentExcerpt.isEmpty ? "准备开始朗读..." : player.currentExcerpt))
                    )
                    .font(.bookSerif(size: 14, weight: .regular))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                    Spacer(minLength: 4)

                    HStack(spacing: 2) {
                        Text(player.isAudioStreamMode ? "左滑看评" : "文稿")
                            .font(.caption2.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(palette.accent)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .studyCard(palette, cornerRadius: 16)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 22)
            .padding(.top, 18)

            Spacer(minLength: 10)
        }
    }

    // MARK: - Stage 2 (Switchable): Literary Synced Transcript Desk

    var transcriptDeskStage: some View {
        VStack(spacing: 10) {
            // Compact Book Header (tap to return to Cover Studio)
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    stageMode = .cover
                }
            } label: {
                HStack(spacing: 11) {
                    if let book = player.activeBook {
                        HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 5)
                            .frame(width: 34, height: 46)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.currentBookTitle.isEmpty ? "正在朗读" : player.currentBookTitle)
                            .font(.bookSerif(size: 15, weight: .bold))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)
                        Text(player.currentChapterTitle)
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .studyCard(palette, cornerRadius: 16)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 18)
            .padding(.top, 4)

            // Synced Paragraph Stream (isolated child view with manual-scroll follow lock,
            // long-press quick actions, and live multi-character speaker voice reassignment).
            AudiobookSyncedTranscriptView(player: player, palette: palette)
        }
    }
}

private struct AudiobookSyncedTranscriptView: View {
    @Environment(\.modelContext) private var modelContext

    let player: TTSPlayer
    let palette: AppSkinPalette

    private struct CompanionSeed: Identifiable {
        let id = UUID()
        let query: String
    }

    private struct PronunciationSeed: Identifiable {
        let id = UUID()
        let excerpt: String
    }

    @State private var castStore = TTSMultiCharacterCastStore.shared
    @State private var isAutoFollowPaused = false
    @State private var scrollRequestToken = UUID()
    @State private var companionSeed: CompanionSeed? = nil
    @State private var pronunciationSeed: PronunciationSeed? = nil
    @State private var toastMessage: String? = nil

    private var activeSegment: TTSDialogueSegment? {
        guard player.currentSegments.indices.contains(player.currentSegmentIndex) else { return nil }
        return player.currentSegments[player.currentSegmentIndex]
    }

    private var availableVoices: [(id: String, name: String)] {
        switch player.engineConfig.activeEngine {
        case .edgeTTS:
            return EdgeVoicePreset.builtInChinese.map { ($0.id, "\($0.displayName) · \($0.styleNote)") }
        case .openAICompat:
            let voices = OpenAITTSPreset.presets.first?.suggestedVoices ?? ["nova", "onyx", "alloy", "echo", "shimmer"]
            return voices.map { ($0, $0) }
        case .customHTTP:
            return player.engineConfig.savedCustomHTTPProfiles.map { ($0.id.uuidString, $0.name) }
        case .system:
            return []
        }
    }

    var body: some View {
        if player.paragraphs.isEmpty {
            VStack(spacing: 10) {
                if player.isLoadingChapter {
                    ProgressView()
                        .tint(palette.accent)
                    Text("正在加载本章文稿...")
                        .font(.subheadline)
                        .foregroundStyle(palette.inkSecondary)
                } else {
                    Text("当前章节暂无可展示文稿")
                        .font(.subheadline)
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ZStack(alignment: .bottomTrailing) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("轻点起播 · 长按摘句 / 问 AI")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                                Spacer()
                                let totalParagraphs = max(1, player.paragraphs.count)
                                let currentPara = min(max(0, player.currentParagraphIndex), totalParagraphs - 1)
                                Text("第 \(currentPara + 1) / \(totalParagraphs) 段")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(palette.inkMuted)
                            }
                            .padding(.horizontal, 6)
                            .padding(.bottom, 4)

                            ForEach(Array(player.paragraphs.enumerated()), id: \.offset) { idx, para in
                                paragraphRow(idx: idx, para: para)
                                    .id(idx)
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .padding(.bottom, isAutoFollowPaused ? 48 : 8)
                    }
                    .onScrollPhaseChange { _, newPhase in
                        if newPhase == .interacting {
                            isAutoFollowPaused = true
                        }
                    }
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                proxy.scrollTo(player.currentParagraphIndex, anchor: .center)
                            }
                        }
                    }
                    .onChange(of: player.currentParagraphIndex) { _, newIdx in
                        guard !isAutoFollowPaused else { return }
                        withAnimation(.easeInOut(duration: 0.28)) {
                            proxy.scrollTo(newIdx, anchor: .center)
                        }
                    }
                    .onChange(of: scrollRequestToken) { _, _ in
                        withAnimation(.easeInOut(duration: 0.28)) {
                            proxy.scrollTo(player.currentParagraphIndex, anchor: .center)
                        }
                    }
                }

                VStack(alignment: .trailing, spacing: 8) {
                    if let toastMessage {
                        Text(toastMessage)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .liquidGlassSurface(palette, in: Capsule(), interactive: false)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    if isAutoFollowPaused {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            isAutoFollowPaused = false
                            scrollRequestToken = UUID()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "waveform")
                                    .font(.caption2.weight(.bold))
                                Text("回到第 \(player.currentParagraphIndex + 1) 段")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                            }
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 13)
                            .frame(minHeight: 36)
                            .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                        }
                        .buttonStyle(.plain)
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                    }
                }
                .padding(.trailing, 18)
                .padding(.bottom, 10)
                .animation(AppMotion.snappy, value: isAutoFollowPaused)
                .animation(AppMotion.snappy, value: toastMessage)
            }
            .sheet(item: $companionSeed) { seed in
                if let book = player.activeBook {
                    AIReadingCompanionSheet(
                        book: book,
                        currentChapterIndex: player.currentChapterIndex,
                        currentChapterTitle: player.currentChapterTitle,
                        currentChapterText: player.paragraphs.joined(separator: "\n"),
                        initialQuery: seed.query
                    )
                }
            }
            .sheet(item: $pronunciationSeed) { seed in
                TTSPronunciationDictionarySheet(
                    palette: palette,
                    bookID: player.activeBook?.id,
                    bookTitle: player.activeBook?.title,
                    initialExcerpt: seed.excerpt
                ) {
                    player.refreshForPronunciationRulesChange()
                    showTransientToast("纠音规则已生效")
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        }
    }

    private func paragraphRow(idx: Int, para: String) -> some View {
        let isCurrent = (idx == player.currentParagraphIndex)
        return VStack(alignment: .leading, spacing: 6) {
            if isCurrent, castStore.isEnabled, let seg = activeSegment, seg.role == .dialogue {
                activeSpeakerPill(segment: seg)
            }

            Button {
                isAutoFollowPaused = false
                player.jumpToParagraph(idx)
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(isCurrent ? palette.accent : Color.clear)
                        .frame(width: 3)
                        .padding(.vertical, 2)

                    Text(para)
                        .font(.bookSerif(
                            size: isCurrent ? 17.5 : 15,
                            weight: isCurrent ? .semibold : .regular
                        ))
                        .foregroundStyle(isCurrent ? palette.inkPrimary : palette.inkMuted)
                        .lineSpacing(isCurrent ? 7 : 5)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, isCurrent ? 12 : 8)
        .background {
            if isCurrent {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(palette.cardSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
                    )
                    .shadow(color: palette.shelfShadow.opacity(0.45), radius: 8, y: 3)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.24), value: isCurrent)
        .contextMenu {
            Button {
                isAutoFollowPaused = false
                player.jumpToParagraph(idx)
            } label: {
                Label("从该段起播", systemImage: "play.fill")
            }

            Button {
                saveParagraphBookmark(index: idx, text: para, asQuote: true)
            } label: {
                Label("摘录为听书金句", systemImage: "quote.opening")
            }

            Button {
                saveParagraphBookmark(index: idx, text: para, asQuote: false)
            } label: {
                Label("在此段打下书签", systemImage: "bookmark.fill")
            }

            if player.activeBook != nil {
                Button {
                    let snippet = String(para.prefix(120))
                    companionSeed = CompanionSeed(query: "结合截至当前章节，解读这段原文的语境或涉及人物：\n「\(snippet)」")
                } label: {
                    Label("问 AI 伴读", systemImage: "sparkles")
                }
            }

            Button {
                pronunciationSeed = PronunciationSeed(excerpt: para)
            } label: {
                Label("多音字 / 人名纠音", systemImage: "character.phonetic")
            }

            Button {
                UIPasteboard.general.string = para
                showTransientToast("已复制段落")
            } label: {
                Label("复制段落", systemImage: "doc.on.doc")
            }
        }
    }

    @ViewBuilder
    private func activeSpeakerPill(segment: TTSDialogueSegment) -> some View {
        let speaker = segment.speakerName ?? "对话角色"
        let emotionLabel = castStore.isEmotionModulationEnabled ? segment.emotion.badgeLabel : nil
        let bookID = player.activeBook?.id
        HStack(spacing: 6) {
            if let bookID, let speakerName = segment.speakerName, !availableVoices.isEmpty {
                Menu {
                    ForEach(availableVoices, id: \.id) { voice in
                        Button(voice.name) {
                            castStore.setVoice(voice.id, forCharacter: speakerName, bookID: bookID)
                            showTransientToast("已切换「\(speakerName)」音色")
                            player.speakParagraph(at: player.currentParagraphIndex)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "person.wave.2.fill")
                            .font(.system(size: 10, weight: .semibold))
                        Text(speakerName)
                            .font(.caption2.weight(.semibold))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(palette.accent.opacity(0.13), in: Capsule())
                }
            } else {
                HStack(spacing: 4) {
                    Image(systemName: "person.wave.2.fill")
                        .font(.system(size: 10, weight: .semibold))
                    Text(speaker)
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(palette.accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(palette.accent.opacity(0.13), in: Capsule())
            }

            if let emotionLabel {
                Text(emotionLabel)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.inkSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(palette.cardElevated, in: Capsule())
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 13)
    }

    private func saveParagraphBookmark(index: Int, text: String, asQuote: Bool) {
        guard let book = player.activeBook else { return }
        let stamp = "第 \(index + 1) 段"
        let bookmark = Bookmark(
            chapterIndex: player.currentChapterIndex,
            chapterTitle: player.currentChapterTitle,
            charOffset: index,
            excerpt: String(text.prefix(160)),
            note: asQuote ? "【听书金句】\(stamp)" : "【盲听书签】\(stamp)",
            book: book,
            positionKind: .ttsParagraph
        )
        modelContext.insert(bookmark)
        try? modelContext.save()
        player.audioNotesRevision = UUID()
        showTransientToast(asQuote ? "已摘录为金句（\(stamp)）" : "已打下书签（\(stamp)）")
    }

    private func showTransientToast(_ message: String) {
        toastMessage = message
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            if toastMessage == message {
                toastMessage = nil
            }
        }
    }
}
