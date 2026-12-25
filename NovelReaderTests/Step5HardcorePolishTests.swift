import Foundation
import SwiftData
import Testing
@testable import NovelReader

struct Step5HardcorePolishTests {
    @Test func paragraphFingerprintAlignerMatchesAcrossDifferentChapterSplitsAndTypos() {
        let sourceA = """
        第一章 渡江北伐

        夜雨滂沱，建康城外江水拍岸，火把在雨幕中明灭不定。

        赵玖按剑立于船头，望向北岸漆黑的江防营垒，沉声道：“传令岳飞，子时渡江。”

        身旁亲卫抱拳领命，转身疾步奔入舱中。
        """

        let anchorOffset = (sourceA as NSString).range(of: "赵玖按剑立于船头").location
        let snippet = ParagraphFingerprintAligner.extractAnchorSnippet(
            from: sourceA,
            aroundUTF16Offset: anchorOffset
        )
        #expect(snippet.contains("赵玖按剑立于船头"))

        // Source B has extra preface header + slightly different punctuation/OCR character
        let sourceB = """
        （本书首发纵横中文网）
        第1章 渡江北伐

        夜雨滂沱，建康城外江水拍岸。

        赵玖按剑立在船头，望向北岸漆黑的江防营垒，沉声道：「传令岳飞，子时渡江！」

        身旁亲卫抱拳领命。
        """

        let aligned = ParagraphFingerprintAligner.bestUTF16Offset(
            forAnchorSnippet: snippet,
            in: sourceB
        )
        let expected = (sourceB as NSString).range(of: "赵玖按剑立在船头").location
        #expect(aligned == expected)

        // Unrelated text should return nil rather than jumping to a random paragraph
        let unrelated = "太空舰队跃迁至半人马座星域，曲率引擎发出低沉嗡鸣。"
        #expect(ParagraphFingerprintAligner.bestUTF16Offset(forAnchorSnippet: snippet, in: unrelated) == nil)
    }

    @Test @MainActor func nearbyProgressSyncExportsAndMergesStrictlyForward() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("LANProgressSync-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Book.self, Chapter.self, Bookmark.self, configurations: config)
        let ctx = container.mainContext

        // Device A (iPad) has read further in Book 1, and behind in Book 2 (older timestamp)
        let remoteBook1 = Book(title: "绍宋", author: "榴弹怕水", sourceType: .localTXT, sourceIdentifier: "a1", bookURL: "a1")
        remoteBook1.totalChapters = 200
        remoteBook1.currentChapterIndex = 88
        remoteBook1.currentCharOffset = 420
        remoteBook1.lastReadAt = Date(timeIntervalSince1970: 2_000_000)

        let remoteBook2 = Book(title: "诡秘之主", author: "爱潜水的乌贼", sourceType: .localTXT, sourceIdentifier: "a2", bookURL: "a2")
        remoteBook2.totalChapters = 500
        remoteBook2.currentChapterIndex = 10
        remoteBook2.currentCharOffset = 0
        remoteBook2.lastReadAt = Date(timeIntervalSince1970: 1_000_000)

        let url = try NearbyProgressSyncEngine.exportSnapshot(
            books: [remoteBook1, remoteBook2],
            deviceName: "iPad Pro",
            excludePrivateBooks: false,
            outputDirectory: tempDir
        )
        #expect(NearbyProgressSyncEngine.isProgressSnapshotFile(url))

        // Device B (iPhone)
        let localBook1 = Book(title: "绍宋", author: "榴弹怕水", sourceType: .localTXT, sourceIdentifier: "b1", bookURL: "b1")
        localBook1.totalChapters = 200
        localBook1.currentChapterIndex = 40
        localBook1.currentCharOffset = 100
        localBook1.lastReadAt = Date(timeIntervalSince1970: 1_500_000)

        let localBook2 = Book(title: "诡秘之主", author: "爱潜水的乌贼", sourceType: .localTXT, sourceIdentifier: "b2", bookURL: "b2")
        localBook2.totalChapters = 500
        localBook2.currentChapterIndex = 120
        localBook2.currentCharOffset = 300
        localBook2.lastReadAt = Date(timeIntervalSince1970: 2_500_000)

        ctx.insert(localBook1)
        ctx.insert(localBook2)
        try ctx.save()

        let res = try NearbyProgressSyncEngine.mergeSnapshot(
            from: url,
            into: [localBook1, localBook2],
            modelContext: ctx
        )
        #expect(res.deviceName == "iPad Pro")
        #expect(res.updatedBooks == 1)
        #expect(res.skippedBooks == 1)
        #expect(localBook1.currentChapterIndex == 88)
        #expect(localBook1.currentCharOffset == 420)
        // Book 2 was further ahead & newer locally -> MUST NOT roll back!
        #expect(localBook2.currentChapterIndex == 120)
        #expect(localBook2.currentCharOffset == 300)
    }

