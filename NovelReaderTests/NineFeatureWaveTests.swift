import Foundation
import SwiftData
import Testing
import ZIPFoundation
@testable import NovelReader

@Suite("Nine Feature Wave Tests")
struct NineFeatureWaveTests {

    @Test("Deluxe EPUB export applies ReplaceRules, groups volumes, and bundles titlepage & notes appendix")
    func testDeluxeEPUBExport() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("DeluxeEPUB-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let chapters = [
            BookExportService.ExportChapter(index: 0, title: "第一卷 山河 第一章 启程", content: "正文测试广告词继续前行。"),
            BookExportService.ExportChapter(index: 1, title: "第一卷 山河 第二章 渡河", content: "夜色沉沉，黄河涛声震耳。")
        ]
        let options = BookExportService.DeluxeEPUBOptions(
            typography: .warmPaper,
            includeTitlePage: true,
            includeNotesAppendix: true,
            groupVolumesInTOC: true,
            replaceRules: [
                ReplaceRuleSnapshot(name: "去广告", pattern: "广告词", replacement: "", isRegex: false, isEnabled: true, scope: "绍宋")
            ],
            notes: [
                BookExportService.ExportNote(chapterTitle: "第一章 启程", excerpt: "正文测试继续前行。", note: "极佳开篇", createdAt: .now)
            ]
        )

        let url = try BookExportService.exportEPUB(
            title: "绍宋",
            author: "榴弹怕水",
            intro: "南宋历史演义",
            chapters: chapters,
            coverJPEGData: Data([0xFF, 0xD8, 0xFF, 0xD9]),
            options: options,
            outputDirectory: tempDir
        )

        let archive = try Archive(url: url, accessMode: .read)
        #expect(archive["OEBPS/titlepage.xhtml"] != nil)
        #expect(archive["OEBPS/notes.xhtml"] != nil)
        #expect(archive["OEBPS/cover.jpg"] != nil)

        func readEntry(_ path: String) throws -> String {
            guard let entry = archive[path] else { return "" }
            var data = Data()
            _ = try archive.extract(entry) { data.append($0) }
            return String(decoding: data, as: UTF8.self)
        }

        let ch1 = try readEntry("OEBPS/ch_0001.xhtml")
        #expect(!ch1.contains("广告词"))
        #expect(ch1.contains("正文测试继续前行。"))

        let nav = try readEntry("OEBPS/nav.xhtml")
        #expect(nav.contains("第一卷"))
        #expect(nav.contains("notes.xhtml"))

