import AVFoundation
import Foundation
import SwiftData
import Testing
@testable import NovelReader

@Suite("Playback lifecycle", .serialized)
@MainActor
struct PlaybackLifecycleTests {
    @Test func textChapterSwitchResetsCharacterOffsetWithoutChangingAudioResume() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.book.currentCharOffset = 237
        h.book.audioResumeSeconds = 83
        h.startText()
        h.player.togglePlayPause()
        #expect(h.book.currentCharOffset == 237)
        #expect(h.player.onChapterSynced == nil, "No Reader callback may repair the saved offset")
        h.player.jumpToChapter(at: 1)
        await h.wait { !h.player.isLoadingChapter }
        #expect(h.player.currentChapterIndex == 1)
        #expect(h.player.paragraphs.last == "第二章正文")
        #expect(h.book.currentChapterIndex == 1)
        #expect(h.book.currentCharOffset == 0)
        #expect(h.book.audioResumeSeconds == 83)
    }

    @Test func pausedTextChapterSwitchPreservesPause() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.startText()
        h.player.togglePlayPause()
        #expect(h.player.isPaused)
        h.player.jumpToChapter(at: 1)
        #expect(h.player.isPaused)
        await h.wait { !h.player.isLoadingChapter }
        #expect(h.player.currentChapterIndex == 1)
        #expect(h.player.paragraphs.last == "第二章正文")
        #expect(h.player.isPaused)
        #expect(!h.player.isPlaying)
        #expect(h.speech.texts.isEmpty)
    }

    @Test func pauseWhileTextChapterLoadsWinsOverCompletion() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.startText()
        await h.wait { h.player.isPlaying }
        h.player.jumpToChapter(at: 1)
        h.player.togglePlayPause()
        await h.wait { !h.player.isLoadingChapter }
        #expect(h.player.isPaused)
        #expect(!h.player.wantsPlayback)
        #expect(!h.player.isPlaying)
        #expect(h.speech.texts.count == 1)
    }

    @Test func activationFailureNeverStartsOutputAndIsReported() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.session.mode = .fail
        h.startText()
        await h.wait { h.player.errorMessage != nil }
        #expect(h.speech.texts.isEmpty)
        #expect(!h.player.isPlaying)
        #expect(h.player.isPaused)
        #expect(!h.player.wantsPlayback)
        #expect(h.player.errorMessage?.contains("音频会话激活失败") == true)
    }

    @Test func pauseDuringActivationRejectsLateSuccess() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.session.mode = .hold
        h.startText()
        await h.wait { h.session.activations == 1 }
        h.player.togglePlayPause()
        h.session.resolve()
        await h.drain()
        #expect(h.speech.texts.isEmpty)
        #expect(h.player.isPaused)
        #expect(!h.player.isPlaying)
    }

    @Test func privacyGenerationAdvancesOnlyWhenEnteringLock() throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        #expect(h.player.privacyGeneration == 0)
        h.player.setPrivacyLocked(false)
        #expect(h.player.privacyGeneration == 0)
        h.player.setPrivacyLocked(true)
        #expect(h.player.privacyGeneration == 1)
        h.player.setPrivacyLocked(true)
        #expect(h.player.privacyGeneration == 1)
        h.player.setPrivacyLocked(false)
        #expect(h.player.privacyGeneration == 1)
        h.player.setPrivacyLocked(true)
        #expect(h.player.privacyGeneration == 2)
    }

    @Test func privacyLockRejectsLateActivationAndUnlockRequiresExplicitPlay() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.session.mode = .hold
        h.startText()
        await h.wait { h.session.activations == 1 }
        h.player.setPrivacyLocked(true)
        h.player.togglePlayPause() // Lock Screen play cannot bypass the privacy gate.
        h.session.resolve()
        await h.drain()
        #expect(h.speech.texts.isEmpty)
        #expect(h.player.isPaused)
        #expect(!h.player.wantsPlayback)
        h.session.mode = .immediate
        h.player.setPrivacyLocked(false)
        await h.drain()
        #expect(h.speech.texts.isEmpty)
        h.player.togglePlayPause()
        await h.wait { h.player.isPlaying }
        #expect(h.speech.texts.count == 1)
    }

    @Test func privacyLockStopsPreviewAndCannotRestoreInterruptedMain() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.startText()
        await h.wait { h.player.isPlaying }
        let preview = Task { try await h.player.previewActiveEngine() }
        await h.wait { h.previewSpeech.texts.count == 1 }
        h.player.setPrivacyLocked(true)
        do { _ = try await preview.value; Issue.record("Privacy-locked preview returned success") } catch { }
        h.player.handleAudioInterruption(type: .ended, options: [.shouldResume])
        h.player.setPrivacyLocked(false)
        await h.drain()
        #expect(!h.previewSpeech.isOutputting)
        #expect(!h.speech.isOutputting)
        #expect(!h.player.wantsPlayback)
        #expect(h.player.currentParagraphIndex == 0)
    }

    @Test func privacyUnlockCannotReviveActivationFromBeforeLock() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.session.mode = .hold
        h.startText()
        await h.wait { h.session.activations == 1 }
        h.player.setPrivacyLocked(true)
        h.player.setPrivacyLocked(false)
        h.session.resolve()
        await h.drain()
        #expect(h.speech.texts.isEmpty)
        #expect(!h.player.wantsPlayback)
        #expect(h.player.isPaused)
        h.session.mode = .immediate
        h.player.togglePlayPause()
        await h.wait { h.player.isPlaying }
        #expect(h.speech.texts.count == 1)
    }

    @Test func privacyUnlockRejectsLateChapterAndExplicitPlayReloadsIt() async throws {
        let h = try PlaybackHarness(holdChapterLoad: true)
        defer { h.player.stop() }
        h.startText()
        await h.wait { h.player.isPlaying }
        var syncedChapters: [Int] = []
        h.player.onChapterSynced = { _, index in syncedChapters.append(index) }
        h.player.jumpToChapter(at: 1)
        await h.wait { h.chapterLoad.requests == 1 }
        h.player.setPrivacyLocked(true)
        h.player.setPrivacyLocked(false)
        h.chapterLoad.resolve()
        await h.drain()
        #expect(syncedChapters.isEmpty)
        #expect(h.player.paragraphs.isEmpty)
        #expect(!h.player.isLoadingChapter)
        #expect(!h.player.wantsPlayback)
        #expect(h.speech.texts.count == 1)
        h.player.togglePlayPause()
        await h.wait { h.chapterLoad.requests == 2 }
        h.chapterLoad.resolve()
        await h.wait { h.player.isPlaying }
        #expect(syncedChapters == [1])
        #expect(h.player.paragraphs.last == "第二章正文")
        #expect(h.speech.texts.count == 2)
    }

    @Test func privacyLockRejectsNewPlaybackAndPreviewRequests() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.player.setPrivacyLocked(true)
        h.startText()
        do { _ = try await h.player.previewActiveEngine(); Issue.record("Locked preview started") } catch { }
        await h.drain()
        #expect(!h.player.isActive)
        #expect(h.session.activations == 0)
        #expect(h.speech.texts.isEmpty)
        #expect(h.previewSpeech.texts.isEmpty)
    }

    @Test func privacyUnlockRejectsRemoteCacheCommitAndExplicitPlayCachesFreshResult() async throws {
        let h = try PlaybackHarness(holdChapterLoad: true)
        defer { h.player.stop() }
        h.book.sourceType = .customAPI
        h.chapters[1].cachedContent = nil
        h.startText()
        await h.wait { h.player.isPlaying }
        h.player.jumpToChapter(at: 1)
        await h.wait { h.chapterLoad.requests == 1 }
        h.player.setPrivacyLocked(true)
        h.player.setPrivacyLocked(false)
        h.chapterLoad.resolve()
        await h.wait { h.chapterLoad.completions == 1 }
        await h.drain()
        #expect(h.chapters[1].cachedContent == nil, "A late remote result must not write through the production cache commit point")
        #expect(h.player.paragraphs.isEmpty)
        h.player.togglePlayPause()
        await h.wait { h.chapterLoad.requests == 2 }
        h.chapterLoad.resolve()
        await h.wait { h.player.isPlaying }
        #expect(h.chapters[1].cachedContent == "第二章正文", "A fresh explicit request may cache the same chapter")
        #expect(h.player.paragraphs.last == "第二章正文")
    }

    @Test func switchingBookRejectsOldRemoteCacheCommit() async throws {
        let h = try PlaybackHarness(holdChapterLoad: true)
        defer { h.player.stop() }
        h.book.sourceType = .customAPI
        h.chapters[1].cachedContent = nil
        h.startText()
        await h.wait { h.player.isPlaying }
        h.player.jumpToChapter(at: 1)
        await h.wait { h.chapterLoad.requests == 1 }
        let nextBook = Book(title: "B", sourceType: .localTXT)
        let nextChapter = Chapter(index: 0, title: "B第一章", url: "0", book: nextBook)
        h.context.insert(nextBook); h.context.insert(nextChapter)
        h.player.startBookPlayback(book: nextBook, chapters: [nextChapter], chapterIndex: 0,
            chapterTitle: nextChapter.title, text: "B的正文", modelContext: h.context,
            settings: h.settings, apiConfigSnapshot: h.api)
        h.chapterLoad.resolve()
        await h.wait { h.chapterLoad.completions == 1 }
        await h.drain()
        #expect(h.chapters[1].cachedContent == nil)
        #expect(h.player.activeBook?.id == nextBook.id)
        #expect(h.player.paragraphs.last == "B的正文")
    }

    @Test func pauseDuringRemoteSynthesisRejectsLateAudio() async throws {
        let h = try PlaybackHarness(remote: true, holdSynthesis: true)
        defer { h.player.stop() }
        h.startText()
        await h.wait { h.synthesis.requests == 1 }
        #expect(!h.player.isPlaying)
        h.player.togglePlayPause()
        h.synthesis.resolve()
        await h.drain()
        #expect(h.clips.isEmpty)
        #expect(h.speech.texts.isEmpty)
        #expect(h.player.isPaused)
    }

    @Test func remoteCancellationDoesNotFallBackToSystem() async throws {
        let h = try PlaybackHarness(remote: true, holdSynthesis: true)
        defer { h.player.stop() }
        h.startText()
        await h.wait { h.synthesis.requests == 1 }
        h.synthesis.resolve(.failure(CancellationError()))
        await h.wait { !h.player.wantsPlayback }
        #expect(h.speech.texts.isEmpty)
        #expect(h.clips.isEmpty)
        #expect(h.player.isPaused)
    }

    @Test func oldSpeechCompletionCannotAdvanceNewChapter() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.startText()
        await h.wait { h.speech.texts.count == 1 }
        h.player.jumpToChapter(at: 1)
        await h.wait { h.speech.texts.count == 2 }
        h.speech.finish(index: 0)
        #expect(h.player.currentChapterIndex == 1)
        #expect(h.player.currentParagraphIndex == 0)
        #expect(h.player.wantsPlayback)
    }

    @Test func systemPreviewHasIndependentOutputAndRestoresMainParagraph() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.startText()
        await h.wait { h.player.isPlaying }
        let index = h.player.currentParagraphIndex
        let preview = Task { try await h.player.previewActiveEngine() }
        await h.wait { h.previewSpeech.texts.count == 1 }
        #expect(!h.speech.isOutputting)
        #expect(h.previewSpeech.isOutputting)
        #expect(!h.player.isPlaying)
        h.speech.finish(index: 0) // A queued pre-preview delegate must not advance the paragraph.
        #expect(h.player.currentParagraphIndex == index)
        h.previewSpeech.finish()
        _ = try await preview.value
        await h.wait { h.player.isPlaying }
        #expect(h.player.currentParagraphIndex == index)
        #expect(!h.previewSpeech.isOutputting)
    }

    @Test func previewRestoresOriginalPauseAndReleasesItsSession() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.startText()
        await h.wait { h.player.isPlaying }
        h.player.togglePlayPause()
        let preview = Task { try await h.player.previewActiveEngine() }
        await h.wait { h.previewSpeech.texts.count == 1 }
        h.previewSpeech.finish()
        _ = try await preview.value
        await h.wait { h.session.deactivations > 0 }
        #expect(h.player.isPaused)
        #expect(!h.player.isPlaying)
        #expect(h.speech.resumes == 0)
    }

    @Test func latestPauseIntentDuringPreviewIsKept() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.startText()
        await h.wait { h.player.isPlaying }
        let preview = Task { try await h.player.previewActiveEngine() }
        await h.wait { h.previewSpeech.texts.count == 1 }
        h.player.togglePlayPause()
        h.previewSpeech.finish()
        _ = try await preview.value
        await h.drain()
        #expect(!h.player.wantsPlayback)
        #expect(h.player.isPaused)
        #expect(h.speech.resumes == 0)
    }

    @Test func latestPlayIntentWaitsUntilPreviewFinishes() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.startText()
        await h.wait { h.player.isPlaying }
        h.player.togglePlayPause()
        let preview = Task { try await h.player.previewActiveEngine() }
        await h.wait { h.previewSpeech.texts.count == 1 }
        h.player.togglePlayPause()
        #expect(h.player.wantsPlayback)
        #expect(!h.speech.isOutputting)
        h.previewSpeech.finish()
        _ = try await preview.value
        await h.wait { h.player.isPlaying }
        #expect(h.speech.resumes == 1)
        #expect(h.player.currentParagraphIndex == 0)
    }

    @Test func remotePreviewFailureRestoresMainWithoutAdvancing() async throws {
        let h = try PlaybackHarness(holdSynthesis: true)
        defer { h.player.stop() }
        h.startText()
        await h.wait { h.player.isPlaying }
        h.config.activeEngine = .edgeTTS
        let preview = Task { try await h.player.previewActiveEngine() }
        await h.wait { h.synthesis.requests == 1 }
        #expect(!h.speech.isOutputting)
        h.synthesis.resolve(.failure(PlaybackTestError.failure))
        do { _ = try await preview.value; Issue.record("Failed preview returned success") } catch { }
        await h.wait { h.player.isPlaying }
        #expect(h.player.currentParagraphIndex == 0)
        #expect(h.speech.resumes == 1)
    }

    @Test func cancellingPlayingRemotePreviewStopsClipAndResumesMain() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.startText()
        await h.wait { h.player.isPlaying }
        h.config.activeEngine = .edgeTTS
        let preview = Task { try await h.player.previewActiveEngine() }
        await h.wait { h.clips.count == 1 }
        let clip = try #require(h.clips.first)
        #expect(clip.isOutputting)
        #expect(!h.speech.isOutputting)
        preview.cancel()
        do { _ = try await preview.value; Issue.record("Cancelled preview returned success") } catch { }
        await h.wait { h.player.isPlaying }
        #expect(!clip.isOutputting)
        #expect(clip.stops == 1)
        #expect(h.player.currentParagraphIndex == 0)
    }

    @Test func remotePreviewNaturalFinishResumesMain() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.startText()
        await h.wait { h.player.isPlaying }
        h.config.activeEngine = .edgeTTS
        let preview = Task { try await h.player.previewActiveEngine() }
        await h.wait { h.clips.count == 1 }
        h.clips[0].finish()
        _ = try await preview.value
        await h.wait { h.player.isPlaying }
        #expect(h.speech.resumes == 1)
        #expect(h.player.currentParagraphIndex == 0)
    }

    @Test func supersededPreviewCannotStopNewPreviewOrResumeMainEarly() async throws {
        let h = try PlaybackHarness(holdSynthesis: true)
        defer { h.player.stop() }
        h.startText()
        await h.wait { h.player.isPlaying }
        h.config.activeEngine = .edgeTTS
        let first = Task { try await h.player.previewActiveEngine() }
        await h.wait { h.synthesis.requests == 1 }
        h.config.activeEngine = .system
        let second = Task { try await h.player.previewActiveEngine() }
        await h.wait { h.previewSpeech.texts.count == 1 }
        h.synthesis.resolve()
        do { _ = try await first.value; Issue.record("Superseded preview returned success") } catch { }
        #expect(h.previewSpeech.isOutputting)
        #expect(!h.speech.isOutputting)
        #expect(h.clips.isEmpty)
        h.previewSpeech.finish()
        _ = try await second.value
        await h.wait { h.player.isPlaying }
    }

    @Test func cancelledPreviewLateActivationIsReleasedWhenIdle() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.session.mode = .hold
        let preview = Task { try await h.player.previewActiveEngine() }
        await h.wait { h.session.activations == 1 }
        preview.cancel()
        await h.wait { h.session.deactivations == 1 }
        let releasesBeforeLateActivation = h.session.deactivations
        h.session.resolve()
        do { _ = try await preview.value; Issue.record("Cancelled activation returned success") } catch { }
        await h.wait { h.session.deactivations > releasesBeforeLateActivation }
        #expect(h.previewSpeech.texts.isEmpty)
        #expect(!h.player.isActive)
        #expect(!h.player.isPlaying)
    }

    @Test func interruptionWithoutResumeConsumesIntentAndDuplicateEndedDoesNothing() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.startText()
        await h.wait { h.player.isPlaying }
        h.player.handleAudioInterruption(type: .began, options: [])
        h.player.handleAudioInterruption(type: .ended, options: [])
        h.player.handleAudioInterruption(type: .ended, options: [.shouldResume])
        await h.drain()
        #expect(h.session.activations == 1)
        #expect(h.speech.resumes == 0)
        #expect(h.player.isPaused)
    }

    @Test func interruptionResumesOnlyAfterSuccessfulActivationAndOnlyOnce() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.startText()
        await h.wait { h.player.isPlaying }
        h.session.mode = .hold
        h.player.handleAudioInterruption(type: .began, options: [])
        h.player.handleAudioInterruption(type: .ended, options: [.shouldResume])
        await h.wait { h.session.activations == 2 }
        #expect(h.speech.resumes == 0)
        #expect(!h.player.isPlaying)
        h.session.resolve()
        await h.wait { h.player.isPlaying }
        h.player.handleAudioInterruption(type: .ended, options: [.shouldResume])
        await h.drain()
        #expect(h.speech.resumes == 1)
        #expect(h.session.activations == 2)
    }

    @Test func interruptionActivationFailureKeepsMainPaused() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.startText()
        await h.wait { h.player.isPlaying }
        h.session.mode = .fail
        h.player.handleAudioInterruption(type: .began, options: [])
        h.player.handleAudioInterruption(type: .ended, options: [.shouldResume])
        await h.wait { h.player.errorMessage != nil }
        #expect(h.speech.resumes == 0)
        #expect(h.player.isPaused)
        #expect(!h.player.wantsPlayback)
    }

    @Test func listeningBeginsAtActualOutputAndRepeatedStopIsIdempotent() async throws {
        let h = try PlaybackHarness()
        h.speech.autoStart = false
        h.startText()
        await h.wait { h.speech.texts.count == 1 }
        h.clock.date += 30
        h.speech.start()
        h.clock.date += 20
        h.player.stop()
        h.player.stop()
        let sessions = try h.context.fetch(FetchDescriptor<ReadingSession>())
        #expect(sessions.reduce(0) { $0 + $1.durationSeconds } == 20)
        #expect(sessions.allSatisfy { $0.activityKind == .listening })
    }

    @Test func repairingAnotherTXTDoesNotInterruptActiveOutput() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.startText()
        await h.wait { h.player.isPlaying }
        let book = Book(title: "另一本 TXT", sourceType: .localTXT, totalChapters: 1)
        h.context.insert(book)
        let data = Data("第一章 开始\n正文\n第二章 结束\n末尾".utf8)
        h.context.insert(Chapter(index: 0, title: "正文", byteLength: data.count, book: book))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try LocalFileStorage.bookDirectory(for: book.id, root: root)
        try data.write(to: LocalFileStorage.normalizedTXTURL(for: book.id, root: root))
        try h.context.save()
        let preview = try await TXTTOCRepair.preview(book: book, context: h.context, settings: h.settings, rule: .chinese, storageRoot: root)
        try TXTTOCRepair.apply(preview, to: book, context: h.context, settings: h.settings, player: h.player, storageRoot: root)
        #expect(h.player.activeBook?.id == h.book.id)
        #expect(h.player.isPlaying)
    }

    @Test func typedTTSBookmarkRestoresParagraphAcrossChaptersAndUnknownTXTIsNotGuessed() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.startText()
        await h.wait { h.player.isPlaying }
        let unknown = Bookmark(chapterIndex: 1, chapterTitle: "第二章", charOffset: 1, excerpt: "旧标记", book: h.book)
        h.player.jumpToAudioNote(unknown)
        await h.drain()
        #expect(h.player.currentChapterIndex == 0)
        #expect(h.player.statusNotice != nil)
        let typed = Bookmark(chapterIndex: 1, chapterTitle: "第二章", charOffset: 1, excerpt: "正文朗读段落", book: h.book, positionKind: .ttsParagraph)
        h.player.jumpToAudioNote(typed)
        await h.wait { !h.player.isLoadingChapter }
        #expect(h.player.currentChapterIndex == 1)
        #expect(h.player.currentParagraphIndex == 1)
        #expect(h.player.currentExcerpt == "第二章正文")
        h.player.addAudioNote(noteText: "新标记")
        #expect(h.book.bookmarks.first(where: { $0.excerpt == "新标记" })?.positionKind == .ttsParagraph)
    }

    @Test func switchingBooksFlushesOldOwnershipAndFailedLoadAddsNoListening() async throws {
        let h = try PlaybackHarness()
        h.startText()
        await h.wait { h.player.isPlaying }
        h.clock.date += 20
        let other = Book(title: "B", sourceType: .localAudio)
        h.context.insert(other)
        h.player.startAudioBook(book: other, modelContext: h.context, settings: h.settings, apiConfig: h.api)
        h.clock.date += 50
        h.player.stop()
        let sessions = try h.context.fetch(FetchDescriptor<ReadingSession>())
        #expect(sessions.count == 1)
        #expect(sessions.first?.bookID == h.book.id)
        #expect(sessions.first?.durationSeconds == 20)
    }

    @Test func standalonePlaybackDoesNotKeepPreviousBookAttribution() async throws {
        let h = try PlaybackHarness()
        h.startText()
        await h.wait { h.player.isPlaying }
        h.clock.date += 20
        h.player.start(bookTitle: "未绑定", chapterTitle: "章节", text: "正文")
        await h.wait { h.player.isPlaying }
        h.clock.date += 30
        h.player.stop()
        let sessions = try h.context.fetch(FetchDescriptor<ReadingSession>())
        #expect(sessions.count == 1)
        #expect(sessions.first?.bookID == h.book.id)
        #expect(sessions.first?.durationSeconds == 20)
        #expect(h.player.activeBook == nil)
    }

    @Test func listeningSplitsAcrossLocalMidnight() async throws {
        let h = try PlaybackHarness()
        let calendar = Calendar.current
        h.clock.date = calendar.date(bySettingHour: 23, minute: 50, second: 0, of: .now)!
        let start = h.clock.date
        h.startText()
        await h.wait { h.player.isPlaying }
        h.clock.date += 1200
        h.player.stop()
        let sessions = try h.context.fetch(FetchDescriptor<ReadingSession>(sortBy: [SortDescriptor(\.startedAt)]))
        #expect(sessions.map(\.durationSeconds) == [600, 600])
        #expect(sessions.map(\.dayKey) == [ReadingStatsCalculator.dayKey(for: start), ReadingStatsCalculator.dayKey(for: h.clock.date)])
    }

    @Test func streamPauseSurvivesLateActivationAndPausedChapterSwitch() async throws {
        let h = try PlaybackHarness()
        defer { h.player.stop() }
        h.book.sourceType = .localAudio
        let url = LocalAudioProvider.audioFileURL(for: h.book.id, relativePath: "fixture.wav")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.wav().write(to: url)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        for chapter in h.chapters { chapter.url = "fixture.wav"; chapter.byteLength = 60 }
        h.session.mode = .hold
        h.player.voiceBoostEnabled = false
        h.player.startAudioBook(book: h.book, modelContext: h.context, settings: h.settings, apiConfig: h.api)
        await h.wait { h.session.activations == 1 }
        let oldItem = try #require(h.streams.first?.currentItem)
        h.player.togglePlayPause()
        h.player.jumpToChapter(at: 1)
        await h.wait { h.streams.count == 2 }
        h.session.resolve()
        await h.drain()
        #expect(h.player.isPaused)
        #expect(!h.player.wantsPlayback)
        #expect(h.streams.allSatisfy { $0.rate == 0 })
        let note = Bookmark(chapterIndex: 1, chapterTitle: "第二章", charOffset: 10, excerpt: "标记")
        h.player.jumpToAudioNote(note)
        #expect(h.player.isPaused)
        #expect(!h.player.wantsPlayback)
        #expect(h.session.activations == 1)
        h.session.mode = .immediate
        h.player.togglePlayPause()
        await h.wait { h.streams[1].rate > 0 }
        NotificationCenter.default.post(name: .AVPlayerItemDidPlayToEndTime, object: oldItem)
        await h.drain()
        #expect(h.player.wantsPlayback)
        #expect(h.player.currentChapterIndex == 1)
    }

    private static func wav() -> Data {
        let samples = 60 * 8000
        var data = Data("RIFF".utf8)
        func u32(_ value: Int) { var n = UInt32(value).littleEndian; withUnsafeBytes(of: &n) { data.append(contentsOf: $0) } }
        func u16(_ value: Int) { var n = UInt16(value).littleEndian; withUnsafeBytes(of: &n) { data.append(contentsOf: $0) } }
        u32(36 + samples * 2); data.append(Data("WAVEfmt ".utf8)); u32(16)
        u16(1); u16(1); u32(8000); u32(16000); u16(2); u16(16)
        data.append(Data("data".utf8)); u32(samples * 2); data.append(Data(repeating: 0, count: samples * 2))
        return data
    }
}

