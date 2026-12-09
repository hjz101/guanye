import AVFoundation
import Foundation
import SwiftData

extension TTSPlayer {

    // MARK: - Sleep Timer (with Smooth 10s Volume Fade-Out)

    func setSleepTimer(minutes: Int?) {
        cancelSleepTimer()
        guard let minutes, minutes > 0 else { return }
        sleepTimerMode = .countdown(minutes * 60)
        sleepTimerTask = Task { [weak self] in
            while let self, case .countdown(let remaining) = self.sleepTimerMode, remaining > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                let nextRemaining = remaining - 1
                self.sleepTimerMode = .countdown(nextRemaining)
                // Smooth 10-second fade-out before stopping so sleep isn't startled
                if nextRemaining <= 10 {
                    let level = max(0.05, Float(nextRemaining) / 10.0)
                    self.streamPlayer?.volume = level
                    self.audioPlayer?.volume = level
                }
            }
            if !Task.isCancelled, case .countdown(let remaining) = self?.sleepTimerMode, remaining <= 0 {
                self?.restorePlaybackVolume()
                self?.stop()
            }
        }
    }

    func setSleepAfterCurrentChapter() {
        cancelSleepTimer()
        sleepTimerMode = .endOfChapter
    }

    func cancelSleepTimer() {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimerMode = .off
        restorePlaybackVolume()
    }

    func restorePlaybackVolume() {
        streamPlayer?.volume = 1.0
        audioPlayer?.volume = 1.0
    }

    // MARK: - Audio Session Lifecycle & Interruptions

    func activateMainAudioSession(epoch: Int) async -> Bool {
        guard canOutput(epoch: epoch), !Task.isCancelled else { return false }
        audioSessionEpoch &+= 1
        do {
            try await environment.audioSession.activate()
        } catch {
            guard canOutput(epoch: epoch), !Task.isCancelled else { return false }
            failPlayback("音频会话激活失败：\(error.localizedDescription)")
            return false
        }
        guard canOutput(epoch: epoch), !Task.isCancelled else {
            // Activation may ignore task cancellation; release a late successful
            // activation only if no newer main/preview output needs the session.
            releaseAudioSessionIfIdle()
            return false
        }
        return true
    }

    func releaseAudioSessionIfIdle() {
        guard !wantsPlayback, previewToken == nil else { return }
        audioSessionEpoch &+= 1
        let epoch = audioSessionEpoch
        Task { [weak self] in
            guard let self, self.audioSessionEpoch == epoch,
                  !self.wantsPlayback, self.previewToken == nil else { return }
            await self.environment.audioSession.deactivate()
        }
    }

    func installAudioSessionObservers() {
        let (interruption, routeChange) = Self.registerAudioSessionObservers(player: self)
        interruptionObserver = interruption
        routeChangeObserver = routeChange
    }

    private nonisolated static func registerAudioSessionObservers(
        player: TTSPlayer
    ) -> (NSObjectProtocol, NSObjectProtocol) {
        let nc = NotificationCenter.default
        let interruption = nc.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak player] notification in
            guard let info = notification.userInfo,
                  let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: rawType) else {
                return
            }
            let rawOpts = (info[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
            let opts = AVAudioSession.InterruptionOptions(rawValue: rawOpts)
            Task { @MainActor [weak player] in
                player?.handleAudioInterruption(type: type, options: opts)
            }
        }

        let routeChange = nc.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak player] notification in
            guard let info = notification.userInfo,
                  let rawReason = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason),
                  reason == .oldDeviceUnavailable else {
                return
            }
            Task { @MainActor [weak player] in
                player?.handleHeadphoneDisconnected()
            }
        }

        return (interruption, routeChange)
    }

    func handleAudioInterruption(
        type: AVAudioSession.InterruptionType,
        options opts: AVAudioSession.InterruptionOptions
    ) {
        switch type {
        case .began:
            guard !interruptionInProgress else { return }
            interruptionInProgress = true
            interruptedPlaybackEpoch = wantsPlayback ? playbackEpoch : nil
            wantsPlayback = false
            suspendMainOutput()
            flushListeningSession()
        case .ended:
            // Every ended notification consumes intent, even when shouldResume is absent.
            let epoch = interruptedPlaybackEpoch
            interruptedPlaybackEpoch = nil
            interruptionInProgress = false
            guard let epoch, epoch == playbackEpoch, opts.contains(.shouldResume), isActive, !isPrivacyLocked else { return }
            wantsPlayback = true
            isPaused = false
            resumeMainPlayback()
        @unknown default:
            break
        }
    }

    private func handleHeadphoneDisconnected() {
        guard wantsPlayback || isPlaying else { return }
        interruptedPlaybackEpoch = nil
        wantsPlayback = false
        suspendMainOutput()
        flushListeningSession()
        statusNotice = "耳机已断开，已自动暂停播放"
    }

    // MARK: - Listening Stats (ReadingSession)

    func beginListeningSessionIfNeeded() {
        guard let book = activeBook, isPlaying else { return }
        listeningRecorder.begin(bookID: book.id, bookTitle: book.title, at: environment.now())
        if let modelContext = boundModelContext, !book.isInBookshelf {
            previewAutoAdd.start(book: book, modelContext: modelContext) { [weak self] notice in
                self?.statusNotice = notice
            }
        }
    }

    func flushListeningSession() {
        previewAutoAdd.pause()
        let now = environment.now()
        let records = listeningRecorder.finish(at: now, minimumSeconds: 15)
        guard let modelContext = boundModelContext, !records.isEmpty else { return }
        for record in records {
            modelContext.insert(ReadingSession(bookID: record.bookID, bookTitle: record.bookTitle,
                dayKey: record.dayKey, durationSeconds: record.durationSeconds,
                recordedAt: now, startedAt: record.startedAt, activityKind: .listening))
        }
        try? modelContext.save()
    }
}
