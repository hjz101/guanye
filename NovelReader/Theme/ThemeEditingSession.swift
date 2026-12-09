import Foundation
import Observation

/// A local preview owns its imports until a real editor exit commits them.
@Observable
@MainActor
final class ThemeEditingSession {
    enum PhotoTarget: Hashable { case global, globalDark, readerLight, readerDark }
    let initial: ThemePack
    var draft: ThemePack
    private(set) var isClosed = false
    private(set) var importError: String?
    @ObservationIgnored private var imports: [PhotoTarget: Task<Void, Never>] = [:]
    @ObservationIgnored private var tokens: [PhotoTarget: UUID] = [:]
    @ObservationIgnored private var createdAssets: Set<String> = []

    init(pack: ThemePack) { initial = pack; draft = pack }

    func recordCreatedAsset(_ filename: String) { createdAssets.insert(filename) }

    @discardableResult
    func importPhoto(
        target: PhotoTarget, assetStore: ThemeAssetStore,
        load: @escaping @MainActor () async throws -> Data?
    ) -> Task<Void, Never> {
        cancelImport(target)
        guard !isClosed else { return Task {} }
        let token = UUID()
        tokens[target] = token
        importError = nil
        let task = Task { [weak self] in
            defer {
                if let self, tokens[target] == token { imports[target] = nil; tokens[target] = nil }
            }
            do {
                guard let data = try await load() else { return }
                guard let self, !Task.isCancelled, !isClosed, tokens[target] == token else { return }
                let name = try assetStore.saveImage(from: data)
                recordCreatedAsset(name)
                switch target {
                case .global: draft.chrome.backgroundImageFilename = name
                case .globalDark: draft.chrome.darkBackgroundImageFilename = name
                case .readerLight: draft.readerPaper.backgroundImageFilename = name
                case .readerDark: draft.readerPaper.darkBackgroundImageFilename = name
                }
            } catch {
                guard let self, !Task.isCancelled, !isClosed, tokens[target] == token else { return }
                importError = "背景图处理失败：\(error.localizedDescription)"
            }
        }
        imports[target] = task
        return task
    }

    func clearPhoto(_ target: PhotoTarget) {
        cancelImport(target)
        switch target {
        case .global: draft.chrome.backgroundImageFilename = nil
        case .globalDark: draft.chrome.darkBackgroundImageFilename = nil
        case .readerLight: draft.readerPaper.backgroundImageFilename = nil
        case .readerDark: draft.readerPaper.darkBackgroundImageFilename = nil
        }
    }

    func restore(using manager: ThemeManager) {
        cancelImports()
        draft = initial
        cleanupCreatedAssets(using: manager, keeping: draft.referencedAssetFilenames)
    }

    /// False keeps the editor open with its draft when storage fails.
    @discardableResult
    func finish(using manager: ThemeManager) -> Bool {
        cancelImports()
        guard !isClosed else { return true }
        if draft != initial, !manager.updatePack(draft, pruneOrphans: false) { return false }
        isClosed = true
        cleanupCreatedAssets(using: manager, keeping: [])
        return true
    }

    /// Remove only this edit session's unused files after an explicit discard.
    func discard(using manager: ThemeManager) {
        cancelImports()
        isClosed = true
        cleanupCreatedAssets(using: manager, keeping: [])
    }

    private func cancelImport(_ target: PhotoTarget) {
        tokens[target] = nil
        imports.removeValue(forKey: target)?.cancel()
    }

    private func cancelImports() {
        for task in imports.values { task.cancel() }
        imports.removeAll()
        tokens.removeAll()
    }

    private func cleanupCreatedAssets(using manager: ThemeManager, keeping extra: Set<String>) {
        let referenced = manager.allPacks.reduce(into: extra) { $0.formUnion($1.referencedAssetFilenames) }
        for name in createdAssets where !referenced.contains(name) {
            manager.assetStore.deleteImage(named: name)
        }
        createdAssets.formIntersection(referenced)
    }
}

/// Owns the edit across navigation and sheet presentation callbacks.
@Observable
@MainActor
final class ThemeEditorPresentation {
    var pack: ThemePack?
    private(set) var session: ThemeEditingSession?

    func open(_ pack: ThemePack) {
        session = ThemeEditingSession(pack: pack)
        self.pack = pack
    }

    @discardableResult
    func finish(using manager: ThemeManager) -> Bool {
        guard let session else { return true }
        guard session.finish(using: manager) else {
            pack = session.initial
            return false
        }
        self.session = nil
        return true
    }
}

/// Clamp in floating-point space before conversion; even a finite Double may overflow Int.
func themeSafeInt(_ value: Double, fallback: Int = 0) -> Int {
    guard value.isFinite else { return fallback }
    return Int(Swift.max(-1_000_000, Swift.min(1_000_000, value)).rounded())
}
