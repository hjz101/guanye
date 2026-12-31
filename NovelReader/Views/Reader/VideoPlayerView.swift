import AVFoundation
import SwiftData
import SwiftUI

/// Pure native AVFoundation short-drama & video player.
/// Features:
/// - True Douyin / Hongguo vertical-swipe paging (`UIScrollView` 3-slot live `AVPlayerLayer` pool)
/// - Background next-episode first-frame prebuffering & URL lookahead for instant switching
/// - Anti-hotlink HTTP headers (`Referer`, `User-Agent`, `Cookie`) via `AVURLAsset`
/// - Native Picture-in-Picture, horizontal pan scrubbing, double-tap play/pause, long-press 2.0× speed
/// - iOS 27 Liquid Glass immersive HUD with clean-screen mode & episode drawer
struct VideoPlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPrivacyLocked) var appPrivacyLocked
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) var ttsPlayer

    let book: Book
    var chapterResolver: ((BookDescriptor) async throws -> [ChapterMeta])? = nil
    @State var resources: ChapterMediaResources<LegadoProvider.ResolvedVideoStream>

    init(
        book: Book,
        initialStream: LegadoProvider.ResolvedVideoStream? = nil,
        chapterResolver: ((BookDescriptor) async throws -> [ChapterMeta])? = nil
    ) {
        self.book = book
        self.chapterResolver = chapterResolver
        _resources = State(initialValue: ChapterMediaResources(initial: initialStream, chapterIndex: book.currentChapterIndex))
    }

    @State var engine = ShortDramaPlayerEngine()
    @State var chapters: [Chapter] = []
    @State var currentIndex: Int = 0
    @State var scrollTriggerID = UUID()
    @State var loads = MediaLoadSession()
    @State var isVisible = false
    @State var privacyRequiresPlay = false
    @State var loadPrivacyGeneration: UInt64?
    @State var bootstrapErrorMessage: String?
    @State var isBootstrapping = true

    enum VideoSleepMode: Equatable {
        case off
        case episodes(Int)
        case countdown(Int)

        var shortBadge: String? {
            switch self {
            case .off: return nil
            case .episodes(let n): return n <= 1 ? "本集" : "\(n)集"
            case .countdown(let sec):
                let m = max(1, (sec + 59) / 60)
                return "\(m)m"
            }
        }
    }

    @State private var showHUD = true
    @State private var isCleanScreen = false
    @State private var isLandscapeFullscreen = false
    @State private var showEpisodesSheet = false
    @State private var showSourceSwitch = false
    @State private var showSkipConfigSheet = false
    @State private var showSubtitleAndCacheSheet = false
    @State private var showHighlightAndDanmakuSheet = false
    @State private var isEpisodesReversed = false
    @State private var episodeChunkIndex = 0
    @State private var hudAutoHideTask: Task<Void, Never>?
    @State var videoSleepMode: VideoSleepMode = .off
    @State var videoSleepTask: Task<Void, Never>?
    @State private var skipIntroSeconds: Int = 0
    @State private var skipOutroSeconds: Int = 0
    @State private var isScrubbingSlider = false
    @State private var horizontalScrubOrigin: Double?
    @State private var horizontalScrubTarget: Double?
    @State var gestureToast: String?
    @State var toastTask: Task<Void, Never>?
    @State private var watchRecorder = ReadingIntervalRecorder()
    @State private var previewAutoAdd = PreviewAutoAddTimer()
    @State private var showPreviewShelfPrompt = false

    private let rates: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0]

    var isPrivacyLocked: Bool { appPrivacyLocked || ttsPlayer.isPrivacyLocked }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var activeErrorMessage: String? {
        bootstrapErrorMessage ?? engine.errorMessage
    }

    private var isBufferingOverlayVisible: Bool {
        !privacyRequiresPlay && activeErrorMessage == nil && (isBootstrapping || engine.isBuffering)
    }

    private var currentEpisodeTitle: String {
        guard chapters.indices.contains(currentIndex) else { return book.title }
        return chapters[currentIndex].title
    }


    var body: some View {
        // iOS 1 MB stack guard: separates player ZStack from 20+ outer animation/sheet modifiers.
        AnyView(ZStack {
            AppSkinPalette.media.canvas.ignoresSafeArea()

            // 1. Native Vertical-Swipe 3-Slot AVPlayerLayer Feed
            ShortDramaFeedView(
                engine: engine,
                episodeCount: chapters.count,
                activeIndex: currentIndex,
                poolVersion: engine.poolVersion,
                isAspectFill: engine.isAspectFill,
                isInteractionDisabled: privacyRequiresPlay || isPrivacyLocked,
                scrollTriggerID: scrollTriggerID,
                onPageSettled: { settledIndex in
                    handleSettledPage(settledIndex)
                },
                onSingleTap: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        if isCleanScreen {
                            isCleanScreen = false
                            showHUD = true
                        } else {
                            showHUD.toggle()
                        }
                    }
                    scheduleHUDAutoHide()
                },
                onDoubleTap: {
                    togglePlayPause()
                },
                onBoostSpeedChanged: { pressing in
                    withAnimation(AppMotion.snappy) {
                        engine.isBoostSpeedActive = pressing
                    }
                },
                onHorizontalScrub: { phase in
                    handleHorizontalScrub(phase)
                }
            )
            .ignoresSafeArea()

            // 2. Center State Overlays (Privacy / Error / Buffering / Horizontal Scrub)
            if privacyRequiresPlay {
                VStack(spacing: 16) {
                    Text("视频播放已暂停")
                        .font(.bookSerif(size: 19, weight: .semibold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                        .fixedSize(horizontal: true, vertical: true)
                    Button("继续视频") {
                        togglePlayPause()
                    }
                    .fixedSize(horizontal: true, vertical: true)
                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                    .disabled(isPrivacyLocked)
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 22)
                .background(
                    AppSkinPalette.media.scrim.opacity(0.72),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else if let errorMessage = activeErrorMessage {
                VStack(spacing: 16) {
                    Image(systemName: "play.slash.fill")
                        .font(.system(size: 38, weight: .medium))
                        .foregroundStyle(AppSkinPalette.media.ink.opacity(0.9))
                    Text(errorMessage)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Button("返回") {
                            if !book.isInBookshelf {
                                engine.pause()
                                showPreviewShelfPrompt = true
                            } else {
                                dismiss()
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                        .padding(.horizontal, 16)
                        .frame(minWidth: 44, minHeight: 44)
                        .background(AppSkinPalette.media.ink.opacity(0.16), in: Capsule())
                        .buttonStyle(.plain)

                        if chapters.count > 1 {
                            Button("选集") {
                                showEpisodesSheet = true
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppSkinPalette.media.ink)
                            .padding(.horizontal, 16)
                            .frame(minWidth: 44, minHeight: 44)
                            .background(AppSkinPalette.media.ink.opacity(0.16), in: Capsule())
                            .contentShape(Capsule())
                            .buttonStyle(.plain)
                        }

                        Button("重试当前集") {
                            privacyRequiresPlay = false
                            bootstrapErrorMessage = nil
                            if chapters.isEmpty {
                                Task { await bootstrap() }
                            } else {
                                engine.retryCurrentEpisode()
                            }
                        }
                        .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                    }
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .background(
                    AppSkinPalette.media.scrim.opacity(0.72),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                )
                .padding(.horizontal, 24)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
                .onAppear {
                    showHUD = true
                }
            } else if let scrubTarget = horizontalScrubTarget {
                horizontalScrubPill(target: scrubTarget)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
            } else if isBufferingOverlayVisible {
                AppLoadingIndicator(
                    text: engine.activeStream == nil ? "正在解析视频流…" : "正在缓冲…",
                    tint: AppSkinPalette.media.ink
                )
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
            } else if !engine.isPlaying && !isCleanScreen && engine.activeStream != nil {
                Button {
                    togglePlayPause()
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                        .frame(width: 68, height: 68)
                        .liquidGlassSurface(palette, in: Circle(), interactive: true)
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.93))
                .accessibilityLabel("继续播放")
                .transition(.scale(scale: 0.86).combined(with: .opacity))
            }

            // 3. Speed-Boost / Gesture Toast Pill
            VideoPlayerSpeedToastOverlay(
                isBoostSpeedActive: engine.isBoostSpeedActive,
                gestureToast: gestureToast,
                palette: palette
            )

            // 3.4 Cloud + Local Timed Danmaku Overlay (isolated from VideoPlayerView body)
            if !engine.isAudioOnlyBackgroundMode && !isCleanScreen {
                DramaDanmakuOverlayView(
                    engine: engine,
                    seriesTitle: book.title,
                    episodeIndex: currentIndex
                )
            }

            // 3.5 Live External Subtitle Overlay (isolated from VideoPlayerView body)
            if !engine.isAudioOnlyBackgroundMode {
                VStack {
                    Spacer()
                    VideoSubtitleOverlayView(engine: engine, bookID: book.id, episodeIndex: currentIndex)
                        .padding(.bottom, showHUD && !isCleanScreen ? 116 : 36)
                }
                .allowsHitTesting(false)
            }

            // 3.6 Audio-Only Background Listening Stage (关屏纯听剧模式)
            if engine.isAudioOnlyBackgroundMode {
                VideoAudioOnlyStageView(
                    book: book,
                    engine: engine,
                    episodeTitle: currentEpisodeTitle,
                    episodeIndex: currentIndex,
                    totalEpisodes: chapters.count,
                    onTogglePlayPause: { togglePlayPause() },
                    onPreviousEpisode: { jumpToEpisode(currentIndex - 1, animated: true) },
                    onNextEpisode: { jumpToEpisode(currentIndex + 1, animated: true) },
                    onOpenHighlightAndDanmaku: { showHighlightAndDanmakuSheet = true },
                    onExitAudioOnly: {
                        withAnimation(AppMotion.snappy) {
                            engine.disableAudioOnlyBackgroundMode()
                        }
                        showToast("已恢复视频画面")
                    }
                )
                .transition(.opacity)
                .zIndex(25)
            }

            // 4. Immersive Liquid Glass HUD or Clean-Screen Restore Orb
            if isCleanScreen {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        LiquidGlassIconOrb(palette: palette) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isCleanScreen = false
                                showHUD = true
                            }
                        } label: {
                            Image(systemName: "eye")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(AppSkinPalette.media.ink)
                        }
                        .accessibilityLabel("退出清屏")
                        .padding(.trailing, 16)
                        .padding(.bottom, 24)
                    }
                }
                .transition(.opacity)
            } else if showHUD && !engine.isAudioOnlyBackgroundMode {
                VStack(spacing: 0) {
                    AnyView(topHUD)
                        .adaptiveHUDWidth(maxWidth: 760)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    Spacer()
                    if !isLandscapeFullscreen {
                        HStack(alignment: .bottom, spacing: 12) {
                            Spacer()
                            AnyView(rightActionRail)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                        .padding(.trailing, 14)
                        .padding(.bottom, 14)
                    }
                    AnyView(bottomHUD)
                        .adaptiveHUDWidth(maxWidth: 760)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }

            if showEpisodesSheet && (horizontalSizeClass == .regular || isLandscapeFullscreen) {
                HStack(spacing: 0) {
                    Color.black.opacity(0.28)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(AppMotion.snappy) { showEpisodesSheet = false }
                        }
                    episodesDrawerSheet
                        .frame(width: 340)
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .padding(.vertical, 16)
                        .padding(.trailing, 14)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
                .zIndex(40)
            }
        })
        .animation(AppMotion.snappy, value: showEpisodesSheet)
        .animation(AppMotion.snappy, value: showHUD)
        .animation(AppMotion.snappy, value: isCleanScreen)
        .animation(AppMotion.snappy, value: engine.isPlaying)
        .animation(AppMotion.snappy, value: engine.isBoostSpeedActive)
        .animation(AppMotion.gentle, value: isBufferingOverlayVisible)
        .animation(AppMotion.snappy, value: horizontalScrubTarget != nil)
        .animation(AppMotion.gentle, value: activeErrorMessage != nil)
        .animation(AppMotion.gentle, value: privacyRequiresPlay)
        .background {
            VideoPlayerKeyboardShortcutsHost(
                onTogglePlayPause: { togglePlayPause() },
                onSkipBackward: {
                    guard engine.duration > 0 else { return }
                    engine.seek(to: max(0, engine.currentTime - 10), accurate: true)
                },
                onSkipForward: {
                    guard engine.duration > 0 else { return }
                    engine.seek(to: min(engine.duration, engine.currentTime + 10), accurate: true)
                },
                onEscape: {
                    if showEpisodesSheet {
                        showEpisodesSheet = false
                    } else {
                        dismiss()
                    }
                }
            )
        }
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.size.width > proxy.size.height
        } action: { _, landscape in
            if isLandscapeFullscreen != landscape {
                isLandscapeFullscreen = landscape
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(!showHUD || isCleanScreen)
        .sheet(isPresented: Binding(
            get: { showEpisodesSheet && !(horizontalSizeClass == .regular || isLandscapeFullscreen) },
            set: { if !$0 { showEpisodesSheet = false } }
        )) {
            AnyView(episodesDrawerSheet)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showSourceSwitch) {
            SourceSwitchSheet(book: book, currentChapterTitle: currentEpisodeTitle) {
                Task { await reloadVideoAfterSourceSwitch() }
            }
        }
        .sheet(isPresented: $showSkipConfigSheet) {
            AnyView(skipIntroOutroSheet)
                .presentationDetents([.height(310)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
        }
        .sheet(isPresented: $showSubtitleAndCacheSheet) {
            VideoSubtitleAndCacheSheet(
                bookID: book.id,
                episodeIndex: currentIndex,
                episodeTitle: currentEpisodeTitle,
                activeStream: engine.activeStream,
                onToast: { showToast($0) }
            )
        }
        .sheet(isPresented: $showHighlightAndDanmakuSheet) {
            DramaHighlightAndDanmakuSheet(
                book: book,
                engine: engine,
                episodeIndex: currentIndex,
                episodeTitle: currentEpisodeTitle,
                onToast: { showToast($0) }
            )
        }
        .task(id: "\(book.title)|\(currentIndex)|\(DramaDanmakuService.shared.isEnabled)") {
            guard DramaDanmakuService.shared.isEnabled else { return }
            await DramaDanmakuService.shared.loadDanmaku(seriesTitle: book.title, episodeIndex: currentIndex)
        }
        .task {
            guard !Task.isCancelled else { return }
            isVisible = true
            loadBookSkipConfig()
            syncVideoIdleTimer()
            if ttsPlayer.wantsPlayback || ttsPlayer.isPlaying { ttsPlayer.togglePlayPause() }
            wireEngineCallbacks()
            guard !isPrivacyLocked else {
                privacyRequiresPlay = true
                isBootstrapping = false
                return
            }
            watchRecorder.begin(bookID: book.id, bookTitle: book.title, at: .now)
            await bootstrap()
            scheduleHUDAutoHide()
        }
        .onChange(of: isPrivacyLocked, initial: true) { _, locked in
            syncVideoIdleTimer()
            if locked {
                watchRecorder.suspend(at: .now)
                previewAutoAdd.pause()
                pauseForPrivacyLock()
            } else if isVisible {
                watchRecorder.begin(bookID: book.id, bookTitle: book.title, at: .now)
                syncVideoPreviewAutoAdd()
            }
        }
        .onChange(of: engine.isPlaying) { _, _ in
            syncVideoIdleTimer()
            syncVideoPreviewAutoAdd()
            scheduleHUDAutoHide()
        }
        .onChange(of: showHUD) { _, visible in
            if visible { scheduleHUDAutoHide() } else { hudAutoHideTask?.cancel() }
        }
        .onChange(of: scenePhase) { _, phase in
            syncVideoPreviewAutoAdd()
            engine.setBackgroundAudioDetached(phase != .active)
        }
        .onChange(of: currentIndex) { _, _ in
            engine.refreshAudioOnlyNowPlaying(seriesTitle: book.title, episodeTitle: currentEpisodeTitle)
        }
        .onChange(of: ttsPlayer.privacyGeneration) { _, _ in
            previewAutoAdd.pause()
            pauseForPrivacyLock()
        }
        .onDisappear {
            isVisible = false
            if isLandscapeFullscreen {
                requestVideoOrientation(.portrait)
            }
            hudAutoHideTask?.cancel()
            videoSleepTask?.cancel()
            UIApplication.shared.isIdleTimerDisabled = false
            previewAutoAdd.pause()
            if engine.currentTime.isFinite {
                book.audioResumeSeconds = engine.currentTime > 2 ? Int(engine.currentTime) : 0
            }
            for interval in watchRecorder.finish(at: .now, minimumSeconds: 5) {
                modelContext.insert(ReadingSession(
                    bookID: interval.bookID, bookTitle: interval.bookTitle,
                    dayKey: interval.dayKey, durationSeconds: interval.durationSeconds,
                    startedAt: interval.startedAt, activityKind: .reading
                ))
            }
            try? modelContext.save()
            _ = loads.begin()
            resources.clear()
            toastTask?.cancel()
            engine.teardown()
        }
        .alert("是否加入书架？", isPresented: $showPreviewShelfPrompt) {
            Button("加入书架") {
                previewAutoAdd.stop(clearAccumulatedFor: book.id)
                BookshelfPreviewCoordinator.promoteToBookshelf(book, in: modelContext)
                dismiss()
            }
            Button("不加入", role: .destructive) {
                previewAutoAdd.stop(clearAccumulatedFor: book.id)
                engine.teardown()
                BookshelfPreviewCoordinator.discardPreviewBook(
                    book,
                    in: modelContext,
                    ttsPlayer: ttsPlayer,
                    themeManager: themeManager
                )
                dismiss()
            }
            Button("继续观看", role: .cancel) {
                engine.play()
            }
        } message: {
            Text("是否将《\(book.title)》加入书架，保留当前观看进度？")
        }
    }

    private func syncVideoPreviewAutoAdd() {
        if isVisible && !isPrivacyLocked && scenePhase == .active && engine.isPlaying {
            previewAutoAdd.start(book: book, modelContext: modelContext) { notice in
                showToast(notice)
            }
        } else {
            previewAutoAdd.pause()
        }
    }

    // MARK: - Top Immersive Liquid Glass HUD

    private var topHUD: some View {
        HStack(spacing: 10) {
            LiquidGlassIconOrb(palette: palette) {
                if isLandscapeFullscreen {
                    toggleLandscapeFullscreen()
                } else if !book.isInBookshelf {
                    engine.pause()
                    showPreviewShelfPrompt = true
                } else {
                    dismiss()
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppSkinPalette.media.ink)
            }
            .accessibilityLabel(isLandscapeFullscreen ? "退出横屏" : "返回")

            VStack(alignment: .leading, spacing: 2) {
                Text(book.title)
                    .font(.bookSerif(size: 15, weight: .bold))
                    .foregroundStyle(AppSkinPalette.media.ink)
                    .lineLimit(1)
                Text("\(currentEpisodeTitle) · 第 \(currentIndex + 1)/\(max(1, chapters.count)) 集")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(AppSkinPalette.media.ink.opacity(0.82))
                    .lineLimit(1)
            }

            Spacer()

            if book.sourceType == .legadoVideo {
                LiquidGlassIconOrb(palette: palette) {
                    showSourceSwitch = true
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                }
                .accessibilityLabel("切换视频书源")
            }

            AirPlayRoutePickerButton(
                tintColor: UIColor(AppSkinPalette.media.ink),
                activeTintColor: UIColor(palette.accent)
            )
            .frame(width: 44, height: 44)
            .liquidGlassSurface(palette, in: Circle(), interactive: true)
            .accessibilityLabel("AirPlay 投屏")

            if engine.isPiPSupported {
                LiquidGlassIconOrb(palette: palette) {
                    engine.togglePictureInPicture()
                } label: {
                    Image(systemName: engine.isPiPActive ? "pip.exit" : "pip.enter")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                }
                .accessibilityLabel("画中画")
            }

            LiquidGlassIconOrb(palette: palette) {
                toggleLandscapeFullscreen()
            } label: {
                Image(systemName: isLandscapeFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppSkinPalette.media.ink)
            }
            .accessibilityLabel(isLandscapeFullscreen ? "退出横屏模式" : "切换横屏模式")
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

    // MARK: - Right-Side Short-Drama Floating Liquid Glass Rail

    private var rightActionRail: some View {
        VStack(spacing: 14) {
            // Episodes Drawer
            VStack(spacing: 4) {
                LiquidGlassIconOrb(palette: palette, tint: palette.accent.opacity(0.35)) {
                    showEpisodesSheet = true
                } label: {
                    Image(systemName: "list.bullet.rectangle.portrait")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                }
                Text("选集")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppSkinPalette.media.ink.opacity(0.9))
            }

            // Speed Menu
            VStack(spacing: 4) {
                Menu {
                    ForEach(rates, id: \.self) { r in
                        Button {
                            engine.playbackRate = r
                            UserDefaults.standard.set(r, forKey: "video.playbackRate")
                            showToast(String(format: "倍速 %.2g×", r))
                        } label: {
                            HStack {
                                Text(String(format: "%.2g×", r))
                                if abs(engine.playbackRate - r) < 0.01 {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Text(String(format: "%.2g×", engine.playbackRate))
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                        .liquidGlassSurface(palette, in: Circle(), interactive: true)
                }
                Text("倍速")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppSkinPalette.media.ink.opacity(0.9))
            }

            // Video Quality Menu
            VStack(spacing: 4) {
                let isCustomQuality = engine.selectedVariantID != nil || engine.qualityPreference != .auto
                Menu {
                    if engine.activeResolution.width > 0 && engine.activeResolution.height > 0 {
                        Text("当前画面 \(Int(engine.activeResolution.width.rounded()))×\(Int(engine.activeResolution.height.rounded()))")
                        Divider()
                    }
                    if engine.discoveredQualities.count > 1 {
                        Button {
                            engine.selectQualityPreference(.auto)
                            UserDefaults.standard.set(VideoQualityPreference.auto.rawValue, forKey: "video.preferredQuality")
                            showToast("清晰度：自动")
                        } label: {
                            HStack {
                                Text("自动（自适应）")
                                if engine.selectedVariantID == nil && engine.qualityPreference == .auto {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                        ForEach(engine.discoveredQualities) { variant in
                            Button {
                                engine.selectDiscoveredQuality(variant)
                                showToast("清晰度：\(variant.label)")
                            } label: {
                                HStack {
                                    Text(variant.menuTitle)
                                    if engine.selectedVariantID == variant.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } else {
                        ForEach(VideoQualityPreference.allCases) { pref in
                            Button {
                                engine.selectQualityPreference(pref)
                                UserDefaults.standard.set(pref.rawValue, forKey: "video.preferredQuality")
                                showToast("清晰度：\(pref.shortLabel)")
                            } label: {
                                HStack {
                                    Text(pref.displayTitle)
                                    if engine.selectedVariantID == nil && engine.qualityPreference == pref {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                } label: {
                    Text(engine.activeQualityShortLabel)
                        .font(.system(size: 11, weight: .bold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(AppSkinPalette.media.ink)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                        .liquidGlassSurface(
                            palette,
                            in: Circle(),
                            interactive: true,
                            tintOverride: isCustomQuality ? palette.accent.opacity(0.35) : nil
                        )
                }
                .accessibilityLabel("视频清晰度")
                Text("清晰度")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppSkinPalette.media.ink.opacity(0.9))
            }

            // Skip Intro/Outro Toggle
            VStack(spacing: 4) {
                let hasSkip = skipIntroSeconds > 0 || skipOutroSeconds > 0
                LiquidGlassIconOrb(palette: palette, tint: hasSkip ? palette.accent.opacity(0.35) : nil) {
                    showSkipConfigSheet = true
                } label: {
                    Image(systemName: "forward.frame")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                }
                .accessibilityLabel("跳过片头片尾")
                Text(hasSkip ? "已跳过" : "片头尾")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppSkinPalette.media.ink.opacity(0.9))
            }

            // Sleep Timer Menu
            VStack(spacing: 4) {
                Menu {
                    Button {
                        cancelVideoSleepTimer()
                    } label: {
                        Label("关闭定时", systemImage: videoSleepMode == .off ? "checkmark" : "xmark")
                    }
                    Divider()
                    Button("播完本集暂停") { setVideoSleepEpisodes(1) }
                    Button("播完 3 集暂停") { setVideoSleepEpisodes(3) }
                    Button("播完 5 集暂停") { setVideoSleepEpisodes(5) }
                    Divider()
                    ForEach([15, 30, 45, 60], id: \.self) { mins in
                        Button("\(mins) 分钟后暂停") { setVideoSleepMinutes(mins) }
                    }
                } label: {
                    Group {
                        if let badge = videoSleepMode.shortBadge {
                            Text(badge)
                                .font(.caption2.monospacedDigit().weight(.bold))
                        } else {
                            Image(systemName: "moon.zzz")
                                .font(.system(size: 15, weight: .semibold))
                        }
                    }
                    .foregroundStyle(AppSkinPalette.media.ink)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                    .liquidGlassSurface(
                        palette,
                        in: Circle(),
                        interactive: true,
                        tintOverride: videoSleepMode != .off ? palette.accent.opacity(0.35) : nil
                    )
                }
                Text("定时")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppSkinPalette.media.ink.opacity(0.9))
            }

            // Clean-Screen Toggle
            VStack(spacing: 4) {
                LiquidGlassIconOrb(palette: palette) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isCleanScreen = true
                        showHUD = false
                    }
                } label: {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                }
                .accessibilityLabel("清屏模式")
                Text("清屏")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppSkinPalette.media.ink.opacity(0.9))
            }

            // Subtitle & Offline Cache Sheet
            VStack(spacing: 4) {
                LiquidGlassIconOrb(palette: palette) {
                    showSubtitleAndCacheSheet = true
                    scheduleHUDAutoHide()
                } label: {
                    ThemeSlotIconView(slot: .audioSubtitles, size: 16, weight: .semibold, customImageSize: 22)
                        .foregroundStyle(AppSkinPalette.media.ink)
                }
                .accessibilityLabel("外挂字幕与离线缓存")
                Text("字幕")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppSkinPalette.media.ink.opacity(0.9))
            }

            // Highlight Markers & Timed Danmaku Sheet
            VStack(spacing: 4) {
                let isDanmakuOn = DramaDanmakuService.shared.isEnabled
                LiquidGlassIconOrb(palette: palette, tint: isDanmakuOn ? palette.accent.opacity(0.35) : nil) {
                    showHighlightAndDanmakuSheet = true
                    scheduleHUDAutoHide()
                } label: {
                    Image(systemName: "sparkles.tv")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                }
                .accessibilityLabel("高能打点与时间轴弹幕")
                Text("弹幕")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppSkinPalette.media.ink.opacity(0.9))
            }

            // Audio-Only Background Listening Mode Toggle
            VStack(spacing: 4) {
                LiquidGlassIconOrb(palette: palette) {
                    withAnimation(AppMotion.snappy) {
                        engine.setAudioOnlyBackgroundMode(
                            true,
                            seriesTitle: book.title,
                            episodeTitle: currentEpisodeTitle,
                            onPrevious: { jumpToEpisode(currentIndex - 1, animated: true) },
                            onNext: { jumpToEpisode(currentIndex + 1, animated: true) }
                        )
                    }
                    showToast("已开启关屏纯听剧，锁屏仍可连播")
                } label: {
                    Image(systemName: "headphones")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                }
                .accessibilityLabel("关屏纯听剧模式")
                Text("纯听")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppSkinPalette.media.ink.opacity(0.9))
            }
        }
    }

    // MARK: - Bottom Control & Buffered Seek HUD

    private var bottomHUD: some View {
        VStack(spacing: 10) {
            // Seek bar isolated into its own view so 200 ms time ticks do not invalidate VideoPlayerView
            VideoSeekBarView(
                engine: engine,
                palette: palette,
                highlightTimes: VideoHighlightMarkerStore.shared.markers(for: book.id, episodeIndex: currentIndex).map(\.timeSeconds),
                horizontalScrubTarget: horizontalScrubTarget,
                isScrubbingSlider: $isScrubbingSlider
            )

            // Action Controls Row (all ≥ 44×44pt)
            HStack(spacing: 8) {
                Button {
                    togglePlayPause()
                } label: {
                    Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(engine.isPlaying ? "暂停视频" : "继续视频")
                .accessibilityIdentifier("video-play-pause")

                Button {
                    jumpToEpisode(currentIndex - 1, animated: true)
                } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(currentIndex > 0 ? AppSkinPalette.media.ink : AppSkinPalette.media.ink.opacity(0.35))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .disabled(currentIndex <= 0)
                .buttonStyle(.plain)
                .accessibilityLabel("上一集")

                Button {
                    jumpToEpisode(currentIndex + 1, animated: true)
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(currentIndex + 1 < chapters.count ? AppSkinPalette.media.ink : AppSkinPalette.media.ink.opacity(0.35))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .disabled(currentIndex + 1 >= chapters.count)
                .buttonStyle(.plain)
                .accessibilityLabel("下一集")

                Spacer()

                if isLandscapeFullscreen {
                    landscapeInlineControls
                } else {
                    Text("上下滑切集 · 左右拖进度 · 长按 2×")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppSkinPalette.media.ink.opacity(0.62))
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, isLandscapeFullscreen ? 8 : 14)
        .padding(.bottom, isLandscapeFullscreen ? 10 : 16)
        .background(
            LinearGradient(
                colors: [.clear, AppSkinPalette.media.scrim.opacity(0.82)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        )
    }

    private func toggleLandscapeFullscreen() {
        let enterLandscape = !isLandscapeFullscreen
        engine.isAspectFill = false
        requestVideoOrientation(enterLandscape ? .landscapeRight : .portrait)
        showToast(enterLandscape ? "已切换横屏模式" : "已切换竖屏模式")
    }

    private func requestVideoOrientation(_ mask: UIInterfaceOrientationMask) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else {
            return
        }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
    }

    /// Compact horizontal control strip shown in the bottom deck during landscape playback
    /// so controls never overflow or collide vertically on 440pt-tall landscape screens.
    private var landscapeInlineControls: some View {
        HStack(spacing: 8) {
            Button {
                showEpisodesSheet = true
            } label: {
                Text("选集")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppSkinPalette.media.ink)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .contentShape(Capsule())
                    .liquidGlassSurface(palette, in: Capsule(), interactive: true)
            }
            .buttonStyle(.plain)

            Menu {
                ForEach(rates, id: \.self) { r in
                    Button {
                        engine.playbackRate = r
                        UserDefaults.standard.set(r, forKey: "video.playbackRate")
                        showToast(String(format: "倍速 %.2g×", r))
                    } label: {
                        HStack {
                            Text(String(format: "%.2g×", r))
                            if abs(engine.playbackRate - r) < 0.01 {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Text(String(format: "%.2g×", engine.playbackRate))
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(AppSkinPalette.media.ink)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .contentShape(Capsule())
                    .liquidGlassSurface(palette, in: Capsule(), interactive: true)
            }

            Menu {
                if engine.discoveredQualities.count > 1 {
                    Button("自动（自适应）") {
                        engine.selectQualityPreference(.auto)
                        UserDefaults.standard.set(VideoQualityPreference.auto.rawValue, forKey: "video.preferredQuality")
                        showToast("清晰度：自动")
                    }
                    ForEach(engine.discoveredQualities) { variant in
                        Button(variant.menuTitle) {
                            engine.selectDiscoveredQuality(variant)
                            showToast("清晰度：\(variant.label)")
                        }
                    }
                } else {
                    ForEach(VideoQualityPreference.allCases) { pref in
                        Button(pref.displayTitle) {
                            engine.selectQualityPreference(pref)
                            UserDefaults.standard.set(pref.rawValue, forKey: "video.preferredQuality")
                            showToast("清晰度：\(pref.shortLabel)")
                        }
                    }
                }
            } label: {
                Text(engine.activeQualityShortLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppSkinPalette.media.ink)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .contentShape(Capsule())
                    .liquidGlassSurface(palette, in: Capsule(), interactive: true)
            }

            Button {
                showSkipConfigSheet = true
            } label: {
                Image(systemName: "forward.frame")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppSkinPalette.media.ink)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                    .liquidGlassSurface(palette, in: Circle(), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("跳过片头片尾")

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isCleanScreen = true
                    showHUD = false
                }
            } label: {
                Image(systemName: "eye.slash")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppSkinPalette.media.ink)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                    .liquidGlassSurface(palette, in: Circle(), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("清屏模式")
        }
    }

    // MARK: - Horizontal Scrub Preview Pill

    private func horizontalScrubPill(target: Double) -> some View {
        let total = max(1, engine.duration)
        let ratio = min(1, max(0, target / total))
        let delta = Int((target - (horizontalScrubOrigin ?? target)).rounded())
        let deltaLabel = delta >= 0 ? "+\(delta)s" : "\(delta)s"

        return VStack(spacing: 8) {
            HStack(spacing: 6) {
                Text(Self.formatClock(target))
                    .font(.headline.monospacedDigit().weight(.bold))
                    .foregroundStyle(AppSkinPalette.media.ink)
                Text("/ \(Self.formatClock(engine.duration))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(AppSkinPalette.media.ink.opacity(0.72))
                Text(deltaLabel)
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(palette.accent)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(AppSkinPalette.media.ink.opacity(0.22))
                    Capsule().fill(palette.accent).frame(width: geo.size.width * ratio)
                }
            }
            .frame(width: 168, height: 4)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func handleHorizontalScrub(_ phase: HorizontalScrubPhase) {
        guard engine.duration > 0 else { return }
        switch phase {
        case .began:
            horizontalScrubOrigin = engine.currentTime
            horizontalScrubTarget = engine.currentTime
        case .changed(let delta):
            let origin = horizontalScrubOrigin ?? engine.currentTime
            let target = min(max(0, origin + delta), engine.duration)
            horizontalScrubTarget = target
        case .ended(let delta):
            let origin = horizontalScrubOrigin ?? engine.currentTime
            let target = min(max(0, origin + delta), engine.duration)
            horizontalScrubOrigin = nil
            horizontalScrubTarget = nil
            engine.seek(to: target, accurate: true)
        case .cancelled:
            horizontalScrubOrigin = nil
            horizontalScrubTarget = nil
        }
    }

    // MARK: - Episode Drawer Sheet (Grouped Ranges + Reverse Order + Watched Badges)

    private var episodesDrawerSheet: some View {
        let chunkSize = 50
        let total = chapters.count
        let chunkCount = max(1, (total + chunkSize - 1) / chunkSize)
        let activeChunk = min(max(0, episodeChunkIndex), chunkCount - 1)
        let rangeStart = activeChunk * chunkSize
        let rangeEnd = min(total, rangeStart + chunkSize)
        let visibleIndices: [Int] = {
            guard rangeStart < rangeEnd else { return [] }
            let base = Array(rangeStart..<rangeEnd)
            return isEpisodesReversed ? Array(base.reversed()) : base
        }()

        return NavigationStack {
            VStack(spacing: 0) {
                if chunkCount > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(0..<chunkCount, id: \.self) { chunk in
                                let s = chunk * chunkSize + 1
                                let e = min(total, (chunk + 1) * chunkSize)
                                let selected = chunk == activeChunk
                                Button {
                                    withAnimation(AppMotion.snappy) {
                                        episodeChunkIndex = chunk
                                    }
                                } label: {
                                    Text("\(s)-\(e)")
                                        .font(.caption.monospacedDigit().weight(selected ? .semibold : .medium))
                                        .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 44)
                                        .background(
                                            selected ? palette.primaryButtonBg : palette.cardElevated,
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                }

                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 9)], spacing: 9) {
                        ForEach(visibleIndices, id: \.self) { idx in
                            let ch = chapters[idx]
                            let isCurrent = (idx == currentIndex)
                            let isWatched = idx < currentIndex
                            Button {
                                showEpisodesSheet = false
                                privacyRequiresPlay = false
                                jumpToEpisode(idx, animated: false)
                            } label: {
                                HStack(spacing: 4) {
                                    Text(ch.title)
                                        .font(.caption2.weight(isCurrent ? .bold : .regular))
                                        .lineLimit(1)
                                    if isWatched {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 8.5, weight: .bold))
                                            .opacity(0.6)
                                    }
                                }
                                .foregroundStyle(
                                    isCurrent ? palette.primaryButtonFg :
                                        (isWatched ? palette.inkMuted : palette.inkPrimary)
                                )
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .padding(.horizontal, 8)
                                .background(
                                    isCurrent ? palette.accent : palette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(16)
                }
            }
            .studyCanvas(palette)
            .navigationTitle("选集（共 \(total) 集）")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                episodeChunkIndex = currentIndex / chunkSize
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        withAnimation(AppMotion.snappy) {
                            isEpisodesReversed.toggle()
                        }
                    } label: {
                        Label(isEpisodesReversed ? "正序" : "倒序", systemImage: "arrow.up.arrow.down")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.accent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { showEpisodesSheet = false }
                        .foregroundStyle(palette.accent)
                }
            }
        }
    }

    private var skipIntroOutroSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("跳过片头与片尾")
                    .font(.bookSerif(size: 18, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Button("重置") {
                    saveBookSkipConfig(intro: 0, outro: 0)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
                .disabled(skipIntroSeconds == 0 && skipOutroSeconds == 0)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("自动跳过片头")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    Text(skipIntroSeconds == 0 ? "关闭" : "\(skipIntroSeconds) 秒")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(skipIntroSeconds > 0 ? palette.accent : palette.inkMuted)
                }
                Slider(
                    value: Binding(
                        get: { Double(skipIntroSeconds) },
                        set: { saveBookSkipConfig(intro: Int($0.rounded()), outro: skipOutroSeconds) }
                    ),
                    in: 0...90,
                    step: 5
                )
                .tint(palette.accent)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("自动跳过片尾")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    Text(skipOutroSeconds == 0 ? "关闭" : "\(skipOutroSeconds) 秒")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(skipOutroSeconds > 0 ? palette.accent : palette.inkMuted)
                }
                Slider(
                    value: Binding(
                        get: { Double(skipOutroSeconds) },
                        set: { saveBookSkipConfig(intro: skipIntroSeconds, outro: Int($0.rounded())) }
                    ),
                    in: 0...90,
                    step: 5
                )
                .tint(palette.accent)
            }

            Text("按每部短剧独立记忆，切集和连播时自动生效。")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .studyCanvas(palette)
    }

    // MARK: - Idle Timer, HUD Auto-Hide, Skip Config & Sleep Timer Helpers

    private func syncVideoIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = isVisible && engine.isPlaying && !isPrivacyLocked
    }

    private func scheduleHUDAutoHide() {
        hudAutoHideTask?.cancel()
        guard showHUD, !isCleanScreen, engine.isPlaying, !isScrubbingSlider,
              !showEpisodesSheet, !showSourceSwitch, !showSkipConfigSheet, !showHighlightAndDanmakuSheet else { return }
        hudAutoHideTask = Task {
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled, showHUD, engine.isPlaying, !isScrubbingSlider,
                  !showEpisodesSheet, !showSourceSwitch, !showSkipConfigSheet, !showHighlightAndDanmakuSheet else { return }
            withAnimation(.easeInOut(duration: 0.25)) {
                showHUD = false
            }
        }
    }

    private func loadBookSkipConfig() {
        let intro = UserDefaults.standard.integer(forKey: "video.skipIntro.\(book.id.uuidString)")
        let outro = UserDefaults.standard.integer(forKey: "video.skipOutro.\(book.id.uuidString)")
        skipIntroSeconds = min(max(0, intro), 120)
        skipOutroSeconds = min(max(0, outro), 120)
        engine.skipIntroSeconds = skipIntroSeconds
        engine.skipOutroSeconds = skipOutroSeconds

        let savedRate = UserDefaults.standard.float(forKey: "video.playbackRate")
        if savedRate >= 0.5 && savedRate <= 3.0 {
            engine.playbackRate = savedRate
        }
        if let rawQuality = UserDefaults.standard.string(forKey: "video.preferredQuality"),
           let pref = VideoQualityPreference(rawValue: rawQuality) {
            engine.selectQualityPreference(pref)
        }
    }

    private func saveBookSkipConfig(intro: Int, outro: Int) {
        skipIntroSeconds = min(max(0, intro), 120)
        skipOutroSeconds = min(max(0, outro), 120)
        UserDefaults.standard.set(skipIntroSeconds, forKey: "video.skipIntro.\(book.id.uuidString)")
        UserDefaults.standard.set(skipOutroSeconds, forKey: "video.skipOutro.\(book.id.uuidString)")
        engine.skipIntroSeconds = skipIntroSeconds
        engine.skipOutroSeconds = skipOutroSeconds
    }

    private func setVideoSleepEpisodes(_ count: Int) {
        videoSleepTask?.cancel()
        videoSleepTask = nil
        videoSleepMode = .episodes(max(1, count))
        showToast(count <= 1 ? "播完本集自动暂停" : "播完 \(count) 集后自动暂停")
    }

    private func setVideoSleepMinutes(_ minutes: Int) {
        videoSleepTask?.cancel()
        videoSleepMode = .countdown(minutes * 60)
        showToast("\(minutes) 分钟后自动暂停")
        videoSleepTask = Task {
            while !Task.isCancelled, case .countdown(let remaining) = videoSleepMode, remaining > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                guard engine.isPlaying && !isPrivacyLocked else { continue }
                let next = remaining - 1
                videoSleepMode = .countdown(next)
            }
            if !Task.isCancelled, case .countdown(let remaining) = videoSleepMode, remaining <= 0 {
                videoSleepMode = .off
                engine.pause()
                showToast("定时已到，已暂停播放")
            }
        }
    }

    private func cancelVideoSleepTimer() {
        videoSleepTask?.cancel()
        videoSleepTask = nil
        videoSleepMode = .off
        showToast("已关闭定时")
    }
}

/// Isolated seek bar subview so 5 Hz playback time and buffered-range updates
/// do not trigger full-body re-evaluation of `VideoPlayerView` or `ShortDramaFeedView`.
private struct VideoSeekBarView: View {
    let engine: ShortDramaPlayerEngine
    let palette: AppSkinPalette
    let highlightTimes: [Double]
    let horizontalScrubTarget: Double?
    @Binding var isScrubbingSlider: Bool
    @State private var sliderScrubValue: Double = 0

    private var displayedTime: Double {
        if let horizontalScrubTarget { return horizontalScrubTarget }
        if isScrubbingSlider { return sliderScrubValue }
        return engine.currentTime
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(VideoPlayerView.formatClock(displayedTime))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(AppSkinPalette.media.ink.opacity(0.88))
                .frame(width: 42, alignment: .leading)

            ZStack(alignment: .leading) {
                GeometryReader { geo in
                    let total = max(1, engine.duration)
                    let bufferedRatio = min(1, max(0, engine.bufferedTime / total))
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(AppSkinPalette.media.ink.opacity(0.28))
                            .frame(width: geo.size.width * bufferedRatio, height: 3)
                            .frame(maxHeight: .infinity, alignment: .center)

                        ForEach(Array(highlightTimes.enumerated()), id: \.offset) { _, sec in
                            let ratio = min(1, max(0, sec / total))
                            Circle()
                                .fill(palette.accent)
                                .frame(width: 7, height: 7)
                                .offset(x: max(0, geo.size.width * ratio - 3.5))
                                .frame(maxHeight: .infinity, alignment: .center)
                        }
                    }
                }
                .allowsHitTesting(false)

                Slider(
                    value: Binding(
                        get: { displayedTime },
                        set: { newVal in
                            isScrubbingSlider = true
                            sliderScrubValue = newVal
                        }
                    ),
                    in: 0...max(1, engine.duration),
                    onEditingChanged: { editing in
                        if editing {
                            sliderScrubValue = engine.currentTime
                            isScrubbingSlider = true
                        } else {
                            isScrubbingSlider = false
                            engine.seek(to: sliderScrubValue, accurate: true)
                        }
                    }
                )
                .tint(palette.accent)
            }
            .frame(height: 28)

            Text(VideoPlayerView.formatClock(engine.duration))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(AppSkinPalette.media.ink.opacity(0.75))
                .frame(width: 42, alignment: .trailing)
        }
    }
}

private struct VideoPlayerSpeedToastOverlay: View {
    let isBoostSpeedActive: Bool
    let gestureToast: String?
    let palette: AppSkinPalette

    var body: some View {
        if isBoostSpeedActive {
            VStack {
                Label("2.0× 快进中 · 松手恢复", systemImage: "forward.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppSkinPalette.media.ink)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .liquidGlassSurface(palette, in: Capsule())
                    .padding(.top, 58)
                Spacer()
            }
            .allowsHitTesting(false)
            .transition(.move(edge: .top).combined(with: .opacity))
        } else if let gestureToast {
            VStack {
                Text(gestureToast)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppSkinPalette.media.ink)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .liquidGlassSurface(palette, in: Capsule())
                    .padding(.top, 58)
                Spacer()
            }
            .allowsHitTesting(false)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

private struct VideoPlayerKeyboardShortcutsHost: View {
    let onTogglePlayPause: () -> Void
    let onSkipBackward: () -> Void
    let onSkipForward: () -> Void
    let onEscape: () -> Void

    var body: some View {
        Group {
            Button("播放或暂停", action: onTogglePlayPause)
                .keyboardShortcut(.space, modifiers: [])
            Button("快退 10 秒", action: onSkipBackward)
                .keyboardShortcut(.leftArrow, modifiers: [])
            Button("快进 10 秒", action: onSkipForward)
                .keyboardShortcut(.rightArrow, modifiers: [])
            Button("关闭选集或退出", action: onEscape)
                .keyboardShortcut(.escape, modifiers: [])
        }
        .opacity(0.001)
        .frame(width: 1, height: 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
