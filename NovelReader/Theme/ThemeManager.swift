import Foundation
import Observation
import SwiftUI

/// Central observable store for built-in + custom `ThemePack` instances.
/// Persists user themes cleanly in `Application Support/ThemePacks/packs.json`.
@Observable
@MainActor
final class ThemeManager {
    static let shared = ThemeManager()

    private enum Keys {
        static let activePackID = "theme.activePackID"
    }

    private let defaults: UserDefaults
    private let storageFileURL: URL

    var customPacks: [ThemePack] = []
    var activePackID: String {
        didSet {
            defaults.set(activePackID, forKey: Keys.activePackID)
        }
    }

    init(defaults: UserDefaults = .standard, storageDirectory: URL? = nil) {
        self.defaults = defaults
        let dir: URL
        if let storageDirectory {
            dir = storageDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            dir = appSupport.appendingPathComponent("ThemePacks", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.storageFileURL = dir.appendingPathComponent("packs.json")

        let savedID = defaults.string(forKey: Keys.activePackID)
            ?? ThemePack.builtInID(for: .tactileBookcraft)
        self.activePackID = savedID
        loadCustomPacks()
        // Validate activePackID exists
        if !allPacks.contains(where: { $0.id == activePackID }) {
            self.activePackID = ThemePack.builtInID(for: .tactileBookcraft)
        }
    }

    var allPacks: [ThemePack] {
        ThemePack.builtInPacks + customPacks
    }

    var activePack: ThemePack {
        allPacks.first(where: { $0.id == activePackID })
            ?? ThemePack.builtInPacks[0]
    }

    func selectPack(_ id: String) {
        guard allPacks.contains(where: { $0.id == id }) else { return }
        activePackID = id
    }

    func selectBuiltInSkin(_ skin: AppSkinKind) {
        activePackID = ThemePack.builtInID(for: skin)
    }

    @discardableResult
    func duplicatePack(_ source: ThemePack, name: String? = nil) -> ThemePack {
        let baseName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = (baseName?.isEmpty == false) ? baseName! : "\(source.name) · 自定义"
        let copy = ThemePack(
            id: UUID().uuidString,
            version: ThemePack.schemaVersion,
            name: resolvedName,
            tagline: source.isBuiltIn ? "基于「\(source.name)」改造" : source.tagline,
            isBuiltIn: false,
            baseSkin: source.baseSkin,
            chrome: source.chrome,
            readerPaper: source.readerPaper,
            chapterTitle: source.chapterTitle,
            commentStyle: source.commentStyle,
            iconOverrides: source.iconOverrides
        )
        customPacks.insert(copy, at: 0)
        persistCustomPacks()
        activePackID = copy.id
        return copy
    }

    func updatePack(_ updated: ThemePack) {
        guard !updated.isBuiltIn else { return }
        if let idx = customPacks.firstIndex(where: { $0.id == updated.id }) {
            customPacks[idx] = updated
        } else {
            customPacks.insert(updated, at: 0)
        }
        persistCustomPacks()
    }

    func deletePack(_ id: String) {
        guard let idx = customPacks.firstIndex(where: { $0.id == id }) else { return }
        let removed = customPacks.remove(at: idx)
        if activePackID == id {
            activePackID = ThemePack.builtInID(for: removed.baseSkin)
        }
        persistCustomPacks()
    }

    // MARK: - JSON Export & Import

    func exportPackJSON(_ pack: ThemePack) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(pack)
    }

    @discardableResult
    func importPackJSON(_ data: Data) throws -> ThemePack {
        let decoder = JSONDecoder()
        let decoded = try decoder.decode(ThemePack.self, from: data)
        let imported = ThemePack(
            id: UUID().uuidString,
            version: ThemePack.schemaVersion,
            name: decoded.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "导入主题" : decoded.name,
            tagline: decoded.tagline.isEmpty ? "外部导入主题包" : decoded.tagline,
            isBuiltIn: false,
            baseSkin: decoded.baseSkin,
            chrome: decoded.chrome,
            readerPaper: decoded.readerPaper,
            chapterTitle: decoded.chapterTitle,
            commentStyle: decoded.commentStyle,
            iconOverrides: decoded.iconOverrides
        )
        customPacks.insert(imported, at: 0)
        persistCustomPacks()
        activePackID = imported.id
        return imported
    }

    @discardableResult
    func importPackArchive(from fileURL: URL, assetStore: ThemeAssetStore = .shared) throws -> ThemePack {
        let imported = try ThemeArchiveService.importArchive(from: fileURL, assetStore: assetStore)
        customPacks.insert(imported, at: 0)
        persistCustomPacks()
        activePackID = imported.id
        return imported
    }

    func exportPackArchive(_ pack: ThemePack, assetStore: ThemeAssetStore = .shared) throws -> URL {
        try ThemeArchiveService.exportArchive(pack: pack, assetStore: assetStore)
    }

    func resolvedPalette(colorScheme: ColorScheme) -> AppSkinPalette {
        AppSkinPalette.palette(for: activePack, colorScheme: colorScheme)
    }

    // MARK: - Persistence

    private func loadCustomPacks() {
        guard let data = try? Data(contentsOf: storageFileURL),
              let decoded = try? JSONDecoder().decode([ThemePack].self, from: data) else {
            customPacks = []
            return
        }
        customPacks = decoded.map { pack in
            var copy = pack
            copy.isBuiltIn = false
            return copy
        }
    }

    private func persistCustomPacks() {
        guard let data = try? JSONEncoder().encode(customPacks) else { return }
        try? data.write(to: storageFileURL, options: .atomic)
    }
}