private enum PlaybackTestError: Error { case failure }

@MainActor
private final class PlaybackClock { var date = Date(timeIntervalSince1970: 1_796_500_000) }

@MainActor
private final class ControlledAudioSession {
    enum Mode { case immediate, hold, fail }
    var mode = Mode.immediate
    var activations = 0
    var deactivations = 0
    private var pending: [CheckedContinuation<Void, any Error>] = []
    func activate() async throws {
        activations += 1
        switch mode {
        case .immediate: return
        case .fail: throw PlaybackTestError.failure
        case .hold: try await withCheckedThrowingContinuation { pending.append($0) }
        }
    }
    func resolve() { if !pending.isEmpty { pending.removeFirst().resume() } }
    func deactivate() { deactivations += 1 }
}

@MainActor
private final class ControlledSynthesis {
    var requests = 0
    private var pending: [CheckedContinuation<Data, any Error>] = []
    func synthesize() async throws -> Data {
        requests += 1
        return try await withCheckedThrowingContinuation { pending.append($0) }
    }
    func resolve(_ result: Result<Data, any Error> = .success(Data([1, 2, 3]))) {
        if !pending.isEmpty { pending.removeFirst().resume(with: result) }
    }
}

@MainActor
private final class ControlledChapterLoad {
    var requests = 0
    var completions = 0
    private var pending: [CheckedContinuation<String, Never>] = []
    func load() async -> String {
        requests += 1
        let result = await withCheckedContinuation { pending.append($0) }
        completions += 1
        return result
    }
    func resolve() {
        if !pending.isEmpty { pending.removeFirst().resume(returning: "第二章正文") }
    }
}

