import SwiftData
import SwiftUI

/// Settings screen for iCloud (CloudKit Private Database) cross-device reading sync.
struct CloudKitSyncSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager

    @State private var syncService = CloudKitSyncService.shared
    @State private var backupCoordinator = BackgroundBackupCoordinator.shared

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                statusCard
                syncToggleCard
                infoCard
            }
            .padding(18)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("iCloud 跨设备同步")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .onAppear {
            backupCoordinator.setChannelVisible(.iCloud, visible: true)
        }
        .onDisappear {
            backupCoordinator.setChannelVisible(.iCloud, visible: false)
        }
        .task {
            await syncService.refreshAccountStatus()
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: syncService.isAccountAvailable ? "icloud.fill" : "icloud.slash")
                    .font(.title2)
                    .foregroundStyle(syncService.isAccountAvailable ? palette.accent : palette.inkMuted)
                VStack(alignment: .leading, spacing: 2) {
                    Text(syncService.accountStatusText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    if let last = syncService.lastSyncAt {
                        Text("上次同步：\(last.formatted(date: .abbreviated, time: .shortened)) · \(syncService.lastSyncedCount) 册")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                    } else if !syncService.hasCloudKitEntitlement {
                        Text("未签名 / 自签安装包无法启用 Apple CloudKit 容器，已安全降级为本地模式")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                    } else {
                        Text("通过你的私有 iCloud 数据库增量同步进度与分组")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                    }
                }
                Spacer()
            }

            if !syncService.lastMessage.isEmpty {
                Text(syncService.lastMessage)
                    .font(.caption)
                    .foregroundStyle(palette.accent)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if syncService.hasCloudKitEntitlement {
                Button {
                    backupCoordinator.startICloudSync(modelContext: modelContext, syncService: syncService)
                } label: {
                    HStack(spacing: 8) {
                        if syncService.isSyncing {
                            ProgressView().tint(palette.primaryButtonFg)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath.icloud")
                        }
                        Text(syncService.isSyncing ? "正在同步…" : "立即同步")
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                .disabled(syncService.isSyncing || !syncService.isAccountAvailable)
            } else {
                NavigationLink {
                    WebDAVSettingsView()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "externaldrive.badge.icloud")
                        Text("改用 WebDAV 云备份（支持所有签名）")
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
            }
        }
        .padding(16)
        .groupedStudyCard(palette)
    }

    private var syncToggleCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $syncService.isEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("自动后台增量同步")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text(syncService.hasCloudKitEntitlement
                         ? "返回前台或切换设备时自动合并最新阅读进度、书架分组与置顶状态"
                         : "需要包含 CloudKit 权限的开发者签名或 App Store 安装包方可开启")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                }
            }
            .tint(palette.accent)
            .disabled(!syncService.hasCloudKitEntitlement)
        }
        .padding(16)
        .groupedStudyCard(palette)
    }

    private var infoCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("同步说明", systemImage: "info.circle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)
            Text("• 仅使用你的个人 iCloud Private Database，不经过任何第三方服务器。\n• 按「书名 + 作者」确定性匹配，跨 iPhone / iPad 自动取最新阅读时间戳合并进度。\n• 若使用自签名未包含 iCloud 权限的 IPA，将安全降级为本地模式，不影响离线使用与 WebDAV 备份。")
                .font(.caption)
                .foregroundStyle(palette.inkMuted)
                .lineSpacing(4)
        }
        .padding(14)
        .groupedStudyCard(palette)
    }
}
