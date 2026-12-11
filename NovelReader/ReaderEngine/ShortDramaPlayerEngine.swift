import AVFoundation
import AVKit
import Foundation
import Observation

/// Pure native AVFoundation short-drama engine with a 3-slot (`prev / current / next`)
/// player pool, background first-frame prebuffering, anti-hotlink HTTP headers,
/// Picture-in-Picture, and audio-session interruption handling.
@MainActor
@Observable
final class ShortDramaPlayerEngine {
    enum SlotStatus: Equatable {
        case idle
        case resolving
        case buffering
        case ready
        case playing
        case paused
        case ended
        case failed(String)

        var isBufferingOrResolving: Bool {
            switch self {
            case .resolving, .buffering:
                return true
            default:
                return false
            }
        }

        var isFailed: Bool {
            if case .failed = self { return true }
            return false
        }
    }

    @MainActor
    final class EpisodeSlot {
        let episodeIndex: Int
        let player: AVPlayer
        var stream: LegadoProvider.ResolvedVideoStream?
        var item: AVPlayerItem?
        var status: SlotStatus = .idle
        var currentTime: Double = 0
        var duration: Double = 0
        var bufferedTime: Double = 0
        var isFirstFrameReady = false
        var didTriggerSkipOutro = false
        var wantsAutoPlay = false
        var pendingSeek: Double?
        var loadEpoch = UUID()

        var resolveTask: Task<Void, Never>?
        var statusObservation: NSKeyValueObservation?
        var timeControlObservation: NSKeyValueObservation?
        var loadedRangesObservation: NSKeyValueObservation?
        var durationObservation: NSKeyValueObservation?
        var endObserver: NSObjectProtocol?
        var failedToEndObserver: NSObjectProtocol?
        var timeObserver: Any?

        init(episodeIndex: Int, player: AVPlayer) {
            self.episodeIndex = episodeIndex
            self.player = player
            self.player.automaticallyWaitsToMinimizeStalling = true
            self.player.isMuted = true
            self.player.actionAtItemEnd = .pause
        }

        func clearItemObservers() {
            statusObservation?.invalidate()
            statusObservation = nil
            loadedRangesObservation?.invalidate()
            loadedRangesObservation = nil
            durationObservation?.invalidate()
            durationObservation = nil
            didTriggerSkipOutro = false
            pendingSeek = nil
            if let endObserver {
                NotificationCenter.default.removeObserver(endObserver)
                self.endObserver = nil
            }
            if let failedToEndObserver {
                NotificationCenter.default.removeObserver(failedToEndObserver)
                self.failedToEndObserver = nil
            }
        }

        func invalidate() {
            resolveTask?.cancel()
            resolveTask = nil
            clearItemObservers()
            timeControlObservation?.invalidate()
            timeControlObservation = nil
            if let timeObserver {
                player.removeTimeObserver(timeObserver)
                self.timeObserver = nil
            }
            player.pause()
            player.isMuted = true
            player.preventsDisplaySleepDuringVideoPlayback = false
            player.replaceCurrentItem(with: nil)
            item = nil
            stream = nil
            isFirstFrameReady = false
            status = .idle
        }
    }

    // MARK: - Published Observable State (Active Episode)

    private(set) var episodeCount: Int = 0
    private(set) var activeIndex: Int = 0
    private(set) var activeStream: LegadoProvider.ResolvedVideoStream?
    private(set) var activeStatus: SlotStatus = .idle
    private(set) var isPlaying = false
    private(set) var isBuffering = false
    private(set) var isFirstFrameReady = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var bufferedTime: Double = 0
    private(set) var errorMessage: String?

    var playbackRate: Float = 1.0 {
        didSet { applyEffectiveRateToActivePlayer() }
    }
    var isBoostSpeedActive = false {
        didSet { applyEffectiveRateToActivePlayer() }
    }
    var isAspectFill = true {
        didSet { onVideoGravityChanged?(isAspectFill) }
    }
    var skipIntroSeconds: Int = 0 {
        didSet {
            let clamped = min(max(0, skipIntroSeconds), 120)
            if clamped != skipIntroSeconds { skipIntroSeconds = clamped }
        }
    }
    var skipOutroSeconds: Int = 0 {
        didSet {
            let clamped = min(max(0, skipOutroSeconds), 120)
            if clamped != skipOutroSeconds { skipOutroSeconds = clamped }
        }
    }

