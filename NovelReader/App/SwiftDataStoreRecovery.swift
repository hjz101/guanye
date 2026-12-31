import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import ZIPFoundation

struct SwiftDataStoreRecoveryContext: Sendable, Equatable {
    let storeURL: URL
    let errorDescription: String
    let rescuedDirectoryURL: URL?
    let rescuedArchiveURL: URL?
}

enum SwiftDataBootstrapOutcome {
    case opened(ModelContainer)
    case recoveredInMemory(ModelContainer, SwiftDataStoreRecoveryContext)
}

enum SwiftDataStoreRecoveryError: LocalizedError {
    case quarantineFailed(String)

    var errorDescription: String? {
        switch self {
        case .quarantineFailed(let detail):
            return "安全归档原数据库失败，已中止重置以防丢失数据：\(detail)"
        }
    }
}

enum SwiftDataStoreRecovery {
    private static let sidecarSuffixes = ["", "-wal", "-shm"]

    static func defaultRescueRootURL(fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return appSupport
            .appendingPathComponent("NovelReader", isDirectory: true)
            .appendingPathComponent("StoreRescue", isDirectory: true)
    }

    static func openOrRescue(
        schema: Schema,
        storeURL: URL,
        rescueRootURL: URL? = nil,
        fileManager: FileManager = .default
    ) -> SwiftDataBootstrapOutcome {
        let configuration = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)
        do {
            let container = try ModelContainer(for: schema, configurations: [configuration])
            return .opened(container)
        } catch {
            let root = rescueRootURL ?? defaultRescueRootURL(fileManager: fileManager)
            let rescued = copyAndArchiveStoreFiles(
                storeURL: storeURL,
                rescueRootURL: root,
                prefix: "rescue",
                fileManager: fileManager
            )
            let fallbackConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            let fallbackContainer: ModelContainer
            do {
                fallbackContainer = try ModelContainer(for: schema, configurations: [fallbackConfig])
            } catch let memError {
                preconditionFailure("SwiftData 内存回退容器初始化失败（Schema 定义异常）: \(memError)")
            }
            let context = SwiftDataStoreRecoveryContext(
                storeURL: storeURL,
                errorDescription: error.localizedDescription,
                rescuedDirectoryURL: rescued.directoryURL,
                rescuedArchiveURL: rescued.archiveURL
            )
            return .recoveredInMemory(fallbackContainer, context)
        }
    }

    /// Quarantines all existing store files (+ WAL/SHM) into a timestamped rescue folder
    /// before creating a brand-new on-disk ModelContainer. Refuses to delete originals if archiving fails.
    static func quarantineAndResetStore(
        schema: Schema,
        storeURL: URL,
        rescueRootURL: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> (container: ModelContainer, quarantineDirectoryURL: URL) {
        let root = rescueRootURL ?? defaultRescueRootURL(fileManager: fileManager)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)

        let stamp = timestampString()
        let quarantineDir = root.appendingPathComponent("quarantine_\(stamp)", isDirectory: true)
        try fileManager.createDirectory(at: quarantineDir, withIntermediateDirectories: true)

        let existingFiles = existingStoreFileURLs(for: storeURL, fileManager: fileManager)
        for srcURL in existingFiles {
            let dstURL = quarantineDir.appendingPathComponent(srcURL.lastPathComponent)
            do {
                if fileManager.fileExists(atPath: dstURL.path) {
                    try fileManager.removeItem(at: dstURL)
                }
                try fileManager.copyItem(at: srcURL, to: dstURL)
            } catch {
                throw SwiftDataStoreRecoveryError.quarantineFailed(error.localizedDescription)
            }
        }

        // Only remove live store files once every existing file is safely copied into quarantineDir.
        for srcURL in existingFiles {
            do {
                try fileManager.removeItem(at: srcURL)
            } catch {
                throw SwiftDataStoreRecoveryError.quarantineFailed(error.localizedDescription)
            }
        }

        let parentDir = storeURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: parentDir, withIntermediateDirectories: true)
        let freshConfig = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)
        let freshContainer = try ModelContainer(for: schema, configurations: [freshConfig])
        return (freshContainer, quarantineDir)
    }

    static func existingStoreFileURLs(for storeURL: URL, fileManager: FileManager = .default) -> [URL] {
        sidecarSuffixes.compactMap { suffix in
            let url = suffix.isEmpty ? storeURL : URL(fileURLWithPath: storeURL.path + suffix)
            return fileManager.fileExists(atPath: url.path) ? url : nil
        }
    }

    /// Removes newly created empty/partial SQLite store files at `storeURL` and moves quarantined
    /// store files back from `quarantineDirectoryURL` when a recovery restore fails mid-flight.
    static func rollbackQuarantinedStore(
        from quarantineDirectoryURL: URL,
        to storeURL: URL,
        fileManager: FileManager = .default
    ) {
        guard fileManager.fileExists(atPath: quarantineDirectoryURL.path) else { return }
        for suffix in ["", "-wal", "-shm", "-journal"] {
            let candidate = suffix.isEmpty ? storeURL : URL(fileURLWithPath: storeURL.path + suffix)
            if fileManager.fileExists(atPath: candidate.path) {
                try? fileManager.removeItem(at: candidate)
            }
        }
        let parentDir = storeURL.deletingLastPathComponent()
        try? fileManager.createDirectory(at: parentDir, withIntermediateDirectories: true)
        let quarantinedFiles = (try? fileManager.contentsOfDirectory(
            at: quarantineDirectoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        for qFile in quarantinedFiles {
            let destination = parentDir.appendingPathComponent(qFile.lastPathComponent)
            if fileManager.fileExists(atPath: destination.path) {
                try? fileManager.removeItem(at: destination)
            }
            try? fileManager.moveItem(at: qFile, to: destination)
        }
        let remaining = (try? fileManager.contentsOfDirectory(
            at: quarantineDirectoryURL,
            includingPropertiesForKeys: nil
        )) ?? []
        if remaining.isEmpty {
            try? fileManager.removeItem(at: quarantineDirectoryURL)
        }
    }

    private static func copyAndArchiveStoreFiles(
        storeURL: URL,
        rescueRootURL: URL,
        prefix: String,
        fileManager: FileManager
    ) -> (directoryURL: URL?, archiveURL: URL?) {
        let existing = existingStoreFileURLs(for: storeURL, fileManager: fileManager)
        guard !existing.isEmpty else { return (nil, nil) }

        do {
            try fileManager.createDirectory(at: rescueRootURL, withIntermediateDirectories: true)
            let stamp = timestampString()
            let rescueDir = rescueRootURL.appendingPathComponent("\(prefix)_\(stamp)", isDirectory: true)
            try fileManager.createDirectory(at: rescueDir, withIntermediateDirectories: true)

            var copied: [URL] = []
            for srcURL in existing {
                let dstURL = rescueDir.appendingPathComponent(srcURL.lastPathComponent)
                try fileManager.copyItem(at: srcURL, to: dstURL)
                copied.append(dstURL)
            }

            let zipURL = rescueRootURL.appendingPathComponent("guanye_store_\(prefix)_\(stamp).zip")
            let archive = try Archive(url: zipURL, accessMode: .create)
            for fileURL in copied {
                try archive.addEntry(
                    with: fileURL.lastPathComponent,
                    relativeTo: rescueDir,
                    compressionMethod: .deflate
                )
            }
            return (rescueDir, zipURL)
        } catch {
            return (nil, nil)
        }
    }

    private static func timestampString() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss_SSS"
        return formatter.string(from: Date())
    }
}

