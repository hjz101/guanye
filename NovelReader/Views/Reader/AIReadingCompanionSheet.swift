import SwiftData
import SwiftUI

/// In-reader AI Reading Companion sheet: shallow L1 chat canvas with pinned Liquid Glass composer,
/// spoiler-safe 3-tier memory + local RAG recall, per-book session persistence, and L2 drawers.
struct AIReadingCompanionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let book: Book
    let currentChapterIndex: Int
    let currentChapterTitle: String
    let currentChapterText: String
    var initialQuery: String = ""
    var onJumpToChapter: ((Int) -> Void)? = nil

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            AICompanionChatWorkspaceView(
                book: book,
                currentChapterIndex: currentChapterIndex,
                currentChapterTitle: currentChapterTitle,
                currentChapterText: currentChapterText,
                initialQuery: initialQuery,
                isEmbeddedInSidebar: false,
                onJumpToChapter: onJumpToChapter.map { jump in
                    { index in
                        dismiss()
                        jump(index)
                    }
                },
                onDismissHost: { dismiss() }
            )
            .studyCanvas(palette)
            .navigationTitle("AI 伴读")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
        }
    }
}

/// Reusable AI Companion chat workspace shared between the iPhone half/full sheet and the iPad docked sidebar.
struct AICompanionChatWorkspaceView: View {
    struct QuoteCardSeed: Identifiable {
        let id = UUID()
        let excerpt: String
        let noteText: String
    }

    @Environment(\.colorScheme) var colorScheme
    @Environment(ThemeManager.self) var themeManager
    @Environment(TTSPlayer.self) var ttsPlayer
    @Environment(\.modelContext) var modelContext

    let book: Book
    let currentChapterIndex: Int
    let currentChapterTitle: String
    let currentChapterText: String
    var initialQuery: String = ""
    var isEmbeddedInSidebar: Bool = false
    var onJumpToChapter: ((Int) -> Void)? = nil
    var onDismissHost: (() -> Void)? = nil

    @State var store = AIReadingCompanionStore.shared
    @State var memoryStore = AICompanionMemoryStore.shared
    @State var requestState = AICompanionRequestState()
    @State var activeSessionID = UUID()
    @State var activeSessionChapterIndex: Int?
    @State var selectedMode: AICompanionMode = .recap
    @State var composerSeedText = ""
    @State var configurationError: String?
    @State var cachedChapterTitles: [String] = []
    @State var lastAutoScrollUptime: TimeInterval = 0
    @State var characters: [BookCharacterEntry] = []
    @State var isExtractingCharacters = false
    @State var characterError: String?
    @State var isCompressingDigest = false
    @State var digestError: String?
    @State var isExtractingClues = false
    @State var isCheckingClueResolutions = false
    @State var clueStatusMessage: String?
    @State var isExtractingCodex = false
    @State var codexStatusMessage: String?
    @State var dismissedDigestReminderChapter: Int?
    @State var speakingTurnID: UUID?
    @State var isGeneratingPodcast = false
    @State var podcastTask: Task<Void, Never>?
    @State var quoteCardSeed: QuoteCardSeed?
    @State var lastContextSummaryChips: [String] = []
    @State var cachedChapters: (chapterIndex: Int, items: [AIReadingContext.ChapterExcerpt])?
    @State var savedNoteTurnIDs: Set<UUID> = []
    @State var savedDigestTurnIDs: Set<UUID> = []
    @State var showSessionsSheet = false
    @State var showMemorySheet = false
    @State var showSettingsSheet = false
    @State var showCharacterGraph = false

    var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var conversation: AICompanionConversation { requestState.conversation }

    var savedSessionsCount: Int {
        _ = memoryStore.revision
        return memoryStore.sessions(for: book.id).count
    }

