import SwiftData
import SwiftUI

extension AICompanionChatWorkspaceView {
    // MARK: - Actions & Async 3-Tier Context Builder

    func bootstrapWorkspace() {
        selectedMode = store.defaultMode
        if cachedChapterTitles.count != book.chapters.count {
            cachedChapterTitles = book.sortedChapters.map(\.title)
        }
        reloadCharacters()
        let trimmedInitial = initialQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedInitial.isEmpty {
            // Fresh session focused on the incoming selection / query so prior threads aren't polluted.
            activeSessionID = UUID()
            activeSessionChapterIndex = currentChapterIndex
            if trimmedInitial.count <= 40 && !trimmedInitial.contains("请") {
                composerSeedText = trimmedInitial
            }
        } else if conversation.isEmpty,
                  let latest = memoryStore.sessions(for: book.id).first {
            restoreSession(latest)
        }
    }

    func restoreSession(_ record: AICompanionSessionRecord) {
        activeSessionID = record.id
        activeSessionChapterIndex = record.lastChapterIndex
        selectedMode = record.mode
        requestState.loadConversation(AICompanionConversation(turns: record.turns))
        configurationError = nil
    }

    func startFreshSession() {
        activeSessionID = UUID()
        activeSessionChapterIndex = currentChapterIndex
        requestState.resetConversation()
        lastContextSummaryChips = []
        configurationError = nil
    }

