import Foundation
import SwiftData
import ZIPFoundation

/// Result of off-main-thread staging & parsing for an externally opened file or ZIP archive.
struct PreparedExternalImport: Sendable {
    let originalFileName: String
    let resolvedExtension: String
    let book: ImportedLocalBook?
    let stagedFileURL: URL?
    let cleanupDirectory: URL?
    let zipIsThemeBundle: Bool
    let zipExtractedBooks: [(book: ImportedLocalBook, fileName: String)]
    let zipExtractedAuxiliaryFiles: [URL]

    func cleanup() {
        if let cleanupDirectory {
            try? FileManager.default.removeItem(at: cleanupDirectory)
        }
    }
}

enum AppFileImport {
    private static let zipAuxiliaryExtensions: Set<String> = [
        "qtheme", "qthemeset", "red", "qitheme", "qipreset", "styles", "json", "guanyesplash", "guanyeloader", "guanyewidget", "ttf", "otf", "ttc"
    ]
    private static let zipDocumentBookExtensions: Set<String> = [
        "txt", "epub", "pdf", "cbz"
    ]

    /// Only parsing/copying happens before the lock gate; model and UI commits happen afterwards.
    /// Always stages external/iCloud URLs via `NSFileCoordinator` first so FileProvider URLs never fail.
    static func prepare(_ url: URL) async throws -> ImportedLocalBook? {
        let ext = url.pathExtension.lowercased()
        let isAudio = LocalAudioProvider.supportedExtensions.contains(ext)
        guard isAudio || ext == "epub" || ext == "txt" || ext == "pdf" || ext == "cbz" else { return nil }

        let (stagedURL, cleanupDir) = try await Task.detached(priority: .userInitiated) {
            try SystemFilePicker.stageReadableCopy(from: url)
        }.value
        defer { try? FileManager.default.removeItem(at: cleanupDir) }

        if isAudio {
            return try await LocalAudioProvider().importAudioFiles(from: [stagedURL])
        }
        return try await Task.detached(priority: .userInitiated) {
            try parseBookFile(at: stagedURL, ext: ext)
        }.value
    }

    /// Full off-main-thread preparation for external share / Open-in / ZIP imports.
    /// Stages the incoming file via `NSFileCoordinator`, parses books/comics/audio/ZIPs in background,
    /// and returns a ready-to-commit payload with its temp cleanup handle.
    static func prepareExternal(_ url: URL) async throws -> PreparedExternalImport {
        let originalFileName = url.lastPathComponent
        let (stagedURL, cleanupDir) = try await Task.detached(priority: .userInitiated) {
            try SystemFilePicker.stageReadableCopy(from: url)
        }.value

        do {
            let ext = resolveEffectiveExtension(for: stagedURL, fallbackName: originalFileName)

            if LocalAudioProvider.supportedExtensions.contains(ext) {
                let imported = try await LocalAudioProvider().importAudioFiles(from: [stagedURL])
                try? FileManager.default.removeItem(at: cleanupDir)
                return PreparedExternalImport(
                    originalFileName: originalFileName,
                    resolvedExtension: ext,
                    book: imported,
                    stagedFileURL: nil,
                    cleanupDirectory: nil,
                    zipIsThemeBundle: false,
                    zipExtractedBooks: [],
                    zipExtractedAuxiliaryFiles: []
                )
            }

            if zipDocumentBookExtensions.contains(ext) {
                let imported = try await Task.detached(priority: .userInitiated) {
                    try parseBookFile(at: stagedURL, ext: ext)
                }.value
                try? FileManager.default.removeItem(at: cleanupDir)
                return PreparedExternalImport(
                    originalFileName: originalFileName,
                    resolvedExtension: ext,
                    book: imported,
                    stagedFileURL: nil,
                    cleanupDirectory: nil,
                    zipIsThemeBundle: false,
                    zipExtractedBooks: [],
                    zipExtractedAuxiliaryFiles: []
                )
            }

            if ext == "zip" {
                return try await prepareZIPArchive(
                    at: stagedURL,
                    cleanupDir: cleanupDir,
                    originalFileName: originalFileName
                )
            }

            return PreparedExternalImport(
                originalFileName: originalFileName,
                resolvedExtension: ext,
                book: nil,
                stagedFileURL: stagedURL,
                cleanupDirectory: cleanupDir,
                zipIsThemeBundle: false,
                zipExtractedBooks: [],
                zipExtractedAuxiliaryFiles: []
            )
        } catch {
            try? FileManager.default.removeItem(at: cleanupDir)
            throw error
        }
    }