    static func effectiveStartPosition(resumeSeconds: Double?, skipIntroSeconds: Int, duration: Double) -> Double {
        if let resumeSeconds, resumeSeconds > 0.5 { return resumeSeconds }
        let intro = Double(min(max(0, skipIntroSeconds), 120))
        guard intro > 0 else { return 0 }
        if duration > 0, intro >= duration - 5 { return 0 }
        return intro
    }

    static func shouldTriggerSkipOutro(currentTime: Double, duration: Double, skipOutroSeconds: Int) -> Bool {
        let outro = Double(min(max(0, skipOutroSeconds), 120))
        guard outro > 0, duration > outro + 6 else { return false }
        return currentTime >= duration - outro
    }

    private(set) var isPiPSupported = false
    private(set) var isPiPActive = false

    /// Incremented whenever slots change so the vertical paging feed can rebind layers without flicker.
    private(set) var poolVersion: UInt64 = 0

    // MARK: - Callbacks & Dependencies

    var onEpisodeEnded: ((Int) -> Void)?
    var onActiveEpisodeCommitted: ((Int, LegadoProvider.ResolvedVideoStream) -> Void)?
    var onVideoGravityChanged: ((Bool) -> Void)?

    private var streamResolver: ((Int) async throws -> LegadoProvider.ResolvedVideoStream)?
    private let makePlayer: @MainActor () -> AVPlayer
    private let makeAsset: @MainActor (LegadoProvider.ResolvedVideoStream) -> AVURLAsset

    // MARK: - Internal Pool & Cache

    private(set) var slots: [Int: EpisodeSlot] = [:]
    private(set) var resolvedStreams: [Int: LegadoProvider.ResolvedVideoStream] = [:]
    private var episodePositions: [Int: Double] = [:]
    private var lookaheadResolveTasks: [Int: Task<Void, Never>] = [:]
    private var sessionEpoch = UUID()
    private var pendingResumeSeconds: Double?
    private var isPrivacyPaused = false
    private var wasPlayingBeforeInterruption = false

    // Audio session & PiP observers
    private nonisolated(unsafe) var interruptionObserver: NSObjectProtocol?
    private nonisolated(unsafe) var routeChangeObserver: NSObjectProtocol?
    private var pipController: AVPictureInPictureController?
    private var pipDelegateProxy: PiPDelegateProxy?
    private weak var boundPiPLayer: AVPlayerLayer?

    var effectiveRate: Float {
        isBoostSpeedActive ? 2.0 : playbackRate
    }

    init(
        makePlayer: @escaping @MainActor () -> AVPlayer = { AVPlayer() },
        makeAsset: @escaping @MainActor (LegadoProvider.ResolvedVideoStream) -> AVURLAsset = { stream in
            if stream.headers.isEmpty {
                return AVURLAsset(url: stream.url)
            }
            return AVURLAsset(
                url: stream.url,
                options: ["AVURLAssetHTTPHeaderFieldsKey": stream.headers]
            )
        }
    ) {
        self.makePlayer = makePlayer
        self.makeAsset = makeAsset
        self.isPiPSupported = AVPictureInPictureController.isPictureInPictureSupported()
        installAudioSessionObservers()
    }