@MainActor
private final class ControlledSpeech: TTSSpeechOutput {
    var autoStart = true
    var texts: [String] = []
    var isPaused = false
    var isOutputting = false
    var resumes = 0
    private var active: Int?
    private var starts: [() -> Void] = []
    private var finishes: [(Bool) -> Void] = []
    func speak(_ utterance: AVSpeechUtterance, onStart: @escaping () -> Void, onFinish: @escaping (Bool) -> Void) {
        texts.append(utterance.speechString)
        starts.append(onStart); finishes.append(onFinish)
        active = texts.count - 1
        if autoStart { start() }
    }
    func start() { guard let active else { return }; isOutputting = true; isPaused = false; starts[active]() }
    func pause() { isPaused = active != nil; isOutputting = false }
    func resume() -> Bool { guard active != nil else { return false }; resumes += 1; start(); return true }
    func stop() { active = nil; isPaused = false; isOutputting = false }
    func finish(index: Int? = nil) {
        guard let index = index ?? active else { return }
        if index == active { active = nil; isOutputting = false; isPaused = false }
        finishes[index](true)
    }
}

@MainActor
private final class ControlledClip: TTSAudioClip {
    var rate: Float = 1
    var volume: Float = 1
    var onFinish: ((Bool) -> Void)?
    var isOutputting = false
    var stops = 0
    func play() -> Bool { isOutputting = true; return true }
    func pause() { isOutputting = false }
    func stop() { stops += 1; isOutputting = false; onFinish = nil }
    func finish() { isOutputting = false; onFinish?(true) }
}

