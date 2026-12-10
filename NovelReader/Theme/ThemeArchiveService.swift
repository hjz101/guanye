import Foundation
import ZIPFoundation

/// Exports and imports self-contained `.qtheme` ZIP theme packages (`theme.json` + `assets/*`)
/// as well as standalone `.json` theme manifests.
enum ThemeArchiveService {
    /// Exports a `ThemePack` along with all referenced wallpaper & custom icon assets into a `.qtheme` ZIP archive.
    static func exportArchive(
        pack: ThemePack,
        assetStore: ThemeAssetStore = .shared,
        outputDirectory: URL? = nil
    ) throws -> URL {
        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("qtheme_export_\(UUID().uuidString)", isDirectory: true)
        let assetsDir = stagingDir.appendingPathComponent("assets", isDirectory: true)
        try fm.createDirectory(at: assetsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingDir) }

        var exportPack = pack
        exportPack.isBuiltIn = false

        func copyAssetIfPresent(_ filename: String?) -> String? {
            guard let filename, !filename.isEmpty,
                  let sourceURL = assetStore.fileURL(for: filename) else {
                return nil
            }
            let safeName = URL(fileURLWithPath: filename).lastPathComponent
            let destURL = assetsDir.appendingPathComponent(safeName)
            if !fm.fileExists(atPath: destURL.path) {
                try? fm.copyItem(at: sourceURL, to: destURL)
            }
            return safeName
        }

        exportPack.chrome.backgroundImageFilename = copyAssetIfPresent(pack.chrome.backgroundImageFilename)
        exportPack.chrome.darkBackgroundImageFilename = copyAssetIfPresent(pack.chrome.darkBackgroundImageFilename)
        exportPack.chrome.settingsCard.backgroundImageFilename = copyAssetIfPresent(pack.chrome.settingsCard.backgroundImageFilename)
        exportPack.readerPaper.backgroundImageFilename = copyAssetIfPresent(pack.readerPaper.backgroundImageFilename)
        exportPack.readerPaper.darkBackgroundImageFilename = copyAssetIfPresent(pack.readerPaper.darkBackgroundImageFilename)

        var remappedIcons: [String: ThemeIconOverride] = [:]
        for (slotKey, ov) in pack.iconOverrides {
            var copy = ov
            copy.imageFilename = copyAssetIfPresent(ov.imageFilename)
            remappedIcons[slotKey] = copy
        }
        exportPack.iconOverrides = remappedIcons

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestData = try encoder.encode(exportPack)
        try manifestData.write(to: stagingDir.appendingPathComponent("theme.json"), options: .atomic)

        let safeTitle = pack.name
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let shortUUID = UUID().uuidString.prefix(8)
        let archiveName = "\(safeTitle.isEmpty ? "Theme" : safeTitle)_\(shortUUID).qtheme"
        let destDir = outputDirectory ?? fm.temporaryDirectory
        let destURL = destDir.appendingPathComponent(archiveName)

