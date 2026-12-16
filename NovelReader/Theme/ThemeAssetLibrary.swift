import Foundation
import UIKit

// MARK: - Shared Theme Asset Library Models

enum ThemeAssetKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case wallpaper
    case texture
    case icon
    case svg
    case css

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .wallpaper: return "壁纸"
        case .texture: return "底纹"
        case .icon: return "图标"
        case .svg: return "SVG 装饰"
        case .css: return "CSS 样式"
        }
    }

    var sectionTitle: String {
        switch self {
        case .wallpaper: return "壁纸"
        case .texture: return "卡片与纸张底纹"
        case .icon: return "自定义图标"
        case .svg: return "SVG 装饰与角花"
        case .css: return "CSS 样式片段"
        }
    }

    var systemImage: String {
        switch self {
        case .wallpaper: return "photo.on.rectangle.angled"
        case .texture: return "square.grid.3x3.fill"
        case .icon: return "app.grid"
        case .svg: return "scribble.variable"
        case .css: return "chevron.left.forwardslash.chevron.right"
        }
    }
}

enum ThemeAssetOriginGroup: Hashable, Identifiable, Sendable {
    case standalone
    case theme(String)
    case builtIn

    var id: String {
        switch self {
        case .standalone: return "0_standalone"
        case .theme(let name): return "1_theme:\(name)"
        case .builtIn: return "2_builtin"
        }
    }

    var title: String {
        switch self {
        case .standalone: return "单独导入"
        case .theme(let name): return name
        case .builtIn: return "内置素材"
        }
    }

    var systemImage: String {
        switch self {
        case .standalone: return "tray.and.arrow.down.fill"
        case .theme: return "paintpalette.fill"
        case .builtIn: return "sparkles"
        }
    }

    var isThemeGroup: Bool {
        if case .theme = self { return true }
        return false
    }
}

struct ThemeAssetGroupBucket<Item: Identifiable>: Identifiable {
    let group: ThemeAssetOriginGroup
    let items: [Item]
    var id: String { group.id }
}

struct ThemeLibraryAsset: Identifiable, Codable, Hashable, Sendable {
    static let standaloneExplicitMarker = "__standalone__"

    let id: UUID
    var kind: ThemeAssetKind
    var name: String
    /// Relative filename inside `ThemeAssetStore.directoryURL` (used by `.wallpaper`, `.texture`, and `.icon`).
    var filename: String?
    /// Sanitized raw `<svg ...>...</svg>` XML (used by `.svg`).
    var svgContent: String?
    /// Raw CSS stylesheet text (used by `.css`).
    var cssContent: String?
    /// Optional `ReaderCSSScope.rawValue` hint (`.chapter-title` / `.comment-bubble` / `.god-comment`).
    var cssScopeRaw: String?
    var createdAt: Date
    /// True for read-only built-in starter SVG vectors.
    var isBuiltIn: Bool
    /// Optional theme pack ID if collected from a specific theme pack.
    var sourcePackID: String?
    /// Optional explicit group name (`"__standalone__"` forces standalone even if `name` contains `" · "`).
    var groupName: String?

    var cssScope: ReaderCSSScope? {
        cssScopeRaw.flatMap(ReaderCSSScope.init(rawValue:))
    }

    var cssScopeLabel: String {
        switch cssScope {
        case .chapterTitle: return "章节标题"
        case .commentBubble: return "段评气泡"
        case .godComment: return "神评卡片"
        case nil: return "通用 CSS"
        }
    }

    init(
        id: UUID = UUID(),
        kind: ThemeAssetKind,
        name: String,
        filename: String? = nil,
        svgContent: String? = nil,
        cssContent: String? = nil,
        cssScopeRaw: String? = nil,
        createdAt: Date = Date(),
        isBuiltIn: Bool = false,
        sourcePackID: String? = nil,
        groupName: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.filename = filename
        self.svgContent = svgContent
        self.cssContent = cssContent
        self.cssScopeRaw = cssScopeRaw
        self.createdAt = createdAt
        self.isBuiltIn = isBuiltIn
        self.sourcePackID = sourcePackID
        self.groupName = groupName
    }