@MainActor
@Observable
final class AppModelContainerBootstrap {
    let schema: Schema
    let storeURL: URL?
    var container: ModelContainer
    var recoveryContext: SwiftDataStoreRecoveryContext?
    var containerGeneration: Int = 0

    init(schema: Schema, storeURL: URL?, container: ModelContainer, recoveryContext: SwiftDataStoreRecoveryContext?) {
        self.schema = schema
        self.storeURL = storeURL
        self.container = container
        self.recoveryContext = recoveryContext
    }

    static func launch(schema: Schema, inMemoryOnly: Bool) -> AppModelContainerBootstrap {
        if inMemoryOnly {
            let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            let container: ModelContainer
            do {
                container = try ModelContainer(for: schema, configurations: [config])
            } catch {
                preconditionFailure("SwiftData 内存测试容器初始化失败: \(error)")
            }
            return AppModelContainerBootstrap(schema: schema, storeURL: nil, container: container, recoveryContext: nil)
        }

        let sandboxURL = SwiftDataStoreResolver.defaultSandboxStoreURL()
        let legacyURLs = SwiftDataStoreResolver.defaultLegacyCandidateURLs(
            schema: schema,
            sandboxURL: sandboxURL
        )
        let resolvedURL = SwiftDataStoreResolver.resolveCanonicalStoreURL(
            sandboxURL: sandboxURL,
            candidateLegacyURLs: legacyURLs
        )
        switch SwiftDataStoreRecovery.openOrRescue(schema: schema, storeURL: resolvedURL) {
        case .opened(let container):
            return AppModelContainerBootstrap(schema: schema, storeURL: resolvedURL, container: container, recoveryContext: nil)
        case .recoveredInMemory(let fallback, let context):
            return AppModelContainerBootstrap(schema: schema, storeURL: resolvedURL, container: fallback, recoveryContext: context)
        }
    }