    var uncoveredDigestRange: ClosedRange<Int>? {
        guard store.isConfigured,
              store.autoDigestReminderEnabled,
              dismissedDigestReminderChapter != currentChapterIndex else { return nil }
        _ = memoryStore.revision
        return memoryStore.uncoveredChapterRange(
            for: book.id,
            currentChapterIndex: currentChapterIndex,
            threshold: store.autoDigestChapterInterval
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            statusHeaderBar
            Divider().opacity(0.22)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !store.isConfigured {
                            unconfiguredBanner
                        }
                        if let range = uncoveredDigestRange {
                            rollingDigestReminderBanner(range: range)
                        }
                        if let sessionCh = activeSessionChapterIndex,
                           !conversation.isEmpty,
                           sessionCh < currentChapterIndex {
                            progressDriftBanner(fromChapter: sessionCh)
                        }
                        if conversation.isEmpty {
                            emptyStateCanvas
                        } else {
                            transcriptCanvas
                        }
                        if let errorMessage = configurationError ?? requestState.errorMessage {
                            errorBanner(errorMessage)
                        }
                        Color.clear.frame(height: 6).id("bottom-anchor")
                    }
                    .padding(.horizontal, isEmbeddedInSidebar ? 12 : 16)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: conversation.turns.last?.displayText.count) { _, _ in
                    let now = ProcessInfo.processInfo.systemUptime
                    guard now - lastAutoScrollUptime >= 0.18 else { return }
                    lastAutoScrollUptime = now
                    proxy.scrollTo("bottom-anchor", anchor: .bottom)
                }
                .onChange(of: conversation.turns.count) { _, _ in
                    lastAutoScrollUptime = ProcessInfo.processInfo.systemUptime
                    withAnimation(.easeOut(duration: 0.16)) {
                        proxy.scrollTo("bottom-anchor", anchor: .bottom)
                    }
                }
            }

            pinnedComposerDock
        }
        .onAppear {
            bootstrapWorkspace()
        }
        .onChange(of: currentChapterIndex) { _, _ in
            cachedChapters = nil
            reloadCharacters()
        }
        .onDisappear {
            requestState.cancel()
            stopSpeakingCompanion()
            store.flushCredentials()
        }
        .sheet(isPresented: $showSessionsSheet) {
            AICompanionSessionsDrawerView(
                bookID: book.id,
                bookTitle: book.title,
                activeSessionID: activeSessionID,
                palette: palette,
                onSelectSession: { record in
                    restoreSession(record)
                },
                onStartNewSession: {
                    startFreshSession()
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showMemorySheet) {
            AICompanionMemoryDrawerView(
                book: book,
                currentChapterIndex: currentChapterIndex,
                characters: characters,
                isExtractingCharacters: isExtractingCharacters,
                characterError: characterError,
                isCompressingDigest: isCompressingDigest,
                digestError: digestError,
                isExtractingClues: isExtractingClues,
                isCheckingClueResolutions: isCheckingClueResolutions,
                clueStatusMessage: clueStatusMessage,
                isExtractingCodex: isExtractingCodex,
                codexStatusMessage: codexStatusMessage,
                palette: palette,
                onExtractCharacters: { extractCharacters() },
                onCompressPlotDigest: { compressRecentPlotDigest() },
                onExtractClues: { extractForeshadowingClues() },
                onCheckClueResolutions: { checkForeshadowingResolutions() },
                onExtractCodex: { extractWorldbuildingCodex() },
                onJumpToChapter: onJumpToChapter,
                onAskCharacter: { nameOrPrompt in
                    if nameOrPrompt.count > 20 || nameOrPrompt.contains("请") || nameOrPrompt.contains("结合") {
                        sendPrompt(mode: .recap, displayText: nameOrPrompt, userQuery: nameOrPrompt)
                    } else {
                        sendPrompt(
                            mode: .characterLookup,
                            displayText: "速查「\(nameOrPrompt)」",
                            userQuery: nameOrPrompt
                        )
                    }
                },
                onOpenGraph: { showCharacterGraph = true }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $quoteCardSeed) { seed in
            QuoteCardSheet(
                excerpt: seed.excerpt,
                noteText: seed.noteText,
                bookTitle: book.title,
                author: book.author,
                chapterTitle: currentChapterTitle
            )
        }
        .sheet(isPresented: $showSettingsSheet) {
            NavigationStack {
                AICompanionSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("完成") { showSettingsSheet = false }
                                .foregroundStyle(palette.accent)
                        }
                    }
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showCharacterGraph) {
            CharacterRelationGraphSheet(
                book: book,
                currentChapterIndex: currentChapterIndex,
                currentChapterVisibleText: currentChapterText
            )
        }
    }

    // MARK: - Top Status & L2 Menu Bar

    var statusHeaderBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Text("防剧透 · 第\(currentChapterIndex + 1)章")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(palette.accent.opacity(0.11), in: Capsule())

            personaMenuPill

            Spacer(minLength: 4)

            Button {
                showMemorySheet = true
            } label: {
                Image(systemName: "brain")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(palette.inkSecondary)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("本书记忆库")

            Button {
                showSessionsSheet = true
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "clock.arrow.trianglehead.counterclockwise.rotate.90")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(palette.inkSecondary)
                        .frame(width: 34, height: 34)
                    if savedSessionsCount > 0 {
                        Text("\(min(savedSessionsCount, 9))")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(palette.primaryButtonFg)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(palette.accent, in: Capsule())
                            .offset(x: -1, y: 2)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("历史对话")

            Menu {
                Button {
                    startFreshSession()
                } label: {
                    Label("新建对话", systemImage: "square.and.pencil")
                }

                if store.profiles.count > 1 {
                    Menu {
                        ForEach(store.profiles) { profile in
                            Button {
                                store.selectProfile(profile.id)
                            } label: {
                                if profile.id == store.activeProfile.id {
                                    Label("\(profile.name)（\(profile.modelName)）", systemImage: "checkmark")
                                } else {
                                    Text("\(profile.name)（\(profile.modelName)）")
                                }
                            }
                        }
                    } label: {
                        Label("切换模型：\(store.activeProfile.name)", systemImage: "cpu")
                    }
                }

                Button {
                    showMemorySheet = true
                } label: {
                    Label("人物志与阶段记忆", systemImage: "brain")
                }

                Button {
                    showCharacterGraph = true
                } label: {
                    Label("人物关系图谱", systemImage: "point.3.connected.trianglepath.dotted")
                }

                Divider()

                Button {
                    showSettingsSheet = true
                } label: {
                    Label("AI 接口与偏好设置", systemImage: "slider.horizontal.3")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(palette.inkSecondary)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("更多伴读选项")
        }
        .padding(.horizontal, isEmbeddedInSidebar ? 10 : 14)
        .padding(.vertical, 7)
    }

    var personaMenuPill: some View {
        Menu {
            ForEach(AICompanionPersona.allCases) { persona in
                Button {
                    store.selectBuiltInPersona(persona)
                } label: {
                    if store.activeCustomPersonaID.isEmpty && store.persona == persona {
                        Label("\(persona.displayName) · \(persona.shortDescription)", systemImage: "checkmark")
                    } else {
                        Label(persona.displayName, systemImage: persona.systemIcon)
                    }
                }
            }
            if !store.customPersonas.isEmpty {
                Divider()
                ForEach(store.customPersonas) { custom in
                    Button {
                        store.selectCustomPersona(custom.id)
                    } label: {
                        if store.activeCustomPersonaID == custom.id {
                            Label(custom.name, systemImage: "checkmark")
                        } else {
                            Label(custom.name, systemImage: "wand.and.stars")
                        }
                    }
                }
            }
            Divider()
            Button {
                showSettingsSheet = true
            } label: {
                Label("管理自定义人设与指令…", systemImage: "slider.horizontal.3")
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: store.activeCustomPersona == nil ? store.persona.systemIcon : "wand.and.stars")
                    .font(.system(size: 10, weight: .semibold))
                Text(store.effectivePersonaDisplayName)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
            }
            .foregroundStyle(palette.inkSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(palette.cardElevated, in: Capsule())
        }
    }

    func rollingDigestReminderBanner(range: ClosedRange<Int>) -> some View {
        let count = range.upperBound - range.lowerBound + 1
        return HStack(spacing: 8) {
            Image(systemName: "brain")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("已新读 \(count) 章（第\(range.lowerBound + 1)–\(range.upperBound + 1)章）")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Text("压缩为阶段记忆，长篇对话更省 Token 且不忘前情")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                compressRecentPlotDigest(rangeOverride: range)
            } label: {
                if isCompressingDigest {
                    ProgressView().controlSize(.mini).tint(palette.primaryButtonFg)
                } else {
                    Text("一键压缩")
                        .font(.caption2.weight(.semibold))
                }
            }
            .foregroundStyle(palette.primaryButtonFg)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(palette.accent, in: Capsule())
            .buttonStyle(.plain)
            .disabled(isCompressingDigest)

            Button {
                dismissedDigestReminderChapter = currentChapterIndex
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(palette.inkMuted)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .studyCard(palette, cornerRadius: 13)
    }

    // MARK: - Banners

    var unconfiguredBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "key.fill")
                .font(.subheadline)
                .foregroundStyle(palette.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("尚未配置 AI 接口")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Text("支持 OpenAI / Claude / Gemini / DeepSeek 等")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }
            Spacer(minLength: 6)
            Button("去配置") {
                showSettingsSheet = true
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.primaryButtonFg)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(palette.primaryButtonBg, in: Capsule())
            .buttonStyle(.plain)
        }
        .padding(12)
        .studyCard(palette, cornerRadius: 14)
    }

    func progressDriftBanner(fromChapter: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.forward.circle.fill")
                .font(.caption2)
                .foregroundStyle(palette.accent)
            Text("阅读已从第 \(fromChapter + 1) 章推进至第 \(currentChapterIndex + 1) 章，新提问将自动更新上下文")
                .font(.caption2)
                .foregroundStyle(palette.inkSecondary)
            Spacer()
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(palette.accent)
            Text(message)
                .font(.caption)
                .foregroundStyle(palette.inkPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .studyCard(palette, cornerRadius: 12, elevated: true)
    }

    // MARK: - Empty State & Transcript

    var emptyStateCanvas: some View {
        VStack(alignment: .leading, spacing: 14) {
            let trimmedInitial = initialQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedInitial.isEmpty {
                selectedExcerptCard(trimmedInitial)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("随时聊聊《\(book.title)》")
                        .font(.bookSerif(size: 17, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("自动结合近 \(store.contextChapterCount) 章正文、人物志、阶段记忆与跨章本地回忆，严格不剧透。")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .lineSpacing(3)
                }
                .padding(.horizontal, 2)
                .padding(.top, 2)
            }

            let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
            LazyVGrid(columns: columns, spacing: 10) {
                starterActionCard(
                    title: "前情提要",
                    subtitle: "梳理主线脉络",
                    icon: "clock.arrow.circlepath"
                ) {
                    sendPrompt(mode: .recap, displayText: "总结前情提要", userQuery: "")
                }
                starterActionCard(
                    title: "本章精要",
                    subtitle: "仅看已读进度",
                    icon: "sparkles"
                ) {
                    sendPrompt(mode: .chapterSummary, displayText: "提炼本章精要", userQuery: "")
                }
                starterActionCard(
                    title: "人物速查",
                    subtitle: characters.isEmpty ? "整理近期人物" : "已收录 \(characters.count) 位",
                    icon: "person.2.fill"
                ) {
                    sendPrompt(mode: .characterLookup, displayText: "整理近期核心人物与关系", userQuery: "")
                }
                starterActionCard(
                    title: "伏笔与细节",
                    subtitle: "结合前文找呼应",
                    icon: "sparkle.magnifyingglass"
                ) {
                    sendPrompt(
                        mode: .recap,
                        displayText: "梳理近期埋下的伏笔与细节呼应",
                        userQuery: "请严格在不剧透范围内，梳理当前及近期章节埋下的关键伏笔、未解悬念以及与前文的细节呼应。"
                    )
                }
            }

            if !characters.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text("快问人物")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)
                        Spacer()
                        Button("全部 \(characters.count) 位 ›") {
                            showMemorySheet = true
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.accent)
                        .buttonStyle(.plain)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(characters.prefix(8)) { entry in
                                Button {
                                    sendPrompt(
                                        mode: .characterLookup,
                                        displayText: "速查「\(entry.name)」",
                                        userQuery: entry.name
                                    )
                                } label: {
                                    Text(entry.name)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(palette.inkPrimary)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 6)
                                        .background(palette.cardSurface, in: Capsule())
                                        .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.7))
                                }
                                .buttonStyle(.plain)
                                .disabled(requestState.isLoading)
                            }
                        }
                    }
                }
            }
        }
    }

    func selectedExcerptCard(_ excerpt: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("「\(String(excerpt.prefix(160)))」")
                .font(.bookSerif(size: 13.5, weight: .regular))
                .foregroundStyle(palette.inkSecondary)
                .lineLimit(4)
                .lineSpacing(4)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    quickSelectionPill("白话 / 精译解读", icon: "text.quote") {
                        sendPrompt(
                            mode: .chapterSummary,
                            displayText: "白话解读选中片段",
                            userQuery: "请把这段文字转成通俗易懂的现代解读并提炼潜台词：\(excerpt)"
                        )
                    }
                    quickSelectionPill("不剧透解伏笔", icon: "eye") {
                        sendPrompt(
                            mode: .recap,
                            displayText: "分析选中片段的伏笔与呼应",
                            userQuery: "请结合已读章节不剧透分析这段话与前文的呼应或伏笔：\(excerpt)"
                        )
                    }
                    quickSelectionPill("查典故与背景", icon: "building.columns") {
                        sendPrompt(
                            mode: .characterLookup,
                            displayText: "查选中片段的典故与背景",
                            userQuery: "请不剧透解释这段引文中的历史背景、地名典故或专有名词：\(excerpt)"
                        )
                    }
                }
            }
        }
        .padding(13)
        .studyCard(palette, cornerRadius: 15)
    }

    func starterActionCard(
        title: String,
        subtitle: String,
        icon: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
            .studyCard(palette, cornerRadius: 14)
        }
        .buttonStyle(.plain)
        .disabled(requestState.isLoading)
    }

    func quickSelectionPill(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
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

    var transcriptCanvas: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            if !lastContextSummaryChips.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Image(systemName: "text.magnifyingglass")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.inkMuted)
                        ForEach(lastContextSummaryChips, id: \.self) { chip in
                            Text(chip)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(palette.inkSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(palette.cardElevated, in: Capsule())
                        }
                    }
                }
            }

            let lastAssistantID = conversation.turns.last(where: { $0.role == .assistant })?.id
            ForEach(conversation.turns) { turn in
                AICompanionTurnCardView(
                    turn: turn,
                    isLastAssistant: turn.id == lastAssistantID,
                    isRequestRunning: requestState.isLoading,
                    maxSpoilerChapterIndex: currentChapterIndex,
                    chapterTitles: cachedChapterTitles,
                    isSavedAsNote: savedNoteTurnIDs.contains(turn.id),
                    isSavedAsDigest: savedDigestTurnIDs.contains(turn.id),
                    isSpeaking: speakingTurnID == turn.id,
                    palette: palette,
                    onJumpToChapter: onJumpToChapter,
                    onSelectFollowUp: { question in
                        sendPrompt(mode: selectedMode, displayText: question, userQuery: question)
                    },
                    onRegenerate: {
                        regenerateLastTurn()
                    },
                    onSaveNote: {
                        saveTurnAsBookNote(turn)
                    },
                    onSaveDigest: {
                        saveTurnAsPlotDigest(turn)
                    },
                    onSpeak: {
                        toggleSpeakTurn(turn)
                    },
                    onMakeQuoteCard: {
                        let pairedQuestion = previousUserPrompt(before: turn.id) ?? initialQuery
                        let excerptText = pairedQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? currentChapterTitle
                            : pairedQuestion
                        quoteCardSeed = QuoteCardSeed(excerpt: excerptText, noteText: turn.displayText)
                    }
                )
                .id(turn.id)
            }
        }
    }

    // MARK: - Pinned Liquid Glass Composer

    var pinnedComposerDock: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    composerShortcutChip("前情提要", icon: "clock.arrow.circlepath") {
                        sendPrompt(mode: .recap, displayText: "总结前情提要", userQuery: "")
                    }
                    composerShortcutChip("本章精要", icon: "sparkles") {
                        sendPrompt(mode: .chapterSummary, displayText: "提炼本章精要", userQuery: "")
                    }
                    composerShortcutChip("人物速查", icon: "person.2") {
                        sendPrompt(mode: .characterLookup, displayText: "整理近期核心人物", userQuery: "")
                    }
                    composerShortcutChip("伏笔回收", icon: "sparkle.magnifyingglass") {
                        sendPrompt(
                            mode: .recap,
                            displayText: "梳理近期伏笔与未解线索",
                            userQuery: "请不剧透梳理截至当前章节的关键伏笔和前文呼应。"
                        )
                    }
                    composerShortcutChip(
                        isGeneratingPodcast ? "播客生成中…" : (speakingTurnID != nil ? "停止播客" : "听章末播客"),
                        icon: speakingTurnID != nil ? "stop.circle.fill" : "headphones"
                    ) {
                        if speakingTurnID != nil {
                            stopSpeakingCompanion()
                        } else {
                            playChapterEndPodcast()
                        }
                    }
                    ForEach(store.customCommands) { cmd in
                        composerShortcutChip(cmd.title, icon: cmd.systemIcon) {
                            sendPrompt(mode: cmd.mode, displayText: cmd.title, userQuery: cmd.prompt)
                        }
                    }
                }
                .padding(.horizontal, isEmbeddedInSidebar ? 12 : 16)
            }

            AICompanionComposerInputRow(
                seedText: $composerSeedText,
                isLoading: requestState.isLoading,
                isEmbeddedInSidebar: isEmbeddedInSidebar,
                palette: palette,
                onSubmit: { text in
                    submitComposerText(text)
                },
                onStop: {
                    requestState.stopStreaming()
                    persistCurrentSession()
                }
            )
        }
        .padding(.top, 6)
    }

    func composerShortcutChip(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption2.weight(.medium))
                .foregroundStyle(palette.inkPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(palette.cardSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.7))
        }
        .buttonStyle(.plain)
        .disabled(requestState.isLoading)
    }
}

