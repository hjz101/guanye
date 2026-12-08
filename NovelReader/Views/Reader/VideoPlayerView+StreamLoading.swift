import AVFoundation
@preconcurrency import KSPlayer
import SwiftData
import SwiftUI

extension VideoPlayerView {
    // MARK: - Playback & Prefetch Logic

    static func makeOptions(headers: [String: String], forceFFmpeg: Bool) -> KSOptions {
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

    func togglePlayPause() {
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

    func pauseForPrivacyLock() {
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

    func handleSwipe(_ direction: UISwipeGestureRecognizer.Direction, epoch: UUID, token: UUID) {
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

    func reloadCurrentStreamWithNewOptions() {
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

    func bootstrap() async {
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

    func playEpisode(at index: Int, forceRefetch: Bool = false) async {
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

    func isCurrentItem(epoch: UUID, token: UUID) -> Bool {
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

    func showToast(_ text: String) {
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

    static func formatClock(_ seconds: Double) -> String {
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
