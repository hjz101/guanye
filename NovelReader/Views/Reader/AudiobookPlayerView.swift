import AVKit
import SwiftUI

/// Full-screen fused audiobook player combining:
/// - Default Cover Studio mode (Style 1): 3D Hardcover showcase + ambient study glow + live spoken excerpt
/// - Switchable Literary Desk mode (Style 2): synced scrolling chapter transcript with tap-any-paragraph jump
struct AudiobookPlayerView: View {
    private enum StageMode: String, CaseIterable {
        case cover = "书封"
        case transcript = "文稿"
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var player

    /// Optional callback invoked when the user taps "看原文" (e.g., open ReaderView from Bookshelf,
    /// or simply return to the underlying ReaderView when already reading).
    var onReadOriginal: (() -> Void)? = nil

    @State private var stageMode: StageMode = .cover
    @State private var isScrubbing = false
    @State private var scrubbingValue: Double = 0
    @State private var showSpeedSheet = false
    @State private var showVoiceSheet = false
    @State private var showTOCSheet = false
    @State private var showAudioEnhancementsSheet = false
    @State private var showAudioNotesSheet = false
    @State private var draftNoteText = ""

    @Namespace private var modeNamespace

    init(showAudioNotes: Bool = false, onReadOriginal: (() -> Void)? = nil) {
        self.onReadOriginal = onReadOriginal
        _showAudioNotesSheet = State(initialValue: showAudioNotes)
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var paragraphCount: Int {
        max(1, player.paragraphs.count)
    }

    private var displayedParagraphIndex: Int {
        if isScrubbing {
            return min(max(0, Int(scrubbingValue.rounded())), paragraphCount - 1)
        }
        return min(max(0, player.currentParagraphIndex), paragraphCount - 1)
    }

    private var displayedPercent: Int {
        Int((Double(displayedParagraphIndex + 1) / Double(paragraphCount) * 100.0).rounded())
    }

    var body: some View {
        ZStack {
            StudyCanvasBackgroundView(palette: palette)
                .ignoresSafeArea()

            // Theme-linked Audiobook Stage Atmosphere (`ambientGlow` / `vinylStudio` / `paperDesk`)
            if palette.audiobookStageStyle == .paperDesk {
                let activePack = themeManager.effectivePack(for: colorScheme)
                ProceduralPaperTextureView(
                    texture: activePack.readerPaper.texture == .none ? .xuanPaper : activePack.readerPaper.texture,
                    intensity: 0.55,
                    isDark: colorScheme == .dark
                )
                .ignoresSafeArea()
                if activePack.readerPaper.backdropArtwork != .none {
                    ReaderBackdropArtworkView(
                        artwork: activePack.readerPaper.backdropArtwork,
                        accentColor: palette.accent,
                        inkColor: palette.inkPrimary,
                        isDark: colorScheme == .dark
                    )
                    .ignoresSafeArea()
                }
            } else if stageMode == .cover && !palette.usesHardShadow {
                RadialGradient(
                    colors: [
                        palette.accent.opacity(colorScheme == .dark ? 0.24 : 0.13),
                        palette.accent.opacity(colorScheme == .dark ? 0.10 : 0.05),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.5, y: 0.28),
                    startRadius: 20,
                    endRadius: 320
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            VStack(spacing: 0) {
                topBar

                if let err = player.errorMessage {
                    errorBanner(err)
                } else if let notice = player.statusNotice {
                    noticeBanner(notice)
                }

                // Fused Middle Stage: Style 1 (Cover Studio) <-> Style 2 (Synced Transcript Desk)
                Group {
                    if stageMode == .cover || player.isAudioStreamMode {
                        coverStudioStage
                            .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    } else {
                        transcriptDeskStage
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                bottomConsole
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: stageMode)
        .sheet(isPresented: $showSpeedSheet) {
            speedPickerSheet
                .presentationDetents([.height(250)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
        }
        .sheet(isPresented: $showVoiceSheet) {
            TTSEngineConfigView(isSheet: true)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
        }
        .sheet(isPresented: $showTOCSheet) {
            if !player.chapters.isEmpty {
                ReaderTOCView(
                    chapters: player.chapters,
                    currentChapterIndex: player.currentChapterIndex,
                    cachedIndicesOverride: player.isAudioStreamMode ? player.cachedEpisodeIndices : nil,
                    isAudioBook: player.isAudioStreamMode
                ) { targetIndex in
                    showTOCSheet = false
                    player.jumpToChapter(at: targetIndex)
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
            }
        }
        .sheet(isPresented: $showAudioEnhancementsSheet) {
            audioEnhancementsSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
        }
        .sheet(isPresented: $showAudioNotesSheet) {
            audioNotesSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(width: 36, height: 36)
                    .background(palette.cardElevated, in: Circle())
                    .overlay(Circle().strokeBorder(palette.cardBorder, lineWidth: 0.6))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("收起到迷你播放器")

            Spacer()

            if player.isAudioStreamMode {
                HStack(spacing: 6) {
                    Image(systemName: "headphones")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                    Text(player.activeBook?.sourceType == .localAudio ? "本地有声书" : "真人有声书")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(palette.cardElevated, in: Capsule())
                .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.6))

                Spacer()

                HStack(spacing: 8) {
                    AirPlayRoutePickerButton(
                        tintColor: UIColor(palette.inkPrimary),
                        activeTintColor: UIColor(palette.accent)
                    )
                    .frame(width: 34, height: 34)
                    .background(palette.cardElevated, in: Circle())
                    .overlay(Circle().strokeBorder(palette.cardBorder, lineWidth: 0.6))
                    .accessibilityLabel("切换音频输出设备")

                    Button {
                        showAudioNotesSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "bookmark.fill")
                                .font(.system(size: 11, weight: .semibold))
                            Text(player.currentBookAudioNotes.isEmpty ? "笔记" : "\(player.currentBookAudioNotes.count)")
                                .font(.caption.monospacedDigit().weight(.semibold))
                        }
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("声音时间点笔记")
                }
            } else {
                // Segmented Pill: Style 1 (书封) <-> Style 2 (文稿)
                HStack(spacing: 2) {
                    ForEach(StageMode.allCases, id: \.self) { mode in
                        let isSelected = (stageMode == mode)
                        Button {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                stageMode = mode
                            }
                        } label: {
                            Text(mode.rawValue)
                                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? palette.inkPrimary : palette.inkSecondary)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 6.5)
                                .background {
                                    if isSelected {
                                        Capsule()
                                            .fill(palette.cardSurface)
                                            .shadow(color: palette.shelfShadow.opacity(0.6), radius: 4, y: 2)
                                            .matchedGeometryEffect(id: "stageModePill", in: modeNamespace)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(palette.cardElevated, in: Capsule())
                .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.6))

                Spacer()

                Button {
                    if let onReadOriginal {
                        onReadOriginal()
                    } else {
                        dismiss()
                    }
                } label: {
                    Text("看原文")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("回到原文阅读")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private func noticeBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.caption)
                .foregroundStyle(palette.accent)
            Text(message)
                .font(.caption2)
                .foregroundStyle(palette.inkSecondary)
                .lineLimit(2)
            Spacer()
            Button {
                player.statusNotice = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.inkMuted)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .studyCard(palette, cornerRadius: 12)
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(palette.accent)
            Text(message)
                .font(.caption)
                .foregroundStyle(palette.inkPrimary)
                .lineLimit(2)
            Spacer()
            Button("重试") {
                player.jumpToChapter(at: player.currentChapterIndex)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.accent)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .studyCard(palette, cornerRadius: 14)
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
    }

    private var vinylDiscDecoration: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(red: 0.16, green: 0.15, blue: 0.14),
                            Color(red: 0.08, green: 0.075, blue: 0.07),
                            Color(red: 0.14, green: 0.135, blue: 0.13),
                            Color(red: 0.06, green: 0.055, blue: 0.05)
                        ],
                        center: .center,
                        startRadius: 24,
                        endRadius: 108
                    )
                )
            ForEach([48.0, 64.0, 80.0, 96.0], id: \.self) { radius in
                Circle()
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.8)
                    .frame(width: radius * 2, height: radius * 2)
            }
            Circle()
                .fill(palette.accent)
                .frame(width: 62, height: 62)
            Circle()
                .fill(palette.canvasTop)
                .frame(width: 14, height: 14)
        }
        .frame(width: 214, height: 214)
        .shadow(color: palette.shelfShadow.opacity(0.65), radius: 14, x: 4, y: 8)
    }

    // MARK: - Stage 1 (Default): Cover Studio

    private var coverStudioStage: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 10)

            // Hardcover Book Showcase (tapping flips straight into Synced Transcript)
            ZStack {
                if palette.audiobookStageStyle == .vinylStudio {
                    vinylDiscDecoration
                        .offset(x: 56)
                }

                if let book = player.activeBook {
                    HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 12)
                        .frame(width: 192, height: 256)
                        .offset(x: palette.audiobookStageStyle == .vinylStudio ? -18 : 0)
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
                    stageMode = .transcript
                }
            }
            .accessibilityHint("轻点书封切换到同步文稿视图")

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

            // Live Spoken Excerpt Card (1-tap jump to Synced Transcript)
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    stageMode = .transcript
                }
            } label: {
                HStack(spacing: 10) {
                    TTSWaveformView(isPlaying: player.isPlaying, color: palette.accent, height: 14)

                    Text(
                        player.isLoadingChapter
                            ? "正在加载章节内容..."
                            : (player.currentExcerpt.isEmpty ? "准备开始朗读..." : player.currentExcerpt)
                    )
                    .font(.bookSerif(size: 14, weight: .regular))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                    Spacer(minLength: 4)

                    HStack(spacing: 2) {
                        Text("文稿")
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

    private var transcriptDeskStage: some View {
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
                    Spacer()
                    HStack(spacing: 4) {
                        Text(player.formattedRate)
                            .font(.caption2.monospacedDigit().weight(.semibold))
                        Text("·")
                        Text(player.selectedVoiceDisplayName)
                            .font(.caption2)
                            .lineLimit(1)
                    }
                    .foregroundStyle(palette.inkSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(palette.cardElevated, in: Capsule())
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .studyCard(palette, cornerRadius: 16)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 18)
            .padding(.top, 4)

            // Synced Paragraph Stream (Tap ANY paragraph to speak from there!)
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
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("轻点任意段落可从该段起播")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                                Spacer()
                                Text("第 \(displayedParagraphIndex + 1) / \(paragraphCount) 段")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(palette.inkMuted)
                            }
                            .padding(.horizontal, 6)
                            .padding(.bottom, 4)

                            ForEach(Array(player.paragraphs.enumerated()), id: \.offset) { idx, para in
                                let isCurrent = (idx == player.currentParagraphIndex)
                                Button {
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
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                    }
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                proxy.scrollTo(player.currentParagraphIndex, anchor: .center)
                            }
                        }
                    }
                    .onChange(of: player.currentParagraphIndex) { _, newIdx in
                        withAnimation(.easeInOut(duration: 0.28)) {
                            proxy.scrollTo(newIdx, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Bottom Control Console

    private var bottomConsole: some View {
        VStack(spacing: 16) {
            // Progress Slider (Real Time Scrubber for Audio Streams vs Paragraph Scrubber for TTS)
            VStack(spacing: 6) {
                if player.isAudioStreamMode {
                    let maxDur = max(1, player.audioDuration)
                    Slider(
                        value: Binding(
                            get: {
                                let raw = isScrubbing ? scrubbingValue : player.audioCurrentTime
                                return raw.isFinite ? min(max(0, raw), maxDur) : 0
                            },
                            set: { newVal in
                                scrubbingValue = newVal
                            }
                        ),
                        in: 0...maxDur,
                        onEditingChanged: { editing in
                            if editing {
                                scrubbingValue = player.audioCurrentTime
                                isScrubbing = true
                            } else {
                                let target = scrubbingValue
                                isScrubbing = false
                                player.seekAudio(to: target)
                            }
                        }
                    )
                    .tint(palette.accent)
                    .disabled(player.audioDuration <= 0 || player.isLoadingChapter)

                    HStack {
                        Text(LocalAudioProvider.formatDuration(isScrubbing ? scrubbingValue : player.audioCurrentTime))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                        Spacer()
                        Text(player.audioDuration > 0 ? player.formattedAudioDuration : "--:--")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                    }
                } else {
                    let maxPara = Double(max(1, paragraphCount - 1))
                    Slider(
                        value: Binding(
                            get: {
                                let raw = isScrubbing ? scrubbingValue : Double(player.currentParagraphIndex)
                                return raw.isFinite ? min(max(0, raw), maxPara) : 0
                            },
                            set: { newVal in
                                scrubbingValue = newVal
                            }
                        ),
                        in: 0...maxPara,
                        step: 1,
                        onEditingChanged: { editing in
                            if editing {
                                scrubbingValue = Double(player.currentParagraphIndex)
                                isScrubbing = true
                            } else {
                                let target = min(max(0, Int(scrubbingValue.rounded())), paragraphCount - 1)
                                isScrubbing = false
                                if target != player.currentParagraphIndex {
                                    player.jumpToParagraph(target)
                                }
                            }
                        }
                    )
                    .tint(palette.accent)
                    .disabled(player.paragraphs.count <= 1 || player.isLoadingChapter)

                    HStack {
                        Text("第 \(displayedParagraphIndex + 1) / \(paragraphCount) 段")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                        Spacer()
                        Text("\(displayedPercent)% · \(player.selectedVoiceDisplayName)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                    }
                }
            }

            // 5-Key Primary Transport
            HStack(spacing: 0) {
                Button {
                    player.previousChapter()
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "backward.end.fill")
                            .font(.system(size: 18, weight: .semibold))
                        Text(player.isAudioStreamMode ? "上集" : "上章")
                            .font(.system(size: 9.5, weight: .medium))
                    }
                    .foregroundStyle(player.canGoPreviousChapter ? palette.inkPrimary : palette.inkMuted.opacity(0.45))
                    .frame(width: 48, height: 48)
                }
                .buttonStyle(.plain)
                .disabled(!player.canGoPreviousChapter || player.isLoadingChapter)

                Spacer()

                Button {
                    if player.isAudioStreamMode {
                        player.skipAudio(by: -15)
                    } else {
                        player.previousParagraph()
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: player.isAudioStreamMode ? "gobackward.15" : "gobackward")
                            .font(.system(size: 17, weight: .semibold))
                        Text(player.isAudioStreamMode ? "后退15秒" : "上一段")
                            .font(.system(size: 9.5, weight: .medium))
                    }
                    .foregroundStyle(palette.inkPrimary)
                    .frame(width: 56, height: 48)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(player.isLoadingChapter)

                Spacer()

                Button {
                    player.togglePlayPause()
                } label: {
                    Group {
                        if player.isLoadingChapter || player.isSynthesizingAudio {
                            ProgressView()
                                .tint(palette.primaryButtonFg)
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(palette.primaryButtonFg)
                                .offset(x: player.isPlaying ? 0 : 2)
                        }
                    }
                    .frame(width: 66, height: 66)
                    .background(palette.accent, in: Circle())
                    .shadow(color: palette.accent.opacity(0.32), radius: 14, y: 6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isPlaying ? "暂停播放" : "开始播放")

                Spacer()

                Button {
                    if player.isAudioStreamMode {
                        player.skipAudio(by: 15)
                    } else {
                        player.nextParagraph()
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: player.isAudioStreamMode ? "goforward.15" : "goforward")
                            .font(.system(size: 17, weight: .semibold))
                        Text(player.isAudioStreamMode ? "快进15秒" : "下一段")
                            .font(.system(size: 9.5, weight: .medium))
                    }
                    .foregroundStyle(palette.inkPrimary)
                    .frame(width: 56, height: 48)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(player.isLoadingChapter)

                Spacer()

                Button {
                    player.nextChapter()
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 18, weight: .semibold))
                        Text(player.isAudioStreamMode ? "下集" : "下章")
                            .font(.system(size: 9.5, weight: .medium))
                    }
                    .foregroundStyle(player.canGoNextChapter ? palette.inkPrimary : palette.inkMuted.opacity(0.45))
                    .frame(width: 48, height: 48)
                }
                .buttonStyle(.plain)
                .disabled(!player.canGoNextChapter || player.isLoadingChapter)
            }

            // Utility Action Cards
            HStack(spacing: 10) {
                utilityCardButton(
                    topText: player.formattedRate,
                    icon: nil,
                    label: "倍速",
                    isHighlighted: abs(player.rateMultiplier - 1.0) > 0.05
                ) {
                    showSpeedSheet = true
                }

                if player.isAudioStreamMode {
                    let hasEnhancement = player.currentBookSkipIntro > 0
                        || player.currentBookSkipOutro > 0
                        || player.voiceBoostEnabled
                        || player.isCachingEpisodes
                    utilityCardButton(
                        topText: player.isCachingEpisodes ? "\(player.episodeCacheCompleted)/\(player.episodeCacheTotal)" : nil,
                        icon: player.isCachingEpisodes ? nil : "slider.horizontal.3",
                        label: "跳过·增强",
                        isHighlighted: hasEnhancement
                    ) {
                        showAudioEnhancementsSheet = true
                    }
                } else {
                    utilityCardButton(
                        topText: nil,
                        icon: "person.wave.2",
                        label: player.selectedVoiceDisplayName,
                        isHighlighted: player.engineConfig.activeEngine != .system || !player.selectedVoiceIdentifier.isEmpty
                    ) {
                        showVoiceSheet = true
                    }
                }

                Menu {
                    Button {
                        player.cancelSleepTimer()
                    } label: {
                        Label("关闭定时", systemImage: player.sleepTimerMode == .off ? "checkmark" : "xmark")
                    }
                    Button {
                        player.setSleepAfterCurrentChapter()
                    } label: {
                        Label("播完本章停止", systemImage: player.sleepTimerMode == .endOfChapter ? "checkmark" : "book.closed")
                    }
                    Divider()
                    ForEach([15, 30, 45, 60], id: \.self) { mins in
                        Button("\(mins) 分钟后停止") {
                            player.setSleepTimer(minutes: mins)
                        }
                    }
                } label: {
                    utilityCardLabel(
                        topText: player.formattedSleepRemaining,
                        icon: player.formattedSleepRemaining == nil ? "moon.zzz" : nil,
                        label: "定时",
                        isHighlighted: player.sleepTimerMode != .off
                    )
                }
                .buttonStyle(.plain)

                utilityCardButton(
                    topText: nil,
                    icon: "list.bullet",
                    label: player.isAudioStreamMode ? "剧集" : "目录",
                    isHighlighted: false
                ) {
                    showTOCSheet = true
                }
                .disabled(player.chapters.isEmpty)
                .opacity(player.chapters.isEmpty ? 0.45 : 1)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 18)
    }

    private func utilityCardButton(
        topText: String?,
        icon: String?,
        label: String,
        isHighlighted: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            utilityCardLabel(topText: topText, icon: icon, label: label, isHighlighted: isHighlighted)
        }
        .buttonStyle(.plain)
    }

    private func utilityCardLabel(
        topText: String?,
        icon: String?,
        label: String,
        isHighlighted: Bool
    ) -> some View {
        VStack(spacing: 4) {
            if let topText {
                Text(topText)
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(isHighlighted ? palette.accent : palette.inkPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            } else if let icon {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isHighlighted ? palette.accent : palette.inkPrimary)
            }
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(isHighlighted ? palette.accent : palette.inkSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isHighlighted ? palette.accent.opacity(0.11) : palette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isHighlighted ? palette.accent.opacity(0.35) : palette.cardBorder,
                    lineWidth: palette.cardBorderWidth
                )
        )
    }

    // MARK: - Speed Picker Sheet

    private var speedPickerSheet: some View {
        let presets: [Double] = [0.7, 0.9, 1.0, 1.2, 1.5, 1.8]
        return VStack(spacing: 18) {
            HStack {
                Text("朗读语速")
                    .font(.bookSerif(size: 18, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text(player.formattedRate)
                    .font(.title3.monospacedDigit().weight(.bold))
                    .foregroundStyle(palette.accent)
            }

            Slider(
                value: Binding(
                    get: { player.rateMultiplier },
                    set: { player.rateMultiplier = ($0 * 10).rounded() / 10 }
                ),
                in: 0.5...2.0,
                step: 0.1
            )
            .tint(palette.accent)

            HStack(spacing: 8) {
                ForEach(presets, id: \.self) { val in
                    let selected = abs(player.rateMultiplier - val) < 0.05
                    Button {
                        player.rateMultiplier = val
                    } label: {
                        Text(String(format: "%.1fx", val))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(selected ? palette.accent : palette.cardElevated)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .studyCanvas(palette)
    }

    // MARK: - Audio Enhancements Sheet (Skip Intro/Outro + Vocal Boost + Offline Cache)

    private var audioEnhancementsSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("有声播放增强")
                    .font(.bookSerif(size: 19, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)

                // Skip Intro / Outro Card (per book)
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("自动跳过片头")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Text(player.currentBookSkipIntro == 0 ? "关闭" : "\(player.currentBookSkipIntro) 秒")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(player.currentBookSkipIntro > 0 ? palette.accent : palette.inkMuted)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(player.currentBookSkipIntro) },
                            set: { player.currentBookSkipIntro = Int($0.rounded()) }
                        ),
                        in: 0...90,
                        step: 5
                    )
                    .tint(palette.accent)

                    Divider().opacity(0.35)

                    HStack {
                        Text("自动跳过片尾")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Text(player.currentBookSkipOutro == 0 ? "关闭" : "\(player.currentBookSkipOutro) 秒")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(player.currentBookSkipOutro > 0 ? palette.accent : palette.inkMuted)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(player.currentBookSkipOutro) },
                            set: { player.currentBookSkipOutro = Int($0.rounded()) }
                        ),
                        in: 0...90,
                        step: 5
                    )
                    .tint(palette.accent)

                    Text("按每本书独立记忆，切集时自动生效。")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 16)

                // Voice Clarity Boost Toggle
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(isOn: Binding(
                        get: { player.voiceBoostEnabled },
                        set: { player.voiceBoostEnabled = $0 }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("人声增强与音量放大")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                            Text("滤除低频沉闷并柔限提升人声响度，适合声音偏小的评书/旧录音")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                    .tint(palette.accent)
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 16)

                // Online Episode Offline Cache (only for .legadoAudio)
                if player.activeBook?.sourceType == .legadoAudio {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("在线剧集离线缓存")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            Text("已缓存 \(player.cachedEpisodeIndices.count) / \(player.chapters.count) 集")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(palette.inkMuted)
                        }

                        if player.isCachingEpisodes {
                            HStack(spacing: 10) {
                                ProgressView(
                                    value: Double(player.episodeCacheCompleted),
                                    total: Double(max(1, player.episodeCacheTotal))
                                )
                                .tint(palette.accent)
                                Text("\(player.episodeCacheCompleted)/\(player.episodeCacheTotal)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(palette.inkSecondary)
                                Button("取消") {
                                    player.cancelBatchCacheEpisodes()
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .buttonStyle(.plain)
                            }
                        } else {
                            HStack(spacing: 10) {
                                Button {
                                    player.startBatchCacheEpisodes(limit: 10)
                                } label: {
                                    Text("缓存后 10 集")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.primaryButtonFg)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(palette.primaryButtonBg, in: Capsule())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    player.startBatchCacheEpisodes(limit: nil)
                                } label: {
                                    Text("缓存全部剩余")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.accent)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(palette.accent.opacity(0.12), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Text("播当前集时会自动静默预缓存下一集，缓存可在「设置 → 缓存与存储空间」统一清理。")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 16)
                }
            }
            .padding(20)
        }
        .studyCanvas(palette)
    }

    // MARK: - Timestamped Audio Notes Sheet

    private var audioNotesSheet: some View {
        VStack(spacing: 0) {
            HStack {
                Text("声音时间点笔记")
                    .font(.bookSerif(size: 19, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("\(player.currentBookAudioNotes.count) 条")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 12)

            // Quick Capture Card
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "waveform")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                    Text("\(player.currentChapterTitle) · \(player.formattedAudioCurrentTime)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .lineLimit(1)
                }

                HStack(spacing: 8) {
                    TextField("写一句此刻的想法（留空则仅打点）", text: $draftNoteText)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Button {
                        player.addAudioNote(noteText: draftNoteText)
                        draftNoteText = ""
                    } label: {
                        Text("标记")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(palette.primaryButtonBg, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .studyCard(palette, cornerRadius: 16)
            .padding(.horizontal, 18)
            .padding(.bottom, 10)

            if player.currentBookAudioNotes.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "bookmark.slash")
                        .font(.title2)
                        .foregroundStyle(palette.inkMuted)
                    Text("尚未记录声音笔记")
                        .font(.subheadline)
                        .foregroundStyle(palette.inkSecondary)
                    Text("点击上方「标记」即可收藏当前集的时间点，随时一点回听。")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(28)
            } else {
                List {
                    ForEach(player.currentBookAudioNotes) { note in
                        Button {
                            showAudioNotesSheet = false
                            player.jumpToAudioNote(note)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(note.chapterTitle)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(note.positionKind == .ttsParagraph ? "朗读第 \(note.charOffset + 1) 段"
                                         : (note.positionKind == nil && player.activeBook?.sourceType == .localTXT ? "待确认位置"
                                            : LocalAudioProvider.formatDuration(TimeInterval(max(0, note.charOffset)))))
                                        .font(.caption2.monospacedDigit().weight(.bold))
                                        .foregroundStyle(palette.accent)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 2.5)
                                        .background(palette.accent.opacity(0.12), in: Capsule())
                                }
                                Text(note.excerpt)
                                    .font(.subheadline)
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineLimit(3)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .studyCard(palette, cornerRadius: 16)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 5, leading: 18, bottom: 5, trailing: 18))
                        .listRowSeparator(.hidden)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                player.deleteAudioNote(note)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .studyCanvas(palette)
    }
}

/// Native iOS AirPlay / Bluetooth / Speaker audio output route switcher (`AVRoutePickerView`).
private struct AirPlayRoutePickerButton: UIViewRepresentable {
    let tintColor: UIColor
    let activeTintColor: UIColor

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.tintColor = tintColor
        picker.activeTintColor = activeTintColor
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tintColor
        uiView.activeTintColor = activeTintColor
    }
}
