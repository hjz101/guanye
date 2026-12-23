import SwiftUI

/// Dedicated Settings page for managing multiple AI Reading Companion profiles & protocols.
struct AICompanionSettingsView: View {
    private struct ProviderPreset: Identifiable {
        let id: String
        let name: String
        let proto: AICompanionProtocol
        let baseURL: String
        let model: String
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var ttsPlayer

    @State private var store = AIReadingCompanionStore.shared
    @State private var showAPIKey = false
    @State private var isTesting = false
    @State private var testResultMessage: String?
    @State private var testSucceeded = false
    @State private var isFetchingModels = false
    @State private var fetchedModels: [String] = []
    @State private var modelFetchError: String?

    private let presets: [ProviderPreset] = [
        ProviderPreset(id: "openai_resp", name: "OpenAI Responses", proto: .openAIResponses, baseURL: "https://api.openai.com/v1", model: "gpt-4o-mini"),
        ProviderPreset(id: "openai_chat", name: "OpenAI Chat", proto: .openAIChatCompletions, baseURL: "https://api.openai.com/v1", model: "gpt-4o-mini"),
        ProviderPreset(id: "claude", name: "Claude", proto: .anthropicMessages, baseURL: "https://api.anthropic.com/v1", model: "claude-3-7-sonnet-latest"),
        ProviderPreset(id: "gemini", name: "Gemini 原生", proto: .geminiNative, baseURL: "https://generativelanguage.googleapis.com/v1beta", model: "gemini-2.5-flash"),
        ProviderPreset(id: "deepseek", name: "DeepSeek", proto: .openAIChatCompletions, baseURL: "https://api.deepseek.com/v1", model: "deepseek-chat"),
        ProviderPreset(id: "qwen", name: "通义千问", proto: .openAIChatCompletions, baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1", model: "qwen-plus"),
        ProviderPreset(id: "glm", name: "智谱 GLM", proto: .openAIChatCompletions, baseURL: "https://open.bigmodel.cn/api/paas/v4", model: "glm-4-flash"),
        ProviderPreset(id: "siliconflow", name: "硅基流动", proto: .openAIChatCompletions, baseURL: "https://api.siliconflow.cn/v1", model: "deepseek-ai/DeepSeek-V3"),
        ProviderPreset(id: "openrouter", name: "OpenRouter", proto: .openAIChatCompletions, baseURL: "https://openrouter.ai/api/v1", model: "google/gemini-2.5-flash")
    ]

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                savedProfilesCard
                presetsCard
                endpointConfigCard
                preferencesCard
                connectionTestSection
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 36)
        }
        .studyCanvas(palette)
        .navigationTitle("AI 伴读助手")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .onSubmit { store.flushCredentials() }
        .onDisappear { store.flushCredentials() }
    }

    // MARK: - 1. Multi-Profile Switcher & Manager

    private var savedProfilesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("已保存的 AI 配置（\(store.profiles.count)）")
                        .font(.bookSerif(size: 16, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("支持保存多组中转站/官方接口，随时一键切换")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }

                Spacer()

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        store.addProfile(
                            name: "AI 接口 \(store.profiles.count + 1)",
                            apiProtocol: .openAIResponses,
                            baseURL: "",
                            modelName: ""
                        )
                        fetchedModels = []
                        testResultMessage = nil
                        modelFetchError = nil
                    }
                } label: {
                    Label("新增 AI", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(palette.primaryButtonBg, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            VStack(spacing: 8) {
                ForEach(store.profiles) { profile in
                    let isSelected = (profile.id == store.activeProfile.id)
                    let configured = store.isProfileConfigured(profile)
                    HStack(spacing: 10) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                store.selectProfile(profile.id)
                                fetchedModels = []
                                testResultMessage = nil
                                modelFetchError = nil
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(profile.name.isEmpty ? "未命名 AI" : profile.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(palette.inkPrimary)
                                            .lineLimit(1)

                                        Text(profile.apiProtocol.shortBadge)
                                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(palette.accent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(palette.accent.opacity(0.12), in: Capsule())
                                    }

                                    Text(
                                        store.credentialState(for: profile.id).failure?.localizedDescription ?? (configured
                                            ? "\(profile.modelName.isEmpty ? "未填模型" : profile.modelName) · \(profile.baseURL)"
                                            : "待填写地址或 API Key")
                                    )
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                                    .lineLimit(1)
                                }

                                Spacer(minLength: 4)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if store.profiles.count > 1 {
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    store.deleteProfile(profile.id)
                                    fetchedModels = []
                                    testResultMessage = nil
                                }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(palette.inkMuted)
                                    .padding(6)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("删除配置 \(profile.name)")
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .background(
                        isSelected ? palette.accent.opacity(0.09) : palette.cardElevated,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(isSelected ? palette.accent.opacity(0.6) : palette.cardBorder, lineWidth: isSelected ? 1.1 : 0.6)
                    )
                }
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    // MARK: - 2. One-Tap Provider Presets

    private var presetsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("快速填充预设（套用到当前选中配置）")
                .font(.bookSerif(size: 14.5, weight: .semibold))
                .foregroundStyle(palette.inkSecondary)
                .padding(.leading, 4)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(presets) { preset in
                        let isSelected = store.baseURL.trimmingCharacters(in: .whitespacesAndNewlines) == preset.baseURL
                            && store.apiProtocol == preset.proto
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                store.activeProfileName = preset.name
                                store.apiProtocol = preset.proto
                                store.baseURL = preset.baseURL
                                store.modelName = preset.model
                                testResultMessage = nil
                                fetchedModels = []
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 4) {
                                    Text(preset.name)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkPrimary)
                                    Text(preset.proto.shortBadge)
                                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(isSelected ? palette.primaryButtonFg.opacity(0.85) : palette.accent)
                                }
                                Text(preset.model)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(isSelected ? palette.primaryButtonFg.opacity(0.82) : palette.inkMuted)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(
                                isSelected ? palette.primaryButtonBg : palette.cardSurface,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(palette.cardBorder, lineWidth: isSelected ? 0 : 0.75)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - 3. Active Profile Endpoint & Protocol Configuration

    private var endpointConfigCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("当前配置详情")
                .font(.bookSerif(size: 15, weight: .semibold))
                .foregroundStyle(palette.inkSecondary)

            VStack(alignment: .leading, spacing: 6) {
                Text("配置名称")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
                TextField("例如：星驰 Codex / DeepSeek 伴读", text: $store.activeProfileName)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("接口协议类型")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(AICompanionProtocol.allCases) { proto in
                        let selected = (store.apiProtocol == proto)
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                store.apiProtocol = proto
                                testResultMessage = nil
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(proto.displayName)
                                    .font(.caption.weight(selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? palette.accent : palette.inkPrimary)
                                    .lineLimit(1)
                                Text(proto.endpointHint)
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(palette.inkMuted)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                selected ? palette.accent.opacity(0.12) : palette.cardElevated,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(selected ? palette.accent : .clear, lineWidth: 1.2)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("API Base URL")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
                TextField("https://api.example.com/v1", text: $store.baseURL)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                if let resolved = AIReadingCompanionStore.resolveEndpointURL(
                    from: store.baseURL,
                    protocol: store.apiProtocol,
                    modelName: store.modelName
                ) {
                    Text("实际请求：\(resolved.absoluteString)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(2)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("API Key")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                    Spacer()
                    if !store.apiKey.isEmpty {
                        Button("清空") {
                            store.apiKey = ""
                            testResultMessage = nil
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.inkMuted)
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 8) {
                    Group {
                        if showAPIKey {
                            TextField("sk-...", text: $store.apiKey)
                        } else {
                            SecureField("sk-...（独立保存在 Keychain）", text: $store.apiKey)
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                    Button {
                        showAPIKey.toggle()
                    } label: {
                        Image(systemName: showAPIKey ? "eye.slash" : "eye")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                CredentialStatusView(state: store.credentialState, palette: palette, retry: store.retryCredential)

                if !ttsPlayer.engineConfig.openAIAPIKey.isEmpty {
                    Button {
                        store.apiKey = ttsPlayer.engineConfig.openAIAPIKey
                        if !ttsPlayer.engineConfig.openAIBaseURL.isEmpty {
                            store.baseURL = ttsPlayer.engineConfig.openAIBaseURL
                        }
                        testResultMessage = nil
                    } label: {
                        Label("复用听书配置里的 OpenAI Key", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.accent)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("模型名称")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                    Spacer()
                    Button {
                        Task { await loadRemoteModels() }
                    } label: {
                        HStack(spacing: 4) {
                            if isFetchingModels {
                                ProgressView().scaleEffect(0.65).tint(palette.accent)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            Text(isFetchingModels ? "拉取中" : "拉取可用模型")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(palette.accent)
                    }
                    .disabled(isFetchingModels || !store.isConfigured)
                    .buttonStyle(.plain)
                }

                TextField("gpt-4o-mini / claude-3-7-sonnet / gemini-2.5-flash", text: $store.modelName)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                if !fetchedModels.isEmpty {
                    Menu {
                        ForEach(fetchedModels, id: \.self) { m in
                            Button {
                                store.modelName = m
                            } label: {
                                HStack {
                                    Text(m)
                                    if store.modelName == m {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "list.bullet")
                                .font(.caption2)
                            Text("已获取到 \(fetchedModels.count) 个模型 · 点此选择")
                                .font(.caption.weight(.medium))
                            Spacer()
                            Image(systemName: "chevron.down")
                                .font(.caption2)
                        }
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(palette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                } else if let modelFetchError {
                    Text(modelFetchError)
                        .font(.caption2)
                        .foregroundStyle(palette.accent)
                }
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18)
    }

    // MARK: - 4. Companion Reading Preferences

    private var preferencesCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("伴读偏好")
                .font(.bookSerif(size: 15, weight: .semibold))
                .foregroundStyle(palette.inkSecondary)

            VStack(alignment: .leading, spacing: 8) {
                Text("打开时默认模式")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)

                HStack(spacing: 8) {
                    ForEach(AICompanionMode.allCases) { mode in
                        let selected = (store.defaultMode == mode)
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                store.defaultMode = mode
                            }
                        } label: {
                            Label(mode.rawValue, systemImage: mode.systemIcon)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    selected ? palette.primaryButtonBg : palette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider().opacity(0.35)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("防剧透上下文范围")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("仅读取当前章及之前已缓存章节，绝不越章剧透")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }

                Spacer(minLength: 8)

                Stepper(value: $store.contextChapterCount, in: 1...8) {
                    Text("近 \(store.contextChapterCount) 章")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
                .fixedSize()
            }

            Divider().opacity(0.35)

            VStack(alignment: .leading, spacing: 8) {
                Text("伴读人格预设")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(AICompanionPersona.allCases) { persona in
                            let selected = (store.persona == persona)
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    store.persona = persona
                                }
                            } label: {
                                Label(persona.displayName, systemImage: persona.systemIcon)
                                    .font(.caption.weight(selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 8)
                                    .background(
                                        selected ? palette.primaryButtonBg : palette.cardElevated,
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Text(store.persona.shortDescription)
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }

            Divider().opacity(0.35)

            VStack(alignment: .leading, spacing: 6) {
                Text("自定义风格要求（可选）")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
                TextField("例如：多用要点列表、重点标出悬疑伏笔", text: $store.customInstruction)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18)
    }

    // MARK: - 5. Connection Test

    private var connectionTestSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                Task { await runConnectionTest() }
            } label: {
                HStack(spacing: 8) {
                    if isTesting {
                        ProgressView().tint(palette.primaryButtonFg)
                    } else {
                        Image(systemName: "bolt.horizontal.circle.fill")
                    }
                    Text(isTesting ? "正在测试连接…" : "测试当前 AI 连接（\(store.apiProtocol.shortBadge)）")
                }
                .frame(maxWidth: .infinity)
            }
            .disabled(isTesting || !store.isConfigured)
            .opacity(store.isConfigured ? 1 : 0.55)
            .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))

            if let testResultMessage {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: testSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(palette.accent)
                        .padding(.top, 2)
                    Text(testResultMessage)
                        .font(.caption)
                        .foregroundStyle(testSucceeded ? palette.inkPrimary : palette.accent)
                        .textSelection(.enabled)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .studyCard(palette, cornerRadius: 12, elevated: true)
            }
        }
    }

    private func runConnectionTest() async {
        isTesting = true
        testResultMessage = nil
        let start = Date()
        do {
            let reply = try await store.testConnection()
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            testSucceeded = true
            testResultMessage = "连接成功（\(store.apiProtocol.displayName) · \(ms) ms）：\(reply)"
        } catch {
            testSucceeded = false
            testResultMessage = error.localizedDescription
        }
        isTesting = false
    }

    private func loadRemoteModels() async {
        isFetchingModels = true
        modelFetchError = nil
        do {
            fetchedModels = try await store.fetchAvailableModels()
        } catch {
            modelFetchError = error.localizedDescription
        }
        isFetchingModels = false
    }
}
