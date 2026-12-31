import Foundation
import Testing
@testable import NovelReader

@Suite("ChapterStudyNotesStore")
struct ChapterStudyNotesStoreTests {
    @Test("Persists Markdown notes per book and chapter and exports full Markdown")
    @MainActor
    func saveReloadAndExport() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StudyNotesTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let bookID = UUID()
        let store1 = ChapterStudyNotesStore(baseDirectory: tempDir)
        store1.saveMarkdown("## 核心论点\n- 伏笔回收", for: bookID, chapterIndex: 2, chapterTitle: "第三章 转折")
        store1.saveMarkdown("> 精彩对白摘录", for: bookID, chapterIndex: 0, chapterTitle: "第一章 启程")

        let store2 = ChapterStudyNotesStore(baseDirectory: tempDir)
        #expect(store2.markdown(for: bookID, chapterIndex: 2).contains("核心论点"))
        #expect(store2.allNotes(for: bookID).count == 2)

        let exported = store2.exportAllMarkdown(for: bookID, bookTitle: "山河志")
        #expect(exported.contains("# 《山河志》研读笔记"))
        #expect(exported.contains("## 第一章 启程"))
        #expect(exported.contains("## 第三章 转折"))

        // Clearing a chapter note removes it
        store2.saveMarkdown("   ", for: bookID, chapterIndex: 0, chapterTitle: "第一章 启程")
        #expect(store2.allNotes(for: bookID).count == 1)
    }

    @Test("Restores study notes with bookIDMapping and migrates legacy Documents/StudyNotes directory")
    @MainActor
    func remapBookIDOnRestoreAndMigrateLegacyDirectory() throws {
        let fm = FileManager.default
        let rootDir = fm.temporaryDirectory
            .appendingPathComponent("StudyNotesMigrationTests-\(UUID().uuidString)", isDirectory: true)
        let legacyDir = rootDir.appendingPathComponent("Documents/StudyNotes", isDirectory: true)
        let appSupportDir = rootDir.appendingPathComponent("ApplicationSupport/StudyNotes", isDirectory: true)
        defer { try? fm.removeItem(at: rootDir) }

        // 1. Seed legacy Documents/StudyNotes/<legacyBookID>.json and verify one-time migration
        let legacyBookID = UUID()
        let legacyStore = ChapterStudyNotesStore(baseDirectory: legacyDir)
        legacyStore.saveMarkdown("旧目录研读笔记", for: legacyBookID, chapterIndex: 1, chapterTitle: "第二章")
        #expect(fm.fileExists(atPath: legacyDir.path))

        let migratedStore = ChapterStudyNotesStore(baseDirectory: appSupportDir, legacyDirectory: legacyDir)
        #expect(migratedStore.markdown(for: legacyBookID, chapterIndex: 1) == "旧目录研读笔记")
        #expect(!fm.fileExists(atPath: legacyDir.path))
        #expect(fm.fileExists(atPath: appSupportDir.appendingPathComponent("\(legacyBookID.uuidString).json").path))

        // 2. Export from oldBookID and restore into newBookID via bookIDMapping (merging non-destructively)
        let oldBookID = UUID()
        let newBookID = UUID()
        let srcDir = rootDir.appendingPathComponent("SrcNotes", isDirectory: true)
        let srcStore = ChapterStudyNotesStore(baseDirectory: srcDir)
        srcStore.saveMarkdown("来自备份的章节笔记", for: oldBookID, chapterIndex: 4, chapterTitle: "第五章")
        let bundleData = srcStore.exportAllBooksBundleData()

        migratedStore.saveMarkdown("本地已有其他章笔记", for: newBookID, chapterIndex: 0, chapterTitle: "第一章")
        migratedStore.restoreFromBackupBundleData(bundleData, bookIDMapping: [oldBookID: newBookID])

        #expect(migratedStore.markdown(for: newBookID, chapterIndex: 0) == "本地已有其他章笔记")
        #expect(migratedStore.markdown(for: newBookID, chapterIndex: 4) == "来自备份的章节笔记")
        #expect(migratedStore.allNotes(for: oldBookID).isEmpty)
    }
}
