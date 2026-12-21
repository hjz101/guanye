import Foundation
import ZIPFoundation

/// Optional metadata persisted at `bundle.json` inside unified `.qtheme` archives
/// to preserve built-in splash/loader bindings alongside custom companion files.
struct ThemeArchiveBundleMetadata: Codable, Hashable, Sendable {
    var formatVersion: Int = 2
    var builtInSplashID: String?
    var builtInLoaderID: String?
    var builtInAmbientID: String? = nil
}

/// Companion assets bundled together with `theme.json` and `assets/*` inside a single `.qtheme` archive.
struct ThemeArchiveExportBundle: Sendable {
    var splashPackageData: Data?
    var builtInSplashID: String?
    var loaderPackageData: Data?
    var builtInLoaderID: String?
    var ambientAudioURL: URL? = nil
    var ambientAudioName: String? = nil
    var builtInAmbientID: String? = nil
    var widgetPackages: [(filename: String, data: Data)] = []
    var fontFileURLs: [URL] = []

    var isEmpty: Bool {
        splashPackageData == nil
            && builtInSplashID == nil
            && loaderPackageData == nil
            && builtInLoaderID == nil
            && ambientAudioURL == nil
            && builtInAmbientID == nil
            && widgetPackages.isEmpty
            && fontFileURLs.isEmpty
    }
}

/// Outcome of importing a unified `.qtheme` archive, including any bundled animations, ambient sound, widgets, and fonts.
struct ThemeArchiveImportResult: Sendable {
    let pack: ThemePack
    var importedSplashName: String?
    var importedLoaderName: String?
    var importedAmbientName: String? = nil
    var importedWidgetNames: [String] = []
    var importedFontNames: [String] = []
    var importedFonts: [ImportedFont] = []

    var extrasSummaryText: String? {
        var parts: [String] = []
        if let splash = importedSplashName { parts.append("启动动画「\(splash)」") }
        if let loader = importedLoaderName { parts.append("加载动画「\(loader)」") }
        if let ambient = importedAmbientName { parts.append("环境音「\(ambient)」") }
        if !importedWidgetNames.isEmpty { parts.append("\(importedWidgetNames.count) 个手帐小组件") }
        if !importedFontNames.isEmpty { parts.append("\(importedFontNames.count) 款字体") }
        return parts.isEmpty ? nil : parts.joined(separator: "、")
    }
}

/// Exports and imports self-contained `.qtheme` ZIP theme packages
/// (`theme.json` + `assets/*` + optional `splash/`, `loader/`, `widgets/`, `fonts/`, `bundle.json`)
/// as well as standalone `.json` theme manifests.
enum ThemeArchiveService {
    private static let maxArchiveEntries = 128
    private static let maxUncompressedBytes: UInt64 = 80 * 1024 * 1024 // 80 MB (supports video splash + fonts)
    private static let maxBundledWidgets = 24
    private static let maxBundledFonts = 8
    private static let maxSingleFontBytes = 25 * 1024 * 1024

    /// Exports a `ThemePack` along with referenced wallpapers/icons and optional companion
    /// splash/loading animations, journal widgets, and custom fonts into one `.qtheme` ZIP archive.
    static func exportArchive(
        pack: ThemePack,
        assetStore: ThemeAssetStore = .shared,
        bundle: ThemeArchiveExportBundle = .init(),
        outputDirectory: URL? = nil
    ) throws -> URL {
        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("qtheme_export_\(UUID().uuidString)", isDirectory: true)
        let assetsDir = stagingDir.appendingPathComponent("assets", isDirectory: true)
        try fm.createDirectory(at: assetsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingDir) }

        var exportPack = pack.remappingAssetFilenames { filename, _ in
            guard let sourceURL = assetStore.fileURL(for: filename) else { return nil }
            let safeName = URL(fileURLWithPath: filename).lastPathComponent
            let destURL = assetsDir.appendingPathComponent(safeName)
            if !fm.fileExists(atPath: destURL.path) {
                try? fm.copyItem(at: sourceURL, to: destURL)
            }
            return safeName
        }
        exportPack.isBuiltIn = false

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestData = try encoder.encode(exportPack)
        try manifestData.write(to: stagingDir.appendingPathComponent("theme.json"), options: .atomic)

