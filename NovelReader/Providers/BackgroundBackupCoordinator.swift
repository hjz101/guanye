import Foundation
import Observation
import SwiftData
import SwiftUI
import UIKit

/// Identifies which backup / sync channel is currently executing in the background.
enum BackgroundBackupChannel: String, Sendable, Equatable {
    case webdav
    case local
    case cloudSpace
    case iCloud
}

/// Snapshot of the currently active background backup job shown in the floating Liquid Glass pill.
struct BackgroundBackupBannerState: Equatable, Sendable {
    let channel: BackgroundBackupChannel
    let title: String
    let detail: String
    /// Determinate fraction in `0...1` when available (e.g. WebDAV), or `nil` for indeterminate tasks.
    let fraction: Double?
    let canCancel: Bool
}

/// App-wide coordinator that decouples WebDAV, Local Time Machine, Guanye Cloud Space, and iCloud
/// backup/restore tasks from individual SwiftUI view lifecycles.
///
/// Users can navigate back to Bookshelf, Reader, or any other tab while a backup continues running
/// safely with iOS `UIBackgroundTask` protection, a dismissible Liquid Glass status pill, and
/// automatic completion/failure toast notifications.
@MainActor
@Observable
final class BackgroundBackupCoordinator {
    static let shared = BackgroundBackupCoordinator()

    // MARK: - WebDAV Persistent State

    private(set) var webdavIsBusy: Bool = false
    private(set) var webdavAction: String? = nil
    private(set) var webdavProgress: WebDAVSyncProgress? = nil
    private(set) var webdavStatusMessage: String? = nil
    private(set) var webdavHasConflictError: Bool = false
    private(set) var webdavLastTestPassed: Bool? = nil

    // MARK: - Local Backup Persistent State

    private(set) var localIsBusy: Bool = false
    private(set) var localWorkingStatus: String = ""
    private(set) var localLastAlertMessage: String? = nil
    private(set) var localAlertToken: Int = 0
    /// Holds a finished `.guanyebackup` URL waiting for the user to save via `.fileExporter`
    /// if they navigated away from Time Machine while the archive was packing.
    private(set) var pendingLocalExportURL: URL? = nil
    private(set) var pendingLocalExportToken: Int = 0

    // MARK: - Guanye Cloud Space & iCloud Persistent Tracking

    private(set) var cloudSpaceIsBusy: Bool = false
    private(set) var cloudSpaceDetail: String = ""
    private(set) var iCloudIsBusy: Bool = false
    private(set) var iCloudDetail: String = ""

    // MARK: - Visibility & Floating Pill Control

    /// Channels whose dedicated settings page is currently on screen; suppress redundant floating pill
    /// for a channel while the user is looking directly at its own page.
    private(set) var visibleChannels: Set<BackgroundBackupChannel> = []
    private(set) var isPillDismissedForCurrentRun: Bool = false

    @ObservationIgnored private var webdavTask: Task<Void, Never>?
    @ObservationIgnored private var localTask: Task<Void, Never>?
    @ObservationIgnored private var cloudSpaceTask: Task<Void, Never>?
    @ObservationIgnored private var iCloudTask: Task<Void, Never>?
    @ObservationIgnored private var activeBackgroundTaskIDs: [BackgroundBackupChannel: UIBackgroundTaskIdentifier] = [:]

    /// Injectable toast emitter for tests; defaults to `LegadoUIBridge.shared.showToast`.
    @ObservationIgnored var toastHandler: @MainActor (String, Bool) -> Void = { message, isLong in
        LegadoUIBridge.shared.showToast(message, long: isLong)
    }

    init() {}

    // MARK: - Page Visibility Registration

    func setChannelVisible(_ channel: BackgroundBackupChannel, visible: Bool) {
        if visible {
            visibleChannels.insert(channel)
        } else {
            visibleChannels.remove(channel)
        }
    }

    func dismissFloatingPill() {
        isPillDismissedForCurrentRun = true
    }

    func consumePendingLocalExportURL() -> URL? {
        guard let url = pendingLocalExportURL else { return nil }
        pendingLocalExportURL = nil
        return url
    }

    func clearLocalAlertMessage() {
        localLastAlertMessage = nil
    }

    // MARK: - Unified Active Banner State

    var isAnyBackupRunning: Bool {
        webdavIsBusy || localIsBusy || cloudSpaceIsBusy || iCloudIsBusy
    }

