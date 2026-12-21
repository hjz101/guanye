import Foundation

/// Unified import/export & staging transaction pipeline for share codes, standalone JSON, and `.qtheme` bundles.
enum ThemePackagePipeline {
    static let shareCodePrefix = "GUANYE-THEME:v2:"

    struct StagedThemeImport: Identifiable, Sendable {
        let id: String
        var pack: ThemePack
        let extrasSummaryText: String?
        let importedFontNames: [String]
        let importedFonts: [ImportedFont]
        let sourceLabel: String
        let newlyAddedAssets: Set<String>

        init(
            pack: ThemePack,
            extrasSummaryText: String? = nil,
            importedFontNames: [String] = [],
            importedFonts: [ImportedFont] = [],
            sourceLabel: String,
            newlyAddedAssets: Set<String> = []
        ) {
            self.id = pack.id
            self.pack = pack
            self.extrasSummaryText = extrasSummaryText
            self.importedFontNames = importedFontNames
            self.importedFonts = importedFonts
            self.sourceLabel = sourceLabel
            self.newlyAddedAssets = newlyAddedAssets
        }
    }

    // MARK: - Share Code & JSON Encode / Decode

    static func exportShareCode(_ pack: ThemePack) throws -> String {
        var stripped = pack.strippingLocalAssetFilenames()
        stripped.isBuiltIn = false
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let jsonData = try encoder.encode(stripped)
        let compressed = try (jsonData as NSData).compressed(using: .zlib) as Data
        return shareCodePrefix + compressed.base64EncodedString()
    }

