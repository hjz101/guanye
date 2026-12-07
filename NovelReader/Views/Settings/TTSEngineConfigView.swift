import SwiftUI
import UniformTypeIdentifiers

/// Unified Voice Engine & Audio API configuration view used both:
/// - In-place as a sheet from `AudiobookPlayerView` ("音色 / 引擎")
/// - From `SettingsView` ("听书引擎与 AI 语音")
struct TTSEngineConfigView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var player

    var isSheet: Bool = false

    @State private var isTesting = false
    @State private var testStatusMessage: String?
    @State private var testSucceeded = false
    @State private var isLoadingEdgeVoices = false
    @State private var edgeLoadMessage: String?
    @State private var showLegadoImport = false
    @State private var legadoImportText = ""
    @State private var legadoImportFeedback: String?
    @State private var customSaveFeedback: String?
    @State private var customSaveIsError = false

    @Namespace private var engineNamespace

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var config: TTSEngineConfigStore {
        player.engineConfig
    }

    var body: some View {
        Group {
            if isSheet {
                NavigationStack {
                    contentScroll
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("完成") {
                                    player.applyEngineSettingsChange()
                                    dismiss()
                                }
                                .foregroundStyle(palette.accent)
                            }
                        }
                }
            } else {
                contentScroll
            }
        }
    }

    private var contentScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                enginePickerBar
                testAndFallbackCard

                switch config.activeEngine {
                case .system:
                    systemVoiceSection
                    dualVoiceSection
                case .edgeTTS:
                    edgeTTSSection
                    dualVoiceSection
                case .openAICompat:
                    openAICompatSection
                    dualVoiceSection
                case .customHTTP:
                    customHTTPSection
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 34)
        }
        .studyCanvas(palette)
        .navigationTitle("听书引擎与音色")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .onSubmit { config.flushCredentials() }
        .onDisappear { config.flushCredentials() }
    }

    // MARK: - 4-Engine Segmented Selector

    private var enginePickerBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ForEach(TTSEngineKind.allCases) { kind in
                    let isSelected = (config.activeEngine == kind)
                    Button {
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                            config.activeEngine = kind
                            testStatusMessage = nil
                        }
                        player.applyEngineSettingsChange()
                    } label: {
                        Text(kind.shortName)
                            .font(.subheadline.weight(isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? palette.inkPrimary : palette.inkSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8.5)
                            .background {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(palette.cardSurface)
                                        .shadow(color: palette.shelfShadow.opacity(0.55), radius: 4, y: 2)
                                        .matchedGeometryEffect(id: "ttsEngineTab", in: engineNamespace)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(palette.cardBorder, lineWidth: 0.6)
            )

            Text("\(config.activeEngine.displayName) · \(config.activeEngine.tagline)")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .padding(.horizontal, 4)
        }
    }

    // MARK: - Preview & Fallback Card

    private var testAndFallbackCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button {
                    runEnginePreview()
                } label: {
                    HStack(spacing: 7) {
                        if isTesting {
                            ProgressView()
                                .tint(palette.primaryButtonFg)
                                .scaleEffect(0.75)
                        } else {
                            Image(systemName: "play.fill")
                                .font(.caption.weight(.bold))
                        }
                        Text(isTesting ? "合成试听中..." : "试听当前音色")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(palette.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isTesting)

                Spacer()

                Text(player.selectedVoiceDisplayName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
            }

            if let msg = testStatusMessage {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: testSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(testSucceeded ? palette.accent : .orange)
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(palette.inkPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if config.activeEngine != .system {
                Divider().opacity(0.35)
                Toggle(isOn: Binding(
                    get: { config.autoFallbackToSystem },
                    set: { config.autoFallbackToSystem = $0 }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("网络异常时自动回退系统语音")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Text("避免断网或接口超时导致听书中断")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                .tint(palette.accent)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    // MARK: - 1. System Offline Voices

    private var systemVoiceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("系统离线中文音色")

            VStack(spacing: 0) {
                systemVoiceRow(
                    title: "系统默认中文语音",
                    subtitle: "跟随 iOS 默认朗读设置",
                    badge: nil,
                    isSelected: player.selectedVoiceIdentifier.isEmpty
                ) {
                    player.selectedVoiceIdentifier = ""
                }

                ForEach(player.availableVoices) { voice in
                    Divider().opacity(0.3).padding(.leading, 14)
                    systemVoiceRow(
                        title: voice.name,
                        subtitle: voice.language,
                        badge: voice.qualityLabel,
                        isSelected: player.selectedVoiceIdentifier == voice.id
                    ) {
                        player.selectedVoiceIdentifier = voice.id
                    }
                }
            }
            .studyCard(palette, cornerRadius: 18)

            Text("提示：可在 iOS「设置 → 辅助功能 → 朗读内容 → 声音 → 中文」中免费下载「增强 / 高级」离线语音包。")
                .font(.caption)
                .foregroundStyle(palette.inkMuted)
                .padding(.horizontal, 4)
        }
    }

    private func systemVoiceRow(
        title: String,
        subtitle: String,
        badge: String?,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        if let badge {
                            Text(badge)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(badge == "标准" ? palette.inkMuted : palette.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(
                                    badge == "标准" ? palette.cardElevated : palette.accent.opacity(0.12),
                                    in: Capsule()
                                )
                        }
                    }
                    Text(subtitle)
                        .font(.caption2.monospaced())
                        .foregroundStyle(palette.inkMuted)
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(palette.accent)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 2. Microsoft Edge TTS Neural Voices

    private var edgeTTSSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionTitle("微软 Edge 神经音色（免费免 Key）")
                Spacer()
                Button {
                    refreshOnlineEdgeVoices()
                } label: {
                    HStack(spacing: 4) {
                        if isLoadingEdgeVoices {
                            ProgressView().scaleEffect(0.65)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption2.weight(.semibold))
                        }
                        Text("拉取全部")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.accent)
                }
                .buttonStyle(.plain)
                .disabled(isLoadingEdgeVoices)
            }

            if let edgeMsg = edgeLoadMessage {
                Text(edgeMsg)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .padding(.horizontal, 4)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(config.edgeVoices) { voice in
                    let selected = (config.edgeVoiceID == voice.id)
                    Button {
                        config.edgeVoiceID = voice.id
                        player.applyEngineSettingsChange()
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(voice.displayName)
                                    .font(.bookSerif(size: 15.5, weight: .bold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.subheadline)
                                        .foregroundStyle(palette.accent)
                                }
                            }
                            Text(voice.styleNote)
                                .font(.caption2)
                                .foregroundStyle(palette.inkSecondary)
                                .lineLimit(1)
                            Text(voice.id)
                                .font(.system(size: 9.5).monospaced())
                                .foregroundStyle(palette.inkMuted)
                                .lineLimit(1)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .fill(selected ? palette.accent.opacity(0.10) : palette.cardSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .strokeBorder(
                                    selected ? palette.accent : palette.cardBorder,
                                    lineWidth: selected ? 1.6 : palette.cardBorderWidth
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - 3. OpenAI-Compatible AI Voice API

    private var openAICompatSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("快捷接入模板")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(OpenAITTSPreset.presets) { preset in
                        let isActive = config.openAIBaseURL == preset.baseURL && config.openAIModel == preset.model
                        Button {
                            config.applyOpenAIPreset(preset)
                            player.applyEngineSettingsChange()
                        } label: {
                            Text(preset.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(isActive ? palette.primaryButtonFg : palette.inkPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(
                                    Capsule().fill(isActive ? palette.accent : palette.cardSurface)
                                )
                                .overlay(
                                    Capsule().strokeBorder(isActive ? Color.clear : palette.cardBorder, lineWidth: 0.7)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            sectionTitle("接口参数（标准 /v1/audio/speech 协议）")

            VStack(spacing: 12) {
                labeledField("Base URL", placeholder: "https://api.openai.com/v1", text: Binding(
                    get: { config.openAIBaseURL },
                    set: { config.openAIBaseURL = $0 }
                ), isMonospaced: true)

                VStack(alignment: .leading, spacing: 4) {
                    Text("API Key（安全存储于系统钥匙串）")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                    SecureField("sk-...", text: Binding(
                        get: { config.openAIAPIKey },
                        set: { config.openAIAPIKey = $0 }
                    ))
                    .font(.footnote.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    CredentialStatusView(state: config.credentialState, palette: palette, retry: config.retryCredential)
                }

                labeledField("Model 模型名", placeholder: "gpt-4o-mini-tts / FunAudioLLM/CosyVoice2-0.5B", text: Binding(
                    get: { config.openAIModel },
                    set: { config.openAIModel = $0 }
                ), isMonospaced: true)

                labeledField("Voice 音色 ID", placeholder: "nova / alloy / 模型:音色名", text: Binding(
                    get: { config.openAIVoice },
                    set: { config.openAIVoice = $0 }
                ), isMonospaced: true)

                // Quick voice chips matching current preset
                if let matchedPreset = OpenAITTSPreset.presets.first(where: { $0.model == config.openAIModel }) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(matchedPreset.suggestedVoices, id: \.self) { v in
                                let short = v.components(separatedBy: ":").last ?? v
                                let picked = config.openAIVoice == v
                                Button {
                                    config.openAIVoice = v
                                    player.applyEngineSettingsChange()
                                } label: {
                                    Text(short)
                                        .font(.caption2.monospaced().weight(.medium))
                                        .foregroundStyle(picked ? palette.accent : palette.inkSecondary)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(
                                            Capsule().fill(picked ? palette.accent.opacity(0.14) : palette.cardElevated)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                HStack {
                    Text("返回音频格式")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { config.openAIResponseFormat },
                        set: { config.openAIResponseFormat = $0 }
                    )) {
                        Text("MP3").tag("mp3")
                        Text("WAV").tag("wav")
                        Text("AAC").tag("aac")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 190)
                }
            }
            .padding(14)
            .studyCard(palette, cornerRadius: 18)
        }
    }

    // MARK: - 4. Custom HTTP Audio API (Legado httpTTS Compatible, Multi-Profile)

    private var customHTTPSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Saved Custom Profiles List
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    sectionTitle("已保存接口（\(config.savedCustomHTTPProfiles.count)）")
                    Spacer()
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            config.createNewCustomHTTPDraft()
                            customSaveFeedback = nil
                            testStatusMessage = nil
                        }
                    } label: {
                        Label("新建", systemImage: "plus")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showLegadoImport.toggle()
                        }
                    } label: {
                        Label(showLegadoImport ? "收起导入" : "导入", systemImage: "square.and.arrow.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                    .buttonStyle(.plain)
                }

                if showLegadoImport {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("粘贴阅读 Legado 的 httpTTS JSON（支持单条或数组批量导入），将直接存入上方已保存接口列表，不会覆盖已有配置：")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)

                        TextEditor(text: $legadoImportText)
                            .font(.caption.monospaced())
                            .frame(height: 92)
                            .scrollContentBackground(.hidden)
                            .padding(8)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                        HStack(spacing: 8) {
                            if let fb = legadoImportFeedback {
                                Text(fb)
                                    .font(.caption2)
                                    .foregroundStyle(palette.accent)
                                    .lineLimit(2)
                            }
                            Spacer()
                            Button {
                                importCustomHTTPFromFile()
                            } label: {
                                Label("从文件", systemImage: "doc")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(palette.cardElevated, in: Capsule())
                            }
                            .buttonStyle(.plain)

                            Button("解析并保存") {
                                let imported = config.importLegadoHttpTTSProfiles(legadoImportText)
                                if imported.isEmpty {
                                    legadoImportFeedback = "JSON 格式无效或缺少 url 字段"
                                } else if imported.count == 1 {
                                    legadoImportFeedback = "已保存并切换至「\(imported[0].name)」"
                                    customSaveFeedback = nil
                                    player.applyEngineSettingsChange()
                                } else {
                                    legadoImportFeedback = "已批量保存 \(imported.count) 个自定义音频接口"
                                    customSaveFeedback = nil
                                    player.applyEngineSettingsChange()
                                }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(palette.accent, in: Capsule())
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(12)
                    .studyCard(palette, cornerRadius: 16)
                }

                if config.savedCustomHTTPProfiles.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "waveform.badge.plus")
                            .font(.subheadline)
                            .foregroundStyle(palette.inkMuted)
                        Text("尚未保存自定义接口。在下方填好参数后点击「保存当前接口」，可保存多个并随时切换。")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studyCard(palette, cornerRadius: 16)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(config.savedCustomHTTPProfiles.enumerated()), id: \.element.id) { idx, profile in
                            if idx > 0 {
                                Divider().opacity(0.3).padding(.leading, 14)
                            }
                            let isSelected = (config.selectedCustomHTTPProfileID == profile.id)
                            HStack(spacing: 10) {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        config.selectCustomHTTPProfile(profile)
                                        customSaveFeedback = nil
                                        testStatusMessage = nil
                                    }
                                    player.applyEngineSettingsChange()
                                } label: {
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(spacing: 6) {
                                                Text(profile.name)
                                                    .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                                    .foregroundStyle(palette.inkPrimary)
                                                    .lineLimit(1)

                                                Text(profile.isLegadoJSScript ? "JS" : profile.method.uppercased())
                                                    .font(.system(size: 9.5, weight: .semibold).monospaced())
                                                    .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 1.5)
                                                    .background(
                                                        isSelected ? palette.accent.opacity(0.12) : palette.cardElevated,
                                                        in: Capsule()
                                                    )
                                            }
                                            Text(profile.isLegadoJSScript ? "Legado JS 动态语音引擎" : profile.urlTemplate)
                                                .font(.caption2.monospaced())
                                                .foregroundStyle(palette.inkMuted)
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 4)
                                        if isSelected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(palette.accent)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if profile.hasLoginConfig {
                                    NavigationLink {
                                        BookSourceLoginView(source: profile.asLegadoBookSource())
                                    } label: {
                                        Image(systemName: "slider.horizontal.3")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(palette.accent)
                                            .frame(width: 28, height: 28)
                                            .background(palette.accent.opacity(0.12), in: Circle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("配置接口 \(profile.name)")
                                }

                                Button {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        config.deleteCustomHTTPProfile(id: profile.id)
                                        customSaveFeedback = nil
                                    }
                                    player.applyEngineSettingsChange()
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                        .foregroundStyle(palette.inkMuted)
                                        .frame(width: 28, height: 28)
                                        .background(palette.cardElevated, in: Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("删除接口 \(profile.name)")
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                        }
                    }
                    .studyCard(palette, cornerRadius: 18)
                }
            }

            // Active Endpoint Editor
            HStack(spacing: 8) {
                sectionTitle(config.selectedCustomHTTPProfile == nil ? "新建接口配置" : "编辑当前接口")
                if config.hasUnsavedCustomHTTPChanges {
                    Text("有未保存修改")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                }
                Spacer()
            }

            VStack(spacing: 12) {
                labeledField("接口名称", placeholder: "例如：本地 GPT-SoVITS / 豆包代理", text: Binding(
                    get: { config.customHTTP.name },
                    set: { config.customHTTP.name = $0 }
                ))

                HStack {
                    Text("请求方式")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { config.customHTTP.method },
                        set: { config.customHTTP.method = $0 }
                    )) {
                        Text("GET").tag("GET")
                        Text("POST").tag("POST")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 150)
                }

                if config.customHTTP.hasLoginConfig {
                    NavigationLink {
                        BookSourceLoginView(source: config.customHTTP.asLegadoBookSource())
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "person.badge.key.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                            Text("打开此语音接口的配置 / 音色切换面板")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.accent.opacity(0.8))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(palette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                if config.customHTTP.isLegadoJSScript {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("URL / Legado JS 脚本（支持 @js: 与 <js>）")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                        TextEditor(text: Binding(
                            get: { config.customHTTP.urlTemplate },
                            set: { config.customHTTP.urlTemplate = $0 }
                        ))
                        .font(.caption2.monospaced())
                        .frame(height: 110)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                } else {
                    labeledField("URL 模板", placeholder: "https://example.com/tts?text={{speakText}}&speed={{speakSpeed}}", text: Binding(
                        get: { config.customHTTP.urlTemplate },
                        set: { config.customHTTP.urlTemplate = $0 }
                    ), isMonospaced: true)
                }

                labeledField("默认音色变量 {{voice}}", placeholder: "zh-CN-XiaoxiaoNeural / default", text: Binding(
                    get: { config.customHTTP.voiceName },
                    set: { config.customHTTP.voiceName = $0 }
                ), isMonospaced: true)

                VStack(alignment: .leading, spacing: 4) {
                    Text("请求头 JSON（可选）")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                    TextEditor(text: Binding(
                        get: { config.customHTTP.headersJSON },
                        set: { config.customHTTP.headersJSON = $0 }
                    ))
                    .font(.caption.monospaced())
                    .frame(height: 62)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if config.customHTTP.method.uppercased() == "POST" {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("POST Body 模板")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                        TextEditor(text: Binding(
                            get: { config.customHTTP.bodyTemplate },
                            set: { config.customHTTP.bodyTemplate = $0 }
                        ))
                        .font(.caption.monospaced())
                        .frame(height: 76)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }

                HStack {
                    Text("响应解析模式")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { config.customHTTP.responseMode },
                        set: { config.customHTTP.responseMode = $0 }
                    )) {
                        ForEach(CustomHTTPResponseMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .tint(palette.accent)
                }

                if config.customHTTP.responseMode != .rawAudio {
                    labeledField("JSON 音频字段路径（留空自动探测）", placeholder: "例如：data.audio_url 或 audio", text: Binding(
                        get: { config.customHTTP.jsonFieldPath },
                        set: { config.customHTTP.jsonFieldPath = $0 }
                    ), isMonospaced: true)
                }

                Divider().opacity(0.35)

                // Explicit Save / Save As New Bar
                HStack(spacing: 10) {
                    Button {
                        if let res = config.saveCurrentCustomHTTPProfile() {
                            customSaveIsError = false
                            customSaveFeedback = res.isNew
                                ? "已保存新接口「\(res.profile.name)」"
                                : "已更新接口「\(res.profile.name)」"
                            player.applyEngineSettingsChange()
                        } else {
                            customSaveIsError = true
                            customSaveFeedback = "请先填写 URL 模板后再保存"
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption.weight(.semibold))
                            Text(config.selectedCustomHTTPProfile == nil ? "保存为接口" : "保存当前接口")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(palette.primaryButtonBg, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    if config.selectedCustomHTTPProfile != nil {
                        Button {
                            if let created = config.saveCurrentCustomHTTPAsNewProfile() {
                                customSaveIsError = false
                                customSaveFeedback = "已另存为「\(created.name)」"
                                player.applyEngineSettingsChange()
                            } else {
                                customSaveIsError = true
                                customSaveFeedback = "请先填写 URL 模板后再另存"
                            }
                        } label: {
                            Text("另存为新接口")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(palette.accent.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                if let saveMsg = customSaveFeedback {
                    HStack(spacing: 6) {
                        Image(systemName: customSaveIsError ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                            .font(.caption)
                            .foregroundStyle(customSaveIsError ? palette.inkSecondary : palette.accent)
                        Text(saveMsg)
                            .font(.caption)
                            .foregroundStyle(palette.inkPrimary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .padding(14)
            .studyCard(palette, cornerRadius: 18)

            // Placeholder legend
            VStack(alignment: .leading, spacing: 4) {
                Text("支持的模板变量")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Text("{{speakText}} 朗读正文 · {{urlEncode(speakText)}} URL 编码正文 · {{speakSpeed}} 倍速(0.50~2.00) · {{legadoSpeed}} 阅读语速(5~20) · {{ratePercent}} 百分比(+20%) · {{voice}} 音色名")
                    .font(.caption2.monospaced())
                    .foregroundStyle(palette.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 4)
        }
    }

    // MARK: - Helpers

    // MARK: - Dual Voice (旁白 / 对话)

    private var dualVoiceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("双声线广播剧")

            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: Binding(
                    get: { config.dualVoiceEnabled },
                    set: { config.dualVoiceEnabled = $0 }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("旁白与引号对话自动分音色")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Text("只认中文引号「」“”『』内的内容，其余按旁白朗读")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                .tint(palette.accent)

                if config.dualVoiceEnabled {
                    Divider().opacity(0.3)

                    Text("对话音色")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)

                    ForEach(dialogueVoiceChoices, id: \.id) { choice in
                        Button {
                            setDialogueVoice(choice.id)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: dialogueVoiceIdentifier == choice.id ? "largecircle.fill.circle" : "circle")
                                    .font(.system(size: 13))
                                    .foregroundStyle(dialogueVoiceIdentifier == choice.id ? palette.accent : palette.inkMuted)
                                Text(choice.title)
                                    .font(.footnote)
                                    .foregroundStyle(palette.inkPrimary)
                                if let badge = choice.badge {
                                    Text(badge)
                                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(palette.inkMuted)
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    Divider().opacity(0.3)

                    HStack {
                        Text("对话语速")
                            .font(.footnote)
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Text(String(format: "%.1fx", config.dialogueRateScale))
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(palette.accent)
                    }
                    Slider(
                        value: Binding(
                            get: { config.dialogueRateScale },
                            set: { config.dialogueRateScale = $0 }
                        ),
                        in: 0.5...2.0,
                        step: 0.1
                    )
                    .tint(palette.accent)
                    Text("相对旁白语速的倍数。旁白仍按上方总语速朗读。")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .padding(14)
            .studyCard(palette, cornerRadius: 18)
        }
    }

    private struct DialogueVoiceChoice: Identifiable {
        let id: String
        let title: String
        let badge: String?
    }

    /// One flat list per engine: an empty id means "same as narration", which is always offered.
    private var dialogueVoiceChoices: [DialogueVoiceChoice] {
        switch config.activeEngine {
        case .system:
            var choices = [DialogueVoiceChoice(id: "", title: "跟随旁白音色", badge: nil)]
            choices.append(contentsOf: player.availableVoices.map {
                DialogueVoiceChoice(id: $0.id, title: $0.name, badge: $0.qualityLabel)
            })
            return choices
        case .edgeTTS:
            var choices = [DialogueVoiceChoice(id: "", title: "跟随旁白音色", badge: nil)]
            choices.append(contentsOf: config.edgeVoices.map {
                DialogueVoiceChoice(id: $0.id, title: $0.displayName, badge: $0.styleNote)
            })
            return choices
        case .openAICompat:
            var options: [String] = []
            for preset in OpenAITTSPreset.presets {
                for voice in preset.suggestedVoices where !options.contains(voice) { options.append(voice) }
            }
            if !config.openAIVoice.isEmpty, !options.contains(config.openAIVoice) {
                options.insert(config.openAIVoice, at: 0)
            }
            return [DialogueVoiceChoice(id: "", title: "跟随旁白音色", badge: nil)]
                + options.map { DialogueVoiceChoice(id: $0, title: $0, badge: $0 == config.openAIVoice ? "旁白" : nil) }
        case .customHTTP:
            return []
        }
    }

    private var dialogueVoiceIdentifier: String {
        switch config.activeEngine {
        case .system: return config.systemDialogueVoiceID
        case .edgeTTS: return config.edgeDialogueVoiceID
        case .openAICompat: return config.openAIDialogueVoice
        case .customHTTP: return ""
        }
    }

    private func setDialogueVoice(_ id: String) {
        switch config.activeEngine {
        case .system: config.systemDialogueVoiceID = id
        case .edgeTTS: config.edgeDialogueVoiceID = id
        case .openAICompat: config.openAIDialogueVoice = id
        case .customHTTP: break
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.bookSerif(size: 15.5, weight: .semibold))
            .foregroundStyle(palette.inkSecondary)
            .padding(.horizontal, 4)
    }

    private func labeledField(
        _ title: String,
        placeholder: String,
        text: Binding<String>,
        isMonospaced: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.inkSecondary)
            TextField(placeholder, text: text)
                .font(isMonospaced ? .footnote.monospaced() : .footnote)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func runEnginePreview() {
        isTesting = true
        testStatusMessage = nil
        Task {
            do {
                let msg = try await player.previewActiveEngine()
                testSucceeded = true
                testStatusMessage = msg
            } catch {
                testSucceeded = false
                testStatusMessage = error.localizedDescription
            }
            isTesting = false
        }
    }

    private func importCustomHTTPFromFile() {
        SystemFilePicker.present(contentTypes: [.json, .plainText, .data], allowsMultipleSelection: true) { urls in
            guard !urls.isEmpty else { return }
            var totalImported = 0
            var lastRaw = ""
            for url in urls {
                guard let data = try? Data(contentsOf: url),
                      let raw = String(data: data, encoding: .utf8) else {
                    continue
                }
                lastRaw = raw
                totalImported += config.importLegadoHttpTTSProfiles(raw).count
            }
            if !lastRaw.isEmpty {
                legadoImportText = lastRaw
            }
            if totalImported == 0 {
                legadoImportFeedback = "所选文件内未发现有效的 httpTTS 配置"
            } else {
                legadoImportFeedback = "已从 \(urls.count) 个文件导入并保存 \(totalImported) 个接口"
                customSaveFeedback = nil
                player.applyEngineSettingsChange()
            }
        }
    }

    private func refreshOnlineEdgeVoices() {
        isLoadingEdgeVoices = true
        edgeLoadMessage = nil
        Task {
            do {
                let fetched = try await TTSRemoteSynthesizer.fetchOnlineEdgeChineseVoices()
                if !fetched.isEmpty {
                    config.edgeVoices = fetched
                    edgeLoadMessage = "已同步 \(fetched.count) 个微软中文神经音色"
                } else {
                    edgeLoadMessage = "未返回中文音色，继续保留内置精选"
                }
            } catch {
                edgeLoadMessage = error.localizedDescription
            }
            isLoadingEdgeVoices = false
        }
    }
}
