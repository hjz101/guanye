import Foundation
import Observation
import UniformTypeIdentifiers
import ZIPFoundation

/// Named reusable bundle of icon slot overrides that can be saved from any theme,
/// applied across themes in one tap, or batch-imported from a `.zip` icon archive.
struct SavedIconPack: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var name: String
    var createdAt: Date
    var overrides: [String: ThemeIconOverride]

    init(
        id: String = UUID().uuidString,
        name: String,
        createdAt: Date = .now,
        overrides: [String: ThemeIconOverride]
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.overrides = overrides
    }
}

@MainActor
@Observable
final class ThemeIconPackStore {
    static let shared = ThemeIconPackStore()

    private(set) var packs: [SavedIconPack] = []

    private let fileManager = FileManager.default
    private let storageURL: URL

    static var supportedZipTypes: [UTType] {
        var types: [UTType] = [.zip, .archive]
        if let zipExt = UTType(filenameExtension: "zip") {
            types.insert(zipExt, at: 0)
        }
        return types
    }

    private init() {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let dir = appSupport.appendingPathComponent("ThemeIconPacks", isDirectory: true)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        self.storageURL = dir.appendingPathComponent("packs.json")
        load()
    }

    /// Saves the provided `overrides` dictionary as a named reusable icon pack.
    @discardableResult
    func savePack(name: String, overrides: [String: ThemeIconOverride]) -> SavedIconPack {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "图标套装 \(packs.count + 1)" : trimmed
        let pack = SavedIconPack(name: finalName, overrides: overrides)
        packs.insert(pack, at: 0)
        persist()
        return pack
    }

    func deletePack(id: String) {
        packs.removeAll { $0.id == id }
        persist()
    }

    func renamePack(id: String, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = packs.firstIndex(where: { $0.id == id }) else { return }
        packs[idx].name = trimmed
        persist()
    }

    struct ZipImportSummary: Sendable {
        let pack: SavedIconPack
        let matchedCount: Int
        let skippedCount: Int
    }

    /// Imports a `.zip` archive of PNG/JPG/WebP icons, matching filenames to `ThemeIconSlot`
    /// by `rawValue` (e.g. `tabBookshelf.png`), Chinese `displayName` (e.g. `书架.png`), or common aliases.
    func importZipIconPack(
        from zipURL: URL,
        assetStore: ThemeAssetStore,
        useOriginalColors: Bool = true
    ) throws -> ZipImportSummary {
        let scoped = zipURL.startAccessingSecurityScopedResource()
        defer { if scoped { zipURL.stopAccessingSecurityScopedResource() } }

        let archive = try Archive(url: zipURL, accessMode: .read)
        let allowedExts: Set<String> = ["png", "jpg", "jpeg", "webp"]
        let maxEntries = 300
        let maxEntryBytes = 12 * 1024 * 1024
        let maxTotalBytes = 40 * 1024 * 1024
        var scannedEntries = 0
        var totalExtractedBytes = 0
        var overrides: [String: ThemeIconOverride] = [:]
        var skipped = 0

        for entry in archive {
            scannedEntries += 1
            guard scannedEntries <= maxEntries else {
                throw NSError(domain: "ThemeIconPackStore", code: 2, userInfo: [NSLocalizedDescriptionKey: "图标压缩包内文件数量超限（上限 300 个）"])
            }
            guard entry.type == .file else { continue }
            if entry.uncompressedSize > 256 * 1024 && Double(entry.uncompressedSize) > Double(max(1, entry.compressedSize)) * 120 {
                throw NSError(domain: "ThemeIconPackStore", code: 4, userInfo: [NSLocalizedDescriptionKey: "图标压缩包压缩率异常，已拒绝导入"])
            }
            guard entry.uncompressedSize <= UInt64(maxEntryBytes) else {
                skipped += 1
                continue
            }
            let path = entry.path
            if path.hasPrefix("__MACOSX/") || path.contains("/._") { continue }
            let filename = (path as NSString).lastPathComponent
            let ext = (filename as NSString).pathExtension.lowercased()
            guard allowedExts.contains(ext) else { continue }
            let stem = ((filename as NSString).deletingPathExtension)
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard let slot = Self.matchIconSlot(forStem: stem) else {
                skipped += 1
                continue
            }

            var data = Data()
            var entryOverflowed = false
            _ = try archive.extract(entry) { chunk in
                if data.count + chunk.count > maxEntryBytes || totalExtractedBytes + chunk.count > maxTotalBytes {
                    entryOverflowed = true
                    throw NSError(domain: "ThemeIconPackStore", code: 3, userInfo: [NSLocalizedDescriptionKey: "图标压缩包解压体积超限（上限 40 MB）"])
                }
                data.append(chunk)
                totalExtractedBytes += chunk.count
            }
            guard !entryOverflowed, !data.isEmpty else { continue }

            let savedFilename = try assetStore.saveIconImage(from: data)
            overrides[slot.rawValue] = ThemeIconOverride(
                symbolName: nil,
                imageFilename: savedFilename,
                useOriginalColors: useOriginalColors
            )
        }

        guard !overrides.isEmpty else {
            throw NSError(
                domain: "ThemeIconPackStore",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "压缩包中未匹配到与槽位对应的图标文件（请以槽位名或中文名命名 PNG，如 tabBookshelf.png 或 书架.png）"]
            )
        }

        let packName = zipURL.deletingPathExtension().lastPathComponent
        let pack = savePack(name: packName.isEmpty ? "ZIP 图标套装" : packName, overrides: overrides)
        return ZipImportSummary(pack: pack, matchedCount: overrides.count, skippedCount: skipped)
    }

    /// Matches a filename stem (without extension) to a `ThemeIconSlot`.
    static func matchIconSlot(forStem stem: String) -> ThemeIconSlot? {
        let normalized = stem
            .lowercased()
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")

        for slot in ThemeIconSlot.allCases {
            let rawNorm = slot.rawValue.lowercased()
            let displayNorm = slot.displayName
                .lowercased()
                .replacingOccurrences(of: " ", with: "")
            if normalized == rawNorm || normalized == displayNorm {
                return slot
            }
        }

        // Secondary fuzzy match: displayName contained in stem (e.g. "icon_书架" -> tabBookshelf)
        for slot in ThemeIconSlot.allCases {
            let displayNorm = slot.displayName.lowercased()
            if normalized.contains(displayNorm) || normalized.contains(slot.rawValue.lowercased()) {
                return slot
            }
        }
        return nil
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([SavedIconPack].self, from: data) else {
            packs = []
            return
        }
        packs = decoded
    }

    private func persist() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(packs) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }
}
