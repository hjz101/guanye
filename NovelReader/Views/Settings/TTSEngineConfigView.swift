import SwiftUI
import UniformTypeIdentifiers

/// Unified Voice Engine & Audio API configuration view used both:
/// - In-place as a sheet from `AudiobookPlayerView` ("音色 / 引擎")
/// - From `SettingsView` ("听书引擎与 AI 语音")
struct TTSEngineConfigView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(ThemeManager.self) var themeManager
    @Environment(TTSPlayer.self) var player

    var isSheet: Bool = false

    @State var browsingEngine: TTSEngineKind?
    @State var isTesting = false
    @State var testStatusMessage: String?
    @State private var testSucceeded = false
    @State var isLoadingEdgeVoices = false
    @State var edgeLoadMessage: String?
    @State var showLegadoImport = false
    @State var legadoImportText = ""
    @State var legadoImportFeedback: String?
    @State var customSaveFeedback: String?
    @State var customSaveIsError = false

    @Namespace private var engineNamespace

    var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var config: TTSEngineConfigStore {
        player.engineConfig
    }

    /// Separate browsing tab so inspecting System/Edge/AI/Custom never resets `config.activeEngine`.
    var displayedEngine: TTSEngineKind {
        browsingEngine ?? config.activeEngine
    }

    func activateDisplayedEngine(_ kind: TTSEngineKind) {
        if config.activeEngine != kind {
            config.activeEngine = kind
        }
        browsingEngine = kind
        player.applyEngineSettingsChange()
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

    private var contentScroll: AnyView {
        AnyView(
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    AnyView(enginePickerBar)
                    AnyView(testAndFallbackCard)

                    switch displayedEngine {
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
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 34)
            }
            .studyCanvas(palette)
            .navigationTitle("听书引擎与音色")
            .navigationBarTitleDisplayMode(.inline)
            .hidesMainDock()
            .onAppear {
                if browsingEngine == nil {
                    browsingEngine = config.activeEngine
                }
            }
            .onSubmit { config.flushCredentials() }
            .onDisappear { config.flushCredentials() }
        )
    }

    // MARK: - 4-Engine Segmented Selector

    private var enginePickerBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ForEach(TTSEngineKind.allCases) { kind in
                    let isSelected = (displayedEngine == kind)
                    let isActive = (config.activeEngine == kind)
                    Button {
                        if displayedEngine == .openAICompat && kind != .openAICompat {
                            config.flushCredentials()
                        }
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                            browsingEngine = kind
                            testStatusMessage = nil
                        }
                    } label: {
                        HStack(spacing: 4) {
                            if isActive {
                                Circle()
                                    .fill(palette.accent)
                                    .frame(width: 5.5, height: 5.5)
                            }
                            Text(kind.shortName)
                                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? palette.inkPrimary : palette.inkSecondary)
                        }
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

            Text("\(displayedEngine.displayName) · \(displayedEngine.tagline)")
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
                        Text(isTesting ? "合成试听中..." : (displayedEngine == config.activeEngine ? "试听当前音色" : "试听此引擎"))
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

                if displayedEngine != config.activeEngine {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            activateDisplayedEngine(displayedEngine)
                        }
                    } label: {
                        Text("设为当前引擎")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(player.selectedVoiceDisplayName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                }
            }

            if displayedEngine != config.activeEngine {
                Text("当前生效：\(player.selectedVoiceDisplayName)（切换标签预览不会重置正在使用的语音接口）")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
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

            if displayedEngine != .system {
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
                    activateDisplayedEngine(.system)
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
                        activateDisplayedEngine(.system)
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


    func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.bookSerif(size: 15.5, weight: .semibold))
            .foregroundStyle(palette.inkSecondary)
            .padding(.horizontal, 4)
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

    private func runEnginePreview() {
        isTesting = true
        testStatusMessage = nil
        let targetEngine = displayedEngine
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

    func importCustomHTTPFromFile() {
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
