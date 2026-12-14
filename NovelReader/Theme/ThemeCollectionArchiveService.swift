import Foundation
import ZIPFoundation

/// Exports and imports a deduplicated collection of multiple custom themes (`.qthemeset`).
enum ThemeCollectionArchiveService {
    struct Manifest: Codable, Sendable {
        var formatVersion: Int = 1
        var exportedAt: Date = Date()
        var packs: [ThemePack]
    }

    /// Exports all supplied custom `ThemePack`s + their deduplicated referenced assets into one `.qthemeset` ZIP.
    static func exportCollection(
        packs: [ThemePack],
        assetStore: ThemeAssetStore = .shared,
        outputDirectory: URL? = nil
    ) throws -> URL {
        guard !packs.isEmpty else {
            throw NSError(domain: "ThemeCollectionArchiveService", code: 1, userInfo: [NSLocalizedDescriptionKey: "当前没有可导出的自定义主题"])
        }

        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("qthemeset_export_\(UUID().uuidString)", isDirectory: true)
        let assetsDir = stagingDir.appendingPathComponent("assets", isDirectory: true)
        try fm.createDirectory(at: assetsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingDir) }

        var copiedAssets = Set<String>()
        func copyAssetIfPresent(_ filename: String?) -> String? {
            guard let filename, !filename.isEmpty,
                  let sourceURL = assetStore.fileURL(for: filename) else {
                return nil
            }
            let safeName = URL(fileURLWithPath: filename).lastPathComponent
            if !copiedAssets.contains(safeName) {
                let destURL = assetsDir.appendingPathComponent(safeName)
                if !fm.fileExists(atPath: destURL.path) {
                    try? fm.copyItem(at: sourceURL, to: destURL)
                }
                copiedAssets.insert(safeName)
            }
            return safeName
        }

        var exportPacks: [ThemePack] = []
        for raw in packs {
            var copy = raw
            copy.isBuiltIn = false
            copy.chrome.backgroundImageFilename = copyAssetIfPresent(raw.chrome.backgroundImageFilename)
            copy.chrome.darkBackgroundImageFilename = copyAssetIfPresent(raw.chrome.darkBackgroundImageFilename)
            copy.chrome.settingsCard.backgroundImageFilename = copyAssetIfPresent(raw.chrome.settingsCard.backgroundImageFilename)
            copy.readerPaper.backgroundImageFilename = copyAssetIfPresent(raw.readerPaper.backgroundImageFilename)
            copy.readerPaper.darkBackgroundImageFilename = copyAssetIfPresent(raw.readerPaper.darkBackgroundImageFilename)
            var remappedIcons: [String: ThemeIconOverride] = [:]
            for (k, ov) in raw.iconOverrides {
                var ovCopy = ov
                ovCopy.imageFilename = copyAssetIfPresent(ov.imageFilename)
                remappedIcons[k] = ovCopy
            }
            copy.iconOverrides = remappedIcons
            exportPacks.append(copy)
        }

        let manifest = Manifest(packs: exportPacks)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(manifest)
        try data.write(to: stagingDir.appendingPathComponent("themes.json"), options: .atomic)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd"
        let dateStamp = formatter.string(from: Date())
        let archiveName = "GuanyeThemes_\(packs.count)套_\(dateStamp).qthemeset"
        let destDir = outputDirectory ?? fm.temporaryDirectory
        let destURL = destDir.appendingPathComponent(archiveName)
        if fm.fileExists(atPath: destURL.path) {
            try? fm.removeItem(at: destURL)
        }
        try fm.zipItem(at: stagingDir, to: destURL, shouldKeepParent: false)
        return destURL
    }

    /// Imports a `.qthemeset` collection archive, restoring deduplicated assets and returning fresh `ThemePack`s.
    static func importCollection(
        from fileURL: URL,
        assetStore: ThemeAssetStore = .shared
    ) throws -> [ThemePack] {
        let fm = FileManager.default
        let extractDir = fm.temporaryDirectory.appendingPathComponent("qthemeset_import_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: extractDir) }

        try ThemeArchiveService.safelyExtractArchive(at: fileURL, to: extractDir)

        let manifestURL = extractDir.appendingPathComponent("themes.json")
        guard fm.fileExists(atPath: manifestURL.path) else {
            throw NSError(domain: "ThemeCollectionArchiveService", code: 2, userInfo: [NSLocalizedDescriptionKey: "合集包缺少 themes.json 清单文件"])
        }

        let data = try Data(contentsOf: manifestURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(Manifest.self, from: data)

        let assetsDir = extractDir.appendingPathComponent("assets", isDirectory: true)
        var importedFilenameMap: [String: String] = [:]

        func importAsset(_ ref: String?, isIcon: Bool) -> String? {
            guard let ref, !ref.isEmpty else { return nil }
            let cleanName = URL(fileURLWithPath: ref).lastPathComponent
            let cacheKey = (isIcon ? "i:" : "w:") + cleanName
            if let existing = importedFilenameMap[cacheKey] { return existing }

            let candidate = assetsDir.appendingPathComponent(cleanName)
            guard fm.fileExists(atPath: candidate.path),
                  let bytes = try? Data(contentsOf: candidate) else {
                return nil
            }
            let saved = isIcon ? try? assetStore.saveIconImage(from: bytes) : try? assetStore.saveImage(from: bytes)
            if let saved { importedFilenameMap[cacheKey] = saved }
            return saved
        }

        return manifest.packs.map { raw in
            var chrome = raw.chrome
            chrome.backgroundImageFilename = importAsset(raw.chrome.backgroundImageFilename, isIcon: false)
            chrome.darkBackgroundImageFilename = importAsset(raw.chrome.darkBackgroundImageFilename, isIcon: false)
            chrome.settingsCard.backgroundImageFilename = importAsset(raw.chrome.settingsCard.backgroundImageFilename, isIcon: false)

            var readerPaper = raw.readerPaper
            readerPaper.backgroundImageFilename = importAsset(raw.readerPaper.backgroundImageFilename, isIcon: false)
            readerPaper.darkBackgroundImageFilename = importAsset(raw.readerPaper.darkBackgroundImageFilename, isIcon: false)

            var remappedIcons: [String: ThemeIconOverride] = [:]
            for (k, ov) in raw.iconOverrides {
                var ovCopy = ov
                ovCopy.imageFilename = importAsset(ov.imageFilename, isIcon: true)
                if ovCopy.imageFilename != nil || (ovCopy.symbolName?.isEmpty == false) {
                    remappedIcons[k] = ovCopy
                }
            }

            return ThemePack(
                id: UUID().uuidString,
                version: ThemePack.schemaVersion,
                name: raw.name,
                tagline: raw.tagline,
                isBuiltIn: false,
                baseSkin: raw.baseSkin,
                chrome: chrome,
                readerPaper: readerPaper,
                chapterTitle: raw.chapterTitle,
                commentStyle: raw.commentStyle,
                headerFooter: raw.headerFooter,
                typographyPreset: raw.typographyPreset,
                iconOverrides: remappedIcons,
                chapterTitleCSS: raw.chapterTitleCSS,
                commentBubbleCSS: raw.commentBubbleCSS,
                godCommentCSS: raw.godCommentCSS
            )
        }
    }
}
