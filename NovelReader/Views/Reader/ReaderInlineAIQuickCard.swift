import SwiftData
import SwiftUI
import UIKit

/// Compact Liquid Glass floating card that streams a spoiler-safe AI explanation for a text selection
/// right above the reading canvas without pulling the reader out into a full modal sheet.
struct ReaderInlineAIQuickCard: View {
    enum Intent: String, CaseIterable, Identifiable {
        case explain = "白话解读"
        case foreshadow = "解伏笔"
        case reference = "查典故"
        case character = "查人物"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .explain: return "text.quote"
            case .foreshadow: return "eye"
            case .reference: return "building.columns"
            case .character: return "person.2"
            }
        }

        var instruction: String {
            switch self {
            case .explain:
                return "把这段文字转成通俗易懂的现代白话解读，点出语气或潜台词。"
            case .foreshadow:
                return "严格结合已读上文不剧透地分析这段话与前文的呼应或埋下的伏笔。"
            case .reference:
                return "解释这段文字涉及的历史背景、官职制度、地名典故或专有名词。"
            case .character:
                return "结合已读内容说明片段中提到人物的身份、立场及当前处境。"
            }
        }
    }

    @Environment(\.modelContext) private var modelContext

    let book: Book
    let currentChapterIndex: Int
    let currentChapterTitle: String
    let currentReadText: String
    let selectedText: String
    let surroundingExcerpt: String
    let palette: AppSkinPalette
    let onOpenFullCompanion: (String) -> Void
    let onDismiss: () -> Void

    @State private var store = AIReadingCompanionStore.shared
    @State private var activeIntent: Intent = .explain
    @State private var requestState = AICompanionRequestState()
    @State private var localError: String?
    @State private var didSaveNote = false
    @State private var didCopy = false
    @State private var localLookup = AICompanionLocalLookupResult(characters: [], worldbuilding: [], clues: [])
    @State private var hasTriggeredAI = false
    @State private var showQuoteCard = false

    private var activeTurn: AICompanionTurn? {
        requestState.conversation.turns.last(where: { $0.role == .assistant })
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(alignment: .leading, spacing: 10) {
                headerRow
                intentStrip

                Divider().opacity(0.25)

                if !localLookup.isEmpty {
                    localLookupSection
                }

                if !store.isConfigured {
                    HStack(spacing: 8) {
                        Text(localLookup.isEmpty ? "未配置 AI 接口，打开完整伴读即可配置。" : "已命中本地词条（0 消耗）；配置 AI 后可深度追问。")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                        Spacer()
                        Button("去配置") {
                            onOpenFullCompanion(surroundingExcerpt)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(palette.primaryButtonBg, in: Capsule())
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 4)
                } else if hasTriggeredAI || localLookup.isEmpty {
                    replyBody
                } else {
                    HStack(spacing: 8) {
                        Text("已本地秒查命中，点上方胶囊或右侧按钮可让 AI 深度补充")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                        Spacer()
                        Button("AI 深度解读") {
                            runIntent(activeIntent)
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .buttonStyle(.plain)
                    }
                }

                if let errorText = localError ?? requestState.errorMessage {
                    Text(errorText)
                        .font(.caption)
                        .foregroundStyle(palette.accent)
                }

                footerRow
            }
            .animation(AppMotion.snappy, value: hasTriggeredAI)
            .animation(AppMotion.gentle, value: localError)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .onAppear {
            performInstantLocalLookup()
            if store.isConfigured && localLookup.isEmpty {
                runIntent(.explain)
            }
        }
        .onDisappear {
            requestState.cancel()
        }
        .sheet(isPresented: $showQuoteCard) {
            QuoteCardSheet(
                excerpt: selectedText,
                noteText: activeTurn?.displayText ?? "",
                bookTitle: book.title,
                author: book.author,
                chapterTitle: currentChapterTitle
            )
        }
    }

    private var localLookupSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.accent)
                Text("本地零延迟命中（\(localLookup.totalCount)）")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
            }

            ForEach(localLookup.characters) { ch in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(ch.name)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("人物 · \(ch.chapterSpan)")
                            .font(.system(size: 10))
                            .foregroundStyle(palette.inkMuted)
                    }
                    if !ch.summary.isEmpty {
                        Text(ch.summary)
                            .font(.caption2)
                            .foregroundStyle(palette.inkSecondary)
                            .lineLimit(2)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.cardElevated.opacity(0.72), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            ForEach(localLookup.worldbuilding) { lore in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(lore.name)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text(lore.category.displayName)
                            .font(.system(size: 10))
                            .foregroundStyle(palette.accent)
                    }
                    if !lore.summary.isEmpty {
                        Text(lore.summary)
                            .font(.caption2)
                            .foregroundStyle(palette.inkSecondary)
                            .lineLimit(2)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.cardElevated.opacity(0.72), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private func performInstantLocalLookup() {
        let chars = BookCharacterStore.entries(bookID: book.id, throughChapterIndex: currentChapterIndex, in: modelContext)
        let lore = WorldbuildingCodexStore.shared.entries(for: book.id)
        let clues = ForeshadowingStore.shared.clues(for: book.id)
        localLookup = AICompanionLocalLookupResult.match(
            queryText: selectedText,
            characters: chars,
            worldbuilding: lore,
            clues: clues,
            maxChapterIndex: currentChapterIndex
        )
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
            Text("「\(String(selectedText.prefix(26)))」")
                .font(.bookSerif(size: 14, weight: .semibold))
                .foregroundStyle(palette.inkPrimary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button {
                requestState.cancel()
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(palette.inkMuted)
                    .frame(width: 28, height: 28)
                    .background(palette.cardElevated, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭划词伴读")
        }
    }

    private var intentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(Intent.allCases) { intent in
                    let selected = (intent == activeIntent)
                    Button {
                        withAnimation(AppMotion.snappy) {
                            activeIntent = intent
                        }
                        if store.isConfigured {
                            runIntent(intent)
                        }
                    } label: {
                        Label(intent.rawValue, systemImage: intent.icon)
                            .font(.caption2.weight(selected ? .semibold : .medium))
                            .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                selected ? palette.primaryButtonBg : palette.cardElevated,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var replyBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let turn = activeTurn {
                    if !turn.thinkingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        AICompanionThinkingDisclosure(
                            thinkingText: turn.thinkingText,
                            durationSeconds: turn.thinkingDurationSeconds,
                            isStreaming: turn.isStreaming && turn.displayText.isEmpty,
                            palette: palette
                        )
                    }
                    if turn.displayText.isEmpty {
                        if turn.thinkingText.isEmpty {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.mini)
                                Text("正在不剧透解读…")
                                    .font(.caption)
                                    .foregroundStyle(palette.inkMuted)
                            }
                            .padding(.vertical, 6)
                        }
                    } else {
                        AICompanionMarkdownView(text: turn.displayText, palette: palette, fontSize: 13.5, isStreaming: turn.isStreaming)
                    }
                } else {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("正在准备上下文…")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                    }
                    .padding(.vertical, 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 220)
    }

    private var footerRow: some View {
        HStack(spacing: 12) {
            if let turn = activeTurn, !turn.isStreaming, !turn.displayText.isEmpty {
                Button {
                    saveAsNote(turn.displayText)
                } label: {
                    Label(didSaveNote ? "已存批注" : "存批注", systemImage: didSaveNote ? "checkmark.circle.fill" : "bookmark")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(didSaveNote ? palette.accent : palette.inkSecondary)
                }
                .buttonStyle(.plain)
                .disabled(didSaveNote)

                Button {
                    UIPasteboard.general.string = turn.displayText
                    didCopy = true
                } label: {
                    Label(didCopy ? "已复制" : "复制", systemImage: didCopy ? "checkmark" : "doc.on.doc")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(didCopy ? palette.accent : palette.inkSecondary)
                }
                .buttonStyle(.plain)

                Button {
                    showQuoteCard = true
                } label: {
                    Label("金句卡", systemImage: "photo.on.rectangle.angled")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                }
                .buttonStyle(.plain)
            } else if requestState.isLoading {
                Button {
                    requestState.stopStreaming()
                } label: {
                    Label("停止", systemImage: "stop.circle")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                }
                .buttonStyle(.plain)
            }

            Spacer()

            Button {
                requestState.cancel()
                onOpenFullCompanion(surroundingExcerpt)
            } label: {
                Label("继续深聊", systemImage: "bubble.left.and.text.bubble.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(palette.accent.opacity(0.11), in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private func runIntent(_ intent: Intent) {
        hasTriggeredAI = true
        localError = nil
        didSaveNote = false
        didCopy = false
        requestState.resetConversation()
        let configuration: AICompanionRequestConfiguration
        do {
            configuration = try store.captureRequestConfiguration(tier: .fast)
        } catch {
            localError = error.localizedDescription
            return
        }

        let prompt = AIReadingCompanionStore.buildInlineSelectionPrompt(
            bookTitle: book.title,
            author: book.author,
            currentChapterTitle: currentChapterTitle,
            selectedExcerpt: surroundingExcerpt,
            surroundingContext: currentReadText,
            actionPrompt: intent.instruction,
            persona: configuration.persona,
            personaDirectiveOverride: configuration.customPersonaDirective,
            customInstruction: configuration.customInstruction
        )
        let usageContext = AICompanionUsageContext(
            bookID: book.id,
            bookTitle: book.title,
            taskTag: "划词·\(intent.rawValue)"
        )

        requestState.startStreamingEvents(
            beginTurnWith: intent.rawValue,
            wireText: prompt.user,
            chapterIndex: currentChapterIndex
        ) { emitContent, emitThinking in
            try await store.streamMessages(
                systemPrompt: prompt.system,
                messages: [(role: "user", content: prompt.user)],
                maxTokens: 600,
                configuration: configuration,
                usageContext: usageContext,
                onDelta: emitContent,
                onThinking: emitThinking
            )
        }
    }

    private func saveAsNote(_ answer: String) {
        let note = LocalReaderNote(
            bookID: book.id,
            chapterIndex: currentChapterIndex,
            paragraphIndex: -1,
            paragraphExcerpt: String(selectedText.prefix(240)),
            content: answer,
            bookTitle: book.title,
            chapterTitle: currentChapterTitle
        )
        modelContext.insert(note)
        try? modelContext.save()
        didSaveNote = true
    }
}
