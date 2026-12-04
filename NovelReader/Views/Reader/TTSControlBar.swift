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
    let onExpand: () -> Void
    let onClose: () -> Void

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        HStack(spacing: 11) {
            // Left: mini hardcover or waveform badge
            if let book = player.activeBook {
                HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 5)
                    .frame(width: 32, height: 42)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(palette.accent.opacity(0.14))
                    TTSWaveformView(isPlaying: player.isPlaying, color: palette.accent, height: 14)
                }
                .frame(width: 36, height: 36)
            }

            // Center: title + live spoken excerpt
            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    TTSWaveformView(isPlaying: player.isPlaying, color: palette.accent, height: 10)
                    Text(player.currentBookTitle.isEmpty ? "正在听书" : player.currentBookTitle)
                        .font(.bookSerif(size: 13.5, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    if let sleep = player.formattedSleepRemaining {
                        Text(sleep)
                            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                    }
                }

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

            Spacer(minLength: 4)

            // Right: Play/Pause + Close
            Button {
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
                    }
                }
                .frame(width: 34, height: 34)
                .background(palette.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? "暂停听书" : "继续听书")

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(palette.inkSecondary)
                    .frame(width: 26, height: 26)
                    .background(palette.cardElevated, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭听书")
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .padding(.vertical, 8)
        .background {
            if palette.usesHardShadow {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(palette.cardSurface)
                    .shadow(color: palette.shelfShadow, radius: 0, x: 2.5, y: 2.5)
            } else {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(palette.cardSurface.opacity(0.76))
                    )
                    .shadow(color: palette.shelfShadow.opacity(0.85), radius: 14, y: 6)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
        )
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture(perform: onExpand)
    }
}