        let notesHTML = try readEntry("OEBPS/notes.xhtml")
        #expect(notesHTML.contains("极佳开篇"))
    }

    @Test("AmbientSoundStore persists dual-track overlay & TTS ducking preference")
    @MainActor
    func testAmbientDualTrackPersistence() {
        let suite = "guanye.test.ambient.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Ambient-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = AmbientSoundStore(defaults: defaults, directoryURL: dir)
        #expect(store.duckDuringTTS == true)
        #expect(store.secondarySoundID == nil)

        store.secondarySoundID = AmbientSoundItem.builtInFireplaceID
        store.secondaryVolume = 0.65
        store.duckDuringTTS = false

        let reloaded = AmbientSoundStore(defaults: defaults, directoryURL: dir)
        #expect(reloaded.secondarySoundID == AmbientSoundItem.builtInFireplaceID)
        #expect(abs(reloaded.secondaryVolume - 0.65) < 0.001)
        #expect(reloaded.duckDuringTTS == false)
    }

    @Test("CharacterRelationGraphSheet infers Chinese semantic relation labels")
    func testCharacterRelationLabelInference() {
        #expect(CharacterRelationGraphSheet.inferRelationLabel(summaryA: "赵玖的授业师父", summaryB: "年轻弟子", aMentionsB: true, bMentionsA: false) == "师徒")
        #expect(CharacterRelationGraphSheet.inferRelationLabel(summaryA: "与金兀术势不两立的死敌", summaryB: "金军主帅", aMentionsB: true, bMentionsA: true) == "敌对")
        #expect(CharacterRelationGraphSheet.inferRelationLabel(summaryA: "结发夫妻", summaryB: "皇后", aMentionsB: true, bMentionsA: false) == "伴侣")
        #expect(CharacterRelationGraphSheet.inferRelationLabel(summaryA: "同朝为臣辅佐陛下", summaryB: "官家", aMentionsB: true, bMentionsA: false) == "君臣")
        #expect(CharacterRelationGraphSheet.inferRelationLabel(summaryA: "路人甲", summaryB: "路人乙", aMentionsB: false, bMentionsA: false) == "同章出场")
    }

    @Test("VideoSubtitleParser parses SRT and ASS with tag stripping and offset lookup")
    func testVideoSubtitleParserSRTAndASS() {
        let srt = """
        1
        00:00:01,500 --> 00:00:04,000
        <i>第一句字幕</i>
        第二行

        2
        00:00:05,000 --> 00:00:08,250
        下一段台词
        """
        let srtCues = VideoSubtitleParser.parse(srt)
        #expect(srtCues.count == 2)
        #expect(srtCues[0].text == "第一句字幕\n第二行")
        #expect(VideoSubtitleParser.activeCue(in: srtCues, at: 2.0)?.text == "第一句字幕\n第二行")
        #expect(VideoSubtitleParser.activeCue(in: srtCues, at: 4.5) == nil)
        #expect(VideoSubtitleParser.activeCue(in: srtCues, at: 4.5, offsetSeconds: 1.0)?.text == "下一段台词")

        let ass = """
        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:02.00,0:00:05.50,Default,,0,0,0,,{\\an8\\b1}城墙之下\\N风云突变
        """
        let assCues = VideoSubtitleParser.parse(ass)
        #expect(assCues.count == 1)
        #expect(assCues[0].text == "城墙之下\n风云突变")
        #expect(VideoSubtitleParser.activeCue(in: assCues, at: 3.0)?.text == "城墙之下\n风云突变")
    }

    @Test("VideoOfflineCacheService rejects HLS .m3u8 playlists cleanly")
    @MainActor
    func testVideoOfflineCacheRejectsHLS() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("VideoCache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let service = VideoOfflineCacheService(rootDirectory: dir)
        let hls = LegadoProvider.ResolvedVideoStream(
            url: URL(string: "https://example.com/live/index.m3u8")!,
            headers: [:],
            rawSpec: "https://example.com/live/index.m3u8"
        )
        do {
            _ = try await service.cacheEpisode(bookID: UUID(), episodeIndex: 0, episodeTitle: "第1集", stream: hls)
            Issue.record("Expected HLS playlist to throw hlsNotDirectDownloadable")
        } catch let error as VideoOfflineCacheService.CacheError {
            #expect(error == .hlsNotDirectDownloadable)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("BookCollectionStore persists collections and computes cross-media progress & duration")
    @MainActor
    func testBookCollectionStoreAndSummary() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Collections-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let bookText = Book(title: "绍宋", author: "榴弹怕水", sourceType: .legadoSource, sourceIdentifier: "s1", bookURL: "u1", totalChapters: 100)
        bookText.currentChapterIndex = 49
        let bookAudio = Book(title: "绍宋有声剧", author: "榴弹怕水", sourceType: .legadoAudio, sourceIdentifier: "s2", bookURL: "u2", totalChapters: 100)
        bookAudio.currentChapterIndex = 99

        let store = BookCollectionStore(storageDirectory: dir)
        let created = store.createCollection(name: "绍宋全媒介合集", tagline: "文字+有声", memberBookIDs: [bookText.id, bookAudio.id, bookText.id])
        #expect(created.memberBookIDs.count == 2)

        let reloaded = BookCollectionStore(storageDirectory: dir)
        #expect(reloaded.collections.first?.name == "绍宋全媒介合集")

        let sessions = [
            ReadingSessionSnapshot(bookID: bookText.id, bookTitle: "绍宋", dayKey: "2026-12-10", durationSeconds: 1800, activityKind: .reading),
            ReadingSessionSnapshot(bookID: bookAudio.id, bookTitle: "绍宋有声剧", dayKey: "2026-12-11", durationSeconds: 3600, activityKind: .listening)
        ]
        let summary = BookCollectionStore.summary(
            for: created,
            booksByID: [bookText.id: bookText, bookAudio.id: bookAudio],
            sessions: sessions
        )
        #expect(summary.memberCount == 2)
        #expect(summary.totalReadingMinutes == 90)
        #expect(abs(summary.averageProgress - 0.75) < 0.01)
        #expect(summary.mediaCategories.contains(.novel))
        #expect(summary.mediaCategories.contains(.audio))
    }

    @Test("SyncConflictDiffEngine detects chapter divergence and applies non-destructive incremental merge")
    @MainActor
    func testSyncConflictDiffAndIncrementalMerge() throws {
        let schema = Schema([
            Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self,
            ReplaceRule.self, ReadingSession.self, LocalReaderNote.self,
            PendingTXTRecovery.self, BookCharacterEntry.self
        ])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = container.mainContext

        let now = Date()
        let older = now.addingTimeInterval(-3600)

        let b1 = Book(title: "绍宋", author: "榴弹怕水", sourceType: .legadoSource, sourceIdentifier: "s", bookURL: "u1", totalChapters: 300)
        b1.currentChapterIndex = 10
        b1.lastReadAt = older
        let b2 = Book(title: "诡秘之主", author: "爱潜水的乌贼", sourceType: .legadoSource, sourceIdentifier: "s", bookURL: "u2", totalChapters: 500)
        b2.currentChapterIndex = 80
        b2.lastReadAt = now
        ctx.insert(b1)
        ctx.insert(b2)
        try ctx.save()

        let remoteBooks = [
            BookBackupDTO(
                id: b1.id, title: b1.title, author: b1.author, intro: "",
                sourceTypeRaw: b1.sourceType.rawValue, sourceIdentifier: "s", bookURL: "u1", tocURL: "",
                coverRemoteURL: nil, currentChapterIndex: 25, currentCharOffset: 420,
                totalChapters: 300, isPinned: false, shelfGroup: "", lastReadAt: now, bookmarks: []
            ),
            BookBackupDTO(
                id: b2.id, title: b2.title, author: b2.author, intro: "",
                sourceTypeRaw: b2.sourceType.rawValue, sourceIdentifier: "s", bookURL: "u2", tocURL: "",
                coverRemoteURL: nil, currentChapterIndex: 60, currentCharOffset: 0,
                totalChapters: 500, isPinned: false, shelfGroup: "", lastReadAt: older, bookmarks: []
            )
        ]
        let remoteNote = ReaderNoteBackupDTO(
            id: UUID(), bookID: b1.id, chapterIndex: 25, paragraphIndex: 1,
            paragraphExcerpt: "摘录", content: "云端笔记", highlightColorHex: "",
            bookTitle: b1.title, chapterTitle: "第二十六章", createdAt: now
        )
        let payload = NovelReaderBackupPayload(
            schemaVersion: NovelReaderBackupPayload.currentSchemaVersion,
            exportedAt: now,
            books: remoteBooks,
            bookSources: [],
            replaceRules: [],
            themes: nil,
            notes: [remoteNote],
            readingSessions: [],
            pendingTXTRecoveries: [],
            preferences: nil
        )

        let localSnaps = [b1, b2].map {
            SyncConflictDiffEngine.LocalBookProgressSnapshot(
                id: $0.id, title: $0.title, author: $0.author,
                currentChapterIndex: $0.currentChapterIndex, currentCharOffset: $0.currentCharOffset,
                audioResumeSeconds: $0.audioResumeSeconds, totalChapters: $0.totalChapters, lastReadAt: $0.lastReadAt
            )
        }
        let report = SyncConflictDiffEngine.computeDiff(
            localBooks: localSnaps,
            localNotesCount: 0,
            localSourcesCount: 0,
            remotePayload: payload
        )
        #expect(report.conflicts.count == 2)
        let c1 = try #require(report.conflicts.first(where: { $0.id == b1.id }))
        let c2 = try #require(report.conflicts.first(where: { $0.id == b2.id }))
        #expect(c1.recommended == .useRemote)
        #expect(c2.recommended == .keepLocal)

        let merge = SyncConflictDiffEngine.applyIncrementalMerge(
            conflicts: report.conflicts,
            choices: [b1.id: .useRemote, b2.id: .keepLocal],
            localBooks: [b1, b2],
            remotePayload: payload,
            importMissingNotes: true,
            modelContext: ctx
        )
        #expect(merge.updatedBooks == 1)
        #expect(merge.importedNotes == 1)
        #expect(b1.currentChapterIndex == 25)
        #expect(b1.currentCharOffset == 420)
        #expect(b2.currentChapterIndex == 80) // untouched!
    }
}