    deinit {
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
        }
        if let routeChangeObserver {
            NotificationCenter.default.removeObserver(routeChangeObserver)
        }
    }

    // MARK: - Session Configuration

    func configure(
        episodeCount: Int,
        initialIndex: Int,
        initialStream: LegadoProvider.ResolvedVideoStream? = nil,
        streamResolver: @escaping (Int) async throws -> LegadoProvider.ResolvedVideoStream
    ) {
        self.episodeCount = max(0, episodeCount)
        self.streamResolver = streamResolver
        self.isPrivacyPaused = false
        let clamped = episodeCount > 0 ? min(max(initialIndex, 0), episodeCount - 1) : 0
        self.activeIndex = clamped
        if let initialStream, episodeCount > 0 {
            resolvedStreams[clamped] = initialStream
        }
        configurePlaybackAudioSession()
    }

    func updateEpisodeCount(_ count: Int) {
        episodeCount = max(0, count)
        if episodeCount == 0 {
            activeIndex = 0
        } else if activeIndex >= episodeCount {
            activeIndex = episodeCount - 1
        }
    }

    /// Returns the live `AVPlayer` for an episode inside the active 3-slot window (`prev / current / next`).
    func player(forEpisode index: Int) -> AVPlayer? {
        slots[index]?.player
    }

    /// Returns whether the slot for `index` already has its first frame decoded and ready to display.
    func isFirstFrameReady(forEpisode index: Int) -> Bool {
        slots[index]?.isFirstFrameReady ?? false
    }

    // MARK: - Episode Activation & 3-Slot Pool Management

    func activateEpisode(
        at index: Int,
        forceRefetch: Bool = false,
        resumeAt seconds: Double? = nil,
        autoPlay: Bool = true
    ) {
        guard !isPrivacyPaused else { return }
        guard episodeCount > 0, (0..<episodeCount).contains(index) else {
            activeStatus = .failed("当前作品暂无可播放剧集")
            errorMessage = "当前作品暂无可播放剧集"
            isBuffering = false
            isPlaying = false
            return
        }

        // Save outgoing episode position if it wasn't finished
        if let previousSlot = slots[activeIndex], activeIndex != index {
            if previousSlot.status == .ended {
                episodePositions.removeValue(forKey: activeIndex)
            } else if previousSlot.currentTime > 1.0 {
                episodePositions[activeIndex] = previousSlot.currentTime
            }
        }

        let targetResume = seconds ?? pendingResumeSeconds ?? episodePositions[index]
        pendingResumeSeconds = nil

        activeIndex = index
        errorMessage = nil

        // Pause and mute all non-active slots immediately
        for (slotIndex, slot) in slots where slotIndex != index {
            slot.player.pause()
            slot.player.isMuted = true
            slot.player.preventsDisplaySleepDuringVideoPlayback = false
            if slot.status == .playing {
                slot.status = .paused
            }
        }

        // Evict slots outside the 3-slot window (prev / current / next)
        evictOutOfWindowSlots(around: index)

        if forceRefetch {
            slots[index]?.invalidate()
            slots.removeValue(forKey: index)
            resolvedStreams.removeValue(forKey: index)
            episodePositions.removeValue(forKey: index)
        }

        let slot = ensureSlot(for: index)
        slot.player.isMuted = false
        slot.player.preventsDisplaySleepDuringVideoPlayback = autoPlay

        // Fast path: slot already preloaded (instant switch!)
        if let existingStream = slot.stream, let existingItem = slot.item, !slot.status.isFailed {
            activeStream = existingStream
            onActiveEpisodeCommitted?(index, existingStream)

            if slot.status == .ended {
                slot.didTriggerSkipOutro = false
                slot.pendingSeek = nil
                slot.player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
                slot.currentTime = 0
                slot.status = .ready
            } else if let targetResume, targetResume > 0.5, abs(slot.currentTime - targetResume) > 0.8 {
                slot.pendingSeek = targetResume
                if existingItem.status == .readyToPlay {
                    slot.pendingSeek = nil
                    let cm = CMTime(seconds: targetResume, preferredTimescale: 600)
                    slot.player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
                }
                slot.currentTime = targetResume
            }

            slot.wantsAutoPlay = autoPlay
            if autoPlay {
                startPlayback(on: slot, item: existingItem)
                slot.status = (existingItem.status == .readyToPlay) ? .playing : .buffering
                syncActiveState(from: slot)
            } else {
                slot.player.pause()
                slot.status = .paused
                syncActiveState(from: slot)
            }

            prefetchNeighbors(around: index)
            bumpPoolVersion()
            return
        }

        // Cold path: bind cached stream or resolve asynchronously
        if let cachedStream = resolvedStreams[index] {
            bindStream(cachedStream, to: slot, isActive: true, resumeAt: targetResume, autoPlay: autoPlay)
            prefetchNeighbors(around: index)
            bumpPoolVersion()
            return
        }

        slot.status = .resolving
        slot.currentTime = targetResume ?? 0
        slot.duration = 0
        slot.bufferedTime = 0
        activeStream = nil
        syncActiveState(from: slot)
        bumpPoolVersion()
        resolveAndBind(slot: slot, isActive: true, resumeAt: targetResume, autoPlay: autoPlay)
    }

    private func ensureSlot(for index: Int) -> EpisodeSlot {
        if let existing = slots[index] {
            return existing
        }
        let slot = EpisodeSlot(episodeIndex: index, player: makePlayer())
        installPlayerObservers(on: slot)
        slots[index] = slot
        return slot
    }

    private func evictOutOfWindowSlots(around center: Int) {
        let minKeep = max(0, center - 1)
        let maxKeep = min(max(0, episodeCount - 1), center + 1)
        let toRemove = slots.keys.filter { $0 < minKeep || $0 > maxKeep }
        for idx in toRemove {
            slots[idx]?.invalidate()
            slots.removeValue(forKey: idx)
        }
        // Keep lookahead stream cache bounded around current index
        let streamKeepRange = max(0, center - 2)...min(max(0, episodeCount - 1), center + 3)
        for idx in resolvedStreams.keys where !streamKeepRange.contains(idx) {
            resolvedStreams.removeValue(forKey: idx)
        }
        for (idx, task) in lookaheadResolveTasks where !streamKeepRange.contains(idx) {
            task.cancel()
            lookaheadResolveTasks.removeValue(forKey: idx)
        }
    }

    private func resolveAndBind(
        slot: EpisodeSlot,
        isActive: Bool,
        resumeAt seconds: Double?,
        autoPlay: Bool
    ) {
        guard let resolver = streamResolver else {
            if isActive {
                slot.status = .failed("未找到对应的视频书源")
                syncActiveState(from: slot)
            }
            return
        }

        slot.resolveTask?.cancel()
        let currentSession = sessionEpoch
        let slotEpoch = UUID()
        slot.loadEpoch = slotEpoch
        let targetIndex = slot.episodeIndex

        slot.resolveTask = Task { [weak self] in
            do {
                let stream = try await resolver(targetIndex)
                guard let self,
                      !Task.isCancelled,
                      !self.isPrivacyPaused,
                      self.sessionEpoch == currentSession,
                      let liveSlot = self.slots[targetIndex],
                      liveSlot.loadEpoch == slotEpoch else { return }

                self.resolvedStreams[targetIndex] = stream
                let stillActive = (self.activeIndex == targetIndex)
                self.bindStream(
                    stream,
                    to: liveSlot,
                    isActive: stillActive,
                    resumeAt: stillActive ? seconds : nil,
                    autoPlay: stillActive && autoPlay
                )
                if stillActive {
                    self.prefetchNeighbors(around: targetIndex)
                }
                self.bumpPoolVersion()
            } catch {
                guard let self,
                      !Task.isCancelled,
                      !self.isPrivacyPaused,
                      self.sessionEpoch == currentSession,
                      let liveSlot = self.slots[targetIndex],
                      liveSlot.loadEpoch == slotEpoch else { return }

                liveSlot.status = .failed(error.localizedDescription)
                if self.activeIndex == targetIndex {
                    self.syncActiveState(from: liveSlot)
                }
            }
        }
    }

    private func bindStream(
        _ stream: LegadoProvider.ResolvedVideoStream,
        to slot: EpisodeSlot,
        isActive: Bool,
        resumeAt seconds: Double?,
        autoPlay: Bool
    ) {
        slot.clearItemObservers()
        slot.stream = stream
        slot.isFirstFrameReady = false
        slot.currentTime = seconds ?? 0
        slot.duration = 0
        slot.bufferedTime = 0
        slot.status = .buffering

        let asset = makeAsset(stream)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = isActive ? 10.0 : 6.0
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = true
        item.audioTimePitchAlgorithm = .timeDomain
        slot.item = item

        slot.wantsAutoPlay = isActive && autoPlay
        installItemObservers(on: item, slot: slot, pendingSeek: seconds)

        slot.player.isMuted = !isActive
        slot.player.preventsDisplaySleepDuringVideoPlayback = isActive && autoPlay
        slot.player.replaceCurrentItem(with: item)

        if isActive {
            activeStream = stream
            onActiveEpisodeCommitted?(slot.episodeIndex, stream)
            syncActiveState(from: slot)
            if autoPlay {
                startPlayback(on: slot, item: item)
            } else {
                slot.player.pause()
            }
        } else {
            // Keep adjacent slot paused at frame 0 so AVPlayer pre-decodes the first frame silently.
            slot.player.pause()
        }
    }

    private func startPlayback(on slot: EpisodeSlot, item: AVPlayerItem) {
        configurePlaybackAudioSession()
        slot.player.isMuted = false
        slot.player.preventsDisplaySleepDuringVideoPlayback = true
        if item.status == .readyToPlay {
            slot.player.playImmediately(atRate: effectiveRate)
        } else {
            slot.player.play()
            slot.player.rate = effectiveRate
        }
    }

    /// Preloads `activeIndex + 1` into a live paused `AVPlayer` (first frame + 6s buffer),
    /// warms `activeIndex - 1` if its URL is already known, and pre-resolves `activeIndex + 2` URL.
    private func prefetchNeighbors(around index: Int) {
        guard !isPrivacyPaused, episodeCount > 1 else { return }

        // 1. Warm next episode (index + 1) with a live paused AVPlayer for instant swipe-up
        let nextIndex = index + 1
        if nextIndex < episodeCount {
            let nextSlot = ensureSlot(for: nextIndex)
            if nextSlot.item == nil && nextSlot.status != .resolving {
                if let cached = resolvedStreams[nextIndex] {
                    bindStream(cached, to: nextSlot, isActive: false, resumeAt: nil, autoPlay: false)
                } else {
                    nextSlot.status = .resolving
                    resolveAndBind(slot: nextSlot, isActive: false, resumeAt: nil, autoPlay: false)
                }
            }
        }

        // 2. Warm previous episode (index - 1) if URL is already cached
        let prevIndex = index - 1
        if prevIndex >= 0, let cachedPrev = resolvedStreams[prevIndex] {
            let prevSlot = ensureSlot(for: prevIndex)
            if prevSlot.item == nil && prevSlot.status != .resolving {
                bindStream(cachedPrev, to: prevSlot, isActive: false, resumeAt: episodePositions[prevIndex], autoPlay: false)
            }
        }

        // 3. Lookahead-resolve URL for index + 2 (URL only, no AVPlayer allocated yet)
        let lookaheadIndex = index + 2
        if lookaheadIndex < episodeCount,
           resolvedStreams[lookaheadIndex] == nil,
           lookaheadResolveTasks[lookaheadIndex] == nil,
           let resolver = streamResolver {
            let currentSession = sessionEpoch
            lookaheadResolveTasks[lookaheadIndex] = Task { [weak self] in
                defer {
                    Task { @MainActor [weak self] in
                        self?.lookaheadResolveTasks.removeValue(forKey: lookaheadIndex)
                    }
                }
                if let stream = try? await resolver(lookaheadIndex) {
                    guard let self, !Task.isCancelled, !self.isPrivacyPaused, self.sessionEpoch == currentSession else { return }
                    self.resolvedStreams[lookaheadIndex] = stream
                }
            }
        }
    }

    // MARK: - Playback Controls

    func togglePlayPause() {
        guard !isPrivacyPaused, let slot = slots[activeIndex] else { return }
        if isPlaying {
            pause()
        } else {
            if slot.status == .ended {
                slot.didTriggerSkipOutro = false
                slot.player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
                slot.currentTime = 0
            }
            if let item = slot.item {
                slot.wantsAutoPlay = true
                startPlayback(on: slot, item: item)
                slot.status = .playing
                syncActiveState(from: slot)
            } else {
                activateEpisode(at: activeIndex, autoPlay: true)
            }
        }
    }

    func play() {
        guard !isPrivacyPaused, let slot = slots[activeIndex], let item = slot.item else { return }
        slot.wantsAutoPlay = true
        wasPlayingBeforeInterruption = false
        startPlayback(on: slot, item: item)
        slot.status = .playing
        syncActiveState(from: slot)
    }

    func pause() {
        guard let slot = slots[activeIndex] else { return }
        slot.wantsAutoPlay = false
        wasPlayingBeforeInterruption = false
        slot.player.pause()
        slot.player.preventsDisplaySleepDuringVideoPlayback = false
        slot.status = .paused
        syncActiveState(from: slot)
    }

    func seek(to seconds: Double, accurate: Bool = true) {
        guard let slot = slots[activeIndex] else { return }
        let upperBound = max(slot.duration, 0)
        let clamped = upperBound > 0 ? min(max(0, seconds), upperBound) : max(0, seconds)
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        let tolerance: CMTime = accurate ? .zero : CMTime(seconds: 0.25, preferredTimescale: 600)
        slot.player.seek(to: target, toleranceBefore: tolerance, toleranceAfter: tolerance)
        slot.currentTime = clamped
        if !Self.shouldTriggerSkipOutro(currentTime: clamped, duration: slot.duration, skipOutroSeconds: skipOutroSeconds) {
            slot.didTriggerSkipOutro = false
        }
        if slot.episodeIndex == activeIndex {
            currentTime = clamped
        }
    }

    func skip(by delta: Double) {
        seek(to: currentTime + delta, accurate: true)
    }

    func retryCurrentEpisode() {
        isPrivacyPaused = false
        activateEpisode(at: activeIndex, forceRefetch: true, autoPlay: true)
    }

    func pauseForPrivacyLock() {
        isPrivacyPaused = true
        wasPlayingBeforeInterruption = false
        if activeStream != nil, currentTime > 0 {
            pendingResumeSeconds = currentTime
        }
        invalidateAllSlots(clearStreams: true)
        isPlaying = false
        isBuffering = false
        isBoostSpeedActive = false
        activeStream = nil
    }

    func resumeFromPrivacyLock(with stream: LegadoProvider.ResolvedVideoStream? = nil) {
        isPrivacyPaused = false
        if let stream, (0..<episodeCount).contains(activeIndex) {
            resolvedStreams[activeIndex] = stream
        }
        activateEpisode(at: activeIndex, resumeAt: pendingResumeSeconds, autoPlay: true)
    }

    func teardown() {
        isPrivacyPaused = false
        wasPlayingBeforeInterruption = false
        pendingResumeSeconds = nil
        episodePositions.removeAll()
        invalidateAllSlots(clearStreams: true)
        stopPiP()
        activeStream = nil
        isPlaying = false
        isBuffering = false
        isBoostSpeedActive = false
    }

    private func invalidateAllSlots(clearStreams: Bool) {
        sessionEpoch = UUID()
        for task in lookaheadResolveTasks.values {
            task.cancel()
        }
        lookaheadResolveTasks.removeAll()
        for slot in slots.values {
            slot.invalidate()
        }
        slots.removeAll()
        if clearStreams {
            resolvedStreams.removeAll()
        }
        bumpPoolVersion()
    }

    // MARK: - Picture in Picture

    func attachActivePlayerLayer(_ layer: AVPlayerLayer?) {
        guard isPiPSupported else { return }
        if boundPiPLayer === layer { return }
        boundPiPLayer = layer
        pipController = nil
        pipDelegateProxy = nil
        isPiPActive = false

        guard let layer else { return }
        let controller = AVPictureInPictureController(playerLayer: layer)
        controller?.canStartPictureInPictureAutomaticallyFromInline = true
        let proxy = PiPDelegateProxy { [weak self] active in
            Task { @MainActor in
                self?.isPiPActive = active
            }
        }
        controller?.delegate = proxy
        pipDelegateProxy = proxy
        pipController = controller
    }

    func togglePictureInPicture() {
        guard let pipController else { return }
        if pipController.isPictureInPictureActive {
            pipController.stopPictureInPicture()
        } else if pipController.isPictureInPicturePossible {
            pipController.startPictureInPicture()
        }
    }

    private func stopPiP() {
        if let pipController, pipController.isPictureInPictureActive {
            pipController.stopPictureInPicture()
        }
        pipController = nil
        pipDelegateProxy = nil
        boundPiPLayer = nil
        isPiPActive = false
    }

    // MARK: - Observers

    private nonisolated static func observePlayerTimeControlStatus(
        _ player: AVPlayer,
        slotIndex: Int,
        engine: ShortDramaPlayerEngine
    ) -> NSKeyValueObservation {
        player.observe(\.timeControlStatus, options: [.new]) { [weak engine] observedPlayer, _ in
            let controlStatus = observedPlayer.timeControlStatus
            Task { @MainActor [weak engine] in
                guard let engine, let liveSlot = engine.slots[slotIndex] else { return }
                guard engine.activeIndex == slotIndex else { return }
                switch controlStatus {
                case .playing:
                    liveSlot.status = .playing
                    liveSlot.isFirstFrameReady = true
                case .waitingToPlayAtSpecifiedRate:
                    if liveSlot.status != .ended && liveSlot.status != .paused {
                        liveSlot.status = .buffering
                    }
                case .paused:
                    if liveSlot.status == .playing {
                        liveSlot.status = .paused
                    }
                @unknown default:
                    break
                }
                engine.syncActiveState(from: liveSlot)
            }
        }
    }

    private nonisolated static func observeItemStatus(
        _ item: AVPlayerItem,
        slotIndex: Int,
        epoch: UUID,
        engine: ShortDramaPlayerEngine
    ) -> NSKeyValueObservation {
        item.observe(\.status, options: [.initial, .new]) { [weak engine] observedItem, _ in
            let status = observedItem.status
            let errorDesc = observedItem.error?.localizedDescription
            let itemDuration = observedItem.duration.seconds
            Task { @MainActor [weak engine] in
                engine?.handleObservedItemStatus(
                    status,
                    errorDesc: errorDesc,
                    itemDuration: itemDuration,
                    slotIndex: slotIndex,
                    epoch: epoch
                )
            }
        }
    }

    private nonisolated static func observeItemDuration(
        _ item: AVPlayerItem,
        slotIndex: Int,
        epoch: UUID,
        engine: ShortDramaPlayerEngine
    ) -> NSKeyValueObservation {
        item.observe(\.duration, options: [.new]) { [weak engine] observedItem, _ in
            let dur = observedItem.duration.seconds
            guard dur.isFinite && dur > 0 else { return }
            Task { @MainActor [weak engine] in
                guard let engine, let liveSlot = engine.slots[slotIndex], liveSlot.loadEpoch == epoch else { return }
                liveSlot.duration = dur
                if engine.activeIndex == slotIndex {
                    engine.duration = dur
                }
            }
        }
    }

    private nonisolated static func observeItemLoadedRanges(
        _ item: AVPlayerItem,
        slotIndex: Int,
        epoch: UUID,
        engine: ShortDramaPlayerEngine
    ) -> NSKeyValueObservation {
        item.observe(\.loadedTimeRanges, options: [.new]) { [weak engine] observedItem, _ in
            let ranges = observedItem.loadedTimeRanges.map(\.timeRangeValue)
            let maxEnd = ranges.map { ($0.start + $0.duration).seconds }.filter(\.isFinite).max() ?? 0
            Task { @MainActor [weak engine] in
                guard let engine, let liveSlot = engine.slots[slotIndex], liveSlot.loadEpoch == epoch else { return }
                liveSlot.bufferedTime = max(0, maxEnd)
                if engine.activeIndex == slotIndex {
                    engine.bufferedTime = liveSlot.bufferedTime
                }
            }
        }
    }

    private func handleObservedItemStatus(
        _ status: AVPlayerItem.Status,
        errorDesc: String?,
        itemDuration: Double,
        slotIndex: Int,
        epoch: UUID
    ) {
        guard let liveSlot = slots[slotIndex],
              liveSlot.loadEpoch == epoch else { return }

        if itemDuration.isFinite && itemDuration > 0 {
            liveSlot.duration = itemDuration
        }

        switch status {
        case .readyToPlay:
            liveSlot.isFirstFrameReady = true
            let requestedSeek = liveSlot.pendingSeek
            liveSlot.pendingSeek = nil
            let startTarget = Self.effectiveStartPosition(
                resumeSeconds: requestedSeek,
                skipIntroSeconds: skipIntroSeconds,
                duration: liveSlot.duration
            )
            if startTarget > 0.5 {
                let cm = CMTime(seconds: startTarget, preferredTimescale: 600)
                liveSlot.player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
            }
            if activeIndex == slotIndex && !isPrivacyPaused {
                if liveSlot.wantsAutoPlay, let currentItem = liveSlot.player.currentItem {
                    startPlayback(on: liveSlot, item: currentItem)
                    liveSlot.status = .playing
                } else {
                    liveSlot.status = .ready
                }
                syncActiveState(from: liveSlot)
            } else {
                liveSlot.status = .ready
                liveSlot.player.pause()
            }
        case .failed:
            let message = Self.friendlyErrorMessage(from: errorDesc)
            liveSlot.status = .failed(message)
            if activeIndex == slotIndex {
                syncActiveState(from: liveSlot)
            }
        case .unknown:
            break
        @unknown default:
            break
        }
    }

    private func installPlayerObservers(on slot: EpisodeSlot) {
        let slotIndex = slot.episodeIndex
        slot.timeControlObservation = Self.observePlayerTimeControlStatus(slot.player, slotIndex: slotIndex, engine: self)

        let interval = CMTime(seconds: 0.2, preferredTimescale: 600)
        slot.timeObserver = slot.player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let seconds = time.seconds
            guard seconds.isFinite else { return }
            Task { @MainActor [weak self] in
                guard let self, let liveSlot = self.slots[slotIndex] else { return }
                liveSlot.currentTime = max(0, seconds)
                if self.activeIndex == slotIndex {
                    self.currentTime = liveSlot.currentTime
                    if !liveSlot.didTriggerSkipOutro,
                       liveSlot.status == .playing,
                       Self.shouldTriggerSkipOutro(
                           currentTime: liveSlot.currentTime,
                           duration: liveSlot.duration,
                           skipOutroSeconds: self.skipOutroSeconds
                       ) {
                        liveSlot.didTriggerSkipOutro = true
                        liveSlot.player.pause()
                        liveSlot.status = .ended
                        self.episodePositions.removeValue(forKey: slotIndex)
                        self.syncActiveState(from: liveSlot)
                        self.onEpisodeEnded?(slotIndex)
                    }
                }
            }
        }
    }

    private func installItemObservers(
        on item: AVPlayerItem,
        slot: EpisodeSlot,
        pendingSeek: Double?
    ) {
        let slotIndex = slot.episodeIndex
        let epoch = slot.loadEpoch
        slot.pendingSeek = pendingSeek

        slot.statusObservation = Self.observeItemStatus(
            item,
            slotIndex: slotIndex,
            epoch: epoch,
            engine: self
        )
        slot.durationObservation = Self.observeItemDuration(item, slotIndex: slotIndex, epoch: epoch, engine: self)
        slot.loadedRangesObservation = Self.observeItemLoadedRanges(item, slotIndex: slotIndex, epoch: epoch, engine: self)

        slot.endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self,
                      let liveSlot = self.slots[slotIndex],
                      liveSlot.loadEpoch == epoch else { return }
                liveSlot.status = .ended
                self.episodePositions.removeValue(forKey: slotIndex)
                if self.activeIndex == slotIndex {
                    self.syncActiveState(from: liveSlot)
                    self.onEpisodeEnded?(slotIndex)
                }
            }
        }

        slot.failedToEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] notification in
            let errText = (notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
            Task { @MainActor [weak self] in
                guard let self,
                      let liveSlot = self.slots[slotIndex],
                      liveSlot.loadEpoch == epoch else { return }
                liveSlot.status = .failed(Self.friendlyErrorMessage(from: errText))
                if self.activeIndex == slotIndex {
                    self.syncActiveState(from: liveSlot)
                }
            }
        }
    }

    private func installAudioSessionObservers() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let typeRaw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optionsRaw = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { @MainActor [weak self] in
                guard let self, let typeRaw,
                      let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
                switch type {
                case .began:
                    let activePlayback = self.isPlaying
                    if activePlayback {
                        self.pause()
                    }
                    self.wasPlayingBeforeInterruption = activePlayback
                case .ended:
                    let shouldRestore = self.wasPlayingBeforeInterruption
                    self.wasPlayingBeforeInterruption = false
                    guard shouldRestore, !self.isPrivacyPaused, let optionsRaw else { return }
                    let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
                    if options.contains(.shouldResume) {
                        self.play()
                    }
                @unknown default:
                    break
                }
            }
        }

        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let reasonRaw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor [weak self] in
                guard let self, let reasonRaw,
                      let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw) else { return }
                if reason == .oldDeviceUnavailable && self.isPlaying {
                    self.pause()
                }
            }
        }
    }

    private func configurePlaybackAudioSession() {
        TTSAudioSession.sharedQueue.async {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .moviePlayback, options: [.allowAirPlay])
            try? session.setActive(true)
        }
    }

    private func applyEffectiveRateToActivePlayer() {
        guard let slot = slots[activeIndex], isPlaying else { return }
        slot.player.rate = effectiveRate
    }

    private func syncActiveState(from slot: EpisodeSlot) {
        activeStatus = slot.status
        currentTime = slot.currentTime
        duration = slot.duration
        bufferedTime = slot.bufferedTime
        isFirstFrameReady = slot.isFirstFrameReady

        switch slot.status {
        case .playing:
            isPlaying = true
            isBuffering = false
            errorMessage = nil
        case .resolving, .buffering:
            isPlaying = false
            isBuffering = true
            errorMessage = nil
        case .ready, .paused, .ended, .idle:
            isPlaying = false
            isBuffering = false
            errorMessage = nil
        case .failed(let message):
            isPlaying = false
            isBuffering = false
            errorMessage = message
        }
    }

    private func bumpPoolVersion() {
        poolVersion &+= 1
    }

    private static func friendlyErrorMessage(from raw: String?) -> String {
        guard let raw, !raw.isEmpty else {
            return "播放失败：当前视频流暂不支持或已失效"
        }
        return "播放出错：\(raw)"
    }
}

private final class PiPDelegateProxy: NSObject, AVPictureInPictureControllerDelegate {
    private let onActiveChanged: (Bool) -> Void

    init(onActiveChanged: @escaping (Bool) -> Void) {
        self.onActiveChanged = onActiveChanged
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        onActiveChanged(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        onActiveChanged(false)
    }
}
