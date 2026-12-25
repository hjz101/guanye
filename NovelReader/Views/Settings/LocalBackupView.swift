import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Local Backup & Time Machine View

struct LocalBackupTimeMachineView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    @State private var service = LocalBackupSnapshotService.shared
    @State private var scope = WebDAVBackupScope.all
    @State private var isScopeExpanded = false
    @State private var backupPassword = ""
    @State private var restorePassword = ""

    @State private var isWorking = false
    @State private var workingStatus = ""
    @State private var localBooksCount = 0
    @State private var localBooksSizeText = ""

    @State private var exportDocument: LocalBackupFileDocument?
    @State private var exportDefaultFilename = "guanye_backup.guanyebackup"
    @State private var showFileExporter = false
    @State private var showFileImporter = false

    @State private var pendingPreview: BackupRestoreDiffPreview?
    @State private var passwordPromptTarget: LocalBackupFileInfo?
    @State private var deleteTarget: LocalBackupFileInfo?
    @State private var alertMessage: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                LocalBackupActionCard(
                    scope: $scope,
                    isScopeExpanded: $isScopeExpanded,
                    backupPassword: $backupPassword,
                    isWorking: isWorking,
                    workingStatus: workingStatus,
                    localBooksCount: localBooksCount,
                    localBooksSizeText: localBooksSizeText,
                    palette: palette,
                    onBackupAndExport: { startFullBackup(openFilesExporterAfter: true) },
                    onImportFromFile: { showFileImporter = true },
                    onBackupInAppOnly: { startFullBackup(openFilesExporterAfter: false) }
                )
                LocalBackupAuthorizedFolderCard(
                    service: service,
                    isWorking: isWorking,
                    palette: palette,
                    onSyncNow: { syncLatestToAuthorizedFolder() },
                    onMessage: { alertMessage = $0 }
                )
                LocalBackupSnapshotListCard(
                    snapshots: service.snapshots,
                    palette: palette,
                    onExport: { exportExistingSnapshot($0) },
                    onRestore: { item in
                        if item.isEncrypted {
                            passwordPromptTarget = item
                        } else {
                            previewBackup(item, password: nil)
                        }
                    },
                    onDelete: { deleteTarget = $0 }
                )
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("本地备份与时光机")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            service.refreshSnapshots()
        }
        .task {
            await loadLocalBooksEstimate()
        }
        .fileExporter(
            isPresented: $showFileExporter,
            document: exportDocument,
            contentType: .guanyeBackup,
            defaultFilename: exportDefaultFilename
        ) { result in
            exportDocument = nil
            switch result {
            case .success(let savedURL):
                alertMessage = "已将备份保存到本地文件：\(savedURL.lastPathComponent)"
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError {
                    alertMessage = "保存到本地文件失败：\(error.localizedDescription)"
                }
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.guanyeBackup, .zip, .data],
            allowsMultipleSelection: false
        ) { result in
            handleImportedFileResult(result)
        }
        .alert("本地备份提示", isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
        .alert("输入解密口令", isPresented: Binding(
            get: { passwordPromptTarget != nil },
            set: { if !$0 { passwordPromptTarget = nil; restorePassword = "" } }
        )) {
            SecureField("请输入备份口令", text: $restorePassword)
            Button("取消", role: .cancel) {
                passwordPromptTarget = nil
                restorePassword = ""
            }
            Button("验证并预览") {
                if let item = passwordPromptTarget {
                    previewBackup(item, password: restorePassword)
                }
                passwordPromptTarget = nil
            }
        } message: {
            Text("该 `.guanyebackup` 备份已使用 AES-GCM 加密，请输入口令查看差异预览。")
        }
        .alert("确认删除本地快照？", isPresented: Binding(
            get: { deleteTarget != nil },
            set: { if !$0 { deleteTarget = nil } }
        )) {
            Button("删除", role: .destructive) {
                if let target = deleteTarget {
                    deleteTarget = nil
                    do {
                        try service.deleteSnapshot(target)
                    } catch {
                        alertMessage = error.localizedDescription
                    }
                }
            }
            Button("取消", role: .cancel) {
                deleteTarget = nil
            }
        } message: {
            if let target = deleteTarget {
                Text("将从应用内移除「\(target.fileName)」（已导出到系统「文件」App 的副本不受影响）。")
            }
        }
        .confirmationDialog(
            "确认恢复本地备份？",
            isPresented: Binding(
                get: { pendingPreview != nil },
                set: { if !$0 { pendingPreview = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let preview = pendingPreview {
                Button("创建安全点并立即恢复") {
                    runRestore(preview: preview)
                }
            }
            Button("取消", role: .cancel) {
                pendingPreview = nil
                restorePassword = ""
            }
        } message: {
            if let preview = pendingPreview {
                Text("\(preview.summaryText)\n恢复前将自动为当前状态创建安全点快照。")
            }
        }
    }

    // MARK: - Actions

    private func loadLocalBooksEstimate() async {
        let shelfBooks = (try? modelContext.fetch(FetchDescriptor<Book>()))?.filter(\.isInBookshelf) ?? []
        let localIDs = shelfBooks
            .filter { WebDAVSyncService.isLocalBookSourceType($0.sourceTypeRaw) }
            .map(\.id)
        localBooksCount = localIDs.count
        guard !localIDs.isEmpty else {
            localBooksSizeText = ""
            return
        }
        let totalBytes = await Task.detached(priority: .utility) { () -> Int64 in
            var sum: Int64 = 0
            for id in localIDs {
                let dir = WebDAVSyncService.localBookDirectory(for: id)
                sum += WebDAVSyncService.directorySizeBytes(at: dir)
            }
            return sum
        }.value
        localBooksSizeText = totalBytes > 0
            ? ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
            : ""
    }

    private func startFullBackup(openFilesExporterAfter: Bool) {
        guard !isWorking else { return }
        isWorking = true
        workingStatus = scope.localBooks ? "正在打包全量数据与本地书…" : "正在打包本地备份…"
        let selectedScope = scope
        let pwd = backupPassword.isEmpty ? nil : backupPassword
        Task { @MainActor in
            defer {
                isWorking = false
                workingStatus = ""
            }
            do {
                let result = try await service.createFullBackupAsync(
                    scope: selectedScope,
                    label: selectedScope.localBooks ? "full" : "lite",
                    password: pwd,
                    modelContext: modelContext,
                    settings: settings,
                    themeManager: themeManager
                )
                backupPassword = ""
                if openFilesExporterAfter {
                    exportDefaultFilename = result.fileURL.lastPathComponent
                    exportDocument = LocalBackupFileDocument(fileURL: result.fileURL)
                    showFileExporter = true
                    if !result.skippedOversizedLocalBookTitles.isEmpty {
                        alertMessage = "部分超大本地书（单本 > 55 MB 或累计 > 200 MB）已跳过：\(result.skippedOversizedLocalBookTitles.joined(separator: "、"))。其余内容已准备保存。"
                    }
                } else {
                    let sizeText = ByteCountFormatter.string(fromByteCount: result.fileSizeBytes, countStyle: .file)
                    var msg = "已创建应用内备份：\(result.fileURL.lastPathComponent)（\(sizeText)）"
                    if result.mirroredToAuthorizedFolder {
                        msg += "，并已自动同步到「\(service.authorizedFolderDisplayName)」"
                    } else if let mirrorErr = result.mirrorErrorMessage {
                        msg += "（自动同步到授权目录失败：\(mirrorErr)）"
                    }
                    if !result.skippedOversizedLocalBookTitles.isEmpty {
                        msg += "。已跳过超大本地书：\(result.skippedOversizedLocalBookTitles.joined(separator: "、"))"
                    }
                    alertMessage = msg
                }
            } catch {
                alertMessage = error.localizedDescription
            }
        }
    }

    private func syncLatestToAuthorizedFolder() {
        guard !isWorking else { return }
        isWorking = true
        workingStatus = "正在同步到授权目录…"
        let selectedScope = scope
        let pwd = backupPassword.isEmpty ? nil : backupPassword
        Task { @MainActor in
            defer {
                isWorking = false
                workingStatus = ""
            }
            do {
                if let latest = service.snapshots.first {
                    let savedName = try await service.syncFileToAuthorizedFolderAsync(latest.url)
                    alertMessage = "已将最新备份「\(savedName)」同步到「\(service.authorizedFolderDisplayName)」。"
                } else {
                    let result = try await service.createFullBackupAsync(
                        scope: selectedScope,
                        label: selectedScope.localBooks ? "full" : "lite",
                        password: pwd,
                        modelContext: modelContext,
                        settings: settings,
                        themeManager: themeManager
                    )
                    if result.mirroredToAuthorizedFolder {
                        alertMessage = "已新建备份并同步到「\(service.authorizedFolderDisplayName)」：\(result.fileURL.lastPathComponent)"
                    } else {
                        let savedName = try await service.syncFileToAuthorizedFolderAsync(result.fileURL)
                        alertMessage = "已新建备份并同步到「\(service.authorizedFolderDisplayName)」：\(savedName)"
                    }
                }
            } catch {
                alertMessage = "同步到授权目录失败：\(error.localizedDescription)"
            }
        }
    }

    private func exportExistingSnapshot(_ item: LocalBackupFileInfo) {
        exportDefaultFilename = item.fileName
        exportDocument = LocalBackupFileDocument(fileURL: item.url)
        showFileExporter = true
    }

    private func handleImportedFileResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let pickedURL = urls.first else { return }
            do {
                let importedURL = try service.importExternalBackupFile(from: pickedURL)
                if let info = service.snapshots.first(where: { $0.url.standardizedFileURL.path == importedURL.standardizedFileURL.path }) {
                    if info.isEncrypted {
                        passwordPromptTarget = info
                    } else {
                        previewBackup(info, password: nil)
                    }
                } else {
                    alertMessage = "已导入本地备份「\(importedURL.lastPathComponent)」，可在下方列表点击预览恢复。"
                }
            } catch {
                alertMessage = error.localizedDescription
            }
        case .failure(let error):
            if (error as NSError).code != NSUserCancelledError {
                alertMessage = "选择本地文件失败：\(error.localizedDescription)"
            }
        }
    }

    private func previewBackup(_ item: LocalBackupFileInfo, password: String?) {
        do {
            pendingPreview = try service.previewRestore(from: item.url, password: password)
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    private func runRestore(preview: BackupRestoreDiffPreview) {
        do {
            let summary = try service.restoreSnapshot(
                from: preview.fileURL,
                password: restorePassword.isEmpty ? nil : restorePassword,
                modelContext: modelContext,
                settings: settings,
                themeManager: themeManager
            )
            restorePassword = ""
            pendingPreview = nil
            alertMessage = summary.formattedMessage
        } catch {
            alertMessage = error.localizedDescription
        }
    }
}

// MARK: - Subviews (Keep Main View Body Compact & Stack-Safe)

private struct LocalBackupActionCard: View {
    @Binding var scope: WebDAVBackupScope
    @Binding var isScopeExpanded: Bool
    @Binding var backupPassword: String
    let isWorking: Bool
    let workingStatus: String
    let localBooksCount: Int
    let localBooksSizeText: String
    let palette: AppSkinPalette
    let onBackupAndExport: () -> Void
    let onImportFromFile: () -> Void
    let onBackupInAppOnly: () -> Void

    private var scopeSummaryPillText: String {
        if scope == .all { return "全量（含本地书）" }
        if scope.isFullSnapshot && !scope.localBooks { return "轻量（不含本地书）" }
        return "自定义 \(scope.enabledCount) 项"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "externaldrive.fill.badge.checkmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Text("全量本地备份（.guanyebackup）")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("已选 \(scope.enabledCount)/\(WebDAVBackupScope.totalCount) 项")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(palette.accent)
            }

            Text("打包书架进度、书源规则、笔记手帐、TTS 与排版设置、自定义主题、AI 伴读档案及可选本地书籍原文件，一键保存到系统「文件」App（我的 iPhone / iCloud 云盘）。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isScopeExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "checklist")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                    Text("选择备份内容模块")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    Text(scopeSummaryPillText)
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                    Image(systemName: isScopeExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isScopeExpanded {
                LocalBackupScopeSelector(
                    scope: $scope,
                    localBooksCount: localBooksCount,
                    localBooksSizeText: localBooksSizeText,
                    palette: palette
                )
            }

            SecureField("可选：设置 AES-GCM 加密口令（留空不加密）", text: $backupPassword)
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .disabled(isWorking)

            Button(action: onBackupAndExport) {
                HStack(spacing: 8) {
                    if isWorking {
                        ProgressView()
                            .tint(palette.primaryButtonFg)
                            .scaleEffect(0.85)
                    } else {
                        Image(systemName: "folder.badge.plus")
                    }
                    Text(isWorking ? workingStatus : "备份并保存到本地文件")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(palette.primaryButtonFg)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 44)
                .background(
                    (scope.isEmpty || isWorking) ? palette.accent.opacity(0.45) : palette.primaryButtonBg,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .disabled(scope.isEmpty || isWorking)

            HStack(spacing: 10) {
                Button(action: onImportFromFile) {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.arrow.down")
                        Text("从本地文件恢复")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.accent)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isWorking)

                Button(action: onBackupInAppOnly) {
                    HStack(spacing: 6) {
                        Image(systemName: "clock.arrow.circlepath")
                        Text("仅存应用内快照")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.inkPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(scope.isEmpty || isWorking)
            }
        }
        .padding(14)
        .groupedStudyCard(palette)
    }
}

private struct LocalBackupAuthorizedFolderCard: View {
    @Bindable var service: LocalBackupSnapshotService
    let isWorking: Bool
    let palette: AppSkinPalette
    let onSyncNow: () -> Void
    let onMessage: (String) -> Void

    @State private var showFolderPicker = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: service.hasAuthorizedFolder ? "folder.fill.badge.gearshape" : "folder.badge.questionmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Text("自动备份到指定本地目录")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                if service.hasAuthorizedFolder {
                    Text(service.autoMirrorToAuthorizedFolder ? "已开启" : "已暂停")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(service.autoMirrorToAuthorizedFolder ? palette.accent : palette.inkMuted)
                }
            }

            if service.hasAuthorizedFolder {
                VStack(alignment: .leading, spacing: 4) {
                    Text("授权目录：\(service.authorizedFolderDisplayName)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text(
                        service.lastExternalSyncAt.map {
                            "上次自动同步：\($0.formatted(date: .abbreviated, time: .shortened)) · 滚动保留最近 \(service.authorizedFolderRetentionCount) 份"
                        } ?? "尚未同步到该目录 · 滚动保留最近 \(service.authorizedFolderRetentionCount) 份"
                    )
                    .font(.caption2)
                    .foregroundStyle(palette.inkSecondary)
                }

                Toggle("每日及手动备份时自动写入该目录", isOn: $service.autoMirrorToAuthorizedFolder)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkPrimary)
                    .tint(palette.accent)

                HStack(spacing: 8) {
                    Menu {
                        ForEach([3, 5, 10, 15], id: \.self) { count in
                            Button {
                                service.authorizedFolderRetentionCount = count
                            } label: {
                                if service.authorizedFolderRetentionCount == count {
                                    Label("保留最近 \(count) 份", systemImage: "checkmark")
                                } else {
                                    Text("保留最近 \(count) 份")
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "tray.full")
                            Text("保留 \(service.authorizedFolderRetentionCount) 份")
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 40)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    Button(action: onSyncNow) {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                            Text("立即同步")
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isWorking)

                    Button {
                        showFolderPicker = true
                    } label: {
                        Text("更换")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 40)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isWorking)

                    Button {
                        service.clearAuthorizedBackupFolder()
                        onMessage("已取消外部自动备份目录授权（目录内已有文件不会被删除）。")
                    } label: {
                        Image(systemName: "xmark.circle")
                            .font(.subheadline)
                            .foregroundStyle(palette.inkMuted)
                            .frame(width: 40, height: 40)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("取消目录授权")
                }
            } else {
                Text("授权一次「我的 iPhone」或「iCloud 云盘」文件夹后，每日时光机和手动备份会自动镜像到该目录并滚动保留，卸载 App 也不丢数据。")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)

                Button {
                    showFolderPicker = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "folder.badge.plus")
                        Text("选择本地自动备份目录")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.accent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isWorking)
            }
        }
        .padding(14)
        .groupedStudyCard(palette)
        .fileImporter(
            isPresented: $showFolderPicker,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let folderURL = urls.first else { return }
                do {
                    try service.authorizeExternalBackupFolder(folderURL)
                    onMessage("已授权自动备份目录「\(service.authorizedFolderDisplayName)」，之后每日备份与手动备份将自动写入该目录。")
                } catch {
                    onMessage("授权目录失败：\(error.localizedDescription)")
                }
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError {
                    onMessage("选择目录失败：\(error.localizedDescription)")
                }
            }
        }
    }
}

