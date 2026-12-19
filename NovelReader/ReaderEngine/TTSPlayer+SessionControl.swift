import AVFoundation
import Foundation
import SwiftData

extension TTSPlayer {

    // MARK: - Sleep Timer (with Smooth 10s Volume Fade-Out)

    var activeSleepFadeVolume: Float {
        if case .countdown(let remaining) = sleepTimerMode, remaining > 0, remaining <= 10 {
            return max(0.05, Float(remaining) / 10.0)
        }
        return 1.0
    }

    func persistProseProgressIfNeeded() {
        guard !isAudioStreamMode,
              let book = activeBook,
              !paragraphs.isEmpty,
              currentParagraphIndex > 0,
              paragraphs.indices.contains(currentParagraphIndex) else { return }
        // paragraphs[0] is chapter title when present; compute approximate UTF-16 offset into body prose.
        let precedingLength = paragraphs[1..<currentParagraphIndex].reduce(0) { $0 + $1.utf16.count + 1 }
        if book.currentChapterIndex == currentChapterIndex && precedingLength > 0 {
            book.currentCharOffset = precedingLength
            book.updateUnreadProgress(position: currentChapterIndex, finishedChapter: false)
            book.lastReadAt = environment.now()
            try? boundModelContext?.save()
        }
    }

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
                // Smooth 60-second fade-out (when enabled) or 10-second fade-out before stopping
                let fadeWindow = TTSSleepFadeStore.shared.sleepFadeEnabled ? 60 : 10
                if nextRemaining <= fadeWindow {
                    let level = max(0.05, Float(nextRemaining) / Float(max(fadeWindow, 1)))
                    self.streamPlayer?.volume = level
                    self.audioPlayer?.volume = level
                    if AmbientSoundPlayer.shared.isAudiblyPlaying {
                        AmbientSoundPlayer.shared.setSleepFadeMultiplier(level)
                    }
                }
            }
            if !Task.isCancelled, case .countdown(let remaining) = self?.sleepTimerMode, remaining <= 0 {
                TTSSleepFadeStore.shared.recordSleepTimerExpired(for: self?.activeBook?.id)
                self?.restorePlaybackVolume()
                self?.stop()
            }
        }
    }

    func setSleepAfterCurrentChapter() {
        cancelSleepTimer()
        sleepTimerMode = .endOfChapter
    }

    func setSleepAfterChapters(_ count: Int) {
        cancelSleepTimer()
        let clamped = max(1, count)
        sleepTimerMode = clamped == 1 ? .endOfChapter : .chaptersRemaining(clamped)
    }

    /// Consumes a chapter-based sleep timer on chapter/episode end. Returns `true` if playback should stop.
    func consumeChapterSleepTimerOnEnd() -> Bool {
        switch sleepTimerMode {
        case .endOfChapter:
            sleepTimerMode = .off
            return true
        case .chaptersRemaining(let remaining):
            if remaining <= 1 {
                sleepTimerMode = .off
                return true
            }
            sleepTimerMode = .chaptersRemaining(remaining - 1)
            return false
        case .off, .countdown:
            return false
        }
    }

    func applyPerBookRateIfAvailable(for bookID: UUID) {
        guard perBookRateEnabled else { return }
        let saved = defaults.double(forKey: Keys.bookRate(bookID))
        if saved >= 0.5 && saved <= 2.0 && abs(saved - rateMultiplier) > 0.005 {
            rateMultiplier = saved
        }
    }

    func undoLastSeek() {
        guard let anchor = lastSeekAnchor else { return }
        lastSeekAnchor = nil
        if anchor.isAudioStream {
            if anchor.chapterIndex != currentChapterIndex {
                loadAndPlayAudioChapter(at: anchor.chapterIndex, resumeSeconds: anchor.seconds)
            } else {
                seekAudio(to: anchor.seconds, recordUndo: false)
            }
        } else {
            if anchor.chapterIndex != currentChapterIndex {
                jumpToChapter(at: anchor.chapterIndex, paragraphIndex: anchor.paragraphIndex)
            } else {
                jumpToParagraph(anchor.paragraphIndex)
            }
        }
        statusNotice = "已回到刚才位置"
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
        AmbientSoundPlayer.shared.setSleepFadeMultiplier(1.0)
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
        // Keep the audio session alive if reading ambient white noise is still supposed to play.
        if AmbientSoundPlayer.shared.shouldPlay {
            AmbientSoundPlayer.shared.syncPlayback(fadeDuration: 0.2)
            return
        }
        audioSessionEpoch &+= 1
        let epoch = audioSessionEpoch
        Task { [weak self] in
            guard let self, self.audioSessionEpoch == epoch,
                  !self.wantsPlayback, self.previewToken == nil,
                  !AmbientSoundPlayer.shared.shouldPlay else { return }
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