    /// Prepares a `.zip` archive: detects `.qtheme` bundles (`theme.json`), mixed document/source/theme/font/audio
    /// archives, or pure image comic archives (`.cbz`-compatible).
    static func prepareZIPArchive(
        at stagedZIPURL: URL,
        cleanupDir: URL,
        originalFileName: String
    ) async throws -> PreparedExternalImport {
        let inspection = try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let extractDir = cleanupDir.appendingPathComponent("zip_extract", isDirectory: true)
            let archive = try Archive(url: stagedZIPURL, accessMode: .read)
            try LocalArchiveSafety.preflight(archive, destination: extractDir)

            var hasThemeManifest = false
            var isEPUBArchive = false
            var hasImportablePayloads = false
            var hasImages = false

            for entry in archive where entry.type != .directory {
                let path = entry.path
                let baseName = (path as NSString).lastPathComponent
                if path.contains("__MACOSX") || baseName.hasPrefix(".") { continue }

                let normalizedPath = path.lowercased()
                if normalizedPath == "meta-inf/container.xml" || normalizedPath == "mimetype" {
                    isEPUBArchive = true
                }
                if baseName.lowercased() == "theme.json" {
                    hasThemeManifest = true
                    break
                }
                let ext = (baseName as NSString).pathExtension.lowercased()
                if zipDocumentBookExtensions.contains(ext)
                    || zipAuxiliaryExtensions.contains(ext)
                    || LocalAudioProvider.supportedExtensions.contains(ext) {
                    hasImportablePayloads = true
                } else if LocalCBZProvider.supportedExtensions.contains(ext) {
                    hasImages = true
                }
            }

            if hasThemeManifest {
                return (
                    isThemeBundle: true,
                    comicBook: nil as ImportedLocalBook?,
                    extractedBooks: [] as [(book: ImportedLocalBook, fileName: String)],
                    audioURLs: [] as [URL],
                    auxiliaryURLs: [] as [URL]
                )
            }

            if isEPUBArchive {
                let epubBook = try LocalEPUBProvider().importFile(from: stagedZIPURL)
                return (
                    isThemeBundle: false,
                    comicBook: epubBook as ImportedLocalBook?,
                    extractedBooks: [] as [(book: ImportedLocalBook, fileName: String)],
                    audioURLs: [] as [URL],
                    auxiliaryURLs: [] as [URL]
                )
            }

            if hasImportablePayloads {
                try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
                try LocalArchiveSafety.extract(archive, to: extractDir)

                let discoveredFiles = collectRegularFiles(in: extractDir)

                var extractedBooks: [(book: ImportedLocalBook, fileName: String)] = []
                var audioURLs: [URL] = []
                var auxiliaryURLs: [URL] = []

                for fileURL in discoveredFiles {
                    let ext = fileURL.pathExtension.lowercased()
                    if zipDocumentBookExtensions.contains(ext) {
                        if let imported = try? parseBookFile(at: fileURL, ext: ext) {
                            extractedBooks.append((imported, fileURL.lastPathComponent))
                        }
                    } else if LocalAudioProvider.supportedExtensions.contains(ext) {
                        audioURLs.append(fileURL)
                    } else if zipAuxiliaryExtensions.contains(ext) {
                        auxiliaryURLs.append(fileURL)
                    }
                }

                return (
                    isThemeBundle: false,
                    comicBook: nil as ImportedLocalBook?,
                    extractedBooks: extractedBooks,
                    audioURLs: audioURLs,
                    auxiliaryURLs: auxiliaryURLs
                )
            }

            if hasImages {
                let comic = try LocalCBZProvider().importFile(from: stagedZIPURL)
                return (
                    isThemeBundle: false,
                    comicBook: comic as ImportedLocalBook?,
                    extractedBooks: [] as [(book: ImportedLocalBook, fileName: String)],
                    audioURLs: [] as [URL],
                    auxiliaryURLs: [] as [URL]
                )
            }

            throw BookProviderError.parseError("ZIP 压缩包内未找到可导入的书籍、书源、主题、动效、字体或漫画图片")
        }.value

