import AVFoundation
import AVKit
import SwiftUI
import UIKit

/// Native AVPlayerLayer host for CinemaPlayerView supporting aspect fit/fill and PiP.
private struct CinemaAVPlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    let isAspectFill: Bool

    func makeUIView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = isAspectFill ? .resizeAspectFill : .resizeAspect
        return view
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
        uiView.playerLayer.videoGravity = isAspectFill ? .resizeAspectFill : .resizeAspect
    }

    final class PlayerContainerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

/// Full-screen native AVFoundation player for Cinema workspace:
/// - Passes `customHeaders` (`Referer`, `User-Agent`, etc.) into `AVURLAssetHTTPHeaderFieldsKey`
/// - Supports multi-line stream switching & multi-episode switching in-player
/// - Automatically records watch progress and Watch Journal session duration into `CinemaStore`
struct CinemaPlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var ttsPlayer

    let request: CinemaPlaybackRequest
    var onResolveEpisodeStreams: (@MainActor (CinemaEpisode) async -> [CinemaStreamOption])? = nil

    @State private var store = CinemaStore.shared
    @State private var player = AVPlayer()
    @State private var timeObserver: Any?
    @State private var statusObservation: NSKeyValueObservation?
    @State private var endObserver: NSObjectProtocol?

    @State private var currentEpisodeIndex: Int = 0
    @State private var streams: [CinemaStreamOption] = []
    @State private var currentStreamIndex: Int = 0
    @State private var isPlaying = false
    @State private var isBuffering = true
    @State private var errorMessage: String?
    @State private var currentTime: Double = 0
    @State private var duration: Double = 0
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0
    @State private var playbackRate: Float = 1.0
    @State private var isAspectFill = false
    @State private var showHUD = true
    @State private var showEpisodesSheet = false
    @State private var showStreamsSheet = false
    @State private var toastText: String?
    @State private var hudHideTask: Task<Void, Never>?
    @State private var watchSessionStart: Date?
    @State private var accumulatedWatchSeconds: Int = 0
    @State private var didApplyInitialSeek = false

    private let rates: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0]

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var currentEpisode: CinemaEpisode? {
        guard request.episodes.indices.contains(currentEpisodeIndex) else { return nil }
        return request.episodes[currentEpisodeIndex]
    }

    private var currentStream: CinemaStreamOption? {
        guard streams.indices.contains(currentStreamIndex) else { return nil }
        return streams[currentStreamIndex]
    }

    var body: some View {
        ZStack {
            AppSkinPalette.media.canvas.ignoresSafeArea()

            CinemaAVPlayerSurface(player: player, isAspectFill: isAspectFill)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    togglePlayPause()
                }
                .onTapGesture(count: 1) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showHUD.toggle()
                    }
                    scheduleHUDHide()
                }
                .onLongPressGesture(minimumDuration: 0.35, perform: {}, onPressingChanged: { pressing in
                    if pressing && isPlaying {
                        player.rate = max(2.0, playbackRate)
                        showToast("2.0× 倍速播放中")
                    } else if !pressing && isPlaying {
                        player.rate = playbackRate
                    }
                })

            if let errorMessage {
                errorOverlay(message: errorMessage)
            } else if isBuffering {
                AppLoadingIndicator(text: "正在加载视频流…", tint: AppSkinPalette.media.ink)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }

            if let toastText {
                VStack {
                    Text(toastText)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .liquidGlassSurface(palette, in: Capsule())
                        .padding(.top, 60)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            if showHUD {
                VStack(spacing: 0) {
                    topBar
                    Spacer()
                    bottomBar
                }
                .transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(!showHUD)
        .sheet(isPresented: $showEpisodesSheet) {
            episodesSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showStreamsSheet) {
            streamsSheet
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .onAppear {
            if ttsPlayer.wantsPlayback || ttsPlayer.isPlaying {
                ttsPlayer.togglePlayPause()
            }
            playbackRate = store.defaultPlaybackRate
            currentEpisodeIndex = min(max(0, request.initialEpisodeIndex), max(0, request.episodes.count - 1))
            streams = request.initialStreams
            currentStreamIndex = min(max(0, request.initialStreamIndex), max(0, streams.count - 1))
            configureAudioSession()
            startCurrentStream()
            scheduleHUDHide()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                flushWatchSession()
                saveCurrentProgress()
            } else if isPlaying {
                watchSessionStart = .now
            }
        }
        .onDisappear {
            hudHideTask?.cancel()
            flushWatchSession()
            saveCurrentProgress()
            teardownPlayer()
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    // MARK: - Top & Bottom HUD

    private var topBar: some View {
        HStack(spacing: 10) {
            LiquidGlassIconOrb(palette: palette) {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppSkinPalette.media.ink)
            }
            .accessibilityLabel("返回")

            VStack(alignment: .leading, spacing: 2) {
                Text(request.item.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppSkinPalette.media.ink)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let ep = currentEpisode {
                        Text(ep.title)
                            .lineLimit(1)
                    }
                    if let stream = currentStream {
                        Text("· \(stream.name)")
                            .lineLimit(1)
                    }
                }
                .font(.caption2)
                .foregroundStyle(AppSkinPalette.media.ink.opacity(0.78))
            }

            Spacer(minLength: 6)

            if streams.count > 1 {
                Button {
                    showStreamsSheet = true
                } label: {
                    Text("换源(\(streams.count))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 38)
                        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
            }

            AirPlayRoutePickerButton(
                tintColor: UIColor(AppSkinPalette.media.ink),
                activeTintColor: UIColor(palette.accent)
            )
            .frame(width: 42, height: 42)
            .liquidGlassSurface(palette, in: Circle(), interactive: true)

            LiquidGlassIconOrb(palette: palette) {
                isAspectFill.toggle()
                showToast(isAspectFill ? "铺满全屏" : "适应比例")
            } label: {
                Image(systemName: isAspectFill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppSkinPalette.media.ink)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 16)
        .background(
            LinearGradient(
                colors: [AppSkinPalette.media.scrim.opacity(0.76), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .top)
        )
    }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Text(VideoPlayerView.formatClock(isScrubbing ? scrubValue : currentTime))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(AppSkinPalette.media.ink.opacity(0.9))
                    .frame(width: 46, alignment: .leading)

                Slider(
                    value: Binding(
                        get: { isScrubbing ? scrubValue : currentTime },
                        set: { val in
                            isScrubbing = true
                            scrubValue = val
                        }
                    ),
                    in: 0...max(1, duration),
                    onEditingChanged: { editing in
                        if editing {
                            isScrubbing = true
                            scrubValue = currentTime
                        } else {
                            isScrubbing = false
                            seek(to: scrubValue)
                        }
                    }
                )
                .tint(palette.accent)

                Text(VideoPlayerView.formatClock(duration))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(AppSkinPalette.media.ink.opacity(0.75))
                    .frame(width: 46, alignment: .trailing)
            }

            HStack(spacing: 10) {
                Button {
                    togglePlayPause()
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)

                if request.episodes.count > 1 {
                    Button {
                        switchToEpisode(currentEpisodeIndex + 1)
                    } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(currentEpisodeIndex + 1 < request.episodes.count ? AppSkinPalette.media.ink : AppSkinPalette.media.ink.opacity(0.35))
                            .frame(width: 44, height: 44)
                    }
                    .disabled(currentEpisodeIndex + 1 >= request.episodes.count)
                    .buttonStyle(.plain)
                }

                Spacer()

                if request.episodes.count > 1 {
                    Button {
                        showEpisodesSheet = true
                    } label: {
                        Label("选集", systemImage: "list.bullet.rectangle")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppSkinPalette.media.ink)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                }

                Menu {
                    ForEach(rates, id: \.self) { r in
                        Button {
                            playbackRate = r
                            store.defaultPlaybackRate = r
                            if isPlaying { player.rate = r }
                            showToast(String(format: "倍速 %.2g×", r))
                        } label: {
                            HStack {
                                Text(String(format: "%.2g×", r))
                                if abs(playbackRate - r) < 0.01 { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    Text(String(format: "%.2g×", playbackRate))
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(AppSkinPalette.media.ink)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 36)
                        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 16)
        .background(
            LinearGradient(
                colors: [.clear, AppSkinPalette.media.scrim.opacity(0.84)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        )
    }

    private func errorOverlay(message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 32))
                .foregroundStyle(AppSkinPalette.media.ink.opacity(0.9))
            Text(message)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppSkinPalette.media.ink)
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                if streams.count > 1 {
                    Button("切换线路") {
                        showStreamsSheet = true
                    }
                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                }
                Button("重试") {
                    startCurrentStream()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppSkinPalette.media.ink)
                .padding(.horizontal, 16)
                .frame(minHeight: 40)
                .background(AppSkinPalette.media.ink.opacity(0.18), in: Capsule())
                .buttonStyle(.plain)
            }
        }
        .padding(24)
        .background(AppSkinPalette.media.scrim.opacity(0.76), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 24)
    }

    // MARK: - Sheets

    private var episodesSheet: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10)], spacing: 10) {
                    ForEach(Array(request.episodes.enumerated()), id: \.element.id) { idx, ep in
                        let selected = idx == currentEpisodeIndex
                        Button {
                            showEpisodesSheet = false
                            switchToEpisode(idx)
                        } label: {
                            Text(ep.title)
                                .font(.caption.weight(selected ? .bold : .medium))
                                .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .padding(.horizontal, 8)
                                .background(
                                    selected ? palette.accent : palette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("选集（共 \(request.episodes.count) 集）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { showEpisodesSheet = false }
                }
            }
        }
    }

    private var streamsSheet: some View {
        NavigationStack {
            List {
                ForEach(Array(streams.enumerated()), id: \.element.id) { idx, stream in
                    Button {
                        showStreamsSheet = false
                        currentStreamIndex = idx
                        startCurrentStream(seekTo: currentTime)
                    } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(stream.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                if !stream.description.isEmpty {
                                    Text(stream.description)
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkSecondary)
                                        .lineLimit(1)
                                }
                                Text("来源：\(stream.sourcePluginName)")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                            Spacer()
                            if idx == currentStreamIndex {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(palette.accent)
                            }
                        }
                    }
                }
            }
            .navigationTitle("切换播放线路")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { showStreamsSheet = false }
                }
            }
        }
    }

    // MARK: - Playback Lifecycle

    private func configureAudioSession() {
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playback, mode: .moviePlayback, options: [])
        try? audio.setActive(true)
    }

    private func startCurrentStream(seekTo explicitTime: Double? = nil) {
        teardownObserversOnly()
        errorMessage = nil
        isBuffering = true

        guard let stream = currentStream, let url = URL(string: stream.url) else {
            isBuffering = false
            errorMessage = "当前线路地址无效"
            return
        }

        var options: [String: Any] = [:]
        if !stream.headers.isEmpty {
            options["AVURLAssetHTTPHeaderFieldsKey"] = stream.headers
        }
        let asset = AVURLAsset(url: url, options: options)
        let playerItem = AVPlayerItem(asset: asset)

        statusObservation = playerItem.observe(\.status, options: [.new]) { item, _ in
            let status = item.status
            let dur = item.duration.seconds
            let errDesc = item.error?.localizedDescription
            Task { @MainActor in
                switch status {
                case .readyToPlay:
                    isBuffering = false
                    if dur.isFinite && dur > 0 { duration = dur }
                    let targetSeek = explicitTime ?? (!didApplyInitialSeek ? request.startPositionSeconds : 0)
                    didApplyInitialSeek = true
                    if targetSeek > 3 && (duration <= 0 || targetSeek < duration - 5) {
                        seek(to: targetSeek)
                    }
                    player.play()
                    player.rate = playbackRate
                    isPlaying = true
                    watchSessionStart = .now
                    UIApplication.shared.isIdleTimerDisabled = true
                case .failed:
                    isBuffering = false
                    isPlaying = false
                    errorMessage = errDesc ?? "视频流播放失败，请尝试切换其他线路"
                    UIApplication.shared.isIdleTimerDisabled = false
                default:
                    break
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: playerItem,
            queue: .main
        ) { _ in
            Task { @MainActor in
                flushWatchSession()
                if store.autoPlayNextEpisode, currentEpisodeIndex + 1 < request.episodes.count {
                    showToast("自动连播下一集")
                    switchToEpisode(currentEpisodeIndex + 1)
                } else {
                    isPlaying = false
                    showHUD = true
                    UIApplication.shared.isIdleTimerDisabled = false
                }
            }
        }

        player.replaceCurrentItem(with: playerItem)
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
            let sec = time.seconds
            Task { @MainActor in
                if sec.isFinite && sec >= 0 {
                    currentTime = sec
                }
                if let dur = player.currentItem?.duration.seconds, dur.isFinite, dur > 0 {
                    duration = dur
                }
                let playingNow = player.timeControlStatus == .playing
                if isPlaying != playingNow {
                    isPlaying = playingNow
                }
                isBuffering = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
            }
        }
    }

    private func switchToEpisode(_ nextIndex: Int) {
        guard request.episodes.indices.contains(nextIndex) else { return }
        flushWatchSession()
        saveCurrentProgress()
        currentEpisodeIndex = nextIndex
        currentTime = 0
        duration = 0

        let ep = request.episodes[nextIndex]
        if let direct = ep.directVideoURL, !direct.isEmpty {
            streams = [CinemaStreamOption(
                name: "直连线路",
                url: direct,
                sourcePluginID: request.item.originSource.pluginID ?? "direct",
                sourcePluginName: request.item.originSource.badgeName
            )]
            currentStreamIndex = 0
            startCurrentStream(seekTo: 0)
            return
        }

        guard let resolver = onResolveEpisodeStreams else {
            startCurrentStream(seekTo: 0)
            return
        }

        isBuffering = true
        errorMessage = nil
        player.pause()
        Task {
            let resolved = await resolver(ep)
            if resolved.isEmpty {
                isBuffering = false
                errorMessage = "未解析到「\(ep.title)」的可用线路"
            } else {
                streams = resolved
                currentStreamIndex = 0
                startCurrentStream(seekTo: 0)
            }
        }
    }

    private func togglePlayPause() {
        if isPlaying {
            player.pause()
            isPlaying = false
            flushWatchSession()
            saveCurrentProgress()
            UIApplication.shared.isIdleTimerDisabled = false
            showToast("已暂停")
        } else {
            player.play()
            player.rate = playbackRate
            isPlaying = true
            watchSessionStart = .now
            UIApplication.shared.isIdleTimerDisabled = true
            showToast("继续播放")
        }
    }

    private func seek(to seconds: Double) {
        let target = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = seconds
    }

    private func flushWatchSession() {
        if let start = watchSessionStart {
            let delta = Int(Date().timeIntervalSince(start))
            if delta >= 5 {
                accumulatedWatchSeconds += delta
                store.recordWatchSession(
                    item: request.item,
                    episodeTitle: currentEpisode?.title,
                    durationSeconds: delta,
                    startedAt: start
                )
            }
            watchSessionStart = nil
        }
    }

    private func saveCurrentProgress() {
        guard currentTime > 2 || currentEpisodeIndex > 0 else { return }
        store.updateWatchProgress(
            item: request.item,
            episodeIndex: currentEpisodeIndex,
            episodeTitle: currentEpisode?.title,
            positionSeconds: currentTime,
            durationSeconds: duration
        )
    }

    private func scheduleHUDHide() {
        hudHideTask?.cancel()
        guard showHUD, isPlaying, !isScrubbing else { return }
        hudHideTask = Task {
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled, showHUD, isPlaying, !isScrubbing else { return }
            withAnimation(.easeInOut(duration: 0.25)) { showHUD = false }
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.easeInOut(duration: 0.16)) { toastText = text }
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            if toastText == text {
                withAnimation(.easeOut(duration: 0.2)) { toastText = nil }
            }
        }
    }

    private func teardownObserversOnly() {
        statusObservation?.invalidate()
        statusObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
    }

    private func teardownPlayer() {
        teardownObserversOnly()
        player.pause()
        player.replaceCurrentItem(with: nil)
    }
}
