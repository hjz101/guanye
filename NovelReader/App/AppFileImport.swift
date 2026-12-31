import Foundation
import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import ZIPFoundation

/// Result of off-main-thread staging & parsing for an externally opened file or ZIP archive.
struct PreparedExternalImport: Sendable {
    let originalFileName: String
    let resolvedExtension: String
    let book: ImportedLocalBook?
    let stagedFileURL: URL?
    let cleanupDirectory: URL?
    let zipIsThemeBundle: Bool
    let zipIsThemeCollection: Bool
    let zipExtractedBooks: [(book: ImportedLocalBook, fileName: String)]
    let zipExtractedAuxiliaryFiles: [URL]

    func cleanup() {
        if let cleanupDirectory {
            try? FileManager.default.removeItem(at: cleanupDirectory)
        }
    }
}

enum AppFileImport {
    static let zipAuxiliaryExtensions: Set<String> = [
        "qtheme", "qthemeset", "red", "qitheme", "qipreset", "styles", "css", "svg",
        "json", "guanyesplash", "guanyeloader", "guanyewidget", "guanyedetail", "guanyebackup", "guanyearchive", "ttf", "otf", "ttc"
    ]
    static let zipDocumentBookExtensions: Set<String> = [
        "txt", "epub", "pdf", "cbz", "mobi", "azw3", "azw", "prc"
    ]
    static let knownExtensions: Set<String> =
        zipAuxiliaryExtensions
            .union(zipDocumentBookExtensions)
            .union(LocalAudioProvider.supportedExtensions)
            .union(["zip"])

