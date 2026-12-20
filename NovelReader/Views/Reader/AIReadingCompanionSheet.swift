import SwiftData
import SwiftUI

/// In-reader AI Reading Companion sheet: streaming recaps, follow-up questions, and a spoiler-safe
/// character archive (人物志) built from what the reader has actually read.
struct AIReadingCompanionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var ttsPlayer
    @Environment(\.modelContext) private var modelContext

    let book: Book
    let currentChapterIndex: Int
    let currentChapterTitle: String
    let currentChapterText: String
    var initialQuery: String = ""

    @State private var store = AIReadingCompanionStore.shared
    @State private var selectedMode: AICompanionMode = .recap
    @State private var queryText: String = ""
    @State private var followUpText: String = ""
    @State private var requestState = AICompanionRequestState()
    @State private var configurationError: String?
    @State private var showConfig = false
    @State private var characters: [BookCharacterEntry] = []
    @State private var isExtractingCharacters = false
    @State private var characterError: String?
    @State private var showCharacterGraph = false
    @State private var savedNoteTurnIDs: Set<UUID> = []
    @FocusState private var followUpFocused: Bool

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var conversation: AICompanionConversation { requestState.conversation }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        modeSelector
                        profileStrip
                        configSection
                        characterArchive

                        if conversation.isEmpty {
                            triggerButton
                        } else {
                            transcript
                        }

                        if let errorMessage = configurationError ?? requestState.errorMessage {
                            errorCard(errorMessage)
                        }

                        composer
                    }
                    .padding(16)
                }
                .onChange(of: conversation.turns.last?.displayText) { _, _ in
                    guard let lastID = conversation.turns.last?.id else { return }
                    withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(lastID, anchor: .bottom) }
                }
            }
            .studyCanvas(palette)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("AI 伴读助手")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !conversation.isEmpty {
                        Button("清空") { requestState.resetConversation() }
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        requestState.cancel()
                        dismiss()
                    }
                    .foregroundStyle(palette.accent)
                }
            }
            .onAppear {
                if !initialQuery.isEmpty {
                    selectedMode = .characterLookup
                    queryText = initialQuery
                } else {
                    selectedMode = store.defaultMode
                }
                if !store.isConfigured { showConfig = true }
                reloadCharacters()
            }
            .onSubmit { store.flushCredentials() }
            .onDisappear {
                requestState.cancel()
                store.flushCredentials()
            }
            .sheet(isPresented: $showCharacterGraph) {
                CharacterRelationGraphSheet(
                    book: book,
                    currentChapterIndex: currentChapterIndex
                )
            }
        }
    }

    // MARK: - Sections

    private var modeSelector: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ForEach(AICompanionMode.allCases) { mode in
                    let selected = (selectedMode == mode)
                    Button {
                        guard !requestState.isLoading else { return }
                        // Switching mode is a new task, not a follow-up: stale answers would contradict it.
                        if selectedMode != mode { requestState.resetConversation() }
                        selectedMode = mode
                    } label: {
                        Label(mode.rawValue, systemImage: mode.systemIcon)
                            .font(.caption.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(
                                selected ? palette.primaryButtonBg : palette.cardSurface,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(palette.cardBorder, lineWidth: selected ? 0 : 0.7)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(requestState.isLoading)
                }
            }

            Text(selectedMode.subtitle)
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
                .padding(.horizontal, 4)

            if selectedMode == .characterLookup {
                TextField("输入想查询的人物名/门派/法宝（留空则汇总近期核心人物）", text: $queryText)
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .studyCard(palette, cornerRadius: 12)
            }

            if !initialQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        quickSelectionPromptPill("查典故与历史背景", icon: "building.columns") {
                            selectedMode = .characterLookup
                            queryText = "请不剧透解释这段引文中的历史背景、地名典故或专有名词：\(initialQuery)"
                            runCompanion()
                        }
                        quickSelectionPromptPill("不剧透解伏笔", icon: "eye") {
                            selectedMode = .recap
                            queryText = "请结合已读章节不剧透分析这段话与前文的呼应或伏笔：\(initialQuery)"
                            runCompanion()
                        }
                        quickSelectionPromptPill("白话 / 精译解读", icon: "text.quote") {
                            selectedMode = .chapterSummary
                            queryText = "请把这段文字转成通俗易懂的现代解读并提炼潜台词：\(initialQuery)"
                            runCompanion()
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var profileStrip: some View {
        if store.profiles.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(store.profiles) { profile in
                        let selected = (profile.id == store.activeProfile.id)
                        Button {
                            store.selectProfile(profile.id)
                        } label: {
                            HStack(spacing: 4) {
                                Text(profile.name)
                                    .font(.caption.weight(selected ? .semibold : .regular))
                                Text(profile.apiProtocol.shortBadge)
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .opacity(0.8)
                            }
                            .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(selected ? palette.primaryButtonBg : palette.cardSurface, in: Capsule())
                            .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: selected ? 0 : 0.7))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var configSection: some View {
        DisclosureGroup(isExpanded: $showConfig) {
            VStack(alignment: .leading, spacing: 10) {
                Picker("接口协议", selection: $store.apiProtocol) {
                    ForEach(AICompanionProtocol.allCases) { proto in
                        Text(proto.displayName).tag(proto)
                    }
                }
                .pickerStyle(.menu)
                .tint(palette.accent)

                configField("API Base URL（如 https://api.deepseek.com/v1）", text: $store.baseURL)

                SecureField("API Key（安全保存在 Keychain）", text: $store.apiKey)
                    .font(.caption)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                CredentialStatusView(state: store.credentialState, palette: palette, retry: store.retryCredential)

                configField("模型名（如 gpt-4o-mini / deepseek-chat）", text: $store.modelName)

                if !ttsPlayer.engineConfig.openAIAPIKey.isEmpty {
                    Button("复用听书配置里的 OpenAI Key") {
                        store.apiKey = ttsPlayer.engineConfig.openAIAPIKey
                        if !ttsPlayer.engineConfig.openAIBaseURL.isEmpty {
                            store.baseURL = ttsPlayer.engineConfig.openAIBaseURL
                        }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.accent)
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 8)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: store.isConfigured ? "checkmark.seal.fill" : "key.fill")
                    .foregroundStyle(palette.accent)
                Text(
                    store.isConfigured
                        ? "\(store.activeProfile.name)（\(store.apiProtocol.shortBadge) · \(store.modelName)）"
                        : "配置 AI 接口（支持 Chat / Responses / Claude / Gemini）"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
                .lineLimit(1)
            }
        }
        .tint(palette.accent)
        .padding(14)
        .studyCard(palette)
    }

    private func configField(_ placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .font(.caption)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(10)
            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private var characterArchive: some View {
        if characters.isEmpty {
            // The archive is empty on first use, so the extraction entry point cannot live inside it.
            HStack(spacing: 8) {
                Image(systemName: "person.text.rectangle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.accent)
                Text("从已读内容整理本书人物志")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                if isExtractingCharacters {
                    ProgressView().controlSize(.mini)
                } else {
                    Button("整理") { extractCharacters() }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .buttonStyle(.plain)
                        .disabled(requestState.isLoading)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .studyCard(palette, cornerRadius: 12)

            if let characterError {
                Text(characterError)
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                    .padding(.horizontal, 4)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text("随读人物志")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                    Text("截至第 \(currentChapterIndex + 1) 章")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(palette.inkMuted)
                    Spacer()
                    Button {
                        showCharacterGraph = true
                    } label: {
                        Label("关系图谱", systemImage: "point.3.connected.trianglepath.dotted")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                    .buttonStyle(.plain)
                    Button {
                        extractCharacters()
                    } label: {
                        if isExtractingCharacters {
                            ProgressView().controlSize(.mini)
                        } else {
                            Label("更新", systemImage: "arrow.triangle.2.circlepath")
                                .font(.caption2)
                                .foregroundStyle(palette.inkSecondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(isExtractingCharacters || requestState.isLoading)
                }

                ForEach(characters.prefix(12)) { entry in
                    let milestones = BookCharacterStore.timeline(for: entry, throughChapterIndex: currentChapterIndex)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(entry.name)
                                .font(.bookSerif(size: 14, weight: .semibold))
                                .foregroundStyle(palette.inkPrimary)
                            if !entry.aliasList.isEmpty {
                                Text(entry.aliasList.joined(separator: " · "))
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(palette.inkMuted)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text(entry.firstSeenChapterIndex == entry.lastSeenChapterIndex
                                 ? "第\(entry.firstSeenChapterIndex + 1)章"
                                 : "第\(entry.firstSeenChapterIndex + 1)→\(entry.lastSeenChapterIndex + 1)章")
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundStyle(palette.accent)
                        }
                        if !entry.summary.isEmpty {
                            Text(entry.summary)
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                                .lineSpacing(2)
                        }
                        if milestones.count > 1 {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(milestones) { point in
                                        Text("第\(point.chapterIndex + 1)章")
                                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                                            .foregroundStyle(palette.inkSecondary)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(palette.cardElevated, in: Capsule())
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                if let characterError {
                    Text(characterError)
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .padding(14)
            .studyCard(palette)
        }
    }

    private var triggerButton: some View {
        Button {
            runCompanion()
        } label: {
            HStack(spacing: 8) {
                if requestState.isLoading {
                    ProgressView().tint(palette.primaryButtonFg)
                } else {
                    Image(systemName: "sparkles")
                }
                Text(requestState.isLoading ? "正在梳理已读内容…" : "开始「\(selectedMode.rawValue)」")
            }
            .frame(maxWidth: .infinity)
        }
        .disabled(requestState.isLoading)
        .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
    }

    private var transcript: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(conversation.turns) { turn in
                turnBubble(turn).id(turn.id)
            }
        }
    }

    @ViewBuilder
    private func turnBubble(_ turn: AICompanionTurn) -> some View {
        switch turn.role {
        case .user:
            HStack {
                Spacer(minLength: 40)
                Text(turn.displayText)
                    .font(.subheadline)
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        case .assistant:
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("伴读 · 截至当前阅读位置")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                    Spacer()
                    if !turn.isStreaming, !turn.displayText.isEmpty {
                        HStack(spacing: 12) {
                            let isSaved = savedNoteTurnIDs.contains(turn.id)
                            Button {
                                saveTurnAsBookNote(turn)
                            } label: {
                                Label(isSaved ? "已存批注" : "存为批注", systemImage: isSaved ? "checkmark.circle.fill" : "bookmark.fill")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(isSaved ? palette.accent : palette.inkSecondary)
                            }
                            .buttonStyle(.plain)
                            .disabled(isSaved)

                            Button {
                                UIPasteboard.general.string = turn.displayText
                            } label: {
                                Label("复制", systemImage: "doc.on.doc")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkSecondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if turn.displayText.isEmpty {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("正在生成…").font(.caption2).foregroundStyle(palette.inkMuted)
                    }
                } else {
                    Text(turn.displayText)
                        .font(.bookSerif(size: 15, weight: .regular))
                        .lineSpacing(6)
                        .foregroundStyle(palette.inkPrimary)
                        .textSelection(.enabled)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studyCard(palette)
        }
    }

    private func errorCard(_ message: String) -> some View {
        Text(message)
            .font(.caption)
            .foregroundStyle(palette.accent)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studyCard(palette, cornerRadius: 12, elevated: true)
    }

    @ViewBuilder
    private var composer: some View {
        if !conversation.isEmpty {
            HStack(spacing: 8) {
                TextField("继续追问（同样不会剧透）", text: $followUpText, axis: .vertical)
                    .font(.subheadline)
                    .lineLimit(1...4)
                    .focused($followUpFocused)
                    .disabled(requestState.isLoading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                Button {
                    if requestState.isLoading { requestState.stopStreaming() } else { sendFollowUp() }
                } label: {
                    Image(systemName: requestState.isLoading ? "stop.fill" : "arrow.up")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(width: 36, height: 36)
                        .background(palette.primaryButtonBg, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!requestState.isLoading && followUpText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel(requestState.isLoading ? "停止生成" : "发送追问")
            }
        }
    }

    // MARK: - Actions

    private func loadChapterTextSyncIfAvailable(_ chapter: Chapter) -> String {
        if let cached = chapter.cachedContent, !cached.isEmpty {
            return cached
        }
        switch book.sourceType {
        case .localTXT:
            let fileURL = LocalFileStorage.normalizedTXTURL(for: book.id)
            guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return "" }
            defer { try? handle.close() }
            guard (try? handle.seek(toOffset: UInt64(max(0, chapter.byteOffset)))) != nil,
                  let data = try? handle.read(upToCount: max(0, chapter.byteLength)),
                  let raw = String(data: data, encoding: .utf8) else { return "" }
            return LocalTXTProvider.cleanChapterBody(raw, title: chapter.title)
        case .localEPUB:
            let extractDir = LocalFileStorage.epubExtractDirectory(for: book.id).standardizedFileURL
            let candidate = URL(fileURLWithPath: chapter.url, relativeTo: extractDir).standardizedFileURL
            guard candidate.path.hasPrefix(extractDir.path + "/"),
                  let data = try? Data(contentsOf: candidate),
                  let html = try? LocalTXTProvider.decodeText(from: data),
                  let plain = try? LocalEPUBProvider.extractPlainText(fromXHTML: html) else { return "" }
            return plain
        default:
            return ""
        }
    }

    private func buildContextExcerpt() -> String {
        let sorted = book.sortedChapters
        let upper = min(max(0, currentChapterIndex), sorted.count)
        let firstChapter = max(0, upper - max(0, min(8, store.contextChapterCount) - 1))
        let previousSlice = (selectedMode == .chapterSummary || firstChapter >= upper)
            ? ArraySlice<Chapter>()
            : sorted[firstChapter..<upper]
        let chapterSnapshots: [AIReadingContext.ChapterExcerpt] = previousSlice.enumerated().map { offset, ch in
            AIReadingContext.ChapterExcerpt(
                index: firstChapter + offset,
                title: ch.title,
                text: loadChapterTextSyncIfAvailable(ch)
            )
        }
        return AIReadingContext.excerpt(
            mode: selectedMode,
            chapters: chapterSnapshots,
            currentChapterIndex: currentChapterIndex, currentChapterTitle: currentChapterTitle,
            currentReadText: currentChapterText, chapterCount: store.contextChapterCount
        )
    }

    private func runCompanion() {
        requestState.cancel()
        configurationError = nil
        do {
            let configuration = try store.captureRequestConfiguration()
            let mode = selectedMode
            let query = queryText
            let excerpt = buildContextExcerpt()
            guard !excerpt.isEmpty else {
                configurationError = "当前没有可引用的已读正文，请先阅读正文后再使用伴读。"
                return
            }
            let title = book.title
            let author = book.author
            let chapterTitle = currentChapterTitle
            // Build the session prompt once so the wire history matches what actually gets sent.
            let sessionPrompt = AIReadingCompanionStore.buildSessionPrompt(
                mode: mode,
                bookTitle: title,
                author: author,
                currentChapterTitle: chapterTitle,
                contextExcerpt: excerpt,
                userQuery: query,
                customInstruction: configuration.customInstruction
            )
            requestState.startStreaming(
                beginTurnWith: firstQuestionDisplay(mode: mode, query: query),
                wireText: sessionPrompt.firstUser
            ) { emit in
                try await store.streamMessages(
                    systemPrompt: sessionPrompt.system,
                    messages: [(role: "user", content: sessionPrompt.firstUser)],
                    configuration: configuration,
                    onDelta: emit
                )
            }
        } catch {
            showConfig = true
            configurationError = error.localizedDescription
        }
    }

    private func sendFollowUp() {
        let question = followUpText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        let excerpt = buildContextExcerpt()
        let systemPrompt = AIReadingCompanionStore.buildSessionPrompt(
            mode: selectedMode,
            bookTitle: book.title,
            author: book.author,
            currentChapterTitle: currentChapterTitle,
            contextExcerpt: excerpt,
            userQuery: queryText,
            customInstruction: store.customInstruction
        ).system
        do {
            let configuration = try store.captureRequestConfiguration()
            // Snapshot before the new turn is appended, so the question is sent exactly once.
            let history = conversation
            followUpText = ""
            followUpFocused = false
            requestState.startStreaming(beginTurnWith: question, wireText: question) { emit in
                try await store.continueSession(
                    systemPrompt: systemPrompt,
                    conversation: history,
                    question: question,
                    configuration: configuration,
                    onDelta: emit
                )
            }
        } catch {
            configurationError = error.localizedDescription
        }
    }

    private func firstQuestionDisplay(mode: AICompanionMode, query: String) -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        switch mode {
        case .recap: return "总结前情提要"
        case .chapterSummary: return "提炼本章精要"
        case .characterLookup: return trimmed.isEmpty ? "整理近期核心人物" : "速查「\(trimmed)」"
        }
    }

    private func reloadCharacters() {
        characters = BookCharacterStore.entries(
            bookID: book.id,
            throughChapterIndex: currentChapterIndex,
            in: modelContext
        )
    }

    private func extractCharacters() {
        guard !isExtractingCharacters else { return }
        let excerpt = buildContextExcerpt()
        guard !excerpt.isEmpty else {
            characterError = "还没有可提取的已读正文。"
            return
        }
        do {
            let configuration = try store.captureRequestConfiguration()
            let prompt = BookCharacterStore.extractionPrompt(
                bookTitle: book.title,
                throughChapterIndex: currentChapterIndex,
                contextExcerpt: excerpt,
                existing: characters
            )
            isExtractingCharacters = true
            characterError = nil
            let chapterIndex = currentChapterIndex
            let bookID = book.id
            let bookTitle = book.title
            Task { @MainActor in
                defer { isExtractingCharacters = false }
                do {
                    let reply = try await store.askWithPrompt(
                        systemPrompt: prompt.system,
                        userPrompt: prompt.user,
                        configuration: configuration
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

    private func quickSelectionPromptPill(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.accent)
                .padding(.horizontal, 11)
                .frame(minHeight: 34)
                .background(palette.accent.opacity(0.11), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(requestState.isLoading)
    }

    private func saveTurnAsBookNote(_ turn: AICompanionTurn) {
        let excerpt = (queryText.isEmpty ? initialQuery : queryText)
            .trimmingCharacters(in: .whitespacesAndNewlines)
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
}
