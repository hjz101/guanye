import AVFoundation
import Foundation
import SwiftData

extension TTSPlayer {

    // MARK: - Recorded Audiobook Entry & Controls

    /// Starts real recorded audiobook playback for Legado `bookSourceType == 1` streams or local MP3/M4B files.
    func startAudioBook(
        book: Book,
        chapterIndex: Int? = nil,
        resumeSeconds: Double? = nil,
        preResolvedStream: LegadoProvider.ResolvedAudioStream? = nil,
        modelContext: ModelContext,
        settings: ReaderSettingsStore,
        apiConfig: CustomAPISettingsSnapshot
    ) {
        guard !isPrivacyLocked else { return }
        flushListeningSession()
        wantsPlayback = false
        finishPreview(result: .failure(CancellationError()), restorePlayback: false)
        chapterLoadEpoch &+= 1
        let loadEpoch = chapterLoadEpoch
        interruptedPlaybackEpoch = nil
        chapterLoadTask?.cancel()
        nextEpisodePrefetchTask?.cancel()
        cancelBatchCacheEpisodes()
        cancelActiveSpeechOutputs()
        teardownAudioStream()

        boundModelContext = modelContext
        boundSettings = settings
        boundAPIConfig = apiConfig

        book.migrateLegacyAudioProgressIfNeeded()
        activeBook = book
        currentBookTitle = book.title
        isAudioStreamMode = true
        paragraphs = []
        currentParagraphIndex = 0
        audioCurrentTime = 0
        audioDuration = 0
        isCurrentEpisodeCached = false
        errorMessage = nil
        statusNotice = nil
        isActive = true
        wantsPlayback = true
        isPaused = false
        isPlaying = false
        isLoadingChapter = false
        pausedAt = nil

        currentBookSkipIntro = defaults.integer(forKey: Keys.skipIntro(book.id))
        currentBookSkipOutro = defaults.integer(forKey: Keys.skipOutro(book.id))
        lastSeekAnchor = nil
        applyPerBookRateIfAvailable(for: book.id)
        cachedEpisodeIndices = AudioEpisodeCache.shared.cachedIndices(for: book.id)
        cachedArtworkBookID = nil
        cachedNowPlayingArtwork = nil
        audioNotesRevision = UUID()

        setupRemoteCommands()

        let sorted = book.sortedChapters
        chapters = sorted

        let targetIdx = chapterIndex ?? book.currentChapterIndex
        let startSec = resumeSeconds ?? (chapterIndex == nil ? Double(max(0, book.audioResumeSeconds)) : 0)

        if sorted.isEmpty && book.sourceType == .legadoAudio {
            isLoadingChapter = true
            currentChapterTitle = "正在拉取剧集目录..."
            currentExcerpt = "正在连接有声书源..."
            chapterLoadTask = Task { [weak self] in
                guard let self else { return }
                do {
                    let sourceURL = book.sourceIdentifier
                    let query = FetchDescriptor<BookSourceRecord>(predicate: #Predicate { $0.sourceURL == sourceURL })
                    guard let record = try? modelContext.fetch(query).first,
                          let source = record.parsedSource else {
                        throw BookProviderError.notConfigured("未找到对应的有声书源配置")
                    }
                    let fetched = try await LegadoProvider(source: source).fetchChapters(for: BookDescriptor(book: book))
                    guard !Task.isCancelled, self.chapterLoadEpoch == loadEpoch, self.activeBook?.id == book.id else { return }
                    guard !fetched.isEmpty else {
                        throw BookProviderError.parseError("该有声书暂无可播放剧集")
                    }
                    var created: [Chapter] = []
                    created.reserveCapacity(fetched.count)
                    for meta in fetched {
                        let ch = Chapter(
                            index: meta.index,
                            title: meta.title,
                            url: meta.url,
                            byteOffset: meta.byteOffset,
                            byteLength: meta.byteLength,
                            book: book
                        )
                        modelContext.insert(ch)
                        created.append(ch)
                    }
                    book.totalChapters = created.count
                    try? modelContext.save()
                    self.chapters = created
                    let safeIdx = min(max(0, targetIdx), created.count - 1)
                    self.loadAndPlayAudioChapter(at: safeIdx, resumeSeconds: startSec)
                } catch {
                    guard !Task.isCancelled, self.chapterLoadEpoch == loadEpoch, self.activeBook?.id == book.id else { return }
                    self.isLoadingChapter = false
                    self.wantsPlayback = false
                    self.isPaused = true
                    self.errorMessage = "剧集目录加载失败：\(error.localizedDescription)"
                }
            }
            return
        }

        guard !sorted.isEmpty else {
            wantsPlayback = false
            isPaused = true
            errorMessage = "该有声书暂无可播放章节"
            return
        }

        let safeIdx = min(max(0, targetIdx), sorted.count - 1)
        loadAndPlayAudioChapter(at: safeIdx, resumeSeconds: startSec, preResolvedStream: preResolvedStream)
    }

    func seekAudio(to seconds: Double, recordUndo: Bool = true) {
        guard isAudioStreamMode, let sp = streamPlayer else { return }
        let upper = audioDuration > 0 ? audioDuration : max(seconds, 0)
        let clamped = min(max(0, seconds), upper)
        if recordUndo && abs(clamped - audioCurrentTime) >= 5.0 {
            lastSeekAnchor = TTSSeekUndoAnchor(
                chapterIndex: currentChapterIndex,
                seconds: audioCurrentTime,
                paragraphIndex: currentParagraphIndex,
                isAudioStream: true
            )
        }
        let absoluteTarget = currentChapterBaseOffset + clamped
        audioCurrentTime = clamped
        sp.seek(to: CMTime(seconds: absoluteTarget, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        persistAudioProgress(force: true)
        updateNowPlayingInfo()
    }

    func skipAudio(by deltaSeconds: Double) {
        guard isAudioStreamMode else { return }
        seekAudio(to: audioCurrentTime + deltaSeconds)
    }

    // MARK: - AVPlayer Real Audio Stream Pipeline

    func loadAndPlayAudioChapter(
        at targetIndex: Int,
        resumeSeconds: Double,
        preResolvedStream: LegadoProvider.ResolvedAudioStream? = nil
    ) {
        guard !isPrivacyLocked, let book = activeBook, chapters.indices.contains(targetIndex) else { return }

        chapterLoadTask?.cancel()
        chapterLoadEpoch &+= 1
        let loadEpoch = chapterLoadEpoch
        finishPreview(result: .failure(CancellationError()), restorePlayback: false)
        teardownAudioStream()
        cancelActiveSpeechOutputs()
        let outputEpoch = playbackEpoch
        isPreparingStream = true

        let chapter = chapters[targetIndex]
        let effectiveStartSec: Double = {
            if resumeSeconds > 0 { return resumeSeconds }
            return Double(currentBookSkipIntro)
        }()

        currentChapterIndex = targetIndex
        currentChapterTitle = chapter.title
        cachedAudioFile = (book.sourceType == .legadoAudio)
            ? AudioEpisodeCache.shared.playbackFile(bookID: book.id, chapterIndex: chapter.index)
            : nil
        let localCachedURL = cachedAudioFile?.url
        isCurrentEpisodeCached = (book.sourceType == .localAudio || localCachedURL != nil)
        currentExcerpt = isCurrentEpisodeCached ? "正在加载已缓存音频..." : "正在解析音频流..."
        isLoadingChapter = true
        isPlaying = false
        isPaused = !wantsPlayback
        errorMessage = nil
        audioCurrentTime = max(0, effectiveStartSec)
        // 分段声明的时长（byteLength）独立保存，避免整段 asset 时长在上面覆盖分段时长。
        currentChapterDeclaredSeconds = (book.sourceType == .localAudio && chapter.byteLength > 0)
            ? Double(chapter.byteLength) : 0
        audioDuration = chapter.byteLength > 0 ? Double(chapter.byteLength) : 0
        currentChapterBaseOffset = book.sourceType == .localAudio ? Double(max(0, chapter.byteOffset)) : 0
        // byteOffset == 0 也可能是「从 0 开始但有明确结束边界」的分段，此时还无法与整文件区分，
        // 交给 handleStreamStatusChange 拿到真实 asset 时长后补齐终点。
        currentChapterEndOffset = (book.sourceType == .localAudio && chapter.byteOffset > 0 && chapter.byteLength > 0)
            ? Double(chapter.byteOffset) + Double(chapter.byteLength)
            : nil
        lastPersistedAudioSecond = -1

        book.currentChapterIndex = targetIndex
        book.audioResumeSeconds = Int(max(0, effectiveStartSec))
        book.lastReadAt = .now
        try? boundModelContext?.save()

        let modelContext = boundModelContext
        let descriptor = BookDescriptor(book: book)
        let meta = ChapterMeta(
            index: chapter.index,
            title: chapter.title,
            url: chapter.url,
            byteOffset: chapter.byteOffset,
            byteLength: chapter.byteLength
        )

        chapterLoadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let asset: AVURLAsset
                switch book.sourceType {
                case .localAudio:
                    let fileURL = LocalAudioProvider.audioFileURL(for: book.id, relativePath: chapter.url)
                    guard FileManager.default.fileExists(atPath: fileURL.path) else {
                        throw BookProviderError.fileNotFound(chapter.url)
                    }
                    asset = AVURLAsset(url: fileURL)

                case .legadoAudio, .legadoSource, .legadoManga, .legadoVideo:
                    if let cachedURL = localCachedURL {
                        asset = AVURLAsset(url: cachedURL)
                    } else if let preResolvedStream {
                        asset = AVURLAsset(
                            url: preResolvedStream.url,
                            options: ["AVURLAssetHTTPHeaderFieldsKey": preResolvedStream.headers]
                        )
                    } else {
                        let sourceURL = book.sourceIdentifier
                        let query = FetchDescriptor<BookSourceRecord>(predicate: #Predicate { $0.sourceURL == sourceURL })
                        guard let record = try? modelContext?.fetch(query).first,
                              let source = record.parsedSource else {
                            throw BookProviderError.notConfigured("未找到对应的有声书源配置")
                        }
                        let resolved = try await LegadoProvider(source: source).fetchAudioStream(for: descriptor, chapter: meta)
                        guard !Task.isCancelled, self.chapterLoadEpoch == loadEpoch, self.activeBook?.id == book.id else { return }
                        AppDiagnosticLog.shared.debug(.audio, "音频流解析成功 ep=\(meta.index) host=\(resolved.url.host ?? "unknown")")
                        asset = AVURLAsset(
                            url: resolved.url,
                            options: ["AVURLAssetHTTPHeaderFieldsKey": resolved.headers]
                        )
                    }

                default:
                    throw BookProviderError.notConfigured("当前书籍不是有声书")
                }

                guard !Task.isCancelled, self.chapterLoadEpoch == loadEpoch, self.activeBook?.id == book.id else { return }

                let item = AVPlayerItem(asset: asset)
                item.audioTimePitchAlgorithm = .timeDomain
                self.lastSmartSpeedRampUptime = 0
                item.audioMix = await AudioVoiceBoostProcessor.buildAudioMix(
                    for: asset,
                    preset: self.audioTonePreset,
                    smartSpeedMeter: { [weak self] dbFS, frameDuration in
                        guard AudiobookSkipAndSpeedStore.isSmartSpeedActiveFlag else { return }
                        Task { @MainActor [weak self] in
                            guard let self,
                                  self.isAudioStreamMode,
                                  self.isPlaying,
                                  !self.isPaused,
                                  let activeStream = self.streamPlayer else { return }
                            let baseRate = Float(self.rateMultiplier)
                            let targetRate = AudiobookSkipAndSpeedStore.shared.evaluateMeter(
                                levelDBFS: dbFS,
                                frameDuration: frameDuration,
                                baseRate: baseRate
                            )
                            let currentRate = activeStream.rate
                            guard abs(currentRate - targetRate) > 0.03 else { return }
                            let nowUptime = ProcessInfo.processInfo.systemUptime
                            if targetRate <= baseRate + 0.01 {
                                // Speech resumed: snap back immediately to baseRate to never clip syllables.
                                activeStream.rate = baseRate
                                self.lastSmartSpeedRampUptime = nowUptime
                            } else if (nowUptime - self.lastSmartSpeedRampUptime) >= 0.16 {
                                // Ramp up gradually in <= 0.25x steps to prevent audible pitch/click artifacts.
                                let nextRate = min(targetRate, currentRate + 0.25)
                                activeStream.rate = nextRate
                                self.lastSmartSpeedRampUptime = nowUptime
                            }
                        }
                    }
                )
                guard !Task.isCancelled, self.chapterLoadEpoch == loadEpoch, self.activeBook?.id == book.id else { return }

                let sp = self.environment.makeStream(item)
                sp.automaticallyWaitsToMinimizeStalling = true
                self.streamPlayer = sp

                self.streamStatusObservation = Self.observePlayerItemStatus(item: item, player: self)
                self.streamPlaybackObservation = Self.observeStreamPlayback(on: sp, player: self)
                self.streamEndObserver = Self.observePlayerItemDidPlayToEnd(item: item, player: self)
                self.streamTimeObserver = Self.observePeriodicTime(on: sp, player: self)

                // Respect skip-intro with short-episode protection (10s safety margin)
                let safeIntroStart: Double = resumeSeconds > 0
                    ? max(0, resumeSeconds)
                    : AudioSmartSpeedAnalyzer.safeSkipIntro(
                        configuredSeconds: self.currentBookSkipIntro,
                        episodeDuration: self.audioDuration
                    )
                let initialAbsolute = self.currentChapterBaseOffset + safeIntroStart
                if initialAbsolute > 0.5 {
                    await sp.seek(to: CMTime(seconds: initialAbsolute, preferredTimescale: 600))
                    if resumeSeconds <= 0 && safeIntroStart > 0.5 {
                        self.statusNotice = "已跳过片头 \(Int(safeIntroStart.rounded())) 秒"
                    }
                }

                guard !Task.isCancelled, self.chapterLoadEpoch == loadEpoch, self.streamPlayer === sp else { return }
                self.isPreparingStream = false
                if self.wantsPlayback && self.previewToken == nil {
                    guard await self.activateMainAudioSession(epoch: outputEpoch), self.streamPlayer === sp else { return }
                    sp.playImmediately(atRate: Float(self.rateMultiplier))
                } else {
                    self.isPaused = true
                }
                if self.isCurrentEpisodeCached {
                    self.isLoadingChapter = false
                }
                self.currentExcerpt = chapter.title
                self.updateNowPlayingInfo()

                // Quietly load optional `ruleContent.subContent` (LRC lyrics/transcript) without blocking playback
                if book.sourceType.isLegadoBacked {
                    self.scheduleAudioSubtitlesFetch(for: book, descriptor: descriptor, chapter: meta, epoch: loadEpoch)
                }

                // Quietly pre-cache the next episode in the background for online audiobooks
                if book.sourceType == .legadoAudio {
                    self.scheduleNextEpisodePrefetch(for: book, afterIndex: targetIndex)
                }
            } catch {
                guard !Task.isCancelled, self.chapterLoadEpoch == loadEpoch, self.activeBook?.id == book.id else { return }
                self.isPreparingStream = false
                self.cachedAudioFile = nil
                self.isLoadingChapter = false
                self.isPlaying = false
                self.currentExcerpt = "音频加载失败"
                self.failPlayback("音频加载失败：\(error.localizedDescription)")
            }
        }
    }

    private func handleAudioEpisodeFinished() {
        guard isAudioStreamMode, wantsPlayback, previewToken == nil else { return }
        listeningRecorder.suspend(at: environment.now())
        if consumeChapterSleepTimerOnEnd() {
            stop()
            return
        }
        if canGoNextChapter {
            loadAndPlayAudioChapter(at: currentChapterIndex + 1, resumeSeconds: 0)
        } else {
            // 先停掉真实输出再写完成状态；否则界面已结束、声音仍在播。
            // 这里用与手动暂停相同的收口，不 teardown，避免在周期观察者回调里摘掉观察者。
            suspendMainOutput()
            wantsPlayback = false
            audioCurrentTime = audioDuration
            persistAudioProgress(force: true)
            flushListeningSession()
            updateNowPlayingInfo()
            releaseAudioSessionIfIdle()
        }
    }

    func persistAudioProgress(force: Bool) {
        guard let book = activeBook else { return }
        let sec = Int(max(0, audioCurrentTime))
        let interval = force ? 0 : 30
        if !force && abs(sec - lastPersistedAudioSecond) < interval && book.currentChapterIndex == currentChapterIndex {
            return
        }
        let chapterChanged = book.currentChapterIndex != currentChapterIndex
        lastPersistedAudioSecond = sec
        book.currentChapterIndex = currentChapterIndex
        book.audioResumeSeconds = sec
        if force || chapterChanged || Date().timeIntervalSince(book.lastReadAt) >= 60 {
            book.lastReadAt = .now
        }
        try? boundModelContext?.save()
    }

    func teardownAudioStream() {
        listeningRecorder.suspend(at: environment.now())
        isPreparingStream = false
        if let obs = streamTimeObserver, let sp = streamPlayer {
            sp.removeTimeObserver(obs)
        }
        streamTimeObserver = nil
        if let endObs = streamEndObserver {
            NotificationCenter.default.removeObserver(endObs)
        }
        streamEndObserver = nil
        streamStatusObservation?.invalidate()
        streamStatusObservation = nil
        streamPlaybackObservation?.invalidate()
        streamPlaybackObservation = nil
        AudiobookSkipAndSpeedStore.shared.resetLiveState(baseRate: Float(rateMultiplier))
        streamPlayer?.pause()
        streamPlayer?.replaceCurrentItem(with: nil)
        streamPlayer = nil
        subtitleLoadTask?.cancel()
        subtitleLoadTask = nil
        audioSubtitleTimings = []
        cachedAudioFile = nil
        currentChapterBaseOffset = 0
        currentChapterDeclaredSeconds = 0
        currentChapterEndOffset = nil
    }

    // MARK: - Voice Boost, Episode Offline Caching & Timestamped Audio Notes

    func refreshCachedEpisodeIndices() {
        guard let book = activeBook, book.sourceType == .legadoAudio else { return }
        cachedEpisodeIndices = AudioEpisodeCache.shared.cachedIndices(for: book.id)
        if chapters.indices.contains(currentChapterIndex) {
            isCurrentEpisodeCached = cachedEpisodeIndices.contains(chapters[currentChapterIndex].index)
        }
    }

    func applyVoiceBoostToActiveStream() {
        guard let item = streamPlayer?.currentItem else { return }
        let preset = audioTonePreset
        if preset == .standard {
            item.audioMix = nil
            return
        }
        let asset = item.asset
        Task { [weak self, weak item] in
            let mix = await AudioVoiceBoostProcessor.buildAudioMix(for: asset, preset: preset)
            guard let self, self.audioTonePreset == preset, let item, self.streamPlayer?.currentItem === item else { return }
            item.audioMix = mix
        }
    }

    private func scheduleNextEpisodePrefetch(for book: Book, afterIndex index: Int) {
        nextEpisodePrefetchTask?.cancel()
        let configured = defaults.object(forKey: "reader.chapterPreloadCount") as? Int
            ?? ReaderSettingsStore.defaultChapterPreloadCount
        // Honor user's Chapter Cache setting (0 disables prefetch; cap audio background download to 3 episodes)
        let prefetchCount = min(3, ReaderSettingsStore.clampedChapterPreloadCount(configured))
        guard prefetchCount > 0 else { return }

        let targetIndices = ReaderViewModel.preloadTargetIndices(
            around: index,
            chapterCount: chapters.count,
            preloadCount: prefetchCount
        )
        let pendingMetas: [ChapterMeta] = targetIndices.compactMap { idx in
            let ch = chapters[idx]
            guard AudioEpisodeCache.shared.cachedFileURL(bookID: book.id, chapterIndex: ch.index) == nil else {
                return nil
            }
            return ChapterMeta(
                index: ch.index,
                title: ch.title,
                url: ch.url,
                byteOffset: ch.byteOffset,
                byteLength: ch.byteLength
            )
        }
        guard !pendingMetas.isEmpty else {
            refreshCachedEpisodeIndices()
            return
        }

        let sourceURL = book.sourceIdentifier
        let query = FetchDescriptor<BookSourceRecord>(predicate: #Predicate { $0.sourceURL == sourceURL })
        guard let source = (try? boundModelContext?.fetch(query).first)?.parsedSource else { return }

        let bookID = book.id
        let descriptor = BookDescriptor(book: book)

        nextEpisodePrefetchTask = Task { [weak self] in
            let provider = LegadoProvider(source: source)
            for meta in pendingMetas {
                if Task.isCancelled { return }
                do {
                    let resolved = try await provider.fetchAudioStream(for: descriptor, chapter: meta)
                    if Task.isCancelled { return }
                    if let savedURL = try await AudioEpisodeCache.shared.downloadEpisode(
                        bookID: bookID,
                        chapterIndex: meta.index,
                        stream: resolved,
                        sourceBaseURL: source.bookSourceUrl
                    ), savedURL.isFileURL {
                        guard self?.activeBook?.id == bookID, !Task.isCancelled else { return }
                        self?.refreshCachedEpisodeIndices()
                    }
                } catch {
                    // Silent background prefetch failure
                }
            }
        }
    }

    func startBatchCacheEpisodes(limit: Int?) {
        cancelBatchCacheEpisodes()
        guard let book = activeBook, book.sourceType == .legadoAudio, !chapters.isEmpty else { return }

        let sourceURL = book.sourceIdentifier
        let query = FetchDescriptor<BookSourceRecord>(predicate: #Predicate { $0.sourceURL == sourceURL })
        guard let source = (try? boundModelContext?.fetch(query).first)?.parsedSource else {
            statusNotice = "未找到对应的有声书源配置"
            return
        }

        let start = max(0, currentChapterIndex)
        let end = limit.map { min(chapters.count, start + $0) } ?? chapters.count
        let pending: [ChapterMeta] = (start..<end).compactMap { idx in
            let ch = chapters[idx]
            guard AudioEpisodeCache.shared.cachedFileURL(bookID: book.id, chapterIndex: ch.index) == nil else {
                return nil
            }
            return ChapterMeta(index: ch.index, title: ch.title, url: ch.url, byteOffset: ch.byteOffset, byteLength: ch.byteLength)
        }
        guard !pending.isEmpty else {
            statusNotice = "所选剧集均已离线缓存"
            return
        }

        let bookID = book.id
        let descriptor = BookDescriptor(book: book)
        isCachingEpisodes = true
        episodeCacheCompleted = 0
        episodeCacheTotal = pending.count

        batchEpisodeCacheTask = Task { [weak self] in
            guard let self else { return }
            defer { self.isCachingEpisodes = false }
            let provider = LegadoProvider(source: source)
            for meta in pending {
                if Task.isCancelled { break }
                let downloadID = OfflineDownloadManager.shared.beginMirrored(
                    kind: .audioEpisode, bookID: bookID, bookTitle: book.title, title: meta.title,
                    retryRunner: { _ in
                        guard let stream = try? await provider.fetchAudioStream(for: descriptor, chapter: meta),
                              let saved = try await AudioEpisodeCache.shared.downloadEpisode(
                                  bookID: bookID,
                                  chapterIndex: meta.index,
                                  stream: stream,
                                  sourceBaseURL: source.bookSourceUrl
                              ), saved.isFileURL else {
                            throw NSError(domain: "OfflineDownload", code: -1, userInfo: [NSLocalizedDescriptionKey: "有声剧集下载失败"])
                        }
                        return Int64((try saved.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                    }
                )
                var downloadedBytes: Int64 = 0
                var failure: String?
                if let stream = try? await provider.fetchAudioStream(for: descriptor, chapter: meta),
                   let saved = try? await AudioEpisodeCache.shared.downloadEpisode(
                       bookID: bookID,
                       chapterIndex: meta.index,
                       stream: stream,
                       sourceBaseURL: source.bookSourceUrl
                   ), saved.isFileURL {
                    downloadedBytes = (try? saved.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                    if self.activeBook?.id == bookID { self.refreshCachedEpisodeIndices() }
                } else {
                    failure = "有声剧集下载失败"
                }
                OfflineDownloadManager.shared.finishMirrored(id: downloadID, bytes: downloadedBytes, error: failure)
                self.episodeCacheCompleted += 1
            }
        }
    }

    func cancelBatchCacheEpisodes() {
        batchEpisodeCacheTask?.cancel()
        batchEpisodeCacheTask = nil
        isCachingEpisodes = false
    }

    func addAudioNote(noteText: String) {
        guard let book = activeBook, let modelContext = boundModelContext else { return }
        let trimmed = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
        let stamp = isAudioStreamMode ? formattedAudioCurrentTime : "第 \(currentParagraphIndex + 1) 段"
        let excerpt = trimmed.isEmpty ? "声音标记 · \(stamp)" : trimmed
        let offsetValue = isAudioStreamMode ? Int(max(0, audioCurrentTime)) : currentParagraphIndex
        let bookmark = Bookmark(
            chapterIndex: currentChapterIndex,
            chapterTitle: currentChapterTitle,
            charOffset: offsetValue,
            excerpt: excerpt,
            book: book,
            positionKind: isAudioStreamMode ? .audioSeconds : .ttsParagraph
        )
        modelContext.insert(bookmark)
        try? modelContext.save()
        audioNotesRevision = UUID()
        statusNotice = "已标记声音笔记（\(stamp)）"
    }

    func deleteAudioNote(_ note: Bookmark) {
        guard let modelContext = boundModelContext else { return }
        modelContext.delete(note)
        try? modelContext.save()
        audioNotesRevision = UUID()
    }

    func jumpToAudioNote(_ note: Bookmark) {
        guard let book = activeBook, chapters.indices.contains(note.chapterIndex) else { return }
        if note.positionKind == .textUTF16 || (book.sourceType == .localTXT && note.positionKind == nil) {
            statusNotice = "该标记的位置含义尚未确认为朗读段落，请先在修复目录中确认。"
            return
        }
        if !book.isAudioBook && note.positionKind == .audioSeconds { return }
        if book.isAudioBook && note.positionKind == .ttsParagraph { return }
        if isAudioStreamMode || book.isAudioBook {
            if note.chapterIndex == currentChapterIndex && streamPlayer != nil {
                seekAudio(to: Double(max(0, note.charOffset)))
            } else {
                loadAndPlayAudioChapter(at: note.chapterIndex, resumeSeconds: Double(max(0, note.charOffset)))
            }
        } else {
            if note.chapterIndex == currentChapterIndex {
                jumpToParagraph(note.charOffset)
            } else {
                jumpToChapter(at: note.chapterIndex, paragraphIndex: note.charOffset)
            }
        }
    }

    // MARK: - Nonisolated Stream Callback Bridges (Swift 6 Safe)
    // ObjC/MediaPlayer/AVFoundation callbacks may execute on background XPC or audio threads;
    // creating closures inside `nonisolated static` helpers prevents Swift 6 from injecting
    // `@MainActor` executor assertions (`_dispatch_assert_queue_fail`) on callback entry.

    private nonisolated static func observeStreamPlayback(on stream: AVPlayer, player: TTSPlayer) -> NSKeyValueObservation {
        let streamID = ObjectIdentifier(stream)
        return stream.observe(\.timeControlStatus, options: [.new]) { [weak player] observed, _ in
            let status = observed.timeControlStatus
            Task { @MainActor [weak player] in
                guard let player, let current = player.streamPlayer,
                      ObjectIdentifier(current) == streamID, current.timeControlStatus == status else { return }
                if status == .playing {
                    player.markOutputStarted(epoch: player.playbackEpoch)
                } else {
                    player.isPlaying = false
                    player.listeningRecorder.suspend(at: player.environment.now())
                    player.updateNowPlayingInfo()
                }
            }
        }
    }

    private nonisolated static func observePlayerItemStatus(
        item: AVPlayerItem,
        player: TTSPlayer
    ) -> NSKeyValueObservation {
        item.observe(\.status, options: [.initial, .new]) { [weak player] observedItem, _ in
            let status = observedItem.status
            let durationSec = CMTimeGetSeconds(observedItem.duration)
            let errDesc = observedItem.error?.localizedDescription
            let itemID = ObjectIdentifier(observedItem)
            Task { @MainActor [weak player] in
                player?.handleStreamStatusChange(
                    itemID: itemID,
                    status: status,
                    durationSeconds: durationSec,
                    errorDescription: errDesc
                )
            }
        }
    }

    private func handleStreamStatusChange(
        itemID: ObjectIdentifier,
        status: AVPlayerItem.Status,
        durationSeconds: Double,
        errorDescription: String?
    ) {
        guard let currentItem = streamPlayer?.currentItem, ObjectIdentifier(currentItem) == itemID else { return }
        switch status {
        case .readyToPlay:
            if currentChapterEndOffset == nil, durationSeconds.isFinite, durationSeconds > 0 {
                if currentChapterDeclaredSeconds > 0, durationSeconds > currentChapterDeclaredSeconds + 1 {
                    // byteLength 明显短于整段 asset：这是从 0 开始的分段，而非整文件播放。
                    currentChapterEndOffset = currentChapterBaseOffset + currentChapterDeclaredSeconds
                } else {
                    audioDuration = max(0, durationSeconds - currentChapterBaseOffset)
                }
            }
            isLoadingChapter = false
            let cacheTag = isCurrentEpisodeCached ? " · 已缓存" : ""
            currentExcerpt = "\(currentChapterTitle) · \(formattedAudioDuration)\(cacheTag)"
            updateNowPlayingInfo()
        case .failed:
            isLoadingChapter = false
            failPlayback("音频播放失败：\(errorDescription ?? "无法解码该音频流")")
        default:
            break
        }
    }

    private nonisolated static func observePlayerItemDidPlayToEnd(
        item: AVPlayerItem,
        player: TTSPlayer
    ) -> NSObjectProtocol {
        let itemID = ObjectIdentifier(item)
        return NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak player] _ in
            Task { @MainActor [weak player] in
                guard let player, let current = player.streamPlayer?.currentItem,
                      ObjectIdentifier(current) == itemID else { return }
                player.handleAudioEpisodeFinished()
            }
        }
    }

    private nonisolated static func observePeriodicTime(
        on avPlayer: AVPlayer,
        player: TTSPlayer
    ) -> Any {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        let playerID = ObjectIdentifier(avPlayer)
        return avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak player] time in
            let rawSec = CMTimeGetSeconds(time)
            guard rawSec.isFinite else { return }
            Task { @MainActor [weak player] in
                guard let player, let current = player.streamPlayer, ObjectIdentifier(current) == playerID else { return }
                player.handleStreamTimeTick(rawSeconds: rawSec)
            }
        }
    }

    private func handleStreamTimeTick(rawSeconds rawSec: Double) {
        guard isAudioStreamMode else { return }

        if wantsPlayback, isPlaying, let endSec = currentChapterEndOffset, rawSec >= endSec - 0.15 {
            handleAudioEpisodeFinished()
            return
        }

        let relativeSec = max(0, rawSec - currentChapterBaseOffset)
        audioCurrentTime = relativeSec

        if audioDuration <= 0, let dur = streamPlayer?.currentItem?.duration {
            let dSec = CMTimeGetSeconds(dur)
            if dSec.isFinite && dSec > 0 {
                audioDuration = max(0, dSec - currentChapterBaseOffset)
            }
        }

        // Skip Outro: advance cleanly before episode end when episode is long enough
        if wantsPlayback, isPlaying,
           AudioSmartSpeedAnalyzer.shouldTriggerSkipOutro(
            currentTime: relativeSec,
            episodeDuration: audioDuration,
            skipIntro: currentBookSkipIntro,
            skipOutro: currentBookSkipOutro
           ) {
            handleAudioEpisodeFinished()
            return
        }

        // Sync timed LRC subtitle highlight in `AudiobookPlayerView` transcript stage
        if !audioSubtitleTimings.isEmpty, audioSubtitleTimings.count == paragraphs.count {
            var matched = -1
            for i in audioSubtitleTimings.indices {
                let t = audioSubtitleTimings[i]
                if t >= 0 && t <= relativeSec + 0.15 {
                    matched = i
                } else if t > relativeSec + 0.15 {
                    break
                }
            }
            if matched >= 0, matched != currentParagraphIndex {
                currentParagraphIndex = matched
                currentExcerpt = paragraphs[matched]
            }
        }

        persistAudioProgress(force: false)
    }

    private func scheduleAudioSubtitlesFetch(
        for book: Book,
        descriptor: BookDescriptor,
        chapter: ChapterMeta,
        epoch: Int
    ) {
        subtitleLoadTask?.cancel()
        audioSubtitleTimings = []
        paragraphs = []
        currentParagraphIndex = 0

        let sourceURL = book.sourceIdentifier
        let query = FetchDescriptor<BookSourceRecord>(predicate: #Predicate { $0.sourceURL == sourceURL })
        guard let source = (try? boundModelContext?.fetch(query).first)?.parsedSource else { return }
        let provider = LegadoProvider(source: source)
        guard provider.supportsSubContent else { return }

        subtitleLoadTask = Task { [weak self] in
            guard let raw = try? await provider.fetchSubContent(for: descriptor, chapter: chapter),
                  !Task.isCancelled else { return }
            let lines = LegadoProvider.parseLRCSubtitles(raw)
            guard !lines.isEmpty else { return }
            await MainActor.run { [weak self] in
                guard let self,
                      self.isAudioStreamMode,
                      self.chapterLoadEpoch == epoch,
                      self.activeBook?.id == book.id else { return }
                self.paragraphs = lines.map(\.text)
                self.audioSubtitleTimings = lines.map(\.time)
                self.currentParagraphIndex = 0
                if let first = lines.first {
                    self.currentExcerpt = first.text
                }
            }
        }
    }

    /// Returns the currently loaded audio asset URL (local MP3/M4B, cached episode, or direct stream).
    var activeAudioAssetURL: URL? {
        (streamPlayer?.currentItem?.asset as? AVURLAsset)?.url
    }

    /// Applies on-device Speech-to-Subtitle cues directly onto the Audiobook transcript timeline.
    func applyGeneratedSubtitles(_ cues: [VideoSubtitleCue]) {
        guard !cues.isEmpty else { return }
        paragraphs = cues.map(\.text)
        audioSubtitleTimings = cues.map(\.startTime)
        if let matchedIdx = cues.lastIndex(where: { $0.startTime <= audioCurrentTime + 0.2 }) {
            currentParagraphIndex = matchedIdx
            currentExcerpt = cues[matchedIdx].text
        } else {
            currentParagraphIndex = 0
            currentExcerpt = cues[0].text
        }
    }
}