private struct LocalBackupSnapshotListCard: View {
    let snapshots: [LocalBackupFileInfo]
    let palette: AppSkinPalette
    let onExport: (LocalBackupFileInfo) -> Void
    let onRestore: (LocalBackupFileInfo) -> Void
    let onDelete: (LocalBackupFileInfo) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("应用内备份与时光机（自动保留最近 5 份）")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("\(snapshots.count) 份")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
            }

            if snapshots.isEmpty {
                Text("暂无本地快照。点上方「备份并保存到本地文件」即可导出到系统「文件」App，并在应用内留存一份最近备份。")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
                    .padding(.vertical, 8)
            } else {
                ForEach(snapshots) { item in
                    LocalBackupSnapshotRow(
                        item: item,
                        palette: palette,
                        onExport: { onExport(item) },
                        onRestore: { onRestore(item) },
                        onDelete: { onDelete(item) }
                    )
                    if item.id != snapshots.last?.id {
                        Divider().opacity(0.25)
                    }
                }
            }
        }
        .padding(14)
        .groupedStudyCard(palette)
    }
}

private struct LocalBackupScopeSelector: View {
    @Binding var scope: WebDAVBackupScope
    let localBooksCount: Int
    let localBooksSizeText: String
    let palette: AppSkinPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                presetChip(title: "全量（含本地书）", isActive: scope == .all) {
                    scope = .all
                }
                presetChip(title: "轻量（仅配置与数据）", isActive: scope.isFullSnapshot && !scope.localBooks) {
                    var lite = WebDAVBackupScope.all
                    lite.localBooks = false
                    scope = lite
                }
            }

            Divider().opacity(0.2)

            scopeRow("书架与阅读进度", subtitle: "书架、书签、分组、养肥、私密书架", isOn: $scope.booksAndProgress)
            scopeRow("书源与净化规则", subtitle: "书源 JSON、净化规则、高亮规则", isOn: $scope.sourcesAndRules)
            scopeRow("笔记手帐与 AI 伴读", subtitle: "批注、阅读统计、人物志、伏笔、设定集、伴读记忆", isOn: $scope.notesAndStudy)
            scopeRow("TTS 与排版偏好", subtitle: "字号手感、护眼、动画、TTS 音色与发音词典（不含密钥）", isOn: $scope.readerPreferences)
            scopeRow("自定义模板", subtitle: "书籍详情页与阅读月报模板", isOn: $scope.customTemplates)
            scopeRow("自定义主题与壁纸", subtitle: "自定义主题包、图标与壁纸素材", isOn: $scope.themes)
            scopeRow(
                "本地书籍原文件",
                subtitle: localBooksCount == 0
                    ? "当前无本地导入书籍"
                    : "\(localBooksCount) 本本地书\(localBooksSizeText.isEmpty ? "" : "（约 \(localBooksSizeText)）") · 单本上限 55 MB",
                isOn: $scope.localBooks
            )
        }
        .padding(12)
        .background(palette.cardElevated.opacity(0.75), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func presetChip(title: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(isActive ? palette.primaryButtonFg : palette.inkSecondary)
                .padding(.horizontal, 10)
                .frame(minHeight: 32)
                .background(
                    isActive ? palette.accent : palette.cardElevated,
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    private func scopeRow(_ title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkPrimary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(2)
            }
        }
        .tint(palette.accent)
    }
}

private struct LocalBackupSnapshotRow: View {
    let item: LocalBackupFileInfo
    let palette: AppSkinPalette
    let onExport: () -> Void
    let onRestore: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: item.isEncrypted ? "lock.doc.fill" : "doc.zipper")
                .font(.subheadline)
                .foregroundStyle(palette.accent)
                .frame(width: 26, height: 26)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.fileName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                Text("\(item.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(ByteCountFormatter.string(fromByteCount: item.fileSizeBytes, countStyle: .file))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.inkSecondary)
            }

            Spacer(minLength: 4)

            Button(action: onExport) {
                Image(systemName: "square.and.arrow.up")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.accent)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("保存到本地文件")

            Button("恢复", action: onRestore)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.plain)

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkMuted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除本地快照")
        }
    }
}
