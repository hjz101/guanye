import SwiftData
import SwiftUI
import UIKit

struct WiFiTransferView: View {
    private let startsServer: Bool
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPrivacyLocked) private var appPrivacyLocked
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    @State private var server: WiFiTransferServer?
    @State private var serverURL: String?
    @State private var errorMessage: String?
    @State private var copiedHint = false
    @State private var transferLogs: [String] = []
    @State private var sessionAudioBook: Book? = nil
    @State private var showNearbyShareSheet = false

    init(startsServer: Bool = true, initialError: String? = nil) {
        self.startsServer = startsServer
        _errorMessage = State(initialValue: initialError)
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ZStack {
            StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

            ScrollView {
                VStack(spacing: 18) {
                    // Server Status & LAN URL Card
                    VStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(palette.accent.opacity(0.14))
                                .frame(width: 68, height: 68)
                            Image(systemName: "wifi")
                                .font(.system(size: 28, weight: .semibold))
                                .foregroundStyle(palette.accent)
                        }

                        Text(serverURL != nil ? "局域网 Wi-Fi 传书已开启" : errorMessage == nil ? "正在启动局域网 Wi-Fi 传书" : "局域网 Wi-Fi 传书启动失败")
                            .font(.bookSerif(size: 20, weight: .bold))
                            .foregroundStyle(palette.inkPrimary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)

                        Text("请确保手机与电脑连接在同一个 Wi-Fi 下，在电脑浏览器打开下方地址即可拖拽导入电子书、有声书、书源、字体、主题包、动效包与手帐组件。")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                            .multilineTextAlignment(.center)

                        if let url = serverURL {
                            Text(url)
                                .font(.system(size: 18, weight: .bold, design: .monospaced))
                                .foregroundStyle(palette.accent)
                                .textSelection(.enabled)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                            Button {
                                UIPasteboard.general.string = url
                                copiedHint = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                                    copiedHint = false
                                }
                            } label: {
                                Label(copiedHint ? "已复制地址" : "复制局域网地址", systemImage: copiedHint ? "checkmark" : "doc.on.doc")
                            }
                            .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                        } else if let errorMessage {
                            Text("启动失败：\(errorMessage)")
                                .font(.caption)
                                .foregroundStyle(palette.accent)
                        } else {
                            ProgressView("正在启动本地服务...")
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(22)
                    .studyCard(palette, cornerRadius: 24)

                    // F16: Face-to-Face Encrypted Nearby Share (MultipeerConnectivity)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Image(systemName: "dot.radiowaves.left.and.right")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .frame(width: 40, height: 40)
                                .background(palette.accent.opacity(0.14), in: Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                Text("面对面近场加密快传")
                                    .font(.bookSerif(size: 16, weight: .semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                Text("无需同一路由器与服务器，手机间点对点加密互传书籍、书源与主题包")
                                    .font(.caption)
                                    .foregroundStyle(palette.inkSecondary)
                            }
                        }

                        Button {
                            showNearbyShareSheet = true
                        } label: {
                            Label("开启近场快传", systemImage: "paperplane.circle.fill")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                    .studyCard(palette, cornerRadius: 20)

                    // Received Files Log
                    VStack(alignment: .leading, spacing: 10) {
                        Text("本次接收记录（\(transferLogs.count)）")
                            .font(.bookSerif(size: 16, weight: .semibold))
                            .foregroundStyle(palette.inkPrimary)

                        if transferLogs.isEmpty {
                            Text("等待电脑端上传文件... 传书期间请保持此页面在前台。")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                                .padding(.vertical, 10)
                        } else {
                            ForEach(Array(transferLogs.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(palette.inkSecondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 4)
                                Divider().opacity(0.3)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                    .studyCard(palette, cornerRadius: 20)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
        }
        .navigationTitle("Wi-Fi 传书")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .onAppear {
            guard startsServer, !appPrivacyLocked else { return }
            UIApplication.shared.isIdleTimerDisabled = true
            startServer()
        }
        .onChange(of: appPrivacyLocked) { _, locked in
            if locked {
                UIApplication.shared.isIdleTimerDisabled = false
                server?.stop()
                server = nil
                serverURL = nil
            } else if startsServer, server == nil {
                UIApplication.shared.isIdleTimerDisabled = true
                startServer()
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            server?.stop()
            server = nil
        }
        .sheet(isPresented: $showNearbyShareSheet) {
            NearbyShareSheet { receivedURL in
                Task { @MainActor in
                    let attrs = try? FileManager.default.attributesOfItem(atPath: receivedURL.path)
                    let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
                    let uploaded = WiFiUploadedFile(
                        fileName: receivedURL.lastPathComponent,
                        tempFileURL: receivedURL,
                        byteCount: size
                    )
                    let outcome = await handleUploadedFile(uploaded)
                    switch outcome {
                    case .success:
                        showNearbyShareSheet = false
                    case .failure(let err):
                        transferLogs.insert("✗ 近场导入失败：\(err.localizedDescription)", at: 0)
                    }
                }
            }
        }
    }

    @MainActor
    static func importBookSources(_ sources: [LegadoBookSource], into modelContext: ModelContext) throws -> String {
        let existing = (try? modelContext.fetch(FetchDescriptor<BookSourceRecord>())) ?? []
        var recordsByURL = Dictionary(existing.map { ($0.sourceURL, $0) }, uniquingKeysWith: { first, _ in first })
        for var src in sources {
            src.enabled = false
            let raw = src.toPrettyJSONString()
            if let hit = recordsByURL[src.bookSourceUrl] {
                hit.name = src.bookSourceName
                hit.groupName = src.bookSourceGroup ?? ""
                hit.enabled = src.enabled
                hit.rawJSON = raw
                hit.updatedAt = .now
            } else {
                let record = BookSourceRecord(
                    sourceURL: src.bookSourceUrl,
                    name: src.bookSourceName,
                    groupName: src.bookSourceGroup ?? "",
                    enabled: src.enabled,
                    rawJSON: raw
                )
                modelContext.insert(record)
                recordsByURL[src.bookSourceUrl] = record
            }
        }
        try modelContext.save()
        return "已导入 \(sources.count) 条书源 3.0（默认禁用，请在书源管理中审核后启用）"
    }

    private func startServer() {
        let srv = WiFiTransferServer { uploaded in
            await handleUploadedFile(uploaded)
        }
        server = srv
        srv.start(preferredPort: 8080) { result in
            Task { @MainActor in
                switch result {
                case .success(let url):
                    self.serverURL = url
                case .failure(let err):
                    self.errorMessage = err.localizedDescription
                }
            }
        }
    }

    @MainActor
    private func handleUploadedFile(_ uploaded: WiFiUploadedFile) async -> Result<String, Error> {
        guard !appPrivacyLocked else {
            return .failure(BookProviderError.parseError("应用已锁定，已拒绝写入"))
        }
        let ext = uploaded.tempFileURL.pathExtension.lowercased()
        do {
            switch ext {
            case "txt", "epub", "pdf", "cbz", "mobi", "azw3", "azw", "prc":
                let tempURL = uploaded.tempFileURL
                let prepared = try await Task.detached(priority: .userInitiated) {
                    try await AppFileImport.prepare(tempURL)
                }.value
                guard let imported = prepared else {
                    throw BookProviderError.parseError("暂不支持 .\(ext) 格式")
                }
                try AppFileImport.commitBook(imported, originalURL: tempURL, modelContext: modelContext, fileName: uploaded.fileName)
                let msg = "已入架《\(imported.title)》（\(imported.chapters.count) 章）"
                transferLogs.insert("✓ \(uploaded.fileName) → \(msg)", at: 0)
                return .success(msg)

            case "mp3", "m4a", "m4b", "aac", "wav", "flac":
                let provider = LocalAudioProvider()
                // If an audiobook was already started in this Wi-Fi session (and isn't a standalone multi-chapter M4B),
                // append consecutive MP3/M4A tracks into the same multi-episode book automatically.
                if ext != "m4b", let targetBook = sessionAudioBook {
                    // 序号必须在 `await` 之前拿到：服务端已把上传处理串行化，这里读到的是上一次追加落库后的真实集数。
                    let nextIndex = targetBook.chapters.count
                    let meta = try await provider.appendAudioFile(
                        from: uploaded.tempFileURL,
                        toBookID: targetBook.id,
                        chapterIndex: nextIndex
                    )
                    modelContext.insert(Chapter(
                        index: meta.index,
                        title: meta.title,
                        url: meta.url,
                        byteOffset: meta.byteOffset,
                        byteLength: meta.byteLength,
                        book: targetBook
                    ))
                    targetBook.totalChapters = nextIndex + 1
                    try modelContext.save()
                    let msg = "已追加至《\(targetBook.title)》（第 \(nextIndex + 1) 集）"
                    transferLogs.insert("✓ \(uploaded.fileName) → \(msg)", at: 0)
                    return .success(msg)
                }

                let imported = try await provider.importAudioFiles(from: [uploaded.tempFileURL])
                let book = Book(
                    id: imported.bookID,
                    title: imported.title,
                    author: imported.author,
                    intro: imported.intro,
                    sourceType: .localAudio,
                    sourceIdentifier: imported.bookID.uuidString,
                    bookURL: uploaded.fileName,
                    coverLocalPath: imported.coverLocalPath,
                    totalChapters: imported.chapters.count
                )
                modelContext.insert(book)
                for meta in imported.chapters {
                    modelContext.insert(Chapter(
                        index: meta.index,
                        title: meta.title,
                        url: meta.url,
                        byteOffset: meta.byteOffset,
                        byteLength: meta.byteLength,
                        book: book
                    ))
                }
                try modelContext.save()
                if ext != "m4b" {
                    sessionAudioBook = book
                }
                let msg = "已入架有声书《\(book.title)》（\(book.totalChapters) 集）"
                transferLogs.insert("✓ \(uploaded.fileName) → \(msg)", at: 0)
                return .success(msg)

            case "qtheme":
                let result = try themeManager.importPackArchiveBundle(from: uploaded.tempFileURL)
                if !result.importedFontNames.isEmpty || !result.importedFonts.isEmpty {
                    settings.refreshImportedFonts()
                    AppGlobalFontStore.shared.refreshImportedFonts()
                }
                settings.appSkin = result.pack.baseSkin
                settings.applyTypographyPresetIfAllowed(result.pack.typographyPreset, includeFont: false)
                let msg = if let extras = result.extrasSummaryText {
                    "已导入完整主题包「\(result.pack.name)」（含 \(extras)）"
                } else {
                    "已导入并启用主题包「\(result.pack.name)」"
                }
                transferLogs.insert("✓ \(uploaded.fileName) → \(msg)", at: 0)
                return .success(msg)

            case "guanyesplash":
                let item = try LaunchAnimationStore.shared.importFile(from: uploaded.tempFileURL)
                LaunchAnimationStore.shared.activeAnimationID = item.id
                let msg = "已导入并启用启动动画「\(item.name)」"
                transferLogs.insert("✓ \(uploaded.fileName) → \(msg)", at: 0)
                return .success(msg)

            case "guanyeloader":
                let item = try LoadingAnimationStore.shared.importFile(from: uploaded.tempFileURL)
                LoadingAnimationStore.shared.activeAnimationID = item.id
                let msg = "已导入并启用加载动画「\(item.name)」"
                transferLogs.insert("✓ \(uploaded.fileName) → \(msg)", at: 0)
                return .success(msg)

            case "guanyewidget":
                let data = try Data(contentsOf: uploaded.tempFileURL)
                let widget = try JournalWidgetStore.shared.importWidget(from: data, addToBoard: true)
                let msg = "已导入手帐小组件「\(widget.name)」"
                transferLogs.insert("✓ \(uploaded.fileName) → \(msg)", at: 0)
                return .success(msg)

            case "zip":
                let prepared = try await AppFileImport.prepareExternal(uploaded.tempFileURL)
                let outcome = try AppFileImport.commitPreparedExternal(
                    prepared,
                    originalURL: uploaded.tempFileURL,
                    themeManager: themeManager,
                    settings: settings,
                    modelContext: modelContext
                )
                transferLogs.insert("✓ \(uploaded.fileName) → \(outcome.message)", at: 0)
                return .success(outcome.message)

            case "json":
                let data = try Data(contentsOf: uploaded.tempFileURL)
                let msg = try AppFileImport.commitJSONData(
                    data,
                    fileName: uploaded.fileName,
                    themeManager: themeManager,
                    settings: settings,
                    modelContext: modelContext
                )
                transferLogs.insert("✓ \(uploaded.fileName) → \(msg)", at: 0)
                return .success(msg)

            case "ttf", "otf", "ttc":
                let imported = try CustomFontManager.importFont(from: uploaded.tempFileURL)
                settings.refreshImportedFonts()
                let msg = "已导入字体「\(imported.displayName)」"
                transferLogs.insert("✓ \(uploaded.fileName) → \(msg)", at: 0)
                return .success(msg)

            default:
                throw BookProviderError.parseError("暂不支持 .\(ext) 格式")
            }
        } catch {
            transferLogs.insert("✕ \(uploaded.fileName) → \(error.localizedDescription)", at: 0)
            return .failure(error)
        }
    }

    /// Detects and imports `.guanyesplash`, `.guanyeloader`, or `.guanyewidget` JSON packages.
    @MainActor
    static func tryImportCustomPackageJSON(_ data: Data, fileName: String) -> String? {
        let lowerName = fileName.lowercased()
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["schemaVersion"] != nil else {
            return nil
        }
        // Journal widget package (`.guanyewidget.json` or has `engine` + `blocks`/`htmlTemplate`)
        if lowerName.contains("guanyewidget") || obj["engine"] != nil {
            if let widget = try? JournalWidgetStore.shared.importWidget(from: data, addToBoard: true) {
                return "已导入手帐小组件「\(widget.name)」"
            }
        }
        if let kindRaw = obj["kind"] as? String {
            let isLoader = lowerName.contains("guanyeloader")
                || kindRaw == LoadingAnimationKind.customSticker.rawValue
                || kindRaw == LoadingAnimationKind.systemSpinner.rawValue
                || kindRaw == LoadingAnimationKind.builtInFlipBook.rawValue
                || kindRaw == LoadingAnimationKind.builtInInkDots.rawValue
                || kindRaw == LoadingAnimationKind.builtInOrbitRing.rawValue
                || obj["stickerMotion"] != nil
            let isLaunch = lowerName.contains("guanyesplash")
                || kindRaw == LaunchAnimationKind.video.rawValue
                || kindRaw == LaunchAnimationKind.builtInPageTurn.rawValue
                || kindRaw == LaunchAnimationKind.builtInLiquidRipple.rawValue
                || kindRaw == LaunchAnimationKind.builtInInkWash.rawValue
                || obj["suggestedDuration"] != nil
                || obj["tagline"] != nil
                || (obj["htmlContent"] as? String)?.contains("{{appName}}") == true

            if isLaunch && !isLoader {
                if let item = try? LaunchAnimationStore.shared.importPackageData(data) {
                    LaunchAnimationStore.shared.activeAnimationID = item.id
                    return "已导入并启用启动动画「\(item.name)」"
                }
            } else if isLoader || LoadingAnimationKind(rawValue: kindRaw) != nil {
                if let item = try? LoadingAnimationStore.shared.importPackageData(data) {
                    LoadingAnimationStore.shared.activeAnimationID = item.id
                    return "已导入并启用加载动画「\(item.name)」"
                }
            }
        }
        return nil
    }
}
