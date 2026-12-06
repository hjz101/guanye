import SwiftUI

/// In-reader AI Reading Companion sheet for spoiler-free recaps, character lookups, and chapter summaries.
struct AIReadingCompanionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var ttsPlayer

    let book: Book
    let currentChapterIndex: Int
    let currentChapterTitle: String
    let currentChapterText: String
    var initialQuery: String = ""

    @State private var store = AIReadingCompanionStore.shared
    @State private var selectedMode: AICompanionMode = .recap
    @State private var queryText: String = ""
    @State private var requestState = AICompanionRequestState()
    @State private var configurationError: String?
    @State private var showConfig = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Mode Selector Pills
                    HStack(spacing: 8) {
                        ForEach(AICompanionMode.allCases) { mode in
                            let selected = (selectedMode == mode)
                            Button {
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

                    // Quick Saved-AI Switcher Strip (when user has 2+ saved AI profiles)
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
                                        .background(
                                            selected ? palette.primaryButtonBg : palette.cardSurface,
                                            in: Capsule()
                                        )
                                        .overlay(
                                            Capsule().strokeBorder(palette.cardBorder, lineWidth: selected ? 0 : 0.7)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    // Collapsible AI API Config
                    DisclosureGroup(isExpanded: $showConfig) {
                        VStack(alignment: .leading, spacing: 10) {
                            Picker("接口协议", selection: $store.apiProtocol) {
                                ForEach(AICompanionProtocol.allCases) { proto in
                                    Text(proto.displayName).tag(proto)
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(palette.accent)

                            TextField("API Base URL（如 https://api.deepseek.com/v1）", text: $store.baseURL)
                                .font(.caption)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(10)
                                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                            SecureField("API Key（安全保存在 Keychain）", text: $store.apiKey)
                                .font(.caption)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(10)
                                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            CredentialStatusView(state: store.credentialState, palette: palette, retry: store.retryCredential)

                            TextField("模型名（如 gpt-4o-mini / deepseek-chat）", text: $store.modelName)
                                .font(.caption)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(10)
                                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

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

                    // Trigger Button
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

                    if let errorMessage = configurationError ?? requestState.errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .studyCard(palette, cornerRadius: 12, elevated: true)
                    }

                    if !requestState.resultText.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("伴读结果（仅基于前 \(currentChapterIndex + 1) 章）")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                Spacer()
                                Button {
                                    UIPasteboard.general.string = requestState.resultText
                                } label: {
                                    Label("复制", systemImage: "doc.on.doc")
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkSecondary)
                                }
                                .buttonStyle(.plain)
                            }

                            Text(requestState.resultText)
                                .font(.bookSerif(size: 15, weight: .regular))
                                .lineSpacing(6)
                                .foregroundStyle(palette.inkPrimary)
                                .textSelection(.enabled)
                        }
                        .padding(16)
                        .studyCard(palette)
                    }
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("AI 伴读助手")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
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
                if !store.isConfigured {
                    showConfig = true
                }
            }
            .onSubmit { store.flushCredentials() }
            .onDisappear {
                requestState.cancel()
                store.flushCredentials()
            }
        }
    }

    private func buildContextExcerpt() -> String {
        if selectedMode == .chapterSummary {
            return "【\(currentChapterTitle)】\n\(currentChapterText)"
        }
        // Gather up to `store.contextChapterCount` recent read/cached chapters (strictly <= currentChapterIndex to guarantee zero spoilers!)
        let sorted = book.sortedChapters
        var chunks: [String] = []
        for idx in aiCompanionContextIndices(currentIndex: currentChapterIndex, chapterCount: sorted.count, lookbackCount: store.contextChapterCount) {
            if idx == currentChapterIndex {
                chunks.append("【\(currentChapterTitle)】\n\(String(currentChapterText.prefix(2600)))")
            } else if sorted.indices.contains(idx), let cached = sorted[idx].cachedContent, !cached.isEmpty {
                chunks.append("【\(sorted[idx].title)】\n\(String(cached.prefix(2200)))")
            }
        }
        if chunks.isEmpty {
            chunks.append("【\(currentChapterTitle)】\n\(String(currentChapterText.prefix(4000)))")
        }
        return chunks.joined(separator: "\n\n")
    }

    private func runCompanion() {
        requestState.cancel()
        configurationError = nil
        do {
            let configuration = try store.captureRequestConfiguration()
            let mode = selectedMode
            let query = queryText
            let excerpt = buildContextExcerpt()
            let title = book.title
            let author = book.author
            let chapterTitle = currentChapterTitle
            requestState.start {
                try await store.ask(
                    mode: mode,
                    bookTitle: title,
                    author: author,
                    currentChapterTitle: chapterTitle,
                    contextExcerpt: excerpt,
                    userQuery: query,
                    configuration: configuration
                )
            }
        } catch {
            showConfig = true
            configurationError = error.localizedDescription
        }
    }
}
