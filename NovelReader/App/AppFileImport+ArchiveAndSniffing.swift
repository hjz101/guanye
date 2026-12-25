import Foundation
import UniformTypeIdentifiers
import ZIPFoundation

extension AppFileImport {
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
            var hasThemeCollectionManifest = false
            var hasLeaflowManifest = false
            var isEPUBArchive = false
            var hasImportablePayloads = false
            var hasImages = false

            for entry in archive where entry.type != .directory {
                let path = entry.path
                let baseName = (path as NSString).lastPathComponent
                if path.contains("__MACOSX") || baseName.hasPrefix(".") { continue }

                let normalizedPath = path.lowercased()
                let lowerBase = baseName.lowercased()
                if normalizedPath == "meta-inf/container.xml" || normalizedPath == "mimetype" {
                    isEPUBArchive = true
                }
                if lowerBase == "theme.json" {
                    hasThemeManifest = true
                    break
                }
                if lowerBase == "themes.json" {
                    hasThemeCollectionManifest = true
                }
                if lowerBase == "manifest.json" {
                    hasLeaflowManifest = true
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
                    isThemeCollection: false,
                    comicBook: nil as ImportedLocalBook?,
                    extractedBooks: [] as [(book: ImportedLocalBook, fileName: String)],
                    audioURLs: [] as [URL],
                    auxiliaryURLs: [] as [URL]
                )
            }

            if hasThemeCollectionManifest {
                return (
                    isThemeBundle: false,
                    isThemeCollection: true,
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
                    isThemeCollection: false,
                    comicBook: epubBook as ImportedLocalBook?,
                    extractedBooks: [] as [(book: ImportedLocalBook, fileName: String)],
                    audioURLs: [] as [URL],
                    auxiliaryURLs: [] as [URL]
                )
            }

            if hasLeaflowManifest && looksLikeLeaflowArchive(archive) {
                return (
                    isThemeBundle: true,
                    isThemeCollection: false,
                    comicBook: nil as ImportedLocalBook?,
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
                    if ext == "txt" && sniffTextFileAsStructuredJSON(at: fileURL, fileName: fileURL.lastPathComponent) {
                        auxiliaryURLs.append(fileURL)
                    } else if zipDocumentBookExtensions.contains(ext) {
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
                    isThemeCollection: false,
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
                    isThemeCollection: false,
                    comicBook: comic as ImportedLocalBook?,
                    extractedBooks: [] as [(book: ImportedLocalBook, fileName: String)],
                    audioURLs: [] as [URL],
                    auxiliaryURLs: [] as [URL]
                )
            }

            throw BookProviderError.parseError("ZIP 压缩包内未找到可导入的书籍、书源、主题、动效、字体或漫画图片")
        }.value

        if inspection.isThemeBundle || inspection.isThemeCollection {
            return PreparedExternalImport(
                originalFileName: originalFileName,
                resolvedExtension: "zip",
                book: nil,
                stagedFileURL: stagedZIPURL,
                cleanupDirectory: cleanupDir,
                zipIsThemeBundle: inspection.isThemeBundle,
                zipIsThemeCollection: inspection.isThemeCollection,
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
                zipIsThemeCollection: false,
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
            zipIsThemeCollection: false,
            zipExtractedBooks: allBooks,
            zipExtractedAuxiliaryFiles: inspection.auxiliaryURLs
        )
    }

