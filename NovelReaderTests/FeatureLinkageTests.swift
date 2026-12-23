import Foundation
import Testing
@testable import NovelReader

@Suite("Cross-Feature Linkage Tests")
struct FeatureLinkageTests {

    @Test func mimoVoiceGenderHintMatchesStandaloneChineseGenderTokens() {
        #expect(TTSMultiCharacterCastStore.detectGenderHint(in: "MiMo-雪栀（女，23岁，清冷疏离）") == .female)
        #expect(TTSMultiCharacterCastStore.detectGenderHint(in: "MiMo-青峰（男，32岁，沉稳磁性）") == .male)
        #expect(TTSMultiCharacterCastStore.detectGenderHint(in: "男女混音播报") == .unknown)
    }

    @Test @MainActor func highlightRuleStoreImportsAndDeduplicatesAIArchive() {
        let suite = "test.linkage.highlight.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = HighlightRuleStore(defaults: defaults)
        let added = store.importFromAIArchive(
            characterNames: ["赵玖", "岳飞", "韩世忠", "林景默", "赵鼎", "李纲", "完颜宗翰", "赵玖"],
            codexNames: ["靖康之变", "御营司", "靖康之变"],
            bookTitle: "绍宋"
        )
        #expect(added == 3)
        #expect(store.enabledRules(forBookTitle: "绍宋").count == 3)
        #expect(store.enabledRules(forBookTitle: "其他书籍").isEmpty)

        // Second identical import must be idempotent (0 changes).
        let repeated = store.importFromAIArchive(
            characterNames: ["赵玖", "岳飞", "韩世忠", "林景默", "赵鼎", "李纲", "完颜宗翰"],
            codexNames: ["靖康之变", "御营司"],
            bookTitle: "绍宋"
        )
        #expect(repeated == 0)
    }

    @Test func foreshadowingMatcherDetectsLaterChapterEchoOnly() {
        let bookID = UUID()
        let pending = ForeshadowingClue(
            bookID: bookID,
            bookTitle: "绍宋",
            chapterIndex: 5,
            chapterTitle: "第六章",
            excerpt: "怀中藏着半块「青龙玉佩」",
            note: "青龙玉佩的真实来历",
            status: .pending
        )
        let resolved = ForeshadowingClue(
            bookID: bookID,
            bookTitle: "绍宋",
            chapterIndex: 3,
            chapterTitle: "第四章",
            excerpt: "黑衣剑客留下断剑",
            note: "断剑主人",
            status: .resolved
        )

        // Same chapter (5) must NOT echo back immediately.
        let sameChapter = ForeshadowingStore.matchingPendingClues(
            in: [pending, resolved],
            chapterText: "赵玖取出青龙玉佩细看。",
            currentChapterIndex: 5
        )
        #expect(sameChapter.isEmpty)

        // Later chapter (42) echoing the pending clue must match; resolved clue must be skipped.
        let laterChapter = ForeshadowingStore.matchingPendingClues(
            in: [pending, resolved],
            chapterText: "那使臣竟也掏出半块青龙玉佩，与断剑主人同出一脉。",
            currentChapterIndex: 42
        )
        #expect(laterChapter.count == 1)
        #expect(laterChapter.first?.id == pending.id)
    }

    @Test func tasteWeightsRewardDeepReadingAndHealthScoreAffectsSourceRanker() {
        let deepHistory = TasteBookSample(
            title: "绍宋",
            intro: "穿越南宋抗金历史权谋",
            tags: ["历史", "权谋"],
            readingStatus: .reading,
            starRating: 0,
            readChapters: 334,
            readingMinutes: 420
        )
        let skimmedModern = TasteBookSample(
            title: "某都市文",
            intro: "都市日常",
            tags: ["都市"],
            readingStatus: .reading,
            starRating: 0,
            readChapters: 2,
            readingMinutes: 3
        )
        let weights = TasteProfileEngine.computeTagWeights(from: [deepHistory, skimmedModern])
        #expect((weights["历史"] ?? 0) > (weights["都市"] ?? 0) + 1.5)

        let fastCandidate = SearchBookResult(
            id: "fast-1",
            title: "绍宋",
            author: "榴弹怕水",
            intro: "",
            coverURL: nil,
            bookURL: "https://fast.example/1",
            tocURL: "",
            latestChapter: "第800章",
            sourceName: "极速源",
            sourceIdentifier: "https://fast.example",
            sourceType: .legadoSource,
            wordCount: nil,
            kind: nil
        )
        let failedCandidate = SearchBookResult(
            id: "bad-1",
            title: "绍宋",
            author: "榴弹怕水",
            intro: "",
            coverURL: nil,
            bookURL: "https://bad.example/1",
            tocURL: "",
            latestChapter: "第800章",
            sourceName: "失效源",
            sourceIdentifier: "https://bad.example",
            sourceType: .legadoSource,
            wordCount: nil,
            kind: nil
        )
        let records: [String: BookSourceHealthRecord] = [
            "https://fast.example": BookSourceHealthRecord(
                sourceURL: "https://fast.example",
                latencyMs: 280,
                tier: .fast,
                lastError: nil,
                resultCount: 5,
                successCount: 10,
                failCount: 0,
                lastCheckedAt: .now
            ),
            "https://bad.example": BookSourceHealthRecord(
                sourceURL: "https://bad.example",
                latencyMs: nil,
                tier: .failed,
                lastError: "timeout",
                resultCount: 0,
                successCount: 0,
                failCount: 5,
                lastCheckedAt: .now
            )
        ]
        let ranked = SourceSwitchRanker.rank(
            candidates: [(failedCandidate, 500), (fastCandidate, 500)],
            targetTitle: "绍宋",
            targetAuthor: "榴弹怕水",
            currentSourceURL: "https://other.example",
            currentBookURL: "https://other.example/1",
            healthRecords: records
        )
        #expect(ranked.first?.item.sourceIdentifier == "https://fast.example")
        #expect((ranked.first?.score ?? 0) > (ranked.last?.score ?? 0) + 20)
    }

