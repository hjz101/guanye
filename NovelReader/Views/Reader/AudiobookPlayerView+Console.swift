import SwiftUI
import UIKit

extension AudiobookPlayerView {
    func presentAudioTOC() {
        guard !player.chapters.isEmpty else { return }
        audiobookTOCSnapshot = AudiobookTOCSnapshot(
            chapters: player.chapters,
            currentChapterIndex: player.currentChapterIndex,
            cachedEpisodeIndices: player.cachedEpisodeIndices,
            isAudioStreamMode: player.isAudioStreamMode,
            isLocalAudio: player.activeBook?.sourceType == .localAudio
        )
    }

    // MARK: - Bottom Control Console

    var bottomConsole: some View {
        VStack(spacing: 16) {
            // Isolated 250ms playback scrubber so periodic ticks never invalidate AudiobookPlayerView or its TOC sheet.
            AudiobookProgressScrubberView(palette: palette)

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
                    UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                    if player.isAudioStreamMode {
                        player.skipAudio(by: -Double(player.audioSkipStepSeconds))
                    } else {
                        player.previousParagraph()
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: player.isAudioStreamMode ? "gobackward.\(player.audioSkipStepSeconds)" : "gobackward")
                            .font(.system(size: 17, weight: .semibold))
                        Text(player.isAudioStreamMode ? "后退\(player.audioSkipStepSeconds)秒" : "上一段")
                            .font(.system(size: 9.5, weight: .medium))
                    }
                    .foregroundStyle(palette.inkPrimary)
                    .frame(width: 58, height: 48)
                    .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 15, style: .continuous), interactive: true)
                }
                .buttonStyle(.plain)
                .disabled(player.isLoadingChapter)

                Spacer()

                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.7)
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
                    .overlay(
                        Circle().strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.42), .white.opacity(0.06)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.9
                        )
                    )
                    .shadow(color: palette.accent.opacity(0.36), radius: 14, y: 6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isPlaying ? "暂停播放" : "开始播放")

                Spacer()

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                    if player.isAudioStreamMode {
                        player.skipAudio(by: Double(player.audioSkipStepSeconds))
                    } else {
                        player.nextParagraph()
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: player.isAudioStreamMode ? "goforward.\(player.audioSkipStepSeconds)" : "goforward")
                            .font(.system(size: 17, weight: .semibold))
                        Text(player.isAudioStreamMode ? "快进\(player.audioSkipStepSeconds)秒" : "下一段")
                            .font(.system(size: 9.5, weight: .medium))
                    }
                    .foregroundStyle(palette.inkPrimary)
                    .frame(width: 58, height: 48)
                    .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 15, style: .continuous), interactive: true)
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
                    slot: nil,
                    label: "倍速",
                    isHighlighted: abs(player.rateMultiplier - 1.0) > 0.05
                ) {
                    showSpeedSheet = true
                }

                if player.isAudioStreamMode {
                    let hasEnhancement = player.currentBookSkipIntro > 0
                        || player.currentBookSkipOutro > 0
                        || player.audioTonePreset != .standard
                        || player.audioSkipStepSeconds != 15
                        || player.isCachingEpisodes
                    utilityCardButton(
                        topText: player.isCachingEpisodes ? "\(player.episodeCacheCompleted)/\(player.episodeCacheTotal)" : nil,
                        slot: player.isCachingEpisodes ? nil : .audioEnhance,
                        label: "跳过·增强",
                        isHighlighted: hasEnhancement
                    ) {
                        showAudioEnhancementsSheet = true
                    }
                } else {
                    utilityCardButton(
                        topText: nil,
                        slot: .audioVoiceEngine,
                        label: player.selectedVoiceDisplayName,
                        isHighlighted: player.engineConfig.activeEngine != .system || !player.selectedVoiceIdentifier.isEmpty
                    ) {
                        showVoiceSheet = true
                    }
                }

                utilityCardButton(
                    topText: nil,
                    slot: .audioAmbient,
                    fallbackSymbol: AmbientSoundStore.shared.isEnabled ? "waveform.circle.fill" : "waveform",
                    label: "白噪音",
                    isHighlighted: AmbientSoundStore.shared.isEnabled
                ) {
                    showAmbientSheet = true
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
                        Label(player.isAudioStreamMode ? "播完本集停止" : "播完本章停止", systemImage: player.sleepTimerMode == .endOfChapter ? "checkmark" : "book.closed")
                    }
                    Button {
                        player.setSleepAfterChapters(2)
                    } label: {
                        Label(player.isAudioStreamMode ? "播完 2 集停止" : "播完 2 章停止", systemImage: player.sleepTimerMode == .chaptersRemaining(2) ? "checkmark" : "books.vertical")
                    }
                    Button {
                        player.setSleepAfterChapters(3)
                    } label: {
                        Label(player.isAudioStreamMode ? "播完 3 集停止" : "播完 3 章停止", systemImage: player.sleepTimerMode == .chaptersRemaining(3) ? "checkmark" : "books.vertical")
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
                        slot: player.formattedSleepRemaining == nil ? .audioSleepTimer : nil,
                        label: "定时",
                        isHighlighted: player.sleepTimerMode != .off
                    )
                }
                .buttonStyle(.plain)

                utilityCardButton(
                    topText: nil,
                    slot: .audioTOC,
                    label: player.isAudioStreamMode ? "剧集" : "目录",
                    isHighlighted: false
                ) {
                    presentAudioTOC()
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
        slot: ThemeIconSlot?,
        fallbackSymbol: String? = nil,
        label: String,
        isHighlighted: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            utilityCardLabel(topText: topText, slot: slot, fallbackSymbol: fallbackSymbol, label: label, isHighlighted: isHighlighted)
        }
        .buttonStyle(.plain)
    }

    private func utilityCardLabel(
        topText: String?,
        slot: ThemeIconSlot?,
        fallbackSymbol: String? = nil,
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
            } else if let slot {
                ThemeSlotIconView(slot: slot, size: 14, weight: .semibold, fallbackSymbol: fallbackSymbol)
                    .foregroundStyle(isHighlighted ? palette.accent : palette.inkPrimary)
            }
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(isHighlighted ? palette.accent : palette.inkSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .liquidGlassSurface(
            palette,
            in: RoundedRectangle(cornerRadius: 15, style: .continuous),
            interactive: true,
            tintOverride: isHighlighted ? palette.accent.opacity(0.14) : nil
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(
                    isHighlighted ? palette.accent.opacity(0.38) : .clear,
                    lineWidth: 0.9
                )
        )
    }
}

/// Isolated playback progress scrubber so 250 ms `audioCurrentTime` ticks only
/// re-render the slider/time labels and never invalidate `AudiobookPlayerView`
/// or its presented TOC sheet.
private struct AudiobookProgressScrubberView: View {
    @Environment(TTSPlayer.self) private var player

    let palette: AppSkinPalette

    @State private var isScrubbing = false
    @State private var scrubbingValue: Double = 0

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
        VStack(spacing: 6) {
            if let anchor = player.lastSeekAnchor {
                HStack {
                    Spacer()
                    Button {
                        player.undoLastSeek()
                    } label: {
                        Label(
                            anchor.isAudioStream
                                ? "回到刚才 \(LocalAudioProvider.formatDuration(anchor.seconds))"
                                : "回到刚才位置",
                            systemImage: "arrow.uturn.backward"
                        )
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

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
    }
}