        if let splashData = bundle.splashPackageData, !splashData.isEmpty {
            let splashDir = stagingDir.appendingPathComponent("splash", isDirectory: true)
            try fm.createDirectory(at: splashDir, withIntermediateDirectories: true)
            try splashData.write(to: splashDir.appendingPathComponent("splash.guanyesplash"), options: .atomic)
        }

        if let loaderData = bundle.loaderPackageData, !loaderData.isEmpty {
            let loaderDir = stagingDir.appendingPathComponent("loader", isDirectory: true)
            try fm.createDirectory(at: loaderDir, withIntermediateDirectories: true)
            try loaderData.write(to: loaderDir.appendingPathComponent("loader.guanyeloader"), options: .atomic)
        }

        if !bundle.widgetPackages.isEmpty {
            let widgetsDir = stagingDir.appendingPathComponent("widgets", isDirectory: true)
            try fm.createDirectory(at: widgetsDir, withIntermediateDirectories: true)
            var usedNames = Set<String>()
            for (index, item) in bundle.widgetPackages.prefix(maxBundledWidgets).enumerated() {
                let rawBase = sanitizeArchiveFilename(item.filename, fallback: "widget-\(index + 1)")
                let hasExt = rawBase.lowercased().hasSuffix(".json") || rawBase.lowercased().hasSuffix(".guanyewidget")
                var candidate = hasExt ? rawBase : "\(rawBase).guanyewidget.json"
                if usedNames.contains(candidate.lowercased()) {
                    candidate = "\(index + 1)_\(candidate)"
                }
                usedNames.insert(candidate.lowercased())
                try item.data.write(to: widgetsDir.appendingPathComponent(candidate), options: .atomic)
            }
        }

        if !bundle.fontFileURLs.isEmpty {
            let fontsDir = stagingDir.appendingPathComponent("fonts", isDirectory: true)
            try fm.createDirectory(at: fontsDir, withIntermediateDirectories: true)
            var usedNames = Set<String>()
            for (index, fontURL) in bundle.fontFileURLs.prefix(maxBundledFonts).enumerated() {
                let ext = fontURL.pathExtension.lowercased()
                guard (ext == "ttf" || ext == "otf" || ext == "ttc"),
                      fm.fileExists(atPath: fontURL.path) else { continue }
                var candidate = sanitizeArchiveFilename(fontURL.lastPathComponent, fallback: "font-\(index + 1).\(ext)")
                if usedNames.contains(candidate.lowercased()) {
                    candidate = "\(index + 1)_\(candidate)"
                }
                usedNames.insert(candidate.lowercased())
                try? fm.copyItem(at: fontURL, to: fontsDir.appendingPathComponent(candidate))
            }
        }

        if let ambientURL = bundle.ambientAudioURL {
            let ext = ambientURL.pathExtension.lowercased()
            if AmbientSoundStore.allowedAudioExtensions.contains(ext),
               fm.fileExists(atPath: ambientURL.path) {
                let ambientDir = stagingDir.appendingPathComponent("ambient", isDirectory: true)
                try fm.createDirectory(at: ambientDir, withIntermediateDirectories: true)
                let baseName = sanitizeArchiveFilename(
                    (bundle.ambientAudioName ?? ambientURL.deletingPathExtension().lastPathComponent),
                    fallback: "ambient"
                )
                let fileName = baseName.lowercased().hasSuffix(".\(ext)") ? baseName : "\(baseName).\(ext)"
                try? fm.copyItem(at: ambientURL, to: ambientDir.appendingPathComponent(fileName))
            }
        }

