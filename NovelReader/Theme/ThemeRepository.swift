import Foundation

/// Atomic persistence and corruption-recovery repository for custom `ThemePack` records (`packs.json`).
@MainActor
final class ThemeRepository {
    let storageFileURL: URL

    private var originalRecoveryData: Data?
    private(set) var hasUnrecoveredPacks = false
    private(set) var storageReadFailed = false
    private(set) var storageWarning: String?
    private(set) var storageError: String?
    private(set) var recoveryBackupURL: URL?

    var recoveryDirectory: URL {
        storageFileURL.deletingLastPathComponent().appendingPathComponent("Recovery", isDirectory: true)
    }

    var canSafelyPruneOrValidate: Bool {
        !hasUnrecoveredPacks && !storageReadFailed
    }

    var persistenceFailure: NSError {
        NSError(domain: "ThemeManager", code: 20, userInfo: [NSLocalizedDescriptionKey: storageError ?? "主题保存失败"])
    }

    init(storageDirectory: URL? = nil) {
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
    }

    /// Loads custom packs from disk, salvaging individual valid elements if `packs.json` is partially corrupted.
    func loadCustomPacks() -> [ThemePack] {
        let backups = (try? FileManager.default.contentsOfDirectory(at: recoveryDirectory, includingPropertiesForKeys: nil)) ?? []
        if let backup = backups.first(where: { $0.pathExtension == "json" }) {
            hasUnrecoveredPacks = true
            recoveryBackupURL = backup
            storageWarning = "曾有主题配置无法读取，原始配置保存在 Recovery 目录，素材清理已暂停。"
        }
        guard FileManager.default.fileExists(atPath: storageFileURL.path) else { return [] }
        let data: Data
        do {
            data = try Data(contentsOf: storageFileURL)
        } catch {
            storageReadFailed = true
            storageError = "无法读取主题配置，已暂停保存和素材清理：\(error.localizedDescription)"
            return []
        }

        let decoded: [ThemePack]
        do {
            decoded = try JSONDecoder().decode([ThemePack].self, from: data)
        } catch {
            originalRecoveryData = data
            hasUnrecoveredPacks = true
            let elements = (try? JSONSerialization.jsonObject(with: data)) as? [Any]
            decoded = elements?.compactMap { element in
                guard let bytes = try? JSONSerialization.data(withJSONObject: element, options: [.fragmentsAllowed]) else { return nil }
                return try? JSONDecoder().decode(ThemePack.self, from: bytes)
            } ?? []
            storageWarning = "主题配置有损坏，已恢复 \(decoded.count) 个主题。原件将在下次保存前备份；未恢复主题的绑定和素材会保留。"
        }

        return decoded.map { pack in
            var copy = pack
            copy.isBuiltIn = false
            return copy
        }
    }

    /// Atomically persists `candidate` to `packs.json`, preserving any unrecovered original payload into `Recovery/` first.
    func saveCustomPacks(_ candidate: [ThemePack]) -> Bool {
        do {
            guard !storageReadFailed else { throw persistenceFailure }
            let data = try JSONEncoder().encode(candidate)
            if let original = originalRecoveryData {
                try FileManager.default.createDirectory(at: recoveryDirectory, withIntermediateDirectories: true)
                let backup = recoveryDirectory.appendingPathComponent("packs-original-\(UUID().uuidString).json")
                try original.write(to: backup, options: .atomic)
                guard try Data(contentsOf: backup) == original else {
                    throw NSError(domain: "ThemeManager", code: 21, userInfo: [NSLocalizedDescriptionKey: "原始主题备份校验失败"])
                }
                recoveryBackupURL = backup
                originalRecoveryData = nil
                storageWarning = "已备份原始主题配置至 Recovery/\(backup.lastPathComponent)。未恢复主题的绑定和素材会保留。"
            }
            try data.write(to: storageFileURL, options: .atomic)
            storageError = nil
            return true
        } catch {
            storageError = "主题未保存，原配置保持不变：\(error.localizedDescription)"
            return false
        }
    }
}
