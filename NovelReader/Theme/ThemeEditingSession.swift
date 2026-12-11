import Foundation
import Observation

/// A local preview owns its imports until a real editor exit commits them.
@Observable
@MainActor
final class ThemeEditingSession {
    enum PhotoTarget: Hashable { case global, globalDark, readerLight, readerDark, settingsCard }
    let initial: ThemePack
    var draft: ThemePack
    private(set) var isClosed = false
    private(set) var importError: String?
    @ObservationIgnored private var imports: [PhotoTarget: Task<Void, Never>] = [:]
    @ObservationIgnored private var tokens: [PhotoTarget: UUID] = [:]
    @ObservationIgnored private var createdAssets: Set<String> = []

    init(pack: ThemePack) {
        let sanitized = Self.sanitizeForEditor(pack)
        initial = sanitized
        draft = sanitized
    }

    /// Clamps non-finite or out-of-range numeric values from imported `.qtheme`/JSON packs so
    /// SwiftUI Sliders and CoreGraphics layout never trap when opening ThemeEditorView.
    private static func sanitizeForEditor(_ raw: ThemePack) -> ThemePack {
        func clamp(_ value: Double, _ range: ClosedRange<Double>, fallback: Double) -> Double {
            guard value.isFinite else { return fallback }
            return min(max(value, range.lowerBound), range.upperBound)
        }
        var p = raw
        p.chrome.backgroundBlur = clamp(p.chrome.backgroundBlur, 0...24, fallback: 0)
        p.chrome.backgroundOverlayOpacity = clamp(p.chrome.backgroundOverlayOpacity, 0.15...0.90, fallback: 0.35)
        p.chrome.glassTintOpacity = clamp(p.chrome.glassTintOpacity, 0...0.45, fallback: 0)
        p.chrome.cardCornerRadius = clamp(p.chrome.cardCornerRadius, 8...26, fallback: 20)
        p.chrome.cardOpacity = clamp(p.chrome.cardOpacity, 0.55...1.0, fallback: 1.0)
        p.chrome.settingsCard.cardOpacity = clamp(p.chrome.settingsCard.cardOpacity, 0.15...1.0, fallback: 1.0)
        p.chrome.settingsCard.borderWidth = clamp(p.chrome.settingsCard.borderWidth, 0...3.0, fallback: 0.8)
        p.chrome.settingsCard.backgroundImageOpacity = clamp(p.chrome.settingsCard.backgroundImageOpacity, 0.05...0.75, fallback: 0.24)
        if p.readerPaper.texture != .none {
            p.readerPaper.textureIntensity = clamp(p.readerPaper.textureIntensity, 0.15...1.0, fallback: 0.25)
        } else {
            p.readerPaper.textureIntensity = clamp(p.readerPaper.textureIntensity, 0.0...1.0, fallback: 0.0)
        }
        p.readerPaper.backgroundOverlayOpacity = clamp(p.readerPaper.backgroundOverlayOpacity, 0.15...0.92, fallback: 0.45)
        p.readerPaper.backgroundBlur = clamp(p.readerPaper.backgroundBlur, 0...20, fallback: 0)
        p.headerFooter.fontSize = clamp(p.headerFooter.fontSize, 9...15, fallback: 11)
        p.headerFooter.opacity = clamp(p.headerFooter.opacity, 0.20...0.95, fallback: 0.50)
        if var preset = p.typographyPreset {
            preset.fontSize = clamp(preset.fontSize, 14...32, fallback: 18)
            preset.lineSpacing = clamp(preset.lineSpacing, 4...24, fallback: 12)
            preset.paragraphSpacing = clamp(preset.paragraphSpacing, 4...28, fallback: 16)
            preset.letterSpacing = clamp(preset.letterSpacing, -1.0...6.0, fallback: 0.4)
            preset.horizontalMargin = clamp(preset.horizontalMargin, 8...60, fallback: 22)
            if let l = preset.leftMargin { preset.leftMargin = clamp(l, 8...60, fallback: preset.horizontalMargin) }
            if let r = preset.rightMargin { preset.rightMargin = clamp(r, 8...60, fallback: preset.horizontalMargin) }
            preset.verticalMarginTop = clamp(preset.verticalMarginTop, 0...60, fallback: 14)
            preset.verticalMarginBottom = clamp(preset.verticalMarginBottom, 0...60, fallback: 14)
            p.typographyPreset = preset
        }
        return p
    }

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
                case .settingsCard: draft.chrome.settingsCard.backgroundImageFilename = name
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
        case .settingsCard: draft.chrome.settingsCard.backgroundImageFilename = nil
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
        let retiredFromInitial = initial.referencedAssetFilenames.subtracting(draft.referencedAssetFilenames)
        createdAssets.formUnion(retiredFromInitial)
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
        var protected = manager.allPacks.reduce(into: extra) { $0.formUnion($1.referencedAssetFilenames) }
        protected.formUnion(manager.assetStore.protectedLibraryFilenames())
        for name in createdAssets where !protected.contains(name) {
            manager.assetStore.deleteImage(named: name)
        }
        createdAssets.formIntersection(protected)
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
