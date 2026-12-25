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

            // 5-Key Primary Transport (unified Liquid Glass buttons flanking the primary play orb)
            HStack(spacing: 0) {
                transportButton(
                    symbol: "backward.end.fill",
                    label: player.isAudioStreamMode ? "上集" : "上章",
                    enabled: player.canGoPreviousChapter && !player.isLoadingChapter
                ) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
                    player.previousChapter()
                }

                Spacer(minLength: 6)

                transportButton(
                    symbol: player.isAudioStreamMode ? "gobackward.\(player.audioSkipStepSeconds)" : "gobackward",
                    label: player.isAudioStreamMode ? "后退\(player.audioSkipStepSeconds)秒" : "上一段",
                    enabled: !player.isLoadingChapter
                ) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                    if player.isAudioStreamMode {
                        player.skipAudio(by: -Double(player.audioSkipStepSeconds))
                    } else {
                        player.previousParagraph()
                    }
                }

                Spacer(minLength: 6)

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
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                    .frame(width: 64, height: 64)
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
                .buttonStyle(StudyCardPressStyle())
                .accessibilityLabel(player.isPlaying ? "暂停播放" : "开始播放")

                Spacer(minLength: 6)

                transportButton(
                    symbol: player.isAudioStreamMode ? "goforward.\(player.audioSkipStepSeconds)" : "goforward",
                    label: player.isAudioStreamMode ? "快进\(player.audioSkipStepSeconds)秒" : "下一段",
                    enabled: !player.isLoadingChapter
                ) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                    if player.isAudioStreamMode {
                        player.skipAudio(by: Double(player.audioSkipStepSeconds))
                    } else {
                        player.nextParagraph()
                    }
                }

                Spacer(minLength: 6)

                transportButton(
                    symbol: "forward.end.fill",
                    label: player.isAudioStreamMode ? "下集" : "下章",
                    enabled: player.canGoNextChapter && !player.isLoadingChapter
                ) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
                    player.nextChapter()
                }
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

                AudiobookSleepTimerMenuButton(palette: palette)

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

    private func transportButton(
        symbol: String,
        label: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 16.5, weight: .semibold))
                    .frame(height: 19)
                Text(label)
                    .font(.system(size: 9.5, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(enabled ? palette.inkPrimary : palette.inkMuted.opacity(0.45))
            .frame(width: 56, height: 50)
            .liquidGlassSurface(
                palette,
                in: RoundedRectangle(cornerRadius: 15, style: .continuous),
                interactive: enabled
            )
            .opacity(enabled ? 1 : 0.65)
        }
        .buttonStyle(StudyCardPressStyle())
        .disabled(!enabled)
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
        .buttonStyle(StudyCardPressStyle())
    }

    private func utilityCardLabel(
        topText: String?,
        slot: ThemeIconSlot?,
        fallbackSymbol: String? = nil,
        label: String,
        isHighlighted: Bool
    ) -> some View {
        VStack(spacing: 4) {
            Group {
                if let topText {
                    Text(topText)
                        .font(.system(size: 13, weight: .bold).monospacedDigit())
                        .foregroundStyle(isHighlighted ? palette.accent : palette.inkPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                } else if let slot {
                    ThemeSlotIconView(slot: slot, size: 15, weight: .semibold, customImageSize: 19, fallbackSymbol: fallbackSymbol)
                        .foregroundStyle(isHighlighted ? palette.accent : palette.inkPrimary)
                }
            }
            .frame(height: 20)

            Text(label)
                .font(.system(size: 10.5, weight: isHighlighted ? .semibold : .medium))
                .foregroundStyle(isHighlighted ? palette.accent : palette.inkSecondary)
                .lineLimit(1)
                .padding(.horizontal, 4)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .liquidGlassSurface(
            palette,
            in: RoundedRectangle(cornerRadius: 15, style: .continuous),
            interactive: true
        )
        .overlay(alignment: .topTrailing) {
            if isHighlighted {
                Circle()
                    .fill(palette.accent)
                    .frame(width: 5, height: 5)
                    .padding(6)
            }
        }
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
                .transition(.move(edge: .top).combined(with: .opacity))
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
        .animation(AppMotion.snappy, value: player.lastSeekAnchor != nil)
    }
}

/// Isolated sleep-timer menu button so 1 Hz countdown ticks never invalidate the full
/// `AudiobookPlayerView` tree or re-render its transcript desk.
private struct AudiobookSleepTimerMenuButton: View {
    @Environment(TTSPlayer.self) private var player

    let palette: AppSkinPalette

    var body: some View {
        let topText = player.formattedSleepRemaining
        let isHighlighted = player.sleepTimerMode != .off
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
            VStack(spacing: 4) {
                ZStack {
                    if let topText, !topText.isEmpty {
                        Text(topText)
                            .font(.system(size: 13, weight: .bold).monospacedDigit())
                            .foregroundStyle(isHighlighted ? palette.accent : palette.inkPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                    } else {
                        ThemeSlotIconView(slot: .audioSleepTimer, size: 15, weight: .semibold, customImageSize: 19)
                            .foregroundStyle(isHighlighted ? palette.accent : palette.inkPrimary)
                    }
                }
                .frame(height: 20)

                Text("定时")
                    .font(.system(size: 10.5, weight: isHighlighted ? .semibold : .medium))
                    .foregroundStyle(isHighlighted ? palette.accent : palette.inkSecondary)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .liquidGlassSurface(
                palette,
                in: RoundedRectangle(cornerRadius: 15, style: .continuous),
                interactive: true
            )
            .overlay(alignment: .topTrailing) {
                if isHighlighted {
                    Circle()
                        .fill(palette.accent)
                        .frame(width: 5, height: 5)
                        .padding(6)
                }
            }
        }
        .buttonStyle(.plain)
    }
}
