import SwiftUI

extension TTSEngineConfigView {
    // MARK: - 2. Microsoft Edge TTS Neural Voices

    var edgeTTSSection: some View {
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
                        activateDisplayedEngine(.edgeTTS)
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

    var openAICompatSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("快捷接入模板")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(OpenAITTSPreset.presets) { preset in
                        let isActive = config.openAIBaseURL == preset.baseURL && config.openAIModel == preset.model
                        Button {
                            config.applyOpenAIPreset(preset)
                            if config.activeEngine == .openAICompat {
                                player.applyEngineSettingsChange()
                            }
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
                                    activateDisplayedEngine(.openAICompat)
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


    // MARK: - Dual Voice (旁白 / 对话)

    var dualVoiceSection: some View {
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
        switch displayedEngine {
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
        switch displayedEngine {
        case .system: return config.systemDialogueVoiceID
        case .edgeTTS: return config.edgeDialogueVoiceID
        case .openAICompat: return config.openAIDialogueVoice
        case .customHTTP: return ""
        }
    }

    private func setDialogueVoice(_ id: String) {
        switch displayedEngine {
        case .system: config.systemDialogueVoiceID = id
        case .edgeTTS: config.edgeDialogueVoiceID = id
        case .openAICompat: config.openAIDialogueVoice = id
        case .customHTTP: break
        }
    }

}