    /// Returns the active background banner to display on other pages, or `nil` when nothing is running,
    /// the user dismissed the pill for this run, or the user is already viewing that backup's own page.
    var activeFloatingBanner: BackgroundBackupBannerState? {
        guard !isPillDismissedForCurrentRun else { return nil }
        if webdavIsBusy, !visibleChannels.contains(.webdav) {
            let p = webdavProgress
            let title: String
            switch webdavAction {
            case "restore": title = "WebDAV 后台恢复中"
            case "test": title = "WebDAV 连接检测中"
            default: title = "WebDAV 后台备份中"
            }
            let detail: String
            if let p {
                let counter = p.stageTotal > 0 ? " (\(p.stageCompleted)/\(p.stageTotal))" : ""
                detail = "\(p.currentItem)\(counter)"
            } else {
                detail = "正在后台同步…"
            }
            return BackgroundBackupBannerState(
                channel: .webdav,
                title: title,
                detail: detail,
                fraction: p.map { min(max($0.overallFraction, 0), 1) },
                canCancel: true
            )
        }
        if localIsBusy, !visibleChannels.contains(.local) {
            return BackgroundBackupBannerState(
                channel: .local,
                title: "本地备份打包中",
                detail: localWorkingStatus.isEmpty ? "正在后台写入时光机快照…" : localWorkingStatus,
                fraction: nil,
                canCancel: false
            )
        }
        if cloudSpaceIsBusy, !visibleChannels.contains(.cloudSpace) {
            return BackgroundBackupBannerState(
                channel: .cloudSpace,
                title: "观页云空间同步中",
                detail: cloudSpaceDetail.isEmpty ? "正在后台传输快照…" : cloudSpaceDetail,
                fraction: nil,
                canCancel: false
            )
        }
        if iCloudIsBusy, !visibleChannels.contains(.iCloud) {
            return BackgroundBackupBannerState(
                channel: .iCloud,
                title: "iCloud 后台同步中",
                detail: iCloudDetail.isEmpty ? "正在后台合并进度…" : iCloudDetail,
                fraction: nil,
                canCancel: false
            )
        }
        return nil
    }

    // MARK: - iOS Background Execution Assertion

