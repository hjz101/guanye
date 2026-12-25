import SwiftUI

/// Animated 3-bar equalizer waveform reflecting live TTS playback state.
struct TTSWaveformView: View {
    let isPlaying: Bool
    let color: Color
    var height: CGFloat = 13

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !isPlaying)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<3, id: \.self) { idx in
                    let phase = t * 5.2 + Double(idx) * 1.35
                    let factor: CGFloat = isPlaying ? CGFloat(0.32 + 0.68 * (0.5 + 0.5 * sin(phase))) : 0.34
                    Capsule()
                        .fill(color)
                        .frame(width: 2.5, height: max(3, height * factor))
                }
            }
            .frame(height: height, alignment: .bottom)
        }
    }
}

/// Sleek frosted study-styled Mini Player pill floating above the 3+1 bottom dock
/// across Bookshelf / Discover / Settings / Search, or at the bottom of ReaderView.
struct TTSMiniPlayerBar: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @Bindable var player: TTSPlayer
    var embeddedInTabAccessory: Bool = false
    let onExpand: () -> Void
    let onClose: () -> Void

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        HStack(spacing: 11) {
            // Left: mini hardcover or reading/listening mode badge
            if let book = player.activeBook {
                HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 5)
                    .frame(width: 32, height: 42)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(palette.accent.opacity(0.14))
                    ThemeSlotIconView(
                        slot: player.isAudioStreamMode ? .readerTTS : .tabBookshelf,
                        size: 15,
                        weight: .semibold,
                        fallbackSymbol: player.isAudioStreamMode ? "headphones" : "book.fill"
                    )
                    .foregroundStyle(palette.accent)
                }
                .frame(width: 36, height: 36)
            }

            // Center: mode icon + title + isolated live subtitle & sleep countdown so 0.5s ticks don't redraw cover or glass bar
            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 5) {
                    ThemeSlotIconView(
                        slot: player.isAudioStreamMode ? .readerTTS : .tabBookshelf,
                        size: 10.5,
                        weight: .semibold,
                        customImageSize: 13,
                        fallbackSymbol: player.isAudioStreamMode ? "headphones" : "book.fill"
                    )
                    .foregroundStyle(palette.accent)
                    TTSWaveformView(isPlaying: player.isPlaying, color: palette.accent, height: 10)
                    Text(player.currentBookTitle.isEmpty ? (player.isAudioStreamMode ? "正在听书" : "正在朗读") : player.currentBookTitle)
                        .font(.appTitle(size: 13.5, weight: .bold, palette: palette))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    TTSMiniPlayerSleepBadge(player: player, palette: palette)
                }

                TTSMiniPlayerSubtitleView(player: player, palette: palette)
            }

            Spacer(minLength: 4)

            // Right: Play/Pause + Close
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.65)
                player.togglePlayPause()
            } label: {
                Group {
                    if player.isLoadingChapter {
                        ProgressView()
                            .tint(palette.primaryButtonFg)
                            .scaleEffect(0.75)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .offset(x: player.isPlaying ? 0 : 1)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: 34, height: 34)
                .background(palette.accent, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.92))
            .accessibilityLabel(player.isPlaying ? "暂停听书" : "继续听书")

            Button {
                UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.5)
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(palette.inkSecondary)
                    .frame(width: 26, height: 26)
                    .background(palette.cardElevated, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.92))
            .accessibilityLabel("关闭听书")
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .padding(.vertical, embeddedInTabAccessory ? 4 : 8)
        .background {
            if !embeddedInTabAccessory {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(.clear)
                    .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture(perform: onExpand)
    }
}

private struct TTSMiniPlayerSleepBadge: View {
    let player: TTSPlayer
    let palette: AppSkinPalette

    var body: some View {
        if let sleep = player.formattedSleepRemaining {
            Text(sleep)
                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(palette.accent)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(palette.accent.opacity(0.12), in: Capsule())
        }
    }
}

private struct TTSMiniPlayerSubtitleView: View {
    let player: TTSPlayer
    let palette: AppSkinPalette

    var body: some View {
        Text(
            player.isLoadingChapter
                ? "正在加载章节..."
                : (player.isAudioStreamMode && player.audioDuration > 0
                    ? "\(player.currentChapterTitle) · \(player.formattedAudioCurrentTime)/\(player.formattedAudioDuration)"
                    : (player.currentExcerpt.isEmpty ? player.currentChapterTitle : player.currentExcerpt))
        )
        .font(.caption)
        .foregroundStyle(palette.inkSecondary)
        .lineLimit(1)
    }
}
