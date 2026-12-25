import Foundation
import Testing
@testable import NovelReader

@Suite("端侧 BM25 跨书语义检索与 AI 知识大脑")
struct LocalSemanticRAGTests {

    @Test("跨书检索命中人物、伏笔与笔记，并严格遵守每本书的防剧透进度边界")
    func crossBookSearchRespectsSpoilerCeiling() {
        let bookA = UUID()
        let bookB = UUID()

        let books: [GlobalKnowledgeBrainService.BookInput] = [
            .init(id: bookA, title: "青云问道录", currentChapterIndex: 10, cachedChapters: [
                .init(index: 3, title: "第四章 寒潭得玉", content: "林砚在寒潭深处拾得一枚裂纹青玉佩，内藏古剑阵图。"),
                .init(index: 50, title: "第五十一章 终极剧透", content: "青玉佩其实是魔尊转世的信物，林砚最终黑化。")
            ]),
            .init(id: bookB, title: "北宋风华", currentChapterIndex: 20, cachedChapters: [])
        ]

        let characters: [GlobalKnowledgeBrainService.CharacterInput] = [
            .init(id: UUID(), bookID: bookA, name: "林砚", aliases: "青云弟子", summary: "持青玉佩入门的寒门剑修", firstSeenChapterIndex: 0, lastSeenChapterIndex: 9),
            .init(id: UUID(), bookID: bookA, name: "魔尊分身", aliases: "", summary: "第五十一章才登场的终极反派", firstSeenChapterIndex: 50, lastSeenChapterIndex: 50)
        ]

        let notes: [GlobalKnowledgeBrainService.NoteInput] = [
            .init(id: UUID(), bookID: bookB, chapterIndex: 12, chapterTitle: "第十三章 汴梁夜市", excerpt: "玉佩当铺", content: "这枚玉佩与青云问道录里的古玉设定很像")
        ]

        let docs = GlobalKnowledgeBrainService.collectDocuments(
            books: books,
            notes: notes,
            characters: characters,
            worldbuilding: [],
            clues: [],
            memories: [],
            strictSpoilerFree: true,
            includeCachedChapters: true
        )

        #expect(!docs.contains(where: { $0.body.contains("魔尊转世") }))
        #expect(!docs.contains(where: { $0.title.contains("魔尊分身") }))

        let hits = GlobalKnowledgeBrainService.search(query: "青玉佩 剑阵", documents: docs, limit: 10)
        #expect(!hits.isEmpty)
        #expect(hits.contains(where: { $0.document.bookID == bookA }))

        let noteOnly = GlobalKnowledgeBrainService.search(query: "玉佩", documents: docs, sourceFilter: .note, limit: 10)
        #expect(noteOnly.count == 1)
        #expect(noteOnly.first?.document.bookID == bookB)
    }

    @Test("跨书 RAG 提示词包含原文出处标注与防剧透指令")
    func knowledgeQAPromptIncludesCitations() {
        let doc = KnowledgeBrainDocument(
            id: "doc-1",
            source: .clue,
            bookID: UUID(),
            bookTitle: "绍宋",
            chapterIndex: 11,
            chapterTitle: "第十二章",
            title: "物品伏笔 · 待回收",
            body: "官家暗中留下了密诏交由亲信保管"
        )
        let hit = KnowledgeBrainHit(document: doc, snippet: doc.body, score: 0.92, usedEmbedding: false)
        let prompt = GlobalKnowledgeBrainService.buildKnowledgeQAPrompt(query: "密诏交给谁了", hits: [hit])

        #expect(prompt.system.contains("防剧透") || prompt.system.contains("剧透"))
        #expect(prompt.user.contains("《绍宋》· 第12章 · 伏笔"))
        #expect(prompt.user.contains("密诏"))
    }
}