    /// Prepares an imported folder (e.g. a directory containing book sources, themes, books, or fonts).
    static func prepareDirectoryImport(
        at directoryURL: URL,
        cleanupDir: URL,
        originalFileName: String
    ) async throws -> PreparedExternalImport {
        let scanned = await Task.detached(priority: .userInitiated) {
            let discoveredFiles = collectRegularFiles(in: directoryURL)
            var extractedBooks: [(book: ImportedLocalBook, fileName: String)] = []
            var audioURLs: [URL] = []
            var auxiliaryURLs: [URL] = []

            for fileURL in discoveredFiles {
                let ext = resolveEffectiveExtension(for: fileURL, fallbackName: fileURL.lastPathComponent)
                if ext == "txt" && sniffTextFileAsStructuredJSON(at: fileURL, fileName: fileURL.lastPathComponent) {
                    auxiliaryURLs.append(fileURL)
                } else if zipDocumentBookExtensions.contains(ext) {
                    if let imported = try? parseBookFile(at: fileURL, ext: ext) {
                        extractedBooks.append((imported, fileURL.lastPathComponent))
                    }
                } else if LocalAudioProvider.supportedExtensions.contains(ext) {
                    audioURLs.append(fileURL)
                } else if zipAuxiliaryExtensions.contains(ext) {
                    auxiliaryURLs.append(fileURL)
                }
            }
            return (extractedBooks: extractedBooks, audioURLs: audioURLs, auxiliaryURLs: auxiliaryURLs)
        }.value

        var allBooks = scanned.extractedBooks
        var preparedSucceeded = false
        defer {
            if !preparedSucceeded {
                for item in allBooks {
                    LocalFileStorage.deleteBookFiles(for: item.book.bookID)
                }
            }
        }
        if !scanned.audioURLs.isEmpty {
            let audioBook = try await LocalAudioProvider().importAudioFiles(from: scanned.audioURLs)
            allBooks.append((audioBook, originalFileName))
        }

        guard !allBooks.isEmpty || !scanned.auxiliaryURLs.isEmpty else {
            throw BookProviderError.parseError("文件夹内未找到可导入的书源、主题、书籍或资源文件")
        }

        let keepCleanup = !scanned.auxiliaryURLs.isEmpty
        if !keepCleanup {
            try? FileManager.default.removeItem(at: cleanupDir)
        }

        preparedSucceeded = true
        return PreparedExternalImport(
            originalFileName: originalFileName,
            resolvedExtension: "folder",
            book: nil,
            stagedFileURL: nil,
            cleanupDirectory: keepCleanup ? cleanupDir : nil,
            zipIsThemeBundle: false,
            zipIsThemeCollection: false,
            zipExtractedBooks: allBooks,
            zipExtractedAuxiliaryFiles: scanned.auxiliaryURLs
        )
    }


