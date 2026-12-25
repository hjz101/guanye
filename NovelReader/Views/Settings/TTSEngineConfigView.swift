import SwiftUI
import UniformTypeIdentifiers

/// Unified Voice Engine & Audio API configuration hub (Plan C: 2-Column Bento + Native 2-Level Directory).
/// Used both in-place as a sheet from `AudiobookPlayerView` ("音色 / 引擎") and pushed from `SettingsView`.
/// Left radio circles switch the active engine explicitly; tapping a row drills into its dedicated Level-2
/// subpage without ever resetting the currently active voice engine.
struct TTSEngineConfigView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(ThemeManager.self) var themeManager
    @Environment(TTSPlayer.self) var player

    var isSheet: Bool = false

    @State private var isTesting = false
    @State private var testStatusMessage: String?
    @State private var testSucceeded = false
    @State private var showLegadoImportSheet = false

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
                    level1Scroll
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
                level1Scroll
            }
        }
    }

    private var level1Scroll: AnyView {
        AnyView(
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    AnyView(bentoOverviewRow)

                    if let msg = testStatusMessage {
                        AnyView(statusBanner(msg))
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    AnyView(engineDirectorySection)
                    AnyView(quickToolsSection)
                }
                .animation(AppMotion.snappy, value: testStatusMessage)
                .adaptiveCenteredContent(maxWidth: 820)
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 34)
            }
            .groupedStudyCanvas(palette)
            .navigationTitle("听书引擎与音色")
            .navigationBarTitleDisplayMode(.inline)
            .hidesMainDock()
            .onDisappear { config.flushCredentials() }
            .sheet(isPresented: $showLegadoImportSheet) {
                LegadoHttpTTSImportSheet(palette: palette)
            }
        )
    }

    // MARK: - Top 2-Column Bento Overview

    private var bentoOverviewRow: some View {
        HStack(alignment: .top, spacing: 12) {
            // Left Bento: Active Engine & One-Tap Audition
            VStack(alignment: .leading, spacing: 10) {
                TTSWaveformView(
                    isPlaying: isTesting || player.isPlaying,
                    color: palette.accent,
                    height: 18
                )
                .frame(height: 20)

                VStack(alignment: .leading, spacing: 3) {
                    Text("当前启用引擎")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.accent.opacity(0.9))
                    Text(player.selectedVoiceDisplayName)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                Spacer(minLength: 2)

                Button {
                    runActiveEnginePreview()
                } label: {
                    HStack(spacing: 6) {
                        if isTesting {
                            ProgressView()
                                .tint(palette.primaryButtonFg)
                                .scaleEffect(0.72)
                        } else {
                            Image(systemName: "play.fill")
                                .font(.caption2.weight(.bold))
                        }
                        Text(isTesting ? "试听中..." : "点击试听")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 34)
                    .background(palette.accent, in: Capsule())
                }
                .buttonStyle(StudyCardPressStyle())
                .disabled(isTesting)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 142, alignment: .topLeading)
            .porcelainBentoCard(palette, glaze: .twilightIndigo)

            // Right Bento: Safeguards & Quick Status Toggles
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(palette.inkSecondary)
                    .frame(height: 20)

                Text("朗读保障")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)

                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        withAnimation(AppMotion.snappy) {
                            config.autoFallbackToSystem.toggle()
                        }
                    } label: {
                        HStack {
                            Text("断网回退")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer(minLength: 4)
                            Text(config.autoFallbackToSystem ? "开" : "关")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(config.autoFallbackToSystem ? palette.accent : palette.inkMuted)
                        }
                        .frame(minHeight: 34)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Divider().opacity(0.28)

                    Button {
                        withAnimation(AppMotion.snappy) {
                            config.dualVoiceEnabled.toggle()
                        }
                    } label: {
                        HStack {
                            Text("双声线")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer(minLength: 4)
                            Text(config.dualVoiceEnabled ? "开" : "关")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(config.dualVoiceEnabled ? palette.accent : palette.inkMuted)
                        }
                        .frame(minHeight: 34)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 142, alignment: .topLeading)
            .porcelainBentoCard(palette, glaze: .twilightIndigo)
        }
    }

    private func statusBanner(_ msg: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: testSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(testSucceeded ? palette.accent : palette.destructiveInk)
                .padding(.top, 2)
            Text(msg)
                .font(.caption)
                .foregroundStyle(palette.inkPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button {
                withAnimation(AppMotion.snappy) { testStatusMessage = nil }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.inkMuted)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .groupedStudyCard(palette)
    }

    // MARK: - 2×2 Twilight-Indigo Porcelain Engine Bento Grid

    private var engineDirectorySection: some View {
        let twoColumns = [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12)
        ]

        return VStack(alignment: .leading, spacing: 10) {
            Text("选择语音引擎")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)
                .padding(.leading, 4)

            LazyVGrid(columns: twoColumns, spacing: 12) {
                ForEach(TTSEngineKind.allCases) { kind in
                    engineBentoCard(for: kind)
                }
            }

            Text("点卡片右上圆圈切换当前启用引擎；点卡片正文进入专属配置页，浏览不会重置正在使用的接口。")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
                .padding(.horizontal, 4)
        }
    }

    private func engineBentoCard(for kind: TTSEngineKind) -> some View {
        let isActive = (config.activeEngine == kind)
        let summary = engineSummary(for: kind)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                NavigationLink {
                    TTSEngineDetailSubpage(engine: kind)
                } label: {
                    PorcelainHubMedallion(
                        palette: palette,
                        glaze: .twilightIndigo,
                        symbolName: engineSymbol(for: kind),
                        size: 42
                    )
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                // Explicit radio activation button (≥ 44×44 hit target)
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(AppMotion.snappy) {
                        config.activeEngine = kind
                        testStatusMessage = nil
                    }
                    player.applyEngineSettingsChange()
                } label: {
                    Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20, weight: isActive ? .semibold : .regular))
                        .foregroundStyle(isActive ? palette.accent : palette.inkMuted.opacity(0.75))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .offset(x: 8, y: -8)
                .accessibilityLabel("启用\(kind.displayName)")
            }

            NavigationLink {
                TTSEngineDetailSubpage(engine: kind)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(engineTitle(for: kind))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(palette.settingsTitleColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.88)

                    Text(summary)
                        .font(.caption2.weight(isActive ? .semibold : .regular))
                        .foregroundStyle(isActive ? palette.accent : palette.settingsSubtitleColor)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(15)
        .frame(maxWidth: .infinity, minHeight: 126, alignment: .topLeading)
        .porcelainBentoCard(palette, glaze: .twilightIndigo)
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(isActive ? palette.accent.opacity(0.65) : Color.clear, lineWidth: 1.3)
        )
    }

    private func engineSymbol(for kind: TTSEngineKind) -> String {
        switch kind {
        case .system: return "speaker.wave.2.fill"
        case .edgeTTS: return "globe"
        case .openAICompat: return "sparkles"
        case .customHTTP: return "network"
        }
    }

    private func engineTitle(for kind: TTSEngineKind) -> String {
        switch kind {
        case .system: return "系统离线语音"
        case .edgeTTS: return "微软 Edge 神经语音"
        case .openAICompat: return "AI 语音接口"
        case .customHTTP: return "自定义音频接口"
        }
    }

    private func engineSubtitle(for kind: TTSEngineKind) -> String {
        switch kind {
        case .system: return "完全离线 · 零流量"
        case .edgeTTS: return "免费免 Key · \(config.edgeVoices.count) 精选音色"
        case .openAICompat: return "OpenAI / 硅基流动 / CosyVoice"
        case .customHTTP: return "兼容 Legado httpTTS 模板"
        }
    }

    private func engineSummary(for kind: TTSEngineKind) -> String {
        switch kind {
        case .system:
            let name = player.selectedSystemVoiceName
            return name == "系统默认中文" ? "默认中文" : name
        case .edgeTTS:
            if let preset = config.edgeVoices.first(where: { $0.id == config.edgeVoiceID }) {
                return preset.displayName
            }
            return "默认"
        case .openAICompat:
            if config.openAIAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "未配置"
            }
            let tail = config.openAIVoice.components(separatedBy: ":").last ?? config.openAIVoice
            let clean = tail.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? "已配置" : clean
        case .customHTTP:
            let count = config.savedCustomHTTPProfiles.count
            if count > 0 {
                return "已存 \(count) 个"
            }
            return config.customHTTP.urlTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "未配置"
                : "1 个草稿"
        }
    }

    // MARK: - Grouped Quick Tools

    private var quickToolsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("快捷工具")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)
                .padding(.leading, 6)

            VStack(spacing: 0) {
                Toggle(isOn: Binding(
                    get: { config.dualVoiceEnabled },
                    set: { config.dualVoiceEnabled = $0 }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("双声线广播剧")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.settingsTitleColor)
                        Text("旁白与引号对话自动分音色")
                            .font(.caption)
                            .foregroundStyle(palette.settingsSubtitleColor)
                    }
                }
                .tint(palette.accent)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                Divider().opacity(0.28).padding(.leading, 14)

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("边听边预加载段数")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.settingsTitleColor)
                        Text("提前在后台合成后续段落，减少网络卡顿")
                            .font(.caption)
                            .foregroundStyle(palette.settingsSubtitleColor)
                    }
                    Spacer(minLength: 8)
                    Picker("边听边预加载段数", selection: Binding(
                        get: { player.prefetchLookaheadCount },
                        set: { player.prefetchLookaheadCount = $0 }
                    )) {
                        ForEach([2, 4, 6, 8, 12], id: \.self) { count in
                            Text("提前 \(count) 段").tag(count)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(palette.accent)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)

                Divider().opacity(0.28).padding(.leading, 14)

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("离线批量预合成章数")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.settingsTitleColor)
                        Text("在剧场/离线缓存页一键预合成连续多章音频")
                            .font(.caption)
                            .foregroundStyle(palette.settingsSubtitleColor)
                    }
                    Spacer(minLength: 8)
                    Picker("离线批量预合成章数", selection: Binding(
                        get: { player.offlinePreloadChapterCount },
                        set: { player.offlinePreloadChapterCount = $0 }
                    )) {
                        Text("1 章").tag(1)
                        Text("3 章").tag(3)
                        Text("5 章").tag(5)
                        Text("10 章").tag(10)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(palette.accent)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)

                Divider().opacity(0.28).padding(.leading, 14)

                Button {
                    showLegadoImportSheet = true
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("一键导入 Legado httpTTS 接口")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.settingsTitleColor)
                            Text("粘贴 JSON 或从文件批量导入，不覆盖已有接口")
                                .font(.caption)
                                .foregroundStyle(palette.settingsSubtitleColor)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.settingsSubtitleColor.opacity(0.7))
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 58)
                    .contentShape(Rectangle())
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.99))
            }
            .porcelainBentoCard(palette, glaze: .twilightIndigo)
        }
    }

    private func runActiveEnginePreview() {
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
}

