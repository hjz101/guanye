import AVFoundation
import SwiftData
import SwiftUI

extension VideoPlayerView {
    // MARK: - Engine Wiring & Lifecycle

    func wireEngineCallbacks() {
        engine.onActiveEpisodeCommitted = { index, stream in
            guard isVisible, !isPrivacyLocked, !privacyRequiresPlay else { return }
            resources.commit(stream, at: index)
            let changedEpisode = (book.currentChapterIndex != index)
            currentIndex = index
            book.currentChapterIndex = index
            if changedEpisode {
                book.audioResumeSeconds = 0
            }
            book.lastReadAt = .now
            if book.unreadUpdateCount > 0 { book.unreadUpdateCount = 0 }
            try? modelContext.save()
        }

        engine.onEpisodeEnded = { endedIndex in
            guard isVisible, !isPrivacyLocked, !privacyRequiresPlay else { return }
            if case .episodes(let remaining) = videoSleepMode {
                if remaining <= 1 {
                    videoSleepMode = .off
                    showToast("定时集数已播完，已暂停")
                    return
                } else {
                    videoSleepMode = .episodes(remaining - 1)
                }
            }
            let nextIndex = endedIndex + 1
            guard nextIndex < chapters.count else {
                showToast("已是最后一集")
                return
            }
            showToast("自动连播下一集")
            jumpToEpisode(nextIndex, animated: true)
        }
    }

    func togglePlayPause() {
        guard !isPrivacyLocked else { return }
        if privacyRequiresPlay {
            privacyRequiresPlay = false
            if chapters.isEmpty {
                Task { await bootstrap() }
            } else if let resumedStream = resources.takePrivacyResume(at: currentIndex) {
                engine.resumeFromPrivacyLock(with: resumedStream)
            } else {
                engine.resumeFromPrivacyLock()
            }
            return
        }
        if engine.activeStream == nil {
            if chapters.isEmpty {
                Task { await bootstrap() }
            } else {
                engine.activateEpisode(at: currentIndex, autoPlay: true)
            }
            return
        }
        engine.togglePlayPause()
        showToast(engine.isPlaying ? "继续播放" : "已暂停")
    }

    func pauseForPrivacyLock() {
        if engine.currentTime.isFinite && engine.currentTime > 2 {
            book.audioResumeSeconds = Int(engine.currentTime)
            try? modelContext.save()
        }
        privacyRequiresPlay = true
        resources.pauseForPrivacy()
        _ = loads.begin()
        isBootstrapping = false
        engine.pauseForPrivacyLock()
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

    private func resolveProvider() -> LegadoProvider? {
        let sourceURL = book.sourceIdentifier
        guard !sourceURL.isEmpty else { return nil }
        let query = FetchDescriptor<BookSourceRecord>(predicate: #Predicate { $0.sourceURL == sourceURL })
        guard let src = (try? modelContext.fetch(query).first)?.parsedSource else {
            return nil
        }
        return LegadoProvider(source: src)
    }

    func bootstrap() async {
        guard isVisible, !isPrivacyLocked, !privacyRequiresPlay, !Task.isCancelled else { return }
        let epoch = beginLoad()
        isBootstrapping = true
        bootstrapErrorMessage = nil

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
                bootstrapErrorMessage = "选集列表加载失败：\(error.localizedDescription)"
                isBootstrapping = false
            })
            guard !failed, canCommit(epoch: epoch) else { return }
        }

        guard canCommit(epoch: epoch) else { return }
        isBootstrapping = false

        guard !chapters.isEmpty else {
            bootstrapErrorMessage = "当前作品暂无可播放剧集"
            return
        }

        await resources.bootstrap(at: currentIndex, use: { stream in
            configureAndActivate(initialStream: stream, at: currentIndex)
        }, resolve: {
            configureAndActivate(initialStream: nil, at: currentIndex)
        })
    }

    private func configureAndActivate(initialStream: LegadoProvider.ResolvedVideoStream?, at index: Int) {
        let descriptor = BookDescriptor(book: book)
        let chapterMetas = chapters.map { ChapterMeta(index: $0.index, title: $0.title, url: $0.url) }
        let provider = resolveProvider()

        engine.configure(
            episodeCount: chapters.count,
            initialIndex: index,
            initialStream: initialStream,
            streamResolver: { targetIndex in
                guard chapterMetas.indices.contains(targetIndex) else {
                    throw BookProviderError.notConfigured("当前作品暂无可播放剧集")
                }
                if let cachedURL = VideoOfflineCacheService.shared.cachedFileURL(
                    bookID: descriptor.id,
                    episodeIndex: targetIndex
                ) {
                    return LegadoProvider.ResolvedVideoStream(
                        url: cachedURL,
                        headers: [:],
                        rawSpec: cachedURL.absoluteString
                    )
                }
                guard let provider else {
                    throw BookProviderError.notConfigured("未找到对应的视频书源")
                }
                return try await provider.fetchVideoStream(for: descriptor, chapter: chapterMetas[targetIndex])
            }
        )
        currentIndex = index
        scrollTriggerID = UUID()
        let savedSeconds = (book.currentChapterIndex == index && book.audioResumeSeconds > 2)
            ? Double(book.audioResumeSeconds)
            : nil
        engine.activateEpisode(at: index, resumeAt: savedSeconds, autoPlay: true)
    }

    func reloadVideoAfterSourceSwitch() async {
        engine.teardown()
        resources.clear()
        await bootstrap()
    }

    func handleSettledPage(_ index: Int) {
        guard isVisible, !isPrivacyLocked, !privacyRequiresPlay, chapters.indices.contains(index) else { return }
        guard index != engine.activeIndex || engine.activeStream == nil else { return }
        bootstrapErrorMessage = nil
        currentIndex = index
        resources.beginChapter()
        engine.activateEpisode(at: index, autoPlay: true)
    }

    func jumpToEpisode(_ index: Int, animated: Bool) {
        guard chapters.indices.contains(index), !isPrivacyLocked else { return }
        privacyRequiresPlay = false
        bootstrapErrorMessage = nil
        currentIndex = index
        if animated {
            scrollTriggerID = UUID()
        }
        resources.beginChapter()
        engine.activateEpisode(at: index, autoPlay: true)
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