        try fm.zipItem(at: stagingDir, to: destURL, shouldKeepParent: false)
        return destURL
    }

    /// Removes a `.qtheme` produced by exportArchive after its share session ends.
    static func cleanupExportedArchive(at url: URL) {
        guard url.pathExtension.lowercased() == "qtheme" else { return }
        let tempRoot = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        let resolved = url.resolvingSymlinksInPath().path
        guard resolved.hasPrefix(tempRoot + "/") else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Imports either a `.qtheme` ZIP archive (with bundled `theme.json` + `assets/*`) or a standalone `.json` manifest.
    static func importArchive(
        from fileURL: URL,
        assetStore: ThemeAssetStore = .shared
    ) throws -> ThemePack {
        let didAccess = fileURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess { fileURL.stopAccessingSecurityScopedResource() }
        }

        let fm = FileManager.default
        let rawData = try Data(contentsOf: fileURL)

        // Check ZIP magic header (`PK\x03\x04`) vs plain JSON
        let isZIP = rawData.count >= 4 && rawData[0] == 0x50 && rawData[1] == 0x4B
        if !isZIP {
            let decoded = try JSONDecoder().decode(ThemePack.self, from: rawData)
            return sanitizeImportedPack(decoded, remapAsset: { _, _ in nil })
        }

        let extractDir = fm.temporaryDirectory.appendingPathComponent("qtheme_import_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: extractDir) }

        // Guard against ZIP bombs & path traversal before extracting untrusted `.qtheme` archives
        try validateArchiveLimits(at: fileURL)
        try fm.unzipItem(at: fileURL, to: extractDir)

        // Prefer a root `theme.json`; if absent, recursively locate a nested manifest.
        let manifestURL: URL
        let assetsBaseDir: URL
        let directManifest = extractDir.appendingPathComponent("theme.json")
        if fm.fileExists(atPath: directManifest.path) {
            manifestURL = directManifest
            assetsBaseDir = extractDir.appendingPathComponent("assets", isDirectory: true)
        } else if let nested = findThemeManifest(in: extractDir) {
            manifestURL = nested
            assetsBaseDir = nested.deletingLastPathComponent().appendingPathComponent("assets", isDirectory: true)
        } else {
            throw NSError(domain: "ThemeArchiveService", code: 1, userInfo: [NSLocalizedDescriptionKey: "主题包缺少 theme.json 清单文件"])
        }

        let manifestData = try Data(contentsOf: manifestURL)
        let decoded = try JSONDecoder().decode(ThemePack.self, from: manifestData)

        var importedFilenameMap: [String: String] = [:]
        func importAsset(_ ref: String?, isIcon: Bool) -> String? {
            guard let ref, !ref.isEmpty else { return nil }
            let cleanName = URL(fileURLWithPath: ref).lastPathComponent
            let cacheKey = (isIcon ? "i:" : "w:") + cleanName
            if let already = importedFilenameMap[cacheKey] { return already }

            let candidate = assetsBaseDir.appendingPathComponent(cleanName)
            let rootPath = extractDir.resolvingSymlinksInPath().path
            let resolved = candidate.resolvingSymlinksInPath().path
            guard resolved.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/"),
                  let rv = try? candidate.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  rv.isRegularFile == true, rv.isSymbolicLink != true,
                  let bytes = try? Data(contentsOf: candidate) else {
                return nil
            }
            let saved = isIcon ? try? assetStore.saveIconImage(from: bytes) : try? assetStore.saveImage(from: bytes)
            if let saved { importedFilenameMap[cacheKey] = saved }
            return saved
        }

        return sanitizeImportedPack(decoded, remapAsset: importAsset)
    }

    private static func sanitizeImportedPack(_ decoded: ThemePack, remapAsset: (String?, Bool) -> String?) -> ThemePack {
        var chrome = decoded.chrome
        chrome.backgroundImageFilename = remapAsset(chrome.backgroundImageFilename, false)
        chrome.darkBackgroundImageFilename = remapAsset(chrome.darkBackgroundImageFilename, false)
        chrome.settingsCard.backgroundImageFilename = remapAsset(chrome.settingsCard.backgroundImageFilename, false)

        var paper = decoded.readerPaper
        paper.backgroundImageFilename = remapAsset(paper.backgroundImageFilename, false)
        paper.darkBackgroundImageFilename = remapAsset(paper.darkBackgroundImageFilename, false)

        var remappedIcons: [String: ThemeIconOverride] = [:]
        for (slotKey, ov) in decoded.iconOverrides {
            var copy = ov
            copy.imageFilename = remapAsset(ov.imageFilename, true)
            if copy.imageFilename != nil || (copy.symbolName?.isEmpty == false) {
                remappedIcons[slotKey] = copy
            }
        }

        let name = decoded.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return ThemePack(
            id: UUID().uuidString,
            version: ThemePack.schemaVersion,
            name: name.isEmpty ? "导入主题包" : name,
            tagline: decoded.tagline.isEmpty ? "导入的主题包" : decoded.tagline,
            isBuiltIn: false,
            baseSkin: decoded.baseSkin,
            chrome: chrome,
            readerPaper: paper,
            chapterTitle: decoded.chapterTitle,
            commentStyle: decoded.commentStyle,
            headerFooter: decoded.headerFooter,
            typographyPreset: decoded.typographyPreset,
            iconOverrides: remappedIcons,
            chapterTitleCSS: decoded.chapterTitleCSS,
            commentBubbleCSS: decoded.commentBubbleCSS,
            godCommentCSS: decoded.godCommentCSS
        )
    }

    private static func validateArchiveLimits(at fileURL: URL) throws {
        let archive = try Archive(url: fileURL, accessMode: .read)
        let maxEntries = 64
        let maxTotalUncompressedBytes: UInt64 = 30 * 1024 * 1024 // 30 MB
        var count = 0
        var totalBytes: UInt64 = 0

        for entry in archive {
            count += 1
            if count > maxEntries {
                throw NSError(domain: "ThemeArchiveService", code: 2, userInfo: [NSLocalizedDescriptionKey: "主题包内文件数量超出安全上限"])
            }
            if entry.path.hasPrefix("/") || entry.path.contains("..") {
                throw NSError(domain: "ThemeArchiveService", code: 3, userInfo: [NSLocalizedDescriptionKey: "主题包包含不安全的路径结构"])
            }
            if entry.type == .symlink {
                throw NSError(domain: "ThemeArchiveService", code: 5, userInfo: [NSLocalizedDescriptionKey: "主题包包含不安全的符号链接"])
            }
            let (nextTotal, overflow) = totalBytes.addingReportingOverflow(entry.uncompressedSize)
            totalBytes = nextTotal
            if overflow || totalBytes > maxTotalUncompressedBytes {
                throw NSError(domain: "ThemeArchiveService", code: 4, userInfo: [NSLocalizedDescriptionKey: "主题包解压体积超出 30 MB 限制"])
            }
        }
    }

    private static func findThemeManifest(in root: URL) -> URL? {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else {
            return nil
        }
        for case let url as URL in enumerator {
            if url.lastPathComponent.lowercased() == "theme.json" {
                return url
            }
        }
        return nil
    }
}
