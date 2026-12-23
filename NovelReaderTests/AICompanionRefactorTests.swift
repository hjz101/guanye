import Foundation
import XCTest
@testable import NovelReader

final class AICompanionRefactorTests: XCTestCase {

    // MARK: - 1. Reasoning / Thinking Stream Separation

    func testSSEParserSeparatesThinkingFromContentAcrossAllProtocols() {
        // DeepSeek / OpenAI reasoning_content
        let deepSeekLine = #"data: {"choices":[{"delta":{"reasoning_content":"先梳理时间线","content":"赵玖在河中设宴。"}}]}"#
        var p1 = AICompanionSSEParser()
        let e1 = p1.consumeEvent(line: deepSeekLine)
        XCTAssertEqual(e1?.thinking, "先梳理时间线")
        XCTAssertEqual(e1?.content, "赵玖在河中设宴。")

        // Anthropic thinking_delta vs text_delta
        let claudeThink = #"data: {"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"分析人物动机"}}"#
        let claudeText = #"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"他选择暂缓南下。"}}"#
        var p2 = AICompanionSSEParser()
        XCTAssertEqual(p2.consumeEvent(line: claudeThink)?.thinking, "分析人物动机")
        XCTAssertEqual(p2.consumeEvent(line: claudeText)?.content, "他选择暂缓南下。")

        // Gemini thought: true vs visible part
        let geminiLine = #"data: {"candidates":[{"content":{"parts":[{"thought":true,"text":"核对已读章节"},{"text":"这是结论。"}]}}]}"#
        var p3 = AICompanionSSEParser()
        let e3 = p3.consumeEvent(line: geminiLine)
        XCTAssertEqual(e3?.thinking, "核对已读章节")
        XCTAssertEqual(e3?.content, "这是结论。")

        // OpenAI Responses reasoning delta
        let responsesThink = #"data: {"type":"response.reasoning_summary_text.delta","delta":"检查防剧透边界"}"#
        var p4 = AICompanionSSEParser()
        XCTAssertEqual(p4.consumeEvent(line: responsesThink)?.thinking, "检查防剧透边界")
    }

    func testInlineThinkSplitterHandlesTagsSplitAcrossStreamingChunks() {
        var splitter = AICompanionInlineThinkSplitter()
        let chunks = ["<thi", "nk>先想", "一下前情</th", "ink>正文结论", "在这里。"]
        var thinking = ""
        var content = ""
        for chunk in chunks {
            let delta = splitter.push(chunk)
            thinking += delta.thinking
            content += delta.content
        }
        let tail = splitter.finish()
        thinking += tail.thinking
        content += tail.content
        XCTAssertEqual(thinking, "先想一下前情")
        XCTAssertEqual(content, "正文结论在这里。")
    }

    // MARK: - 2. Prompt Bug Fix & Follow-Up Extraction

    @MainActor
    func testBuildSessionPromptPreservesUserQueryForRecapAndChapterSummaryAndPersona() {
        let query = "请结合已读章节不剧透分析这段话的伏笔：河中铁骑"
        let recapPrompt = AIReadingCompanionStore.buildSessionPrompt(
            mode: .recap,
            bookTitle: "绍宋",
            author: "榴弹怕水",
            currentChapterTitle: "第七十九章 喧嚣",
            contextExcerpt: "正文示例",
            userQuery: query,
            persona: .scholar
        )
        XCTAssertEqual(recapPrompt.firstUser, query)
        XCTAssertTrue(recapPrompt.system.contains("考据"))

        let summaryPrompt = AIReadingCompanionStore.buildSessionPrompt(
            mode: .chapterSummary,
            bookTitle: "绍宋",
            author: "榴弹怕水",
            currentChapterTitle: "第七十九章 喧嚣",
            contextExcerpt: "正文示例",
            userQuery: "请白话解读这一句",
            persona: .concise
        )
        XCTAssertEqual(summaryPrompt.firstUser, "请白话解读这一句")
        XCTAssertTrue(summaryPrompt.system.contains("极度精简"))
    }

    func testConversationExtractsTrailingFollowUpSuggestionsCleanly() {
        var conv = AICompanionConversation()
        conv.beginTurn(displayText: "总结前情", wireText: "总结前情", chapterIndex: 10)
        conv.appendToCurrentThinking("核对前文")
        conv.appendToCurrentReply("""
        1. 赵玖平定西夏后与耶律大石会盟。
        2. 联军准备东进迎战完颜兀术。

        【可继续追问】
        - 耶律大石为什么愿意与大宋结盟？
        - 郑知常在高丽是什么身份？
        """)
        conv.finishCurrentReply(thinkingDurationSeconds: 1.4)

        let reply = try! XCTUnwrap(conv.turns.last)
        XCTAssertFalse(reply.displayText.contains("【可继续追问】"))
        XCTAssertEqual(reply.suggestedFollowUps, [
            "耶律大石为什么愿意与大宋结盟？",
            "郑知常在高丽是什么身份？"
        ])
        XCTAssertEqual(reply.thinkingDurationSeconds, 1.4)
    }

    // MARK: - 3. Per-Book Memory Store (Sessions & Rolling Plot Digests)

    @MainActor
    func testMemoryStorePersistsPerBookSessionsAndEnforcesSpoilerBoundaryOnDigests() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ai-mem-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let bookID = UUID()
        let store1 = AICompanionMemoryStore(directoryURL: tempDir)
        let sessionID = UUID()
        var conv = AICompanionConversation()
        conv.beginTurn(displayText: "梳理河中盟约", wireText: "梳理河中盟约", chapterIndex: 78)
        conv.appendToCurrentReply("第79章确认了宋辽蒙兀联军。")
        conv.finishCurrentReply()

