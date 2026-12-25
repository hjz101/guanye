import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Face-to-face zero-server MultipeerConnectivity sharing sheet for `.qtheme`, book source JSON,
/// bookmarks, reading progress sync, and detail templates with explicit receiver confirmation.
struct NearbyShareSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager

    var onImportReceivedURL: ((URL) -> Void)? = nil

    @State private var service = NearbyPeerTransferService.shared
    @State private var selectedFileURL: URL?
    @State private var showFileImporter = false
    @State private var errorNotice: String?
    @State private var syncFeedback: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        statusCard
                        filePickerCard
                        peersCard
                        if let receivedURL = service.lastReceivedFileURL {
                            receivedFileCard(receivedURL)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 28)
                }
            }
            .navigationTitle("面对面近场快传")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        service.stopSession()
                        dismiss()
                    }
                    .foregroundStyle(palette.accent)
                }
            }
            .onAppear {
                if !service.isDiscoverable {
                    service.startSession()
                }
            }
            .onDisappear {
                service.stopSession()
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.data, .json, .plainText, .zip]
            ) { result in
                switch result {
                case .success(let url):
                    let granted = url.startAccessingSecurityScopedResource()
                    defer { if granted { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let safeName = NearbyTransferSecurity.sanitizeFileName(url.lastPathComponent)
                        let stageDir = FileManager.default.temporaryDirectory
                            .appendingPathComponent("NearbyShareOutbox", isDirectory: true)
                        try? FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)
                        let stagedURL = stageDir.appendingPathComponent("\(UUID().uuidString.prefix(8))_\(safeName)")
                        if FileManager.default.fileExists(atPath: stagedURL.path) {
                            try? FileManager.default.removeItem(at: stagedURL)
                        }
                        try FileManager.default.copyItem(at: url, to: stagedURL)
                        selectedFileURL = stagedURL
                        errorNotice = nil
                    } catch {
                        errorNotice = "读取所选文件失败：\(error.localizedDescription)"
                    }
                case .failure(let err):
                    errorNotice = err.localizedDescription
                }
            }
            .alert(
                "收到近场传输请求",
                isPresented: Binding(
                    get: { service.pendingOffer != nil },
                    set: { if !$0 { service.declinePendingOffer() } }
                ),
                presenting: service.pendingOffer
            ) { _ in
                Button("拒绝", role: .cancel) {
                    service.declinePendingOffer()
                }
                Button("确认接收") {
                    service.acceptPendingOffer()
                }
            } message: { offer in
                let kb = max(1, offer.envelope.byteCount / 1024)
                Text("设备「\(offer.senderName)」想向你发送《\(offer.safeFileName)》（约 \(kb) KB），是否接收？")
            }
        }
    }

    private var statusCard: some View {
        HStack(spacing: 12) {
            Image(systemName: service.isDiscoverable ? "dot.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash")
                .font(.title3)
                .foregroundStyle(palette.accent)
                .frame(width: 40, height: 40)
                .background(palette.accent.opacity(0.12), in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text("零服务器 · 强制加密通道")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Text(service.statusMessage)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            }
            Spacer()
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var filePickerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("选择要快传的文件（≤ 50 MB）")
                .font(.bookSerif(size: 15, weight: .semibold))
                .foregroundStyle(palette.inkPrimary)

            Text("支持一键打包书架阅读进度、当前主题 `.qtheme`，或手动选取书源、详情页模板与批注包。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)

            HStack(spacing: 8) {
                Button {
                    stageReadingProgressSnapshot()
                } label: {
                    Label("打包阅读进度", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    stageActiveThemeArchive()
                } label: {
                    Label("打包当前主题", systemImage: "paintpalette")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            Button {
                showFileImporter = true
            } label: {
                HStack {
                    Image(systemName: "doc.badge.plus")
                    Text(selectedFileURL?.lastPathComponent ?? "从文件选择待发送包")
                        .lineLimit(1)
                    Spacer()
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.inkPrimary)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            if let errorNotice {
                Text(errorNotice)
                    .font(.caption)
                    .foregroundStyle(palette.accent)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var peersCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("附近的观页设备（\(service.discoveredPeers.count)）")
                .font(.bookSerif(size: 15, weight: .semibold))
                .foregroundStyle(palette.inkPrimary)

            if service.discoveredPeers.isEmpty {
                Text("请确保另一台设备也打开了「面对面近场快传」并开启局域网/蓝牙权限。")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
                    .padding(.vertical, 8)
            } else {
                ForEach(service.discoveredPeers) { peer in
                    HStack(spacing: 10) {
                        Image(systemName: "iphone.radiowaves.left.and.right")
                            .foregroundStyle(palette.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(peer.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Text(peer.isConnected ? "已建立加密连接" : "已发现，点击发送将请求对方确认")
                                .font(.caption2)
                                .foregroundStyle(palette.inkSecondary)
                        }
                        Spacer()
                        Button("发送") {
                            guard let url = selectedFileURL else {
                                errorNotice = "请先在上方选择要发送的文件"
                                return
                            }
                            do {
                                try service.sendFile(at: url, to: peer.id)
                                errorNotice = nil
                            } catch {
                                errorNotice = error.localizedDescription
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 14)
                        .frame(minWidth: 56, minHeight: 44)
                        .background(palette.primaryButtonBg, in: Capsule())
                        .buttonStyle(.plain)
                    }
                    .padding(10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private func receivedFileCard(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("已接收文件")
                .font(.bookSerif(size: 15, weight: .semibold))
                .foregroundStyle(palette.inkPrimary)
            Text(url.lastPathComponent)
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .lineLimit(2)

            if NearbyProgressSyncEngine.isProgressSnapshotFile(url) {
                Button {
                    mergeReceivedProgressSnapshot(at: url)
                } label: {
                    Label("一键合并书架阅读进度", systemImage: "arrow.triangle.2.circlepath.circle.fill")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
            } else if let onImportReceivedURL {
                Button {
                    onImportReceivedURL(url)
                } label: {
                    Label("安全识别并导入", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
            }

            if let syncFeedback {
                Text(syncFeedback)
                    .font(.caption)
                    .foregroundStyle(palette.accent)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private func stageReadingProgressSnapshot() {
        do {
            let books = (try? modelContext.fetch(FetchDescriptor<Book>())) ?? []
            let url = try NearbyProgressSyncEngine.exportSnapshot(books: books)
            selectedFileURL = url
            errorNotice = nil
            syncFeedback = nil
        } catch {
            errorNotice = "打包阅读进度失败：\(error.localizedDescription)"
        }
    }

    private func stageActiveThemeArchive() {
        do {
            let stageDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("NearbyShareOutbox", isDirectory: true)
            let url = try ThemeArchiveService.exportArchive(
                pack: themeManager.activePack,
                assetStore: themeManager.assetStore,
                outputDirectory: stageDir
            )
            selectedFileURL = url
            errorNotice = nil
            syncFeedback = nil
        } catch {
            errorNotice = "打包当前主题失败：\(error.localizedDescription)"
        }
    }

    private func mergeReceivedProgressSnapshot(at url: URL) {
        do {
            let books = (try? modelContext.fetch(FetchDescriptor<Book>())) ?? []
            let outcome = try NearbyProgressSyncEngine.mergeSnapshot(from: url, into: books, modelContext: modelContext)
            syncFeedback = outcome.updatedBooks > 0
                ? "已从「\(outcome.deviceName)」同步更新 \(outcome.updatedBooks) 本书的阅读进度"
                : "本机书架进度已是最新（跳过 \(outcome.skippedBooks) 本）"
            errorNotice = nil
        } catch {
            errorNotice = "合并阅读进度失败：\(error.localizedDescription)"
        }
    }
}