    static func exportPackJSON(_ pack: ThemePack) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(pack)
    }

    /// Extracts a top-level `{...}` JSON object even when wrapped in AI Markdown code fences or prose.
    static func extractJSONObjectString(from rawText: String) -> String? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var candidates: [Substring] = []
        if let fenceStart = trimmed.range(of: "```") {
            let afterOpen = trimmed[fenceStart.upperBound...]
            let contentStart = afterOpen.firstIndex(of: "\n").map { afterOpen.index(after: $0) } ?? afterOpen.startIndex
            if let fenceEnd = trimmed[contentStart...].range(of: "```") {
                candidates.append(trimmed[contentStart..<fenceEnd.lowerBound])
            }
        }
        candidates.append(trimmed[...])

        for candidate in candidates {
            guard let openIndex = candidate.firstIndex(of: "{") else { continue }
            var depth = 0
            var inString = false
            var escaped = false
            var idx = openIndex
            while idx < candidate.endIndex {
                let ch = candidate[idx]
                if inString {
                    if escaped {
                        escaped = false
                    } else if ch == "\\" {
                        escaped = true
                    } else if ch == "\"" {
                        inString = false
                    }
                } else {
                    if ch == "\"" {
                        inString = true
                    } else if ch == "{" {
                        depth += 1
                    } else if ch == "}" {
                        depth -= 1
                        if depth == 0 {
                            return String(candidate[openIndex...idx])
                        }
                    }
                }
                idx = candidate.index(after: idx)
            }
        }
        return nil
    }

    /// Parses a share code or JSON text into a staged `ThemePack` without persisting to disk.
    static func stageShareCode(_ rawText: String) throws -> StagedThemeImport {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NSError(domain: "ThemeManager", code: 10, userInfo: [NSLocalizedDescriptionKey: "剪贴板为空，未找到主题口令"])
        }

        let jsonData: Data
        let sourceLabel: String
        if let prefixRange = trimmed.range(of: shareCodePrefix) {
            let payloadPart = String(trimmed[prefixRange.upperBound...])
                .components(separatedBy: .whitespacesAndNewlines)
                .first ?? ""
            guard let compressed = Data(base64Encoded: payloadPart) else {
                throw NSError(domain: "ThemeManager", code: 11, userInfo: [NSLocalizedDescriptionKey: "主题口令编码格式无效"])
            }
            jsonData = try (compressed as NSData).decompressed(using: .zlib) as Data
            sourceLabel = "主题口令"
        } else if let extracted = extractJSONObjectString(from: trimmed) {
            jsonData = Data(extracted.utf8)
            sourceLabel = "JSON 文本"
        } else {
            throw NSError(domain: "ThemeManager", code: 12, userInfo: [NSLocalizedDescriptionKey: "未识别的主题口令（需以 \(shareCodePrefix) 开头或为 JSON）"])
        }

        let decoded = try JSONDecoder().decode(ThemePack.self, from: jsonData)
        let stagedPack = sanitizeStandalonePack(
            decoded,
            defaultName: "口令导入主题",
            defaultTagline: "通过主题口令导入"
        )
        return StagedThemeImport(pack: stagedPack, sourceLabel: sourceLabel)
    }

    /// Parses standalone `.json` data into a staged `ThemePack` without persisting to disk.
    static func stagePackJSON(_ data: Data) throws -> StagedThemeImport {
        let decoded = try JSONDecoder().decode(ThemePack.self, from: data)
        let stagedPack = sanitizeStandalonePack(
            decoded,
            defaultName: "导入主题",
            defaultTagline: "外部导入主题包"
        )
        return StagedThemeImport(pack: stagedPack, sourceLabel: "JSON 文件")
    }

    /// Unpacks a `.qtheme` archive for live preview, tracking newly added assets for rollback on cancel.
    @MainActor
    static func stageArchiveBundle(
        from fileURL: URL,
        assetStore: ThemeAssetStore,
        existingReferencedAssets: Set<String>
    ) throws -> StagedThemeImport {
        let result = try ThemeArchiveService.importArchiveBundle(
            from: fileURL,
            assetStore: assetStore,
            launchStore: LaunchAnimationStore.shared,
            loadingStore: LoadingAnimationStore.shared,
            ambientStore: AmbientSoundStore.shared,
            widgetStore: JournalWidgetStore.shared
        )
        let newlyAdded = result.pack.referencedAssetFilenames.subtracting(existingReferencedAssets)
        return StagedThemeImport(
            pack: result.pack,
            extrasSummaryText: result.extrasSummaryText,
            importedFontNames: result.importedFontNames,
            importedFonts: result.importedFonts,
            sourceLabel: ".qtheme 主题包",
            newlyAddedAssets: newlyAdded
        )
    }

    @MainActor
    static func buildExportBundle(
        for pack: ThemePack,
        includeBoundSplash: Bool = true,
        overrideSplashItem: LaunchAnimationItem? = nil,
        includeBoundLoader: Bool = true,
        overrideLoaderItem: LoadingAnimationItem? = nil,
        includeBoundAmbient: Bool = true,
        widgets: [JournalWidgetDefinition] = [],
        fontURLs: [URL]? = nil,
        launchStore: LaunchAnimationStore? = nil,
        loadingStore: LoadingAnimationStore? = nil,
        ambientStore: AmbientSoundStore? = nil,
        widgetStore: JournalWidgetStore? = nil
    ) -> ThemeArchiveExportBundle {
        let resolvedLaunch = launchStore ?? LaunchAnimationStore.shared
        let resolvedLoading = loadingStore ?? LoadingAnimationStore.shared
        let resolvedAmbient = ambientStore ?? AmbientSoundStore.shared
        let resolvedWidgets = widgetStore ?? JournalWidgetStore.shared

        var bundle = ThemeArchiveExportBundle()

        let splashCandidate: LaunchAnimationItem? = {
            if let overrideSplashItem { return overrideSplashItem }
            guard includeBoundSplash,
                  let boundID = resolvedLaunch.boundAnimationID(forThemePackID: pack.id) else { return nil }
            return resolvedLaunch.item(forID: boundID)
        }()
        if let splash = splashCandidate {
            if splash.isBuiltIn {
                bundle.builtInSplashID = splash.id
            } else if let data = try? resolvedLaunch.exportPackageData(for: splash) {
                bundle.splashPackageData = data
            }
        }

        let loaderCandidate: LoadingAnimationItem? = {
            if let overrideLoaderItem { return overrideLoaderItem }
            guard includeBoundLoader,
                  let boundID = resolvedLoading.boundAnimationID(forThemePackID: pack.id) else { return nil }
            return resolvedLoading.item(forID: boundID)
        }()
        if let loader = loaderCandidate {
            if loader.isBuiltIn {
                bundle.builtInLoaderID = loader.id
            } else if let data = try? resolvedLoading.exportPackageData(for: loader) {
                bundle.loaderPackageData = data
            }
        }

        if includeBoundAmbient,
           let boundAmbientID = resolvedAmbient.boundSoundID(forThemePackID: pack.id),
           let ambientItem = resolvedAmbient.item(forID: boundAmbientID) {
            if ambientItem.isBuiltIn {
                bundle.builtInAmbientID = ambientItem.id
            } else if let audioURL = resolvedAmbient.audioFileURL(for: ambientItem) {
                bundle.ambientAudioURL = audioURL
                bundle.ambientAudioName = ambientItem.name
            }
        }

        for widget in widgets {
            if let data = try? resolvedWidgets.exportWidgetData(widget) {
                bundle.widgetPackages.append((filename: widget.name, data: data))
            }
        }

        if let fontURLs {
            bundle.fontFileURLs = fontURLs
        } else if let psName = pack.typographyPreset?.customFontPostScriptName,
                  !psName.isEmpty,
                  let url = CustomFontManager.fontFileURL(forPostScriptName: psName) {
            bundle.fontFileURLs = [url]
        }

        return bundle
    }

    private static func sanitizeStandalonePack(
        _ decoded: ThemePack,
        defaultName: String,
        defaultTagline: String
    ) -> ThemePack {
        let stripped = decoded.strippingLocalAssetFilenames()
        let cleanName = stripped.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return ThemePack(
            id: UUID().uuidString,
            version: ThemePack.schemaVersion,
            name: cleanName.isEmpty ? defaultName : cleanName,
            tagline: stripped.tagline.isEmpty ? defaultTagline : stripped.tagline,
            isBuiltIn: false,
            baseSkin: stripped.baseSkin,
            chrome: stripped.chrome,
            readerPaper: stripped.readerPaper,
            chapterTitle: stripped.chapterTitle,
            commentStyle: stripped.commentStyle,
            headerFooter: stripped.headerFooter,
            typographyPreset: stripped.typographyPreset,
            iconOverrides: stripped.iconOverrides,
            chapterTitleCSS: stripped.chapterTitleCSS,
            commentBubbleCSS: stripped.commentBubbleCSS,
            godCommentCSS: stripped.godCommentCSS,
            surfaceTokens: stripped.surfaceTokens,
            bookDetail: stripped.bookDetail
        )
    }
}
