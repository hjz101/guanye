import Foundation
import SwiftData
import SwiftUI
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

    // MARK: - 6. Fast/Strong Model Tier Routing & Custom Personas / Commands

    @MainActor
    func testFastModelTierRoutingAndCustomPersonaOverride() throws {
        let suiteName = "AICompanionRefactorTests.Routing.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let security = KeychainFixture()
        let vault = CredentialVault(operations: security.operations)
        let store = AIReadingCompanionStore(defaults: defaults, credentials: vault)
        let strong = store.addProfile(name: "强推理", apiProtocol: .openAIChatCompletions, baseURL: "https://api.example.com/v1", modelName: "deepseek-r1", apiKey: "sk-strong-1234567890")
        let fast = store.addProfile(name: "快模型", apiProtocol: .openAIChatCompletions, baseURL: "https://api.example.com/v1", modelName: "gpt-4o-mini", apiKey: "sk-fast-1234567890")
        store.selectProfile(strong.id)
        store.fastProfileID = fast.id

        let strongCfg = try store.captureRequestConfiguration(tier: .strong)
        let fastCfg = try store.captureRequestConfiguration(tier: .fast)
        XCTAssertEqual(strongCfg.profile.modelName, "deepseek-r1")
        XCTAssertEqual(fastCfg.profile.modelName, "gpt-4o-mini")

        // Custom persona overrides built-in directive seamlessly
        let custom = store.saveCustomPersona(AICompanionCustomPersona(name: "史官评点", directive: "以资治通鉴史官口吻点评。"))
        store.selectCustomPersona(custom.id)
        let cfgWithCustom = try store.captureRequestConfiguration(tier: .strong)
        XCTAssertEqual(cfgWithCustom.effectivePersonaDirective, "以资治通鉴史官口吻点评。")

        let prompt = AIReadingCompanionStore.buildSessionPrompt(
            mode: .recap,
            bookTitle: "绍宋",
            author: "榴弹怕水",
            currentChapterTitle: "第七十九章",
            contextExcerpt: "正文",
            personaDirectiveOverride: cfgWithCustom.customPersonaDirective
        )
        XCTAssertTrue(prompt.system.contains("以资治通鉴史官口吻点评"))

        // Deleting fast profile resets fastProfileID cleanly back to strong profile
        store.deleteProfile(fast.id)
        let fallbackFastCfg = try store.captureRequestConfiguration(tier: .fast)
        XCTAssertEqual(fallbackFastCfg.profile.modelName, "deepseek-r1")
    }

    // MARK: - 7. Rolling Digest Coverage & Series Prequel Linking

    @MainActor
    func testUncoveredChapterRangeAndSeriesPrequelPersistence() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("AICompanionSeriesTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let bookID = UUID()
        let prequelID = UUID()
        let store = AICompanionMemoryStore(directoryURL: dir)

        XCTAssertNil(store.uncoveredChapterRange(for: bookID, currentChapterIndex: 4, threshold: 8))
        XCTAssertEqual(store.uncoveredChapterRange(for: bookID, currentChapterIndex: 8, threshold: 8), 0...7)

        _ = store.upsertPlotDigest(bookID: bookID, startChapterIndex: 0, endChapterIndex: 7, summary: "前八章阶段总结。")
        XCTAssertNil(store.uncoveredChapterRange(for: bookID, currentChapterIndex: 12, threshold: 8))
        XCTAssertEqual(store.uncoveredChapterRange(for: bookID, currentChapterIndex: 16, threshold: 8), 8...15)

        store.setLinkedPrequel(bookID: bookID, prequelBookID: prequelID, linked: true)
        store.setLinkedPrequel(bookID: bookID, prequelBookID: bookID, linked: true) // self-link ignored

        let reloaded = AICompanionMemoryStore(directoryURL: dir)
        XCTAssertEqual(reloaded.linkedPrequelBookIDs(for: bookID), [prequelID])
    }

    // MARK: - 8. Foreshadowing Extraction / Resolution & Worldbuilding Codex Parsers + Local Lookup

    func testForeshadowingWorldbuildingParsersAndZeroLatencyLocalLookup() {
        let clueReply = """
        1. 伏笔线索｜赵玖暗中留给大石林牙的玄铁兵符尚未启用｜玄铁兵符
        2. 人物隐情｜郑知常对女真真实态度存疑｜郑卿
        """
        let clueDrafts = AIForeshadowingDraft.parse(clueReply)
        XCTAssertEqual(clueDrafts.count, 2)
        XCTAssertEqual(clueDrafts[0].category, .foreshadowing)
        XCTAssertEqual(clueDrafts[0].excerpt, "玄铁兵符")
        XCTAssertEqual(clueDrafts[1].category, .characterSecret)

        let resReply = "已回收｜1｜在第七十九章会盟大殿中正式取出兵符调动联军。"
        let matches = AIForeshadowingResolutionMatch.parse(resReply)
        XCTAssertEqual(matches.count, 1)
        XCTAssertEqual(matches[0].clueIndex, 0)
        XCTAssertTrue(matches[0].resolutionNote.contains("第七十九章"))

        let loreReply = """
        1. 御营司｜军政势力｜官家直辖的精锐中军核心机构
        2. 密札批答制｜典章器物｜官家亲批军政密札的日常机要制度
        3. 从一品｜官职爵阶｜朝堂宰执最高文官品级
        4. 杏冈茅亭｜地理城池｜武学近旁城墙边的歇脚亭
        5. 金丹期｜境界阶梯｜凝结金丹后的宗门中坚战力
        """
        let loreDrafts = AIWorldbuildingDraft.parse(loreReply)
        XCTAssertEqual(loreDrafts.count, 5)
        XCTAssertEqual(loreDrafts[0].category, .faction)
        XCTAssertEqual(loreDrafts[1].category, .artifact)
        XCTAssertEqual(loreDrafts[2].category, .realm)
        XCTAssertEqual(loreDrafts[2].tierRank, 1)
        XCTAssertEqual(loreDrafts[3].category, .location)
        XCTAssertEqual(loreDrafts[4].category, .realm)
        XCTAssertEqual(loreDrafts[4].tierRank, 2)

        // Genre-adaptive taxonomy prevents Xianxia labels on historical novels like 《绍宋》
        let songGenre = BookWorldbuildingGenre.detect(bookTitle: "绍宋", bookIntro: "南宋官家北伐女真")
        XCTAssertEqual(songGenre, .historical)
        XCTAssertEqual(WorldbuildingCategory.realm.displayName(for: songGenre), "官职爵阶")
        XCTAssertEqual(WorldbuildingCategory.faction.displayName(for: songGenre), "军政势力")
        XCTAssertEqual(WorldbuildingCategory.artifact.displayName(for: songGenre), "典章器物")
        XCTAssertEqual(WorldbuildingCategory.location.displayName(for: songGenre), "地理城池")
        let songPrompt = AIReadingCompanionStore.buildWorldbuildingExtractionPrompt(
            bookTitle: "绍宋",
            currentChapterTitle: "第345章",
            contextExcerpt: "官家于杏冈茅亭批答御营后备军密札。"
        )
        XCTAssertTrue(songPrompt.system.contains("官职爵阶"))
        XCTAssertTrue(songPrompt.system.contains("典章器物"))
        XCTAssertFalse(songPrompt.system.contains("宗门势力"))
        XCTAssertFalse(songPrompt.system.contains("功法道具"))

        // Zero-latency local lookup must enforce spoiler boundary strictly
        let bookID = UUID()
        let chars = [
            BookCharacterEntry(bookID: bookID, bookTitle: "绍宋", firstSeenChapterIndex: 0, lastSeenChapterIndex: 50, name: "赵玖", summary: "大宋皇帝", aliases: "官家"),
            BookCharacterEntry(bookID: bookID, bookTitle: "绍宋", firstSeenChapterIndex: 90, lastSeenChapterIndex: 90, name: "未来人物", summary: "未读剧透", aliases: "")
        ]
        let lore = [
            WorldbuildingEntry(bookID: bookID, category: .faction, name: "御营司", summary: "精锐中军")
        ]
        let clues = [
            ForeshadowingClue(bookID: bookID, bookTitle: "绍宋", chapterIndex: 10, chapterTitle: "第十一章", excerpt: "御营司", note: "御营司暗调兵马"),
            ForeshadowingClue(bookID: bookID, bookTitle: "绍宋", chapterIndex: 95, chapterTitle: "第九十六章", excerpt: "御营司", note: "未来剧透伏笔")
        ]

        let lookup = AICompanionLocalLookupResult.match(
            queryText: "赵玖与御营司与未来人物",
            characters: chars,
            worldbuilding: lore,
            clues: clues,
            maxChapterIndex: 60
        )
        XCTAssertEqual(lookup.characters.map(\.name), ["赵玖"])
        XCTAssertEqual(lookup.worldbuilding.map(\.name), ["御营司"])
        XCTAssertEqual(lookup.clues.count, 1)
    }

    // MARK: - 9. Rich Context with Lore, Pending Clues, Prequels & Obsidian Export

    func testRichContextInjectsLoreCluesPrequelsAndObsidianRendersCompanionSections() {
        let bookID = UUID()
        let lore = [WorldbuildingEntry(bookID: bookID, category: .faction, name: "御营司", summary: "中军主力")]
        let clues = [
            ForeshadowingClue(bookID: bookID, bookTitle: "续作", chapterIndex: 2, chapterTitle: "第三章", excerpt: "", note: "密信落款不明", status: .pending),
            ForeshadowingClue(bookID: bookID, bookTitle: "续作", chapterIndex: 2, chapterTitle: "第三章", excerpt: "", note: "已解决旧案", status: .resolved),
            ForeshadowingClue(bookID: bookID, bookTitle: "续作", chapterIndex: 9, chapterTitle: "第十章", excerpt: "", note: "未来剧透线索", status: .pending)
        ]
        let prequel = AIReadingContext.PrequelMemoryBlock(
            bookTitle: "前作第一部",
            digests: [AICompanionPlotDigest(startChapterIndex: 0, endChapterIndex: 20, summary: "前作主角平定关中。")],
            characters: [.init(name: "韩立", aliases: "", summary: "前作核心人物", firstSeenChapterIndex: 0, lastSeenChapterIndex: 20)],
            worldbuilding: []
        )

        let rich = AIReadingContext.buildRichContext(
            mode: .recap,
            chapters: [.init(index: 0, title: "第一章", text: "开篇正文")],
            currentChapterIndex: 3,
            currentChapterTitle: "第四章",
            currentReadText: "御营司接到密信。",
            lookbackChapterCount: 2,
            userQuery: "密信是谁写的？",
            characters: [],
            digests: [],
            notes: [],
            worldbuilding: lore,
            pendingClues: clues,
            prequelBlocks: [prequel]
        )
        XCTAssertTrue(rich.composedText.contains("御营司"))
        XCTAssertTrue(rich.composedText.contains("密信落款不明"))
        XCTAssertTrue(rich.composedText.contains("前作主角平定关中"))
        XCTAssertFalse(rich.composedText.contains("已解决旧案"))
        XCTAssertFalse(rich.composedText.contains("未来剧透线索"))

        let payload = ObsidianBookExportPayload(
            bookID: bookID,
            title: "绍宋",
            author: "榴弹怕水",
            statusLabel: "在读",
            progressPercent: 50,
            shelfGroup: "历史",
            notes: [],
            clues: [],
            vocabEntries: [],
            characters: [],
            plotDigests: [.init(rangeLabel: "第 1–10 章", summary: "建炎南渡立稳阵脚。")],
            worldbuilding: [.init(categoryName: "宗门势力", name: "御营司", summary: "直属精锐中军")],
            aiHighlights: [.init(title: "会盟伏笔", question: "玄铁兵符作用？", answer: "用于联军调度。")]
        )
        let md = ObsidianNotesExportService.renderBookMarkdown(payload: payload, options: ObsidianExportOptions())
        XCTAssertTrue(md.contains("## AI 阶段剧情脉络"))
        XCTAssertTrue(md.contains("## 世界观设定集"))
        XCTAssertTrue(md.contains("## AI 伴读精选问答"))
        XCTAssertTrue(md.contains("用于联军调度。"))
    }

    // MARK: - 10. Usage Ledger Token Estimator & Aggregation

    @MainActor
    func testUsageLedgerParsesExactAndEstimatedTokensAndAggregates() {
        let estimated = AICompanionTokenEstimator.estimate(text: "这是一段中文伴读测试文本 hello world")
        XCTAssertGreaterThan(estimated, 15)

        let openAIUsage = AICompanionTokenEstimator.extractAPIUsage(fromJSON: [
            "usage": ["prompt_tokens": 1200, "completion_tokens": 350]
        ])
        XCTAssertEqual(openAIUsage?.input, 1200)
        XCTAssertEqual(openAIUsage?.output, 350)

        let geminiUsage = AICompanionTokenEstimator.extractAPIUsage(fromJSON: [
            "usageMetadata": ["promptTokenCount": 800, "candidatesTokenCount": 200]
        ])
        XCTAssertEqual(geminiUsage?.input, 800)
        XCTAssertEqual(geminiUsage?.output, 200)

        let ledgerURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AICompanionUsageTest-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: ledgerURL) }

        let ledger = AICompanionUsageStore(fileURL: ledgerURL)
        ledger.record(bookTitle: "绍宋", profileName: "主模型", modelName: "deepseek-r1", taskTag: "深聊", inputTokens: 1000, outputTokens: 500, isEstimated: false)
        ledger.record(bookTitle: "绍宋", profileName: "快模型", modelName: "gpt-4o-mini", taskTag: "划词", inputTokens: 300, outputTokens: 120, isEstimated: true)

        let reloaded = AICompanionUsageStore(fileURL: ledgerURL)
        XCTAssertEqual(reloaded.totalRequests, 2)
        XCTAssertEqual(reloaded.totalTokens, 1920)
        XCTAssertEqual(reloaded.byModel.first?.modelName, "deepseek-r1")
        XCTAssertEqual(reloaded.byBook.first?.bookTitle, "绍宋")

        // Verify all new AI companion SwiftUI View Body sizes stay safely under 8 KB
        XCTAssertLessThan(MemoryLayout<AICompanionChatWorkspaceView.Body>.size, 8_192)
        XCTAssertLessThan(MemoryLayout<AICompanionMemoryDrawerView.Body>.size, 8_192)
        XCTAssertLessThan(MemoryLayout<AICompanionSettingsView.Body>.size, 8_192)
        XCTAssertLessThan(MemoryLayout<AICompanionCustomStudioView.Body>.size, 8_192)
        XCTAssertLessThan(MemoryLayout<AICompanionUsageLedgerView.Body>.size, 8_192)
        XCTAssertLessThan(MemoryLayout<ReaderInlineAIQuickCard.Body>.size, 8_192)
        XCTAssertLessThan(MemoryLayout<CharacterRelationGraphSheet.Body>.size, 8_192)
        XCTAssertLessThan(MemoryLayout<AICompanionHubView.Body>.size, 8_192)
        XCTAssertLessThan(MemoryLayout<BookAIArchiveDetailView.Body>.size, 8_192)
        XCTAssertLessThan(MemoryLayout<ReaderAIMascotOrbHostView.Body>.size, 8_192)
        XCTAssertLessThan(MemoryLayout<AIMascotPickerSheet.Body>.size, 8_192)
    }

    // MARK: - 12. Full-Span Incremental Collector, Watermark & Mascot Store

    @MainActor
    func testCollectionWatermarkTracksFullIntermediateSpanAndBatchesAllChapters() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AICollectorWatermarkTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = AICompanionMemoryStore(directoryURL: dir)
        let bookID = UUID()

        // First collection covers 0...4
        XCTAssertEqual(store.pendingCollectionRange(for: bookID, throughChapterIndex: 4), 0...4)
        store.recordCollectionWatermark(
            bookID: bookID,
            throughChapterIndex: 4,
            addedCharacters: 3,
            addedClues: 2,
            addedCodex: 1,
            addedDigests: 1
        )
        XCTAssertNil(store.pendingCollectionRange(for: bookID, throughChapterIndex: 4))

        // Reader jumps to chapter 19 -> must collect ALL intermediate chapters 5...19
        XCTAssertEqual(store.pendingCollectionRange(for: bookID, throughChapterIndex: 19), 5...19)

        // Reload from disk verifies persistence
        let reloaded = AICompanionMemoryStore(directoryURL: dir)
        XCTAssertEqual(reloaded.collectionWatermark(for: bookID)?.lastCollectedChapterIndex, 4)
        XCTAssertEqual(reloaded.pendingCollectionRange(for: bookID, throughChapterIndex: 19), 5...19)

        // Build batches over 15 chapters (indices 5...19): verify 0 dropped chapters and monotonic batches
        let excerpts = (5...19).map { idx in
            AIReadingContext.ChapterExcerpt(index: idx, title: "第\(idx + 1)章", text: String(repeating: "正文内容", count: 300))
        }
        let batches = AICompanionAutoCollector.buildBatches(chapters: excerpts, maxChaptersPerBatch: 6, maxCharsPerBatch: 11_000)
        XCTAssertGreaterThanOrEqual(batches.count, 3)
        let collectedIndices = batches.flatMap { $0.chapters.map(\.index) }
        XCTAssertEqual(collectedIndices, Array(5...19), "Every intermediate chapter must be included without omission")
    }

    func testUnifiedBatchExtractionParserHandlesAllFourSections() {
        let reply = """
        [人物]
        赵玖｜大宋官家，亲率中军北伐｜别名：赵构、官家
        耶律大石｜西辽君主，与宋结盟共抗女真

        [伏笔]
        伏笔线索｜金河泊会盟仓促，祭坛简陋暗藏后续裂痕｜金河泊会盟
        人物隐情｜仁多保忠未察觉姓氏被喊错，另有隐情

        [设定]
        御营司｜势力宗门｜官家直属中军精锐编制
        金河泊｜地名疆域｜宋辽蒙兀三方会盟之地

        [摘要]
        建炎六年六月初六，赵玖与耶律大石在金河泊仓促会盟，约定联军二十万共抗女真。
        """
        let parsed = AICompanionBatchExtractionResult.parse(reply)
        XCTAssertEqual(parsed.characters.count, 2)
        XCTAssertEqual(parsed.characters.first?.name, "赵玖")
        XCTAssertEqual(parsed.clues.count, 2)
        XCTAssertEqual(parsed.worldbuilding.count, 2)
        XCTAssertTrue(parsed.summary.contains("金河泊"))
    }

    @MainActor
    func testMascotStorePresetsAndCustomAvatarPersistence() {
        let suiteName = "AIMascotTest-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AIMascotDir-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = AICompanionMascotStore(defaults: defaults, storageDirectory: dir)
        XCTAssertEqual(AICompanionMascotPreset.allCases.count, 4)
        XCTAssertEqual(store.selectedPreset, .inkFox)
        XCTAssertTrue(store.showInReader)

        store.selectPreset(.pageOwl)
        XCTAssertEqual(store.selectedPreset, .pageOwl)
        XCTAssertFalse(store.useCustomImage)

        // Generate a tiny 16x16 PNG in memory and save as custom avatar
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16))
        let sampleData = renderer.pngData { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        }
        XCTAssertTrue(store.saveCustomImageData(sampleData))
        XCTAssertTrue(store.hasCustomImage)
        XCTAssertTrue(store.useCustomImage)

        let reloaded = AICompanionMascotStore(defaults: defaults, storageDirectory: dir)
        XCTAssertTrue(reloaded.hasCustomImage)
        XCTAssertTrue(reloaded.useCustomImage)

        reloaded.removeCustomImage()
        XCTAssertFalse(reloaded.hasCustomImage)
        XCTAssertFalse(reloaded.useCustomImage)
    }

    // MARK: - 13. Character Avatar Auto-Style Matching & Persistence

    @MainActor
    func testCharacterAvatarAutoStyleMatchingAndDiskPersistence() {
        // History -> Guofeng
        XCTAssertEqual(
            CharacterAvatarArtStyle.resolveStyle(preferred: .auto, bookTitle: "绍宋", bookIntro: "建炎南渡历史北伐"),
            .orientalGuofeng
        )
        // Xianxia -> Anime illustration
        XCTAssertEqual(
            CharacterAvatarArtStyle.resolveStyle(preferred: .auto, bookTitle: "凡人修仙传", bookIntro: "灵根筑基结丹修真"),
            .animeIllustration
        )
        // Modern suspense -> Realistic portrait
        XCTAssertEqual(
            CharacterAvatarArtStyle.resolveStyle(preferred: .auto, bookTitle: "都市刑侦档案", bookIntro: "现代警探破案"),
            .realisticPortrait
        )
        // Cute cozy -> Chibi cartoon
        XCTAssertEqual(
            CharacterAvatarArtStyle.resolveStyle(preferred: .auto, bookTitle: "萌宠治愈日常", bookIntro: "轻松搞笑"),
            .chibiCartoon
        )
        // Explicit override always wins over auto matching
        XCTAssertEqual(
            CharacterAvatarArtStyle.resolveStyle(preferred: .chibiCartoon, bookTitle: "绍宋"),
            .chibiCartoon
        )

        let suiteName = "CharAvatarTest-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CharAvatarDir-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = CharacterAvatarStore(defaults: defaults, directoryURL: dir)
        let bookID = UUID()
        let charID = UUID()
        XCTAssertFalse(store.autoGenerateOnCollect)
        XCTAssertEqual(store.stylePreference(for: bookID), .auto)

        store.setStylePreference(.animeIllustration, for: bookID)
        XCTAssertEqual(store.stylePreference(for: bookID), .animeIllustration)

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 32))
        let img = renderer.image { ctx in
            UIColor.systemIndigo.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 48, height: 32))
        }
        XCTAssertTrue(store.saveAvatar(img, for: charID))
        XCTAssertTrue(store.hasAvatar(for: charID))

        let reloaded = CharacterAvatarStore(defaults: defaults, directoryURL: dir)
        XCTAssertTrue(reloaded.hasAvatar(for: charID))
        let loadedImg = reloaded.avatarImage(for: charID)
        XCTAssertNotNil(loadedImg)
        XCTAssertEqual(loadedImg?.size.width, loadedImg?.size.height)

        reloaded.deleteAvatar(for: charID)
        XCTAssertFalse(reloaded.hasAvatar(for: charID))

        XCTAssertLessThan(MemoryLayout<CharacterAvatarStudioSheet.Body>.size, 8_192)
    }

    // MARK: - 14. Reading Butler (Daily Recommendations, Eye-Rest/Late-Night & Local Echo)

    @MainActor
    func testReadingButlerRecommendationsRemindersAndDailyEcho() {
        let raw = """
        1. 《绍宋》｜榴弹怕水｜历史｜已在书架中应被排除
        2. 覆汉｜榴弹怕水｜历史｜东汉末年世家博弈与铁血北伐，权谋扎实。
        3. 诡秘之主｜爱潜水的乌贼｜克苏鲁奇幻｜蒸汽朋克与序列途径设定严密，伏笔回收精彩。
        """
        let recs = DailyBookRecommendation.parse(raw, excludingExistingTitles: ["绍宋"])
        XCTAssertEqual(recs.count, 2)
        XCTAssertEqual(recs[0].title, "覆汉")
        XCTAssertEqual(recs[1].title, "诡秘之主")

        let suiteName = "ButlerTest-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let butler = AICompanionButlerStore(defaults: defaults)
        butler.continuousReadingMinutes = 30
        butler.lateNightReminderEnabled = true
        butler.lateNightHour = 23
        butler.lateNightMinute = 30

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let daytime = cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 15, minute: 0))!
        let lateNight = cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 23, minute: 40))!

        XCTAssertNil(butler.evaluateReminder(continuousMinutes: 20, now: daytime, calendar: cal))
        let eye = butler.evaluateReminder(continuousMinutes: 30, now: daytime, calendar: cal)
        XCTAssertEqual(eye?.kind, .eyeRest)
        if let eye {
            butler.acknowledgeReminder(eye, currentContinuousMinutes: 30, now: daytime)
        }
        // Should not nag again until another 30 minutes pass
        XCTAssertNil(butler.evaluateReminder(continuousMinutes: 45, now: daytime, calendar: cal))
        XCTAssertEqual(butler.evaluateReminder(continuousMinutes: 60, now: daytime, calendar: cal)?.kind, .eyeRest)

        // Late-night triggers once per evening
        let night = butler.evaluateReminder(continuousMinutes: 10, now: lateNight, calendar: cal)
        XCTAssertEqual(night?.kind, .lateNight)
        if let night {
            butler.acknowledgeReminder(night, currentContinuousMinutes: 10, now: lateNight)
        }
        XCTAssertNil(butler.evaluateReminder(continuousMinutes: 12, now: lateNight, calendar: cal))

        let bookID = UUID()
        let echo = AICompanionButlerStore.pickDailyEcho(
            notes: [(bookID: bookID, bookTitle: "绍宋", excerpt: "天下大势，顺之者昌。", content: "", chapterTitle: "第八十二章")],
            clues: [],
            digests: [],
            dayKey: "2026-12-23"
        )
        XCTAssertEqual(echo?.bookTitle, "绍宋")
        XCTAssertEqual(echo?.badge, "书摘回响")

        XCTAssertLessThan(MemoryLayout<AICompanionButlerCarouselCard.Body>.size, 8_192)
        XCTAssertLessThan(MemoryLayout<AICompanionButlerWeeklySheet.Body>.size, 8_192)
        XCTAssertLessThan(MemoryLayout<AICompanionAddBookArchiveSheet.Body>.size, 8_192)
    }

    // MARK: - 15. Backup Sync, Archive Cleanup Deduplication & Story Timeline

    @MainActor
    func testBackupMergeCleanupDeduplicationAndTimelineBuilder() throws {
        // 1. Memory & Avatar backup round-trip
        let srcMemDir = FileManager.default.temporaryDirectory.appendingPathComponent("MemSrc-\(UUID().uuidString)", isDirectory: true)
        let dstMemDir = FileManager.default.temporaryDirectory.appendingPathComponent("MemDst-\(UUID().uuidString)", isDirectory: true)
        let srcAvDir = FileManager.default.temporaryDirectory.appendingPathComponent("AvSrc-\(UUID().uuidString)", isDirectory: true)
        let dstAvDir = FileManager.default.temporaryDirectory.appendingPathComponent("AvDst-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: srcMemDir)
            try? FileManager.default.removeItem(at: dstMemDir)
            try? FileManager.default.removeItem(at: srcAvDir)
            try? FileManager.default.removeItem(at: dstAvDir)
        }

        let bookID = UUID()
        let charID = UUID()
        let srcMem = AICompanionMemoryStore(directoryURL: srcMemDir)
        _ = srcMem.upsertPlotDigest(bookID: bookID, startChapterIndex: 0, endChapterIndex: 10, summary: "建炎南渡立稳阵脚。")
        srcMem.recordCollectionWatermark(bookID: bookID, throughChapterIndex: 10, addedCharacters: 2, addedClues: 1, addedCodex: 1, addedDigests: 1)

        let exportedMemories = srcMem.exportAllMemories()
        XCTAssertEqual(exportedMemories.count, 1)

        let dstMem = AICompanionMemoryStore(directoryURL: dstMemDir)
        dstMem.mergeFromBackup(exportedMemories)
        XCTAssertEqual(dstMem.collectionWatermark(for: bookID)?.lastCollectedChapterIndex, 10)
        XCTAssertEqual(dstMem.digests(for: bookID, throughChapterIndex: 10).count, 1)

        let suiteA = UserDefaults(suiteName: "AvBackupA-\(UUID().uuidString)")!
        let suiteB = UserDefaults(suiteName: "AvBackupB-\(UUID().uuidString)")!
        defer {
            suiteA.removePersistentDomain(forName: "AvBackupA")
            suiteB.removePersistentDomain(forName: "AvBackupB")
        }
        let srcAv = CharacterAvatarStore(defaults: suiteA, directoryURL: srcAvDir)
        let sampleImg = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).image { ctx in
            UIColor.systemGreen.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        }
        XCTAssertTrue(srcAv.saveAvatar(sampleImg, for: charID))
        let exportedAvatars = srcAv.exportAvatarsBase64()
        XCTAssertEqual(exportedAvatars.count, 1)

        let dstAv = CharacterAvatarStore(defaults: suiteB, directoryURL: dstAvDir)
        dstAv.mergeAvatarsFromBackup(exportedAvatars, globalStyleRaw: CharacterAvatarArtStyle.animeIllustration.rawValue)
        XCTAssertTrue(dstAv.hasAvatar(for: charID))
        XCTAssertEqual(dstAv.globalStyle, .animeIllustration)

        // 2. Local deduplication merges duplicate characters by shared alias & migrates portrait
        let schema = Schema([BookCharacterEntry.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = container.mainContext
        let c1 = BookCharacterEntry(bookID: bookID, bookTitle: "绍宋", firstSeenChapterIndex: 0, lastSeenChapterIndex: 5, name: "赵玖", summary: "大宋官家", aliases: "官家")
        let c2 = BookCharacterEntry(bookID: bookID, bookTitle: "绍宋", firstSeenChapterIndex: 3, lastSeenChapterIndex: 20, name: "官家", summary: "亲率中军北伐的大宋皇帝", aliases: "")
        ctx.insert(c1)
        ctx.insert(c2)
        try ctx.save()
        XCTAssertTrue(dstAv.saveAvatar(sampleImg, for: c2.id))

        let report = AICompanionArchiveMaintenance.runLocalCleanup(
            bookID: bookID,
            modelContext: ctx,
            avatarStore: dstAv
        )
        XCTAssertEqual(report.mergedCharacters, 1)
        let remaining = try ctx.fetch(FetchDescriptor<BookCharacterEntry>())
        XCTAssertEqual(remaining.count, 1)
        XCTAssertEqual(remaining.first?.lastSeenChapterIndex, 20)
        XCTAssertTrue(dstAv.hasAvatar(for: remaining[0].id), "Merged character must inherit portrait")

        // 3. AI merge directive parser
        let parsedGroups = AICompanionArchiveMaintenance.parseAIMergeGroups("1. 赵玖｜官家、赵构\n2. 耶律大石｜大石林牙")
        XCTAssertEqual(parsedGroups.count, 2)
        XCTAssertEqual(parsedGroups[0].canonical, "赵玖")
        XCTAssertEqual(parsedGroups[0].duplicates, ["官家", "赵构"])

        // 4. Story timeline builder combines digests + introduced characters + clues
        let digest = AICompanionPlotDigest(startChapterIndex: 0, endChapterIndex: 10, summary: "北伐序幕拉开。")
        let clue = ForeshadowingClue(bookID: bookID, bookTitle: "绍宋", chapterIndex: 4, chapterTitle: "第五章", excerpt: "", note: "密信落款不明")
        let stages = AICompanionArchiveMaintenance.buildStoryTimeline(digests: [digest], characters: remaining, clues: [clue])
        XCTAssertEqual(stages.count, 1)
        XCTAssertEqual(stages[0].introducedCharacters.count, 1)
        XCTAssertEqual(stages[0].plantedClues.count, 1)
    }

    // MARK: - 16. Multi-Voice Cast Sync, .guanyearchive Sharing, Simulated God Comments & Live Activity Kinds

    @MainActor
    func testMultiVoiceSyncArchivePackageSimulatedCommentsAndLiveActivityKinds() throws {
        // 1. Multi-character TTS cast sync from character archive (including customHTTP profiles)
        let castDefaults = UserDefaults(suiteName: "CastSyncTest-\(UUID().uuidString)")!
        defer { castDefaults.removePersistentDomain(forName: "CastSyncTest") }
        let castStore = TTSMultiCharacterCastStore(defaults: castDefaults)
        let bookID = UUID()
        let hero = BookCharacterEntry(bookID: bookID, bookTitle: "绍宋", firstSeenChapterIndex: 0, lastSeenChapterIndex: 10, name: "赵玖", summary: "大宋皇帝，沉稳果决")
        let heroine = BookCharacterEntry(bookID: bookID, bookTitle: "绍宋", firstSeenChapterIndex: 1, lastSeenChapterIndex: 10, name: "崔姑娘", summary: "聪慧女子，善筹谋")
        let assigned = castStore.syncFromCharacterArchive(entries: [hero, heroine], for: bookID, engine: .edgeTTS)
        XCTAssertEqual(assigned, 2)
        XCTAssertTrue(castStore.isEnabled)
        XCTAssertEqual(castStore.castEntries(for: bookID).count, 2)

        // 2. .guanyearchive export & spoiler-bounded import onto another local book
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookCharacterEntry.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = container.mainContext
        let srcBook = Book(title: "绍宋", author: "榴弹怕水", sourceType: .localTXT, sourceIdentifier: "src")
        srcBook.currentChapterIndex = 20
        ctx.insert(srcBook)
        try BookCharacterStore.merge(
            [AICharacterDraft(name: "赵玖", summary: "初临南渡的新君", aliases: ["官家"])],
            bookID: srcBook.id,
            bookTitle: "绍宋",
            chapterIndex: 1,
            into: ctx
        )
        try BookCharacterStore.merge(
            [
                AICharacterDraft(name: "赵玖", summary: "亲率中军北伐的大宋皇帝（后期剧透）", aliases: ["官家"]),
                AICharacterDraft(name: "耶律大石", summary: "西辽君主", aliases: [])
            ],
            bookID: srcBook.id,
            bookTitle: "绍宋",
            chapterIndex: 15,
            into: ctx
        )
        try ctx.save()

        let memDir = FileManager.default.temporaryDirectory.appendingPathComponent("PkgMem-\(UUID().uuidString)", isDirectory: true)
        let avDir = FileManager.default.temporaryDirectory.appendingPathComponent("PkgAv-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: memDir)
            try? FileManager.default.removeItem(at: avDir)
        }
        let memStore = AICompanionMemoryStore(directoryURL: memDir)
        _ = memStore.upsertPlotDigest(bookID: srcBook.id, startChapterIndex: 0, endChapterIndex: 10, summary: "南渡初定。")
        let avStore = CharacterAvatarStore(directoryURL: avDir)
        let pkgURL = try AICompanionArchivePackageService.exportPackage(
            for: srcBook,
            throughChapterIndex: 20,
            modelContext: ctx,
            memoryStore: memStore,
            avatarStore: avStore
        )
        defer { try? FileManager.default.removeItem(at: pkgURL) }
        let pkgData = try Data(contentsOf: pkgURL)

        let recipientBook = Book(title: "绍宋", author: "榴弹怕水", sourceType: .localTXT, sourceIdentifier: "dst")
        recipientBook.currentChapterIndex = 5 // Recipient is only at chapter 5!
        ctx.insert(recipientBook)
        try ctx.save()

        let outcome = try AICompanionArchivePackageService.importPackage(
            from: pkgData,
            modelContext: ctx,
            targetBookID: recipientBook.id,
            memoryStore: memStore,
            avatarStore: avStore
        )
        XCTAssertEqual(outcome.importedCharacters, 2)
        // Spoiler ceiling check: at recipient's chapter 5, ONLY early 赵玖 is visible (with ch.1 non-spoiler summary), NOT ch.15 耶律大石
        let recipientVisible = BookCharacterStore.entries(bookID: recipientBook.id, throughChapterIndex: 5, in: ctx)
        XCTAssertEqual(recipientVisible.map(\.name), ["赵玖"])
        XCTAssertEqual(recipientVisible.first?.summary, "初临南渡的新君")

        // 3. Simulated AI God Comments parser & persistence
        let simRaw = """
        2｜临安老书虫｜这段君臣对话张力拉满，官家气场全开！
        5｜考据党小王｜建炎六年的地理细节还原得非常考究。
        """
        let parsedComments = AISimulatedGodComment.parse(simRaw, maxParagraphIndex: 10)
        XCTAssertEqual(parsedComments.count, 2)
        XCTAssertEqual(parsedComments[0].paragraphIndex, 1)
        XCTAssertEqual(parsedComments[0].authorName, "临安老书虫")

        // 4. Live Activity new task kinds
        XCTAssertEqual(GuanyeTaskActivityAttributes.TaskKind.aiCollect.symbolName, "sparkles")
        XCTAssertEqual(GuanyeTaskActivityAttributes.TaskKind.eyeRest.symbolName, "eye.fill")
    }

    // MARK: - 11. Character Graph Multi-Ring Layout (No 24-Node Truncation)

    func testCharacterGraphMultiRingPositionsIncludeAllFiftyCharactersWithoutOverlap() {
        let bookID = UUID()
        let nodes = (0..<50).map { i in
            BookCharacterEntry(
                bookID: bookID,
                bookTitle: "绍宋",
                firstSeenChapterIndex: i,
                lastSeenChapterIndex: i,
                name: "人物\(i)"
            )
        }
        let (positions, maxRadius) = CharacterRelationGraphSheet.computeMultiRingPositions(nodes: nodes)
        XCTAssertEqual(positions.count, 50, "Must position all 50 characters without truncating at 24")
        XCTAssertGreaterThan(maxRadius, 150)

        // Ensure minimum pairwise distance between any two nodes is >= 50pt (no piling on top of each other)
        let pts = nodes.compactMap { positions[$0.id] }
        for i in 0..<pts.count {
            for j in (i + 1)..<pts.count {
                let d = hypot(pts[i].x - pts[j].x, pts[i].y - pts[j].y)
                XCTAssertGreaterThan(d, 50.0, "Nodes \(i) and \(j) overlap (distance \(d))")
            }
        }
    }
}
