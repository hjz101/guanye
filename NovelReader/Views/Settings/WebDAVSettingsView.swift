import SwiftData
import SwiftUI

/// WebDAV cloud sync settings — redesigned per Scheme 4H:
/// Warm-terracotta glass hero card + 2×2 Bento control grid + floating Liquid Glass dual-action dock.
struct WebDAVSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    @State private var configStore = WebDAVConfigStore.shared
    @State private var isBusy = false
    @State private var activeAction: String?
    @State private var progressMessage: String?
    @State private var activeTask: Task<Void, Never>?
    @State private var statusMessage: String?
    @State private var lastTestPassed: Bool?
    @State private var showAccountSheet = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var serverHostSummary: String {
        let raw = configStore.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: raw), let host = url.host, !host.isEmpty {
            return host
        }
        return raw.isEmpty ? "点击配置服务器" : raw
    }

    private var folderSummary: String {
        let trimmed = configStore.remoteFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "/NovelReader" : "/\(trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/")))"
    }

    private var testSubtitle: String {
        if activeAction == "test" && isBusy { return "正在检测…" }
        if let lastTestPassed {
            return lastTestPassed ? "连接通畅" : "连接异常"
        }
        return configStore.isCredentialsReady ? "点击验证连通" : "待填写凭据"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                heroCloudCard
                bentoActionGrid

                if isBusy || statusMessage != nil || !configStore.lastAutoSyncStatus.isEmpty {
                    statusFeedbackCard
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 96)
        }
        .tint(palette.accent)
        .studyCanvas(palette)
        .navigationTitle("WebDAV 备份同步")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .safeAreaInset(edge: .bottom) {
            floatingBottomActionDock
        }
        .sheet(isPresented: $showAccountSheet) {
            accountConfigSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .onSubmit { configStore.flushCredentials() }
        .onDisappear { configStore.flushCredentials() }
    }

    // MARK: - 4H Liquid Glass Cloud Hero Card

    private var heroCloudCard: some View {
        ZStack(alignment: .trailing) {
            // Subtle stylized cloud + books graphic on trailing edge
            ZStack {
                Image(systemName: "cloud.fill")
                    .font(.system(size: 74, weight: .regular))
                    .foregroundStyle(palette.accent.opacity(palette.isDarkAppearance ? 0.16 : 0.12))
                Image(systemName: "books.vertical.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(palette.accent.opacity(0.75))
                    .offset(y: 6)
            }
            .padding(.trailing, 18)

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("WebDAV 云端书房")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("同步目录：\(folderSummary)")
                        .font(.caption.monospaced())
                        .foregroundStyle(palette.inkSecondary)
                }

                HStack(spacing: 8) {
                    Label("钥匙串加密保护", systemImage: "lock.shield.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(palette.accent.opacity(0.14), in: Capsule())

                    if let last = configStore.lastBackupDate {
                        Text("上次 \(last.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 126)
        .background(
            LinearGradient(
                colors: [
                    palette.accent.opacity(palette.isDarkAppearance ? 0.18 : 0.11),
                    palette.accent.opacity(0.02)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        )
        .studyCard(palette, cornerRadius: 22, showOrnament: false)
    }

    // MARK: - 2x2 Bento Grid

    private var bentoActionGrid: some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
            spacing: 12
        ) {
            // 1. Account & Server Configuration
            Button {
                showAccountSheet = true
            } label: {
                bentoTile(
                    icon: "server.rack",
                    iconTint: palette.accent,
                    title: "账户服务器",
                    subtitle: serverHostSummary,
                    trailingBadge: configStore.isCredentialsReady ? "已配置" : "去配置"
                )
            }
            .buttonStyle(StudyCardPressStyle())

            // 2. Test Connection
            Button {
                startAction("test") { await runTest() }
            } label: {
                bentoTile(
                    icon: "antenna.radiowaves.left.and.right",
                    iconTint: lastTestPassed == true ? .green : (lastTestPassed == false ? .red : palette.accent),
                    title: "测试连接",
                    subtitle: testSubtitle,
                    isSpinning: isBusy && activeAction == "test"
                )
            }
            .buttonStyle(StudyCardPressStyle())
            .disabled(isBusy)

            // 3. Auto Silent Sync Toggle Tile
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(configStore.autoSyncEnabled ? palette.accent : palette.inkMuted)
                        .frame(width: 34, height: 34)
                        .background(
                            (configStore.autoSyncEnabled ? palette.accent : palette.inkMuted).opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                    Spacer()
                    Toggle("", isOn: $configStore.autoSyncEnabled)
                        .labelsHidden()
                        .tint(palette.accent)
                }

                Spacer(minLength: 4)

                VStack(alignment: .leading, spacing: 2) {
                    Text("自动静默同步")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text(configStore.autoSyncEnabled ? "切后台自动备份（30s）" : "已关闭自动备份")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 118, alignment: .leading)
            .studyCard(palette, cornerRadius: 18, showOrnament: false)

            // 4. Pending TXT Recovery
            NavigationLink(destination: PendingTXTRecoveryView()) {
                bentoTile(
                    icon: "bookmark.fill",
                    iconTint: palette.accent,
                    title: "TXT 定位恢复",
                    subtitle: "查看待恢复记录",
                    showChevron: true
                )
            }
            .buttonStyle(StudyCardPressStyle())

            // 5. Visual Sync Conflict & Diff Center
            NavigationLink(destination: SyncConflictCenterView()) {
                bentoTile(
                    icon: "arrow.triangle.branch",
                    iconTint: palette.accent,
                    title: "同步冲突中心",
                    subtitle: "逐书进度差异合并",
                    showChevron: true
                )
            }
            .buttonStyle(StudyCardPressStyle())
        }
    }

    private func bentoTile(
        icon: String,
        iconTint: Color,
        title: String,
        subtitle: String,
        trailingBadge: String? = nil,
        isSpinning: Bool = false,
        showChevron: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(iconTint)
                    .frame(width: 34, height: 34)
                    .background(iconTint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Spacer()
                if isSpinning {
                    ProgressView().scaleEffect(0.8)
                } else if let trailingBadge {
                    Text(trailingBadge)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(palette.accent.opacity(0.11), in: Capsule())
                } else if showChevron {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                }
            }

            Spacer(minLength: 4)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .leading)
        .studyCard(palette, cornerRadius: 18, showOrnament: false)
    }

    // MARK: - Status Feedback Card

    private var statusFeedbackCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isBusy {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(progressMessage ?? "正在与 WebDAV 通信…")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Button("取消") {
                        activeTask?.cancel()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .buttonStyle(.plain)
                    .frame(minWidth: 44, minHeight: 32)
                }
            }
            if let statusMessage {
                Text(statusMessage)
                    .font(.footnote)
                    .foregroundStyle(palette.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !configStore.lastAutoSyncStatus.isEmpty {
                Text("自动同步：\(configStore.lastAutoSyncStatus)")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 16, showOrnament: false)
    }

    // MARK: - Floating Liquid Glass Bottom Action Dock

    private var floatingBottomActionDock: some View {
        HStack(spacing: 10) {
            Button {
                startAction("backup") { await runBackup() }
            } label: {
                Label("立即备份", systemImage: "icloud.and.arrow.up")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(palette.primaryButtonBg, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isBusy)

            Button {
                startAction("restore") { await runRestore() }
            } label: {
                Label("云端恢复", systemImage: "icloud.and.arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(palette.cardElevated, in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.8)
                    )
            }
            .buttonStyle(.plain)
            .disabled(isBusy)
        }
        .padding(8)
        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    // MARK: - Account Configuration Sheet

    private var accountConfigSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Quick provider presets
                    VStack(alignment: .leading, spacing: 8) {
                        Text("常用服务商快捷填入")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkSecondary)

                        HStack(spacing: 8) {
                            providerPresetButton("坚果云", url: "https://dav.jianguoyun.com/dav/")
                            providerPresetButton("群晖 NAS", url: "https://nas.example.com:5006/")
                            providerPresetButton("Nextcloud", url: "https://cloud.example.com/remote.php/dav/files/")
                        }
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        fieldRow("服务器地址") {
                            TextField("https://dav.jianguoyun.com/dav/", text: $configStore.serverURL)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }

                        Divider().opacity(0.25)

                        fieldRow("账号 / 邮箱") {
                            TextField("账号或邮箱地址", text: $configStore.username)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }

                        Divider().opacity(0.25)

                        fieldRow("应用密码") {
                            SecureField("存于本机系统钥匙串", text: $configStore.password)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }

                        CredentialStatusView(state: configStore.credentialState, palette: palette, retry: configStore.retryCredential)

                        Divider().opacity(0.25)

                        fieldRow("远程备份目录") {
                            TextField("NovelReader", text: $configStore.remoteFolder)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 18, showOrnament: false)

                    Text("兼容坚果云、群晖 NAS、Nextcloud 等标准 WebDAV 服务。密码仅加密保存在本机系统钥匙串中。")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .padding(.horizontal, 4)
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("WebDAV 账户配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        configStore.flushCredentials()
                        showAccountSheet = false
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(palette.accent)
                }
            }
        }
    }

    private func providerPresetButton(_ title: String, url: String) -> some View {
        Button {
            configStore.serverURL = url
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(palette.cardSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }

    private func fieldRow<Field: View>(_ label: String, @ViewBuilder field: () -> Field) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)
            field()
                .font(.subheadline)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    // MARK: - Sync Actions

    private func startAction(_ action: String, work: @escaping @MainActor () async -> Void) {
        activeTask?.cancel()
        activeTask = Task {
            await work()
            activeTask = nil
        }
    }

    private func runTest() async {
        configStore.flushCredentials()
        isBusy = true
        activeAction = "test"
        progressMessage = "正在测试 WebDAV 连接…"
        statusMessage = nil
        defer {
            isBusy = false
            activeAction = nil
            progressMessage = nil
        }
        let service = WebDAVSyncService(config: configStore.snapshot)
        do {
            statusMessage = try await service.testConnection()
            lastTestPassed = true
        } catch is CancellationError {
            statusMessage = "已取消连接测试"
        } catch {
            lastTestPassed = false
            statusMessage = "测试失败：\(error.localizedDescription)"
        }
    }

    private func runBackup() async {
        configStore.flushCredentials()
        isBusy = true
        activeAction = "backup"
        progressMessage = "正在准备备份…"
        statusMessage = nil
        defer {
            isBusy = false
            activeAction = nil
            progressMessage = nil
        }
        let service = WebDAVSyncService(config: configStore.snapshot)
        do {
            let payload = try await service.uploadCurrentSnapshot(from: modelContext) { step in
                progressMessage = step
            }
            configStore.lastBackupDate = .now
            lastTestPassed = true
            statusMessage = "备份成功：已上传 \(payload.books.count) 本书进度、\(payload.notes.count) 条批注与划线、\(payload.readingSessions.count) 条阅读记录、\(payload.bookSources.count) 条书源、\(payload.replaceRules.count) 条净化规则、\(payload.themes?.customPacks.count ?? 0) 套自定义主题。本地书籍原文件需另行保存。"
        } catch is CancellationError {
            statusMessage = "已取消本次备份"
        } catch {
            statusMessage = "备份失败：\(error.localizedDescription)"
        }
    }

    private func runRestore() async {
        configStore.flushCredentials()
        isBusy = true
        activeAction = "restore"
        progressMessage = "正在准备恢复…"
        statusMessage = nil
        defer {
            isBusy = false
            activeAction = nil
            progressMessage = nil
        }
        let service = WebDAVSyncService(config: configStore.snapshot)
        do {
            let summary = try await service.restoreBackup(into: modelContext) { step in
                progressMessage = step
            }
            lastTestPassed = true
            statusMessage = "恢复完成：更新 \(summary.booksUpdated) 本进度、新增 \(summary.booksAdded) 本在线书、合并 \(summary.bookmarksAdded) 条书签、\(summary.notesAdded) 条批注与划线、\(summary.sessionsAdded) 条阅读记录、\(summary.sourcesMerged) 条书源、\(summary.rulesMerged) 条净化规则、\(summary.themesMerged) 套自定义主题；保留 \(summary.sourcesSkipped) 条不同的本地书源。"
            if !summary.localBooksRequiringImport.isEmpty {
                statusMessage = (statusMessage ?? "") + " 以下本地书籍需重新导入原文件：" + summary.localBooksRequiringImport.joined(separator: "、") + "。"
            }
            if summary.pendingTXTRecoveries > 0 {
                statusMessage = (statusMessage ?? "") + " \(summary.pendingTXTRecoveries) 份 TXT 定位因目录不同或身份不足已保留，请查看待恢复定位。"
            }
        } catch is CancellationError {
            statusMessage = "已取消本次恢复"
        } catch {
            statusMessage = "恢复失败：\(error.localizedDescription)"
        }
    }
}
