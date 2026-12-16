import SwiftUI

extension TTSEngineConfigView {
    // MARK: - 4. Custom HTTP Audio API (Legado httpTTS Compatible, Multi-Profile)

    var customHTTPSection: some View {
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
                                    activateDisplayedEngine(.customHTTP)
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
                            activateDisplayedEngine(.customHTTP)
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
}
