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
    private struct QuoteCardSeed: Identifiable {
        let id = UUID()
        let excerpt: String
        let noteText: String
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var ttsPlayer
    @Environment(\.modelContext) private var modelContext

    let book: Book
    let currentChapterIndex: Int
    let currentChapterTitle: String
    let currentChapterText: String
    var initialQuery: String = ""
    var isEmbeddedInSidebar: Bool = false
    var onJumpToChapter: ((Int) -> Void)? = nil
    var onDismissHost: (() -> Void)? = nil

    @State private var store = AIReadingCompanionStore.shared
    @State private var memoryStore = AICompanionMemoryStore.shared
    @State private var requestState = AICompanionRequestState()
    @State private var activeSessionID = UUID()
    @State private var activeSessionChapterIndex: Int?
    @State private var selectedMode: AICompanionMode = .recap
    @State private var composerSeedText = ""
    @State private var configurationError: String?
    @State private var cachedChapterTitles: [String] = []
    @State private var lastAutoScrollUptime: TimeInterval = 0
    @State private var characters: [BookCharacterEntry] = []
    @State private var isExtractingCharacters = false
    @State private var characterError: String?
    @State private var isCompressingDigest = false
    @State private var digestError: String?
    @State private var isExtractingClues = false
    @State private var isCheckingClueResolutions = false
    @State private var clueStatusMessage: String?
    @State private var isExtractingCodex = false
    @State private var codexStatusMessage: String?
    @State private var dismissedDigestReminderChapter: Int?
    @State private var speakingTurnID: UUID?
    @State private var isGeneratingPodcast = false
    @State private var podcastTask: Task<Void, Never>?
    @State private var quoteCardSeed: QuoteCardSeed?
    @State private var lastContextSummaryChips: [String] = []
    @State private var cachedChapters: (chapterIndex: Int, items: [AIReadingContext.ChapterExcerpt])?
    @State private var savedNoteTurnIDs: Set<UUID> = []
    @State private var savedDigestTurnIDs: Set<UUID> = []
    @State private var showSessionsSheet = false
    @State private var showMemorySheet = false
    @State private var showSettingsSheet = false
    @State private var showCharacterGraph = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var conversation: AICompanionConversation { requestState.conversation }

    private var savedSessionsCount: Int {
        _ = memoryStore.revision
        return memoryStore.sessions(for: book.id).count
    }

    private var uncoveredDigestRange: ClosedRange<Int>? {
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
                currentChapterIndex: currentChapterIndex
            )
        }
    }

    // MARK: - Top Status & L2 Menu Bar

    private var statusHeaderBar: some View {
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

    private var personaMenuPill: some View {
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

    private func rollingDigestReminderBanner(range: ClosedRange<Int>) -> some View {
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

    private var unconfiguredBanner: some View {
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

    private func progressDriftBanner(fromChapter: Int) -> some View {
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

    private func errorBanner(_ message: String) -> some View {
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

    private var emptyStateCanvas: some View {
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

    private func selectedExcerptCard(_ excerpt: String) -> some View {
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

    private func starterActionCard(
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

    private func quickSelectionPill(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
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

    private var transcriptCanvas: some View {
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

    private var pinnedComposerDock: some View {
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

    private func composerShortcutChip(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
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

    // MARK: - Actions & Async 3-Tier Context Builder

    private func bootstrapWorkspace() {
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

    private func restoreSession(_ record: AICompanionSessionRecord) {
        activeSessionID = record.id
        activeSessionChapterIndex = record.lastChapterIndex
        selectedMode = record.mode
        requestState.loadConversation(AICompanionConversation(turns: record.turns))
        configurationError = nil
    }

    private func startFreshSession() {
        activeSessionID = UUID()
        activeSessionChapterIndex = currentChapterIndex
        requestState.resetConversation()
        lastContextSummaryChips = []
        configurationError = nil
    }

    private func submitComposerText(_ rawText: String) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let inferredMode: AICompanionMode = {
            if trimmed.contains("本章") { return .chapterSummary }
            if trimmed.contains("谁") || trimmed.contains("人物") || trimmed.contains("关系") { return .characterLookup }
            return .recap
        }()
        sendPrompt(mode: inferredMode, displayText: trimmed, userQuery: trimmed)
    }

    private func sendPrompt(mode: AICompanionMode, displayText: String, userQuery: String) {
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

    private func regenerateLastTurn() {
        guard let lastUser = requestState.prepareRegenerateLastTurn() else { return }
        sendPrompt(mode: selectedMode, displayText: lastUser.displayText, userQuery: lastUser.wireText)
    }

    private func persistCurrentSession() {
        activeSessionChapterIndex = currentChapterIndex
        _ = memoryStore.saveSession(
            bookID: book.id,
            sessionID: activeSessionID,
            mode: selectedMode,
            lastChapterIndex: currentChapterIndex,
            conversation: conversation
        )
    }

    private func makeChapterDescriptors(through maxIndex: Int) -> [AIReadingContext.ChapterDiskDescriptor] {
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

    private func loadReaderNoteSnapshots(through maxIndex: Int) -> [AIReadingContext.ReaderNoteSnapshot] {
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

    private func reloadCharacters() {
        characters = BookCharacterStore.entries(
            bookID: book.id,
            throughChapterIndex: currentChapterIndex,
            in: modelContext
        )
    }

    private func extractCharacters() {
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

    private func compressRecentPlotDigest(rangeOverride: ClosedRange<Int>? = nil) {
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

    private func extractForeshadowingClues() {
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

    private func checkForeshadowingResolutions() {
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

    private func extractWorldbuildingCodex() {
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
                                tierRank: draft.tierRank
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

    private func loadLinkedPrequelMemoryBlocks() -> [AIReadingContext.PrequelMemoryBlock] {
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
            let lore = WorldbuildingCodexStore.shared.entries(for: prequelID)
            guard !digests.isEmpty || !chars.isEmpty || !lore.isEmpty else { return nil }
            return AIReadingContext.PrequelMemoryBlock(
                bookTitle: prequel.title,
                digests: digests,
                characters: chars,
                worldbuilding: lore
            )
        }
    }

    private func toggleSpeakTurn(_ turn: AICompanionTurn) {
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

    private func stopSpeakingCompanion() {
        podcastTask?.cancel()
        podcastTask = nil
        speakingTurnID = nil
        isGeneratingPodcast = false
        ttsPlayer.stopCompanionBrief()
    }

    private func playChapterEndPodcast() {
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

    private func previousUserPrompt(before assistantTurnID: UUID) -> String? {
        guard let idx = conversation.turns.firstIndex(where: { $0.id == assistantTurnID }), idx > 0 else {
            return nil
        }
        return conversation.turns[..<idx].last(where: { $0.role == .user })?.displayText
    }

    private func saveTurnAsBookNote(_ turn: AICompanionTurn) {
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

    private func saveTurnAsPlotDigest(_ turn: AICompanionTurn) {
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
