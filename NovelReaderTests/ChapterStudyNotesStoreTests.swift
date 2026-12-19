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
}
