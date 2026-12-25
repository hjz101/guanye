import SwiftData
import SwiftUI

/// Settings subpage for Guanye Cloud Space (Cloudflare cross-device sync + desktop Web Workspace).
struct GuanyeCloudSpaceView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager

    @State private var cloud = GuanyeCloudSpaceService.shared
    @State private var backupCoordinator = BackgroundBackupCoordinator.shared
    @State private var themeStore = ThemeStoreClient.shared
    @State private var showAuthSheet = false
    @State private var showDeleteConfirm = false
    @State private var copiedWorkspaceLink = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        GuanyeCloudSpaceBody(
            cloud: cloud,
            hubUser: themeStore.hubUser,
            palette: palette,
            copiedWorkspaceLink: copiedWorkspaceLink,
            onOpenAuth: { showAuthSheet = true },
            onUpload: {
                backupCoordinator.startCloudSpaceUpload(modelContext: modelContext, cloud: cloud)
            },
            onDownloadMerge: {
                backupCoordinator.startCloudSpaceDownloadMerge(modelContext: modelContext, cloud: cloud)
            },
            onCopyWorkspaceURL: {
                if let url = GuanyeCloudSpaceService.workspaceWebURL(catalogURL: cloud.activeCatalogURL) {
                    UIPasteboard.general.string = url.absoluteString
                    copiedWorkspaceLink = true
                }
            },
            onRequestDelete: { showDeleteConfirm = true }
        )
        .studyCanvas(palette)
        .navigationTitle("观页云空间")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            backupCoordinator.setChannelVisible(.cloudSpace, visible: true)
        }
        .onDisappear {
            backupCoordinator.setChannelVisible(.cloudSpace, visible: false)
        }
        .task {
            let catalogURL = cloud.activeCatalogURL
            await themeStore.fetchHubCurrentUser(catalogURL: catalogURL)
            if themeStore.hubUser != nil {
                await cloud.refreshStatus(catalogURL: catalogURL)
            }
        }
        .sheet(isPresented: $showAuthSheet) {
            ThemeHubAuthSheet(catalogURL: cloud.activeCatalogURL, palette: palette) { _ in
                Task { await cloud.refreshStatus(catalogURL: cloud.activeCatalogURL) }
            }
        }
        .confirmationDialog("清空云空间快照？", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("清空云端快照", role: .destructive) {
                Task { _ = try? await cloud.deleteCloudSnapshot() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅删除云端存储的同步快照，不影响本机已保存的书架与笔记。")
        }
    }
}

private struct GuanyeCloudSpaceBody: View {
    let cloud: GuanyeCloudSpaceService
    let hubUser: ThemeStoreHubUser?
    let palette: AppSkinPalette
    let copiedWorkspaceLink: Bool
    let onOpenAuth: () -> Void
    let onUpload: () -> Void
    let onDownloadMerge: () -> Void
    let onCopyWorkspaceURL: () -> Void
    let onRequestDelete: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                accountCard
                if hubUser != nil {
                    syncStatusCard
                    actionsCard
                }
                desktopWorkspaceCard
            }
            .padding(16)
        }
    }

    private var accountCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "cloud.fill")
                    .font(.title3)
                    .foregroundStyle(palette.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(hubUser?.displayName ?? "未登录观页云账号")
                        .font(.headline)
                        .foregroundStyle(palette.inkPrimary)
                    Text(hubUser?.email ?? "使用邮箱验证码登录，与主题广场、书荒书单同一账号")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                }
                Spacer()
                Button(hubUser == nil ? "登录" : "账号", action: onOpenAuth)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 36)
                    .background(palette.accent, in: Capsule())
                    .buttonStyle(.plain)
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18)
    }

    private var syncStatusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("云端快照概览")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                if cloud.isBusy {
                    ProgressView().scaleEffect(0.8).tint(palette.accent)
                }
            }

            if let status = cloud.status, status.hasSnapshot, let summary = status.summary {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    statTile("书架藏书", value: "\(summary.booksCount) 册")
                    statTile("划线笔记", value: "\(summary.notesCount) 条")
                    statTile("同步书源", value: "\(summary.sourcesCount) 个")
                    statTile("AI 档案", value: "\(summary.aiArchivesCount) 册")
                }

                HStack {
                    Text("设备：\(status.deviceName ?? "观页 App")")
                    Spacer()
                    if let bytes = status.payloadBytes {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
                    }
                }
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
            } else {
                Text("云空间尚无快照，点击下方「立即上传到云空间」即可开启零配置跨端同步。")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            }

            if let banner = cloud.statusBanner {
                Text(banner)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.accent)
            }
            if let err = cloud.errorMessage {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18)
    }

    private func statTile(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundStyle(palette.inkPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var actionsCard: some View {
        VStack(spacing: 10) {
            Button(action: onUpload) {
                Label("立即上传到云空间", systemImage: "icloud.and.arrow.up.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
            .disabled(cloud.isBusy)

            Button(action: onDownloadMerge) {
                Label("从云空间拉取并智能合并", systemImage: "icloud.and.arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(palette.cardElevated, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(cloud.isBusy || !(cloud.status?.hasSnapshot ?? false))

            if cloud.status?.hasSnapshot == true {
                Button("清空云端快照", role: .destructive, action: onRequestDelete)
                    .font(.caption.weight(.medium))
                    .padding(.top, 4)
                    .disabled(cloud.isBusy)
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18)
    }

    private var desktopWorkspaceCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("电脑网页工作台", systemImage: "desktopcomputer")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
            Text("在 Mac / Windows 浏览器打开 themes.huaiju.xyz 切至「云空间」标签，即可在线查阅书架进度、搜索划线批注并一键导出 Markdown。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
            Button(action: onCopyWorkspaceURL) {
                Label(copiedWorkspaceLink ? "已复制网页工作台地址" : "复制网页工作台地址", systemImage: copiedWorkspaceLink ? "checkmark" : "doc.on.doc")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
                    .background(palette.accent.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 18)
    }
}