    func submitComposerText(_ rawText: String) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let inferredMode: AICompanionMode = {
            if trimmed.contains("本章") { return .chapterSummary }
            if trimmed.contains("谁") || trimmed.contains("人物") || trimmed.contains("关系") { return .characterLookup }
            return .recap
        }()
        sendPrompt(mode: inferredMode, displayText: trimmed, userQuery: trimmed)
    }

    func sendPrompt(mode: AICompanionMode, displayText: String, userQuery: String) {
        configurationError = nil
        selectedMode = mode
        let configuration: AICompanionRequestConfiguration
        do {
            configuration = try store.captureRequestConfiguration()
        } catch {
            configurationError = error.localizedDescription
            return
        }

        let isFollowUp = !conversation.isEmpty
        let historySnapshot = conversation
        let bookID = book.id
        let bookTitle = book.title
        let bookAuthor = book.author
        let sourceType = book.sourceType
        let chapterIndex = currentChapterIndex
        let chapterTitle = currentChapterTitle
        let currentRead = currentChapterText
        let lookback = store.contextChapterCount
        let descriptors = makeChapterDescriptors(through: chapterIndex)
        let characterSnapshots = characters.map {
            AIReadingContext.CharacterMemorySnapshot(
                name: $0.name,
                aliases: $0.aliasList.joined(separator: "、"),
                summary: $0.summary,
                firstSeenChapterIndex: $0.firstSeenChapterIndex,
                lastSeenChapterIndex: $0.lastSeenChapterIndex
            )
        }
        let digests = memoryStore.digests(for: bookID, throughChapterIndex: chapterIndex)
        let noteSnapshots = loadReaderNoteSnapshots(through: chapterIndex)
        let worldbuildingEntries = WorldbuildingCodexStore.shared.entries(for: bookID)
        let pendingClues = ForeshadowingStore.shared.clues(for: bookID).filter { $0.chapterIndex <= chapterIndex && $0.status == .pending }
        let prequelBlocks = loadLinkedPrequelMemoryBlocks()
        let cached = cachedChapters?.chapterIndex == chapterIndex ? cachedChapters?.items : nil
        let usageContext = AICompanionUsageContext(bookID: bookID, bookTitle: bookTitle, taskTag: "伴读·\(mode.rawValue)")

        let wireQuery: String = {
            let trimmed = userQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
            switch mode {
            case .recap: return "请总结前情提要。"
            case .characterLookup: return "请整理近期核心人物。"
            case .chapterSummary: return "请提炼本章精要。"
            }
        }()

        requestState.startStreamingEvents(
            beginTurnWith: displayText,
            wireText: wireQuery,
            chapterIndex: chapterIndex,
            onComplete: { [weak memoryStore] completed in
                activeSessionChapterIndex = chapterIndex
                _ = memoryStore?.saveSession(
                    bookID: bookID,
                    sessionID: activeSessionID,
                    mode: mode,
                    lastChapterIndex: chapterIndex,
                    conversation: completed
                )
            }
        ) { emitContent, emitThinking in
            let loadedChapters: [AIReadingContext.ChapterExcerpt]
            if let cached {
                loadedChapters = cached
            } else {
                loadedChapters = await Task.detached(priority: .userInitiated) {
                    AIReadingContext.loadReadableChaptersOffMain(
                        bookID: bookID,
                        sourceType: sourceType,
                        descriptors: descriptors,
                        throughChapterIndex: chapterIndex
                    )
                }.value
                cachedChapters = (chapterIndex, loadedChapters)
            }

            let richContext = await Task.detached(priority: .userInitiated) {
                AIReadingContext.buildRichContext(
                    mode: mode,
                    chapters: loadedChapters,
                    currentChapterIndex: chapterIndex,
                    currentChapterTitle: chapterTitle,
                    currentReadText: currentRead,
                    lookbackChapterCount: lookback,
                    userQuery: userQuery,
                    characters: characterSnapshots,
                    digests: digests,
                    notes: noteSnapshots,
                    worldbuilding: worldbuildingEntries,
                    pendingClues: pendingClues,
                    prequelBlocks: prequelBlocks
                )
            }.value

            guard !richContext.composedText.isEmpty else {
                throw NSError(
                    domain: "AICompanion",
                    code: 10,
                    userInfo: [NSLocalizedDescriptionKey: "当前没有可引用的已读正文，请先阅读正文后再使用伴读。"]
                )
            }
            lastContextSummaryChips = richContext.summaryChips

            let sessionPrompt = AIReadingCompanionStore.buildSessionPrompt(
                mode: mode,
                bookTitle: bookTitle,
                author: bookAuthor,
                currentChapterTitle: chapterTitle,
                contextExcerpt: richContext.composedText,
                userQuery: userQuery,
                customInstruction: configuration.customInstruction,
                persona: configuration.persona,
                personaDirectiveOverride: configuration.customPersonaDirective
            )

            if isFollowUp {
                return try await store.continueSession(
                    systemPrompt: sessionPrompt.system,
                    conversation: historySnapshot,
                    question: wireQuery,
                    configuration: configuration,
                    usageContext: usageContext,
                    onDelta: emitContent,
                    onThinking: emitThinking
                )
            } else {
                return try await store.streamMessages(
                    systemPrompt: sessionPrompt.system,
                    messages: [(role: "user", content: sessionPrompt.firstUser)],
                    configuration: configuration,
                    usageContext: usageContext,
                    onDelta: emitContent,
                    onThinking: emitThinking
                )
            }
        }
    }

    func regenerateLastTurn() {
        guard let lastUser = requestState.prepareRegenerateLastTurn() else { return }
        sendPrompt(mode: selectedMode, displayText: lastUser.displayText, userQuery: lastUser.wireText)
    }

    func persistCurrentSession() {
        activeSessionChapterIndex = currentChapterIndex
        _ = memoryStore.saveSession(
            bookID: book.id,
            sessionID: activeSessionID,
            mode: selectedMode,
            lastChapterIndex: currentChapterIndex,
            conversation: conversation
        )
    }

    func makeChapterDescriptors(through maxIndex: Int) -> [AIReadingContext.ChapterDiskDescriptor] {
        let sorted = book.sortedChapters
        let upper = min(max(0, maxIndex + 1), sorted.count)
        guard upper > 0 else { return [] }
        return sorted[0..<upper].enumerated().map { idx, ch in
            AIReadingContext.ChapterDiskDescriptor(
                index: idx,
                title: ch.title,
                cachedContent: ch.cachedContent,
                byteOffset: ch.byteOffset,
                byteLength: ch.byteLength,
                url: ch.url
            )
        }
    }

    func loadReaderNoteSnapshots(through maxIndex: Int) -> [AIReadingContext.ReaderNoteSnapshot] {
        let targetBookID = book.id
        let descriptor = FetchDescriptor<LocalReaderNote>(
            predicate: #Predicate { $0.bookID == targetBookID && $0.chapterIndex <= maxIndex },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        let fetched = (try? modelContext.fetch(descriptor)) ?? []
        return fetched.prefix(10).map {
            AIReadingContext.ReaderNoteSnapshot(
                chapterIndex: $0.chapterIndex,
                excerpt: $0.paragraphExcerpt,
                content: $0.content
            )
        }
    }

    func reloadCharacters() {
        characters = BookCharacterStore.entries(
            bookID: book.id,
            throughChapterIndex: currentChapterIndex,
            in: modelContext
        )
    }

    func extractCharacters() {
        guard !isExtractingCharacters else { return }
        do {
            let configuration = try store.captureRequestConfiguration()
            isExtractingCharacters = true
            characterError = nil
            let bookID = book.id
            let bookTitle = book.title
            let sourceType = book.sourceType
            let chapterIndex = currentChapterIndex
            let chapterTitle = currentChapterTitle
            let currentRead = currentChapterText
            let lookback = store.contextChapterCount
            let descriptors = makeChapterDescriptors(through: chapterIndex)
            let existingChars = characters
            Task { @MainActor in
                defer { isExtractingCharacters = false }
                let loaded = await Task.detached(priority: .userInitiated) {
                    AIReadingContext.loadReadableChaptersOffMain(
                        bookID: bookID,
                        sourceType: sourceType,
                        descriptors: descriptors,
                        throughChapterIndex: chapterIndex
                    )
                }.value
                let excerpt = AIReadingContext.excerpt(
                    mode: .characterLookup,
                    chapters: loaded,
                    currentChapterIndex: chapterIndex,
                    currentChapterTitle: chapterTitle,
                    currentReadText: currentRead,
                    chapterCount: lookback
                )
                guard !excerpt.isEmpty else {
                    characterError = "还没有可提取的已读正文。"
                    return
                }
                let prompt = BookCharacterStore.extractionPrompt(
                    bookTitle: bookTitle,
                    throughChapterIndex: chapterIndex,
                    contextExcerpt: excerpt,
                    existing: existingChars
                )
                do {
                    let reply = try await store.askWithPrompt(
                        systemPrompt: prompt.system,
                        userPrompt: prompt.user,
                        configuration: configuration,
                        usageContext: AICompanionUsageContext(bookID: bookID, bookTitle: bookTitle, taskTag: "人物志提取")
                    )
                    let drafts = AICharacterDraft.parse(reply)
                    guard !drafts.isEmpty else {
                        characterError = "没有从已读内容里识别出明确的人物条目。"
                        return
                    }
                    try BookCharacterStore.merge(
                        drafts,
                        bookID: bookID,
                        bookTitle: bookTitle,
                        chapterIndex: chapterIndex,
                        into: modelContext
                    )
                    try modelContext.save()
                    reloadCharacters()
                } catch {
                    if !(error is CancellationError) {
                        characterError = error.localizedDescription
                    }
                }
            }
        } catch {
            characterError = error.localizedDescription
        }
    }

    func compressRecentPlotDigest(rangeOverride: ClosedRange<Int>? = nil) {
        guard !isCompressingDigest else { return }
        do {
            let configuration = try store.captureRequestConfiguration(tier: .fast)
            isCompressingDigest = true
            digestError = nil
            let bookID = book.id
            let bookTitle = book.title
            let sourceType = book.sourceType
            let endIdx = rangeOverride?.upperBound ?? currentChapterIndex
            let span = max(1, min(12, store.contextChapterCount))
            let startIdx = rangeOverride?.lowerBound ?? max(0, endIdx - (span - 1))
            let chapterTitle = currentChapterTitle
            let currentRead = (endIdx == currentChapterIndex) ? currentChapterText : ""
            let descriptors = makeChapterDescriptors(through: endIdx)
            let rangeLabel = startIdx == endIdx ? "第 \(startIdx + 1) 章" : "第 \(startIdx + 1)–\(endIdx + 1) 章"
            Task { @MainActor in
                defer { isCompressingDigest = false }
                let loaded = await Task.detached(priority: .userInitiated) {
                    AIReadingContext.loadReadableChaptersOffMain(
                        bookID: bookID,
                        sourceType: sourceType,
                        descriptors: descriptors,
                        throughChapterIndex: endIdx
                    )
                }.value
                let excerpt: String
                if let rangeOverride {
                    let slice = loaded
                        .filter { rangeOverride.contains($0.index) && !$0.text.isEmpty }
                        .sorted { $0.index < $1.index }
                    let perChapterBudget = max(500, 9600 / max(1, slice.count))
                    excerpt = slice
                        .map { "【第\($0.index + 1)章 \($0.title)】\n\(AIReadingContext.balancedTrim($0.text, maxChars: perChapterBudget))" }
                        .joined(separator: "\n\n")
                } else {
                    excerpt = AIReadingContext.excerpt(
                        mode: .recap,
                        chapters: loaded,
                        currentChapterIndex: endIdx,
                        currentChapterTitle: chapterTitle,
                        currentReadText: currentRead,
                        chapterCount: span
                    )
                }
                guard !excerpt.isEmpty else {
                    digestError = "当前没有可压缩的已读正文。"
                    return
                }
                let prompt = AIReadingCompanionStore.buildRollingDigestPrompt(
                    bookTitle: bookTitle,
                    rangeLabel: rangeLabel,
                    chapterExcerpts: excerpt
                )
                do {
                    let summary = try await store.askWithPrompt(
                        systemPrompt: prompt.system,
                        userPrompt: prompt.user,
                        maxTokens: 600,
                        configuration: configuration,
                        usageContext: AICompanionUsageContext(bookID: bookID, bookTitle: bookTitle, taskTag: "阶段剧情压缩")
                    )
                    _ = memoryStore.upsertPlotDigest(
                        bookID: bookID,
                        startChapterIndex: startIdx,
                        endChapterIndex: endIdx,
                        summary: summary
                    )
                    dismissedDigestReminderChapter = nil
                } catch {
                    if !(error is CancellationError) {
                        digestError = error.localizedDescription
                    }
                }
            }
        } catch {
            digestError = error.localizedDescription
        }
    }

    // MARK: - Foreshadowing, Worldbuilding, Series Prequels & Podcast TTS

    func extractForeshadowingClues() {
        guard !isExtractingClues else { return }
        do {
            let configuration = try store.captureRequestConfiguration(tier: .strong)
            isExtractingClues = true
            clueStatusMessage = nil
            let bookID = book.id
            let bookTitle = book.title
            let sourceType = book.sourceType
            let chapterIndex = currentChapterIndex
            let chapterTitle = currentChapterTitle
            let currentRead = currentChapterText
            let lookback = store.contextChapterCount
            let descriptors = makeChapterDescriptors(through: chapterIndex)
            Task { @MainActor in
                defer { isExtractingClues = false }
                let loaded = await Task.detached(priority: .userInitiated) {
                    AIReadingContext.loadReadableChaptersOffMain(
                        bookID: bookID,
                        sourceType: sourceType,
                        descriptors: descriptors,
                        throughChapterIndex: chapterIndex
                    )
                }.value
                let excerpt = AIReadingContext.excerpt(
                    mode: .recap,
                    chapters: loaded,
                    currentChapterIndex: chapterIndex,
                    currentChapterTitle: chapterTitle,
                    currentReadText: currentRead,
                    chapterCount: lookback
                )
                guard !excerpt.isEmpty else {
                    clueStatusMessage = "暂无可分析的已读正文。"
                    return
                }
                let prompt = AIReadingCompanionStore.buildForeshadowingExtractionPrompt(
                    bookTitle: bookTitle,
                    currentChapterTitle: chapterTitle,
                    contextExcerpt: excerpt
                )
                do {
                    let reply = try await store.askWithPrompt(
                        systemPrompt: prompt.system,
                        userPrompt: prompt.user,
                        maxTokens: 900,
                        configuration: configuration,
                        usageContext: AICompanionUsageContext(bookID: bookID, bookTitle: bookTitle, taskTag: "伏笔提取")
                    )
                    let drafts = AIForeshadowingDraft.parse(reply)
                    let existing = ForeshadowingStore.shared.clues(for: bookID)
                    var added = 0
                    for draft in drafts {
                        let duplicate = existing.contains { $0.note == draft.note || (!draft.excerpt.isEmpty && $0.excerpt == draft.excerpt) }
                        if !duplicate {
                            ForeshadowingStore.shared.addClue(
                                bookID: bookID,
                                bookTitle: bookTitle,
                                chapterIndex: chapterIndex,
                                chapterTitle: chapterTitle,
                                excerpt: draft.excerpt,
                                note: draft.note,
                                category: draft.category
                            )
                            added += 1
                        }
                    }
                    clueStatusMessage = added > 0 ? "已新收录 \(added) 条伏笔线索。" : "未发现新的不重复伏笔线索。"
                } catch {
                    if !(error is CancellationError) {
                        clueStatusMessage = error.localizedDescription
                    }
                }
            }
        } catch {
            clueStatusMessage = error.localizedDescription
        }
    }

    func checkForeshadowingResolutions() {
        guard !isCheckingClueResolutions else { return }
        let pending = ForeshadowingStore.shared.clues(for: book.id)
            .filter { $0.status == .pending && $0.chapterIndex <= currentChapterIndex }
        guard !pending.isEmpty else {
            clueStatusMessage = "当前没有待回收伏笔。"
            return
        }
        do {
            let configuration = try store.captureRequestConfiguration(tier: .strong)
            isCheckingClueResolutions = true
            clueStatusMessage = nil
            let bookID = book.id
            let bookTitle = book.title
            let sourceType = book.sourceType
            let chapterIndex = currentChapterIndex
            let chapterTitle = currentChapterTitle
            let currentRead = currentChapterText
            let lookback = store.contextChapterCount
            let descriptors = makeChapterDescriptors(through: chapterIndex)
            let pendingSnapshot = pending
            Task { @MainActor in
                defer { isCheckingClueResolutions = false }
                let loaded = await Task.detached(priority: .userInitiated) {
                    AIReadingContext.loadReadableChaptersOffMain(
                        bookID: bookID,
                        sourceType: sourceType,
                        descriptors: descriptors,
                        throughChapterIndex: chapterIndex
                    )
                }.value
                let excerpt = AIReadingContext.excerpt(
                    mode: .recap,
                    chapters: loaded,
                    currentChapterIndex: chapterIndex,
                    currentChapterTitle: chapterTitle,
                    currentReadText: currentRead,
                    chapterCount: lookback
                )
                guard !excerpt.isEmpty else {
                    clueStatusMessage = "暂无可核对的近期已读正文。"
                    return
                }
                let inputs = pendingSnapshot.enumerated().map { idx, clue in
                    (index: idx, chapterLabel: "第\(clue.chapterIndex + 1)章", note: clue.note.isEmpty ? clue.excerpt : clue.note)
                }
                let prompt = AIReadingCompanionStore.buildForeshadowingResolutionPrompt(
                    bookTitle: bookTitle,
                    pendingClues: inputs,
                    recentExcerpts: excerpt
                )
                do {
                    let reply = try await store.askWithPrompt(
                        systemPrompt: prompt.system,
                        userPrompt: prompt.user,
                        maxTokens: 700,
                        configuration: configuration,
                        usageContext: AICompanionUsageContext(bookID: bookID, bookTitle: bookTitle, taskTag: "伏笔回收核对")
                    )
                    let matches = AIForeshadowingResolutionMatch.parse(reply)
                    var resolved = 0
                    for match in matches {
                        if let idx = match.clueIndex, pendingSnapshot.indices.contains(idx) {
                            ForeshadowingStore.shared.markResolved(
                                id: pendingSnapshot[idx].id,
                                atChapterIndex: chapterIndex,
                                chapterTitle: chapterTitle,
                                resolutionNote: match.resolutionNote
                            )
                            resolved += 1
                        }
                    }
                    clueStatusMessage = resolved > 0 ? "已确认并标记 \(resolved) 条旧伏笔回收！" : "近期已读章节暂未发现明确回收的旧伏笔。"
                } catch {
                    if !(error is CancellationError) {
                        clueStatusMessage = error.localizedDescription
                    }
                }
            }
        } catch {
            clueStatusMessage = error.localizedDescription
        }
    }

    func extractWorldbuildingCodex() {
        guard !isExtractingCodex else { return }
        do {
            let configuration = try store.captureRequestConfiguration(tier: .strong)
            isExtractingCodex = true
            codexStatusMessage = nil
            let bookID = book.id
            let bookTitle = book.title
            let sourceType = book.sourceType
            let chapterIndex = currentChapterIndex
            let chapterTitle = currentChapterTitle
            let currentRead = currentChapterText
            let lookback = store.contextChapterCount
            let descriptors = makeChapterDescriptors(through: chapterIndex)
            Task { @MainActor in
                defer { isExtractingCodex = false }
                let loaded = await Task.detached(priority: .userInitiated) {
                    AIReadingContext.loadReadableChaptersOffMain(
                        bookID: bookID,
                        sourceType: sourceType,
                        descriptors: descriptors,
                        throughChapterIndex: chapterIndex
                    )
                }.value
                let excerpt = AIReadingContext.excerpt(
                    mode: .recap,
                    chapters: loaded,
                    currentChapterIndex: chapterIndex,
                    currentChapterTitle: chapterTitle,
                    currentReadText: currentRead,
                    chapterCount: lookback
                )
                guard !excerpt.isEmpty else {
                    codexStatusMessage = "暂无可提炼的已读正文。"
                    return
                }
                let prompt = AIReadingCompanionStore.buildWorldbuildingExtractionPrompt(
                    bookTitle: bookTitle,
                    currentChapterTitle: chapterTitle,
                    contextExcerpt: excerpt
                )
                do {
                    let reply = try await store.askWithPrompt(
                        systemPrompt: prompt.system,
                        userPrompt: prompt.user,
                        maxTokens: 900,
                        configuration: configuration,
                        usageContext: AICompanionUsageContext(bookID: bookID, bookTitle: bookTitle, taskTag: "世界观词条提取")
                    )
                    let drafts = AIWorldbuildingDraft.parse(reply)
                    let beforeCount = WorldbuildingCodexStore.shared.entries(for: bookID).count
                    for draft in drafts {
                        WorldbuildingCodexStore.shared.add(
                            WorldbuildingEntry(
                                bookID: bookID,
                                category: draft.category,
                                name: draft.name,
                                summary: draft.summary,
                                tierRank: draft.tierRank,
                                firstSeenChapterIndex: chapterIndex
                            )
                        )
                    }
                    let added = max(0, WorldbuildingCodexStore.shared.entries(for: bookID).count - beforeCount)
                    codexStatusMessage = added > 0 ? "已新收录 \(added) 条世界观词条，支持划词秒查。" : "未发现新的设定词条。"
                } catch {
                    if !(error is CancellationError) {
                        codexStatusMessage = error.localizedDescription
                    }
                }
            }
        } catch {
            codexStatusMessage = error.localizedDescription
        }
    }

    func loadLinkedPrequelMemoryBlocks() -> [AIReadingContext.PrequelMemoryBlock] {
        let linkedIDs = SeriesUniverseKnowledgeService.sharedSiblingBookIDs(
            for: book.id,
            memoryStore: memoryStore
        )
        guard !linkedIDs.isEmpty else { return [] }
        let allBooks = (try? modelContext.fetch(FetchDescriptor<Book>())) ?? []
        let byID = Dictionary(uniqueKeysWithValues: allBooks.map { ($0.id, $0) })
        return linkedIDs.compactMap { prequelID -> AIReadingContext.PrequelMemoryBlock? in
            guard let prequel = byID[prequelID] else { return nil }
            let ceiling = max(0, prequel.currentChapterIndex)
            let digests = memoryStore.digests(for: prequelID, throughChapterIndex: ceiling)
            let chars = BookCharacterStore.entries(bookID: prequelID, throughChapterIndex: ceiling, in: modelContext)
                .map {
                    AIReadingContext.CharacterMemorySnapshot(
                        name: $0.name,
                        aliases: $0.aliasList.joined(separator: "、"),
                        summary: $0.summary,
                        firstSeenChapterIndex: $0.firstSeenChapterIndex,
                        lastSeenChapterIndex: $0.lastSeenChapterIndex
                    )
                }
            let lore = WorldbuildingCodexStore.shared.entries(for: prequelID, throughChapterIndex: ceiling)
            guard !digests.isEmpty || !chars.isEmpty || !lore.isEmpty else { return nil }
            return AIReadingContext.PrequelMemoryBlock(
                bookTitle: prequel.title,
                digests: digests,
                characters: chars,
                worldbuilding: lore
            )
        }
    }

    func toggleSpeakTurn(_ turn: AICompanionTurn) {
        if speakingTurnID == turn.id {
            stopSpeakingCompanion()
            return
        }
        stopSpeakingCompanion()
        speakingTurnID = turn.id
        let text = turn.displayText
        podcastTask = Task { @MainActor in
            defer {
                if speakingTurnID == turn.id { speakingTurnID = nil }
            }
            try? await ttsPlayer.speakCompanionBrief(text: text)
        }
    }

    func stopSpeakingCompanion() {
        podcastTask?.cancel()
        podcastTask = nil
        speakingTurnID = nil
        isGeneratingPodcast = false
        ttsPlayer.stopCompanionBrief()
    }

    func playChapterEndPodcast() {
        guard !isGeneratingPodcast else { return }
        stopSpeakingCompanion()
        configurationError = nil
        let configuration: AICompanionRequestConfiguration
        do {
            configuration = try store.captureRequestConfiguration(tier: .fast)
        } catch {
            configurationError = error.localizedDescription
            return
        }
        isGeneratingPodcast = true
        let bookID = book.id
        let bookTitle = book.title
        let sourceType = book.sourceType
        let chapterIndex = currentChapterIndex
        let chapterTitle = currentChapterTitle
        let currentRead = currentChapterText
        let descriptors = makeChapterDescriptors(through: chapterIndex)
        let usageContext = AICompanionUsageContext(bookID: bookID, bookTitle: bookTitle, taskTag: "章末播客闲聊")

        requestState.startStreamingEvents(
            beginTurnWith: "听一分钟章末伴读播客",
            wireText: "请录一段刚读完《\(chapterTitle)》的一分钟口语化伴读闲聊。",
            chapterIndex: chapterIndex,
            onComplete: { [weak memoryStore] completed in
                activeSessionChapterIndex = chapterIndex
                _ = memoryStore?.saveSession(
                    bookID: bookID,
                    sessionID: activeSessionID,
                    mode: .chapterSummary,
                    lastChapterIndex: chapterIndex,
                    conversation: completed
                )
            }
        ) { emitContent, emitThinking in
            defer { isGeneratingPodcast = false }
            let loaded = await Task.detached(priority: .userInitiated) {
                AIReadingContext.loadReadableChaptersOffMain(
                    bookID: bookID,
                    sourceType: sourceType,
                    descriptors: descriptors,
                    throughChapterIndex: chapterIndex
                )
            }.value
            let excerpt = AIReadingContext.excerpt(
                mode: .recap,
                chapters: loaded,
                currentChapterIndex: chapterIndex,
                currentChapterTitle: chapterTitle,
                currentReadText: currentRead,
                chapterCount: 2
            )
            guard !excerpt.isEmpty else {
                throw NSError(domain: "AICompanion", code: 11, userInfo: [NSLocalizedDescriptionKey: "当前没有可播报的已读正文。"])
            }
            let prompt = AIReadingCompanionStore.buildPodcastRecapPrompt(
                bookTitle: bookTitle,
                currentChapterTitle: chapterTitle,
                contextExcerpt: excerpt,
                personaDirective: configuration.effectivePersonaDirective
            )
            let script = try await store.streamMessages(
                systemPrompt: prompt.system,
                messages: [(role: "user", content: prompt.user)],
                maxTokens: 420,
                configuration: configuration,
                usageContext: usageContext,
                onDelta: emitContent,
                onThinking: emitThinking
            )
            if let lastID = requestState.conversation.turns.last(where: { $0.role == .assistant })?.id {
                speakingTurnID = lastID
                podcastTask = Task { @MainActor in
                    defer {
                        if speakingTurnID == lastID { speakingTurnID = nil }
                    }
                    try? await ttsPlayer.speakCompanionBrief(text: script)
                }
            }
            return script
        }
    }

    func previousUserPrompt(before assistantTurnID: UUID) -> String? {
        guard let idx = conversation.turns.firstIndex(where: { $0.id == assistantTurnID }), idx > 0 else {
            return nil
        }
        return conversation.turns[..<idx].last(where: { $0.role == .user })?.displayText
    }

    func saveTurnAsBookNote(_ turn: AICompanionTurn) {
        let excerpt = initialQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = LocalReaderNote(
            bookID: book.id,
            chapterIndex: currentChapterIndex,
            paragraphIndex: -1,
            paragraphExcerpt: String(excerpt.prefix(240)),
            content: turn.displayText,
            bookTitle: book.title,
            chapterTitle: currentChapterTitle
        )
        modelContext.insert(note)
        try? modelContext.save()
        savedNoteTurnIDs.insert(turn.id)
    }

    func saveTurnAsPlotDigest(_ turn: AICompanionTurn) {
        let endIdx = turn.chapterIndex ?? currentChapterIndex
        let startIdx = max(0, endIdx - max(0, store.contextChapterCount - 1))
        if memoryStore.upsertPlotDigest(
            bookID: book.id,
            startChapterIndex: startIdx,
            endChapterIndex: endIdx,
            summary: turn.displayText
        ) != nil {
            savedDigestTurnIDs.insert(turn.id)
        }
    }
}
