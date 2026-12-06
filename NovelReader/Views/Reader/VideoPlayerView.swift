import AVFoundation
@preconcurrency import KSPlayer
import SwiftData
import SwiftUI

/// Full-screen immersive video & short-drama player powered by **KSPlayer** (AVPlayer + FFmpeg/Metal automatic fallback).
/// Supports:
/// - Anti-hotlink headers (`Referer`, `User-Agent`, `Cookie`) for both AVPlayer & FFmpeg kernels
/// - Swipe Up/Down to switch episodes (with background next-episode stream prefetch)
/// - Swipe Left/Right for ±10s skip, Double-Tap to Play/Pause, Long-Press for temporary 2.0× speed
/// - Interactive seek bar, playback speed menu, Fit/Fill aspect toggle, kernel switcher, and episode drawer
struct VideoPlayerView: View {
    private enum KernelPreference: String, CaseIterable, Identifiable {
        case auto = "自动(硬解优先)"
        case ffmpeg = "强制 FFmpeg"
        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPrivacyLocked) private var appPrivacyLocked
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var ttsPlayer
    @Query private var sourceRecords: [BookSourceRecord]

    let book: Book
    var chapterResolver: ((BookDescriptor) async throws -> [ChapterMeta])? = nil
    @State private var resources: ChapterMediaResources<LegadoProvider.ResolvedVideoStream>

    init(book: Book, initialStream: LegadoProvider.ResolvedVideoStream? = nil, chapterResolver: ((BookDescriptor) async throws -> [ChapterMeta])? = nil) {
        self.book = book
        self.chapterResolver = chapterResolver
        _resources = State(initialValue: ChapterMediaResources(initial: initialStream, chapterIndex: book.currentChapterIndex))
    }

    @State private var playerCoordinator = KSVideoPlayer.Coordinator()
    @State private var isAspectFill = false
    @State private var chapters: [Chapter] = []
    @State private var currentIndex: Int = 0
    @State private var activeStream: LegadoProvider.ResolvedVideoStream?
    @State private var activeOptions: KSOptions = VideoPlayerView.makeOptions(headers: [:], forceFFmpeg: false)
    @State private var kernelPreference: KernelPreference = .auto
    @State private var playbackRate: Float = 1.0
    @State private var isBoostSpeedActive = false
    @State private var isPlaying = false
    @State private var isBuffering = true
    @State private var currentTime: Double = 0
    @State private var totalTime: Double = 0
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0
    @State private var errorMessage: String?
    @State private var showHUD = true
    @State private var showEpisodesSheet = false
    @State private var gestureToast: String?
    @State private var toastTask: Task<Void, Never>?
    @State private var prefetchedStreams: [Int: LegadoProvider.ResolvedVideoStream] = [:]
    @State private var prefetchTask: Task<Void, Never>?
    @State private var reloadToken = UUID()
    @State private var loads = MediaLoadSession()
    @State private var prefetchSourceJSON: String?
    @State private var prefetchSourceURL: String?
    @State private var isVisible = false
    @State private var privacyRequiresPlay = false
    @State private var privacyResumeSeconds: Double?
    @State private var loadPrivacyGeneration: UInt64?

    private let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    private var isPrivacyLocked: Bool { appPrivacyLocked || ttsPlayer.isPrivacyLocked }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var currentEpisodeTitle: String {
        guard chapters.indices.contains(currentIndex) else { return book.title }
        return chapters[currentIndex].title
    }

