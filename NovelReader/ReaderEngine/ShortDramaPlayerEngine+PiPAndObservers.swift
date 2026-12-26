import AVFoundation
import AVKit
import Foundation
import MediaPlayer

extension ShortDramaPlayerEngine {
    // MARK: - Picture in Picture

    func attachActivePlayerLayer(_ layer: AVPlayerLayer?) {
        if isBackgroundAudioDetached {
            layer?.player = nil
        }
        if boundPiPLayer === layer { return }
        boundPiPLayer = layer
        pipController = nil
        pipDelegateProxy = nil
        isPiPActive = false

        guard isPiPSupported, let layer else { return }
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

    func stopPiP() {
        if let pipController, pipController.isPictureInPictureActive {
            pipController.stopPictureInPicture()
        }
        pipController = nil
        pipDelegateProxy = nil
        boundPiPLayer = nil
        isPiPActive = false
    }

    // MARK: - Audio-Only Background Listening Mode (关屏纯听剧)

    func setAudioOnlyBackgroundMode(
        _ enabled: Bool,
        seriesTitle: String,
        episodeTitle: String,
        onPrevious: @escaping () -> Void,
        onNext: @escaping () -> Void
    ) {
        nowPlayingSeriesTitle = seriesTitle
        nowPlayingEpisodeTitle = episodeTitle
        onRemotePreviousEpisode = onPrevious
        onRemoteNextEpisode = onNext

        if enabled {
            isAudioOnlyBackgroundMode = true
            configurePlaybackAudioSession()
            installAudioOnlyRemoteCommandsIfNeeded()
            refreshAudioOnlyNowPlaying()
        } else {
            disableAudioOnlyBackgroundMode()
        }
    }

    func disableAudioOnlyBackgroundMode() {
        let wasDetached = isBackgroundAudioDetached
        isAudioOnlyBackgroundMode = false
        isBackgroundAudioDetached = false
        onRemotePreviousEpisode = nil
        onRemoteNextEpisode = nil
        uninstallAudioOnlyRemoteCommands()
        if wasDetached {
            if let layer = boundPiPLayer, let player = slots[activeIndex]?.player {
                layer.player = player
            }
            bumpPoolVersion()
        }
    }

    /// Detaches the active `AVPlayerLayer` when entering background in audio-only mode so iOS
    /// keeps audio playback uninterrupted on screen lock, then reattaches cleanly on foreground.
    func setBackgroundAudioDetached(_ detached: Bool) {
        if detached {
            guard isAudioOnlyBackgroundMode, !isPiPActive else { return }
            guard !isBackgroundAudioDetached else { return }
            isBackgroundAudioDetached = true
            boundPiPLayer?.player = nil
            bumpPoolVersion()
            refreshAudioOnlyNowPlaying()
        } else {
            guard isBackgroundAudioDetached else { return }
            isBackgroundAudioDetached = false
            if let layer = boundPiPLayer, let player = slots[activeIndex]?.player {
                layer.player = player
            }
            bumpPoolVersion()
            refreshAudioOnlyNowPlaying()
        }
    }

    func refreshAudioOnlyNowPlaying(seriesTitle: String? = nil, episodeTitle: String? = nil) {
        if let seriesTitle { nowPlayingSeriesTitle = seriesTitle }
        if let episodeTitle { nowPlayingEpisodeTitle = episodeTitle }
        guard isAudioOnlyBackgroundMode else { return }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: nowPlayingEpisodeTitle.isEmpty ? nowPlayingSeriesTitle : nowPlayingEpisodeTitle,
            MPMediaItemPropertyArtist: nowPlayingSeriesTitle,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(effectiveRate) : 0.0
        ]
        if duration.isFinite && duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func installAudioOnlyRemoteCommandsIfNeeded() {
        guard nowPlayingRemoteTokens.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        let playToken = center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.play() }
            return .success
        }
        center.pauseCommand.isEnabled = true
        let pauseToken = center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.isEnabled = true
        let toggleToken = center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.skipForwardCommand.isEnabled = true
        center.skipForwardCommand.preferredIntervals = [15]
        let forwardToken = center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skip(by: 15) }
            return .success
        }
        center.skipBackwardCommand.isEnabled = true
        center.skipBackwardCommand.preferredIntervals = [15]
        let backwardToken = center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skip(by: -15) }
            return .success
        }
        center.nextTrackCommand.isEnabled = true
        let nextToken = center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onRemoteNextEpisode?() }
            return .success
        }
        center.previousTrackCommand.isEnabled = true
        let prevToken = center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onRemotePreviousEpisode?() }
            return .success
        }

        nowPlayingRemoteTokens = [
            (center.playCommand, playToken),
            (center.pauseCommand, pauseToken),
            (center.togglePlayPauseCommand, toggleToken),
            (center.skipForwardCommand, forwardToken),
            (center.skipBackwardCommand, backwardToken),
            (center.nextTrackCommand, nextToken),
            (center.previousTrackCommand, prevToken)
        ]
    }

    func uninstallAudioOnlyRemoteCommands() {
        guard !nowPlayingRemoteTokens.isEmpty else { return }
        for (command, token) in nowPlayingRemoteTokens {
            command.removeTarget(token)
        }
        nowPlayingRemoteTokens.removeAll()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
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
                    liveSlot.item?.preferredForwardBufferDuration = ShortDramaPlayerEngine.steadyStateActiveBufferDuration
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
            let ranges = observedItem.loadedTimeRanges
            var maxEnd: Double = 0
            for value in ranges {
                let r = value.timeRangeValue
                let end = (r.start + r.duration).seconds
                if end.isFinite && end > maxEnd { maxEnd = end }
            }
            Task { @MainActor [weak engine] in
                guard let engine, let liveSlot = engine.slots[slotIndex], liveSlot.loadEpoch == epoch else { return }
                let clamped = max(0, maxEnd)
                guard abs(clamped - liveSlot.bufferedTime) >= 0.5 || clamped == 0 else { return }
                liveSlot.bufferedTime = clamped
                if engine.activeIndex == slotIndex {
                    engine.bufferedTime = clamped
                }
            }
        }
    }

    private nonisolated static func observeItemPresentationSize(
        _ item: AVPlayerItem,
        slotIndex: Int,
        epoch: UUID,
        engine: ShortDramaPlayerEngine
    ) -> NSKeyValueObservation {
        item.observe(\.presentationSize, options: [.initial, .new]) { [weak engine] observedItem, _ in
            let size = observedItem.presentationSize
            guard size.width > 0, size.height > 0 else { return }
            Task { @MainActor [weak engine] in
                guard let engine,
                      let liveSlot = engine.slots[slotIndex],
                      liveSlot.loadEpoch == epoch,
                      engine.activeIndex == slotIndex else { return }
                engine.activeResolution = size
            }
        }
    }

    func handleObservedItemStatus(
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

    func installPlayerObservers(on slot: EpisodeSlot) {
        let slotIndex = slot.episodeIndex
        slot.timeControlObservation = Self.observePlayerTimeControlStatus(slot.player, slotIndex: slotIndex, engine: self)

        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        slot.timeObserver = slot.player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let seconds = time.seconds
            guard seconds.isFinite else { return }
            MainActor.assumeIsolated {
                guard let self, let liveSlot = self.slots[slotIndex] else { return }
                let clamped = max(0, seconds)
                liveSlot.currentTime = clamped
                if self.activeIndex == slotIndex {
                    if abs(self.currentTime - clamped) >= 0.25 || clamped == 0 {
                        self.currentTime = clamped
                    }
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

    func installItemObservers(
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
        slot.presentationSizeObservation = Self.observeItemPresentationSize(item, slotIndex: slotIndex, epoch: epoch, engine: self)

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

    func installAudioSessionObservers() {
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
                        self.isAudioSessionConfigured = false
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

    func configurePlaybackAudioSession() {
        guard !isAudioSessionConfigured else { return }
        isAudioSessionConfigured = true
        TTSAudioSession.sharedQueue.async {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .moviePlayback, options: [.allowAirPlay])
            try? session.setActive(true)
        }
    }

    func applyEffectiveRateToActivePlayer() {
        guard let slot = slots[activeIndex] else { return }
        slot.player.defaultRate = effectiveRate
        if isPlaying && slot.player.timeControlStatus == .playing {
            slot.player.rate = effectiveRate
        }
    }

    func syncActiveState(from slot: EpisodeSlot) {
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
        if isAudioOnlyBackgroundMode {
            refreshAudioOnlyNowPlaying()
        }
    }

    func bumpPoolVersion() {
        poolVersion &+= 1
    }

    static func friendlyErrorMessage(from raw: String?) -> String {
        guard let raw, !raw.isEmpty else {
            return "播放失败：当前视频流暂不支持或已失效"
        }
        return "播放出错：\(raw)"
    }
}

final class PiPDelegateProxy: NSObject, AVPictureInPictureControllerDelegate {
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