    func retryOpenOriginalStore() -> String? {
        guard let storeURL else { return nil }
        let config = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)
        do {
            let reopened = try ModelContainer(for: schema, configurations: [config])
            activateContainer(reopened)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func resetToFreshStore() throws {
        guard let storeURL else { return }
        let (fresh, _) = try SwiftDataStoreRecovery.quarantineAndResetStore(
            schema: schema,
            storeURL: storeURL
        )
        activateContainer(fresh)
    }

    func resetAndRestore(
        from backupURL: URL,
        password: String?,
        settings: ReaderSettingsStore,
        themeManager: ThemeManager,
        rescueRootURL: URL? = nil,
        backupsDirectory: URL? = nil,
        localBooksRoot: URL? = nil
    ) throws -> BackupRestoreSummary {
        guard let storeURL else {
            throw SwiftDataStoreRecoveryError.quarantineFailed("未找到书库路径")
        }
        let backupService = LocalBackupSnapshotService()
        // Validate archive & passphrase BEFORE quarantining the live store.
        _ = try backupService.previewRestore(from: backupURL, password: password)

        var freshContainer: ModelContainer?
        let quarantineDir: URL
        do {
            let (created, qDir) = try SwiftDataStoreRecovery.quarantineAndResetStore(
                schema: schema,
                storeURL: storeURL,
                rescueRootURL: rescueRootURL
            )
            freshContainer = created
            quarantineDir = qDir
        }

        do {
            guard let activeFresh = freshContainer else {
                throw SwiftDataStoreRecoveryError.quarantineFailed("新建书库容器不可用")
            }
            let summary = try backupService.restoreSnapshot(
                from: backupURL,
                password: password,
                modelContext: activeFresh.mainContext,
                settings: settings,
                themeManager: themeManager,
                backupsDirectory: backupsDirectory,
                localBooksRoot: localBooksRoot,
                createSafetyPoint: false
            )
            activateContainer(activeFresh)
            return summary
        } catch {
            freshContainer = nil
            SwiftDataStoreRecovery.rollbackQuarantinedStore(
                from: quarantineDir,
                to: storeURL
            )
            throw error
        }
    }

    private func activateContainer(_ newContainer: ModelContainer) {
        container = newContainer
        recoveryContext = nil
        containerGeneration += 1
        BackgroundUpdateNotifier.shared.updateContainer(newContainer)
    }
}

// MARK: - Startup Recovery UI

struct SwiftDataStoreRecoveryView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    let bootstrap: AppModelContainerBootstrap

