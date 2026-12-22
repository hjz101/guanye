#if DEBUG
import Foundation
import SwiftData

/// Opt-in UI automation fixture. It always runs with an in-memory model store.
@MainActor enum FeatureUITestFixture {
    static var enabled: Bool { ProcessInfo.processInfo.arguments.contains("--feature-ui-fixture") }

    static func install(in context: ModelContext) throws {
        let generatedDestination = ProcessInfo.processInfo.arguments.contains("--feature-ui-generated-destination")
        let data = Data((generatedDestination ? "Part A\nkeep\nPart B\ntarget" : "第一章 初见\n\n重复的月光😀\n第一段正文。\n第二章 归来\n\n重复的月光😀\n第二段正文。").utf8)
        let book = Book(title: "目录验收书", author: "界面验收", sourceType: .localTXT, totalChapters: 1)
        context.insert(book)
        context.insert(Chapter(index: 0, title: "正文", byteLength: data.count, book: book))
        if generatedDestination {
            book.currentCharOffset = 24
            context.insert(ReplaceRule(name: "新章上下文净化", pattern: #"\Atarget\z"#, replacement: "全新正文", isRegex: true))
            context.insert(Bookmark(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, chapterIndex: 0, chapterTitle: "正文", charOffset: 24, excerpt: "target", note: "正文书签需确认新目的地", book: book, positionKind: .textUTF16))
            context.insert(Bookmark(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, chapterIndex: 0, chapterTitle: "正文", charOffset: 4, excerpt: "target", note: "朗读标记需确认新目的地", book: book, positionKind: .ttsParagraph))
            context.insert(LocalReaderNote(id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!, bookID: book.id, chapterIndex: 0, paragraphIndex: 3, paragraphExcerpt: "target", content: "段落批注需确认新目的地", highlightColorHex: "#B83D2B"))
        } else {
            context.insert(Bookmark(chapterIndex: 0, chapterTitle: "正文", charOffset: 1, excerpt: "重复的月光😀", note: "旧书签需明确含义", book: book))
            context.insert(LocalReaderNote(bookID: book.id, chapterIndex: 0, paragraphIndex: 4, paragraphExcerpt: "重复的月光😀", content: "第二次出现的段落笔记", highlightColorHex: "#B83D2B"))
        }
        _ = try LocalFileStorage.bookDirectory(for: book.id)
        try data.write(to: LocalFileStorage.normalizedTXTURL(for: book.id))
        if !ProcessInfo.processInfo.arguments.contains("--feature-ui-empty") {
            context.insert(ReadingSession(bookID: book.id, bookTitle: book.title, durationSeconds: 901, activityKind: .reading))
            context.insert(ReadingSession(bookID: book.id, bookTitle: book.title, durationSeconds: 1800, activityKind: .listening))
            context.insert(ReadingSession(bookID: book.id, bookTitle: "旧版未区分书目", durationSeconds: 77))
        }
        if ProcessInfo.processInfo.arguments.contains("--feature-ui-pending") {
            let backup = try WebDAVSyncService.buildPayload(from: context)
            if var original = backup.books.first {
                original.txtDirectoryIdentity = TXTDirectoryIdentity(rule: .automatic,
                    fileSHA256: "ui-fixture-different-file", directorySHA256: "ui-fixture-different-directory")
                context.insert(try PendingTXTRecovery(PendingTXTRecoveryPayload(book: original, notes: backup.notes,
                    reason: "界面验收：原文件或目录不同，记录等待安全恢复")))
            }
        }
        try context.save()
        let widgetStore = JournalWidgetStore.shared
        widgetStore.boardEntries.removeAll(where: { $0.builtinModule == .goalsJournal })
        let insertIndex = min(1, widgetStore.boardEntries.count)
        widgetStore.boardEntries.insert(JournalBoardEntry(builtinModule: .goalsJournal, size: .large), at: insertIndex)
    }
}
#endif