        if !bundle.isEmpty {
            let meta = ThemeArchiveBundleMetadata(
                formatVersion: 2,
                builtInSplashID: bundle.splashPackageData == nil ? bundle.builtInSplashID : nil,
                builtInLoaderID: bundle.loaderPackageData == nil ? bundle.builtInLoaderID : nil,
                builtInAmbientID: bundle.ambientAudioURL == nil ? bundle.builtInAmbientID : nil
            )
            let metaData = try encoder.encode(meta)
            try metaData.write(to: stagingDir.appendingPathComponent("bundle.json"), options: .atomic)
        }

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

    /// Removes a `.qtheme`, `.qthemeset`, or `.qipreset` produced by export after its share session ends.
    static func cleanupExportedArchive(at url: URL) {
        let ext = url.pathExtension.lowercased()
        guard ext == "qtheme" || ext == "qthemeset" || ext == "qipreset" else { return }
        let tempRoot = LocalArchiveSafety.canonicalPath(for: FileManager.default.temporaryDirectory)
        let resolved = LocalArchiveSafety.canonicalPath(for: url)
        guard resolved.hasPrefix(tempRoot + "/") else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Exports a standalone Leaflow-compatible `.qipreset` reader typography + paper preset ZIP archive.
    static func exportTypographyPreset(
        name: String,
        typography: ThemeTypographyPreset,
        readerPaper: ReaderPaperThemeConfig,
        isDark: Bool = false,
        assetStore: ThemeAssetStore = .shared,
        outputDirectory: URL? = nil
    ) throws -> URL {
        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("qipreset_export_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingDir) }

        var bgAssetFilename: String? = nil
        if let rawBg = readerPaper.resolvedBackgroundImageFilename(isDark: isDark),
           let sourceURL = assetStore.fileURL(for: rawBg),
           fm.fileExists(atPath: sourceURL.path) {
            let assetsDir = stagingDir.appendingPathComponent("assets", isDirectory: true)
            try fm.createDirectory(at: assetsDir, withIntermediateDirectories: true)
            let safeName = URL(fileURLWithPath: rawBg).lastPathComponent
            try fm.copyItem(at: sourceURL, to: assetsDir.appendingPathComponent(safeName))
            bgAssetFilename = safeName
        }

        let bgHex = isDark ? readerPaper.darkBackgroundHex : readerPaper.lightBackgroundHex
        let textHex = isDark ? readerPaper.darkTextHex : readerPaper.lightTextHex

        var presetDict: [String: Any] = [
            "name": name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "阅读排版预设" : name,
            "isDark": isDark,
            "fontSize": typography.fontSize,
            "lineSpacing": typography.lineSpacing,
            "paragraphSpacing": typography.paragraphSpacing,
            "leftPageMargin": typography.resolvedLeftMargin,
            "rightPageMargin": typography.resolvedRightMargin,
            "textIndent": typography.firstLineIndentEnabled ? 2 : 0,
            "letterSpacing": typography.letterSpacing,
            "topInsetExtra": typography.verticalMarginTop,
            "bottomInsetExtra": typography.verticalMarginBottom,
            "textAlignmentRaw": typography.textAlignment == .leading ? "left" : "justified"
        ]
        if let bgHex { presetDict["backgroundColorHex"] = bgHex }
        if let textHex { presetDict["textColorHex"] = textHex }

        var manifest: [String: Any] = [
            "formatVersion": 1,
            "preset": presetDict
        ]
        if let bgAssetFilename {
            manifest["backgroundAssetFileName"] = bgAssetFilename
        }

        let manifestData = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        try manifestData.write(to: stagingDir.appendingPathComponent("manifest.json"), options: .atomic)

        let safeTitle = name
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let shortUUID = UUID().uuidString.prefix(8)
        let archiveName = "\(safeTitle.isEmpty ? "Preset" : safeTitle)_\(shortUUID).qipreset"
        let destDir = outputDirectory ?? fm.temporaryDirectory
        let destURL = destDir.appendingPathComponent(archiveName)

        try fm.zipItem(at: stagingDir, to: destURL, shouldKeepParent: false)
        return destURL
    }

    /// Imports either a `.qtheme` ZIP archive (`theme.json` + `assets/*`) or a standalone `.json` manifest
    /// without touching global companion stores.
    static func importArchive(
        from fileURL: URL,
        assetStore: ThemeAssetStore = .shared
    ) throws -> ThemePack {
        let extracted = try extractThemePack(from: fileURL, assetStore: assetStore, keepExtractedDirectory: false)
        return extracted.pack
    }

    /// Imports a unified `.qtheme` archive including optional bundled splash/loading animations,
    /// journal widgets, and custom fonts. Also seamlessly imports `.red` (Red Reader) and
    /// Leaflow `.qitheme` / `.qipreset` archives via `ExternalThemeImportAdapter`.
    @MainActor
    static func importArchiveBundle(
        from fileURL: URL,
        assetStore: ThemeAssetStore = .shared,
        launchStore: LaunchAnimationStore? = nil,
        loadingStore: LoadingAnimationStore? = nil,
        ambientStore: AmbientSoundStore? = nil,
        widgetStore: JournalWidgetStore? = nil,
        fontDirectory: URL? = nil,
        fontDefaults: UserDefaults = .standard
    ) throws -> ThemeArchiveImportResult {
        if ExternalThemeImportAdapter.isRedThemeFile(fileURL) {
            return try ExternalThemeImportAdapter.importRedArchive(
                from: fileURL,
                assetStore: assetStore,
                launchStore: launchStore
            )
        }
        let extracted = try extractThemePack(from: fileURL, assetStore: assetStore, keepExtractedDirectory: true)
        defer {
            if let tempDir = extracted.extractDir {
                try? FileManager.default.removeItem(at: tempDir)
            }
        }
        if let leaflowRoot = extracted.leaflowRootDir, let extractDir = extracted.extractDir {
            return try ExternalThemeImportAdapter.importLeaflowExtractedDirectory(
                rootDir: leaflowRoot,
                extractDir: extractDir,
                assetStore: assetStore,
                launchStore: launchStore,
                fontDirectory: fontDirectory,
                fontDefaults: fontDefaults
            )
        }

        var pack = extracted.pack
        var importedSplashName: String?
        var importedLoaderName: String?
        var importedAmbientName: String?
        var importedWidgetNames: [String] = []
        var importedFontNames: [String] = []
        var importedFonts: [ImportedFont] = []

        guard let bundleRoot = extracted.bundleRoot, let extractDir = extracted.extractDir else {
            return ThemeArchiveImportResult(pack: pack)
        }

        let metaURL = bundleRoot.appendingPathComponent("bundle.json")
        let bundleMeta: ThemeArchiveBundleMetadata? = {
            guard isSafeRegularFile(metaURL, inside: extractDir),
                  let data = try? Data(contentsOf: metaURL) else { return nil }
            return try? JSONDecoder().decode(ThemeArchiveBundleMetadata.self, from: data)
        }()

        // 1. Optional bundled custom fonts (`fonts/*.ttf|otf|ttc`)
        let fontURLs = safeFiles(
            in: bundleRoot.appendingPathComponent("fonts", isDirectory: true),
            inside: extractDir,
            allowedExtensions: ["ttf", "otf", "ttc"],
            limit: maxBundledFonts
        )
        var firstImportedFontPSName: String?
        for fontURL in fontURLs {
            if let fileSize = (try? fontURL.resourceValues(forKeys: [.fileSizeKey]).fileSize),
               fileSize > maxSingleFontBytes {
                continue
            }
            if let imported = try? CustomFontManager.importFont(from: fontURL, directory: fontDirectory, defaults: fontDefaults) {
                importedFontNames.append(imported.displayName)
                importedFonts.append(imported)
                if firstImportedFontPSName == nil {
                    firstImportedFontPSName = imported.postScriptName
                }
            }
        }
        if let firstPS = firstImportedFontPSName,
           var preset = pack.typographyPreset,
           (preset.customFontPostScriptName ?? "").isEmpty {
            preset.customFontPostScriptName = firstPS
            pack.typographyPreset = preset
        }

        // 2. Optional bundled launch animation (`splash/*` or built-in binding in `bundle.json`)
        if let launchStore {
            let splashFiles = safeFiles(
                in: bundleRoot.appendingPathComponent("splash", isDirectory: true),
                inside: extractDir,
                allowedExtensions: ["guanyesplash", "json", "mp4", "mov", "m4v", "gif", "webp", "apng", "png", "html", "htm", "svg"],
                limit: 1
            )
            if let splashFile = splashFiles.first {
                let ext = splashFile.pathExtension.lowercased()
                let item: LaunchAnimationItem?
                if ext == "guanyesplash" || ext == "json" {
                    let data = try? Data(contentsOf: splashFile)
                    item = data.flatMap { try? launchStore.importPackageData($0, fallbackName: pack.name) }
                } else {
                    item = try? launchStore.importFile(from: splashFile)
                }
                if let item {
                    launchStore.bindAnimation(item.id, forThemePackID: pack.id)
                    launchStore.isEnabled = true
                    importedSplashName = item.name
                }
            } else if let builtInSplashID = bundleMeta?.builtInSplashID,
                      let builtIn = launchStore.item(forID: builtInSplashID) {
                launchStore.bindAnimation(builtIn.id, forThemePackID: pack.id)
                importedSplashName = builtIn.name
            }
        }

        // 3. Optional bundled loading animation (`loader/*` or built-in binding in `bundle.json`)
        if let loadingStore {
            let loaderFiles = safeFiles(
                in: bundleRoot.appendingPathComponent("loader", isDirectory: true),
                inside: extractDir,
                allowedExtensions: ["guanyeloader", "json", "gif", "webp", "apng", "png", "jpg", "jpeg", "html", "htm", "svg"],
                limit: 1
            )
            if let loaderFile = loaderFiles.first {
                let ext = loaderFile.pathExtension.lowercased()
                let item: LoadingAnimationItem?
                if ext == "guanyeloader" || ext == "json" {
                    let data = try? Data(contentsOf: loaderFile)
                    item = data.flatMap { try? loadingStore.importPackageData($0, fallbackName: pack.name) }
                } else {
                    item = try? loadingStore.importFile(from: loaderFile)
                }
                if let item {
                    loadingStore.bindAnimation(item.id, forThemePackID: pack.id)
                    importedLoaderName = item.name
                }
            } else if let builtInLoaderID = bundleMeta?.builtInLoaderID,
                      let builtIn = loadingStore.item(forID: builtInLoaderID) {
                loadingStore.bindAnimation(builtIn.id, forThemePackID: pack.id)
                importedLoaderName = builtIn.name
            }
        }

        // 4. Optional bundled ambient soundscape (`ambient/*` or built-in binding in `bundle.json`)
        if let ambientStore {
            let ambientFiles = safeFiles(
                in: bundleRoot.appendingPathComponent("ambient", isDirectory: true),
                inside: extractDir,
                allowedExtensions: AmbientSoundStore.allowedAudioExtensions,
                limit: 1
            )
            if let ambientFile = ambientFiles.first,
               let imported = try? ambientStore.importAudio(from: ambientFile) {
                ambientStore.bindSound(imported.id, forThemePackID: pack.id)
                importedAmbientName = imported.name
            } else if let builtInAmbientID = bundleMeta?.builtInAmbientID,
                      let builtIn = ambientStore.item(forID: builtInAmbientID) {
                ambientStore.bindSound(builtIn.id, forThemePackID: pack.id)
                importedAmbientName = builtIn.name
            }
        }

        // 5. Optional bundled journal widgets (`widgets/*.json|guanyewidget`)
        if let widgetStore {
            let widgetFiles = safeFiles(
                in: bundleRoot.appendingPathComponent("widgets", isDirectory: true),
                inside: extractDir,
                allowedExtensions: ["json", "guanyewidget"],
                limit: maxBundledWidgets
            )
            for widgetFile in widgetFiles {
                if let data = try? Data(contentsOf: widgetFile),
                   let widget = try? widgetStore.importWidget(from: data, addToBoard: true) {
                    importedWidgetNames.append(widget.name)
                }
            }
        }

        return ThemeArchiveImportResult(
            pack: pack,
            importedSplashName: importedSplashName,
            importedLoaderName: importedLoaderName,
            importedAmbientName: importedAmbientName,
            importedWidgetNames: importedWidgetNames,
            importedFontNames: importedFontNames,
            importedFonts: importedFonts
        )
    }

    // MARK: - Internal Extraction & Security Helpers

    private struct ExtractedThemeArchive {
        let pack: ThemePack
        let extractDir: URL?
        let bundleRoot: URL?
        let leaflowRootDir: URL?
    }

    private static func extractThemePack(
        from fileURL: URL,
        assetStore: ThemeAssetStore,
        keepExtractedDirectory: Bool
    ) throws -> ExtractedThemeArchive {
        let didAccess = fileURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess { fileURL.stopAccessingSecurityScopedResource() }
        }

        let fm = FileManager.default
        let magicBytes: Data = {
            guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return Data() }
            defer { try? handle.close() }
            return (try? handle.read(upToCount: 4)) ?? Data()
        }()

        // Check ZIP magic header (`PK\x03\x04`) vs plain JSON without loading large archives into RAM.
        let isZIP = magicBytes.count >= 2 && magicBytes[0] == 0x50 && magicBytes[1] == 0x4B
        if !isZIP {
            let fileSize = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard fileSize <= 16 * 1024 * 1024 else {
                throw NSError(domain: "ThemeArchiveService", code: 4, userInfo: [NSLocalizedDescriptionKey: "主题 JSON 体积超出 16 MB 限制"])
            }
            let rawData = try Data(contentsOf: fileURL)
            let decoded = try JSONDecoder().decode(ThemePack.self, from: rawData)
            let sanitized = sanitizeImportedPack(decoded, remapAsset: { _, _ in nil })
            return ExtractedThemeArchive(pack: sanitized, extractDir: nil, bundleRoot: nil, leaflowRootDir: nil)
        }

        let extractDir = fm.temporaryDirectory.appendingPathComponent("qtheme_import_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
        var shouldCleanupExtractDir = true
        defer {
            if shouldCleanupExtractDir {
                try? fm.removeItem(at: extractDir)
            }
        }

        // Stream-extract while enforcing real decompressed byte limits, compression ratio, symlink & path-traversal checks.
        try safelyExtractArchive(at: fileURL, to: extractDir)

        // Prefer a root `theme.json`; if absent, check nested `theme.json`, then Leaflow `manifest.json`.
        let manifestURL: URL
        let bundleRoot: URL
        let directManifest = extractDir.appendingPathComponent("theme.json")
        if fm.fileExists(atPath: directManifest.path) {
            manifestURL = directManifest
            bundleRoot = extractDir
        } else if let nested = findThemeManifest(in: extractDir) {
            manifestURL = nested
            bundleRoot = nested.deletingLastPathComponent()
        } else if let leaflowManifest = findLeaflowManifest(in: extractDir) {
            let leaflowRoot = leaflowManifest.deletingLastPathComponent()
            if keepExtractedDirectory {
                shouldCleanupExtractDir = false
                return ExtractedThemeArchive(
                    pack: ThemePack(name: "导入主题"),
                    extractDir: extractDir,
                    bundleRoot: nil,
                    leaflowRootDir: leaflowRoot
                )
            }
            throw NSError(domain: "ThemeArchiveService", code: 1, userInfo: [NSLocalizedDescriptionKey: "请使用完整主题包导入器导入 .qitheme / .qipreset 主题包"])
        } else {
            throw NSError(domain: "ThemeArchiveService", code: 1, userInfo: [NSLocalizedDescriptionKey: "主题包缺少 theme.json 清单文件"])
        }

        let assetsBaseDir = bundleRoot.appendingPathComponent("assets", isDirectory: true)
        let manifestData = try Data(contentsOf: manifestURL)
        let decoded = try JSONDecoder().decode(ThemePack.self, from: manifestData)

        var importedFilenameMap: [String: String] = [:]
        func importAsset(_ ref: String?, isIcon: Bool) -> String? {
            guard let ref, !ref.isEmpty else { return nil }
            let cleanName = URL(fileURLWithPath: ref).lastPathComponent
            let cacheKey = (isIcon ? "i:" : "w:") + cleanName
            if let already = importedFilenameMap[cacheKey] { return already }

            let candidate = assetsBaseDir.appendingPathComponent(cleanName)
            guard isSafeRegularFile(candidate, inside: extractDir),
                  let bytes = try? Data(contentsOf: candidate) else {
                return nil
            }
            let saved = isIcon ? try? assetStore.saveIconImage(from: bytes) : try? assetStore.saveImage(from: bytes)
            if let saved { importedFilenameMap[cacheKey] = saved }
            return saved
        }

        let pack = sanitizeImportedPack(decoded, remapAsset: importAsset)
        if keepExtractedDirectory {
            shouldCleanupExtractDir = false
            return ExtractedThemeArchive(pack: pack, extractDir: extractDir, bundleRoot: bundleRoot, leaflowRootDir: nil)
        }
        return ExtractedThemeArchive(pack: pack, extractDir: nil, bundleRoot: nil, leaflowRootDir: nil)
    }

    private static func isSafeRegularFile(_ candidate: URL, inside extractDir: URL) -> Bool {
        let rootPath = LocalArchiveSafety.canonicalPath(for: extractDir)
        let resolved = LocalArchiveSafety.canonicalPath(for: candidate)
        let normalizedRoot = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard resolved.hasPrefix(normalizedRoot),
              let rv = try? candidate.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              rv.isRegularFile == true,
              rv.isSymbolicLink != true else {
            return false
        }
        return true
    }

    private static func safeFiles(
        in directory: URL,
        inside extractDir: URL,
        allowedExtensions: Set<String>,
        limit: Int
    ) -> [URL] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        let filtered = entries
            .filter { url in
                guard allowedExtensions.contains(url.pathExtension.lowercased()) else { return false }
                return isSafeRegularFile(url, inside: extractDir)
            }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        return Array(filtered.prefix(limit))
    }