    @State private var localSnapshots: [LocalBackupFileInfo] = []
    @State private var isWorking = false
    @State private var showFileImporter = false
    @State private var showResetConfirm = false
    @State private var pendingBackupURL: URL?
    @State private var pendingBackupNeedsPassword = false
    @State private var backupPassword = ""
    @State private var statusMessage: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            recoveryScrollContent
                .navigationTitle("书库启动急救")
                .navigationBarTitleDisplayMode(.inline)
        }
        .onAppear {
            localSnapshots = LocalBackupSnapshotService.listSnapshots(
                in: LocalBackupSnapshotService.defaultBackupsDirectory()
            )
        }
        .onDisappear {
            if !isWorking && !pendingBackupNeedsPassword {
                cleanupTemporaryImportedBackupIfNeeded(pendingBackupURL)
                pendingBackupURL = nil
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.guanyeBackup, .zip, .data],
            allowsMultipleSelection: false
        ) { result in
            handleImportedBackup(result)
        }
        .confirmationDialog("确认创建空白书库？", isPresented: $showResetConfirm, titleVisibility: .visible) {
            Button("归档原库并新建空白书库", role: .destructive) {
                runFreshReset()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("原书库文件会先安全归档到本机急救目录，不会被直接删除；如需留存可先点上方“导出原始数据库压缩包”。")
        }
        .alert("输入备份密码", isPresented: $pendingBackupNeedsPassword) {
            SecureField("加密备份密码", text: $backupPassword)
            Button("恢复书库") {
                if let url = pendingBackupURL {
                    runRestore(from: url, password: backupPassword)
                }
            }
            Button("取消", role: .cancel) {
                cleanupTemporaryImportedBackupIfNeeded(pendingBackupURL)
                pendingBackupURL = nil
                backupPassword = ""
            }
        } message: {
            Text("该本地备份已加密，校验密码通过后才会重置并恢复书库。")
        }
        .studyPrivacyProtected()
    }

    private var recoveryScrollContent: AnyView {
        AnyView(
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    headerCard
                    actionsCard
                    if !localSnapshots.isEmpty {
                        localBackupsCard
                    }
                    if let statusMessage {
                        Text(statusMessage)
                            .font(.footnote)
                            .foregroundStyle(palette.inkSecondary)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous)
                                    .stroke(palette.cardBorder, lineWidth: max(0.5, palette.cardBorderWidth))
                            )
                    }
                }
                .padding(16)
            }
            .background(palette.canvasTop.ignoresSafeArea())
        )
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("书库数据库未能正常打开", systemImage: "exclamationmark.shield.fill")
                .font(.headline)
                .foregroundStyle(palette.inkPrimary)

            Text("为防止数据丢失，应用已自动归档原始数据库副本并暂停写入。你可以导出原库压缩包、从本地备份恢复，或重建空白书库。")
                .font(.subheadline)
                .foregroundStyle(palette.inkSecondary)

            if let detail = bootstrap.recoveryContext?.errorDescription, !detail.isEmpty {
                Text(detail)
                    .font(.caption.monospaced())
                    .foregroundStyle(palette.inkMuted)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous)
                .stroke(palette.cardBorder, lineWidth: max(0.5, palette.cardBorderWidth))
        )
    }

    private var actionsCard: some View {
        VStack(spacing: 10) {
            Button {
                retryOpen()
            } label: {
                Label("重试打开原书库", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .foregroundStyle(palette.primaryButtonFg)
                    .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isWorking)

            if let archiveURL = bootstrap.recoveryContext?.rescuedArchiveURL {
                ShareLink(item: archiveURL) {
                    Label("导出原始数据库压缩包", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .foregroundStyle(palette.inkPrimary)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            Button {
                showFileImporter = true
            } label: {
                Label("选择 .guanyebackup 备份恢复", systemImage: "tray.and.arrow.down")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .foregroundStyle(palette.accent)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isWorking)

            Button {
                showResetConfirm = true
            } label: {
                Label("归档原库并新建空白书库", systemImage: "plus.rectangle.on.folder")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .foregroundStyle(palette.inkSecondary)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isWorking)
        }
        .padding(14)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous)
                .stroke(palette.cardBorder, lineWidth: max(0.5, palette.cardBorderWidth))
        )
    }

    private var localBackupsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("本机已有快照（点按一键恢复）")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)

            ForEach(localSnapshots.prefix(6)) { snap in
                Button {
                    prepareRestore(from: snap.url)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(snap.fileName)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                                .lineLimit(1)
                            Text(ByteCountFormatter.string(fromByteCount: snap.fileSizeBytes, countStyle: .file))
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                        Spacer()
                        Image(systemName: "arrow.counterclockwise.circle.fill")
                            .foregroundStyle(palette.accent)
                    }
                    .frame(minHeight: 44)
                    .padding(.horizontal, 12)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isWorking)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous)
                .stroke(palette.cardBorder, lineWidth: max(0.5, palette.cardBorderWidth))
        )
    }

    private func retryOpen() {
        isWorking = true
        defer { isWorking = false }
        if let err = bootstrap.retryOpenOriginalStore() {
            statusMessage = "重试仍失败：\(err)"
        }
    }

    private func runFreshReset() {
        isWorking = true
        defer { isWorking = false }
        do {
            try bootstrap.resetToFreshStore()
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func handleImportedBackup(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let picked = urls.first else { return }
            let accessed = picked.startAccessingSecurityScopedResource()
            defer { if accessed { picked.stopAccessingSecurityScopedResource() } }
            let staging = FileManager.default.temporaryDirectory
                .appendingPathComponent("rescue_import_\(UUID().uuidString).guanyebackup")
            do {
                try FileManager.default.copyItem(at: picked, to: staging)
                prepareRestore(from: staging)
            } catch {
                cleanupTemporaryImportedBackupIfNeeded(staging)
                statusMessage = "读取备份文件失败：\(error.localizedDescription)"
            }
        case .failure(let error):
            if (error as NSError).code != NSUserCancelledError {
                statusMessage = "选择备份失败：\(error.localizedDescription)"
            }
        }
    }

    private func prepareRestore(from url: URL) {
        if let previous = pendingBackupURL, previous != url {
            cleanupTemporaryImportedBackupIfNeeded(previous)
            pendingBackupURL = nil
        }
        let service = LocalBackupSnapshotService()
        do {
            _ = try service.previewRestore(from: url, password: nil)
            runRestore(from: url, password: nil)
        } catch LocalBackupError.passwordRequired {
            pendingBackupURL = url
            backupPassword = ""
            pendingBackupNeedsPassword = true
        } catch {
            cleanupTemporaryImportedBackupIfNeeded(url)
            statusMessage = "备份校验失败（未改动原书库）：\(error.localizedDescription)"
        }
    }

    private func runRestore(from url: URL, password: String?) {
        isWorking = true
        defer {
            isWorking = false
            cleanupTemporaryImportedBackupIfNeeded(url)
            if pendingBackupURL == url {
                pendingBackupURL = nil
            } else {
                cleanupTemporaryImportedBackupIfNeeded(pendingBackupURL)
                pendingBackupURL = nil
            }
            backupPassword = ""
        }
        do {
            _ = try bootstrap.resetAndRestore(
                from: url,
                password: password?.isEmpty == true ? nil : password,
                settings: settings,
                themeManager: themeManager
            )
        } catch {
            statusMessage = "恢复失败：\(error.localizedDescription)"
        }
    }

    private static func isTemporaryRescueImportURL(_ url: URL) -> Bool {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        let candidate = url.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = tempRoot.hasSuffix("/") ? tempRoot : tempRoot + "/"
        return candidate.hasPrefix(prefix) && url.lastPathComponent.hasPrefix("rescue_import_")
    }

    private func cleanupTemporaryImportedBackupIfNeeded(_ url: URL?) {
        guard let url, Self.isTemporaryRescueImportURL(url) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