    @Test @MainActor func blindListeningBookmarkAndQuotePersistWithTTSParagraphKind() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Book.self, Chapter.self, Bookmark.self, configurations: config)
        let ctx = container.mainContext

        let book = Book(title: "绍宋", author: "榴弹怕水", sourceType: .localTXT, sourceIdentifier: "t1", bookURL: "t1")
        ctx.insert(book)
        try ctx.save()

        let player = TTSPlayer()
        player.isActive = true
        player.activeBook = book
        player.boundModelContext = ctx
        player.currentChapterIndex = 4
        player.currentChapterTitle = "第五章 赴宴"
        player.paragraphs = ["第一段", "第二段", "靖康耻，犹未雪；臣子恨，何时灭。"]
        player.currentParagraphIndex = 2

        let savedQuote = player.recordBlindListeningBookmark(asQuote: true)
        let savedMark = player.recordBlindListeningBookmark(asQuote: false)
        #expect(savedQuote)
        #expect(savedMark)

        let fetched = try ctx.fetch(FetchDescriptor<Bookmark>())
        #expect(fetched.count == 2)
        #expect(fetched.contains(where: { $0.note.contains("听书金句") && $0.positionKind == .ttsParagraph && $0.charOffset == 2 }))
        #expect(fetched.contains(where: { $0.note.contains("盲听书签") && $0.chapterIndex == 4 }))
    }

    @Test @MainActor func readerJumpBackHistoryRecordsOnlyNonSequentialJumpsAndCapsStack() throws {
        // Sequential chapter flips (±1), same chapter, initial load, or return jumps must NOT record
        #expect(!ReaderViewModel.shouldRecordJumpOrigin(from: 10, to: 11, hasLoadedContent: true, recordJumpOrigin: true))
        #expect(!ReaderViewModel.shouldRecordJumpOrigin(from: 10, to: 9, hasLoadedContent: true, recordJumpOrigin: true))
        #expect(!ReaderViewModel.shouldRecordJumpOrigin(from: 10, to: 10, hasLoadedContent: true, recordJumpOrigin: true))
        #expect(!ReaderViewModel.shouldRecordJumpOrigin(from: 0, to: 50, hasLoadedContent: false, recordJumpOrigin: true))
        #expect(!ReaderViewModel.shouldRecordJumpOrigin(from: 50, to: 10, hasLoadedContent: true, recordJumpOrigin: false))
        // Non-sequential jump (>1 chapter) MUST record
        #expect(ReaderViewModel.shouldRecordJumpOrigin(from: 50, to: 12, hasLoadedContent: true, recordJumpOrigin: true))

        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Book.self, Chapter.self, Bookmark.self, ReplaceRule.self, configurations: config)
        let book = Book(title: "绍宋", author: "榴弹怕水", sourceType: .localTXT, sourceIdentifier: "jb1", bookURL: "jb1")
        container.mainContext.insert(book)
        let vm = ReaderViewModel(book: book, modelContext: container.mainContext, settings: ReaderSettingsStore())

        // Deduplicates consecutive identical entries & caps at 8
        for i in 0..<10 {
            vm.pushJumpBackOrigin(.init(chapterIndex: i * 5, chapterTitle: "第\(i * 5 + 1)章", charOffset: 100))
        }
        vm.pushJumpBackOrigin(.init(chapterIndex: 45, chapterTitle: "第46章", charOffset: 100))
        #expect(vm.jumpBackStack.count == 8)
        #expect(vm.latestJumpBackOrigin?.chapterIndex == 45)

        vm.dismissJumpBackHistory()
        #expect(vm.jumpBackStack.isEmpty)
        #expect(vm.latestJumpBackOrigin == nil)
    }
}
