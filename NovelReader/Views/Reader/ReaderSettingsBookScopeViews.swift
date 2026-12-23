import AVFoundation
import SwiftUI

/// Compact iOS 27 Liquid Glass capsule toggle shown inside Reader Settings for an active book,
/// switching between global defaults and a dedicated per-book layout/speech profile.
struct ReaderBookProfileScopeStrip: View {
    @Environment(ReaderSettingsStore.self) private var settings

    let bookID: UUID
    let palette: AppSkinPalette
    let onProfileChanged: () -> Void

    private var isPerBook: Bool {
        settings.hasBookProfile(for: bookID)
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isPerBook ? "book.closed.fill" : "globe")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(isPerBook ? palette.accent : palette.inkSecondary)

            Text(isPerBook ? "本书独立版式与朗读" : "全局通用版式")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
                .lineLimit(1)

            Spacer(minLength: 6)

            Button {
                withAnimation(AppMotion.snappy) {
                    settings.activateBookScope(bookID)
                    settings.setBookProfileEnabled(!isPerBook, for: bookID)
                    onProfileChanged()
                }
            } label: {
                Text(isPerBook ? "恢复全局" : "仅作用于本书")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isPerBook ? palette.primaryButtonFg : palette.accent)
                    .padding(.horizontal, 11)
                    .frame(minHeight: 30)
                    .background(
                        isPerBook ? palette.accent : palette.accent.opacity(0.13),
                        in: Capsule()
                    )
            }
            .buttonStyle(.plain)
            .frame(minHeight: 44)
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .liquidGlassSurface(palette, in: Capsule())
    }
}

/// Secondary preferences card in `ergonomicsSubpage` exposing per-book purification rules
/// and per-book TTS narration voice overrides when per-book profile is active.
struct ReaderBookProfileOverridesCard: View {
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(TTSPlayer.self) private var ttsPlayer

    let bookID: UUID
    let palette: AppSkinPalette
    let onProfileChanged: () -> Void
    let onPurificationRulesChanged: () -> Void

    private var profile: BookReadingProfile? {
        settings.bookProfile(for: bookID)
    }

