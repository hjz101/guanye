import Foundation

extension TTSPlayer {
    /// Invalidate the old source's in-flight stream/prefetch before chapters are replaced.
    func prepareForAudioSourceSwitch() {
        guard !isPrivacyLocked else { return }
        persistAudioProgress(force: true)
        flushListeningSession()
        chapterLoadEpoch &+= 1
        chapterLoadTask?.cancel()
        chapterLoadTask = nil
        nextEpisodePrefetchTask?.cancel()
        nextEpisodePrefetchTask = nil
        cancelBatchCacheEpisodes()
        wantsPlayback = false
        isLoadingChapter = false
        isPaused = true
        cancelActiveSpeechOutputs()
        teardownAudioStream()
    }

    func reloadAudioAfterSourceSwitch() {
        guard !isPrivacyLocked, let book = activeBook, book.sourceType == .legadoAudio,
              let context = boundModelContext, let settings = boundSettings, let config = boundAPIConfig else { return }
        let index = book.currentChapterIndex
        let seconds = Double(max(0, book.audioResumeSeconds))
        startAudioBook(book: book, chapterIndex: index, resumeSeconds: seconds,
                       modelContext: context, settings: settings, apiConfig: config)
    }
}