        if inspection.isThemeBundle {
            return PreparedExternalImport(
                originalFileName: originalFileName,
                resolvedExtension: "zip",
                book: nil,
                stagedFileURL: stagedZIPURL,
                cleanupDirectory: cleanupDir,
                zipIsThemeBundle: true,
                zipExtractedBooks: [],
                zipExtractedAuxiliaryFiles: []
            )
        }

        if let comic = inspection.comicBook {
            try? FileManager.default.removeItem(at: cleanupDir)
            return PreparedExternalImport(
                originalFileName: originalFileName,
                resolvedExtension: "zip",
                book: comic,
                stagedFileURL: nil,
                cleanupDirectory: nil,
                zipIsThemeBundle: false,
                zipExtractedBooks: [],
                zipExtractedAuxiliaryFiles: []
            )
        }

        var allBooks = inspection.extractedBooks
        var preparedSucceeded = false
        defer {
            if !preparedSucceeded {
                for item in allBooks {
                    LocalFileStorage.deleteBookFiles(for: item.book.bookID)
                }
            }
        }
        if !inspection.audioURLs.isEmpty {
            let audioBook = try await LocalAudioProvider().importAudioFiles(from: inspection.audioURLs)
            allBooks.append((audioBook, originalFileName))
        }

        guard !allBooks.isEmpty || !inspection.auxiliaryURLs.isEmpty else {
            throw BookProviderError.parseError("ZIP 压缩包内未解析到有效可导入文件")
        }

        let keepCleanup = !inspection.auxiliaryURLs.isEmpty
        if !keepCleanup {
            try? FileManager.default.removeItem(at: cleanupDir)
        }

