import Foundation
import Testing
import UIKit
@testable import NovelReader

struct AppOptimizationTests {
    @Test func coverRequestParsesLegadoInlineHeadersAndProtocolRelativeURLs() {
        let legadoURL = #"https://img.example.com/book/42.jpg,{"headers":{"Referer":"https://book.example.com/detail","User-Agent":"CustomUA/1.0"}}"#
        let parsed = CoverImageCache.parseCoverRequest(legadoURL)
        #expect(parsed != nil)
        #expect(parsed?.url.absoluteString == "https://img.example.com/book/42.jpg")
        #expect(parsed?.headers["Referer"] == "https://book.example.com/detail")
        #expect(parsed?.headers["User-Agent"] == "CustomUA/1.0")

        let protoRelative = CoverImageCache.parseCoverRequest("//cdn.qidian.com/cover/1.jpg")
        #expect(protoRelative?.url.absoluteString == "https://cdn.qidian.com/cover/1.jpg")
        #expect(protoRelative?.headers["Referer"] == "https://cdn.qidian.com/")
        #expect(!(protoRelative?.headers["User-Agent"]?.isEmpty ?? true))

        #expect(CoverImageCache.parseCoverRequest("javascript:void(0)") == nil)
    }

    @Test func coverImageDiskCacheTracksAndClearsSize() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CoverCacheTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cache = CoverImageCache(directory: tempDir)
        #expect(cache.diskCacheSizeBytes() == 0)

        let payload = Data(repeating: 0xAB, count: 4096)
        try payload.write(to: cache.diskURL(for: "https://example.com/cover.jpg"))
        #expect(cache.diskCacheSizeBytes() == 4096)

