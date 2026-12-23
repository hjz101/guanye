import SwiftUI
import UniformTypeIdentifiers

extension TTSEngineDetailSubpage {
    // MARK: - 4. Custom HTTP Audio API (Level 2 Clean List + Modal Endpoint Editor)

    var customHTTPSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let fb = customSaveFeedback {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.caption)
                        .foregroundStyle(palette.accent)
                    Text(fb)
                        .font(.caption)
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    Button {
                        customSaveFeedback = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .groupedStudyCard(palette)
            }

            // Saved Custom Profiles Header + Actions
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    sectionTitle("已保存接口（\(config.savedCustomHTTPProfiles.count)）")
                    Spacer()
                    Button {
                        config.createNewCustomHTTPDraft()
                        showCustomEditorSheet = true
                    } label: {
                        Label("新建", systemImage: "plus")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 32)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        showLegadoImportSheet = true
                    } label: {
                        Label("导入", systemImage: "square.and.arrow.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 32)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if config.savedCustomHTTPProfiles.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Image(systemName: "waveform.badge.plus")
                                .font(.title3)
                                .foregroundStyle(palette.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("尚未保存自定义音频接口")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                Text("支持新建自定义 HTTP/POST 音频接口，或直接批量导入 Legado httpTTS JSON。")
                                    .font(.caption)
                                    .foregroundStyle(palette.inkSecondary)
                            }
                        }

                        HStack(spacing: 10) {
                            Button {
                                config.createNewCustomHTTPDraft()
                                showCustomEditorSheet = true
                            } label: {
                                Label("新建自定义接口", systemImage: "plus")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.primaryButtonFg)
                                    .frame(maxWidth: .infinity, minHeight: 38)
                                    .background(palette.accent, in: Capsule())
                            }
                            .buttonStyle(.plain)

                            Button {
                                showLegadoImportSheet = true
                            } label: {
                                Label("导入 Legado JSON", systemImage: "square.and.arrow.down")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .frame(maxWidth: .infinity, minHeight: 38)
                                    .background(palette.accent.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(14)
                    .groupedStudyCard(palette)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(config.savedCustomHTTPProfiles.enumerated()), id: \.element.id) { idx, profile in
                            if idx > 0 {
                                Divider().opacity(0.28).padding(.leading, 14)
                            }
                            savedCustomProfileRow(profile)
                        }
                    }
                    .groupedStudyCard(palette)
                }
            }

            // Secondary row: Edit active endpoint template / parameters in focused modal sheet
            VStack(spacing: 0) {
                Button {
                    showCustomEditorSheet = true
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("编辑当前接口参数与模板")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.settingsTitleColor)
                            Text("URL / 请求头 / POST Body JSON / 响应解析")
                                .font(.caption)
                                .foregroundStyle(palette.settingsSubtitleColor)
                        }
                        Spacer(minLength: 6)
                        if config.hasUnsavedCustomHTTPChanges {
                            Text("未保存")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(palette.accent.opacity(0.12), in: Capsule())
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.settingsSubtitleColor.opacity(0.7))
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 56)
                    .contentShape(Rectangle())
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.99))

                if config.customHTTP.hasLoginConfig {
                    Divider().opacity(0.28).padding(.leading, 14)
                    NavigationLink {
                        BookSourceLoginView(source: config.customHTTP.asLegadoBookSource())
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "person.badge.key.fill")
                                .font(.subheadline)
                                .foregroundStyle(palette.accent)
                            Text("打开当前接口的配置 / 音色面板")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.accent)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(palette.accent.opacity(0.8))
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .groupedStudyCard(palette)
        }
    }

    private func savedCustomProfileRow(_ profile: CustomHTTPTTSConfig) -> some View {
        let isSelected = (config.selectedCustomHTTPProfileID == profile.id)
        return HStack(spacing: 8) {
            Button {
                withAnimation(AppMotion.snappy) {
                    config.selectCustomHTTPProfile(profile)
                    customSaveFeedback = nil
                    testStatusMessage = nil
                }
                activateThisEngine()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 19, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? palette.accent : palette.inkMuted.opacity(0.75))

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(profile.name)
                                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                .foregroundStyle(palette.inkPrimary)
                                .lineLimit(1)

                            Text(profile.isQingYueHTMLScript ? "轻悦JS" : (profile.isLegadoJSScript ? "JS" : profile.method.uppercased()))
                                .font(.system(size: 9.5, weight: .semibold).monospaced())
                                .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(
                                    isSelected ? palette.accent.opacity(0.12) : palette.cardElevated,
                                    in: Capsule()
                                )
                        }
                        Text(profile.isQingYueHTMLScript ? "轻悦时光 HTML/JS 语音引擎" : (profile.isLegadoJSScript ? "Legado JS 动态语音引擎" : profile.urlTemplate))
                            .font(.caption2.monospaced())
                            .foregroundStyle(palette.inkMuted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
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
                        .frame(width: 30, height: 30)
                        .background(palette.accent.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("配置接口 \(profile.name)")
            }

            Button {
                config.selectCustomHTTPProfile(profile)
                showCustomEditorSheet = true
            } label: {
                Image(systemName: "pencil")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                    .frame(width: 30, height: 30)
                    .background(palette.cardElevated, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("编辑接口 \(profile.name)")

            Button {
                QingYueTTSRuntimePool.shared.invalidate(sourceKey: profile.effectiveSourceKey)
                withAnimation(AppMotion.snappy) {
                    config.deleteCustomHTTPProfile(id: profile.id)
                    customSaveFeedback = nil
                }
                if config.activeEngine == .customHTTP {
                    player.applyEngineSettingsChange()
                }
            } label: {
                Image(systemName: "trash")
                    .font(.caption)
                    .foregroundStyle(palette.destructiveInk)
                    .frame(width: 30, height: 30)
                    .background(palette.cardElevated, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除接口 \(profile.name)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(minHeight: 58)
    }
}

// MARK: - Dedicated Modal Sheet: Custom HTTP Endpoint & JSON Template Editor

struct CustomHTTPEndpointEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(TTSPlayer.self) private var player

    let palette: AppSkinPalette
    let onSaved: (String) -> Void

    @State private var feedback: String?
    @State private var feedbackIsError = false

    private var config: TTSEngineConfigStore { player.engineConfig }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let feedback {
                        HStack(spacing: 6) {
                            Image(systemName: feedbackIsError ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                                .font(.caption)
                                .foregroundStyle(feedbackIsError ? palette.destructiveInk : palette.accent)
                            Text(feedback)
                                .font(.caption)
                                .foregroundStyle(palette.inkPrimary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .groupedStudyCard(palette)
                    }

                    VStack(spacing: 12) {
                        editorField("接口名称", placeholder: "例如：本地 GPT-SoVITS / 豆包代理", text: Binding(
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
                            editorField("URL 模板", placeholder: "https://example.com/tts?text={{speakText}}&speed={{speakSpeed}}", text: Binding(
                                get: { config.customHTTP.urlTemplate },
                                set: { config.customHTTP.urlTemplate = $0 }
                            ), isMonospaced: true)
                        }

                        editorField("默认音色变量 {{voice}}", placeholder: "zh-CN-XiaoxiaoNeural / default", text: Binding(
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
                            .frame(height: 64)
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
                                .frame(height: 78)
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
                            editorField("JSON 音频字段路径（留空自动探测）", placeholder: "例如：data.audio_url 或 audio", text: Binding(
                                get: { config.customHTTP.jsonFieldPath },
                                set: { config.customHTTP.jsonFieldPath = $0 }
                            ), isMonospaced: true)
                        }

                        if config.selectedCustomHTTPProfile != nil {
                            Divider().opacity(0.28)
                            Button {
                                if let created = config.saveCurrentCustomHTTPAsNewProfile() {
                                    onSaved("已另存为「\(created.name)」")
                                    dismiss()
                                } else {
                                    feedbackIsError = true
                                    feedback = "请先填写 URL 模板后再另存"
                                }
                            } label: {
                                Text("另存为新接口")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .frame(maxWidth: .infinity, minHeight: 40)
                                    .background(palette.accent.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(14)
                    .groupedStudyCard(palette)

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
                .padding(18)
            }
            .groupedStudyCanvas(palette)
            .navigationTitle(config.selectedCustomHTTPProfile == nil ? "新建自定义接口" : "编辑接口参数")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if let res = config.saveCurrentCustomHTTPProfile() {
                            onSaved(res.isNew ? "已保存新接口「\(res.profile.name)」" : "已更新接口「\(res.profile.name)」")
                            dismiss()
                        } else {
                            feedbackIsError = true
                            feedback = "请先填写 URL 模板后再保存"
                        }
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(palette.accent)
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func editorField(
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
}

// MARK: - Dedicated Modal Sheet: Legado httpTTS One-Tap Import

struct LegadoHttpTTSImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(TTSPlayer.self) private var player

    let palette: AppSkinPalette

    @State private var rawJSON = ""
    @State private var feedback: String?
    @State private var isError = false
    @State private var isImporting = false

    private var config: TTSEngineConfigStore { player.engineConfig }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("支持 Legado httpTTS 与轻悦时光 HTML TTS 音源（单条或数组批量导入，不覆盖已有配置）；选择文件会自动解析保存。")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)

                    HStack(spacing: 10) {
                        Button {
                            importFromFile()
                        } label: {
                            Label("从文件导入", systemImage: "doc")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(palette.cardElevated, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(isImporting)

                        Button {
                            parseAndSavePastedJSON()
                        } label: {
                            HStack(spacing: 6) {
                                if isImporting {
                                    ProgressView()
                                        .tint(palette.primaryButtonFg)
                                        .scaleEffect(0.8)
                                }
                                Text(isImporting ? "解析中..." : "解析并保存")
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(palette.accent, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(isImporting || rawJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .opacity(isImporting || rawJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.55 : 1)
                    }

                    if let feedback {
                        HStack(spacing: 6) {
                            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(isError ? palette.destructiveInk : palette.accent)
                            Text(feedback)
                                .font(.caption)
                                .foregroundStyle(palette.inkPrimary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .groupedStudyCard(palette)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("粘贴 JSON（可选）")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.inkSecondary)
                            Spacer()
                            if !rawJSON.isEmpty {
                                Button("清空") {
                                    rawJSON = ""
                                }
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.accent)
                                .buttonStyle(.plain)
                            }
                        }

                        TextEditor(text: $rawJSON)
                            .font(.caption.monospaced())
                            .frame(height: 180)
                            .scrollContentBackground(.hidden)
                            .padding(10)
                            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(palette.cardBorder, lineWidth: 0.8)
                            )
                    }
                }
                .padding(18)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scrollDismissesKeyboard(.interactively)
            .groupedStudyCanvas(palette)
            .navigationTitle("导入第三方 TTS 音源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(palette.groupedCanvas)
    }

    private func parseAndSavePastedJSON() {
        let snapshot = rawJSON
        guard !snapshot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !isImporting else { return }
        isImporting = true
        Task {
            let parsed = await Task.detached(priority: .userInitiated) {
                CustomHTTPTTSConfig.parseLegadoHttpTTSList(snapshot)
            }.value
            isImporting = false
            let imported = config.importParsedLegadoHttpTTSProfiles(parsed)
            if imported.isEmpty {
                isError = true
                feedback = "JSON 格式无效或缺少 url 字段"
            } else {
                isError = false
                feedback = imported.count == 1
                    ? "已保存接口「\(imported[0].name)」"
                    : "已批量保存 \(imported.count) 个自定义音频接口"
                if config.activeEngine == .customHTTP {
                    player.applyEngineSettingsChange()
                }
            }
        }
    }

    private func importFromFile() {
        SystemFilePicker.present(contentTypes: [.json, .plainText, .data], allowsMultipleSelection: true) { urls in
            guard !urls.isEmpty else { return }
            isImporting = true
            feedback = nil
            Task {
                // Read and parse off MainActor; never dump huge JSON files into TextEditor (prevents UI freeze).
                let parsed: [CustomHTTPTTSConfig] = await Task.detached(priority: .userInitiated) {
                    var collected: [CustomHTTPTTSConfig] = []
                    for url in urls {
                        let accessed = url.startAccessingSecurityScopedResource()
                        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                        guard let rawData = try? Data(contentsOf: url) else { continue }
                        let normalized = AppFileImport.normalizedJSONData(from: rawData)
                        guard let text = String(data: normalized, encoding: .utf8)
                                ?? String(data: rawData, encoding: .utf8) else { continue }
                        collected.append(contentsOf: CustomHTTPTTSConfig.parseLegadoHttpTTSList(text))
                    }
                    return collected
                }.value

                isImporting = false
                let imported = config.importParsedLegadoHttpTTSProfiles(parsed)
                if imported.isEmpty {
                    isError = true
                    feedback = "所选文件内未发现有效的 httpTTS 配置"
                } else {
                    isError = false
                    feedback = "已从 \(urls.count) 个文件导入并保存 \(imported.count) 个接口"
                    if config.activeEngine == .customHTTP {
                        player.applyEngineSettingsChange()
                    }
                }
            }
        }
    }
}
