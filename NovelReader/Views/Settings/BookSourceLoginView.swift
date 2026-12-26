import SwiftData
import SwiftUI

/// Dynamically renders Legado 3.0 `loginUi` JSON forms (account inputs, optional custom fields,
/// and flex-basis JS action buttons) in the study visual system and executes actions inside
/// the source's `jsLib` + `loginUrl` sandbox.
struct BookSourceLoginView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) var modelContext
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) var ttsPlayer
    let source: LegadoBookSource
    @State var reloadedSource: LegadoBookSource?

    var activeSource: LegadoBookSource {
        reloadedSource ?? source
    }

    @State var uiItems: [LegadoLoginUIItem] = []
    @State var isLoadingUI = false
    @State var formValues: [String: String] = [:]
    @State var selectValues: [String: String] = [:]
    @State var sourceVariableText: String = ""
    @State var showSourceVariableEditor = false
    @State private var revealedPasswords: Set<String> = []
    @State private var showAdvancedInputs = false
    @State private var showUtilityButtons = false
    @State var showLogs = false
    @State var isRunningAction = false
    @State var activeActionLabel: String?
    @State var lastActionOutput: String?
    @State var lastActionFailed = false
    @State var uiBridge = LegadoUIBridge.shared
    @State var credentialState: CredentialState = .notFound

    var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var selectItems: [LegadoLoginUIItem] {
        uiItems.filter(\.isOptionControl)
    }

    private var infoNoteItems: [LegadoLoginUIItem] {
        guard activeSource.qingyueHTMLScript != nil else { return [] }
        return uiItems.filter { Self.isQingYueReadOnlyInfoItem($0) }
    }

    private var allInputItems: [LegadoLoginUIItem] {
        let isQingYue = activeSource.qingyueHTMLScript != nil
        return uiItems.filter { item in
            guard item.type == "text" || item.type == "password" else { return false }
            return !isQingYue || !Self.isQingYueReadOnlyInfoItem(item)
        }
    }

    private var primaryInputItems: [LegadoLoginUIItem] {
        allInputItems.filter { !Self.isOptionalAdvancedField($0) }
    }

    private var advancedInputItems: [LegadoLoginUIItem] {
        allInputItems.filter { Self.isOptionalAdvancedField($0) }
    }

    private var buttonItems: [LegadoLoginUIItem] {
        uiItems.filter { $0.type == "button" && $0.name.trimmingCharacters(in: .whitespacesAndNewlines) != "※" }
    }

    private var sourceHostLabel: String {
        if let url = URL(string: source.bookSourceUrl), let host = url.host, !host.isEmpty {
            return host
        }
        return source.bookSourceUrl
    }

    private var hasStoredCredentials: Bool {
        formValues.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            || !LegadoRuntimeStore.shared.getLoginHeader(sourceKey: source.bookSourceUrl).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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

                if !infoNoteItems.isEmpty {
                    infoNotesCard
                }

                if !selectItems.isEmpty {
                    selectOptionsSection
                }

                if !primaryInputItems.isEmpty {
                    accountInputCard(title: "账号登录", items: primaryInputItems, buttonTitle: "保存并登录")
                }

                if !buttonItems.isEmpty {
                    actionPanelSection
                } else if let loginUrl = activeSource.loginUrl, loginUrl.lowercased().hasPrefix("http") {
                    webLoginCard(url: loginUrl)
                }

                if !advancedInputItems.isEmpty {
                    advancedInputsSection
                }

                sourceVariableCard

                if !uiBridge.recentLogs.isEmpty {
                    logsDisclosureCard
                }

                if !destructiveButtonItems.isEmpty {
                    destructiveActionsSection
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 34)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("书源登录与配置")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .task(id: uiBridge.loginRefreshTokens[source.bookSourceUrl]) {
            await initializeLoginUI()
        }
        .onAppear {
            uiBridge.suppressToastOverlayCount += 1
        }
        .onDisappear {
            uiBridge.suppressToastOverlayCount = max(0, uiBridge.suppressToastOverlayCount - 1)
            uiBridge.dismissToast()
        }
        .onChange(of: uiBridge.toastMessage) { _, newToast in
            guard let newToast, !newToast.isEmpty, !isRunningAction else { return }
            guard uiBridge.toastSourceKey == nil || uiBridge.toastSourceKey == source.bookSourceUrl else { return }
            if lastActionOutput == nil || lastActionOutput != newToast {
                lastActionOutput = newToast
            }
        }
    }

    // MARK: - QingYue Read-Only Description / Status Card

    private var infoNotesCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(infoNoteItems.enumerated()), id: \.offset) { _, item in
                let line = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.allSatisfy({ $0 == "─" || $0 == "-" || $0 == "—" }) {
                    Divider().opacity(0.32).padding(.vertical, 2)
                } else {
                    Text(line)
                        .font(.caption)
                        .foregroundStyle(line.hasPrefix("MiMo ·") || line.hasPrefix("✅") || line.hasPrefix("⚠️") ? palette.inkPrimary : palette.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 18)
    }

    // MARK: - Dynamic Select Options Card (e.g. 评论 / 作家说)

    private var selectOptionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("功能开关与选项")

            VStack(spacing: 12) {
                ForEach(Array(selectItems.enumerated()), id: \.offset) { idx, item in
                    if idx > 0 {
                        Divider().opacity(0.32)
                    }
                    let options = item.isToggle ? item.toggleOptions : (item.chars ?? [])
                    let currentVal = selectValues[item.name] ?? item.defaultValue ?? options.first ?? ""

                    HStack(spacing: 10) {
                        Text(item.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)

                        Spacer(minLength: 8)

                        if item.isToggle && options.count == 2 {
                            Toggle("", isOn: Binding(
                                get: { currentVal == options[1] },
                                set: { newOn in
                                    guard !isRunningAction else { return }
                                    Task { await applySelectOption(item: item, value: newOn ? options[1] : options[0]) }
                                }
                            ))
                            .labelsHidden()
                            .tint(palette.accent)
                            .disabled(isRunningAction)
                        } else if options.count <= 4 {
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
                Text(activeSource.bookSourceName)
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
                let isTabular = output.contains("┌") || output.contains("├") || output.contains("└") || output.contains("│")
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: lastActionFailed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(lastActionFailed ? palette.inkSecondary : palette.accent)
                        Text(lastActionFailed ? "执行异常" : "执行结果")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkSecondary)
                        Spacer(minLength: 4)
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                lastActionOutput = nil
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(palette.inkMuted)
                                .frame(width: 28, height: 28)
                                .background(palette.cardElevated, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("关闭结果")
                    }

                    if isTabular {
                        ScrollView(.horizontal, showsIndicators: false) {
                            Text(output)
                                .font(.caption.monospaced())
                                .foregroundStyle(palette.inkPrimary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: true, vertical: true)
                        }
                    } else {
                        Text(output)
                            .font(.caption.monospaced())
                            .foregroundStyle(palette.inkPrimary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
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

    private var primaryActionButtons: [LegadoLoginUIItem] {
        buttonItems.filter { Self.isPrimaryAuthButton($0) && !Self.isDestructiveButton($0) }
    }

    private var destructiveButtonItems: [LegadoLoginUIItem] {
        buttonItems.filter { Self.isDestructiveButton($0) }
    }

    private var utilityButtonItems: [LegadoLoginUIItem] {
        buttonItems.filter { !Self.isPrimaryAuthButton($0) && !Self.isDestructiveButton($0) }
    }

    private var actionPanelSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !primaryActionButtons.isEmpty {
                let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: min(2, primaryActionButtons.count))
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(Array(primaryActionButtons.enumerated()), id: \.element.id) { index, item in
                        let isHero = (index == 0)
                        Button {
                            triggerButtonAction(item)
                        } label: {
                            Text(item.name.trimmingCharacters(in: .whitespacesAndNewlines))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(isHero ? palette.primaryButtonFg : palette.inkPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 46)
                                .padding(.horizontal, 14)
                                .background {
                                    if isHero {
                                        Capsule().fill(palette.primaryButtonBg)
                                    } else {
                                        Capsule().fill(palette.cardSurface)
                                    }
                                }
                                .overlay {
                                    if !isHero {
                                        Capsule().strokeBorder(palette.cardBorder, lineWidth: max(0.7, palette.cardBorderWidth))
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .disabled(isRunningAction)
                        .opacity(isRunningAction ? 0.6 : 1)
                    }
                }
            }

            if !utilityButtonItems.isEmpty {
                if utilityButtonItems.count <= 4 {
                    utilityButtonsGrid(utilityButtonItems)
                        .padding(14)
                        .groupedStudyCard(palette)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showUtilityButtons.toggle()
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "square.grid.2x2")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.accent)
                                Text("服务器与扩展工具")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.inkPrimary)
                                Spacer()
                                Text("\(utilityButtonItems.count) 项")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(palette.inkMuted)
                                Image(systemName: showUtilityButtons ? "chevron.up" : "chevron.down")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.inkMuted)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if showUtilityButtons {
                            Divider().opacity(0.3).padding(.horizontal, 16)
                            utilityButtonsGrid(utilityButtonItems)
                                .padding(14)
                        }
                    }
                    .groupedStudyCard(palette)
                }
            }
        }
    }

    private func utilityButtonsGrid(_ items: [LegadoLoginUIItem]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                Button {
                    triggerButtonAction(item)
                } label: {
                    Text(item.name.trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 42)
                        .padding(.horizontal, 10)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isRunningAction)
                .opacity(isRunningAction ? 0.6 : 1)
            }
        }
    }

    private var destructiveActionsSection: some View {
        HStack(spacing: 0) {
            ForEach(Array(destructiveButtonItems.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Divider()
                        .frame(height: 22)
                        .opacity(0.3)
                }
                Button {
                    triggerButtonAction(item)
                } label: {
                    Text(item.name.trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.destructiveInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 46)
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.plain)
                .disabled(isRunningAction)
                .opacity(isRunningAction ? 0.6 : 1)
            }
        }
        .groupedStudyCard(palette)
    }

    private func webLoginCard(url: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("网页登录")
            Button {
                let sourceKey = activeSource.bookSourceUrl
                uiBridge.openBrowser(url: url, title: activeSource.bookSourceName, sourceKey: sourceKey, enabledCookieJar: activeSource.enabledCookieJar) { _ in
                    Task { @MainActor in
                        LegadoUIBridge.shared.refreshExplore(sourceKey: sourceKey)
                    }
                }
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
}