    private func beginOSBackgroundTask(for channel: BackgroundBackupChannel, name: String) {
        endOSBackgroundTask(for: channel)
        let id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                switch channel {
                case .webdav: self.webdavTask?.cancel()
                case .local: self.localTask?.cancel()
                case .cloudSpace: self.cloudSpaceTask?.cancel()
                case .iCloud: self.iCloudTask?.cancel()
                }
                self.endOSBackgroundTask(for: channel)
            }
        }
        if id != .invalid {
            activeBackgroundTaskIDs[channel] = id
        }
    }

    private func endOSBackgroundTask(for channel: BackgroundBackupChannel) {
        guard let id = activeBackgroundTaskIDs.removeValue(forKey: channel), id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
    }

    private func notifyIfAway(from channel: BackgroundBackupChannel, message: String, long: Bool = false) {
        guard !visibleChannels.contains(channel) else { return }
        toastHandler(message, long)
    }

    // MARK: - WebDAV Background Operations

    func cancelWebDAVTask() {
        webdavTask?.cancel()
    }

    func startWebDAVTest(configStore: WebDAVConfigStore = .shared) {
        guard !webdavIsBusy else { return }
        configStore.flushCredentials()
        isPillDismissedForCurrentRun = false
        webdavIsBusy = true
        webdavAction = "test"
        webdavHasConflictError = false
        webdavProgress = WebDAVSyncProgress(phase: .queuing, currentItem: "正在检测 WebDAV 连通性…", overallFraction: 0.4)
        webdavStatusMessage = nil

        let snapshot = configStore.snapshot
        beginOSBackgroundTask(for: .webdav, name: "com.novelreader.webdav.test")
        webdavTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.webdavIsBusy = false
                self.webdavAction = nil
                self.webdavProgress = nil
                self.webdavTask = nil
                self.endOSBackgroundTask(for: .webdav)
            }
            let service = WebDAVSyncService(config: snapshot)
            do {
                let message = try await service.testConnection()
                self.webdavStatusMessage = message
                self.webdavLastTestPassed = true
                self.notifyIfAway(from: .webdav, message: message, long: false)
            } catch is CancellationError {
                self.webdavStatusMessage = "已取消连接测试"
            } catch {
                self.webdavLastTestPassed = false
                let msg = "测试失败：\(error.localizedDescription)"
                self.webdavStatusMessage = msg
                self.notifyIfAway(from: .webdav, message: msg, long: true)
            }
        }
    }

    func startWebDAVBackup(
        modelContext: ModelContext,
        configStore: WebDAVConfigStore = .shared,
        mergeOnConflict: Bool = false,
        forceOverwrite: Bool = true
    ) {
        guard !webdavIsBusy else { return }
        configStore.flushCredentials()
        isPillDismissedForCurrentRun = false
        webdavIsBusy = true
        webdavAction = "backup"
        webdavHasConflictError = false
        webdavProgress = WebDAVSyncProgress(phase: .queuing, currentItem: "正在检查增量变更…", overallFraction: 0.02)
        webdavStatusMessage = nil

        let snapshot = configStore.snapshot
        let scope = configStore.backupScope
        beginOSBackgroundTask(for: .webdav, name: "com.novelreader.webdav.backup")
        webdavTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.webdavIsBusy = false
                self.webdavAction = nil
                self.webdavProgress = nil
                self.webdavTask = nil
                self.endOSBackgroundTask(for: .webdav)
            }
            let service = WebDAVSyncService(config: snapshot)
            do {
                let payload: NovelReaderBackupPayload
                if mergeOnConflict {
                    payload = try await service.syncCurrentSnapshotWithMerge(
                        from: modelContext,
                        scope: scope,
                        onDetailedProgress: { [weak self] p in self?.webdavProgress = p }
                    )
                } else {
                    // Default manual backup: incremental upload with local overwriting cloud directly
                    // (no forced cloud-to-local restore before upload).
                    payload = try await service.uploadCurrentSnapshot(
                        from: modelContext,
                        scope: scope,
                        forceOverwrite: forceOverwrite,
                        incremental: true,
                        onDetailedProgress: { [weak self] p in self?.webdavProgress = p }
                    )
                }
                configStore.lastBackupDate = .now
                let hadWarnings = self.webdavProgress?.hasWarnings ?? false
                self.webdavLastTestPassed = !hadWarnings
                let completed = self.webdavProgress?.completedStages ?? []
                if hadWarnings {
                    let headline = self.webdavProgress?.currentItem ?? "备份未完整（存在跳过或失败的本地书籍）"
                    let details = completed.isEmpty ? "" : "\n" + completed.map { "• \($0)" }.joined(separator: "\n")
                    self.webdavStatusMessage = "\(headline)，请勿删除本地原文件：\(details)"
                    self.notifyIfAway(from: .webdav, message: "WebDAV 后台备份完成（有跳过项）：\(headline)", long: true)
                } else if !completed.isEmpty {
                    self.webdavStatusMessage = "备份成功：\n" + completed.map { "• \($0)" }.joined(separator: "\n")
                    self.notifyIfAway(from: .webdav, message: "WebDAV 后台备份已完成（\(payload.books.count) 本书进度）", long: false)
                } else {
                    self.webdavStatusMessage = "备份成功：已上传 \(payload.books.count) 本书进度、\(payload.notes.count) 条批注、\(payload.bookSources.count) 条书源、\(payload.themes?.customPacks.count ?? 0) 套主题。"
                    self.notifyIfAway(from: .webdav, message: "WebDAV 后台备份已完成（\(payload.books.count) 本书进度）", long: false)
                }
            } catch is CancellationError {
                self.webdavStatusMessage = "已取消本次备份"
                self.notifyIfAway(from: .webdav, message: "已取消 WebDAV 后台备份", long: false)
            } catch {
                let msg = error.localizedDescription
                self.webdavHasConflictError = msg.contains("412") || msg.contains("云端") || msg.contains("变更")
                self.webdavStatusMessage = "备份失败：\(msg)"
                self.notifyIfAway(from: .webdav, message: "WebDAV 后台备份失败：\(msg)", long: true)
            }
        }
    }

    func startWebDAVRestore(
        modelContext: ModelContext,
        configStore: WebDAVConfigStore = .shared
    ) {
        guard !webdavIsBusy else { return }
        configStore.flushCredentials()
        isPillDismissedForCurrentRun = false
        webdavIsBusy = true
        webdavAction = "restore"
        webdavHasConflictError = false
        webdavProgress = WebDAVSyncProgress(phase: .downloadingSnapshot, currentItem: "正在拉取云端备份…", overallFraction: 0.05)
        webdavStatusMessage = nil

        let snapshot = configStore.snapshot
        let scope = configStore.backupScope
        beginOSBackgroundTask(for: .webdav, name: "com.novelreader.webdav.restore")
        webdavTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.webdavIsBusy = false
                self.webdavAction = nil
                self.webdavProgress = nil
                self.webdavTask = nil
                self.endOSBackgroundTask(for: .webdav)
            }
            let service = WebDAVSyncService(config: snapshot)
            do {
                let summary = try await service.restoreBackup(
                    into: modelContext,
                    scope: scope,
                    onDetailedProgress: { [weak self] p in self?.webdavProgress = p }
                )
                self.webdavLastTestPassed = true
                var msg = "恢复完成：更新 \(summary.booksUpdated) 本进度、新增 \(summary.booksAdded) 本书（含本地书原文件 \(summary.localBooksRestored) 本）、合并 \(summary.bookmarksAdded) 条书签、\(summary.notesAdded) 条批注、\(summary.sessionsAdded) 条阅读记录、\(summary.sourcesMerged) 条书源、\(summary.rulesMerged) 条净化规则、\(summary.themesMerged) 套自定义主题。"
                if !summary.localBooksRequiringImport.isEmpty {
                    msg += " 以下本地书籍云端未存原文件，需手动导入：" + summary.localBooksRequiringImport.joined(separator: "、") + "。"
                }
                if summary.pendingTXTRecoveries > 0 {
                    msg += " \(summary.pendingTXTRecoveries) 份 TXT 定位已保留在待恢复定位中。"
                }
                self.webdavStatusMessage = msg
                self.notifyIfAway(from: .webdav, message: "WebDAV 后台恢复完成（更新 \(summary.booksUpdated) 本，新增 \(summary.booksAdded) 本）", long: false)
            } catch is CancellationError {
                self.webdavStatusMessage = "已取消本次恢复"
                self.notifyIfAway(from: .webdav, message: "已取消 WebDAV 后台恢复", long: false)
            } catch {
                let msg = "恢复失败：\(error.localizedDescription)"
                self.webdavStatusMessage = msg
                self.notifyIfAway(from: .webdav, message: "WebDAV 后台\(msg)", long: true)
            }
        }
    }

    // MARK: - Local Backup & Time Machine Background Operations

    func startLocalBackup(
        scope: WebDAVBackupScope,
        password: String?,
        openFilesExporterAfter: Bool,
        modelContext: ModelContext,
        settings: ReaderSettingsStore,
        themeManager: ThemeManager,
        service: LocalBackupSnapshotService = .shared
    ) {
        guard !localIsBusy else { return }
        isPillDismissedForCurrentRun = false
        localIsBusy = true
        localWorkingStatus = scope.localBooks ? "正在打包全量数据与本地书…" : "正在打包本地备份…"
        beginOSBackgroundTask(for: .local, name: "com.novelreader.local.backup")

        localTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.localIsBusy = false
                self.localWorkingStatus = ""
                self.localTask = nil
                self.endOSBackgroundTask(for: .local)
            }
            do {
                let result = try await service.createFullBackupAsync(
                    scope: scope,
                    label: scope.localBooks ? "full" : "lite",
                    password: password,
                    modelContext: modelContext,
                    settings: settings,
                    themeManager: themeManager
                )
                let sizeText = ByteCountFormatter.string(fromByteCount: result.fileSizeBytes, countStyle: .file)
                if openFilesExporterAfter {
                    self.pendingLocalExportURL = result.fileURL
                    self.pendingLocalExportToken &+= 1
                    if !result.skippedOversizedLocalBookTitles.isEmpty {
                        self.emitLocalResult(
                            "部分超大本地书（单本 > 55 MB 或累计 > 200 MB）已跳过：\(result.skippedOversizedLocalBookTitles.joined(separator: "、"))。其余内容已准备保存。"
                        )
                    }
                    if !self.visibleChannels.contains(.local) {
                        self.toastHandler("本地备份已打包完成（\(sizeText)），返回「时光机」即可保存到文件", true)
                    }
                } else {
                    var msg = "已创建应用内备份：\(result.fileURL.lastPathComponent)（\(sizeText)）"
                    if result.mirroredToAuthorizedFolder {
                        msg += "，并已自动同步到「\(service.authorizedFolderDisplayName)」"
                    } else if let mirrorErr = result.mirrorErrorMessage {
                        msg += "（自动同步到授权目录失败：\(mirrorErr)）"
                    }
                    if !result.skippedOversizedLocalBookTitles.isEmpty {
                        msg += "。已跳过超大本地书：\(result.skippedOversizedLocalBookTitles.joined(separator: "、"))"
                    }
                    self.emitLocalResult(msg)
                    self.notifyIfAway(from: .local, message: "本地后台备份已完成（\(sizeText)）", long: false)
                }
            } catch {
                self.emitLocalResult(error.localizedDescription)
                self.notifyIfAway(from: .local, message: "本地后台备份失败：\(error.localizedDescription)", long: true)
            }
        }
    }

    func startLocalAuthorizedFolderSync(
        scope: WebDAVBackupScope,
        password: String?,
        modelContext: ModelContext,
        settings: ReaderSettingsStore,
        themeManager: ThemeManager,
        service: LocalBackupSnapshotService = .shared
    ) {
        guard !localIsBusy else { return }
        isPillDismissedForCurrentRun = false
        localIsBusy = true
        localWorkingStatus = "正在同步到授权目录…"
        beginOSBackgroundTask(for: .local, name: "com.novelreader.local.syncFolder")

        localTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.localIsBusy = false
                self.localWorkingStatus = ""
                self.localTask = nil
                self.endOSBackgroundTask(for: .local)
            }
            do {
                if let latest = service.snapshots.first {
                    let savedName = try await service.syncFileToAuthorizedFolderAsync(latest.url)
                    let msg = "已将最新备份「\(savedName)」同步到「\(service.authorizedFolderDisplayName)」。"
                    self.emitLocalResult(msg)
                    self.notifyIfAway(from: .local, message: msg, long: false)
                } else {
                    let result = try await service.createFullBackupAsync(
                        scope: scope,
                        label: scope.localBooks ? "full" : "lite",
                        password: password,
                        modelContext: modelContext,
                        settings: settings,
                        themeManager: themeManager
                    )
                    let msg: String
                    if result.mirroredToAuthorizedFolder {
                        msg = "已新建备份并同步到「\(service.authorizedFolderDisplayName)」：\(result.fileURL.lastPathComponent)"
                    } else {
                        let savedName = try await service.syncFileToAuthorizedFolderAsync(result.fileURL)
                        msg = "已新建备份并同步到「\(service.authorizedFolderDisplayName)」：\(savedName)"
                    }
                    self.emitLocalResult(msg)
                    self.notifyIfAway(from: .local, message: "已同步本地备份到「\(service.authorizedFolderDisplayName)」", long: false)
                }
            } catch {
                let msg = "同步到授权目录失败：\(error.localizedDescription)"
                self.emitLocalResult(msg)
                self.notifyIfAway(from: .local, message: msg, long: true)
            }
        }
    }

    private func emitLocalResult(_ message: String) {
        localLastAlertMessage = message
        localAlertToken &+= 1
    }

    // MARK: - Guanye Cloud Space Background Operations

    func startCloudSpaceUpload(
        modelContext: ModelContext,
        cloud: GuanyeCloudSpaceService = .shared
    ) {
        guard !cloudSpaceIsBusy && !cloud.isBusy else { return }
        isPillDismissedForCurrentRun = false
        cloudSpaceIsBusy = true
        cloudSpaceDetail = "正在上传书架、笔记与书源快照…"
        beginOSBackgroundTask(for: .cloudSpace, name: "com.novelreader.cloudspace.upload")

        cloudSpaceTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.cloudSpaceIsBusy = false
                self.cloudSpaceDetail = ""
                self.cloudSpaceTask = nil
                self.endOSBackgroundTask(for: .cloudSpace)
            }
            do {
                try await cloud.uploadCurrentSnapshot(modelContext: modelContext)
                let summary = cloud.statusBanner ?? "观页云空间后台备份已完成"
                self.notifyIfAway(from: .cloudSpace, message: summary, long: false)
            } catch {
                self.notifyIfAway(from: .cloudSpace, message: "观页云空间上传失败：\(error.localizedDescription)", long: true)
            }
        }
    }

    func startCloudSpaceDownloadMerge(
        modelContext: ModelContext,
        cloud: GuanyeCloudSpaceService = .shared
    ) {
        guard !cloudSpaceIsBusy && !cloud.isBusy else { return }
        isPillDismissedForCurrentRun = false
        cloudSpaceIsBusy = true
        cloudSpaceDetail = "正在拉取云端快照并智能合并…"
        beginOSBackgroundTask(for: .cloudSpace, name: "com.novelreader.cloudspace.download")

        cloudSpaceTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.cloudSpaceIsBusy = false
                self.cloudSpaceDetail = ""
                self.cloudSpaceTask = nil
                self.endOSBackgroundTask(for: .cloudSpace)
            }
            do {
                _ = try await cloud.downloadAndMergeSnapshot(into: modelContext)
                let summary = cloud.statusBanner ?? "观页云空间后台合并完成"
                self.notifyIfAway(from: .cloudSpace, message: summary, long: false)
            } catch {
                self.notifyIfAway(from: .cloudSpace, message: "观页云空间拉取失败：\(error.localizedDescription)", long: true)
            }
        }
    }

    // MARK: - iCloud CloudKit Background Operations

    func startICloudSync(
        modelContext: ModelContext,
        syncService: CloudKitSyncService = .shared
    ) {
        guard !iCloudIsBusy && !syncService.isSyncing else { return }
        isPillDismissedForCurrentRun = false
        iCloudIsBusy = true
        iCloudDetail = "正在与 iCloud 私有数据库同步…"
        beginOSBackgroundTask(for: .iCloud, name: "com.novelreader.icloud.sync")

        iCloudTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.iCloudIsBusy = false
                self.iCloudDetail = ""
                self.iCloudTask = nil
                self.endOSBackgroundTask(for: .iCloud)
            }
            await syncService.syncNow(modelContext: modelContext)
            let msg = syncService.lastMessage.isEmpty ? "iCloud 后台同步已完成" : "iCloud：\(syncService.lastMessage)"
            self.notifyIfAway(from: .iCloud, message: msg, long: false)
        }
    }

    // MARK: - Test Support

    #if DEBUG
    func setStateForTesting(
        webdavIsBusy: Bool = false,
        webdavAction: String? = nil,
        webdavProgress: WebDAVSyncProgress? = nil,
        localIsBusy: Bool = false,
        localWorkingStatus: String = "",
        pendingLocalExportURL: URL? = nil,
        cloudSpaceIsBusy: Bool = false,
        iCloudIsBusy: Bool = false
    ) {
        self.webdavIsBusy = webdavIsBusy
        self.webdavAction = webdavAction
        self.webdavProgress = webdavProgress
        self.localIsBusy = localIsBusy
        self.localWorkingStatus = localWorkingStatus
        self.pendingLocalExportURL = pendingLocalExportURL
        self.cloudSpaceIsBusy = cloudSpaceIsBusy
        self.iCloudIsBusy = iCloudIsBusy
        self.isPillDismissedForCurrentRun = false
    }
    #endif
}

// MARK: - Floating Liquid Glass Background Backup Pill (MainTabView Overlay)

struct BackgroundBackupFloatingPillOverlay: View {
    @Environment(\.appPrivacyLocked) private var appPrivacyLocked
    let palette: AppSkinPalette
    @State private var coordinator = BackgroundBackupCoordinator.shared

    var body: some View {
        if !appPrivacyLocked, let banner = coordinator.activeFloatingBanner {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                    .tint(palette.accent)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(banner.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)
                        if let fraction = banner.fraction {
                            Text("\(Int((fraction * 100).rounded()))%")
                                .font(.caption2.monospacedDigit().weight(.bold))
                                .foregroundStyle(palette.accent)
                        }
                    }
                    Text(banner.detail)
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button {
                    withAnimation(AppMotion.snappy) {
                        coordinator.dismissFloatingPill()
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(palette.inkMuted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("收起后台备份提示")
            }
            .padding(.leading, 14)
            .padding(.trailing, 4)
            .frame(minHeight: 46)
            .frame(maxWidth: 360)
            .liquidGlassSurface(palette, in: Capsule(), interactive: true)
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