/// Isolated composer input view so typing never triggers a re-render of the chat transcript or SwiftData queries.
private struct AICompanionComposerInputRow: View {
    @Binding var seedText: String
    let isLoading: Bool
    let isEmbeddedInSidebar: Bool
    let palette: AppSkinPalette
    let onSubmit: (String) -> Void
    let onStop: () -> Void

    @State private var draftText = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("直接提问（支持跨章回忆，严防剧透）", text: $draftText, axis: .vertical)
                .font(.subheadline)
                .lineLimit(1...4)
                .focused($isFocused)
                .disabled(isLoading)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .onSubmit {
                    if !isLoading { submit() }
                }

            Button {
                if isLoading {
                    onStop()
                } else {
                    submit()
                }
            } label: {
                Image(systemName: isLoading ? "stop.fill" : "arrow.up")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .frame(width: 40, height: 40)
                    .background(palette.primaryButtonBg, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!isLoading && draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel(isLoading ? "停止生成" : "发送提问")
        }
        .padding(.horizontal, isEmbeddedInSidebar ? 10 : 14)
        .padding(.vertical, 9)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, isEmbeddedInSidebar ? 10 : 12)
        .padding(.bottom, 8)
        .onAppear {
            applySeedIfNeeded()
        }
        .onChange(of: seedText) { _, _ in
            applySeedIfNeeded()
        }
    }

    private func applySeedIfNeeded() {
        let trimmed = seedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        draftText = trimmed
        seedText = ""
    }

    private func submit() {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        draftText = ""
        isFocused = false
        onSubmit(trimmed)
    }
}