    @Test func bookReadingProfileDecodesLegacyJSONAndPreservesSceneFields() throws {
        let profile = BookReadingProfile(
            fontFamily: .songti,
            ttsCustomHTTPProfileID: "mimo-1",
            preferredAmbientSoundID: AmbientSoundItem.builtInNightRainID
        )
        let data = try JSONEncoder().encode(profile)
        let decoded = try JSONDecoder().decode(BookReadingProfile.self, from: data)
        #expect(decoded.ttsCustomHTTPProfileID == "mimo-1")
        #expect(decoded.preferredAmbientSoundID == AmbientSoundItem.builtInNightRainID)
    }

    @Test @MainActor func ttsPreloadSettingsClampBoundsAndScaleMemoryCache() {
        let suite = "test.tts.preload.bounds.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let oldLookahead = UserDefaults.standard.object(forKey: TTSPlayer.Keys.prefetchLookaheadCount)
        let oldChapters = UserDefaults.standard.object(forKey: TTSPlayer.Keys.offlinePreloadChapterCount)
        defer {
            if let oldLookahead { UserDefaults.standard.set(oldLookahead, forKey: TTSPlayer.Keys.prefetchLookaheadCount) }
            else { UserDefaults.standard.removeObject(forKey: TTSPlayer.Keys.prefetchLookaheadCount) }
            if let oldChapters { UserDefaults.standard.set(oldChapters, forKey: TTSPlayer.Keys.offlinePreloadChapterCount) }
            else { UserDefaults.standard.removeObject(forKey: TTSPlayer.Keys.offlinePreloadChapterCount) }
        }

        let player = TTSPlayer(engineConfig: TTSEngineConfigStore(defaults: defaults))
        player.prefetchLookaheadCount = 12
        #expect(player.prefetchLookaheadCount == 12)
        #expect(player.maxCachedClips == 36)
        player.prefetchLookaheadCount = 99
        #expect(player.prefetchLookaheadCount == 12)
        player.prefetchLookaheadCount = 0
        #expect(player.prefetchLookaheadCount == 1)

        player.offlinePreloadChapterCount = 5
        #expect(player.offlinePreloadChapterCount == 5)
        player.offlinePreloadChapterCount = 50
        #expect(player.offlinePreloadChapterCount == 10)
    }

