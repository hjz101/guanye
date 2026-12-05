import SwiftUI

/// Dedicated Settings page for configuring the spoiler-free AI Reading Companion.
struct AICompanionSettingsView: View {
    private struct ProviderPreset: Identifiable {
        let id: String
        let name: String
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

    private let presets: [ProviderPreset] = [
        ProviderPreset(id: "openai", name: "OpenAI", baseURL: "https://api.openai.com/v1", model: "gpt-4o-mini"),
        ProviderPreset(id: "deepseek", name: "DeepSeek", baseURL: "https://api.deepseek.com/v1", model: "deepseek-chat"),
        ProviderPreset(id: "qwen", name: "通义千问", baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1", model: "qwen-plus"),
        ProviderPreset(id: "glm", name: "智谱 GLM", baseURL: "https://open.bigmodel.cn/api/paas/v4", model: "glm-4-flash"),
        ProviderPreset(id: "gemini", name: "Gemini 兼容", baseURL: "https://generativelanguage.googleapis.com/v1beta/openai", model: "gemini-2.5-flash")
    ]

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                statusHeaderCard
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
    }

    // MARK: - 1. Status Overview Card

    private var statusHeaderCard: some View {
        HStack(spacing: 13) {
            Image(systemName: store.isConfigured ? "sparkles" : "key.fill")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(palette.accent)
                .frame(width: 44, height: 44)
                .background(palette.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 13, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(store.isConfigured ? "伴读接口已就绪" : "尚未配置伴读接口")
                        .font(.bookSerif(size: 16, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)

                    StudyBadge(
                        text: store.isConfigured ? "已启用" : "待配置",
                        palette: palette
                    )
                }

                Text("支持阅读页内防剧透「前情提要」「人物速查」「本章精要」，API Key 仅保存在本机 Keychain。")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                    .lineSpacing(2)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 18)
    }

    // MARK: - 2. One-Tap Provider Presets

    private var presetsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("常用接口预设")
                .font(.bookSerif(size: 15, weight: .semibold))
                .foregroundStyle(palette.inkSecondary)
                .padding(.leading, 4)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(presets) { preset in
                        let isSelected = store.baseURL.trimmingCharacters(in: .whitespacesAndNewlines) == preset.baseURL
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                store.baseURL = preset.baseURL
                                store.modelName = preset.model
                                testResultMessage = nil
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(preset.name)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkPrimary)
                                Text(preset.model)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(isSelected ? palette.primaryButtonFg.opacity(0.85) : palette.inkMuted)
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

    // MARK: - 3. OpenAI-Compatible Endpoint Configuration

    private var endpointConfigCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("接口与密钥")
                .font(.bookSerif(size: 15, weight: .semibold))
                .foregroundStyle(palette.inkSecondary)

            VStack(alignment: .leading, spacing: 6) {
                Text("API Base URL")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
                TextField("https://api.openai.com/v1", text: $store.baseURL)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                if let resolved = AIReadingCompanionStore.resolveChatCompletionsURL(from: store.baseURL) {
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
                            SecureField("sk-...（安全保存在 Keychain）", text: $store.apiKey)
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
                Text("模型名称")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
                TextField("gpt-4o-mini / deepseek-chat", text: $store.modelName)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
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
                    Text(isTesting ? "正在测试连接…" : "测试 AI 伴读连接")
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
            testResultMessage = "连接成功（\(ms) ms）：\(reply)"
        } catch {
            testSucceeded = false
            testResultMessage = error.localizedDescription
        }
        isTesting = false
    }
}
