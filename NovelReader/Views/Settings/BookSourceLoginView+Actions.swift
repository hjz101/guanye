import SwiftUI

extension BookSourceLoginView {
    // MARK: - Collapsible Source Variable (Cookie / Custom Override)

    var sourceVariableCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showSourceVariableEditor.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)
                    Text("源变量（Cookie / 自定义参数）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)
                    Spacer()
                    if !sourceVariableText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("已填")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                    }
                    Image(systemName: showSourceVariableEditor ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showSourceVariableEditor {
                Divider().opacity(0.32).padding(.horizontal, 14)

                VStack(alignment: .leading, spacing: 10) {
                    TextEditor(text: $sourceVariableText)
                        .font(.caption2.monospaced())
                        .frame(height: 84)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    HStack {
                        Spacer()
                        Button("保存源变量") {
                            LegadoRuntimeStore.shared.setSourceVariable(sourceVariableText, sourceKey: source.bookSourceUrl)
                            lastActionFailed = false
                            lastActionOutput = "源变量已保存"
                            DiscoverExploreCache.shared.invalidate(sourceURL: source.bookSourceUrl)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(palette.primaryButtonBg, in: Capsule())
                        .buttonStyle(.plain)
                    }
                }
                .padding(14)
            }
        }
        .studyCard(palette, cornerRadius: 16)
    }

    // MARK: - Collapsible Run Logs

    var logsDisclosureCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showLogs.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "terminal")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                        Text("运行日志（\(uiBridge.recentLogs.count)）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkSecondary)
                        Image(systemName: showLogs ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                .buttonStyle(.plain)

                Spacer()

                Button("清空") {
                    uiBridge.clearLogs()
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.accent)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            if showLogs {
                Divider().opacity(0.32).padding(.horizontal, 14)
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(uiBridge.recentLogs.suffix(12).enumerated()), id: \.offset) { _, log in
                        Text(log)
                            .font(.caption2.monospaced())
                            .foregroundStyle(palette.inkMuted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(14)
            }
        }
        .studyCard(palette, cornerRadius: 16)
    }

    func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.bookSerif(size: 15.5, weight: .semibold))
            .foregroundStyle(palette.inkSecondary)
            .padding(.horizontal, 4)
    }

    // MARK: - Form State & JS Execution

    static func isOptionalAdvancedField(_ item: LegadoLoginUIItem) -> Bool {
        let n = item.name
        return n.contains("可不填")
            || n.contains("自定义")
            || n.contains("手动填写")
            || n.contains("颜色")
    }

    static func isPrimaryAuthButton(_ item: LegadoLoginUIItem) -> Bool {
        let n = item.name
        return n.contains("登录") || n.contains("登陆") || n.contains("切换服务器")
    }

    func binding(for key: String) -> Binding<String> {
        Binding(
            get: { formValues[key] ?? "" },
            set: { formValues[key] = $0 }
        )
    }

    func initializeLoginUI() async {
        sourceVariableText = LegadoRuntimeStore.shared.getSourceVariable(sourceKey: source.bookSourceUrl)

        // Seed immediately with static JSON if available to avoid flicker
        let staticItems = source.parsedLoginUI
        if !staticItems.isEmpty {
            uiItems = staticItems
            loadSavedFormValues(for: staticItems)
        } else {
            isLoadingUI = true
        }

        let provider = LegadoProvider(source: source)
        let resolved = await provider.resolveLoginUI()
        guard !Task.isCancelled else { return }
        uiItems = resolved
        isLoadingUI = false
        loadSavedFormValues(for: resolved)

        var resolvedSelects: [String: String] = [:]
        for item in resolved where item.isSelect {
            resolvedSelects[item.name] = await provider.resolveLoginUISelectValue(for: item)
            guard !Task.isCancelled else { return }
        }
        selectValues = resolvedSelects
        sourceVariableText = LegadoRuntimeStore.shared.getSourceVariable(sourceKey: source.bookSourceUrl)
    }

    func loadSavedFormValues(for items: [LegadoLoginUIItem]) {
        let saved = LegadoRuntimeStore.shared.getLoginInfoMap(sourceKey: source.bookSourceUrl)
        credentialState = LegadoRuntimeStore.shared.credentialState(sourceKey: source.bookSourceUrl)
        var merged = saved
        for item in items where item.type == "text" || item.type == "password" {
            if merged[item.name] == nil || merged[item.name]?.isEmpty == true {
                merged[item.name] = item.defaultValue ?? ""
            }
        }
        formValues = merged
    }

    /// Merges editable UI fields into persisted loginInfo without clobbering script-managed keys (e.g. `密钥` / tokens).
    static func mergedLoginInfoForPersist(
        existing: [String: String],
        formValues: [String: String],
        uiItems: [LegadoLoginUIItem]
    ) -> [String: String] {
        let editableKeys = Set(
            uiItems
                .filter { $0.type == "text" || $0.type == "password" || $0.isSelect }
                .map(\.name)
        )
        var merged = existing
        let keysToWrite = editableKeys.isEmpty ? Set(formValues.keys) : editableKeys
        for key in keysToWrite {
            if let value = formValues[key] {
                merged[key] = value
            }
        }
        return merged
    }

    private func persistFormValues() -> Bool {
        let existing = LegadoRuntimeStore.shared.getLoginInfoMap(sourceKey: source.bookSourceUrl)
        let merged = Self.mergedLoginInfoForPersist(existing: existing, formValues: formValues, uiItems: uiItems)
        guard let data = try? JSONSerialization.data(withJSONObject: merged),
              let json = String(data: data, encoding: .utf8) else { return false }
        let result = LegadoRuntimeStore.shared.putLoginInfo(json, sourceKey: source.bookSourceUrl)
        credentialState = LegadoRuntimeStore.shared.credentialState(sourceKey: source.bookSourceUrl)
        if case .failure(let error) = result {
            lastActionFailed = true
            lastActionOutput = error.localizedDescription
            return false
        }
        formValues = merged
        return true
    }

    private func refreshPersistedStateAfterAction() {
        loadSavedFormValues(for: uiItems)
        sourceVariableText = LegadoRuntimeStore.shared.getSourceVariable(sourceKey: source.bookSourceUrl)
    }

    func applySelectOption(item: LegadoLoginUIItem, value: String) async {
        selectValues[item.name] = value
        formValues[item.name] = value
        isRunningAction = true
        activeActionLabel = item.name
        lastActionOutput = nil
        lastActionFailed = false
        defer {
            isRunningAction = false
            activeActionLabel = nil
            DiscoverExploreCache.shared.invalidate(sourceURL: source.bookSourceUrl)
        }

        let provider = LegadoProvider(source: source)
        do {
            let msg = try await provider.applyLoginUISelectChange(
                item: item,
                selectedValue: value,
                formValues: formValues
            )
            lastActionOutput = msg
        } catch {
            lastActionFailed = true
            lastActionOutput = "切换「\(item.name)」失败：\(error.localizedDescription)"
        }
        refreshPersistedStateAfterAction()
    }

    func triggerButtonAction(_ item: LegadoLoginUIItem) {
        guard let action = item.action, !action.isEmpty else { return }
        let cleanName = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        Task { await runAction(action, label: cleanName) }
    }

    func saveFormAndRunLogin() async {
        isRunningAction = true
        activeActionLabel = "保存配置"
        lastActionOutput = nil
        lastActionFailed = false
        defer {
            isRunningAction = false
            activeActionLabel = nil
            DiscoverExploreCache.shared.invalidate(sourceURL: source.bookSourceUrl)
        }

        guard persistFormValues() else { return }

        if let loginUrl = source.loginUrl, loginUrl.contains("function login(") {
            let provider = LegadoProvider(source: source)
            do {
                let output = try await provider.executeLoginAction(action: "login()", formValues: formValues)
                lastActionOutput = output.isEmpty ? "配置已保存" : output
            } catch {
                lastActionFailed = true
                lastActionOutput = "配置已保存（login() 提示：\(error.localizedDescription)）"
            }
            refreshPersistedStateAfterAction()
        } else {
            lastActionOutput = "配置已保存"
        }
    }

    private func runAction(_ action: String, label: String) async {
        isRunningAction = true
        activeActionLabel = label
        lastActionOutput = nil
        lastActionFailed = false
        defer {
            isRunningAction = false
            activeActionLabel = nil
            DiscoverExploreCache.shared.invalidate(sourceURL: source.bookSourceUrl)
            ttsPlayer.applyEngineSettingsChange()
        }

        guard persistFormValues() else { return }

        let provider = LegadoProvider(source: source)
        do {
            let output = try await provider.executeLoginAction(action: action, formValues: formValues)
            let fallbackToast = uiBridge.toastMessage
            if !output.isEmpty {
                lastActionOutput = output
            } else if let toast = fallbackToast, !toast.isEmpty {
                lastActionOutput = toast
            } else {
                lastActionOutput = "「\(label)」执行完成"
            }
        } catch {
            lastActionFailed = true
            lastActionOutput = "「\(label)」执行失败：\(error.localizedDescription)"
        }
        refreshPersistedStateAfterAction()
        if case .failure(let error) = credentialState {
            lastActionFailed = true
            lastActionOutput = error.localizedDescription
        }
    }
}