    /// Resolves origin group (`单独导入` / `<主题名>` / `内置素材`), inferring legacy `"<主题名> · <槽位>"` items automatically.
    func resolvedOriginGroup(knownPacksByID: [String: String] = [:]) -> ThemeAssetOriginGroup {
        if isBuiltIn { return .builtIn }
        if let explicit = groupName?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            if explicit == Self.standaloneExplicitMarker {
                return .standalone
            }
            return .theme(explicit)
        }
        if let pid = sourcePackID,
           let packName = knownPacksByID[pid]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !packName.isEmpty {
            return .theme(packName)
        }
        if let split = Self.splitThemePrefixName(name) {
            return .theme(split.themeName)
        }
        return .standalone
    }

    /// Clean card label inside a group: strips redundant `"<主题名> · "` prefix when rendered inside that theme's card.
    func displayLabel(in group: ThemeAssetOriginGroup) -> String {
        guard case .theme(let themeName) = group else { return name }
        for sep in [" · ", "·"] {
            let prefix = "\(themeName)\(sep)"
            if name.hasPrefix(prefix) {
                let rest = String(name.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !rest.isEmpty { return rest }
            }
        }
        return name
    }

    static func splitThemePrefixName(_ raw: String) -> (themeName: String, shortLabel: String)? {
        guard let range = raw.range(of: " · ") else { return nil }
        let left = String(raw[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let right = String(raw[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !left.isEmpty, !right.isEmpty else { return nil }
        return (left, right)
    }

    static func grouped(
        _ assets: [ThemeLibraryAsset],
        customPacks: [ThemePack],
        activePackName: String? = nil
    ) -> [ThemeAssetGroupBucket<ThemeLibraryAsset>] {
        guard !assets.isEmpty else { return [] }
        let knownByID = Dictionary(uniqueKeysWithValues: customPacks.map { ($0.id, $0.name) })
        var map: [ThemeAssetOriginGroup: [ThemeLibraryAsset]] = [:]
        var latestByGroup: [ThemeAssetOriginGroup: Date] = [:]

        for asset in assets {
            let group = asset.resolvedOriginGroup(knownPacksByID: knownByID)
            map[group, default: []].append(asset)
            let prev = latestByGroup[group] ?? .distantPast
            if asset.createdAt > prev {
                latestByGroup[group] = asset.createdAt
            }
        }

        let sortedGroups = map.keys.sorted { lhs, rhs in
            func tier(_ g: ThemeAssetOriginGroup) -> Int {
                switch g {
                case .standalone: return 0
                case .theme(let n): return (n == activePackName) ? 1 : 2
                case .builtIn: return 3
                }
            }
            let lt = tier(lhs)
            let rt = tier(rhs)
            if lt != rt { return lt < rt }
            let ld = latestByGroup[lhs] ?? .distantPast
            let rd = latestByGroup[rhs] ?? .distantPast
            if ld != rd { return ld > rd }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }

        return sortedGroups.compactMap { grp in
            guard let list = map[grp], !list.isEmpty else { return nil }
            return ThemeAssetGroupBucket(group: grp, items: list)
        }
    }

    /// Generates ready-to-apply CSS snippet embedding this SVG asset for a target reader scope.
    func cssSnippet(for scope: ReaderCSSScope) -> String {
        guard let svg = svgContent, !svg.isEmpty else { return "" }
        let singleLine = svg
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        switch scope {
        case .chapterTitle:
            return """
            text-align: center;
            padding: 8px 10px 18px 10px;
            background-image: url("data:image/svg+xml,\(singleLine)");
            background-size: 160px 14px;
            background-position: bottom center;
            """
        case .commentBubble:
            return """
            color: var(--accent);
            font-weight: 600;
            padding: 2px 7px 4px 7px;
            background-image: url("data:image/svg+xml,\(singleLine)");
            background-size: 100% 100%;
            svg-cap-insets: 5px 7px 6px 7px;
            """
        case .godComment:
            return """
            background: rgba(var(--accent-rgb), 0.08);
            border: 0.7px solid rgba(var(--accent-rgb), 0.28);
            border-radius: 12px;
            padding: 10px 12px 10px 30px;
            background-image: url("data:image/svg+xml,\(singleLine)");
            background-size: 18px 18px;
            background-position: 9px 10px;
            """
        }
    }

    static let builtInSVGAssets: [ThemeLibraryAsset] = [
        ThemeLibraryAsset(
            id: UUID(uuidString: "A1000000-0000-4000-8000-000000000001")!,
            kind: .svg,
            name: "水墨笔触底线",
            svgContent: ReaderCSSTemplates.brushDividerSVG,
            createdAt: .distantPast,
            isBuiltIn: true
        ),
        ThemeLibraryAsset(
            id: UUID(uuidString: "A1000000-0000-4000-8000-000000000002")!,
            kind: .svg,
            name: "菱星花纹分割线",
            svgContent: ReaderCSSTemplates.diamondDividerSVG,
            createdAt: .distantPast,
            isBuiltIn: true
        ),
        ThemeLibraryAsset(
            id: UUID(uuidString: "A1000000-0000-4000-8000-000000000003")!,
            kind: .svg,
            name: "圆角对话气泡",
            svgContent: ReaderCSSTemplates.speechBubbleSVG,
            createdAt: .distantPast,
            isBuiltIn: true
        ),
        ThemeLibraryAsset(
            id: UUID(uuidString: "A1000000-0000-4000-8000-000000000004")!,
            kind: .svg,
            name: "朱雀印章角标",
            svgContent: ReaderCSSTemplates.sealStampSVG,
            createdAt: .distantPast,
            isBuiltIn: true
        ),
        ThemeLibraryAsset(
            id: UUID(uuidString: "A1000000-0000-4000-8000-000000000005")!,
            kind: .svg,
            name: "双引号水印",
            svgContent: ReaderCSSTemplates.quoteMarkSVG,
            createdAt: .distantPast,
            isBuiltIn: true
        ),
        ThemeLibraryAsset(
            id: UUID(uuidString: "A1000000-0000-4000-8000-000000000006")!,
            kind: .svg,
            name: "星芒角花",
            svgContent: SettingsCardThemeConfig.starterCornerSVGs[0].xml.replacingOccurrences(of: "{{accent}}", with: "var(--accent)"),
            createdAt: .distantPast,
            isBuiltIn: true
        ),
        ThemeLibraryAsset(
            id: UUID(uuidString: "A1000000-0000-4000-8000-000000000007")!,
            kind: .svg,
            name: "花瓣云纹",
            svgContent: SettingsCardThemeConfig.starterCornerSVGs[1].xml.replacingOccurrences(of: "{{accent}}", with: "var(--accent)"),
            createdAt: .distantPast,
            isBuiltIn: true
        ),
        ThemeLibraryAsset(
            id: UUID(uuidString: "A1000000-0000-4000-8000-000000000008")!,
            kind: .svg,
            name: "书签丝带",
            svgContent: SettingsCardThemeConfig.starterCornerSVGs[2].xml.replacingOccurrences(of: "{{accent}}", with: "var(--accent)"),
            createdAt: .distantPast,
            isBuiltIn: true
        )
    ]
}

// MARK: - ThemeAssetStore Library Persistence & Operations

extension ThemeAssetStore {
    static let libraryManifestFilename = "assets_manifest.json"

    private var manifestURL: URL {
        directoryURL.appendingPathComponent(Self.libraryManifestFilename)
    }

    private func loadManifestLocked() -> [ThemeLibraryAsset] {
        if let cached = cachedLibraryManifest {
            return cached
        }
        guard let data = try? Data(contentsOf: manifestURL),
              let decoded = try? JSONDecoder().decode([ThemeLibraryAsset].self, from: data) else {
            cachedLibraryManifest = []
            return []
        }
        let filtered = decoded
            .filter { asset in
                if asset.kind == .svg {
                    return !(asset.svgContent?.isEmpty ?? true)
                }
                if asset.kind == .css {
                    return !(asset.cssContent?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                }
                guard let name = asset.filename else { return false }
                return fileManager.fileExists(atPath: directoryURL.appendingPathComponent(name).path)
            }
            .sorted { $0.createdAt > $1.createdAt }
        cachedLibraryManifest = filtered
        cachedProtectedFilenameSet = Set(filtered.compactMap(\.filename))
        return filtered
    }

    private func saveManifestLocked(_ assets: [ThemeLibraryAsset]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(assets)
        try data.write(to: manifestURL, options: .atomic)
        cachedLibraryManifest = assets
        cachedProtectedFilenameSet = Set(assets.compactMap(\.filename))
    }

    /// Filenames currently protected by the shared asset library manifest (O(1) cached lookup).
    func protectedLibraryFilenames() -> Set<String> {
        libraryLock.lock()
        defer { libraryLock.unlock() }
        if let cached = cachedProtectedFilenameSet { return cached }
        let items = loadManifestLocked()
        let names = Set(items.compactMap(\.filename))
        cachedProtectedFilenameSet = names
        return names
    }

    /// Returns user library assets (optionally filtered by kind), pre-sorted newest first,
    /// plus built-in starter SVG vectors when `includeBuiltInSVG` is true.
    func libraryAssets(kind: ThemeAssetKind? = nil, includeBuiltInSVG: Bool = true) -> [ThemeLibraryAsset] {
        libraryLock.lock()
        let userItems = loadManifestLocked()
        libraryLock.unlock()

        var combined: [ThemeLibraryAsset] = []
        if let kind {
            combined = userItems.filter { $0.kind == kind }
            if kind == .svg && includeBuiltInSVG {
                combined.append(contentsOf: ThemeLibraryAsset.builtInSVGAssets)
            }
        } else {
            combined = userItems
            if includeBuiltInSVG {
                combined.append(contentsOf: ThemeLibraryAsset.builtInSVGAssets)
            }
        }
        return combined
    }

    @discardableResult
    func importLibraryWallpaper(from rawData: Data, name: String? = nil) throws -> ThemeLibraryAsset {
        let filename = try saveImage(from: rawData)
        return try registerExistingFile(filename: filename, kind: .wallpaper, name: name ?? defaultAssetName(for: .wallpaper))
    }

    @discardableResult
    func importLibraryTexture(from rawData: Data, name: String? = nil) throws -> ThemeLibraryAsset {
        let filename = try saveImage(from: rawData, maxDimension: 1200)
        return try registerExistingFile(filename: filename, kind: .texture, name: name ?? defaultAssetName(for: .texture))
    }

    @discardableResult
    func importLibraryIcon(from rawData: Data, name: String? = nil) throws -> ThemeLibraryAsset {
        let filename = try saveIconImage(from: rawData)
        return try registerExistingFile(filename: filename, kind: .icon, name: name ?? defaultAssetName(for: .icon))
    }

    @discardableResult
    func saveLibrarySVG(
        name: String,
        rawSVG: String,
        sourcePackID: String? = nil,
        groupName: String? = nil
    ) throws -> ThemeLibraryAsset {
        let normalized = rawSVG.replacingOccurrences(of: "{{accent}}", with: "var(--accent)")
        guard let cleaned = ReaderSVGRenderer.extractSVGXML(from: normalized) else {
            throw NSError(
                domain: "ThemeAssetLibrary",
                code: 10,
                userInfo: [NSLocalizedDescriptionKey: "SVG 无效或包含受限标签（不支持 script / 外链，体积 ≤ 32KB）"]
            )
        }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmedName.isEmpty ? defaultAssetName(for: .svg) : trimmedName

        libraryLock.lock()
        defer { libraryLock.unlock() }
        var items = loadManifestLocked()
        if let idx = items.firstIndex(where: { $0.kind == .svg && $0.svgContent == cleaned }) {
            if items[idx].groupName == nil, let groupName, !groupName.isEmpty {
                items[idx].groupName = groupName
                items[idx].sourcePackID = sourcePackID
                try? saveManifestLocked(items)
            }
            return items[idx]
        }
        let asset = ThemeLibraryAsset(
            kind: .svg,
            name: finalName,
            svgContent: cleaned,
            sourcePackID: sourcePackID,
            groupName: groupName
        )
        items.insert(asset, at: 0)
        try saveManifestLocked(items)
        return asset
    }

    @discardableResult
    func saveLibraryCSS(
        name: String,
        rawCSS: String,
        scope: ReaderCSSScope? = nil,
        sourcePackID: String? = nil,
        groupName: String? = nil
    ) throws -> ThemeLibraryAsset {
        let cleaned = rawCSS.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            throw NSError(
                domain: "ThemeAssetLibrary",
                code: 11,
                userInfo: [NSLocalizedDescriptionKey: "CSS 内容为空，无法入库"]
            )
        }
        guard cleaned.utf8.count <= 12_582_912 else {
            throw NSError(
                domain: "ThemeAssetLibrary",
                code: 12,
                userInfo: [NSLocalizedDescriptionKey: "CSS 体积超过 12MB 限制"]
            )
        }
        let parsed = ReaderCSSStyleSheet.parse(cleaned, defaultScope: scope ?? .chapterTitle)
        guard !parsed.rules.isEmpty else {
            AppDiagnosticLog.shared.warn(.theme, "CSS 入库失败（\(name)）：未解析到有效样式规则")
            throw NSError(
                domain: "ThemeAssetLibrary",
                code: 13,
                userInfo: [NSLocalizedDescriptionKey: "未在 CSS 中解析到有效样式规则"]
            )
        }
        if !parsed.diagnostics.isEmpty {
            AppDiagnosticLog.shared.warn(
                .theme,
                "CSS「\(name)」解析含 \(parsed.diagnostics.count) 条提示：\(parsed.diagnostics.prefix(2).map(\.message).joined(separator: "；"))"
            )
        }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmedName.isEmpty ? defaultAssetName(for: .css) : trimmedName

        libraryLock.lock()
        defer { libraryLock.unlock() }
        var items = loadManifestLocked()
        if let idx = items.firstIndex(where: { $0.kind == .css && $0.cssContent == cleaned }) {
            if items[idx].groupName == nil, let groupName, !groupName.isEmpty {
                items[idx].groupName = groupName
                items[idx].sourcePackID = sourcePackID
                try? saveManifestLocked(items)
            }
            return items[idx]
        }
        let asset = ThemeLibraryAsset(
            kind: .css,
            name: finalName,
            cssContent: cleaned,
            cssScopeRaw: scope?.rawValue,
            sourcePackID: sourcePackID,
            groupName: groupName
        )
        items.insert(asset, at: 0)
        try saveManifestLocked(items)
        AppDiagnosticLog.shared.info(.theme, "CSS「\(finalName)」已入库（\(parsed.rules.count) 组规则，\(cleaned.utf8.count) 字节）")
        return asset
    }

    @discardableResult
    func registerExistingFile(
        filename: String,
        kind: ThemeAssetKind,
        name: String,
        sourcePackID: String? = nil,
        groupName: String? = nil
    ) throws -> ThemeLibraryAsset {
        libraryLock.lock()
        defer { libraryLock.unlock() }
        var items = loadManifestLocked()
        if let idx = items.firstIndex(where: { $0.filename == filename && $0.kind == kind }) {
            if items[idx].groupName == nil, let groupName, !groupName.isEmpty {
                items[idx].groupName = groupName
                items[idx].sourcePackID = sourcePackID
                try? saveManifestLocked(items)
            }
            return items[idx]
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let asset = ThemeLibraryAsset(
            kind: kind,
            name: trimmed.isEmpty ? defaultAssetName(for: kind) : trimmed,
            filename: filename,
            sourcePackID: sourcePackID,
            groupName: groupName
        )
        items.insert(asset, at: 0)
        try saveManifestLocked(items)
        return asset
    }

    func setLibraryAssetGroup(id: UUID, groupName: String?, sourcePackID: String? = nil) throws {
        _ = try setLibraryAssetGroup(ids: [id], groupName: groupName, sourcePackID: sourcePackID)
    }

    /// Updates group metadata for multiple assets in a single atomic manifest write.
    @discardableResult
    func setLibraryAssetGroup(ids: Set<UUID>, groupName: String?, sourcePackID: String? = nil) throws -> Int {
        guard !ids.isEmpty else { return 0 }
        libraryLock.lock()
        defer { libraryLock.unlock() }
        var items = loadManifestLocked()
        var updated = 0
        for idx in items.indices where ids.contains(items[idx].id) && !items[idx].isBuiltIn {
            items[idx].groupName = groupName
            items[idx].sourcePackID = sourcePackID
            updated += 1
        }
        if updated > 0 {
            try saveManifestLocked(items)
        }
        return updated
    }

    /// Computes disk/text byte sizes for a list of assets off the main thread for smooth size sorting.
    func computeByteSizes(for assets: [ThemeLibraryAsset]) -> [UUID: Int64] {
        var result: [UUID: Int64] = [:]
        result.reserveCapacity(assets.count)
        for asset in assets {
            if let filename = asset.filename, !filename.isEmpty,
               let url = fileURL(for: filename),
               let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) {
                result[asset.id] = Int64(size)
            } else if let svg = asset.svgContent {
                result[asset.id] = Int64(svg.utf8.count)
            } else if let css = asset.cssContent {
                result[asset.id] = Int64(css.utf8.count)
            } else {
                result[asset.id] = 0
            }
        }
        return result
    }

    func deleteLibraryAssets(ids: Set<UUID>, referencedByPacks: Set<String>) throws -> Int {
        guard !ids.isEmpty else { return 0 }
        let removed: [ThemeLibraryAsset]
        let remainingFilenames: Set<String>
        do {
            libraryLock.lock()
            defer { libraryLock.unlock() }
            var items = loadManifestLocked()
            removed = items.filter { ids.contains($0.id) && !$0.isBuiltIn }
            guard !removed.isEmpty else { return 0 }
            items.removeAll { ids.contains($0.id) && !$0.isBuiltIn }
            try saveManifestLocked(items)
            remainingFilenames = Set(items.compactMap(\.filename))
        }
        for asset in removed {
            if let filename = asset.filename,
               !remainingFilenames.contains(filename),
               !referencedByPacks.contains(filename) {
                deleteImage(named: filename)
            }
        }
        return removed.count
    }

    func renameLibraryAsset(id: UUID, newName: String) throws {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        libraryLock.lock()
        defer { libraryLock.unlock() }
        var items = loadManifestLocked()
        guard let idx = items.firstIndex(where: { $0.id == id && !$0.isBuiltIn }) else { return }
        items[idx].name = trimmed
        try saveManifestLocked(items)
    }

    /// Removes an asset from the manifest. Deletes the underlying file on disk only if
    /// no active theme pack still references it.
    func deleteLibraryAsset(id: UUID, referencedByPacks: Set<String>) throws {
        let removed: ThemeLibraryAsset
        let stillInLibrary: Bool
        do {
            libraryLock.lock()
            defer { libraryLock.unlock() }
            var items = loadManifestLocked()
            guard let idx = items.firstIndex(where: { $0.id == id && !$0.isBuiltIn }) else {
                return
            }
            removed = items.remove(at: idx)
            try saveManifestLocked(items)
            stillInLibrary = items.contains { $0.filename == removed.filename }
        }

        if let filename = removed.filename, !stillInLibrary, !referencedByPacks.contains(filename) {
            deleteImage(named: filename)
        }
    }

    /// Registers all wallpaper, card texture, icon, and custom SVG assets referenced by `pack` into the shared asset library.
    /// Returns the number of newly registered library items.
    @discardableResult
    func collectAssets(from pack: ThemePack) -> Int {
        var added = 0
        // Batch-register all file-backed assets from this pack in a single atomic manifest write.
        do {
            libraryLock.lock()
            defer { libraryLock.unlock() }
            var items = loadManifestLocked()
            var mutated = false
            for ref in pack.assetReferences {
                guard fileURL(for: ref.filename) != nil else { continue }
                let kind = ref.slot.assetKind
                if let idx = items.firstIndex(where: { $0.filename == ref.filename && $0.kind == kind }) {
                    if items[idx].groupName == nil, !pack.name.isEmpty {
                        items[idx].groupName = pack.name
                        items[idx].sourcePackID = pack.id
                        mutated = true
                    }
                } else {
                    let asset = ThemeLibraryAsset(
                        kind: kind,
                        name: "\(pack.name) · \(ref.slot.displayLabel)",
                        filename: ref.filename,
                        sourcePackID: pack.id,
                        groupName: pack.name
                    )
                    items.insert(asset, at: 0)
                    added += 1
                    mutated = true
                }
            }
            if mutated {
                try? saveManifestLocked(items)
            }
        }
        if let rawSVG = pack.chrome.settingsCard.decorationSVG {
            let normalized = rawSVG.replacingOccurrences(of: "{{accent}}", with: "var(--accent)")
            if let cleaned = ReaderSVGRenderer.extractSVGXML(from: normalized) {
                let existingSVGs = Set(libraryAssets(kind: .svg, includeBuiltInSVG: true).compactMap(\.svgContent))
                if !existingSVGs.contains(cleaned),
                   (try? saveLibrarySVG(
                       name: "\(pack.name) · 栏目角花",
                       rawSVG: cleaned,
                       sourcePackID: pack.id,
                       groupName: pack.name
                   )) != nil {
                    added += 1
                } else if existingSVGs.contains(cleaned) {
                    _ = try? saveLibrarySVG(
                        name: "\(pack.name) · 栏目角花",
                        rawSVG: cleaned,
                        sourcePackID: pack.id,
                        groupName: pack.name
                    )
                }
            }
        }
        let cssEntries: [(String?, ReaderCSSScope, String)] = [
            (pack.chapterTitleCSS, .chapterTitle, "\(pack.name) · 章节标题 CSS"),
            (pack.commentBubbleCSS, .commentBubble, "\(pack.name) · 段评气泡 CSS"),
            (pack.godCommentCSS, .godComment, "\(pack.name) · 神评卡片 CSS"),
            (pack.chrome.settingsCard.ornamentCSS, .godComment, "\(pack.name) · 角花纹饰 CSS"),
            (pack.chrome.settingsCard.iconBadgeCSS, .godComment, "\(pack.name) · 图标底座 CSS")
        ]
        let existingCSS = Set(libraryAssets(kind: .css, includeBuiltInSVG: false).compactMap(\.cssContent))
        for (rawCSS, scope, label) in cssEntries {
            guard let trimmed = rawCSS?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { continue }
            if !existingCSS.contains(trimmed),
               (try? saveLibraryCSS(
                   name: label,
                   rawCSS: trimmed,
                   scope: scope,
                   sourcePackID: pack.id,
                   groupName: pack.name
               )) != nil {
                added += 1
            } else if existingCSS.contains(trimmed) {
                _ = try? saveLibraryCSS(
                    name: label,
                    rawCSS: trimmed,
                    scope: scope,
                    sourcePackID: pack.id,
                    groupName: pack.name
                )
            }
        }
        return added
    }

    private func defaultAssetName(for kind: ThemeAssetKind) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMdd-HHmm"
        let stamp = formatter.string(from: Date())
        switch kind {
        case .wallpaper: return "壁纸 \(stamp)"
        case .texture: return "底纹 \(stamp)"
        case .icon: return "图标 \(stamp)"
        case .svg: return "SVG 装饰 \(stamp)"
        case .css: return "CSS 样式 \(stamp)"
        }
    }
}
