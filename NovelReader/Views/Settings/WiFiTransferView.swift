import SwiftData
import SwiftUI
import UIKit

struct WiFiTransferView: View {
    private let startsServer: Bool
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    @State private var server: WiFiTransferServer?
    @State private var serverURL: String?
    @State private var errorMessage: String?
    @State private var copiedHint = false
    @State private var transferLogs: [String] = []
    @State private var sessionAudioBook: Book? = nil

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

                        Text("请确保手机与电脑连接在同一个 Wi-Fi 下，在电脑浏览器打开下方地址即可拖拽导入 TXT、EPUB、书源、字体与 .qtheme 主题包。")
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
            guard startsServer else { return }
            UIApplication.shared.isIdleTimerDisabled = true
            startServer()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            server?.stop()
            server = nil
        }
    }

    @MainActor
    static func importBookSources(_ sources: [LegadoBookSource], into modelContext: ModelContext) throws -> String {
        let existing = (try? modelContext.fetch(FetchDescriptor<BookSourceRecord>())) ?? []
        for var src in sources {
            src.enabled = false
            let raw = src.toPrettyJSONString()
            if let hit = existing.first(where: { $0.sourceURL == src.bookSourceUrl }) {
                hit.name = src.bookSourceName
                hit.groupName = src.bookSourceGroup ?? ""
                hit.enabled = src.enabled
                hit.rawJSON = raw
                hit.updatedAt = .now
            } else {
                modelContext.insert(BookSourceRecord(
                    sourceURL: src.bookSourceUrl,
                    name: src.bookSourceName,
                    groupName: src.bookSourceGroup ?? "",
                    enabled: src.enabled,
                    rawJSON: raw
                ))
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
        let ext = uploaded.tempFileURL.pathExtension.lowercased()
        do {
            switch ext {
            case "txt", "epub":
                let tempURL = uploaded.tempFileURL
                let imported = try await Task.detached(priority: .userInitiated) {
                    if ext == "epub" {
                        return try LocalEPUBProvider().importFile(from: tempURL)
                    } else {
                        return try LocalTXTProvider().importFile(from: tempURL)
                    }
                }.value

                let book = Book(
                    id: imported.bookID,
                    title: imported.title,
                    author: imported.author,
                    intro: imported.intro,
                    sourceType: imported.sourceType,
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
                let msg = "已入架《\(book.title)》（\(book.totalChapters) 章）"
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
                let imported = try themeManager.importPackArchive(from: uploaded.tempFileURL)
                settings.appSkin = imported.baseSkin
                let msg = "已导入并启用主题包「\(imported.name)」"
                transferLogs.insert("✓ \(uploaded.fileName) → \(msg)", at: 0)
                return .success(msg)

            case "json":
                let data = try Data(contentsOf: uploaded.tempFileURL)
                if uploaded.fileName.lowercased().contains(".qtheme") || (try? JSONDecoder().decode(ThemePack.self, from: data)) != nil {
                    let imported = try themeManager.importPackJSON(data)
                    settings.appSkin = imported.baseSkin
                    let msg = "已导入并启用主题「\(imported.name)」"
                    transferLogs.insert("✓ \(uploaded.fileName) → \(msg)", at: 0)
                    return .success(msg)
                }
                if let sources = try? LegadoBookSource.decodeSources(from: data) {
                    let msg = try Self.importBookSources(sources, into: modelContext)
                    transferLogs.insert("✓ \(uploaded.fileName) → \(msg)", at: 0)
                    return .success(msg)
                } else {
                    let rules = try ReplaceRuleEngine.decodeLegadoRules(from: data)
                    let msg = try ReplaceRuleImporter.importRules(rules, into: modelContext).message
                    transferLogs.insert("✓ \(uploaded.fileName) → \(msg)", at: 0)
                    return .success(msg)
                }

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
}