    var body: some View {
        ZStack {
            AppSkinPalette.media.canvas.ignoresSafeArea()

            // 1. KSPlayer Full-Bleed Hardware/FFmpeg Video Canvas
            if let stream = activeStream {
                let itemEpoch = loads.epoch
                let itemToken = reloadToken
                let itemCoordinator = playerCoordinator
                KSVideoPlayer(coordinator: itemCoordinator, url: stream.url, options: activeOptions)
                    .onPlay { cur, total in
                        guard isCurrentItem(epoch: itemEpoch, token: itemToken), !isScrubbing else { return }
                        if cur.isFinite { currentTime = max(0, cur) }
                        if total.isFinite && total > 0 { totalTime = total }
                    }
                    .onStateChanged { layer, state in
                        if isPrivacyLocked || privacyRequiresPlay {
                            if state == .readyToPlay || state == .bufferFinished { layer.pause() }
                            return
                        }
                        guard isCurrentItem(epoch: itemEpoch, token: itemToken) else {
                            if state == .readyToPlay || state == .bufferFinished { layer.pause() }
                            return
                        }
                        switch state {
                        case .preparing, .buffering:
                            isBuffering = true
                        case .readyToPlay, .bufferFinished:
                            isBuffering = false
                            isPlaying = true
                            if let seconds = privacyResumeSeconds {
                                privacyResumeSeconds = nil
                                itemCoordinator.seek(time: seconds)
                            }
                            layer.player.contentMode = isAspectFill ? .scaleAspectFill : .scaleAspectFit
                            layer.player.playbackRate = isBoostSpeedActive ? 2.0 : playbackRate
                        case .paused:
                            isBuffering = false
                            isPlaying = false
                        case .playedToTheEnd:
                            isPlaying = false
                        case .error:
                            isBuffering = false
                            isPlaying = false
                        default:
                            break
                        }
                    }
                    .onFinish { _, error in
                        guard isCurrentItem(epoch: itemEpoch, token: itemToken) else { return }
                        if let error {
                            // If AVPlayer failed under auto mode, automatically retry once with FFmpeg kernel
                            if kernelPreference == .auto {
                                kernelPreference = .ffmpeg
                                showToast("已自动切换 FFmpeg 内核重试")
                                reloadCurrentStreamWithNewOptions()
                            } else {
                                errorMessage = "播放出错：\(error.localizedDescription)"
                                isBuffering = false
                            }
                        } else if currentIndex + 1 < chapters.count {
                            let nextIndex = currentIndex + 1
                            showToast("自动连播下一集")
                            Task {
                                guard isCurrentItem(epoch: itemEpoch, token: itemToken) else { return }
                                await playEpisode(at: nextIndex)
                            }
                        }
                    }
                    .onSwipe { direction in
                        guard isCurrentItem(epoch: itemEpoch, token: itemToken) else { return }
                        handleSwipe(direction, epoch: itemEpoch, token: itemToken)
                    }
                    .id(itemToken)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        guard isCurrentItem(epoch: itemEpoch, token: itemToken) else { return }
                        togglePlayPause()
                    }
                    .onTapGesture {
                        guard isCurrentItem(epoch: itemEpoch, token: itemToken) else { return }
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showHUD.toggle()
                        }
                    }
                    .onLongPressGesture(minimumDuration: 0.35, pressing: { pressing in
                        guard isCurrentItem(epoch: itemEpoch, token: itemToken) else { return }
                        if pressing {
                            if !isBoostSpeedActive {
                                isBoostSpeedActive = true
                                playerCoordinator.playbackRate = 2.0
                            }
                        } else if isBoostSpeedActive {
                            isBoostSpeedActive = false
                            playerCoordinator.playbackRate = playbackRate
                        }
                    }, perform: {})
            }

            // 2. Buffering / Error Overlays
            if privacyRequiresPlay {
                VStack(spacing: 14) {
                    Text("视频播放已暂停")
                        .font(.bookSerif(size: 18, weight: .semibold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                    Button("继续视频") {
                        togglePlayPause()
                    }
                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                    .disabled(isPrivacyLocked)
                }
            } else if let errorMessage {
                VStack(spacing: 14) {
                    Image(systemName: "play.slash.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(AppSkinPalette.media.ink.opacity(0.8))
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(AppSkinPalette.media.ink.opacity(0.9))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                    HStack(spacing: 12) {
                        Button("重试当前集") {
                            privacyRequiresPlay = false
                            Task { await playEpisode(at: currentIndex, forceRefetch: true) }
                        }
                        .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))

                        if kernelPreference == .auto {
                            Button("切 FFmpeg 内核") {
                                kernelPreference = .ffmpeg
                                self.errorMessage = nil
                                reloadCurrentStreamWithNewOptions()
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppSkinPalette.media.ink)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(AppSkinPalette.media.controlSurface.opacity(0.18), in: Capsule())
                        }
                    }
                }
            } else if isBuffering {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.regular)
                        .tint(AppSkinPalette.media.ink)
                    Text(activeStream == nil ? "正在解析视频流…" : "KSPlayer 缓冲中…")
                        .font(.caption)
                        .foregroundStyle(AppSkinPalette.media.ink.opacity(0.85))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .allowsHitTesting(false)
            }

