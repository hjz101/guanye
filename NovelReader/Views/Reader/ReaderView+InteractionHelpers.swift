import SwiftData
import SwiftUI

extension ReaderView {
    func showQuickToast(_ text: String) {
        toastTask?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) {
            quickToast = text
        }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.25)) {
                    quickToast = nil
                }
            }
        }
    }

    func dismissAllReaderOverlays() {
        withAnimation(.easeInOut(duration: 0.2)) {
            sheetRouter.dismissSettingsIfNeeded()
            showHUD = false
            selectedParagraph = nil
            selectedText = nil
        }
    }

    func toggleOrDismissHUD() {
        withAnimation(.easeInOut(duration: 0.22)) {
            if sheetRouter.isSettingsPresented || showHUD || selectedParagraph != nil || selectedText != nil {
                sheetRouter.dismissSettingsIfNeeded()
                showHUD = false
                selectedParagraph = nil
                selectedText = nil
            } else {
                showHUD = true
            }
        }
    }

    func activeTTSSpokenParagraphIndex(for vm: ReaderViewModel) -> Int? {
        guard ttsPlayer.isActive else { return nil }

        // 1. Standard synthesized TTS for the currently open text book
        if !ttsPlayer.isAudioStreamMode,
           ttsPlayer.activeBook?.id == book.id,
           ttsPlayer.currentChapterIndex == vm.currentChapterIndex {
            let bodyIdx = ttsPlayer.currentParagraphIndex - (vm.currentChapterTitle.isEmpty ? 0 : 1)
            return bodyIdx >= 0 ? bodyIdx : nil
        }

        // 2. Live sentence-level follow highlight when a linked companion audiobook is playing
        if ttsPlayer.isAudioStreamMode,
           let playingAudioID = ttsPlayer.activeBook?.id,
           let partner = CrossMediaLinkStore.shared.partnerInfo(for: book.id),
           partner.partnerID == playingAudioID {
            let cues = CrossMediaSentenceSyncStore.shared.cues(for: book.id, chapterIndex: vm.currentChapterIndex)
            if let cue = SentenceTextMatcher.cue(at: ttsPlayer.audioCurrentTime, in: cues),
               cue.charOffset >= 0 {
                return SentenceTextMatcher.paragraphIndex(forCharOffset: cue.charOffset, in: vm.currentChapterText)
            }
        }
        return nil
    }

    func bindTTSChapterSync(vm: ReaderViewModel) {
        ttsPlayer.setChapterSyncHandler(owner: chapterSyncOwner) { syncedBookID, chapterIdx in
            guard isTTSAutoFollowActive, !vm.isPrivacyLocked, syncedBookID == book.id, chapterIdx != vm.currentChapterIndex else { return }
            let privacyGeneration = vm.currentPrivacyGeneration()
            Task {
                guard vm.currentPrivacyGeneration() == privacyGeneration else { return }
                await vm.loadChapter(at: chapterIdx, targetCharOffset: 0, jumpToLastPage: false)
            }
        }
        restoreChapterSyncOnAppear = false
    }

    func launchDetectedAudioStream(_ stream: LegadoProvider.ResolvedAudioStream, vm: ReaderViewModel) {
        guard !showAudioPlayer, !appPrivacyLocked, !vm.isPrivacyLocked else { return }
        recordReadingSession()
        volumeMonitor.stop()
        ttsPlayer.startAudioBook(
            book: book,
            chapterIndex: vm.currentChapterIndex,
            resumeSeconds: 0,
            preResolvedStream: stream,
            modelContext: modelContext,
            settings: settings,
            apiConfig: apiConfig.snapshot
        )
        updateReadingSession()
        showAudioPlayer = true
    }

    func startTTSForCurrentChapter(vm: ReaderViewModel, startingAt paragraphIndex: Int? = nil) {
        recordReadingSession()
        isTTSAutoFollowActive = true
        let resolvedStart = paragraphIndex ?? vm.currentPageFirstTTSParagraphIndex()
        bindTTSChapterSync(vm: vm)
        ttsPlayer.startBookPlayback(
            book: book,
            chapters: vm.chapters,
            chapterIndex: vm.currentChapterIndex,
            chapterTitle: vm.currentChapterTitle,
            text: vm.currentChapterText,
            modelContext: modelContext,
            settings: settings,
            apiConfigSnapshot: apiConfig.snapshot,
            startingAt: resolvedStart
        )
        updateReadingSession()
        volumeMonitor.stop()
    }

    func syncVolumeMonitor(vm: ReaderViewModel) {
        if !appPrivacyLocked && !vm.isPrivacyLocked && settings.volumeKeyPagingEnabled && !ttsPlayer.isActive {
            volumeMonitor.onVolumeUp = {
                Task { await vm.turnPageBackward() }
            }
            volumeMonitor.onVolumeDown = {
                Task { await vm.turnPageForward() }
            }
            volumeMonitor.start()
        } else {
            volumeMonitor.stop()
        }
    }

    func startAutoPaging(vm: ReaderViewModel) {
        let privacyGeneration = vm.currentPrivacyGeneration()
        guard !appPrivacyLocked, !vm.isPrivacyLocked else { return }
        autoPageTask?.cancel()
        autoPageTask = nil
        isAutoPaging = true
        isAutoPagePaused = false
        UIApplication.shared.isIdleTimerDisabled = true
        autoPageTask = Task {
            while !Task.isCancelled && isAutoPaging && !isAutoPagePaused {
                let seconds = max(2.0, settings.autoPageIntervalSeconds)
                try? await Task.sleep(for: .seconds(seconds))
                if Task.isCancelled || !isAutoPaging || isAutoPagePaused { break }
                guard vm.currentPrivacyGeneration() == privacyGeneration, !vm.isPrivacyLocked else {
                    stopAutoPaging()
                    break
                }
                if vm.currentChapterIndex + 1 >= vm.chapters.count && vm.currentPageIndex + 1 >= vm.pageSlices.count {
                    stopAutoPaging()
                    showQuickToast("已自动翻至最后一页")
                    break
                }
                await vm.turnPageForward()
            }
        }
    }

    func toggleAutoPagePause(vm: ReaderViewModel) {
        guard isAutoPaging else { return }
        if isAutoPagePaused {
            startAutoPaging(vm: vm)
        } else {
            autoPageTask?.cancel()
            autoPageTask = nil
            isAutoPagePaused = true
            UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake && !appPrivacyLocked
        }
    }

    func adjustAutoPageInterval(by delta: Double, vm: ReaderViewModel) {
        let updated = min(max(2.0, (settings.autoPageIntervalSeconds + delta).rounded()), 30.0)
        guard updated != settings.autoPageIntervalSeconds else { return }
        settings.autoPageIntervalSeconds = updated
        if isAutoPaging && !isAutoPagePaused {
            startAutoPaging(vm: vm)
        }
    }

    func stopAutoPaging() {
        autoPageTask?.cancel()
        autoPageTask = nil
        isAutoPaging = false
        isAutoPagePaused = false
        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake && !appPrivacyLocked
    }

    var activeScreen: UIScreen? {
        WindowSceneResolver.screen(for: activeWindowScene)
    }

    func adjustBrightness(verticalTranslation: CGFloat) {
        guard let screen = activeScreen else { return }
        if dragStartBrightness == nil {
            dragStartBrightness = screen.brightness
        }
        let base = dragStartBrightness ?? screen.brightness
        let delta = -verticalTranslation / 320.0
        setBrightness(base + delta)
    }

    /// Shared by the left-edge drag strip and custom tap zones, so both show the same HUD.
    func setBrightness(_ target: Double) {
        guard let screen = activeScreen else { return }
        let clamped = min(max(target, 0.02), 1.0)
        screen.brightness = clamped
        if brightnessHUDValue == nil {
            withAnimation(AppMotion.snappy) {
                brightnessHUDValue = clamped
            }
        } else {
            brightnessHUDValue = clamped
        }
        brightnessHideTask?.cancel()
        scheduleHideBrightnessHUD()
    }

    func toggleThemeFromTapZone() {
        withAnimation(.easeInOut(duration: 0.2)) {
            let toDark = !settings.effectiveIsDark
            settings.followThemePaperColors = false
            settings.theme = toDark ? .dark : .paper
        }
        viewModel?.applyTypographyChange()
    }

    func scheduleHideBrightnessHUD() {
        brightnessHideTask?.cancel()
        brightnessHideTask = Task {
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.25)) {
                    brightnessHUDValue = nil
                }
            }
        }
    }

    var shouldTrackReading: Bool {
        isReaderVisible && scenePhase == .active && !ttsPlayer.wantsPlayback && !ttsPlayer.isPrivacyLocked
    }

    func updateReadingSession() {
        if shouldTrackReading {
            readingRecorder.begin(bookID: book.id, bookTitle: book.title, at: .now)
            previewAutoAdd.start(book: book, modelContext: modelContext) { notice in
                showQuickToast(notice)
            }
        } else {
            previewAutoAdd.pause()
            viewModel?.flushProgressSave(updateLastReadAt: true)
            recordReadingSession()
        }
    }

    func recordReadingSession() {
        let now = Date.now
        let records = readingRecorder.finish(at: now, minimumSeconds: 5)
        guard !records.isEmpty else { return }
        for record in records {
            modelContext.insert(ReadingSession(bookID: record.bookID, bookTitle: record.bookTitle,
                dayKey: record.dayKey, durationSeconds: record.durationSeconds,
                recordedAt: now, startedAt: record.startedAt, activityKind: .reading))
        }
        try? modelContext.save()
    }

    func handleBookEndReached() {
        stopAutoPaging()
        if BookCompletionSummary.isLikelyCompletedBook(book) {
            showHUD = false
            sheetRouter.present(.completionCard)
        } else {
            serialEndBannerTask?.cancel()
            withAnimation(AppMotion.snappy) {
                showSerialEndBanner = true
            }
            serialEndBannerTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
                withAnimation(AppMotion.snappy) {
                    showSerialEndBanner = false
                }
            }
        }
    }
}
