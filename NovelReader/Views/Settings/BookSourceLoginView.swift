import SwiftUI

/// Dynamically renders Legado 3.0 `loginUi` JSON forms (account inputs, optional custom fields,
/// and flex-basis JS action buttons) in the study visual system and executes actions inside
/// the source's `jsLib` + `loginUrl` sandbox.
struct BookSourceLoginView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var ttsPlayer
    let source: LegadoBookSource

    @State private var uiItems: [LegadoLoginUIItem] = []
    @State private var isLoadingUI = false
    @State private var formValues: [String: String] = [:]
    @State private var selectValues: [String: String] = [:]
    @State private var sourceVariableText: String = ""
    @State private var showSourceVariableEditor = false
    @State private var revealedPasswords: Set<String> = []
    @State private var showAdvancedInputs = false
    @State private var showLogs = false
    @State private var isRunningAction = false
    @State private var activeActionLabel: String?
    @State private var lastActionOutput: String?
    @State private var lastActionFailed = false
    @State private var uiBridge = LegadoUIBridge.shared
    @State private var credentialState: CredentialState = .notFound

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var selectItems: [LegadoLoginUIItem] {
        uiItems.filter(\.isSelect)
    }

    private var allInputItems: [LegadoLoginUIItem] {
        uiItems.filter { $0.type == "text" || $0.type == "password" }
    }

    private var primaryInputItems: [LegadoLoginUIItem] {
        allInputItems.filter { !Self.isOptionalAdvancedField($0) }
    }

    private var advancedInputItems: [LegadoLoginUIItem] {
        allInputItems.filter { Self.isOptionalAdvancedField($0) }
    }

    private var buttonItems: [LegadoLoginUIItem] {
        uiItems.filter { $0.type == "button" }
    }

    private var sourceHostLabel: String {
        if let url = URL(string: source.bookSourceUrl), let host = url.host, !host.isEmpty {
            return host
        }
        return source.bookSourceUrl
    }

    private var hasStoredCredentials: Bool {
        formValues.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            || !LegadoRuntimeStore.shared.allCookies(sourceKey: source.bookSourceUrl).isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                sourceIdentityCard
                CredentialStatusView(state: credentialState, palette: palette) {
                    LegadoRuntimeStore.shared.retryCredentials(sourceKey: source.bookSourceUrl)
                    loadSavedFormValues(for: uiItems)
                }

                if isRunningAction || lastActionOutput != nil {
                    actionStatusBanner
                }

                if isLoadingUI && uiItems.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView().tint(palette.accent)
                        Text("正在加载书源配置界面...")
                            .font(.subheadline)
                            .foregroundStyle(palette.inkSecondary)
                        Spacer()
                    }
                    .padding(16)
                    .studyCard(palette, cornerRadius: 18)
                }

                if !selectItems.isEmpty {
                    selectOptionsSection
                }

                if !primaryInputItems.isEmpty {
                    accountInputCard(title: "账号登录", items: primaryInputItems, buttonTitle: "保存并登录")
                }

                if !buttonItems.isEmpty {
                    actionPanelSection
                } else if let loginUrl = source.loginUrl, loginUrl.lowercased().hasPrefix("http") {
                    webLoginCard(url: loginUrl)
                }

                if !advancedInputItems.isEmpty {
                    advancedInputsSection
                }

                sourceVariableCard

                if !uiBridge.recentLogs.isEmpty {
                    logsDisclosureCard
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 34)
        }
        .studyCanvas(palette)
        .navigationTitle("书源登录与配置")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .task {
            await initializeLoginUI()
        }
    }

    // MARK: - Dynamic Select Options Card (e.g. 评论 / 作家说)

    private var selectOptionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("功能开关与选项")

            VStack(spacing: 12) {
                ForEach(Array(selectItems.enumerated()), id: \.element.id) { idx, item in
                    if idx > 0 {
                        Divider().opacity(0.32)
                    }
                    let options = item.chars ?? []
                    let currentVal = selectValues[item.name] ?? item.defaultValue ?? options.first ?? ""

                    HStack(spacing: 10) {
                        Text(item.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)

                        Spacer(minLength: 8)

                        if options.count <= 4 {
                            HStack(spacing: 4) {
                                ForEach(options, id: \.self) { opt in
                                    let picked = (currentVal == opt)
                                    Button {
                                        guard !picked, !isRunningAction else { return }
                                        Task { await applySelectOption(item: item, value: opt) }
                                    } label: {
                                        Text(opt)
                                            .font(.caption.weight(picked ? .semibold : .medium))
                                            .foregroundStyle(picked ? palette.primaryButtonFg : palette.inkSecondary)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(
                                                picked ? palette.accent : palette.cardElevated,
                                                in: Capsule()
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(isRunningAction)
                                }
                            }
                        } else {
                            Menu {
                                ForEach(options, id: \.self) { opt in
                                    Button {
                                        Task { await applySelectOption(item: item, value: opt) }
                                    } label: {
                                        HStack {
                                            Text(opt)
                                            if opt == currentVal { Image(systemName: "checkmark") }
                                        }
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(currentVal.isEmpty ? "请选择" : currentVal)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(palette.inkMuted)
                                }
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6.5)
                                .background(palette.cardElevated, in: Capsule())
                            }
                            .disabled(isRunningAction)
                        }
                    }
                }
            }
            .padding(14)
            .studyCard(palette, cornerRadius: 18)
        }
    }

    // MARK: - Source Identity Header

    private var sourceIdentityCard: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(palette.accent.opacity(0.13))
                    .frame(width: 44, height: 44)
                Image(systemName: "person.badge.key.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(palette.accent)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(source.bookSourceName)
                    .font(.bookSerif(size: 18, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                Text(sourceHostLabel)
                    .font(.caption2.monospaced())
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Text(hasStoredCredentials ? "已存凭据" : "未登录")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(hasStoredCredentials ? palette.accent : palette.inkMuted)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    hasStoredCredentials ? palette.accent.opacity(0.12) : palette.cardElevated,
                    in: Capsule()
                )
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    // MARK: - Live Execution Status Banner

    private var actionStatusBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            if isRunningAction {
                ProgressView()
                    .tint(palette.accent)
                    .scaleEffect(0.85)
                Text("正在执行「\(activeActionLabel ?? "脚本")」...")
                    .font(.subheadline)
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
            } else if let output = lastActionOutput {
                Image(systemName: lastActionFailed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(lastActionFailed ? palette.inkSecondary : palette.accent)
                    .padding(.top, 1)
                Text(output)
                    .font(.caption.monospaced())
                    .foregroundStyle(palette.inkPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        lastActionOutput = nil
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(palette.inkMuted)
                        .frame(width: 24, height: 24)
                        .background(palette.cardElevated, in: Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(13)
        .studyCard(palette, cornerRadius: 15)
    }

    // MARK: - Primary Account Inputs Card

    private func accountInputCard(title: String, items: [LegadoLoginUIItem], buttonTitle: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(title)

            VStack(spacing: 12) {
                ForEach(items) { item in
                    styledInputField(for: item)
                }

                Button {
                    Task { await saveFormAndRunLogin() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                        Text(buttonTitle)
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(palette.primaryButtonFg)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(palette.primaryButtonBg, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isRunningAction)
                .opacity(isRunningAction ? 0.6 : 1)
                .padding(.top, 2)
            }
            .padding(14)
            .studyCard(palette, cornerRadius: 18)
        }
    }

    private func styledInputField(for item: LegadoLoginUIItem) -> some View {
        let isPassword = (item.type == "password")
        let isRevealed = revealedPasswords.contains(item.name)

        return VStack(alignment: .leading, spacing: 5) {
            Text(item.name)
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.inkSecondary)

            HStack(spacing: 8) {
                Group {
                    if isPassword && !isRevealed {
                        SecureField("请输入\(item.name)", text: binding(for: item.name))
                    } else {
                        TextField("请输入\(item.name)", text: binding(for: item.name))
                    }
                }
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

                if isPassword {
                    Button {
                        if isRevealed {
                            revealedPasswords.remove(item.name)
                        } else {
                            revealedPasswords.insert(item.name)
                        }
                    } label: {
                        Image(systemName: isRevealed ? "eye.slash" : "eye")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                    }
                    .buttonStyle(.plain)
                } else if !(formValues[item.name] ?? "").isEmpty {
                    Button {
                        formValues[item.name] = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(palette.cardBorder, lineWidth: 0.6)
            )
        }
    }

    // MARK: - Action Panel (Respecting Flex-Basis Full-Width vs 2-Column Layout)

    private var actionPanelSection: some View {
        let fullWidthButtons = buttonItems.filter { ($0.style?.layout_flexBasisPercent ?? 0.4) >= 0.8 }
        let gridButtons = buttonItems.filter { ($0.style?.layout_flexBasisPercent ?? 0.4) < 0.8 }

        return VStack(alignment: .leading, spacing: 10) {
            sectionHeader("快捷操作与设置")

            ForEach(fullWidthButtons) { item in
                Button {
                    triggerButtonAction(item)
                } label: {
                    HStack(spacing: 10) {
                        Text(item.name.trimmingCharacters(in: .whitespacesAndNewlines))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent.opacity(0.8))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                    .background(palette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .strokeBorder(palette.accent.opacity(0.30), lineWidth: 0.8)
                    )
                }
                .buttonStyle(.plain)
                .disabled(isRunningAction)
            }

            if !gridButtons.isEmpty {
                let compactCount = gridButtons.filter { ($0.style?.layout_flexBasisPercent ?? 0.4) <= 0.31 }.count
                let columnCount = compactCount >= 4 ? 3 : 2
                let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: columnCount)

                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(gridButtons) { item in
                        let isHighlighted = Self.isPrimaryAuthButton(item)
                        Button {
                            triggerButtonAction(item)
                        } label: {
                            Text(item.name.trimmingCharacters(in: .whitespacesAndNewlines))
                                .font(.caption.weight(isHighlighted ? .semibold : .medium))
                                .foregroundStyle(isHighlighted ? palette.accent : palette.inkPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 12)
                                .background(
                                    isHighlighted ? palette.accent.opacity(0.10) : palette.cardSurface,
                                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .strokeBorder(
                                            isHighlighted ? palette.accent.opacity(0.35) : palette.cardBorder,
                                            lineWidth: palette.cardBorderWidth
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(isRunningAction)
                        .opacity(isRunningAction ? 0.6 : 1)
                    }
                }
            }
        }
    }

    private func webLoginCard(url: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("网页登录")
            Button {
                uiBridge.openBrowser(url: url, title: source.bookSourceName, sourceKey: source.bookSourceUrl, enabledCookieJar: source.enabledCookieJar)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "safari")
                        .font(.subheadline.weight(.semibold))
                    Text("在内置浏览器中打开登录页")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(palette.primaryButtonFg)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(palette.primaryButtonBg, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(14)
            .studyCard(palette, cornerRadius: 18)
        }
    }

    // MARK: - Collapsible Optional / Advanced Fields

    private var advancedInputsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showAdvancedInputs.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                    Text("可选自定义项（\(advancedInputItems.count)）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    Image(systemName: showAdvancedInputs ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                }
                .padding(14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showAdvancedInputs {
                Divider().opacity(0.32).padding(.horizontal, 14)

                VStack(spacing: 12) {
                    ForEach(advancedInputItems) { item in
                        styledInputField(for: item)
                    }

                    Button {
                        Task { await saveFormAndRunLogin() }
                    } label: {
                        Text("保存自定义配置")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isRunningAction)
                }
                .padding(14)
            }
        }
        .studyCard(palette, cornerRadius: 18)
    }

    // MARK: - Collapsible Source Variable (Cookie / Custom Override)

    private var sourceVariableCard: some View {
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

    private var logsDisclosureCard: some View {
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

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.bookSerif(size: 15.5, weight: .semibold))
            .foregroundStyle(palette.inkSecondary)
            .padding(.horizontal, 4)
    }

    // MARK: - Form State & JS Execution

    private static func isOptionalAdvancedField(_ item: LegadoLoginUIItem) -> Bool {
        let n = item.name
        return n.contains("可不填")
            || n.contains("自定义")
            || n.contains("手动填写")
            || n.contains("颜色")
    }

    private static func isPrimaryAuthButton(_ item: LegadoLoginUIItem) -> Bool {
        let n = item.name
        return n.contains("登录") || n.contains("登陆") || n.contains("切换服务器")
    }

    private func binding(for key: String) -> Binding<String> {
        Binding(
            get: { formValues[key] ?? "" },
            set: { formValues[key] = $0 }
        )
    }

    private func initializeLoginUI() async {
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
        uiItems = resolved
        isLoadingUI = false
        loadSavedFormValues(for: resolved)

        var resolvedSelects: [String: String] = [:]
        for item in resolved where item.isSelect {
            resolvedSelects[item.name] = await provider.resolveLoginUISelectValue(for: item)
        }
        selectValues = resolvedSelects
    }

    private func loadSavedFormValues(for items: [LegadoLoginUIItem]) {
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

    private func persistFormValues() -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: formValues),
              let json = String(data: data, encoding: .utf8) else { return false }
        let result = LegadoRuntimeStore.shared.putLoginInfo(json, sourceKey: source.bookSourceUrl)
        credentialState = LegadoRuntimeStore.shared.credentialState(sourceKey: source.bookSourceUrl)
        if case .failure(let error) = result {
            lastActionFailed = true
            lastActionOutput = error.localizedDescription
            return false
        }
        return true
    }

    private func applySelectOption(item: LegadoLoginUIItem, value: String) async {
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
    }

    private func triggerButtonAction(_ item: LegadoLoginUIItem) {
        guard let action = item.action, !action.isEmpty else { return }
        let cleanName = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        Task { await runAction(action, label: cleanName) }
    }

    private func saveFormAndRunLogin() async {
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
        credentialState = LegadoRuntimeStore.shared.credentialState(sourceKey: source.bookSourceUrl)
        if case .failure(let error) = credentialState {
            lastActionFailed = true
            lastActionOutput = error.localizedDescription
        }
    }
}
