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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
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
    @State private var composerText = ""
    @State private var configurationError: String?
    @State private var characters: [BookCharacterEntry] = []
    @State private var isExtractingCharacters = false
    @State private var characterError: String?
    @State private var isCompressingDigest = false
    @State private var digestError: String?
    @State private var lastContextSummaryChips: [String] = []
    @State private var cachedChapters: (chapterIndex: Int, items: [AIReadingContext.ChapterExcerpt])?
    @State private var savedNoteTurnIDs: Set<UUID> = []
    @State private var savedDigestTurnIDs: Set<UUID> = []
    @State private var showSessionsSheet = false
    @State private var showMemorySheet = false
    @State private var showSettingsSheet = false
    @State private var showCharacterGraph = false
    @FocusState private var composerFocused: Bool

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var conversation: AICompanionConversation { requestState.conversation }

    private var savedSessionsCount: Int {
        _ = memoryStore.revision
        return memoryStore.sessions(for: book.id).count
    }

    private var chapterTitles: [String] {
        book.sortedChapters.map(\.title)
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
                .onChange(of: conversation.turns.last?.displayText) { _, _ in
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo("bottom-anchor", anchor: .bottom)
                    }
                }
                .onChange(of: conversation.turns.count) { _, _ in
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
                palette: palette,
                onExtractCharacters: { extractCharacters() },
                onCompressPlotDigest: { compressRecentPlotDigest() },
                onAskCharacter: { name in
                    sendPrompt(
                        mode: .characterLookup,
                        displayText: "速查「\(name)」",
                        userQuery: name
                    )
                },
                onOpenGraph: { showCharacterGraph = true }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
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
                    store.persona = persona
                } label: {
                    if store.persona == persona {
                        Label("\(persona.displayName) · \(persona.shortDescription)", systemImage: "checkmark")
                    } else {
                        Label(persona.displayName, systemImage: persona.systemIcon)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: store.persona.systemIcon)
                    .font(.system(size: 10, weight: .semibold))
                Text(store.persona.displayName)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
            }
            .foregroundStyle(palette.inkSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(palette.cardElevated, in: Capsule())
        }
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
                    chapterTitles: chapterTitles,
                    isSavedAsNote: savedNoteTurnIDs.contains(turn.id),
                    isSavedAsDigest: savedDigestTurnIDs.contains(turn.id),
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
                }
                .padding(.horizontal, isEmbeddedInSidebar ? 12 : 16)
            }

            HStack(alignment: .bottom, spacing: 8) {
                TextField("直接提问（支持跨章回忆，严防剧透）", text: $composerText, axis: .vertical)
                    .font(.subheadline)
                    .lineLimit(1...4)
                    .focused($composerFocused)
                    .disabled(requestState.isLoading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .onSubmit {
                        if !requestState.isLoading { submitComposerText() }
                    }

                Button {
                    if requestState.isLoading {
                        requestState.stopStreaming()
                        persistCurrentSession()
                    } else {
                        submitComposerText()
                    }
                } label: {
                    Image(systemName: requestState.isLoading ? "stop.fill" : "arrow.up")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(width: 40, height: 40)
                        .background(palette.primaryButtonBg, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!requestState.isLoading && composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel(requestState.isLoading ? "停止生成" : "发送提问")
            }
            .padding(.horizontal, isEmbeddedInSidebar ? 10 : 14)
            .padding(.vertical, 9)
            .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(.horizontal, isEmbeddedInSidebar ? 10 : 12)
            .padding(.bottom, 8)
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
        reloadCharacters()
        let trimmedInitial = initialQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedInitial.isEmpty {
            // Fresh session focused on the incoming selection / query so prior threads aren't polluted.
            activeSessionID = UUID()
            activeSessionChapterIndex = currentChapterIndex
            if trimmedInitial.count <= 40 && !trimmedInitial.contains("请") {
                composerText = trimmedInitial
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

    private func submitComposerText() {
        let trimmed = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        composerText = ""
        composerFocused = false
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
        let cached = cachedChapters?.chapterIndex == chapterIndex ? cachedChapters?.items : nil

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
                    notes: noteSnapshots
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
                persona: configuration.persona
            )

            if isFollowUp {
                return try await store.continueSession(
                    systemPrompt: sessionPrompt.system,
                    conversation: historySnapshot,
                    question: wireQuery,
                    configuration: configuration,
                    onDelta: emitContent,
                    onThinking: emitThinking
                )
            } else {
                return try await store.streamMessages(
                    systemPrompt: sessionPrompt.system,
                    messages: [(role: "user", content: sessionPrompt.firstUser)],
                    configuration: configuration,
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

    private func compressRecentPlotDigest() {
        guard !isCompressingDigest else { return }
        do {
            let configuration = try store.captureRequestConfiguration()
            isCompressingDigest = true
            digestError = nil
            let bookID = book.id
            let bookTitle = book.title
            let sourceType = book.sourceType
            let endIdx = currentChapterIndex
            let span = max(1, min(8, store.contextChapterCount))
            let startIdx = max(0, endIdx - (span - 1))
            let chapterTitle = currentChapterTitle
            let currentRead = currentChapterText
            let descriptors = makeChapterDescriptors(through: endIdx)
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
                let excerpt = AIReadingContext.excerpt(
                    mode: .recap,
                    chapters: loaded,
                    currentChapterIndex: endIdx,
                    currentChapterTitle: chapterTitle,
                    currentReadText: currentRead,
                    chapterCount: span
                )
                guard !excerpt.isEmpty else {
                    digestError = "当前没有可压缩的已读正文。"
                    return
                }
                let system = "你是严谨的小说剧情压缩助手。请严格仅基于给定已读正文，用 180-320 字压缩出这一阶段的主线推进、关键人物变故和未解伏笔，绝不剧透。"
                let user = "书名：《\(bookTitle)》\n范围：第 \(startIdx + 1)–\(endIdx + 1) 章\n\n\(String(excerpt.prefix(10000)))"
                do {
                    let summary = try await store.askWithPrompt(
                        systemPrompt: system,
                        userPrompt: user,
                        maxTokens: 600,
                        configuration: configuration
                    )
                    _ = memoryStore.upsertPlotDigest(
                        bookID: bookID,
                        startChapterIndex: startIdx,
                        endChapterIndex: endIdx,
                        summary: summary
                    )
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