        cache.clearCache()
        #expect(cache.diskCacheSizeBytes() == 0)
    }

    @Test func aggregatedSearchMergesDuplicateBooksAndRanksExactTitleFirst() {
        let items: [SearchBookResult] = [
            SearchBookResult(
                id: "1",
                title: "绍宋：穿越大宋",
                author: "路人甲",
                intro: "番外同人",
                coverURL: nil,
                bookURL: "https://src-a.test/book/1",
                tocURL: "",
                latestChapter: "第10章",
                sourceName: "书源 A",
                sourceIdentifier: "https://src-a.test",
                sourceType: .legadoSource
            ),
            SearchBookResult(
                id: "2",
                title: "绍宋",
                author: "作者：榴弹怕水",
                intro: "短简介",
                coverURL: nil,
                bookURL: "https://src-a.test/book/2",
                tocURL: "",
                latestChapter: "第100章",
                sourceName: "书源 A",
                sourceIdentifier: "https://src-a.test",
                sourceType: .legadoSource
            ),
            SearchBookResult(
                id: "3",
                title: "《绍宋》",
                author: "榴弹怕水",
                intro: "绍者，一曰继；二曰导。公元1127年，北宋灭亡后的全新历史画卷。",
                coverURL: "https://img.src-b.test/shaosong.jpg",
                bookURL: "https://src-b.test/book/99",
                tocURL: "",
                latestChapter: "第560章 终章",
                sourceName: "书源 B",
                sourceIdentifier: "https://src-b.test",
                sourceType: .legadoSource
            ),
            // Exact duplicate of source B entry should be deduplicated
            SearchBookResult(
                id: "4",
                title: "绍宋",
                author: "榴弹怕水",
                intro: "重复条目",
                coverURL: "https://img.src-b.test/shaosong.jpg",
                bookURL: "https://src-b.test/book/99",
                tocURL: "",
                latestChapter: nil,
                sourceName: "书源 B",
                sourceIdentifier: "https://src-b.test",
                sourceType: .legadoSource
            )
        ]

        let aggregated = AggregatedSearchBook.aggregate(items, keyword: "绍宋")
        #expect(aggregated.count == 2)

        // Exact title match "绍宋" must come first and merge both sources
        #expect(aggregated[0].sourceCount == 2)
        #expect(aggregated[0].primary.sourceIdentifier == "https://src-b.test")
        #expect(aggregated[0].coverURL == "https://img.src-b.test/shaosong.jpg")
        #expect(aggregated[0].intro.contains("1127"))
        #expect(aggregated[1].title == "绍宋：穿越大宋")
    }

    @Test func epubExtractorHandlesDivOnlyParagraphsBrAndNestedBlockquoteWithoutDuplication() throws {
        let html = """
        <html><body>
          <div class="chapter">
            <div>第一段正文<br/>第二段折行</div>
            <div>第三段独立段落</div>
            <blockquote><p>引用独白段落</p></blockquote>
          </div>
        </body></html>
        """
        let extracted = try LocalEPUBProvider.extractPlainText(fromXHTML: html)
        let lines = extracted.split(separator: "\n").map(String.init)
        #expect(lines == ["第一段正文", "第二段折行", "第三段独立段落", "引用独白段落"])
    }

    @Test func txtIncrementalCursorChapterSplitProducesExactUTF8ByteOffsets() {
        var chunks: [String] = []
        for i in 1...400 {
            chunks.append("第\(i)章 风起云涌\n这里是第\(i)章的中文正文内容，测试游标字节偏移精度。\n")
        }
        let fullText = chunks.joined()
        let utf8Bytes = Array(fullText.utf8)

        let chapters = LocalTXTProvider.splitChapters(utf8Text: fullText)
        #expect(chapters.count == 400)

        for idx in [0, 1, 199, 399] {
            let meta = chapters[idx]
            let start = Int(meta.byteOffset)
            let end = start + meta.byteLength
            #expect(start >= 0 && end <= utf8Bytes.count)
            let slice = String(decoding: utf8Bytes[start..<end], as: UTF8.self)
            #expect(slice.hasPrefix("第\(idx + 1)章 风起云涌"))
            #expect(slice.contains("这里是第\(idx + 1)章的中文正文内容"))
        }
    }

    @Test func legadoAudioStreamParserHandlesInlineHeadersHTMLAudioAndHLS() {
        let withHeaders = #"https://cdn.audio.test/ep01.mp3,{"headers":{"Referer":"https://ting.test/book/1"}}"#
        let parsed1 = LegadoProvider.parseAudioStreamSpec(withHeaders, baseUrl: "https://ting.test")
        #expect(parsed1?.url.absoluteString == "https://cdn.audio.test/ep01.mp3")
        #expect(parsed1?.headers["Referer"] == "https://ting.test/book/1")

        let htmlAudio = #"<div class="player"><audio controls src="https://stream.test/ch2.m3u8?token=abc&amp;t=1"></audio></div>"#
        let parsed2 = LegadoProvider.parseAudioStreamSpec(htmlAudio, baseUrl: "https://stream.test")
        #expect(parsed2?.url.absoluteString == "https://stream.test/ch2.m3u8?token=abc&t=1")

        let protoRel = "//media.test/ep3.m4a"
        let parsed3 = LegadoProvider.parseAudioStreamSpec(protoRel, baseUrl: "https://media.test")
        #expect(parsed3?.url.absoluteString == "https://media.test/ep3.m4a")
    }

    @Test func localAudioHelpersValidateExtensionsAndFormatDurations() {
        #expect(LocalAudioProvider.isSupportedAudioURL(URL(fileURLWithPath: "/tmp/01.mp3")))
        #expect(LocalAudioProvider.isSupportedAudioURL(URL(fileURLWithPath: "/tmp/book.M4B")))
        #expect(LocalAudioProvider.isSupportedAudioURL(URL(fileURLWithPath: "/tmp/track.flac")))
        #expect(!LocalAudioProvider.isSupportedAudioURL(URL(fileURLWithPath: "/tmp/novel.txt")))
        #expect(!LocalAudioProvider.isSupportedAudioURL(URL(fileURLWithPath: "/tmp/source.json")))

        #expect(LocalAudioProvider.formatDuration(0) == "00:00")
        #expect(LocalAudioProvider.formatDuration(125) == "02:05")
        #expect(LocalAudioProvider.formatDuration(3665) == "1:01:05")

        let audioSource = LegadoBookSource(bookSourceUrl: "https://a.test", bookSourceName: "有声源", bookSourceType: 1)
        #expect(audioSource.isAudioSource)
        #expect(!audioSource.hasExploreRules)
    }

    @Test func audioEpisodeCacheStoresListsSizesAndClearsCleanly() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AudioCacheTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        #expect(AudioEpisodeCache.isCacheableSingleFileStream(URL(string: "https://cdn.test/ep1.mp3")!))
        #expect(AudioEpisodeCache.isCacheableSingleFileStream(URL(string: "https://cdn.test/ep2.m4a")!))
        #expect(!AudioEpisodeCache.isCacheableSingleFileStream(URL(string: "https://cdn.test/live.m3u8")!))

        let cache = AudioEpisodeCache(directory: tempDir)
        let bookID = UUID()
        let folder = cache.bookFolder(for: bookID)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let ep3 = folder.appendingPathComponent("ep_00003.mp3")
        try Data(repeating: 0x11, count: 8192).write(to: ep3)

        #expect(cache.cachedFileURL(bookID: bookID, chapterIndex: 3) == ep3)
        #expect(cache.cachedFileURL(bookID: bookID, chapterIndex: 4) == nil)
        #expect(cache.cachedIndices(for: bookID) == [3])
        #expect(cache.diskCacheSizeBytes() == 8192)

        cache.clearCache(for: bookID)
        #expect(cache.cachedIndices(for: bookID).isEmpty)
        #expect(cache.diskCacheSizeBytes() == 0)
    }

    @Test @MainActor func ttsPlayerSkipIntroOutroBoundsAndVoiceBoostToggleWork() {
        let player = TTSPlayer()
        player.currentBookSkipIntro = 120
        #expect(player.currentBookSkipIntro == 120)
        player.currentBookSkipIntro = 240
        #expect(player.currentBookSkipIntro == 180)
        player.currentBookSkipIntro = -10
        #expect(player.currentBookSkipIntro == 0)

        player.currentBookSkipOutro = 25
        #expect(player.currentBookSkipOutro == 25)

        let originalBoost = player.voiceBoostEnabled
        player.voiceBoostEnabled = !originalBoost
        #expect(player.voiceBoostEnabled == !originalBoost)
        player.voiceBoostEnabled = originalBoost
    }

    @Test func stabilityGuardsBoundCSSRecursionAndSVGPixelSize() {
        // Deeply nested @media blocks must terminate cleanly without stack overflow.
        let nested = String(repeating: "@media (prefers-color-scheme: dark) { ", count: 64)
            + ".chapter-title { color: #ff0000; }"
            + String(repeating: " }", count: 64)
        let parsed = ReaderCSSStyleSheet.parse(nested, defaultScope: .chapterTitle)
        #expect(parsed.rules.isEmpty)

        // @3x SVG rasterization must stay capped in physical pixels (<= 1024px per side).
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><rect width="100" height="100" fill="currentColor"/></svg>"#
        let img = ReaderSVGRenderer.shared.rasterize(
            xml: svg,
            size: CGSize(width: 2048, height: 2048),
            tokens: ReaderSVGRenderer.ColorTokens(currentColorHex: "#111111", accentHex: "#007AFF", inkHex: "#111111", secondaryInkHex: "#666666", paperHex: "#FFFFFF"),
            scale: 3.0
        )
        #expect(img != nil)
        if let cg = img?.cgImage {
            #expect(cg.width <= 1024)
            #expect(cg.height <= 1024)
        }
    }

    @Test @MainActor func launchAnimationStoreRejectsOversizedVideoFileWithoutLoadingIntoRAM() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LaunchVideoGuard-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suiteName = "LaunchVideoGuard-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = LaunchAnimationStore(defaults: defaults, directoryURL: tempDir)
        let sparseVideo = tempDir.appendingPathComponent("huge.mp4")
        FileManager.default.createFile(atPath: sparseVideo.path, contents: nil)
        let handle = try FileHandle(forWritingTo: sparseVideo)
        try handle.truncate(atOffset: UInt64(LaunchAnimationStore.maxVideoBytes + 1024))
        try handle.close()

        var didThrowTooLarge = false
        do {
            _ = try store.importVideoFile(at: sparseVideo, fileExtension: "mp4", name: "超大视频")
        } catch LaunchAnimationError.fileTooLarge {
            didThrowTooLarge = true
        }
        #expect(didThrowTooLarge)
    }

    @Test func tabTransitionDirectionMatchesPrimaryOrderAndVerticalSearch() {
        #expect(MainTabView.transitionDirection(from: .bookshelf, to: .discover) == 1)
        #expect(MainTabView.transitionDirection(from: .bookshelf, to: .settings) == 1)
        #expect(MainTabView.transitionDirection(from: .settings, to: .journal) == -1)
        #expect(MainTabView.transitionDirection(from: .aiCompanion, to: .bookshelf) == -1)
        #expect(MainTabView.transitionDirection(from: .discover, to: .discover) == 0)
        #expect(MainTabView.transitionDirection(from: .bookshelf, to: .search) == 0)
        #expect(MainTabView.transitionDirection(from: .search, to: .aiCompanion) == 0)
    }

    @Test @MainActor func bookTransitionStoreAnchorsAndRevealsBeforeCompletingClose() {
        #expect(BookshelfLayoutMode(rawValue: "deskFlatLay") == nil)
        #expect(!BookshelfLayoutMode.allCases.contains { $0.displayName == "俯视书桌" })

        #expect(BookTransitionOverlayStore.inferredLandingStyle(for: "spine-1", anchor: nil) == .spine3D)
        #expect(BookTransitionOverlayStore.inferredLandingStyle(for: "kaleidoscope-1", anchor: nil) == .kaleidoscope)
        #expect(BookTransitionOverlayStore.inferredLandingStyle(for: "crate-1", anchor: nil) == .dropIntoSlot)
        #expect(BookTransitionOverlayStore.inferredLandingStyle(for: "card-1", anchor: nil) == .dropIntoSlot)
        #expect(BookTransitionOverlayStore.inferredLandingStyle(for: "plank-spine-1", anchor: nil) == .standingSpine)
        #expect(BookTransitionOverlayStore.inferredLandingStyle(for: "arc-1", anchor: nil) == .pushForward)
        #expect(BookTransitionOverlayStore.inferredLandingStyle(for: "screen-1", anchor: nil) == .pushForward)
        #expect(BookTransitionOverlayStore.inferredLandingStyle(for: "tower-1", anchor: nil) == .pushForward)
        #expect(BookTransitionOverlayStore.inferredLandingStyle(for: "orbit-1", anchor: nil) == .pushForward)
        #expect(BookTransitionOverlayStore.inferredLandingStyle(for: "timeline-1", anchor: nil) == .pushForward)
        #expect(BookTransitionOverlayStore.inferredLandingStyle(for: "list-1", anchor: nil) == .pushForward)

        let store = BookTransitionOverlayStore()
        let book = Book(title: "绍宋", author: "榴弹怕水", sourceType: .localTXT, sourceIdentifier: "test")
        let spineSource = "spine-\(book.id)"
        let rect = CGRect(x: 92, y: 240, width: 148, height: 250)

        store.registerSlotAnchor(sourceID: spineSource, bookID: book.id, frame: rect, displayNumber: 1, landingStyle: .spine3D)
        let resolved = store.resolvedAnchor(for: spineSource, bookID: book.id)
        #expect(resolved?.frame == rect)
        #expect(resolved?.displayNumber == 1)
        #expect(resolved?.landingStyle == .spine3D)

        var didDismissReader = false
        store.startClosing(book: book, zoomSourceID: spineSource, isManga: false, to3DSpine: true) {
            didDismissReader = true
        }
        guard let requestID = store.closingRequest?.id else {
            Issue.record("Expected active closingRequest")
            return
        }
        #expect(store.hiddenClosingBookID == book.id)
        #expect(store.isClosingBlockingTouches == true)
        #expect(store.closingRequest?.anchor?.frame == rect)

        store.triggerDismissReader(for: requestID)
        #expect(didDismissReader)

        // Shelf book must reveal BEFORE the closing overlay unmounts (zero empty-slot gap).
        store.revealShelfBook(for: requestID)
        #expect(store.hiddenClosingBookID == nil)
        #expect(store.closingRequest != nil)

        store.completeClosing(for: requestID)
        #expect(store.closingRequest == nil)
        #expect(store.isClosingBlockingTouches == false)
    }

    @Test func precompiledOrnamentAndRasterFastKeyAndThumbnailWarmupHitCache() throws {
        var sc = SettingsCardThemeConfig()
        sc.decorationSVG = #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><circle cx="12" cy="12" r="9" fill="{{accent}}"/></svg>"#
        let compiled = CompiledCardSurfaceStyle.compile(
            settingsCard: sc,
            isDarkAppearance: true,
            accent: .red,
            inkPrimary: .white,
            inkSecondary: .gray,
            cardSurface: .black,
            cardBorder: .gray,
            cardBorderWidth: 1,
            cardOpacity: 0.9
        )
        #expect(compiled.precompiledOrnamentImage != nil)

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24))
        let samplePNG = renderer.pngData { ctx in
            UIColor.systemRed.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        }
        let img1 = ReaderCSSRasterImageCache.shared.image(for: samplePNG)
        let img2 = ReaderCSSRasterImageCache.shared.image(for: samplePNG)
        #expect(img1 != nil)
        #expect(img1 === img2)

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ThemeWarmupTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let assetStore = ThemeAssetStore(directoryURL: tempDir)
        let savedIcon = try assetStore.saveRawAssetData(samplePNG, preferredExtension: "png")
        #expect(assetStore.cachedThumbnail(named: savedIcon, maxPixelSize: 96) == nil)
        let warmed = assetStore.warmThumbnailSynchronously(named: savedIcon, maxPixelSize: 96)
        #expect(warmed != nil)
        #expect(assetStore.cachedThumbnail(named: savedIcon, maxPixelSize: 96) != nil)
    }
}
