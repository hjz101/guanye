import SwiftData
import SwiftUI

struct WebDAVSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    @State private var configStore = WebDAVConfigStore.shared
    @State private var isBusy = false
    @State private var statusMessage: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        Form {
            Section {
                TextField("服务器地址（如坚果云 https://dav.jianguoyun.com/dav/）", text: $configStore.serverURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                TextField("账号 / 邮箱", text: $configStore.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                SecureField("应用密码（存于系统钥匙串）", text: $configStore.password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                CredentialStatusView(state: configStore.credentialState, palette: palette, retry: configStore.retryCredential)

                TextField("远程备份目录", text: $configStore.remoteFolder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("WebDAV 账户")
            } footer: {
                Text("兼容坚果云、群晖 NAS、Nextcloud 等标准 WebDAV 服务。密码仅加密保存在本机系统钥匙串中。")
            }
            .listRowBackground(palette.cardSurface)

            Section {
                Toggle(isOn: $configStore.autoSyncEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("自动静默同步阅读进度")
                            .font(.subheadline)
                        Text("离开阅读器或切后台时自动备份进度与书签（30 秒节流）")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("自动同步")
            }
            .listRowBackground(palette.cardSurface)

            Section("云端同步操作") {
                NavigationLink("待恢复的 TXT 定位", destination: PendingTXTRecoveryView())
                Button {
                    Task { await runTest() }
                } label: {
                    Label("测试连接", systemImage: "antenna.radiowaves.left.and.right")
                }
                .disabled(isBusy)

                Button {
                    Task { await runBackup() }
                } label: {
                    Label("立即备份到云端", systemImage: "icloud.and.arrow.up")
                }
                .disabled(isBusy)

                Button {
                    Task { await runRestore() }
                } label: {
                    Label("从云端恢复并合并", systemImage: "icloud.and.arrow.down")
                }
                .disabled(isBusy)
            }
            .listRowBackground(palette.cardSurface)

            if isBusy || statusMessage != nil || configStore.lastBackupDate != nil {
                Section("状态") {
                    if isBusy {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在与 WebDAV 通信...")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let statusMessage {
                        Text(statusMessage)
                            .font(.footnote)
                            .foregroundStyle(palette.inkSecondary)
                    }
                    if let last = configStore.lastBackupDate {
                        LabeledContent("上次备份", value: last.formatted(date: .abbreviated, time: .shortened))
                    }
                    if !configStore.lastAutoSyncStatus.isEmpty {
                        Text(configStore.lastAutoSyncStatus)
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                .listRowBackground(palette.cardSurface)
            }
        }
        .tint(palette.accent)
        .scrollContentBackground(.hidden)
        .studyCanvas(palette)
        .navigationTitle("WebDAV 备份同步")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .onSubmit { configStore.flushCredentials() }
        .onDisappear { configStore.flushCredentials() }
    }

    private func runTest() async {
        isBusy = true
        statusMessage = nil
        defer { isBusy = false }
        let service = WebDAVSyncService(config: configStore.snapshot)
        do {
            statusMessage = try await service.testConnection()
        } catch {
            statusMessage = "测试失败：\(error.localizedDescription)"
        }
    }

    private func runBackup() async {
        isBusy = true
        statusMessage = nil
        defer { isBusy = false }
        let service = WebDAVSyncService(config: configStore.snapshot)
        do {
            let payload = try await service.uploadCurrentSnapshot(from: modelContext)
            configStore.lastBackupDate = .now
            statusMessage = "备份成功：已上传 \(payload.books.count) 本书进度、\(payload.notes.count) 条批注与划线、\(payload.readingSessions.count) 条阅读记录、\(payload.bookSources.count) 条书源、\(payload.replaceRules.count) 条净化规则、\(payload.themes?.customPacks.count ?? 0) 套自定义主题。本地书籍原文件需另行保存。"
        } catch {
            statusMessage = "备份失败：\(error.localizedDescription)"
        }
    }

    private func runRestore() async {
        isBusy = true
        statusMessage = nil
        defer { isBusy = false }
        let service = WebDAVSyncService(config: configStore.snapshot)
        do {
            let summary = try await service.restoreBackup(into: modelContext)
            statusMessage = "恢复完成：更新 \(summary.booksUpdated) 本进度、新增 \(summary.booksAdded) 本在线书、合并 \(summary.bookmarksAdded) 条书签、\(summary.notesAdded) 条批注与划线、\(summary.sessionsAdded) 条阅读记录、\(summary.sourcesMerged) 条书源、\(summary.rulesMerged) 条净化规则、\(summary.themesMerged) 套自定义主题；保留 \(summary.sourcesSkipped) 条不同的本地书源。"
            if !summary.localBooksRequiringImport.isEmpty {
                statusMessage = (statusMessage ?? "") + " 以下本地书籍需重新导入原文件：" + summary.localBooksRequiringImport.joined(separator: "、") + "。"
            }
            if summary.pendingTXTRecoveries > 0 {
                statusMessage = (statusMessage ?? "") + " \(summary.pendingTXTRecoveries) 份 TXT 定位因目录不同或身份不足已保留，请查看待恢复定位。"
            }
        } catch {
            statusMessage = "恢复失败：\(error.localizedDescription)"
        }
    }
}
