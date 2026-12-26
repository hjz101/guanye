import SwiftData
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

    // MARK: - Collapsible High-Contrast Run Logs

    private var compactedRecentLogs: [(text: String, count: Int)] {
        var result: [(text: String, count: Int)] = []
        for entry in uiBridge.recentLogs.suffix(30) {
            if let lastIdx = result.indices.last, result[lastIdx].text == entry {
                result[lastIdx].count += 1
            } else {
                result.append((entry, 1))
            }
        }
        return Array(result.suffix(14))
    }

    var logsDisclosureCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showLogs.toggle()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "terminal")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.accent)
                        Text("运行日志")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Text("\(uiBridge.recentLogs.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                        Image(systemName: showLogs ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                Button("清空") {
                    uiBridge.clearLogs()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            if showLogs {
                Divider().opacity(0.3).padding(.horizontal, 16)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(compactedRecentLogs.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .top, spacing: 6) {
                            Text(item.text)
                                .font(.caption2.monospaced())
                                .foregroundStyle(palette.inkPrimary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if item.count > 1 {
                                Text("×\(item.count)")
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(palette.accent)
                            }
                        }
                    }
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(palette.cardElevated)
                )
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
        }
        .groupedStudyCard(palette)
    }

    func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.medium))
            .foregroundStyle(palette.inkMuted)
            .padding(.horizontal, 6)
    }

    // MARK: - Form State & JS Execution

    static func isQingYueReadOnlyInfoItem(_ item: LegadoLoginUIItem) -> Bool {
        guard item.type.lowercased() == "text" else { return false }
        let n = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if n.isEmpty { return true }
        if n.allSatisfy({ $0 == "─" || $0 == "-" || $0 == "—" }) { return true }
        if n.hasSuffix("。") { return true }
        let infoPrefixes = ["MiMo ·", "人物角色：", "语调：", "语速：", "语气：", "氛围：", "尾音：", "✅", "⚠️", "如需更换"]
        return infoPrefixes.contains { n.hasPrefix($0) }
    }

    static func isOptionalAdvancedField(_ item: LegadoLoginUIItem) -> Bool {
        let n = item.name
        return n.contains("可不填")
            || n.contains("自定义")
            || n.contains("手动填写")
            || n.contains("颜色")
    }

    static func isDestructiveButton(_ item: LegadoLoginUIItem) -> Bool {
        let n = item.name
        return n.contains("退出") || n.contains("清空") || n.contains("清除") || n.contains("注销") || n.contains("删除")
    }

    static func isPrimaryAuthButton(_ item: LegadoLoginUIItem) -> Bool {
        let n = item.name
        guard !isDestructiveButton(item) else { return false }
        return n.contains("登录") || n.contains("登陆") || n.contains("更新书源")
    }

    func binding(for key: String) -> Binding<String> {
        Binding(
            get: { formValues[key] ?? "" },
            set: { formValues[key] = $0 }
        )
    }

    func initializeLoginUI() async {
        let targetKey = source.bookSourceUrl
        let descriptor = FetchDescriptor<BookSourceRecord>(
            predicate: #Predicate { $0.sourceURL == targetKey }
        )
        if let latest = try? modelContext.fetch(descriptor).first?.parsedSource {
            reloadedSource = latest
        }

        let currentSource = activeSource
        sourceVariableText = LegadoRuntimeStore.shared.getSourceVariable(sourceKey: currentSource.bookSourceUrl)

        // Seed immediately with static JSON if available to avoid flicker
        let staticItems = currentSource.parsedLoginUI
        if !staticItems.isEmpty {
            uiItems = staticItems
            loadSavedFormValues(for: staticItems)
        } else {
            isLoadingUI = true
        }

        let provider = LegadoProvider(source: currentSource)
        let resolved = await provider.resolveLoginUI()
        guard !Task.isCancelled else { return }
        uiItems = resolved
        isLoadingUI = false
        loadSavedFormValues(for: resolved)

        var resolvedSelects: [String: String] = [:]
        for item in resolved where item.isOptionControl {
            let val = await provider.resolveLoginUISelectValue(for: item)
            guard !Task.isCancelled else { return }
            resolvedSelects[item.name] = val
            formValues[item.name] = val
        }
        selectValues = resolvedSelects
        sourceVariableText = LegadoRuntimeStore.shared.getSourceVariable(sourceKey: source.bookSourceUrl)
    }

    func loadSavedFormValues(for items: [LegadoLoginUIItem]) {
        var saved = LegadoRuntimeStore.shared.getLoginInfoMap(sourceKey: source.bookSourceUrl)
        let isQingYueTTS = source.qingyueHTMLScript != nil || source.bookSourceUrl.hasPrefix("qysgTTS:")
        if isQingYueTTS, saved.isEmpty,
           let recovered = QingYuePersistentStore.shared.readLoginInfoMap(sourceKey: source.bookSourceUrl),
           !recovered.isEmpty {
            saved = recovered
            if let data = try? JSONSerialization.data(withJSONObject: recovered),
               let json = String(data: data, encoding: .utf8) {
                _ = LegadoRuntimeStore.shared.putLoginInfo(json, sourceKey: source.bookSourceUrl)
            }
        }
        credentialState = LegadoRuntimeStore.shared.credentialState(sourceKey: source.bookSourceUrl)
        var merged = saved
        for item in items where item.type == "text" || item.type == "password" {
            if merged[item.name] == nil || merged[item.name]?.isEmpty == true {
                merged[item.name] = item.defaultValue ?? ""
            }
        }
        formValues = merged
    }

    /// Merges editable UI fields into persisted loginInfo without clobbering script-managed keys (e.g. `密钥` / tokens)
    /// or wiping an existing saved password/API key when the user leaves the password field blank while tapping actions.
    static func mergedLoginInfoForPersist(
        existing: [String: String],
        formValues: [String: String],
        uiItems: [LegadoLoginUIItem]
    ) -> [String: String] {
        let editableItems = uiItems.filter { $0.type == "text" || $0.type == "password" || $0.isOptionControl }
        let editableKeys = Set(editableItems.map(\.name))
        let passwordKeys = Set(uiItems.filter { $0.type == "password" }.map(\.name))
        var merged = existing
        let keysToWrite = editableKeys.isEmpty ? Set(formValues.keys) : editableKeys
        for key in keysToWrite {
            if let value = formValues[key] {
                if passwordKeys.contains(key),
                   value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   let previous = existing[key],
                   !previous.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    continue
                }
                merged[key] = value
            }
        }
        return merged
    }

    private func persistFormValues() -> Bool {
        let isQingYueTTS = source.qingyueHTMLScript != nil || source.bookSourceUrl.hasPrefix("qysgTTS:")
        var existing = LegadoRuntimeStore.shared.getLoginInfoMap(sourceKey: source.bookSourceUrl)
        if isQingYueTTS, existing.isEmpty,
           let recovered = QingYuePersistentStore.shared.readLoginInfoMap(sourceKey: source.bookSourceUrl) {
            existing = recovered
        }
        let merged = Self.mergedLoginInfoForPersist(existing: existing, formValues: formValues, uiItems: uiItems)
        guard let data = try? JSONSerialization.data(withJSONObject: merged),
              let json = String(data: data, encoding: .utf8) else { return false }
        let result = LegadoRuntimeStore.shared.putLoginInfo(json, sourceKey: source.bookSourceUrl)
        credentialState = LegadoRuntimeStore.shared.credentialState(sourceKey: source.bookSourceUrl)
        if isQingYueTTS {
            QingYuePersistentStore.shared.writeLoginInfoJSON(json, sourceKey: source.bookSourceUrl)
            QingYueTTSRuntime.syncKnownMiMoKeyIfPresent(from: merged)
            formValues = merged
            return true
        }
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

    private var currentSourceToast: String? {
        guard let toast = uiBridge.toastMessage, !toast.isEmpty else { return nil }
        guard uiBridge.toastSourceKey == nil || uiBridge.toastSourceKey == source.bookSourceUrl else { return nil }
        return toast
    }

    static func hasLoginScriptEntry(for source: LegadoBookSource) -> Bool {
        if source.qingyueHTMLScript != nil { return true }
        let rawLogin = (source.loginUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerLogin = rawLogin.lowercased()
        let isHTTP = lowerLogin.hasPrefix("http://") || lowerLogin.hasPrefix("https://")
        if !rawLogin.isEmpty && !isHTTP { return true }
        if let jsLib = source.jsLib, jsLib.contains("login") { return true }
        return false
    }

    func applySelectOption(item: LegadoLoginUIItem, value: String) async {
        selectValues[item.name] = value
        formValues[item.name] = value
        isRunningAction = true
        activeActionLabel = item.name
        lastActionOutput = nil
        lastActionFailed = false
        uiBridge.dismissToast()
        defer {
            isRunningAction = false
            activeActionLabel = nil
            DiscoverExploreCache.shared.invalidate(sourceURL: source.bookSourceUrl)
        }

        let provider = LegadoProvider(source: activeSource)
        do {
            let msg = try await provider.applyLoginUISelectChange(
                item: item,
                selectedValue: value,
                formValues: formValues
            )
            let fallbackToast = currentSourceToast
            if !msg.isEmpty {
                lastActionOutput = msg
            } else if let toast = fallbackToast {
                lastActionOutput = toast
            } else {
                lastActionOutput = "「\(item.name)」已切换"
            }
            if fallbackToast != nil { uiBridge.dismissToast() }
        } catch {
            lastActionFailed = true
            lastActionOutput = "切换「\(item.name)」失败：\(error.localizedDescription)"
            if currentSourceToast != nil { uiBridge.dismissToast() }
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
        uiBridge.dismissToast()
        defer {
            isRunningAction = false
            activeActionLabel = nil
            DiscoverExploreCache.shared.invalidate(sourceURL: source.bookSourceUrl)
        }

        guard persistFormValues() else { return }

        let currentSource = activeSource
        if Self.hasLoginScriptEntry(for: currentSource) {
            let provider = LegadoProvider(source: currentSource)
            let loginAction = currentSource.qingyueHTMLScript != nil
                ? "login()"
                : "if (typeof login === 'function') { login(); }"
            do {
                let output = try await provider.executeLoginAction(action: loginAction, formValues: formValues)
                let fallbackToast = currentSourceToast
                if !output.isEmpty {
                    lastActionOutput = output
                } else if let toast = fallbackToast {
                    lastActionOutput = toast
                } else {
                    lastActionOutput = "配置已保存"
                }
                if fallbackToast != nil { uiBridge.dismissToast() }
            } catch {
                lastActionFailed = true
                lastActionOutput = "配置已保存（login() 提示：\(error.localizedDescription)）"
                if currentSourceToast != nil { uiBridge.dismissToast() }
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
        uiBridge.dismissToast()
        defer {
            isRunningAction = false
            activeActionLabel = nil
            DiscoverExploreCache.shared.invalidate(sourceURL: source.bookSourceUrl)
            ttsPlayer.applyEngineSettingsChange()
        }

        guard persistFormValues() else { return }

        let provider = LegadoProvider(source: activeSource)
        do {
            let output = try await provider.executeLoginAction(action: action, formValues: formValues)
            let fallbackToast = currentSourceToast
            if !output.isEmpty {
                lastActionOutput = output
            } else if let toast = fallbackToast {
                lastActionOutput = toast
            } else {
                lastActionOutput = "「\(label)」执行完成"
            }
            if fallbackToast != nil { uiBridge.dismissToast() }
        } catch {
            lastActionFailed = true
            lastActionOutput = "「\(label)」执行失败：\(error.localizedDescription)"
            if currentSourceToast != nil { uiBridge.dismissToast() }
        }
        refreshPersistedStateAfterAction()
        if case .failure(let error) = credentialState {
            lastActionFailed = true
            lastActionOutput = error.localizedDescription
        }
    }
}
