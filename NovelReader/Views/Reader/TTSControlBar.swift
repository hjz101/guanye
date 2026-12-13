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

            // Center: title + isolated live subtitle & sleep countdown so 0.5s ticks don't redraw cover or glass bar
            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    TTSWaveformView(isPlaying: player.isPlaying, color: palette.accent, height: 10)
                    Text(player.currentBookTitle.isEmpty ? "正在听书" : player.currentBookTitle)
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
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? "暂停听书" : "继续听书")

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(palette.inkSecondary)
                    .frame(width: 26, height: 26)
                    .background(palette.cardElevated, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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

/// Pure geometry helper for edge-snapping and safe-bounds clamping of the floating reader TTS orb.
enum TTSFloatingOrbGeometry {
    static let orbSize: CGFloat = 44
    static let horizontalInset: CGFloat = 12
    static let verticalTopMargin: CGFloat = 72
    static let verticalBottomMargin: CGFloat = 24
    static let defaultYRatio: CGFloat = 0.82

    static func verticalBounds(in height: CGFloat) -> (minY: CGFloat, maxY: CGFloat) {
        let half = orbSize / 2
        let minY = min(height / 2, verticalTopMargin + half)
        let maxY = max(minY, height - verticalBottomMargin - half)
        return (minY, maxY)
    }

    static func centerPosition(in size: CGSize, isLeadingEdge: Bool, yRatio: CGFloat) -> CGPoint {
        let half = orbSize / 2
        let minX = horizontalInset + half
        let maxX = max(minX, size.width - horizontalInset - half)
        let x = isLeadingEdge ? minX : maxX
        let (minY, maxY) = verticalBounds(in: size.height)
        let clampedRatio = min(max(yRatio, 0), 1)
        let y = minY + (maxY - minY) * clampedRatio
        return CGPoint(x: x, y: y)
    }

    static func clampedPoint(_ point: CGPoint, in size: CGSize) -> CGPoint {
        let half = orbSize / 2
        let minX = horizontalInset + half
        let maxX = max(minX, size.width - horizontalInset - half)
        let (minY, maxY) = verticalBounds(in: size.height)
        return CGPoint(
            x: min(max(point.x, minX), maxX),
            y: min(max(point.y, minY), maxY)
        )
    }

    static func snappedEdgeAndRatio(for point: CGPoint, in size: CGSize) -> (isLeadingEdge: Bool, yRatio: CGFloat) {
        let isLeadingEdge = point.x < size.width / 2
        let (minY, maxY) = verticalBounds(in: size.height)
        let clampedY = min(max(point.y, minY), maxY)
        let span = maxY - minY
        let ratio = span > 0 ? (clampedY - minY) / span : defaultYRatio
        return (isLeadingEdge, min(max(ratio, 0), 1))
    }
}

/// Compact 44×44pt Liquid Glass floating orb for ReaderView that stays out of the way of novel text.
/// Drag to snap to the left/right edge, single-tap to expand into the full TTSMiniPlayerBar (auto-collapses after 4s),
/// or long-press to toggle play/pause directly.
struct TTSFloatingReaderOrb: View {
    @Bindable var player: TTSPlayer
    let palette: AppSkinPalette
    let onExpandFullPlayer: () -> Void
    let onClose: () -> Void

    @AppStorage("reader.ttsOrb.isLeadingEdge") private var isLeadingEdge: Bool = false
    @AppStorage("reader.ttsOrb.yRatio") private var yRatio: Double = Double(TTSFloatingOrbGeometry.defaultYRatio)

    @State private var isExpanded: Bool = false
    @State private var dragTranslation: CGSize = .zero
    @State private var isDragging: Bool = false
    @State private var autoCollapseTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            if isExpanded {
                Color.clear
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    .onTapGesture {
                        collapseToOrb()
                    }

                VStack {
                    Spacer()
                    TTSMiniPlayerBar(
                        player: player,
                        onExpand: {
                            cancelAutoCollapse()
                            isExpanded = false
                            onExpandFullPlayer()
                        },
                        onClose: {
                            cancelAutoCollapse()
                            isExpanded = false
                            onClose()
                        }
                    )
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                GeometryReader { proxy in
                    let restPoint = TTSFloatingOrbGeometry.centerPosition(
                        in: proxy.size,
                        isLeadingEdge: isLeadingEdge,
                        yRatio: CGFloat(yRatio)
                    )
                    let activePoint = isDragging
                        ? TTSFloatingOrbGeometry.clampedPoint(
                            CGPoint(
                                x: restPoint.x + dragTranslation.width,
                                y: restPoint.y + dragTranslation.height
                            ),
                            in: proxy.size
                        )
                        : restPoint

                    orbContent
                        .position(activePoint)
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 6)
                                .onChanged { value in
                                    isDragging = true
                                    dragTranslation = value.translation
                                }
                                .onEnded { value in
                                    let predicted = CGPoint(
                                        x: restPoint.x + value.predictedEndTranslation.width * 0.35 + value.translation.width * 0.65,
                                        y: restPoint.y + value.translation.height
                                    )
                                    let snapped = TTSFloatingOrbGeometry.snappedEdgeAndRatio(for: predicted, in: proxy.size)
                                    withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                                        isLeadingEdge = snapped.isLeadingEdge
                                        yRatio = Double(snapped.yRatio)
                                        dragTranslation = .zero
                                        isDragging = false
                                    }
                                }
                        )
                }
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.84), value: isExpanded)
        .onChange(of: player.isPlaying) { _, _ in
            if isExpanded {
                scheduleAutoCollapse()
            }
        }
        .onChange(of: player.isActive) { _, active in
            if !active {
                cancelAutoCollapse()
                isExpanded = false
            }
        }
        .onDisappear {
            cancelAutoCollapse()
        }
    }

    private var orbContent: some View {
        ZStack {
            if player.isLoadingChapter {
                ProgressView()
                    .tint(palette.accent)
                    .scaleEffect(0.75)
            } else {
                TTSWaveformView(
                    isPlaying: player.isPlaying,
                    color: player.isPlaying ? palette.accent : palette.inkSecondary,
                    height: 15
                )
            }
        }
        .frame(width: TTSFloatingOrbGeometry.orbSize, height: TTSFloatingOrbGeometry.orbSize)
        .liquidGlassSurface(palette, in: Circle(), interactive: true)
        .overlay(
            Circle()
                .strokeBorder(
                    palette.accent.opacity(player.isPlaying ? 0.35 : 0.14),
                    lineWidth: 1
                )
        )
        .shadow(
            color: palette.shelfShadow,
            radius: isDragging ? 14 : 8,
            y: isDragging ? 6 : 3
        )
        .scaleEffect(isDragging ? 1.08 : 1.0)
        .contentShape(Circle())
        .onTapGesture {
            expandToBar()
        }
        .onLongPressGesture(minimumDuration: 0.45) {
            togglePlayPauseWithHaptic()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(player.isPlaying ? "正在听书，点击展开控制条，长按暂停" : "听书已暂停，点击展开控制条，长按继续播放")
        .accessibilityAddTraits(.isButton)
    }

    private func expandToBar() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
            isExpanded = true
        }
        scheduleAutoCollapse()
    }

    private func collapseToOrb() {
        cancelAutoCollapse()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
            isExpanded = false
        }
    }

    private func togglePlayPauseWithHaptic() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        player.togglePlayPause()
    }

    private func scheduleAutoCollapse() {
        autoCollapseTask?.cancel()
        autoCollapseTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                isExpanded = false
            }
        }
    }

    private func cancelAutoCollapse() {
        autoCollapseTask?.cancel()
        autoCollapseTask = nil
    }
}
