import AVFoundation
import Foundation
import SwiftData

extension TTSPlayer {
    /// Uses its own synthesizer and waits for preview completion so cancellation owns
    /// the entire preview lifetime, including already-buffered remote audio.
    func previewActiveEngine(
        sampleText: String = "你好，这是观页书房的语音试听效果，祝你阅读愉快。",
        engineOverride: TTSEngineKind? = nil
    ) async throws -> String {
        guard !isPrivacyLocked else { throw CancellationError() }
        finishPreview(result: .failure(CancellationError()), restorePlayback: false)
        let token = UUID()
        previewToken = token
        suspendMainOutput()
        let startTime = environment.now()
        let snapshot = engineConfig.snapshot(forEngine: engineOverride)
        do {
            return try await withTaskCancellationHandler {
                try Task.checkCancellation()
                try await environment.audioSession.activate()
                try checkPreview(token)
                let message: String
                if snapshot.activeEngine == .system {
                    let utterance = makeSystemUtterance(text: sampleText)
                    message = "已使用系统离线语音试听（\(selectedSystemVoiceName)）"
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                        previewContinuation = continuation
                        environment.previewSpeech.speak(utterance, onStart: {}, onFinish: { [weak self] success in
                            self?.finishPreview(token: token, result: success ? .success(()) : .failure(CancellationError()))
                        })
                    }
                } else {
                    let data = try await environment.synthesize(sampleText, rateMultiplier, snapshot)
                    try checkPreview(token)
                    let player = try environment.makeClip(data)
                    previewAudioPlayer = player
                    message = String(format: "试听成功 · %d KB · %.2fs", max(1, data.count / 1024), environment.now().timeIntervalSince(startTime))
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                        previewContinuation = continuation
                        player.onFinish = { [weak self] success in
                            self?.finishPreview(token: token, result: success ? .success(()) : .failure(TTSSynthesisError.protocolError("试听音频播放失败")))
                        }
                        if !player.play() {
                            finishPreview(token: token, result: .failure(TTSSynthesisError.protocolError("试听音频无法开始播放")))
                        }
                    }
                }
                try Task.checkCancellation()
                return message
            } onCancel: {
                Task { @MainActor [weak self] in
                    self?.finishPreview(token: token, result: .failure(CancellationError()))
                }
            }
        } catch {
            finishPreview(token: token, result: .failure(error))
            // A cancelled activation may finish after the cancellation handler has
            // already cleared this preview's token. Release that late activation too.
            releaseAudioSessionIfIdle()
            throw error
        }
    }

    private func checkPreview(_ token: UUID) throws {
        try Task.checkCancellation()
        guard previewToken == token, !isPrivacyLocked else { throw CancellationError() }
    }

    func finishPreview(token: UUID? = nil, result: Result<Void, any Error>, restorePlayback: Bool = true) {
        guard let current = previewToken, token == nil || token == current else { return }
        previewToken = nil
        environment.previewSpeech.stop()
        previewAudioPlayer?.stop()
        previewAudioPlayer = nil
        let continuation = previewContinuation
        previewContinuation = nil
        continuation?.resume(with: result)
        if restorePlayback && wantsPlayback && isActive {
            resumeMainPlayback()
        } else if restorePlayback {
            releaseAudioSessionIfIdle()
        }
    }

    func stopCompanionBrief() {
        finishPreview(result: .failure(CancellationError()), restorePlayback: true)
    }

    /// Speaks a short AI companion podcast/reply script sequentially using the user's active TTS engine.
    func speakCompanionBrief(text: String) async throws {
        let stripped = text
            .replacingOccurrences(of: #"[#*`>_~]+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stripped.isEmpty else { return }
        let chunks = Self.splitCompanionBriefChunks(stripped, maxLength: 160)
        for chunk in chunks {
            try Task.checkCancellation()
            _ = try await previewActiveEngine(sampleText: chunk)
        }
    }

    private static func splitCompanionBriefChunks(_ text: String, maxLength: Int) -> [String] {
        guard text.count > maxLength else { return [text] }
        let delimiters = CharacterSet(charactersIn: "。！？!?；;\n")
        var chunks: [String] = []
        var buffer = ""
        for scalar in text.unicodeScalars {
            buffer.unicodeScalars.append(scalar)
            if delimiters.contains(scalar) && buffer.count >= maxLength / 2 {
                chunks.append(buffer.trimmingCharacters(in: .whitespacesAndNewlines))
                buffer = ""
            } else if buffer.count >= maxLength {
                chunks.append(buffer.trimmingCharacters(in: .whitespacesAndNewlines))
                buffer = ""
            }
        }
        let tail = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { chunks.append(tail) }
        return chunks.filter { !$0.isEmpty }
    }

    // MARK: - Text Chunking & Rate Mapping

    /// Detects unmistakable web-novel author PS / vote-begging / site-watermark lines while
    /// preserving normal story prose (never matches long narrative paragraphs).
    nonisolated static func isSkippableAuthorNoteParagraph(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 160 else { return false }
        let lowered = trimmed.lowercased()

        let prefixMarkers = [
            "ps:", "ps：", "p.s.", "p.s:", "p.s：", "ps.", "ps ", "附言：", "附言:",
            "作者有话说", "作者的话", "作者感言", "题外话：", "题外话:", "推书：", "推书:",
            "（ps", "(ps", "【ps", "[ps"
        ]
        if prefixMarkers.contains(where: { lowered.hasPrefix($0) }) {
            return true
        }

        let exactShortMarkers: Set<String> = [
            "本章完", "（本章完）", "(本章完)", "未完待续", "（未完待续）", "(未完待续)"
        ]
        if exactShortMarkers.contains(trimmed) {
            return true
        }

        let promoKeywords = [
            "求月票", "求推荐票", "求订阅", "求收藏", "求打赏", "求追读", "求票", "投月票",
            "保底月票", "双倍月票", "推一本", "请记住本书首发域名", "手机版阅读网址",
            "请收藏本站", "天才一秒记住", "无弹窗小说网", "最新章节请访问"
        ]
        if trimmed.count <= 95, promoKeywords.contains(where: { trimmed.contains($0) }) {
            return true
        }
        return false
    }

    nonisolated private static func isAuthorNoteSectionHeader(_ line: String) -> Bool {
        let lowered = line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let headers = ["ps:", "ps：", "p.s.", "作者有话说", "作者的话", "作者感言", "题外话"]
        return headers.contains(where: { lowered.hasPrefix($0) })
    }

    static func splitSpeakableChunks(
        title: String,
        text: String,
        skipAuthorNotes: Bool? = nil
    ) -> [String] {
        var chunks: [String] = []
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty {
            chunks.append(cleanTitle)
        }
        let rawLines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        let shouldSkip = skipAuthorNotes ?? UserDefaults.standard.bool(forKey: Keys.skipAuthorNotes)
        if shouldSkip && rawLines.count > 1 {
            let tailThreshold = max(1, Int(Double(rawLines.count) * 0.70))
            var filtered: [String] = []
            filtered.reserveCapacity(rawLines.count)
            var inTrailingAuthorPS = false
            for (idx, line) in rawLines.enumerated() {
                if idx >= tailThreshold && isAuthorNoteSectionHeader(line) {
                    inTrailingAuthorPS = true
                    continue
                }
                if inTrailingAuthorPS && line.count <= 160 {
                    continue
                }
                if isSkippableAuthorNoteParagraph(line) {
                    continue
                }
                filtered.append(line)
            }
            chunks.append(contentsOf: filtered.isEmpty ? rawLines : filtered)
        } else {
            chunks.append(contentsOf: rawLines)
        }
        return chunks
    }

    static func utteranceRate(forMultiplier multiplier: Double) -> Double {
        let m = min(max(multiplier, 0.5), 2.0)
        let defaultRate = Double(AVSpeechUtteranceDefaultSpeechRate)
        let mapped: Double
        if m <= 1.0 {
            mapped = defaultRate * (0.4 + 0.6 * m)
        } else {
            mapped = defaultRate + (m - 1.0) * 0.30
        }
        return min(
            max(mapped, Double(AVSpeechUtteranceMinimumSpeechRate)),
            Double(AVSpeechUtteranceMaximumSpeechRate)
        )
    }

    func applyRateMultiplierChange(_ clamped: Double) {
        if isAudioStreamMode {
            if wantsPlayback {
                streamPlayer?.rate = Float(clamped)
            }
            updateNowPlayingInfo()
            return
        }

        // For remote synthesized clips (`AVAudioPlayer`), adjust playback rate live with zero stutter
        // and re-prefetch the upcoming segment at the new native rate.
        if let clip = audioPlayer {
            let relative = min(max(clamped / max(0.25, activeClipSynthesizedRate), 0.5), 2.0)
            clip.rate = Float(relative)
            cancelAllPrefetches()
            scheduleUpcomingPrefetches()
            updateNowPlayingInfo()
            return
        }

        if wantsPlayback {
            // Covers both active `AVSpeechSynthesizer` speech and in-flight remote TTS synthesis (`isSynthesizingAudio`).
            needsRestartForRateOnResume = false
            restartCurrentParagraph()
        } else if isPaused && isActive {
            needsRestartForRateOnResume = true
        }
    }

    // MARK: - Internal Multi-Engine Speech Pipeline

    func cancelAllPrefetches() {
        for task in inFlightPrefetches.values {
            task.cancel()
        }
        inFlightPrefetches.removeAll()
        preparedNextClip?.stop()
        preparedNextClip = nil
        preparedNextClipKey = nil
        chapterWarmupTask?.cancel()
        chapterWarmupTask = nil
    }

    func cancelActiveSpeechOutputs(cancelPrefetches: Bool = true) {
        listeningRecorder.suspend(at: environment.now())
        playbackEpoch &+= 1
        resumeTask?.cancel()
        resumeTask = nil
        synthesisTask?.cancel()
        synthesisTask = nil
        activeSynthesisKey = nil
        if cancelPrefetches {
            cancelAllPrefetches()
        }
        shadowingPauseTask?.cancel()
        shadowingPauseTask = nil
        TTSShadowingStore.shared.setWaitingForRepeatPause(false)
        synthesizer.stop()
        audioPlayer?.stop()
        audioPlayer = nil
        isPlaying = false
        isSynthesizingAudio = false
    }

    /// Resolves `engineConfig.snapshot` with any per-book narration voice override applied for `activeBook`.
    func effectiveEngineSnapshotForActiveBook() -> TTSEngineConfigSnapshot {
        var snap = engineConfig.snapshot
        if let profile = boundSettings?.bookProfile(for: activeBook?.id) {
            if let edge = profile.ttsEdgeVoiceID, !edge.isEmpty {
                snap.edgeVoiceID = edge
            }
            if let openAI = profile.ttsOpenAIVoice, !openAI.isEmpty {
                snap.openAIVoice = openAI
            }
            if let customID = profile.ttsCustomHTTPProfileID, !customID.isEmpty,
               let matched = engineConfig.savedCustomHTTPProfiles.first(where: { $0.id.uuidString == customID }) {
                snap.customHTTP = matched
            }
        }
        return snap
    }

    var effectiveSystemNarrationVoiceIdentifier: String {
        if let sys = boundSettings?.bookProfile(for: activeBook?.id)?.ttsSystemVoiceID, !sys.isEmpty {
            return sys
        }
        return selectedVoiceIdentifier
    }

    func speakParagraph(at index: Int) {
        guard paragraphs.indices.contains(index) else { return }
        currentParagraphIndex = index
        let text = paragraphs[index]
        currentExcerpt = text
        // Re-splitting on every paragraph is what keeps a voice change mid-chapter consistent.
        let snapshot = effectiveEngineSnapshotForActiveBook()
        if let bookID = activeBook?.id {
            AIAudioDramaScriptEngine.shared.applyAmbientCueIfEnabled(
                bookID: bookID,
                chapterIndex: currentChapterIndex,
                paragraphIndex: index
            )
        }
        if let segments = segments(ofParagraphAt: index, snapshot: snapshot) {
            currentSegments = segments
        } else {
            currentSegments = [TTSDialogueSegment(role: .narration, text: text)]
        }
        currentSegmentIndex = 0
        speakCurrentSegment()
    }

    /// Speaks `currentSegments[currentSegmentIndex]`. Paragraph progress moved in `speakParagraph`,
    /// so nothing here touches `currentParagraphIndex`/progress.
    func speakCurrentSegment() {
        guard currentSegments.indices.contains(currentSegmentIndex) else { return }
        cancelActiveSpeechOutputs(cancelPrefetches: false)
        let epoch = playbackEpoch
        let segment = currentSegments[currentSegmentIndex]
        let text = TTSPronunciationStore.shared.apply(to: segment.text, bookID: activeBook?.id)
        errorMessage = nil
        isPaused = !wantsPlayback || previewToken != nil
        guard wantsPlayback, previewToken == nil else { updateNowPlayingInfo(); return }

        let base = effectiveEngineSnapshotForActiveBook()
        if let book = activeBook {
            QingYueTTSRuntimePool.shared.activeReadBook = QingYueReadBookSnapshot(
                bookUrl: book.bookURL.isEmpty ? book.id.uuidString : book.bookURL,
                name: book.title,
                durChapterIndex: currentChapterIndex,
                chapterTitle: currentChapterTitle
            )
        }
        let snapshot = TTSMultiCharacterCastStore.shared.resolveVoiceSnapshot(
            for: segment,
            base: base,
            bookID: activeBook?.id,
            savedCustomProfiles: engineConfig.savedCustomHTTPProfiles
        )
        let emotionEnabled = TTSMultiCharacterCastStore.shared.isEnabled
            && TTSMultiCharacterCastStore.shared.isEmotionModulationEnabled
        let segmentRate = TTSDialogueSplitter.effectiveRate(
            baseRate: base.rate(for: segment.role, base: rateMultiplier),
            emotion: segment.emotion,
            emotionEnabled: emotionEnabled
        )
        let key = cacheKey(for: text, rate: segmentRate, config: snapshot)
        activeSynthesisKey = key
        let hasMemoryHit = (audioCache[key] != nil)
        isSynthesizingAudio = (snapshot.activeEngine != .system) && !hasMemoryHit
        updateNowPlayingInfo()

        if snapshot.activeEngine != .system {
            // Start / top up the rolling multi-segment lookahead immediately (including while the
            // current segment is synthesizing) and prune prefetches outside the active window.
            scheduleUpcomingPrefetches()
        }

        synthesisTask = Task { [weak self] in
            guard let self, await self.activateMainAudioSession(epoch: epoch) else { return }
            if snapshot.activeEngine == .system {
                self.speakWithSystemVoice(
                    text: text,
                    role: segment.role,
                    rate: segmentRate,
                    emotion: emotionEnabled ? segment.emotion : .neutral
                )
                return
            }
            do {
                let data: Data
                if let cached = self.audioCache[key] {
                    data = cached
                } else if let inFlight = self.inFlightPrefetches[key] {
                    // Join the already-in-flight prefetch so zero synthesis progress is discarded on paragraph advance.
                    if let prefetched = try? await inFlight.value {
                        data = prefetched
                    } else {
                        guard !Task.isCancelled, self.canOutput(epoch: epoch) else { return }
                        data = try await self.environment.synthesize(text, segmentRate, snapshot)
                    }
                } else if let diskCached = await TTSOfflineAudioCache.shared.loadAudioAsync(forKey: key) {
                    data = diskCached
                } else {
                    data = try await self.environment.synthesize(text, segmentRate, snapshot)
                }
                guard !Task.isCancelled, self.canOutput(epoch: epoch) else { return }
                if self.activeSynthesisKey == key { self.activeSynthesisKey = nil }
                self.storeInAudioCache(key: key, data: data)
                self.lastSynthesizedAudioData = data
                self.lastSynthesizedAudioText = text
                self.lastSynthesizedVoiceLabel = self.selectedVoiceDisplayName
                self.isSynthesizingAudio = false
                self.statusNotice = nil
                self.playSynthesizedAudio(
                    data,
                    cacheKey: key,
                    at: self.currentSegmentIndex,
                    snapshot: snapshot,
                    requestedRate: segmentRate
                )
            } catch {
                guard !Task.isCancelled, self.canOutput(epoch: epoch) else { return }
                if self.activeSynthesisKey == key { self.activeSynthesisKey = nil }
                self.isSynthesizingAudio = false
                if Self.isCancellation(error) {
                    self.wantsPlayback = false
                    self.suspendMainOutput()
                    self.flushListeningSession()
                } else if snapshot.autoFallbackToSystem {
                    self.statusNotice = "\(snapshot.activeEngine.shortName) 合成失败（\(error.localizedDescription)），已临时回退系统离线语音"
                    self.speakWithSystemVoice(
                        text: text,
                        role: segment.role,
                        rate: segmentRate,
                        emotion: emotionEnabled ? segment.emotion : .neutral
                    )
                } else {
                    self.failPlayback(error.localizedDescription)
                }
            }
        }
    }

    private static func isCancellation(_ error: any Error) -> Bool {
        let native = error as NSError
        return error is CancellationError || (native.domain == NSURLErrorDomain && native.code == NSURLErrorCancelled)
    }

    func makeSystemUtterance(
        text: String,
        role: TTSDialogueRole = .narration,
        rate: Double? = nil,
        emotion: TTSDialogueEmotionCue = .neutral
    ) -> AVSpeechUtterance {
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = Float(Self.utteranceRate(forMultiplier: rate ?? rateMultiplier))
        utterance.pitchMultiplier = emotion.pitchScale
        utterance.volume = emotion.volumeScale
        utterance.postUtteranceDelay = 0.12
        let identifier = role == .dialogue ? systemDialogueVoiceIdentifier : effectiveSystemNarrationVoiceIdentifier
        if TTSShadowingStore.shared.mode == .bilingualEcho {
            let langCode: String
            if role == .dialogue {
                switch ChapterBilingualStore.shared.targetLanguage {
                case .simplifiedChinese: langCode = "zh-CN"
                case .english: langCode = "en-US"
                case .japanese: langCode = "ja-JP"
                }
                utterance.preUtteranceDelay = 0.35
            } else {
                let hasCJK = text.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
                langCode = hasCJK ? "zh-CN" : "en-US"
            }
            utterance.voice = AVSpeechSynthesisVoice(language: langCode)
                ?? (identifier.isEmpty ? nil : AVSpeechSynthesisVoice(identifier: identifier))
        } else {
            utterance.voice = identifier.isEmpty ? nil : AVSpeechSynthesisVoice(identifier: identifier)
        }
        if utterance.voice == nil { utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN") }
        return utterance
    }

    /// The system voice a dialogue segment speaks with; empty falls back to the narration voice.
    private var systemDialogueVoiceIdentifier: String {
        let snapshot = effectiveEngineSnapshotForActiveBook()
        let narration = effectiveSystemNarrationVoiceIdentifier
        guard snapshot.canSplitVoices else { return narration }
        return snapshot.systemDialogueVoiceID.isEmpty ? narration : snapshot.systemDialogueVoiceID
    }

    private func speakWithSystemVoice(
        text: String,
        role: TTSDialogueRole = .narration,
        rate: Double? = nil,
        emotion: TTSDialogueEmotionCue = .neutral
    ) {
        let epoch = playbackEpoch
        guard canOutput(epoch: epoch) else { return }
        isSynthesizingAudio = false
        synthesizer.speak(makeSystemUtterance(text: text, role: role, rate: rate, emotion: emotion), onStart: { [weak self] in
            self?.markOutputStarted(epoch: epoch)
        }, onFinish: { [weak self] success in
            guard let self, self.canOutput(epoch: epoch) else { return }
            self.listeningRecorder.suspend(at: self.environment.now())
            self.isPlaying = false
            if success { self.handleCurrentSegmentFinished() }
            else { self.failPlayback("系统语音播放中断") }
        })
    }

    private func playSynthesizedAudio(
        _ data: Data,
        cacheKey: String,
        at segmentIndex: Int,
        snapshot: TTSEngineConfigSnapshot,
        requestedRate: Double
    ) {
        do {
            let player: any TTSAudioClip
            if preparedNextClipKey == cacheKey, let ready = preparedNextClip {
                player = ready
                preparedNextClip = nil
                preparedNextClipKey = nil
            } else {
                player = try environment.makeClip(data)
            }
            let serverBakedRate: Double
            if snapshot.activeEngine == .customHTTP {
                let urlLower = snapshot.customHTTP.urlTemplate.lowercased()
                let bodyLower = snapshot.customHTTP.bodyTemplate.lowercased()
                let usesSpeed = urlLower.contains("speakspeed")
                    || urlLower.contains("ratepercent")
                    || urlLower.contains("{{speed}}")
                    || bodyLower.contains("speakspeed")
                    || bodyLower.contains("ratepercent")
                    || bodyLower.contains("{{speed}}")
                serverBakedRate = usesSpeed ? requestedRate : 1.0
            } else {
                serverBakedRate = requestedRate
            }
            activeClipSynthesizedRate = max(0.25, serverBakedRate)
            let targetSegment = currentSegments.indices.contains(segmentIndex) ? currentSegments[segmentIndex] : nil
            let targetRole = targetSegment?.role ?? .narration
            let emotionEnabled = TTSMultiCharacterCastStore.shared.isEnabled
                && TTSMultiCharacterCastStore.shared.isEmotionModulationEnabled
            let targetEmotion = emotionEnabled ? (targetSegment?.emotion ?? .neutral) : .neutral
            let currentTargetRate = TTSDialogueSplitter.effectiveRate(
                baseRate: engineConfig.snapshot.rate(for: targetRole, base: rateMultiplier),
                emotion: targetEmotion,
                emotionEnabled: emotionEnabled
            )
            player.rate = Float(min(max(currentTargetRate / activeClipSynthesizedRate, 0.5), 2.0))
            player.volume = activeSleepFadeVolume * targetEmotion.volumeScale
            let epoch = playbackEpoch
            let clipID = ObjectIdentifier(player)
            player.onFinish = { [weak self] success in
                guard let self, self.canOutput(epoch: epoch), let current = self.audioPlayer,
                      ObjectIdentifier(current) == clipID else { return }
                self.listeningRecorder.suspend(at: self.environment.now())
                self.isPlaying = false
                if success { self.handleCurrentSegmentFinished() }
                else { self.failPlayback("音频播放失败") }
            }
            audioPlayer = player
            guard player.play() else { throw TTSSynthesisError.protocolError("音频无法开始播放") }
            markOutputStarted(epoch: epoch)
            scheduleUpcomingPrefetches()
            prepareNextClipIfWarm()
            scheduleMultiCharacterChapterWarmupIfNeeded()
        } catch {
            audioPlayer?.stop()
            audioPlayer = nil
            if snapshot.autoFallbackToSystem {
                statusNotice = "音频解码失败，已临时回退系统离线语音"
                let fallbackText = currentSegments.indices.contains(segmentIndex)
                    ? currentSegments[segmentIndex].text
                    : (paragraphs.indices.contains(currentParagraphIndex) ? paragraphs[currentParagraphIndex] : "")
                let fallbackRole = currentSegments.indices.contains(segmentIndex) ? currentSegments[segmentIndex].role : .narration
                speakWithSystemVoice(text: fallbackText, role: fallbackRole)
            } else {
                failPlayback("音频解码失败：\(error.localizedDescription)")
            }
        }
    }

    private struct PrefetchCandidate {
        let key: String
        let text: String
        let rate: Double
        let config: TTSEngineConfigSnapshot
    }

    private func upcomingPrefetchCandidates(limit: Int) -> [PrefetchCandidate] {
        guard limit > 0, isActive, !isPrivacyLocked else { return [] }
        let base = effectiveEngineSnapshotForActiveBook()
        let savedProfiles = engineConfig.savedCustomHTTPProfiles
        let knownCharacters: [String] = {
            guard TTSMultiCharacterCastStore.shared.isEnabled, let book = activeBook else { return [] }
            return TTSMultiCharacterCastStore.shared.resolvedKnownCharacters(
                for: book.id,
                bookTitle: book.title
            )
        }()
        var results: [PrefetchCandidate] = []
        results.reserveCapacity(limit)

        func appendCandidate(for segment: TTSDialogueSegment) {
            let voice = TTSMultiCharacterCastStore.shared.resolveVoiceSnapshot(
                for: segment,
                base: base,
                bookID: activeBook?.id,
                savedCustomProfiles: savedProfiles
            )
            guard voice.activeEngine != .system else { return }
            let emotionEnabled = TTSMultiCharacterCastStore.shared.isEnabled
                && TTSMultiCharacterCastStore.shared.isEmotionModulationEnabled
            let rate = TTSDialogueSplitter.effectiveRate(
                baseRate: base.rate(for: segment.role, base: rateMultiplier),
                emotion: segment.emotion,
                emotionEnabled: emotionEnabled
            )
            let spokenText = TTSPronunciationStore.shared.apply(to: segment.text, bookID: activeBook?.id)
            let key = cacheKey(for: spokenText, rate: rate, config: voice)
            results.append(PrefetchCandidate(key: key, text: spokenText, rate: rate, config: voice))
        }

        // 1. Remaining segments inside the current paragraph
        var segIdx = currentSegmentIndex + 1
        while results.count < limit && currentSegments.indices.contains(segIdx) {
            appendCandidate(for: currentSegments[segIdx])
            segIdx += 1
        }

        // 2. Upcoming paragraphs in the active chapter
        var paraIdx = currentParagraphIndex + 1
        while results.count < limit && paragraphs.indices.contains(paraIdx) {
            let paraSegments = segments(
                ofParagraphAt: paraIdx,
                snapshot: base,
                cachedKnownCharacters: knownCharacters
            ) ?? [TTSDialogueSegment(role: .narration, text: paragraphs[paraIdx])]
            for seg in paraSegments {
                guard results.count < limit else { break }
                appendCandidate(for: seg)
            }
            paraIdx += 1
        }
        return results
    }

    /// Pre-instantiates and prepares the immediately next segment's `TTSAudioClip` while the
    /// current clip is playing so segment handoffs skip audio decode/prepare latency (~60–150ms).
    private func prepareNextClipIfWarm() {
        guard isActive, wantsPlayback, !isPrivacyLocked, audioPlayer != nil else { return }
        guard let next = upcomingPrefetchCandidates(limit: 1).first else { return }
        guard preparedNextClipKey != next.key, let data = audioCache[next.key] else { return }
        preparedNextClip?.stop()
        if let clip = try? environment.makeClip(data) {
            clip.prepareToPlay()
            preparedNextClip = clip
            preparedNextClipKey = next.key
        } else {
            preparedNextClip = nil
            preparedNextClipKey = nil
        }
    }

    /// In multi-character theater mode on remote engines, gently warms remaining chapter segments
    /// into `TTSOfflineAudioCache` in a single low-priority background lane so the rest of the
    /// chapter plays straight from disk with zero network stutter.
    private func scheduleMultiCharacterChapterWarmupIfNeeded() {
        guard chapterWarmupTask == nil,
              TTSMultiCharacterCastStore.shared.isEnabled,
              isActive,
              wantsPlayback,
              !isPrivacyLocked,
              !isAudioStreamMode,
              let book = activeBook,
              paragraphs.count > currentParagraphIndex + 2 else {
            return
        }
        let base = effectiveEngineSnapshotForActiveBook()
        guard base.activeEngine != .system else { return }

        let bookID = book.id
        let bookTitle = book.title
        let chapterIdx = currentChapterIndex
        let startPara = currentParagraphIndex + 2
        let snapshotParagraphs = paragraphs
        let rate = rateMultiplier
        let savedProfiles = engineConfig.savedCustomHTTPProfiles
        let env = environment

        chapterWarmupTask = Task { @MainActor [weak self] in
            defer { self?.chapterWarmupTask = nil }
            let known = TTSMultiCharacterCastStore.shared.resolvedKnownCharacters(
                for: bookID,
                bookTitle: bookTitle
            )
            for pIdx in startPara..<snapshotParagraphs.count {
                guard let self,
                      !Task.isCancelled,
                      self.isActive,
                      self.wantsPlayback,
                      !self.isPrivacyLocked,
                      self.currentChapterIndex == chapterIdx,
                      self.activeBook?.id == bookID else {
                    break
                }
                let paraSegs = self.segments(
                    ofParagraphAt: pIdx,
                    snapshot: base,
                    cachedKnownCharacters: known
                ) ?? [TTSDialogueSegment(role: .narration, text: snapshotParagraphs[pIdx])]
                for seg in paraSegs {
                    guard !Task.isCancelled,
                          self.isActive,
                          self.wantsPlayback,
                          !self.isPrivacyLocked,
                          self.currentChapterIndex == chapterIdx,
                          self.activeBook?.id == bookID else {
                        return
                    }
                    let voice = TTSMultiCharacterCastStore.shared.resolveVoiceSnapshot(
                        for: seg,
                        base: base,
                        bookID: bookID,
                        savedCustomProfiles: savedProfiles
                    )
                    guard voice.activeEngine != .system else { continue }
                    let emotionEnabled = TTSMultiCharacterCastStore.shared.isEnabled
                        && TTSMultiCharacterCastStore.shared.isEmotionModulationEnabled
                    let segRate = TTSDialogueSplitter.effectiveRate(
                        baseRate: base.rate(for: seg.role, base: rate),
                        emotion: seg.emotion,
                        emotionEnabled: emotionEnabled
                    )
                    let spokenText = TTSPronunciationStore.shared.apply(to: seg.text, bookID: bookID)
                    let key = self.cacheKey(for: spokenText, rate: segRate, config: voice)
                    if self.audioCache[key] != nil
                        || self.inFlightPrefetches[key] != nil
                        || TTSOfflineAudioCache.shared.hasAudio(forKey: key) {
                        continue
                    }
                    // Yield politely whenever foreground rolling prefetch is busy so active playback always wins.
                    while self.inFlightPrefetches.count >= self.effectiveMaxConcurrentPrefetches {
                        try? await Task.sleep(for: .milliseconds(160))
                        guard !Task.isCancelled, self.isActive else { return }
                    }
                    if let data = try? await env.synthesize(spokenText, segRate, voice) {
                        await TTSOfflineAudioCache.shared.saveAudioAsync(data, forKey: key)
                    }
                    try? await Task.sleep(for: .milliseconds(120))
                }
            }
        }
    }

    /// Maintains a rolling lookahead synthesis window (up to `prefetchLookaheadCount` upcoming
    /// segments with bounded concurrency `effectiveMaxConcurrentPrefetches`) so advancing paragraphs hits
    /// warm memory cache or joins an already-in-flight synthesis task with zero stutter.
    func scheduleUpcomingPrefetches() {
        guard isActive, wantsPlayback, previewToken == nil, !isPrivacyLocked else { return }
        let candidates = upcomingPrefetchCandidates(limit: prefetchLookaheadCount)
        var allowedKeys = Set(candidates.map(\.key))
        let protectedActiveKey = activeSynthesisKey
        if let protectedActiveKey {
            allowedKeys.insert(protectedActiveKey)
        }

        // Cancel & prune any stale in-flight prefetches that fell outside the new lookahead window (e.g. after scrub/jump).
        for (key, task) in inFlightPrefetches where !allowedKeys.contains(key) {
            task.cancel()
            inFlightPrefetches.removeValue(forKey: key)
        }

        let currentChapter = currentChapterIndex
        let currentBookID = activeBook?.id
        let concurrencyLimit = effectiveMaxConcurrentPrefetches

        for candidate in candidates {
            guard inFlightPrefetches.count < concurrencyLimit else { break }
            let key = candidate.key
            guard key != protectedActiveKey,
                  audioCache[key] == nil,
                  inFlightPrefetches[key] == nil,
                  !TTSOfflineAudioCache.shared.hasAudio(forKey: key) else {
                continue
            }

            let env = environment
            let task = Task<Data, any Error> {
                try await env.synthesize(candidate.text, candidate.rate, candidate.config)
            }
            inFlightPrefetches[key] = task

            Task { @MainActor [weak self] in
                defer {
                    if let self, self.inFlightPrefetches[key] == task {
                        self.inFlightPrefetches.removeValue(forKey: key)
                        if self.isActive && self.wantsPlayback && !self.isPrivacyLocked
                            && self.currentChapterIndex == currentChapter
                            && self.activeBook?.id == currentBookID {
                            self.scheduleUpcomingPrefetches()
                        }
                    }
                }
                if let data = try? await task.value,
                   let self,
                   !Task.isCancelled,
                   self.isActive,
                   !self.isPrivacyLocked,
                   self.currentChapterIndex == currentChapter,
                   self.activeBook?.id == currentBookID {
                    self.storeInAudioCache(key: key, data: data)
                    self.prepareNextClipIfWarm()
                }
            }
        }
    }

    private func segments(
        ofParagraphAt index: Int,
        snapshot: TTSEngineConfigSnapshot,
        cachedKnownCharacters: [String]? = nil
    ) -> [TTSDialogueSegment]? {
        guard paragraphs.indices.contains(index) else { return nil }
        let text = paragraphs[index]
        if TTSShadowingStore.shared.mode == .bilingualEcho, let bookID = activeBook?.id {
            let bodyIdx = index - (currentChapterTitle.isEmpty ? 0 : 1)
            if bodyIdx >= 0 {
                let rawKeyText = currentRawChapterText.isEmpty
                    ? paragraphs.dropFirst(currentChapterTitle.isEmpty ? 0 : 1).joined(separator: "\n")
                    : currentRawChapterText
                let cached = ChapterBilingualStore.shared.cachedTranslationsIgnoringMode(for: bookID, chapterText: rawKeyText)
                let fallbackBody = paragraphs.dropFirst(currentChapterTitle.isEmpty ? 0 : 1).joined(separator: "\n")
                let translation = cached[bodyIdx]
                    ?? ChapterBilingualStore.shared.cachedTranslationsIgnoringMode(for: bookID, chapterText: fallbackBody)[bodyIdx]
                if cached.isEmpty, !ChapterBilingualStore.shared.isTranslating, !rawKeyText.isEmpty {
                    ChapterBilingualStore.shared.ensureTranslations(
                        for: bookID,
                        chapterText: rawKeyText,
                        forceWhenOff: true,
                        onUpdated: {}
                    )
                }
                let echoed = TTSShadowingPlanner.buildShadowingSegments(originalText: text, translation: translation, mode: .bilingualEcho)
                if echoed.count > 1 { return echoed }
            }
        }
        if TTSMultiCharacterCastStore.shared.isEnabled {
            if let bookID = activeBook?.id,
               let script = AIAudioDramaScriptEngine.shared.cachedScript(bookID: bookID, chapterIndex: currentChapterIndex),
               let scripted = script.segments(forParagraphIndex: index),
               !scripted.isEmpty {
                return scripted
            }
            let known = cachedKnownCharacters ?? (activeBook.map { book in
                TTSMultiCharacterCastStore.shared.resolvedKnownCharacters(
                    for: book.id,
                    bookTitle: book.title
                )
            } ?? [])
            if let segments = TTSDialogueSplitter.attributedSegments(in: text, knownCharacters: known) {
                return segments
            }
        }
        if snapshot.canSplitVoices, let segments = TTSDialogueSplitter.segments(in: text) { return segments }
        return [TTSDialogueSegment(role: .narration, text: text)]
    }

    static func cacheKey(
        for text: String,
        rate: Double,
        config: TTSEngineConfigSnapshot,
        systemVoiceID: String = ""
    ) -> String {
        let voiceSig: String
        switch config.activeEngine {
        case .system: voiceSig = systemVoiceID
        case .edgeTTS: voiceSig = config.edgeVoiceID
        case .openAICompat: voiceSig = "\(config.openAIBaseURL)|\(config.openAIModel)|\(config.openAIVoice)"
        case .customHTTP:
            if config.customHTTP.isQingYueHTMLScript {
                voiceSig = "\(config.customHTTP.effectiveSourceKey)|\(config.customHTTP.voiceName)"
            } else {
                voiceSig = "\(config.customHTTP.urlTemplate)|\(config.customHTTP.voiceName)"
            }
        }
        return "\(config.activeEngine.rawValue)|\(voiceSig)|\(String(format: "%.1f", rate))|\(text)"
    }

    private func cacheKey(for text: String, rate: Double, config: TTSEngineConfigSnapshot) -> String {
        Self.cacheKey(for: text, rate: rate, config: config, systemVoiceID: selectedVoiceIdentifier)
    }

    private func storeInAudioCache(key: String, data: Data) {
        if audioCache[key] == nil {
            audioCacheOrder.append(key)
        }
        audioCache[key] = data
        while audioCacheOrder.count > maxCachedClips {
            let evicted = audioCacheOrder.removeFirst()
            audioCache.removeValue(forKey: evicted)
        }
    }

    func restartCurrentParagraph() {
        guard isActive, paragraphs.indices.contains(currentParagraphIndex) else { return }
        speakParagraph(at: currentParagraphIndex)
    }
    private func handleCurrentSegmentFinished() {
        let nextSegment = currentSegmentIndex + 1
        if currentSegments.indices.contains(nextSegment) {
            currentSegmentIndex = nextSegment
            speakCurrentSegment()
        } else {
            handleCurrentParagraphFinished()
        }
    }

    private func handleCurrentParagraphFinished() {
        guard isActive, wantsPlayback, previewToken == nil else { return }
        let shadowing = TTSShadowingStore.shared
        if shadowing.shouldReplayParagraph(currentParagraphIndex) {
            let replayIdx = currentParagraphIndex
            if shadowing.mode == .pauseForRepeat {
                let pause = TTSShadowingPlanner.estimateRepeatPauseSeconds(
                    text: paragraphs[replayIdx],
                    rateMultiplier: rateMultiplier,
                    factor: shadowing.pauseFactor
                )
                let epoch = playbackEpoch
                shadowing.setWaitingForRepeatPause(true)
                shadowingPauseTask?.cancel()
                shadowingPauseTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
                    guard let self, !Task.isCancelled, self.canOutput(epoch: epoch) else { return }
                    TTSShadowingStore.shared.setWaitingForRepeatPause(false)
                    self.speakParagraph(at: replayIdx)
                }
            } else {
                speakParagraph(at: replayIdx)
            }
            return
        }
        let nextIndex = currentParagraphIndex + 1
        if paragraphs.indices.contains(nextIndex) {
            if shadowing.mode == .pauseForRepeat {
                let finishedText = paragraphs.indices.contains(currentParagraphIndex) ? paragraphs[currentParagraphIndex] : ""
                let pause = TTSShadowingPlanner.estimateRepeatPauseSeconds(
                    text: finishedText,
                    rateMultiplier: rateMultiplier,
                    factor: shadowing.pauseFactor
                )
                let epoch = playbackEpoch
                shadowing.setWaitingForRepeatPause(true)
                shadowingPauseTask?.cancel()
                shadowingPauseTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
                    guard let self, !Task.isCancelled, self.canOutput(epoch: epoch) else { return }
                    TTSShadowingStore.shared.setWaitingForRepeatPause(false)
                    self.speakParagraph(at: nextIndex)
                }
            } else {
                speakParagraph(at: nextIndex)
            }
        } else {
            if consumeChapterSleepTimerOnEnd() {
                stop()
                return
            }
            if !chapters.isEmpty && activeBook != nil {
                if currentChapterIndex + 1 < chapters.count {
                    jumpToChapter(at: currentChapterIndex + 1)
                } else {
                    wantsPlayback = false
                    isPlaying = false
                    isPaused = false
                    flushListeningSession()
                    updateNowPlayingInfo()
                    releaseAudioSessionIfIdle()
                }
            } else {
                wantsPlayback = false
                isPlaying = false
                flushListeningSession()
                updateNowPlayingInfo()
                releaseAudioSessionIfIdle()
                onChapterCompleted?()
            }
        }
    }

    // MARK: - Chapter Content Resolution

    func resolveChapterPlainText(
        book: Book,
        chapter: Chapter,
        modelContext: ModelContext?,
        apiConfigSnapshot: CustomAPISettingsSnapshot,
        requestEpoch: Int,
        requestPrivacyGeneration: UInt64
    ) async throws -> String {
        guard !Task.isCancelled, chapterLoadEpoch == requestEpoch,
              privacyGeneration == requestPrivacyGeneration, !isPrivacyLocked,
              activeBook?.id == book.id else { throw CancellationError() }
        if environment.loadChapterText == nil, let cached = chapter.cachedContent, !cached.isEmpty {
            return cached
        }

        let descriptor = BookDescriptor(book: book)
        let meta = ChapterMeta(
            index: chapter.index,
            title: chapter.title,
            url: chapter.url,
            byteOffset: chapter.byteOffset,
            byteLength: chapter.byteLength
        )

        let sourceType = book.sourceType
        let content: String
        if let loadChapterText = environment.loadChapterText {
            content = try await loadChapterText(book, chapter)
        } else {
            switch sourceType {
            case .localTXT:
                content = try await LocalTXTProvider().fetchContent(for: descriptor, chapter: meta)
            case .localEPUB:
                content = try await LocalEPUBProvider().fetchContent(for: descriptor, chapter: meta)
            case .localAudio:
                throw BookProviderError.parseError("本地音频文件请直接通过有声播放器收听")
            case .localPDF, .localCBZ:
                throw BookProviderError.parseError("该类型不支持文字朗读")
            case .customAPI:
                content = try await CustomAPIProvider(config: apiConfigSnapshot).fetchContent(for: descriptor, chapter: meta)
            case .legadoSource, .legadoAudio, .legadoManga, .legadoVideo:
                let sourceURL = book.sourceIdentifier
                let query = FetchDescriptor<BookSourceRecord>(
                    predicate: #Predicate { $0.sourceURL == sourceURL }
                )
                guard let record = try? modelContext?.fetch(query).first,
                      let source = record.parsedSource else {
                    throw BookProviderError.notConfigured("未找到该书对应的书源 3.0 配置")
                }
                let parsed = try await LegadoProvider(source: source).fetchStructuredContent(for: descriptor, chapter: meta)
                content = parsed.plainText
            }
        }

        // Providers can finish after cancellation. Validate the original request before
        // any SwiftData mutation, including a transient lock that has already unlocked.
        guard !Task.isCancelled, chapterLoadEpoch == requestEpoch,
              privacyGeneration == requestPrivacyGeneration, !isPrivacyLocked,
              activeBook?.id == book.id else { throw CancellationError() }
        switch sourceType {
        case .customAPI, .legadoSource, .legadoAudio, .legadoManga, .legadoVideo:
            chapter.cachedContent = content
            try? modelContext?.save()
        default:
            break
        }
        return content
    }

    /// Invalidates queued prefetches after TTS pronunciation rules change so upcoming lines use updated readings.
    func refreshForPronunciationRulesChange() {
        for (_, task) in inFlightPrefetches { task.cancel() }
        inFlightPrefetches.removeAll()
        preparedNextClip?.stop()
        preparedNextClip = nil
        preparedNextClipKey = nil
        chapterWarmupTask?.cancel()
        chapterWarmupTask = nil
        if isActive && wantsPlayback && !isPrivacyLocked {
            scheduleUpcomingPrefetches()
        }
    }

    func applyReplaceRules(to raw: String, bookTitle: String, modelContext: ModelContext?) -> String {
        guard let modelContext else { return raw }
        let descriptor = FetchDescriptor<ReplaceRule>(predicate: #Predicate { $0.isEnabled })
        guard let activeRules = try? modelContext.fetch(descriptor), !activeRules.isEmpty else {
            return raw
        }
        return ReplaceRuleEngine.apply(rules: activeRules.map(\.snapshot), to: raw, bookTitle: bookTitle)
    }
}