    private static func sanitizeArchiveFilename(_ raw: String, fallback: String) -> String {
        let base = URL(fileURLWithPath: raw).lastPathComponent
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return base.isEmpty || base == "." || base == ".." ? fallback : base
    }

    private static func sanitizeImportedPack(_ decoded: ThemePack, remapAsset: (String?, Bool) -> String?) -> ThemePack {
        let remapped = decoded.remappingAssetFilenames(pruneEmptyIconOverrides: true) { filename, slot in
            remapAsset(filename, slot.isIcon)
        }
        let name = remapped.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return ThemePack(
            id: UUID().uuidString,
            version: ThemePack.schemaVersion,
            name: name.isEmpty ? "导入主题包" : name,
            tagline: remapped.tagline.isEmpty ? "导入的主题包" : remapped.tagline,
            isBuiltIn: false,
            baseSkin: remapped.baseSkin,
            chrome: remapped.chrome,
            readerPaper: remapped.readerPaper,
            chapterTitle: remapped.chapterTitle,
            commentStyle: remapped.commentStyle,
            headerFooter: remapped.headerFooter,
            typographyPreset: remapped.typographyPreset,
            iconOverrides: remapped.iconOverrides,
            chapterTitleCSS: remapped.chapterTitleCSS,
            commentBubbleCSS: remapped.commentBubbleCSS,
            godCommentCSS: remapped.godCommentCSS,
            surfaceTokens: remapped.surfaceTokens,
            bookDetail: remapped.bookDetail
        )
    }