        let saved = store1.saveSession(
            bookID: bookID,
            sessionID: sessionID,
            mode: .recap,
            lastChapterIndex: 78,
            conversation: conv
        )
        XCTAssertNotNil(saved)
        _ = store1.upsertPlotDigest(bookID: bookID, startChapterIndex: 0, endChapterIndex: 19, summary: "南渡立稳脚跟。")
        _ = store1.upsertPlotDigest(bookID: bookID, startChapterIndex: 70, endChapterIndex: 90, summary: "后续高潮剧透内容。")

        // Reload from disk via a brand-new store instance.
        let store2 = AICompanionMemoryStore(directoryURL: tempDir)
        let loadedSessions = store2.sessions(for: bookID)
        XCTAssertEqual(loadedSessions.count, 1)
        XCTAssertEqual(loadedSessions.first?.id, sessionID)
        XCTAssertEqual(loadedSessions.first?.turns.count, 2)

        // Reading at chapter index 78 must NEVER receive the digest covering up to chapter 90.
        let safeDigests = store2.digests(for: bookID, throughChapterIndex: 78)
        XCTAssertEqual(safeDigests.count, 1)
        XCTAssertEqual(safeDigests.first?.summary, "南渡立稳脚跟。")
    }

    // MARK: - 4. 3-Tier Spoiler-Safe Rich Context + Local RAG Recall

    func testBuildRichContextInjectsMemoryAndRecallsEarlyChaptersWithoutSpoilingFutureChapters() {
        let chapters: [AIReadingContext.ChapterExcerpt] = [
            .init(index: 0, title: "第一章 建炎初年", text: "建炎初年，赵玖在扬州初掌禁军，赐予玄铁兵符作为日后会盟信物。"),
            .init(index: 1, title: "第二章 渡江", text: "大军南渡休整，整顿粮草。"),
            .init(index: 2, title: "第三章 西行", text: "御营一路西行入关中，收拢降兵。"),
            .init(index: 3, title: "第四章 河中", text: "大军驻扎河中，准备与西辽会谈。"),
            .init(index: 4, title: "第五章 会盟", text: "今日会盟大殿，众人齐聚。"),
            .init(index: 5, title: "第六章 未来剧透", text: "绝密剧透：完颜兀术在第六章中伏大败而逃，玄铁兵符被毁。")
        ]
        let characters: [AIReadingContext.CharacterMemorySnapshot] = [
            .init(name: "赵玖", aliases: "官家", summary: "大宋皇帝", firstSeenChapterIndex: 0, lastSeenChapterIndex: 4),
            .init(name: "未来角色", aliases: "", summary: "第六章才登场", firstSeenChapterIndex: 5, lastSeenChapterIndex: 5)
        ]
        let digests: [AICompanionPlotDigest] = [
            AICompanionPlotDigest(startChapterIndex: 0, endChapterIndex: 2, summary: "建炎初年渡江入关中。"),
            AICompanionPlotDigest(startChapterIndex: 4, endChapterIndex: 5, summary: "绝密未来阶段摘要。")
        ]
        let notes: [AIReadingContext.ReaderNoteSnapshot] = [
            .init(chapterIndex: 0, excerpt: "玄铁兵符", content: "前面埋下的信物伏笔"),
            .init(chapterIndex: 5, excerpt: "未来批注", content: "不该出现的剧透批注")
        ]

        let rich = AIReadingContext.buildRichContext(
            mode: .recap,
            chapters: chapters,
            currentChapterIndex: 4,
            currentChapterTitle: "第五章 会盟",
            currentReadText: "今日会盟大殿，赵玖取出信物。",
            lookbackChapterCount: 2, // recent window is only chapters 3 & 4
            userQuery: "玄铁兵符是什么时候出现的？",
            characters: characters,
            digests: digests,
            notes: notes
        )

        // Must include L2 memory (character + safe digest + safe note) AND L3 local RAG hit from chapter 0!
        XCTAssertTrue(rich.composedText.contains("赵玖"))
        XCTAssertTrue(rich.composedText.contains("建炎初年渡江入关中"))
        XCTAssertTrue(rich.composedText.contains("前面埋下的信物伏笔"))
        XCTAssertTrue(rich.composedText.contains("玄铁兵符作为日后会盟信物"), "RAG must recall matching early chapter outside lookback window")
        XCTAssertEqual(rich.recalledHits.first?.chapterIndex, 0)

        // Must NEVER leak chapter 5 (future chapter), future character, future digest, or future note!
        XCTAssertFalse(rich.composedText.contains("绝密剧透"))
        XCTAssertFalse(rich.composedText.contains("未来角色"))
        XCTAssertFalse(rich.composedText.contains("绝密未来阶段摘要"))
        XCTAssertFalse(rich.composedText.contains("不该出现的剧透批注"))
    }

    // MARK: - 5. Chapter Citation Parsing (Arabic & Chinese Numerals, Spoiler-Bounded)

    func testExtractCitedChapterIndicesParsesArabicAndChineseAndClampsToSpoilerBoundary() {
        let reply = "早在第3章就埋下伏笔，第七十九章正式回收，而第120章（幻觉越界）不应跳转。"
        let cited = AIReadingContext.extractCitedChapterIndices(
            from: reply,
            maxChapterIndex: 79
        )
        XCTAssertEqual(cited, [2, 78])
    }
}