        preparedSucceeded = true
        return PreparedExternalImport(
            originalFileName: originalFileName,
            resolvedExtension: "zip",
            book: nil,
            stagedFileURL: nil,
            cleanupDirectory: keepCleanup ? cleanupDir : nil,
            zipIsThemeBundle: false,
            zipExtractedBooks: allBooks,
            zipExtractedAuxiliaryFiles: inspection.auxiliaryURLs
        )
    }

    /// Strips UTF-8 BOM, converts UTF-16/GB18030 text to UTF-8, and unwraps Markdown JSON code fences
    /// so external `.json` files exported from Android/Windows/AI decode cleanly.
    nonisolated static func normalizedJSONData(from rawData: Data) -> Data {
        var data = rawData
        // Strip UTF-8 BOM (EF BB BF)
        if data.count >= 3 && data[0] == 0xEF && data[1] == 0xBB && data[2] == 0xBF {
            data = data.dropFirst(3)
        }
        if (try? JSONSerialization.jsonObject(with: data)) != nil {
            return data
        }

        let text: String? = {
            if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
            if let utf16 = String(data: data, encoding: .utf16) { return utf16 }
            let gbEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
            if let gbk = String(data: data, encoding: String.Encoding(rawValue: gbEnc)) { return gbk }
            return nil
        }()

        guard let rawText = text?.trimmingCharacters(in: .whitespacesAndNewlines), !rawText.isEmpty else {
            return data
        }
        if let utf8 = rawText.data(using: .utf8), (try? JSONSerialization.jsonObject(with: utf8)) != nil {
            return utf8
        }
        if let extracted = ThemeManager.extractJSONObjectString(from: rawText),
           let extractedData = extracted.data(using: .utf8),
           (try? JSONSerialization.jsonObject(with: extractedData)) != nil {
            return extractedData
        }
        // Extract first balanced JSON array `[...]` if wrapped in prose/Markdown
        if let start = rawText.firstIndex(of: "["), let end = rawText.lastIndex(of: "]"), start < end {
            let slice = String(rawText[start...end])
            if let sliceData = slice.data(using: .utf8), (try? JSONSerialization.jsonObject(with: sliceData)) != nil {
                return sliceData
            }
        }
        return data
    }

    /// Unified JSON dispatcher for external Open-in, ZIP contents, and Wi-Fi Transfer:
    /// detects Themes, Splash/Loader/Widget packages, Book Source 3.0, and Replace Rules without silent failures.
    @MainActor
    static func commitJSONData(
        _ rawData: Data,
        fileName: String,
        themeManager: ThemeManager,
        settings: ReaderSettingsStore,
        modelContext: ModelContext
    ) throws -> String {
        let data = normalizedJSONData(from: rawData)
        let lowerName = fileName.lowercased()

        // 1. Explicit or structural Theme JSON detection
        let parsedObj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let looksLikeTheme = lowerName.contains(".qtheme")
            || (parsedObj != nil && (parsedObj?["chrome"] != nil || parsedObj?["readerPaper"] != nil || parsedObj?["baseSkin"] != nil))
        if looksLikeTheme {
            let pack = try themeManager.importPackJSON(data)
            settings.appSkin = pack.baseSkin
            if let preset = pack.typographyPreset {
                settings.applyTypographyPreset(preset)
            }
            return "已导入并启用主题「\(pack.name)」"
        }

        // 2. Custom package JSON (.guanyesplash / .guanyeloader / .guanyewidget)
        if let customPkgMsg = WiFiTransferView.tryImportCustomPackageJSON(data, fileName: fileName) {
            return customPkgMsg
        }

        // 3. Book Source 3.0 (single object or array)
        if let sources = try? LegadoBookSource.decodeSources(from: data), !sources.isEmpty {
            return try WiFiTransferView.importBookSources(sources, into: modelContext)
        }

        // 4. Replace Rules
        if let rules = try? ReplaceRuleEngine.decodeLegadoRules(from: data), !rules.isEmpty {
            return try ReplaceRuleImporter.importRules(rules, into: modelContext).message
        }

        // 5. Fallback ThemePack (e.g. minimal theme JSON)
        if let pack = try? themeManager.importPackJSON(data) {
            settings.appSkin = pack.baseSkin
            if let preset = pack.typographyPreset {
                settings.applyTypographyPreset(preset)
            }
            return "已导入并启用主题「\(pack.name)」"
        }

        throw BookProviderError.parseError("无法识别 JSON 文件格式（支持书源 3.0、主题配置、替换规则、动效与手帐组件）")
    }

    /// Commits a single auxiliary file (`.qtheme`, `.json`, `.guanyesplash`, `.guanyeloader`, `.guanyewidget`, font).
    @MainActor
    static func commitAuxiliaryFile(
        at localURL: URL,
        displayFileName: String,
        themeManager: ThemeManager,
        settings: ReaderSettingsStore,
        modelContext: ModelContext
    ) throws -> String {
        let ext = resolveEffectiveExtension(for: localURL, fallbackName: displayFileName)
        switch ext {
        case "json":
            let data = try Data(contentsOf: localURL)
            return try commitJSONData(
                data,
                fileName: displayFileName,
                themeManager: themeManager,
                settings: settings,
                modelContext: modelContext
            )

        case "qtheme", "red", "qitheme", "qipreset":
            let result = try themeManager.importPackArchiveBundle(from: localURL)
            if !result.importedFontNames.isEmpty {
                settings.refreshImportedFonts()
            }
            settings.appSkin = result.pack.baseSkin
            if let preset = result.pack.typographyPreset {
                settings.applyTypographyPreset(preset)
            }
            if let extras = result.extrasSummaryText {
                return "已导入完整主题包「\(result.pack.name)」（含 \(extras)）"
            }
            return "已导入并启用主题包「\(result.pack.name)」"

        case "qthemeset":
            let importedPacks = try ThemeCollectionArchiveService.importCollection(from: localURL, assetStore: themeManager.assetStore)
            var added = 0
            for pack in importedPacks.reversed() {
                if themeManager.updatePack(pack, pruneOrphans: false) {
                    added += 1
                }
            }
            if let first = importedPacks.first {
                themeManager.selectPack(first.id)
                settings.appSkin = first.baseSkin
            }
            return added > 0 ? "已导入主题合集包（共 \(added) 套主题）" : "合集包内未发现可导入的主题"

        case "styles":
            let saved = try ExternalStylesImporter.importIntoLibrary(from: localURL, assetStore: themeManager.assetStore)
            return "已导入样式预设（共 \(saved.count) 条至主题素材库）"

        case "guanyesplash":
            let item = try LaunchAnimationStore.shared.importFile(from: localURL)
            LaunchAnimationStore.shared.activeAnimationID = item.id
            LaunchAnimationStore.shared.isEnabled = true
            return "已导入启动动画「\(item.name)」"

        case "guanyeloader":
            let item = try LoadingAnimationStore.shared.importFile(from: localURL)
            LoadingAnimationStore.shared.activeAnimationID = item.id
            return "已导入加载动画「\(item.name)」"

        case "guanyewidget":
            let data = try Data(contentsOf: localURL)
            let widget = try JournalWidgetStore.shared.importWidget(from: data, addToBoard: true)
            return "已导入手帐小组件「\(widget.name)」"

        case "ttf", "otf", "ttc":
            let font = try CustomFontManager.importFont(from: localURL)
            settings.refreshImportedFonts()
            settings.customFontPostScriptName = font.postScriptName
            return "已导入并启用字体「\(font.displayName)」"

        default:
            throw BookProviderError.parseError("暂不支持导入 .\(ext.isEmpty ? "未知" : ext) 文件")
        }
    }

    @MainActor
    static func commitPreparedExternal(
        _ prepared: PreparedExternalImport,
        originalURL: URL,
        themeManager: ThemeManager,
        settings: ReaderSettingsStore,
        modelContext: ModelContext
    ) throws -> (message: String, importedBooksCount: Int) {
        defer {
            prepared.cleanup()
            cleanupInboxFileIfNeeded(originalURL)
        }

        if let book = prepared.book {
            try commitBook(book, originalURL: originalURL, modelContext: modelContext, fileName: prepared.originalFileName)
            return ("已导入《\(book.title)》至书架", 1)
        }

        if prepared.zipIsThemeBundle, let stagedURL = prepared.stagedFileURL {
            let result = try themeManager.importPackArchiveBundle(from: stagedURL)
            if !result.importedFontNames.isEmpty {
                settings.refreshImportedFonts()
            }
            settings.appSkin = result.pack.baseSkin
            if let preset = result.pack.typographyPreset {
                settings.applyTypographyPreset(preset)
            }
            if let extras = result.extrasSummaryText {
                return ("已导入完整主题包「\(result.pack.name)」（含 \(extras)）", 0)
            }
            return ("已导入并启用主题包「\(result.pack.name)」", 0)
        }

        if !prepared.zipExtractedBooks.isEmpty || !prepared.zipExtractedAuxiliaryFiles.isEmpty {
            var bookCount = 0
            do {
                for item in prepared.zipExtractedBooks {
                    try commitBook(item.book, originalURL: originalURL, modelContext: modelContext, fileName: item.fileName)
                    bookCount += 1
                }
            } catch {
                for idx in bookCount..<prepared.zipExtractedBooks.count {
                    LocalFileStorage.deleteBookFiles(for: prepared.zipExtractedBooks[idx].book.bookID)
                }
                throw error
            }

            var auxMessages: [String] = []
            for auxURL in prepared.zipExtractedAuxiliaryFiles {
                if let msg = try? commitAuxiliaryFile(
                    at: auxURL,
                    displayFileName: auxURL.lastPathComponent,
                    themeManager: themeManager,
                    settings: settings,
                    modelContext: modelContext
                ) {
                    auxMessages.append(msg)
                }
            }

            if bookCount == 0 && auxMessages.isEmpty {
                throw BookProviderError.parseError("ZIP 压缩包内文件无法识别或格式不受支持")
            }
            if bookCount == 0 && auxMessages.count == 1 {
                return (auxMessages[0], 0)
            }
            var parts: [String] = []
            if bookCount > 0 { parts.append("\(bookCount) 本书") }
            if !auxMessages.isEmpty { parts.append("\(auxMessages.count) 项配置/资源") }
            return ("已从 ZIP 导入 \(parts.joined(separator: "、"))", bookCount)
        }

        if let stagedURL = prepared.stagedFileURL {
            let msg = try commitAuxiliaryFile(
                at: stagedURL,
                displayFileName: prepared.originalFileName,
                themeManager: themeManager,
                settings: settings,
                modelContext: modelContext
            )
            return (msg, 0)
        }

        let ext = prepared.resolvedExtension
        throw BookProviderError.parseError("暂不支持导入 .\(ext.isEmpty ? "未知" : ext) 文件")
    }

    @MainActor
    static func commitBook(_ imported: ImportedLocalBook, originalURL: URL, modelContext: ModelContext, fileName: String? = nil) throws {
        let book = Book(
            id: imported.bookID, title: imported.title, author: imported.author, intro: imported.intro,
            sourceType: imported.sourceType, sourceIdentifier: imported.bookID.uuidString,
            bookURL: fileName ?? originalURL.lastPathComponent, coverLocalPath: imported.coverLocalPath,
            totalChapters: imported.chapters.count
        )
        modelContext.insert(book)
        for meta in imported.chapters {
            modelContext.insert(Chapter(index: meta.index, title: meta.title, url: meta.url,
                byteOffset: meta.byteOffset, byteLength: meta.byteLength, book: book))
        }
        do {
            try modelContext.save()
        } catch {
            modelContext.delete(book)
            LocalFileStorage.deleteBookFiles(for: imported.bookID)
            throw error
        }
    }

    /// Removes temporary copies iOS places in `Documents/Inbox` after external import completes.
    nonisolated static func cleanupInboxFileIfNeeded(_ url: URL) {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let inboxPath = docs.appendingPathComponent("Inbox", isDirectory: true).resolvingSymlinksInPath().path
        let targetPath = url.resolvingSymlinksInPath().path
        if targetPath.hasPrefix(inboxPath + "/") {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - Helpers

    private nonisolated static func collectRegularFiles(in directory: URL) -> [URL] {
        let fm = FileManager.default
        var discovered: [URL] = []
        if let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let fileURL as URL in enumerator {
                if fileURL.path.contains("__MACOSX") { continue }
                let rv = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard rv?.isRegularFile == true, rv?.isSymbolicLink != true else { continue }
                discovered.append(fileURL)
            }
        }
        discovered.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        return discovered
    }

    private nonisolated static func parseBookFile(at localURL: URL, ext: String) throws -> ImportedLocalBook {
        switch ext {
        case "epub": return try LocalEPUBProvider().importFile(from: localURL)
        case "pdf": return try LocalPDFProvider().importFile(from: localURL)
        case "cbz": return try LocalCBZProvider().importFile(from: localURL)
        default: return try LocalTXTProvider().importFile(from: localURL)
        }
    }

    private nonisolated static func resolveEffectiveExtension(for localURL: URL, fallbackName: String) -> String {
        let ext = localURL.pathExtension.lowercased()
        if !ext.isEmpty { return ext }
        let fallbackExt = URL(fileURLWithPath: fallbackName).pathExtension.lowercased()
        if !fallbackExt.isEmpty { return fallbackExt }

        // Sniff RED\x04, ZIP, or JSON magic bytes when filename lost its extension during sharing
        if let handle = try? FileHandle(forReadingFrom: localURL) {
            defer { try? handle.close() }
            if let head = try? handle.read(upToCount: 64) {
                if head.count >= 4
                    && head[0] == 0x52 && head[1] == 0x45 && head[2] == 0x44 && head[3] == 0x04 {
                    return "red"
                }
                if head.count >= 4 && head[0] == 0x50 && head[1] == 0x4B {
                    return "zip"
                }
                if let str = String(data: head, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   str.hasPrefix("{") || str.hasPrefix("[") {
                    return "json"
                }
            }
        }
        return ""
    }
}