    static func safelyExtractArchive(at fileURL: URL, to destination: URL) throws {
        let fm = FileManager.default
        let archive = try Archive(url: fileURL, accessMode: .read)
        let destBase = LocalArchiveSafety.canonicalPath(for: destination)
        var count = 0
        var totalWritten: UInt64 = 0
        let maxRatio: UInt64 = 120

        for entry in archive {
            count += 1
            if count > maxArchiveEntries {
                throw NSError(domain: "ThemeArchiveService", code: 2, userInfo: [NSLocalizedDescriptionKey: "主题包内文件数量超出安全上限"])
            }
            if entry.path.hasPrefix("/") || entry.path.contains("..") || entry.path.contains("\\") {
                throw NSError(domain: "ThemeArchiveService", code: 3, userInfo: [NSLocalizedDescriptionKey: "主题包包含不安全的路径结构"])
            }
            if entry.type == .symlink {
                throw NSError(domain: "ThemeArchiveService", code: 5, userInfo: [NSLocalizedDescriptionKey: "主题包包含不安全的符号链接"])
            }
            if entry.uncompressedSize > maxUncompressedBytes {
                throw NSError(domain: "ThemeArchiveService", code: 4, userInfo: [NSLocalizedDescriptionKey: "主题包解压体积超出 80 MB 限制"])
            }
            if entry.compressedSize > 0 && entry.uncompressedSize > 256 * 1024 &&
               (entry.uncompressedSize / entry.compressedSize) > maxRatio {
                throw NSError(domain: "ThemeArchiveService", code: 6, userInfo: [NSLocalizedDescriptionKey: "主题包压缩率异常，已拒绝导入"])
            }

            let targetURL = destination.appendingPathComponent(entry.path)
            let resolvedTarget = LocalArchiveSafety.canonicalPath(for: targetURL)
            guard resolvedTarget == destBase || resolvedTarget.hasPrefix(destBase + "/") else {
                throw NSError(domain: "ThemeArchiveService", code: 3, userInfo: [NSLocalizedDescriptionKey: "主题包包含不安全的路径结构"])
            }
            let safeTargetURL = URL(fileURLWithPath: resolvedTarget)

            if entry.type == .directory {
                try fm.createDirectory(at: safeTargetURL, withIntermediateDirectories: true)
                continue
            }

            try fm.createDirectory(at: safeTargetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard fm.createFile(atPath: safeTargetURL.path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
            let handle = try FileHandle(forWritingTo: safeTargetURL)
            defer { try? handle.close() }

            var entryWritten: UInt64 = 0
            let limit = maxUncompressedBytes
            let compressedSize = entry.compressedSize
            _ = try archive.extract(entry, skipCRC32: false) { chunk in
                let chunkLen = UInt64(chunk.count)
                let (nextEntry, overflowEntry) = entryWritten.addingReportingOverflow(chunkLen)
                let (nextTotal, overflowTotal) = totalWritten.addingReportingOverflow(chunkLen)
                if overflowEntry || overflowTotal || nextTotal > limit {
                    throw NSError(domain: "ThemeArchiveService", code: 4, userInfo: [NSLocalizedDescriptionKey: "主题包解压体积超出 80 MB 限制"])
                }
                if compressedSize > 0 && nextEntry > 256 * 1024 && (nextEntry / compressedSize) > maxRatio {
                    throw NSError(domain: "ThemeArchiveService", code: 6, userInfo: [NSLocalizedDescriptionKey: "主题包压缩率异常，已拒绝导入"])
                }
                try handle.write(contentsOf: chunk)
                entryWritten = nextEntry
                totalWritten = nextTotal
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

    private static func findLeaflowManifest(in root: URL) -> URL? {
        let direct = root.appendingPathComponent("manifest.json")
        if FileManager.default.fileExists(atPath: direct.path) {
            return direct
        }
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else {
            return nil
        }
        for case let url as URL in enumerator {
            if url.lastPathComponent.lowercased() == "manifest.json" {
                return url
            }
        }
        return nil
    }
}