    @Test func readerSwipeUpExitPolicyRespectsZonesAndThresholds() {
        let bounds = CGSize(width: 390, height: 844)

        // Left-edge brightness strip must be excluded.
        #expect(!ReaderSwipeUpExitPolicy.shouldBegin(
            location: CGPoint(x: 20, y: 600),
            bounds: bounds,
            velocity: CGPoint(x: 0, y: -400),
            restrictToBottomZone: false
        ))

        // Horizontal page turn must be rejected.
        #expect(!ReaderSwipeUpExitPolicy.shouldBegin(
            location: CGPoint(x: 200, y: 500),
            bounds: bounds,
            velocity: CGPoint(x: -500, y: -120),
            restrictToBottomZone: false
        ))

        // Paged mode allows mid-screen upward swipe.
        #expect(ReaderSwipeUpExitPolicy.shouldBegin(
            location: CGPoint(x: 200, y: 500),
            bounds: bounds,
            velocity: CGPoint(x: 20, y: -350),
            restrictToBottomZone: false
        ))

        // Vertical scroll mode rejects mid-screen swipe, allows bottom-zone swipe.
        #expect(!ReaderSwipeUpExitPolicy.shouldBegin(
            location: CGPoint(x: 200, y: 500),
            bounds: bounds,
            velocity: CGPoint(x: 0, y: -350),
            restrictToBottomZone: true
        ))
        #expect(ReaderSwipeUpExitPolicy.shouldBegin(
            location: CGPoint(x: 200, y: 780),
            bounds: bounds,
            velocity: CGPoint(x: 0, y: -350),
            restrictToBottomZone: true
        ))

        // Trigger distance & brisk flick thresholds.
        #expect(!ReaderSwipeUpExitPolicy.shouldTriggerExit(
            translation: CGPoint(x: 0, y: -40),
            velocity: CGPoint(x: 0, y: -200)
        ))
        #expect(ReaderSwipeUpExitPolicy.shouldTriggerExit(
            translation: CGPoint(x: 10, y: -96),
            velocity: CGPoint(x: 0, y: -120)
        ))
        #expect(ReaderSwipeUpExitPolicy.shouldTriggerExit(
            translation: CGPoint(x: 5, y: -58),
            velocity: CGPoint(x: 0, y: -760)
        ))
    }

    @Test func dialogueSplitterCoalescesMicroRepliesAndMergesSameVoiceSegments() {
        // Ultra-short 1–4 char replies adjacent to narration fold back into narration (1 segment instead of 4!).
        let microLine = "赵玖点头道：“好。”林景默躬身：“是。”"
        #expect(TTSDialogueSplitter.attributedSegments(in: microLine, knownCharacters: ["赵玖", "林景默"]) == nil)

        // Longer genuine multi-character dialogue stays properly split with speakers preserved.
        let realLine = "赵玖淡淡道：“此事关系重大，不可轻举妄动。”林景默笑道：“官家所言极是，臣这便去办。”"
        let segs = TTSDialogueSplitter.attributedSegments(in: realLine, knownCharacters: ["赵玖", "林景默"])
        #expect(segs != nil)
        let dialogues = (segs ?? []).filter { $0.role == .dialogue }
        #expect(dialogues.count == 2)
        #expect(dialogues[0].speakerName == "赵玖")
        #expect(dialogues[1].speakerName == "林景默")

        // Consecutive segments with the exact same role+speaker coalesce into one synthesis request.
        let merged = TTSDialogueSplitter.coalesceMicroSegments([
            TTSDialogueSegment(role: .dialogue, text: "“第一句。”", speakerName: "赵玖"),
            TTSDialogueSegment(role: .dialogue, text: "“第二句。”", speakerName: "赵玖")
        ])
        #expect(merged.count == 1)
        #expect(merged[0].speakerName == "赵玖")
    }

    @Test @MainActor func doubleBufferedNextClipPrePreparesAndReusesClipWithoutRebuild() async throws {
        @MainActor
        final class TrackingClip: TTSAudioClip {
            var rate: Float = 1.0
            var volume: Float = 1.0
            var onFinish: ((Bool) -> Void)?
            var prepareCount = 0
            var playCount = 0
            let payload: Data
            init(payload: Data) { self.payload = payload }
            func prepareToPlay() { prepareCount += 1 }
            func play() -> Bool { playCount += 1; return true }
            func pause() {}
            func stop() { onFinish = nil }
        }

        let suite = "test.tts.doublebuf.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let configStore = TTSEngineConfigStore(defaults: defaults)
        configStore.activeEngine = .customHTTP
        configStore.customHTTP = CustomHTTPTTSConfig(
            name: "MiMo-测试",
            htmlScript: "<html><script></script></html>"
        )

        let token = UUID().uuidString.prefix(8)
        let p0 = "首段-\(token)"
        let p1 = "次段-\(token)"
        var createdClips: [TrackingClip] = []

        var env = TTSPlaybackEnvironment()
        env.audioSession = TTSAudioSession(activate: {}, deactivate: {})
        env.makeClip = { data in
            let c = TrackingClip(payload: data)
            createdClips.append(c)
            return c
        }
        env.synthesize = { text, _, _ in Data(text.utf8) }

        let player = TTSPlayer(engineConfig: configStore, environment: env)
        defer { player.stop() }
        player.start(bookTitle: "绍宋", chapterTitle: "", text: "\(p0)\n\(p1)")

        // Wait for p0 playing and p1 prefetched + pre-prepared.
        for _ in 0..<60 {
            if player.isPlaying && createdClips.count >= 2 && createdClips[1].prepareCount == 1 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(createdClips.count == 2)
        #expect(createdClips[1].prepareCount == 1)
        #expect(createdClips[1].playCount == 0)

        // Advance to p1: must reuse the pre-prepared clip instead of calling makeClip a 3rd time!
        createdClips[0].onFinish?(true)
        for _ in 0..<40 {
            if player.currentParagraphIndex == 1 && createdClips[1].playCount == 1 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(createdClips.count == 2)
        #expect(createdClips[1].playCount == 1)
    }
}
