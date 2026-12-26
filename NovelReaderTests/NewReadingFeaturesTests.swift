import AVFoundation
import Foundation
import SwiftData
import XCTest
@testable import NovelReader

@MainActor
final class NewReadingFeaturesTests: XCTestCase {
    nonisolated(unsafe) private var tempDirs: [URL] = []
    nonisolated(unsafe) private var suiteNames: [String] = []

    override func tearDown() {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        for name in suiteNames {
            UserDefaults.standard.removePersistentDomain(forName: name)
        }
        tempDirs.removeAll()
        suiteNames.removeAll()
        super.tearDown()
    }

    private func makeIsolatedDefaults() -> UserDefaults {
        let name = "NewReadingFeaturesTests.\(UUID().uuidString)"
        suiteNames.append(name)
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("NovelReaderFeatTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    // MARK: - 1. Per-Book Reading Profile

    func testPerBookReadingProfileIsolatesTypographyScriptPurifyAndTTSVoice() throws {
        let defaults = makeIsolatedDefaults()
        let settings = ReaderSettingsStore(defaults: defaults)
        settings.fontSize = 19
        settings.pageTurnMode = .curl
        settings.chineseScriptMode = .original

        let bookA = UUID()
        let bookB = UUID()

        // Enabling profile for Book A snapshots globals and routes scoped mutations only to Book A.
        settings.activateBookScope(bookA)
        settings.setBookProfileEnabled(true, for: bookA)
        settings.fontSize = 24
        settings.pageTurnMode = .vertical
        settings.chineseScriptMode = .traditional
        settings.updateBookProfile(for: bookA) {
            $0.replaceRulesEnabled = false
            $0.ttsEdgeVoiceID = "zh-CN-YunxiNeural"
        }

        // Book A resolves its overrides even after scope switches to Book B.
        settings.activateBookScope(bookB)
        XCTAssertEqual(settings.fontSize, 19)
        XCTAssertEqual(settings.pageTurnMode, .curl)
        XCTAssertEqual(settings.chineseScriptMode, .original)
        XCTAssertTrue(settings.replaceRulesEnabled(for: bookB))

        XCTAssertEqual(settings.typographyConfig(forBookID: bookA, bookTitle: "诗集").fontSize, 24)
        XCTAssertEqual(settings.typographyConfig(forBookID: bookB, bookTitle: "网文").fontSize, 19)
        XCTAssertEqual(settings.effectivePageTurnMode(for: bookA), .vertical)
        XCTAssertEqual(settings.effectivePageTurnMode(for: bookB), .curl)
        XCTAssertEqual(settings.chineseScriptMode(for: bookA), .traditional)
        XCTAssertFalse(settings.replaceRulesEnabled(for: bookA))
        XCTAssertEqual(settings.bookProfile(for: bookA)?.ttsEdgeVoiceID, "zh-CN-YunxiNeural")

        // Persists across fresh ReaderSettingsStore instance.
        let reloaded = ReaderSettingsStore(defaults: defaults)
        XCTAssertTrue(reloaded.hasBookProfile(for: bookA))
        XCTAssertFalse(reloaded.hasBookProfile(for: bookB))
        XCTAssertEqual(reloaded.typographyConfig(forBookID: bookA, bookTitle: "诗集").fontSize, 24)
        XCTAssertEqual(reloaded.bookProfile(for: bookA)?.ttsEdgeVoiceID, "zh-CN-YunxiNeural")

        // Disabling profile restores Book A to global settings cleanly.
        reloaded.setBookProfileEnabled(false, for: bookA)
        XCTAssertFalse(reloaded.hasBookProfile(for: bookA))
        XCTAssertEqual(reloaded.typographyConfig(forBookID: bookA, bookTitle: "诗集").fontSize, 19)
        XCTAssertTrue(reloaded.replaceRulesEnabled(for: bookA))
    }

    // MARK: - 2. Ambient Soundscape Synth, Lifecycle, and `.qtheme` Bundling

    func testProceduralAmbientSynthProducesValidSeamlessWAVHeaders() throws {
        for item in AmbientSoundItem.builtInItems {
            let wav = try XCTUnwrap(ProceduralAmbientSynth.synthesizeWAVData(for: item.kind))
            XCTAssertGreaterThan(wav.count, 44)
            XCTAssertEqual(String(data: wav.prefix(4), encoding: .ascii), "RIFF")
            XCTAssertEqual(String(data: wav[8..<12], encoding: .ascii), "WAVE")

            // Verify RMS normalization produces clearly audible signal (~0.18-0.24 RMS) and AVAudioPlayer decodes cleanly.
            let sampleCount = (wav.count - 44) / 2
            var sumSq = 0.0
            wav.withUnsafeBytes { raw in
                let pcm = raw.baseAddress!.advanced(by: 44).assumingMemoryBound(to: Int16.self)
                for i in 0..<sampleCount {
                    let s = Double(Int16(littleEndian: pcm[i])) / 32767.0
                    sumSq += s * s
                }
            }
            let rms = sqrt(sumSq / Double(max(sampleCount, 1)))
            XCTAssertGreaterThan(rms, 0.12, "\(item.name) synthesized RMS too quiet: \(rms)")

            let player = try AVAudioPlayer(data: wav, fileTypeHint: AVFileType.wav.rawValue)
            XCTAssertGreaterThan(player.duration, 7.5)
        }
    }

    func testAmbientPlayerActivatesWhenEnabledDuringTTSOrControlPanel() throws {
        let dir = try makeTempDir()
        let defaults = makeIsolatedDefaults()
        let store = AmbientSoundStore(defaults: defaults, directoryURL: dir)
        let player = AmbientSoundPlayer(store: store)

        // TTS starts before white noise is enabled -> enabling white noise must immediately activate playback.
        player.setTTSPlaybackActive(true)
        XCTAssertFalse(player.shouldPlay)
        player.setEnabled(true)
        XCTAssertTrue(player.shouldPlay)

        // Stopping TTS outside reader stops ambient unless control panel is open.
        player.setTTSPlaybackActive(false)
        XCTAssertFalse(player.shouldPlay)

        // Opening AmbientSoundSubpageView outside ReaderView while enabled plays immediately, stops on dismiss.
        player.setControlPanelOpen(true)
        XCTAssertTrue(player.shouldPlay)
        player.setControlPanelOpen(false)
        XCTAssertFalse(player.shouldPlay)
        player.setEnabled(false)
    }

    func testAmbientStoreThemeBindingAndQThemeRoundTripWithoutAutoEnablingAudio() throws {
        let dirA = try makeTempDir()
        let dirB = try makeTempDir()
        let defaultsA = makeIsolatedDefaults()
        let defaultsB = makeIsolatedDefaults()

        let storeA = AmbientSoundStore(defaults: defaultsA, directoryURL: dirA)
        let storeB = AmbientSoundStore(defaults: defaultsB, directoryURL: dirB)
        XCTAssertFalse(storeA.isEnabled)

        // Import a synthetic custom WAV clip into storeA and bind to a custom ThemePack.
        let wavData = try XCTUnwrap(ProceduralAmbientSynth.synthesizeWAVData(for: .builtInOceanWave))
        let sourceWav = dirA.appendingPathComponent("grand_line_sea.wav")
        try wavData.write(to: sourceWav)
        let customSound = try storeA.importAudio(from: sourceWav, displayName: "伟大航路海浪")

        var pack = ThemePack.builtInPacks[0]
        pack = ThemePack(id: "pack.grandline", name: "伟大航路", isBuiltIn: false)
        storeA.bindSound(customSound.id, forThemePackID: pack.id)
        XCTAssertEqual(storeA.resolvedSound(forThemePackID: pack.id).id, customSound.id)

        // Switching themes never flips master `isEnabled` on unexpectedly (user A2 choice).
        let player = AmbientSoundPlayer(store: storeA)
        player.setReaderActive(true, themePackID: pack.id)
        XCTAssertFalse(storeA.isEnabled)
        XCTAssertFalse(player.shouldPlay)

        // Export `.qtheme` archive with bundled `ambient/*` audio and import into clean storeB.
        let assetDirA = try makeTempDir()
        let assetDirB = try makeTempDir()
        let assetStoreA = ThemeAssetStore(directoryURL: assetDirA)
        let assetStoreB = ThemeAssetStore(directoryURL: assetDirB)

        let exportBundle = ThemeArchiveExportBundle(
            ambientAudioURL: storeA.audioFileURL(for: customSound),
            ambientAudioName: customSound.name
        )
        let archiveURL = try ThemeArchiveService.exportArchive(
            pack: pack,
            assetStore: assetStoreA,
            bundle: exportBundle,
            outputDirectory: dirA
        )
        defer { try? FileManager.default.removeItem(at: archiveURL) }

        let imported = try ThemeArchiveService.importArchiveBundle(
            from: archiveURL,
            assetStore: assetStoreB,
            ambientStore: storeB
        )
        XCTAssertEqual(imported.importedAmbientName, "伟大航路海浪")
        XCTAssertTrue(imported.extrasSummaryText?.contains("环境音「伟大航路海浪」") == true)

        let boundAfterImport = storeB.resolvedSound(forThemePackID: imported.pack.id)
        XCTAssertFalse(boundAfterImport.isBuiltIn)
        XCTAssertEqual(boundAfterImport.name, "伟大航路海浪")
        XCTAssertNotNil(storeB.audioFileURL(for: boundAfterImport))
        XCTAssertFalse(storeB.isEnabled)
    }

    // MARK: - 3. Batch Notes Export (Obsidian Markdown + Safe Standalone HTML)

    func testNotesExportRendersObsidianFrontmatterReadingOrderAndEscapedHTML() throws {
        let bookID = UUID()
        let t0 = Date(timeIntervalSince1970: 1_765_000_000)
        let entries = [
            NotesExportEntry(
                id: UUID(),
                bookID: bookID,
                bookTitle: "长安夜雨",
                author: "青衫客",
                chapterIndex: 2,
                chapterTitle: "第三章 朱雀灯",
                paragraphIndex: 4,
                excerpt: "雨落青瓦，灯影微斜。",
                note: "意境极佳 <script>alert(1)</script>",
                highlightColorHex: HighlightInkColor.cinnabar.hex,
                createdAt: t0.addingTimeInterval(60)
            ),
            NotesExportEntry(
                id: UUID(),
                bookID: bookID,
                bookTitle: "长安夜雨",
                author: "青衫客",
                chapterIndex: 0,
                chapterTitle: "第一章 初雪",
                paragraphIndex: 1,
                excerpt: "风起长安道。",
                note: "",
                highlightColorHex: HighlightInkColor.allCases.last?.hex ?? HighlightInkColor.cinnabar.hex,
                createdAt: t0
            )
        ]

        let md = NotesExportService.renderObsidianMarkdown(entries: entries, generatedAt: t0)
        XCTAssertTrue(md.hasPrefix("---\n"))
        XCTAssertTrue(md.contains("notes_count: 2"))
        // Sorted in reading order: Chapter 0 appears before Chapter 2
        let ch1Range = try XCTUnwrap(md.range(of: "### 第一章 初雪"))
        let ch3Range = try XCTUnwrap(md.range(of: "### 第三章 朱雀灯"))
        XCTAssertLessThan(ch1Range.lowerBound, ch3Range.lowerBound)
        XCTAssertTrue(md.contains("> 雨落青瓦，灯影微斜。"))
        XCTAssertTrue(md.contains("- **批注**：意境极佳"))

        let html = NotesExportService.renderStandaloneHTML(entries: entries, generatedAt: t0)
        XCTAssertTrue(html.contains("<!doctype html>"))
        XCTAssertFalse(html.contains("<script>alert(1)</script>"))
        XCTAssertTrue(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))

        let outDir = try makeTempDir()
        let mdURL = try NotesExportService.writeExportFile(content: md, filenameBase: "长安/夜雨", fileExtension: "md", directory: outDir)
        XCTAssertEqual(mdURL.pathExtension, "md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: mdURL.path))
    }

    // MARK: - 4. Book Completion Summary & Serial vs Completed Trigger Policy

    func testBookCompletionSummaryDistinguishesLocalOrCompletedFromOngoingSerial() throws {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, ReadingSession.self, LocalReaderNote.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let context = container.mainContext

        let localBook = Book(
            title: "沧元图",
            author: "我吃西红柿",
            sourceType: .localTXT,
            sourceIdentifier: "local",
            bookURL: "cyt.txt",
            totalChapters: 2
        )
        let ch1 = Chapter(index: 0, title: "第一章", url: "", cachedContent: String(repeating: "文", count: 3000), book: localBook)
        let ch2 = Chapter(index: 1, title: "第二章", url: "", cachedContent: String(repeating: "字", count: 2500), book: localBook)
        localBook.chapters = [ch1, ch2]
        context.insert(localBook)
        context.insert(ReadingSession(bookID: localBook.id, bookTitle: localBook.title, dayKey: "2026-12-10", durationSeconds: 3900))
        context.insert(LocalReaderNote(bookID: localBook.id, chapterIndex: 0, paragraphIndex: 1, paragraphExcerpt: "此心光明，亦复何言。", content: "名句", bookTitle: localBook.title, chapterTitle: "第一章"))
        try context.save()

        let localSummary = BookCompletionSummary.build(for: localBook, modelContext: context)
        XCTAssertTrue(localSummary.isCompletedBook)
        XCTAssertEqual(localSummary.formattedDuration, "1 小时 5 分")
        XCTAssertEqual(localSummary.wordCount, 5500)
        XCTAssertFalse(localSummary.isWordCountEstimated)
        XCTAssertEqual(localSummary.notesCount, 1)
        XCTAssertEqual(localSummary.featuredQuote, "此心光明，亦复何言。")

        let serialOnlineBook = Book(
            title: "神通者",
            author: "天蚕土豆",
            intro: "连载中，每日更新。",
            sourceType: .legadoSource,
            sourceIdentifier: "https://fqgo.qimo.host",
            bookURL: "https://fqgo.qimo.host/detail?book_id=1",
            totalChapters: 120
        )
        XCTAssertFalse(BookCompletionSummary.isLikelyCompletedBook(serialOnlineBook))

        let completedOnlineBook = Book(
            title: "诡秘之主",
            author: "爱潜水的乌贼",
            intro: "已完结经典奇幻。",
            sourceType: .legadoSource,
            sourceIdentifier: "https://example.com",
            bookURL: "https://example.com/1",
            totalChapters: 1400
        )
        XCTAssertTrue(BookCompletionSummary.isLikelyCompletedBook(completedOnlineBook))
    }
}