            // 3. Speed-Boost / Gesture Feedback Pill
            if isBoostSpeedActive {
                VStack {
                    Label("2.0× 快进中 · 松手恢复", systemImage: "forward.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(AppSkinPalette.media.scrim.opacity(0.65), in: Capsule())
                        .padding(.top, 58)
                    Spacer()
                }
                .allowsHitTesting(false)
            } else if let gestureToast {
                VStack {
                    Text(gestureToast)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(AppSkinPalette.media.scrim.opacity(0.68), in: Capsule())
                        .padding(.top, 58)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            // 4. Floating Immersive Top & Bottom HUD
            if showHUD {
                VStack {
                    topHUD
                    Spacer()
                    bottomHUD
                }
                .transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(!showHUD)
        .sheet(isPresented: $showEpisodesSheet) {
            episodesDrawerSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .task {
            guard !Task.isCancelled else { return }
            isVisible = true
            guard !isPrivacyLocked else {
                privacyRequiresPlay = true
                isBuffering = false
                return
            }
            await bootstrap()
        }
        .onChange(of: isPrivacyLocked, initial: true) { _, locked in
            if locked { pauseForPrivacyLock() }
        }
        .onChange(of: ttsPlayer.privacyGeneration) { _, _ in
            pauseForPrivacyLock()
        }
        .onDisappear {
            isVisible = false
            _ = loads.begin()
            reloadToken = UUID()
            activeStream = nil
            resources.clear()
            privacyResumeSeconds = nil
            prefetchTask?.cancel()
            prefetchTask = nil
            prefetchedStreams.removeAll()
            toastTask?.cancel()
            playerCoordinator.resetPlayer()
        }
    }

    // MARK: - Immersive HUD

    private var topHUD: some View {
        HStack(spacing: 10) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppSkinPalette.media.ink)
                    .frame(width: 36, height: 36)
                    .background(AppSkinPalette.media.scrim.opacity(0.42), in: Circle())
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(book.title)
                    .font(.bookSerif(size: 15, weight: .bold))
                    .foregroundStyle(AppSkinPalette.media.ink)
                    .lineLimit(1)
                Text("\(currentEpisodeTitle) · 第 \(currentIndex + 1)/\(max(1, chapters.count)) 集")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(AppSkinPalette.media.ink.opacity(0.78))
                    .lineLimit(1)
            }

            Spacer()

            // Aspect Fill / Fit toggle (essential for 9:16 short dramas vs 16:9 shows)
            Button {
                isAspectFill.toggle()
                playerCoordinator.isScaleAspectFill = isAspectFill
                showToast(isAspectFill ? "画面已铺满全屏" : "画面已自适应比例")
            } label: {
                Image(systemName: isAspectFill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppSkinPalette.media.ink)
                    .frame(width: 34, height: 34)
                    .background(AppSkinPalette.media.scrim.opacity(0.42), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("切换画面填充比例")

            // Kernel Menu (Auto AVPlayer->FFmpeg vs Force FFmpeg)
            Menu {
                ForEach(KernelPreference.allCases) { pref in
                    Button {
                        guard kernelPreference != pref else { return }
                        kernelPreference = pref
                        reloadCurrentStreamWithNewOptions()
                        showToast("已切换内核：\(pref.rawValue)")
                    } label: {
                        HStack {
                            Text(pref.rawValue)
                            if kernelPreference == pref {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Text(kernelPreference == .ffmpeg ? "FFmpeg" : "KS内核")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppSkinPalette.media.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(AppSkinPalette.media.scrim.opacity(0.45), in: Capsule())
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 16)
        .background(
            LinearGradient(
                colors: [AppSkinPalette.media.scrim.opacity(0.72), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .top)
        )
    }

    private var bottomHUD: some View {
        VStack(spacing: 10) {
            // Seek bar
            HStack(spacing: 8) {
                Text(Self.formatClock(isScrubbing ? scrubValue : currentTime))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(AppSkinPalette.media.ink.opacity(0.85))
                    .frame(width: 42, alignment: .leading)

                Slider(
                    value: Binding(
                        get: { isScrubbing ? scrubValue : currentTime },
                        set: { newVal in
                            isScrubbing = true
                            scrubValue = newVal
                        }
                    ),
                    in: 0...max(1, totalTime),
                    onEditingChanged: { editing in
                        if !editing {
                            isScrubbing = false
                            currentTime = scrubValue
                            playerCoordinator.seek(time: scrubValue)
                        }
                    }
                )
                .tint(palette.accent)

                Text(Self.formatClock(totalTime))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(AppSkinPalette.media.ink.opacity(0.75))
                    .frame(width: 42, alignment: .trailing)
            }

            // Action Controls Row
            HStack(spacing: 14) {
                Button {
                    togglePlayPause()
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isPlaying ? "暂停视频" : "继续视频")
                .accessibilityIdentifier("video-play-pause")

                Button {
                    if currentIndex > 0 {
                        privacyRequiresPlay = false
                        Task { await playEpisode(at: currentIndex - 1) }
                    }
                } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(currentIndex > 0 ? AppSkinPalette.media.ink : AppSkinPalette.media.ink.opacity(0.35))
                }
                .disabled(currentIndex <= 0)
                .buttonStyle(.plain)

                Button {
                    if currentIndex + 1 < chapters.count {
                        privacyRequiresPlay = false
                        Task { await playEpisode(at: currentIndex + 1) }
                    }
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(currentIndex + 1 < chapters.count ? AppSkinPalette.media.ink : AppSkinPalette.media.ink.opacity(0.35))
                }
                .disabled(currentIndex + 1 >= chapters.count)
                .buttonStyle(.plain)

                Spacer()

                // Playback Rate Menu
                Menu {
                    ForEach(rates, id: \.self) { r in
                        Button {
                            playbackRate = r
                            playerCoordinator.playbackRate = r
                            showToast(String(format: "倍速 %.2gx", r))
                        } label: {
                            HStack {
                                Text(String(format: "%.2gx", r))
                                if abs(playbackRate - r) < 0.01 {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Text(String(format: "%.2gx", playbackRate))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(AppSkinPalette.media.controlSurface.opacity(0.16), in: Capsule())
                }

                // Episode Drawer Button
                Button {
                    showEpisodesSheet = true
                } label: {
                    Label("选集", systemImage: "list.bullet")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(palette.accent.opacity(0.88), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            Text("上下滑切集 · 左右滑快进退 · 长按 2× 倍速")
                .font(.system(size: 10))
                .foregroundStyle(AppSkinPalette.media.ink.opacity(0.5))
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 16)
        .background(
            LinearGradient(
                colors: [.clear, AppSkinPalette.media.scrim.opacity(0.80)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        )
    }

    // MARK: - Episode Drawer Sheet

    private var episodesDrawerSheet: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 9)], spacing: 9) {
                    ForEach(Array(chapters.enumerated()), id: \.element.id) { idx, ch in
                        let isCurrent = (idx == currentIndex)
                        Button {
                            showEpisodesSheet = false
                            privacyRequiresPlay = false
                            Task { await playEpisode(at: idx) }
                        } label: {
                            Text(ch.title)
                                .font(.caption2.weight(isCurrent ? .bold : .regular))
                                .foregroundStyle(isCurrent ? palette.primaryButtonFg : palette.inkPrimary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 10)
                                .background(
                                    isCurrent ? palette.accent : palette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("选集（共 \(chapters.count) 集）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { showEpisodesSheet = false }
                        .foregroundStyle(palette.accent)
                }
            }
        }
    }

    // MARK: - Playback & Prefetch Logic

    private static func makeOptions(headers: [String: String], forceFFmpeg: Bool) -> KSOptions {
        KSOptions.firstPlayerType = forceFFmpeg ? KSMEPlayer.self : KSAVPlayer.self
        KSOptions.secondPlayerType = KSMEPlayer.self
        KSOptions.isAutoPlay = true
        KSOptions.isSecondOpen = true
        KSOptions.canStartPictureInPictureAutomaticallyFromInline = true

        let opts = KSOptions()
        opts.isSecondOpen = true
        opts.isAccurateSeek = true
        opts.hardwareDecode = true
        opts.asynchronousDecompression = true
        opts.canStartPictureInPictureAutomaticallyFromInline = true
        opts.maxBufferDuration = 30
        opts.preferredForwardBufferDuration = 5
        if !headers.isEmpty {
            opts.appendHeader(headers)
            if let ref = headers["Referer"] ?? headers["referer"] {
                opts.referer = ref
            }
            if let ua = headers["User-Agent"] ?? headers["user-agent"] {
                opts.userAgent = ua
            }
        }
        return opts
    }

    private func togglePlayPause() {
        guard !isPrivacyLocked else { return }
        privacyRequiresPlay = false
        if activeStream == nil {
            if let stream = resources.takePrivacyResume(at: currentIndex) {
                startStream(stream, index: currentIndex, epoch: beginLoad())
                return
            }
            Task { await bootstrap() }
            return
        }
        guard let layer = playerCoordinator.playerLayer else { return }
        if isPlaying {
            layer.pause()
            isPlaying = false
            showToast("已暂停")
        } else {
            layer.play()
            isPlaying = true
            showToast("继续播放")
        }
    }

    private func pauseForPrivacyLock() {
        privacyRequiresPlay = true
        if activeStream != nil {
            privacyResumeSeconds = currentTime
        }
        resources.pauseForPrivacy()
        _ = loads.begin()
        reloadToken = UUID()
        activeStream = nil
        prefetchTask?.cancel()
        prefetchTask = nil
        prefetchedStreams.removeAll()
        playerCoordinator.resetPlayer()
        isPlaying = false
        isBuffering = false
        isBoostSpeedActive = false
    }

    private func beginLoad() -> UUID {
        loadPrivacyGeneration = ttsPlayer.privacyGeneration
        return loads.begin()
    }

    private func canCommit(epoch: UUID) -> Bool {
        isVisible && !isPrivacyLocked && !privacyRequiresPlay
            && loadPrivacyGeneration == ttsPlayer.privacyGeneration
            && loads.isCurrent(epoch) && !Task.isCancelled
    }

    private func handleSwipe(_ direction: UISwipeGestureRecognizer.Direction, epoch: UUID, token: UUID) {
        switch direction {
        case .up:
            if currentIndex + 1 < chapters.count {
                let index = currentIndex + 1
                showToast("切换下一集")
                Task {
                    guard isCurrentItem(epoch: epoch, token: token) else { return }
                    await playEpisode(at: index)
                }
            } else {
                showToast("已是最后一集")
            }
        case .down:
            if currentIndex > 0 {
                let index = currentIndex - 1
                showToast("切换上一集")
                Task {
                    guard isCurrentItem(epoch: epoch, token: token) else { return }
                    await playEpisode(at: index)
                }
            } else {
                showToast("已是第一集")
            }
        case .right:
            playerCoordinator.skip(interval: 10)
            showToast("快进 10 秒")
        case .left:
            playerCoordinator.skip(interval: -10)
            showToast("快退 10 秒")
        default:
            break
        }
    }

    private func reloadCurrentStreamWithNewOptions() {
        guard let stream = activeStream, canCommit(epoch: loads.epoch) else { return }
        isBuffering = true
        isBoostSpeedActive = false
        activeOptions = Self.makeOptions(headers: stream.headers, forceFFmpeg: kernelPreference == .ffmpeg)
        reloadToken = UUID()
        replacePlayerCoordinator()
    }

    private func replacePlayerCoordinator() {
        playerCoordinator.resetPlayer()
        let coordinator = KSVideoPlayer.Coordinator()
        coordinator.isScaleAspectFill = isAspectFill
        playerCoordinator = coordinator
    }

    private func resolveProvider() -> LegadoProvider? {
        guard let rec = sourceRecords.first(where: { $0.sourceURL == book.sourceIdentifier }),
              let src = rec.parsedSource else {
            return nil
        }
        return LegadoProvider(source: src)
    }

    private func bootstrap() async {
        guard isVisible, !isPrivacyLocked, !privacyRequiresPlay, !Task.isCancelled else { return }
        let epoch = beginLoad()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)

        chapters = book.sortedChapters
        currentIndex = min(max(book.currentChapterIndex, 0), max(0, chapters.count - 1))

        let fetchChapters = chapterResolver ?? resolveProvider().map { provider in
            { (descriptor: BookDescriptor) in try await provider.fetchChapters(for: descriptor) }
        }
        if chapters.isEmpty, let fetchChapters {
            var failed = false
            await loads.load(epoch: epoch, resolve: {
                try await fetchChapters(BookDescriptor(book: book))
            }, success: { metas in
                guard canCommit(epoch: epoch) else { return }
                for m in metas {
                    let ch = Chapter(index: m.index, title: m.title, url: m.url, book: book)
                    modelContext.insert(ch)
                }
                book.totalChapters = metas.count
                try? modelContext.save()
                chapters = book.sortedChapters
                currentIndex = min(max(book.currentChapterIndex, 0), max(0, chapters.count - 1))
            }, failure: { error in
                guard canCommit(epoch: epoch) else { return }
                failed = true
                errorMessage = "选集列表加载失败：\(error.localizedDescription)"
                isBuffering = false
            })
            guard !failed, canCommit(epoch: epoch) else { return }
        }

        guard canCommit(epoch: epoch) else { return }
        await resources.bootstrap(at: currentIndex, use: { stream in
            startStream(stream, index: currentIndex, epoch: epoch)
        }, resolve: {
            await playEpisode(at: currentIndex)
        })
    }

    private func playEpisode(at index: Int, forceRefetch: Bool = false) async {
        guard isVisible, !isPrivacyLocked, !privacyRequiresPlay, !Task.isCancelled else { return }
        resources.beginChapter()
        privacyResumeSeconds = nil
        let sourceJSON = sourceRecords.first(where: { $0.sourceURL == book.sourceIdentifier })?.rawJSON
        let cached = !forceRefetch && prefetchSourceURL == book.sourceIdentifier && prefetchSourceJSON == sourceJSON ? prefetchedStreams[index] : nil
        let epoch = beginLoad()
        prefetchTask?.cancel()
        prefetchTask = nil
        prefetchedStreams.removeAll()
        prefetchSourceJSON = nil
        prefetchSourceURL = nil
        reloadToken = UUID()
        activeStream = nil
        playerCoordinator.resetPlayer()
        isPlaying = false
        isBoostSpeedActive = false
        guard chapters.indices.contains(index) else {
            isBuffering = false
            errorMessage = "当前作品暂无可播放剧集"
            return
        }
        guard let provider = resolveProvider() else {
            isBuffering = false
            errorMessage = "未找到对应的视频书源"
            return
        }

        currentIndex = index
        currentTime = 0
        totalTime = 0
        errorMessage = nil
        isBuffering = true

        if let cached {
            startStream(cached, index: index, epoch: epoch)
            return
        }

        let ch = chapters[index]
        let meta = ChapterMeta(index: ch.index, title: ch.title, url: ch.url)
        await loads.load(epoch: epoch, resolve: {
            try await provider.fetchVideoStream(for: BookDescriptor(book: book), chapter: meta)
        }, success: { stream in
            startStream(stream, index: index, epoch: epoch)
        }, failure: { error in
            guard canCommit(epoch: epoch) else { return }
            isBuffering = false
            errorMessage = error.localizedDescription
        })
    }

    private func isCurrentItem(epoch: UUID, token: UUID) -> Bool {
        canCommit(epoch: epoch) && reloadToken == token && activeStream != nil
    }

    private func startStream(_ stream: LegadoProvider.ResolvedVideoStream, index: Int, epoch: UUID) {
        guard canCommit(epoch: epoch) else { return }
        resources.commit(stream, at: index)
        replacePlayerCoordinator()
        activeOptions = Self.makeOptions(headers: stream.headers, forceFFmpeg: kernelPreference == .ffmpeg)
        activeStream = stream
        reloadToken = UUID()
        currentIndex = index
        book.currentChapterIndex = index
        book.lastReadAt = .now
        if book.unreadUpdateCount > 0 { book.unreadUpdateCount = 0 }
        try? modelContext.save()
        scheduleNextEpisodePrefetch(epoch: epoch)
    }

    /// Pre-resolves the next episode's video stream URL in the background so swiping up plays instantaneously.
    private func scheduleNextEpisodePrefetch(epoch: UUID) {
        prefetchTask?.cancel()
        let nextIdx = currentIndex + 1
        guard canCommit(epoch: epoch), chapters.indices.contains(nextIdx),
              prefetchedStreams[nextIdx] == nil,
              let sourceJSON = sourceRecords.first(where: { $0.sourceURL == book.sourceIdentifier })?.rawJSON,
              let provider = resolveProvider() else { return }

        let nextCh = chapters[nextIdx]
        let sourceURL = book.sourceIdentifier
        let descriptor = BookDescriptor(book: book)
        let meta = ChapterMeta(index: nextCh.index, title: nextCh.title, url: nextCh.url)

        prefetchTask = Task {
            if let stream = try? await provider.fetchVideoStream(for: descriptor, chapter: meta) {
                guard canCommit(epoch: epoch),
                      book.sourceIdentifier == sourceURL,
                      sourceRecords.first(where: { $0.sourceURL == book.sourceIdentifier })?.rawJSON == sourceJSON else { return }
                prefetchSourceJSON = sourceJSON
                prefetchSourceURL = sourceURL
                prefetchedStreams[nextIdx] = stream
            }
        }
    }

    private func showToast(_ text: String) {
        toastTask?.cancel()
        withAnimation(.easeInOut(duration: 0.16)) {
            gestureToast = text
        }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.2)) {
                    gestureToast = nil
                }
            }
        }
    }

    private static func formatClock(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "00:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}