// MARK: - Level 2: Dedicated Per-Engine Configuration Subpage

struct TTSEngineDetailSubpage: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) var themeManager
    @Environment(TTSPlayer.self) var player

    let engine: TTSEngineKind

    @State var isTesting = false
    @State var testStatusMessage: String?
    @State var testSucceeded = false
    @State var isLoadingEdgeVoices = false
    @State var edgeLoadMessage: String?
    @State var showLegadoImportSheet = false
    @State var showCustomEditorSheet = false
    @State var customSaveFeedback: String?

    var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var config: TTSEngineConfigStore {
        player.engineConfig
    }

    func activateThisEngine() {
        if config.activeEngine != engine {
            config.activeEngine = engine
        }
        player.applyEngineSettingsChange()
    }

    var body: some View {
        AnyView(
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    AnyView(engineActionHeaderCard)

                    switch engine {
                    case .system:
                        AnyView(systemVoiceSection)
                        AnyView(dualVoiceSection)
                    case .edgeTTS:
                        AnyView(edgeTTSSection)
                        AnyView(dualVoiceSection)
                    case .openAICompat:
                        AnyView(openAICompatSection)
                        AnyView(dualVoiceSection)
                    case .customHTTP:
                        AnyView(customHTTPSection)
                    }
                }
                .adaptiveCenteredContent(maxWidth: 820)
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 34)
            }
            .groupedStudyCanvas(palette)
            .navigationTitle(engine.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .onSubmit { config.flushCredentials() }
            .onDisappear { config.flushCredentials() }
            .sheet(isPresented: $showLegadoImportSheet) {
                LegadoHttpTTSImportSheet(palette: palette)
            }
            .sheet(isPresented: $showCustomEditorSheet) {
                CustomHTTPEndpointEditorSheet(
                    palette: palette,
                    onSaved: { message in
                        customSaveFeedback = message
                        activateThisEngine()
                    }
                )
            }
        )
    }

    private var engineActionHeaderCard: some View {
        let isActive = (config.activeEngine == engine)

        return VStack(alignment: .leading, spacing: 12) {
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
                        Text(isTesting ? "合成试听中..." : "试听此引擎")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 15)
                    .frame(minHeight: 38)
                    .background(palette.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isTesting)

                Spacer(minLength: 6)

                if isActive {
                    Label("当前使用中", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 11)
                        .frame(minHeight: 34)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                } else {
                    Button {
                        withAnimation(AppMotion.snappy) {
                            activateThisEngine()
                        }
                    } label: {
                        Text("设为当前引擎")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 34)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            if let msg = testStatusMessage {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: testSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(testSucceeded ? palette.accent : palette.destructiveInk)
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

            if engine != .system {
                Divider().opacity(0.28)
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
        .groupedStudyCard(palette)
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
                    activateThisEngine()
                }

                ForEach(player.availableVoices) { voice in
                    Divider().opacity(0.28).padding(.leading, 14)
                    systemVoiceRow(
                        title: voice.name,
                        subtitle: voice.language,
                        badge: voice.qualityLabel,
                        isSelected: player.selectedVoiceIdentifier == voice.id
                    ) {
                        player.selectedVoiceIdentifier = voice.id
                        activateThisEngine()
                    }
                }
            }
            .groupedStudyCard(palette)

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
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.inkSecondary)
            .padding(.horizontal, 6)
    }

    func labeledField(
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

    func runEnginePreview() {
        isTesting = true
        testStatusMessage = nil
        let targetEngine = engine
        Task {
            do {
                let msg = try await player.previewActiveEngine(engineOverride: targetEngine)
                testSucceeded = true
                testStatusMessage = msg
            } catch {
                testSucceeded = false
                testStatusMessage = error.localizedDescription
            }
            isTesting = false
        }
    }

    func refreshOnlineEdgeVoices() {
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