    nonisolated static func cleanupInboxFileIfNeeded(_ url: URL) {
        let fm = FileManager.default
        let targetPath = url.resolvingSymlinksInPath().path
        if let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            let inboxPath = docs.appendingPathComponent("Inbox", isDirectory: true).resolvingSymlinksInPath().path
            if targetPath.hasPrefix(inboxPath + "/") {
                try? fm.removeItem(at: url)
                let parent = url.deletingLastPathComponent()
                if parent.lastPathComponent.hasPrefix("ShareInbox-"),
                   parent.resolvingSymlinksInPath().path.hasPrefix(inboxPath + "/") {
                    try? fm.removeItem(at: parent)
                }
                return
            }
        }
        let shareStagingRoot = fm.temporaryDirectory
            .appendingPathComponent("ShareInboxStaging", isDirectory: true)
            .resolvingSymlinksInPath().path
        if targetPath.hasPrefix(shareStagingRoot + "/") {
            let parent = url.deletingLastPathComponent()
            if parent.resolvingSymlinksInPath().path.hasPrefix(shareStagingRoot + "/") {
                try? fm.removeItem(at: parent)
            } else {
                try? fm.removeItem(at: url)
            }
        }
    }

    // MARK: - Helpers & Content Sniffing

    /// Returns true when a `.txt` file actually carries structured JSON (book sources, theme config,
    /// Legado httpTTS voices, replace rules, splash/loader/widget package, or `.styles` JSON)
    /// rather than novel prose.
    nonisolated static func sniffTextFileAsStructuredJSON(at localURL: URL, fileName: String) -> Bool {
        let fileSize = (try? localURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard fileSize > 2, fileSize <= 20 * 1024 * 1024 else { return false }

        // Fast header pre-check before reading full file into memory
        guard let handle = try? FileHandle(forReadingFrom: localURL) else { return false }
        let head = (try? handle.read(upToCount: 4096)) ?? Data()
        try? handle.close()
        guard !head.isEmpty else { return false }

        let strippedHead: Data = (head.count >= 3 && head[0] == 0xEF && head[1] == 0xBB && head[2] == 0xBF)
            ? head.dropFirst(3)
            : head
        let headText: String? = String(data: strippedHead, encoding: .utf8)
            ?? String(data: strippedHead, encoding: .utf16)
            ?? {
                let gbEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
                return String(data: strippedHead, encoding: String.Encoding(rawValue: gbEnc))
            }()
        guard let trimmedHead = headText?.trimmingCharacters(in: .whitespacesAndNewlines),
              trimmedHead.hasPrefix("{") || trimmedHead.hasPrefix("[") || trimmedHead.hasPrefix("```") else {
            return false
        }

        guard let fullData = try? Data(contentsOf: localURL, options: .mappedIfSafe) else { return false }
        let normalized = normalizedJSONData(from: fullData)
        guard let parsed = try? JSONSerialization.jsonObject(with: normalized) else { return false }

        // Confirm it matches one of our concrete structured JSON domains (never hijack random JSON novels)
        if let obj = parsed as? [String: Any] {
            if obj["chrome"] != nil || obj["readerPaper"] != nil || obj["baseSkin"] != nil || obj["surfaceTokens"] != nil {
                return true
            }
            if obj["schemaVersion"] != nil && (obj["engine"] != nil || obj["kind"] != nil) {
                return true
            }
            if obj["bookSourceUrl"] != nil || obj["bookSourceName"] != nil {
                return true
            }
            if obj["pattern"] != nil && (obj["replacement"] != nil || obj["name"] != nil) {
                return true
            }
        }
        if let sources = try? LegadoBookSource.decodeSources(from: normalized), !sources.isEmpty {
            return true
        }
        if looksLikeLegadoHttpTTSJSON(parsed) {
            return true
        }
        if let rules = try? ReplaceRuleEngine.decodeLegadoRules(from: normalized), !rules.isEmpty {
            return true
        }
        if let entries = try? ExternalStylesImporter.parse(data: normalized, defaultName: fileName), !entries.isEmpty {
            return true
        }
        return false
    }

    nonisolated static func looksLikeLegadoHttpTTSJSON(_ json: Any?) -> Bool {
        let items: [[String: Any]]
        if let arr = json as? [[String: Any]] {
            items = arr
        } else if let obj = json as? [String: Any] {
            items = [obj]
        } else {
            return false
        }
        guard !items.isEmpty else { return false }
        return items.contains { item in
            // Must not be a book source or theme
            guard item["bookSourceUrl"] == nil, item["chrome"] == nil else { return false }
            if let html = item["html"] as? String,
               (html.contains("<script") || html.contains("getttsurl")),
               item["name"] != nil {
                return true
            }
            guard let url = item["url"] as? String, !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return false
            }
            let hasTTSHint = item["contentType"] != nil
                || item["concurrentRate"] != nil
                || item["enabledCookieJar"] != nil
                || url.contains("{{speakText}}")
                || url.contains("{{java.encodeURI(speakText")
                || (item["header"] != nil && item["name"] != nil)
            return hasTTSHint
        }
    }

    nonisolated static func looksLikeLeaflowArchive(_ archive: Archive) -> Bool {
        for entry in archive where entry.type != .directory {
            let base = (entry.path as NSString).lastPathComponent.lowercased()
            guard base == "manifest.json" else { continue }
            var data = Data()
            _ = try? archive.extract(entry) { chunk in
                if data.count < 512 * 1024 { data.append(chunk) }
            }
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               obj["preset"] != nil || obj["theme"] != nil || obj["lightPalette"] != nil || obj["formatVersion"] != nil {
                return true
            }
        }
        return false
    }

    nonisolated static func collectRegularFiles(in directory: URL) -> [URL] {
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

    nonisolated static func parseBookFile(at localURL: URL, ext: String) throws -> ImportedLocalBook {
        switch ext {
        case "epub": return try LocalEPUBProvider().importFile(from: localURL)
        case "pdf": return try LocalPDFProvider().importFile(from: localURL)
        case "cbz": return try LocalCBZProvider().importFile(from: localURL)
        case "mobi", "azw3", "azw", "prc": return try LocalMOBIProvider().importFile(from: localURL)
        default: return try LocalTXTProvider().importFile(from: localURL)
        }
    }

    nonisolated static func resolveEffectiveExtension(for localURL: URL, fallbackName: String) -> String {
        let candidateNames = [fallbackName, localURL.lastPathComponent]

        // 1. Compound / multi-segment extensions often created by iOS Share, WeChat, QQ, or Safari
        for rawName in candidateNames {
            let lower = rawName.lowercased()
            if lower.hasSuffix(".guanyewidget.json") { return "guanyewidget" }
            if lower.hasSuffix(".guanyesplash.json") { return "guanyesplash" }
            if lower.hasSuffix(".guanyeloader.json") { return "guanyeloader" }
            if lower.hasSuffix(".guanyedetail.json") { return "guanyedetail" }
            if lower.hasSuffix(".guanyebackup.zip") { return "guanyebackup" }
            if lower.hasSuffix(".qthemeset.zip") { return "qthemeset" }
            if lower.hasSuffix(".qtheme.zip") { return "qtheme" }
            if lower.hasSuffix(".qitheme.zip") { return "qitheme" }
            if lower.hasSuffix(".qipreset.zip") { return "qipreset" }
            if lower.hasSuffix(".json.txt") { return "json" }
            if lower.hasSuffix(".styles.txt") || lower.hasSuffix(".styles.json") { return "styles" }
        }

        // 2. Direct known extension on URL or fallback name
        let ext = localURL.pathExtension.lowercased()
        if knownExtensions.contains(ext) { return ext }
        let fallbackExt = URL(fileURLWithPath: fallbackName).pathExtension.lowercased()
        if knownExtensions.contains(fallbackExt) { return fallbackExt }

        // 3. Penultimate extension when download managers append `.1` / `.bin` / `.dat` / `.download`
        for rawName in candidateNames {
            let stripped = URL(fileURLWithPath: rawName).deletingPathExtension().pathExtension.lowercased()
            if knownExtensions.contains(stripped) { return stripped }
        }

        // 4. Content magic-byte sniffing when extension is missing or unrecognized
        if let handle = try? FileHandle(forReadingFrom: localURL) {
            defer { try? handle.close() }
            if let head = try? handle.read(upToCount: 256), !head.isEmpty {
                if head.count >= 4 && head[0] == 0x52 && head[1] == 0x45 && head[2] == 0x44 && head[3] == 0x04 {
                    return "red"
                }
                if head.count >= 68 {
                    let pdbSig = String(bytes: head[60..<68], encoding: .ascii) ?? ""
                    if pdbSig == "BOOKMOBI" || pdbSig == "TEXtREAd" {
                        return "mobi"
                    }
                }
                if head.count >= 5 && head[0] == 0x25 && head[1] == 0x50 && head[2] == 0x44 && head[3] == 0x46 && head[4] == 0x2D {
                    return "pdf"
                }
                if head.count >= 4 && head[0] == 0x50 && head[1] == 0x4B {
                    return "zip"
                }
                if head.count >= 4 {
                    if head[0] == 0x00 && head[1] == 0x01 && head[2] == 0x00 && head[3] == 0x00 { return "ttf" }
                    if head[0] == 0x4F && head[1] == 0x54 && head[2] == 0x54 && head[3] == 0x4F { return "otf" }
                    if head[0] == 0x74 && head[1] == 0x74 && head[2] == 0x63 && head[3] == 0x66 { return "ttc" }
                    if head[0] == 0x66 && head[1] == 0x4C && head[2] == 0x61 && head[3] == 0x43 { return "flac" }
                    if head[0] == 0x4F && head[1] == 0x67 && head[2] == 0x67 && head[3] == 0x53 { return "ogg" }
                }
                if head.count >= 12 && head[0] == 0x52 && head[1] == 0x49 && head[2] == 0x46 && head[3] == 0x46
                    && head[8] == 0x57 && head[9] == 0x41 && head[10] == 0x56 && head[11] == 0x45 {
                    return "wav"
                }
                if head.count >= 3 && head[0] == 0x49 && head[1] == 0x44 && head[2] == 0x33 {
                    return "mp3"
                }
                if head.count >= 12 && head[4] == 0x66 && head[5] == 0x74 && head[6] == 0x79 && head[7] == 0x70 {
                    let brand = String(bytes: head[8..<12], encoding: .ascii)?.uppercased() ?? ""
                    if brand.hasPrefix("M4B") { return "m4b" }
                    if brand.hasPrefix("M4A") { return "m4a" }
                }
                let textHead: Data = (head.count >= 3 && head[0] == 0xEF && head[1] == 0xBB && head[2] == 0xBF)
                    ? head.dropFirst(3)
                    : head
                if let str = String(data: textHead, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty {
                    if str.hasPrefix("{") || str.hasPrefix("[") { return "json" }
                    if str.lowercased().hasPrefix("<svg") || str.lowercased().contains("<svg ") { return "svg" }
                    return "txt"
                }
            }
        }
        return !ext.isEmpty ? ext : fallbackExt
    }
}