    /// Only parsing/copying happens before the lock gate; model and UI commits happen afterwards.
    /// Always stages external/iCloud URLs via `NSFileCoordinator` first so FileProvider URLs never fail.
    static func prepare(_ url: URL) async throws -> ImportedLocalBook? {
        let ext = url.pathExtension.lowercased()
        let isAudio = LocalAudioProvider.supportedExtensions.contains(ext)
        guard isAudio || zipDocumentBookExtensions.contains(ext) else { return nil }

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

    /// Scans `Documents/Inbox` for any files or folders iOS copied into the app sandbox via Share / "Copy to 观页"
    /// that might still be awaiting import after a cold start, warm share, or interrupted launch.
    static func pendingInboxFileURLs(fileManager: FileManager = .default) -> [URL] {
        guard let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else { return [] }
        let inbox = docs.appendingPathComponent("Inbox", isDirectory: true)
        guard let entries = try? fileManager.contentsOfDirectory(
            at: inbox,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return entries
            .filter {
                guard !$0.lastPathComponent.hasPrefix("ShareInbox-") else { return false }
                let rv = try? $0.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey])
                return rv?.isRegularFile == true || rv?.isDirectory == true
            }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Full off-main-thread preparation for external share / Open-in / ZIP imports.
    /// Stages the incoming file via `NSFileCoordinator`, inspects content & magic bytes to distinguish
    /// books, comics, audio, book sources, themes, widgets, splash/loader packages, rules, and fonts.
    static func prepareExternal(_ url: URL) async throws -> PreparedExternalImport {
        let originalFileName = url.lastPathComponent
        let (stagedURL, cleanupDir) = try await Task.detached(priority: .userInitiated) {
            try SystemFilePicker.stageReadableCopy(from: url)
        }.value

        do {
            // Support importing an entire folder dropped/opened from iOS Files
            let isDir = (try? stagedURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            if isDir {
                return try await prepareDirectoryImport(
                    at: stagedURL,
                    cleanupDir: cleanupDir,
                    originalFileName: originalFileName
                )
            }

            var ext = resolveEffectiveExtension(for: stagedURL, fallbackName: originalFileName)

            // Many Chinese book sources / AI theme configs / replace rules / httpTTS files are shared as `.txt`.
            // Sniff structured JSON payloads first so they are auto-routed instead of imported as novels.
            if ext == "txt" {
                let isStructuredJSON = await Task.detached(priority: .userInitiated) {
                    sniffTextFileAsStructuredJSON(at: stagedURL, fileName: originalFileName)
                }.value
                if isStructuredJSON {
                    ext = "json"
                }
            }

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
                    zipIsThemeCollection: false,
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
                    zipIsThemeCollection: false,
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
                zipIsThemeCollection: false,
                zipExtractedBooks: [],
                zipExtractedAuxiliaryFiles: []
            )
        } catch {
            try? FileManager.default.removeItem(at: cleanupDir)
            throw error
        }
    }

    /// Prepares a `.zip` archive: detects `.qtheme` (`theme.json`), `.qthemeset` (`themes.json`),
    /// Leaflow `.qitheme`/`.qipreset` (`manifest.json`), `.epub`, mixed payloads, or `.cbz` comics.

    /// Commits a single auxiliary file (`.qtheme`, `.json`, `.guanyesplash`, `.guanyeloader`, `.guanyewidget`, `.styles`, `.css`, `.svg`, font).
    @MainActor
    static func commitAuxiliaryFile(
        at localURL: URL,
        displayFileName: String,
        themeManager: ThemeManager,
        settings: ReaderSettingsStore,
        modelContext: ModelContext,
        ttsConfig: TTSEngineConfigStore? = nil
    ) throws -> (category: ExternalImportCategory, message: String) {
        var ext = resolveEffectiveExtension(for: localURL, fallbackName: displayFileName)
        if ext == "txt" && sniffTextFileAsStructuredJSON(at: localURL, fileName: displayFileName) {
            ext = "json"
        }
        switch ext {
        case "json":
            let data = try Data(contentsOf: localURL, options: .mappedIfSafe)
            return try commitJSONDataClassified(
                data,
                fileName: displayFileName,
                themeManager: themeManager,
                settings: settings,
                modelContext: modelContext,
                ttsConfig: ttsConfig
            )

        case "qtheme", "red", "qitheme", "qipreset":
            let result = try themeManager.importPackArchiveBundle(from: localURL)
            if !result.importedFontNames.isEmpty || !result.importedFonts.isEmpty {
                settings.refreshImportedFonts()
                AppGlobalFontStore.shared.refreshImportedFonts()
            }
            settings.appSkin = result.pack.baseSkin
            settings.applyTypographyPresetIfAllowed(result.pack.typographyPreset, includeFont: false)
            if let extras = result.extrasSummaryText {
                return (.theme, "已导入完整主题包「\(result.pack.name)」（含 \(extras)）")
            }
            return (.theme, "已导入并启用主题包「\(result.pack.name)」")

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
            let msg = added > 0 ? "已导入主题合集包（共 \(added) 套主题）" : "合集包内未发现可导入的主题"
            return (.theme, msg)

        case "styles", "css":
            let saved = try ExternalStylesImporter.importIntoLibrary(from: localURL, assetStore: themeManager.assetStore)
            return (.styleAsset, "已导入样式预设（共 \(saved.count) 条至主题素材库）")

        case "svg":
            let rawSVG = try String(contentsOf: localURL, encoding: .utf8)
            let name = URL(fileURLWithPath: displayFileName).deletingPathExtension().lastPathComponent
            let saved = try themeManager.assetStore.saveLibrarySVG(name: name, rawSVG: rawSVG)
            return (.styleAsset, "已导入矢量素材「\(saved.name)」至主题素材库")

        case "guanyesplash":
            let item = try LaunchAnimationStore.shared.importFile(from: localURL)
            LaunchAnimationStore.shared.activeAnimationID = item.id
            LaunchAnimationStore.shared.isEnabled = true
            return (.launchAnimation, "已导入并启用启动动画「\(item.name)」")

        case "guanyeloader":
            let item = try LoadingAnimationStore.shared.importFile(from: localURL)
            LoadingAnimationStore.shared.activeAnimationID = item.id
            return (.loadingAnimation, "已导入并启用加载动画「\(item.name)」")

        case "guanyewidget":
            let data = try Data(contentsOf: localURL, options: .mappedIfSafe)
            let widget = try JournalWidgetStore.shared.importWidget(from: data, addToBoard: true)
            return (.widget, "已导入手帐小组件「\(widget.name)」")

        case "guanyedetail":
            let data = try Data(contentsOf: localURL, options: .mappedIfSafe)
            let fallbackName = URL(fileURLWithPath: displayFileName)
                .deletingPathExtension()
                .deletingPathExtension()
                .lastPathComponent
            let imported = try BookDetailTemplateStore.shared.importTemplates(
                from: data,
                defaultName: fallbackName.isEmpty ? "导入的详情页" : fallbackName
            )
            let msg = imported.count == 1
                ? "已导入书籍详情页模板「\(imported[0].name)」至模板库"
                : "已导入 \(imported.count) 套书籍详情页模板至模板库"
            return (.styleAsset, msg)

        case "guanyereport":
            let data = try Data(contentsOf: localURL, options: .mappedIfSafe)
            let fallbackName = URL(fileURLWithPath: displayFileName)
                .deletingPathExtension()
                .deletingPathExtension()
                .lastPathComponent
            let imported = try MonthlyReportTemplateStore.shared.importTemplates(
                from: data,
                defaultName: fallbackName.isEmpty ? "导入的月报模板" : fallbackName,
                selectFirst: true
            )
            let msg = imported.count == 1
                ? "已导入并启用月报模板「\(imported[0].name)」"
                : "已导入 \(imported.count) 套自定义月报模板"
            return (.styleAsset, msg)

        case "guanyebackup":
            let savedURL = try LocalBackupSnapshotService.shared.importExternalBackupFile(from: localURL)
            return (.backup, "已收录本地备份「\(savedURL.lastPathComponent)」，请前往 设置 → 本地备份与时光机 预览差异并确认恢复")

        case "guanyearchive":
            let data = try Data(contentsOf: localURL, options: .mappedIfSafe)
            let outcome = try AICompanionArchivePackageService.importPackage(
                from: data,
                modelContext: modelContext
            )
            return (.backup, outcome.summaryMessage)

        case "ttf", "otf", "ttc":
            let font = try CustomFontManager.importFont(from: localURL)
            settings.refreshImportedFonts()
            settings.customFontPostScriptName = font.postScriptName
            return (.font, "已导入并启用字体「\(font.displayName)」")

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
        modelContext: ModelContext,
        ttsConfig: TTSEngineConfigStore? = nil
    ) throws -> ExternalImportOutcome {
        defer {
            prepared.cleanup()
            cleanupInboxFileIfNeeded(originalURL)
        }

        if let book = prepared.book {
            try commitBook(book, originalURL: originalURL, modelContext: modelContext, fileName: prepared.originalFileName)
            let category: ExternalImportCategory = switch book.sourceType {
            case .localAudio: .audiobook
            case .localCBZ: .manga
            default: .book
            }
            return ExternalImportOutcome(category: category, message: "已导入《\(book.title)》至书架", importedBooksCount: 1)
        }

        if prepared.zipIsThemeCollection, let stagedURL = prepared.stagedFileURL {
            let importedPacks = try ThemeCollectionArchiveService.importCollection(from: stagedURL, assetStore: themeManager.assetStore)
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
            let msg = added > 0 ? "已导入主题合集包（共 \(added) 套主题）" : "合集包内未发现可导入的主题"
            return ExternalImportOutcome(category: .theme, message: msg, importedBooksCount: 0)
        }

        if prepared.zipIsThemeBundle, let stagedURL = prepared.stagedFileURL {
            let result = try themeManager.importPackArchiveBundle(from: stagedURL)
            if !result.importedFontNames.isEmpty || !result.importedFonts.isEmpty {
                settings.refreshImportedFonts()
                AppGlobalFontStore.shared.refreshImportedFonts()
            }
            settings.appSkin = result.pack.baseSkin
            settings.applyTypographyPresetIfAllowed(result.pack.typographyPreset, includeFont: false)
            if let extras = result.extrasSummaryText {
                return ExternalImportOutcome(category: .theme, message: "已导入完整主题包「\(result.pack.name)」（含 \(extras)）", importedBooksCount: 0)
            }
            return ExternalImportOutcome(category: .theme, message: "已导入并启用主题包「\(result.pack.name)」", importedBooksCount: 0)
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

            var auxResults: [(category: ExternalImportCategory, message: String)] = []
            for auxURL in prepared.zipExtractedAuxiliaryFiles {
                if let res = try? commitAuxiliaryFile(
                    at: auxURL,
                    displayFileName: auxURL.lastPathComponent,
                    themeManager: themeManager,
                    settings: settings,
                    modelContext: modelContext,
                    ttsConfig: ttsConfig
                ) {
                    auxResults.append(res)
                }
            }

            if bookCount == 0 && auxResults.isEmpty {
                throw BookProviderError.parseError("ZIP 压缩包内文件无法识别或格式不受支持")
            }
            if bookCount == 0 && auxResults.count == 1 {
                return ExternalImportOutcome(category: auxResults[0].category, message: auxResults[0].message, importedBooksCount: 0)
            }
            var parts: [String] = []
            if bookCount > 0 { parts.append("\(bookCount) 本书") }
            if !auxResults.isEmpty { parts.append("\(auxResults.count) 项配置/资源") }
            let category: ExternalImportCategory = (bookCount > 0 && auxResults.isEmpty) ? .book : .mixed
            let sourceLabel = prepared.resolvedExtension == "folder" ? "文件夹" : "ZIP"
            return ExternalImportOutcome(category: category, message: "已从\(sourceLabel)导入 \(parts.joined(separator: "、"))", importedBooksCount: bookCount)
        }

        if let stagedURL = prepared.stagedFileURL {
            let result = try commitAuxiliaryFile(
                at: stagedURL,
                displayFileName: prepared.originalFileName,
                themeManager: themeManager,
                settings: settings,
                modelContext: modelContext,
                ttsConfig: ttsConfig
            )
            return ExternalImportOutcome(category: result.category, message: result.message, importedBooksCount: 0)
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
}