@MainActor
private final class PlaybackHarness {
    let context: ModelContext
    let book: Book
    let chapters: [Chapter]
    let settings = ReaderSettingsStore()
    let api = CustomAPISettingsSnapshot(baseURL: "", bearerToken: "", useMockMode: true, isEnabled: true)
    let speech = ControlledSpeech()
    let previewSpeech = ControlledSpeech()
    let session = ControlledAudioSession()
    let synthesis = ControlledSynthesis()
    let chapterLoad = ControlledChapterLoad()
    let clock = PlaybackClock()
    let config: TTSEngineConfigStore
    let defaults: UserDefaults
    let suite: String
    var clips: [ControlledClip] = []
    var streams: [AVPlayer] = []
    private(set) var player: TTSPlayer!

    init(remote: Bool = false, holdSynthesis: Bool = false, holdChapterLoad: Bool = false) throws {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self,
                             ReplaceRule.self, ReadingSession.self, LocalReaderNote.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        context = ModelContext(container)
        suite = "PlaybackLifecycleTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        config = TTSEngineConfigStore(defaults: defaults)
        config.activeEngine = remote ? .edgeTTS : .system
        book = Book(title: "A", sourceType: .localTXT)
        let first = Chapter(index: 0, title: "第一章", url: "0", book: book)
        let second = Chapter(index: 1, title: "第二章", url: "1", book: book)
        first.cachedContent = "第一章正文"
        second.cachedContent = "第二章正文"
        chapters = [first, second]
        context.insert(book); context.insert(first); context.insert(second)
        var environment = TTSPlaybackEnvironment()
        environment.speech = speech
        environment.previewSpeech = previewSpeech
        environment.audioSession = TTSAudioSession(activate: { [session] in try await session.activate() },
                                                  deactivate: { [session] in await session.deactivate() })
        environment.now = { [clock] in clock.date }
        if holdChapterLoad { environment.loadChapterText = { [chapterLoad] _, _ in await chapterLoad.load() } }
        environment.synthesize = { [synthesis] _, _, _ in
            if holdSynthesis { return try await synthesis.synthesize() }
            return Data([1, 2, 3])
        }
        environment.makeClip = { [weak self] _ in
            let clip = ControlledClip(); self?.clips.append(clip); return clip
        }
        environment.makeStream = { [weak self] item in
            let stream = AVPlayer(playerItem: item); self?.streams.append(stream); return stream
        }
        player = TTSPlayer(engineConfig: config, environment: environment)
    }

    deinit { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
    func startText() {
        player.startBookPlayback(book: book, chapters: chapters, chapterIndex: 0,
            chapterTitle: chapters[0].title, text: chapters[0].cachedContent!, modelContext: context,
            settings: settings, apiConfigSnapshot: api)
    }
    func wait(_ predicate: () -> Bool) async {
        for _ in 0..<1000 {
            if predicate() { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        #expect(predicate(), "Lifecycle did not reach the expected state")
    }
    func drain() async { for _ in 0..<15 { await Task.yield() } }
}