    private var activeEngine: TTSEngineKind {
        ttsPlayer.engineConfig.activeEngine
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("单书独立配置", systemImage: "book.wrench.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Toggle("", isOn: Binding(
                    get: { settings.hasBookProfile(for: bookID) },
                    set: { enabled in
                        settings.activateBookScope(bookID)
                        settings.setBookProfileEnabled(enabled, for: bookID)
                        onProfileChanged()
                        onPurificationRulesChanged()
                    }
                ))
                .labelsHidden()
                .tint(palette.accent)
            }

            Text(profile != nil
                 ? "当前字体、字号、页边距、翻页方式与繁简仅对本书生效，不影响其他书籍。"
                 : "开启后可为本书单独保存字体版式、净化规则开关与朗读音色。")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)

            if let currentProfile = profile {
                Divider().opacity(0.35)

                Toggle("本书启用正文净化替换规则", isOn: Binding(
                    get: { currentProfile.replaceRulesEnabled },
                    set: { newValue in
                        settings.updateBookProfile(for: bookID) { $0.replaceRulesEnabled = newValue }
                        onPurificationRulesChanged()
                    }
                ))
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
                .tint(palette.accent)

                if activeEngine != .customHTTP || !ttsPlayer.engineConfig.savedCustomHTTPProfiles.isEmpty {
                    Divider().opacity(0.35)
                    voicePickerRow(profile: currentProfile)
                }

                Divider().opacity(0.35)
                ambientPickerRow(profile: currentProfile)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    @ViewBuilder
    private func voicePickerRow(profile: BookReadingProfile) -> some View {
        HStack {
            Text("本书专属朗读音色")
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
            Spacer(minLength: 8)
            Menu {
                Button {
                    setVoiceOverride(nil)
                } label: {
                    HStack {
                        Text("跟随全局默认音色")
                        if currentVoiceLabel(for: profile) == "跟随全局" {
                            Image(systemName: "checkmark")
                        }
                    }
                }
                Divider()
                voiceMenuItems(profile: profile)
            } label: {
                HStack(spacing: 4) {
                    Text(currentVoiceLabel(for: profile))
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(palette.accent)
                .padding(.horizontal, 10)
                .frame(minHeight: 34)
                .background(palette.accent.opacity(0.12), in: Capsule())
            }
            .frame(minHeight: 44)
        }
    }

    @ViewBuilder
    private func voiceMenuItems(profile: BookReadingProfile) -> some View {
        switch activeEngine {
        case .edgeTTS:
            ForEach(EdgeVoicePreset.builtInChinese) { preset in
                Button {
                    setVoiceOverride(preset.id)
                } label: {
                    HStack {
                        Text("\(preset.displayName) · \(preset.styleNote)")
                        if profile.ttsEdgeVoiceID == preset.id {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        case .openAICompat:
            let voices = OpenAITTSPreset.presets.first?.suggestedVoices ?? ["nova", "alloy", "echo", "onyx", "shimmer"]
            ForEach(voices, id: \.self) { voice in
                Button {
                    setVoiceOverride(voice)
                } label: {
                    HStack {
                        Text(voice)
                        if profile.ttsOpenAIVoice == voice {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        case .system:
            let sysVoices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("zh") }
            ForEach(sysVoices, id: \.identifier) { voice in
                Button {
                    setVoiceOverride(voice.identifier)
                } label: {
                    HStack {
                        Text("\(voice.name) (\(voice.language))")
                        if profile.ttsSystemVoiceID == voice.identifier {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        case .customHTTP:
            ForEach(ttsPlayer.engineConfig.savedCustomHTTPProfiles) { item in
                Button {
                    setVoiceOverride(item.id.uuidString)
                } label: {
                    HStack {
                        Text(item.name)
                        if profile.ttsCustomHTTPProfileID == item.id.uuidString {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func ambientPickerRow(profile: BookReadingProfile) -> some View {
        let currentLabel = profile.preferredAmbientSoundID
            .flatMap { id in AmbientSoundItem.builtInItems.first(where: { $0.id == id })?.name }
            ?? "跟随全局"
        HStack {
            Text("本书专属白噪音")
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
            Spacer(minLength: 8)
            Menu {
                Button {
                    settings.updateBookProfile(for: bookID) { $0.preferredAmbientSoundID = nil }
                } label: {
                    HStack {
                        Text("跟随全局白噪音")
                        if profile.preferredAmbientSoundID == nil {
                            Image(systemName: "checkmark")
                        }
                    }
                }
                Divider()
                ForEach(AmbientSoundItem.builtInItems) { item in
                    Button {
                        settings.updateBookProfile(for: bookID) { $0.preferredAmbientSoundID = item.id }
                        AmbientSoundPlayer.shared.selectSound(item)
                    } label: {
                        HStack {
                            Text(item.name)
                            if profile.preferredAmbientSoundID == item.id {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(currentLabel)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(palette.accent)
                .padding(.horizontal, 10)
                .frame(minHeight: 34)
                .background(palette.accent.opacity(0.12), in: Capsule())
            }
            .frame(minHeight: 44)
        }
    }

    private func currentVoiceLabel(for profile: BookReadingProfile) -> String {
        switch activeEngine {
        case .edgeTTS:
            guard let id = profile.ttsEdgeVoiceID, !id.isEmpty else { return "跟随全局" }
            return EdgeVoicePreset.builtInChinese.first(where: { $0.id == id })?.displayName ?? id
        case .openAICompat:
            guard let voice = profile.ttsOpenAIVoice, !voice.isEmpty else { return "跟随全局" }
            return voice
        case .system:
            guard let id = profile.ttsSystemVoiceID, !id.isEmpty else { return "跟随全局" }
            return AVSpeechSynthesisVoice(identifier: id)?.name ?? "专属系统音色"
        case .customHTTP:
            guard let id = profile.ttsCustomHTTPProfileID, !id.isEmpty else { return "跟随全局" }
            return ttsPlayer.engineConfig.savedCustomHTTPProfiles.first(where: { $0.id.uuidString == id })?.name ?? "专属语音"
        }
    }

    private func setVoiceOverride(_ value: String?) {
        settings.updateBookProfile(for: bookID) { draft in
            switch activeEngine {
            case .edgeTTS: draft.ttsEdgeVoiceID = value
            case .openAICompat: draft.ttsOpenAIVoice = value
            case .system: draft.ttsSystemVoiceID = value
            case .customHTTP: draft.ttsCustomHTTPProfileID = value
            }
        }
        if ttsPlayer.isActive && ttsPlayer.activeBook?.id == bookID && ttsPlayer.isPlaying && !ttsPlayer.isAudioStreamMode {
            ttsPlayer.speakParagraph(at: ttsPlayer.currentParagraphIndex)
        }
    }
}
