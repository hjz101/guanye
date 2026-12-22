import Foundation
import Observation

/// Modules that can be selectively remixed from another existing `ThemePack` into the current draft.
enum ThemeRemixModule: String, CaseIterable, Identifiable, Sendable {
    case colorsAndGlass = "配色与毛玻璃"
    case paperAndWallpaper = "壁纸与纸纹"
    case typography = "正文排版"
    case cssStyles = "章节与评论 CSS"
    case settingsCards = "栏目卡片样式"
    case headerFooter = "页眉页脚与高亮"
    case icons = "全局图标"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .colorsAndGlass: return "paintpalette"
        case .paperAndWallpaper: return "photo.on.rectangle.angled"
        case .typography: return "textformat.size"
        case .cssStyles: return "chevron.left.forwardslash.chevron.right"
        case .settingsCards: return "rectangle.stack"
        case .headerFooter: return "doc.plaintext"
        case .icons: return "app.grid"
        }
    }
}

/// A local preview owns its imports until a real editor exit commits them.
/// Supports a 20-step Undo/Redo history stack and cross-theme partial module remixing.
@Observable
@MainActor
final class ThemeEditingSession {
    enum PhotoTarget: Hashable { case global, globalDark, readerLight, readerDark, settingsCard }
    let initial: ThemePack
    var draft: ThemePack {
        didSet {
            guard !isApplyingHistory, draft != oldValue else { return }
            let now = Date()
            // Coalesce rapid slider drags within 0.45s into one undo step.
            if let last = lastUndoPushAt, now.timeIntervalSince(last) < 0.45, !undoStack.isEmpty {
                lastUndoPushAt = now
                redoStack.removeAll()
                return
            }
            undoStack.append(oldValue)
            if undoStack.count > Self.maxHistoryDepth {
                undoStack.removeFirst(undoStack.count - Self.maxHistoryDepth)
            }
            redoStack.removeAll()
            lastUndoPushAt = now
        }
    }
    private(set) var isClosed = false
    private(set) var importError: String?
    private(set) var undoStack: [ThemePack] = []
    private(set) var redoStack: [ThemePack] = []
    @ObservationIgnored private var isApplyingHistory = false
    @ObservationIgnored private var lastUndoPushAt: Date?
    @ObservationIgnored private var imports: [PhotoTarget: Task<Void, Never>] = [:]
    @ObservationIgnored private var tokens: [PhotoTarget: UUID] = [:]
    @ObservationIgnored private var createdAssets: Set<String> = []

    private static let maxHistoryDepth = 20

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    init(pack: ThemePack) {
        let sanitized = Self.sanitizeForEditor(pack)
        initial = sanitized
        draft = sanitized
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        isApplyingHistory = true
        redoStack.append(draft)
        draft = previous
        isApplyingHistory = false
        lastUndoPushAt = nil
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        isApplyingHistory = true
        undoStack.append(draft)
        draft = next
        isApplyingHistory = false
        lastUndoPushAt = nil
    }

    /// Selectively copies chosen modules from `source` into `draft` as a single undoable step.
    func remix(from source: ThemePack, modules: Set<ThemeRemixModule>, assetStore: ThemeAssetStore) {
        guard !modules.isEmpty else { return }
        lastUndoPushAt = nil
        var next = draft
        for module in modules {
            switch module {
            case .colorsAndGlass:
                next.baseSkin = source.baseSkin
                next.chrome.accentHex = source.chrome.accentHex
                next.chrome.canvasTintHex = source.chrome.canvasTintHex
                next.chrome.cardSurfaceHex = source.chrome.cardSurfaceHex
                next.chrome.inkPrimaryHex = source.chrome.inkPrimaryHex
                next.chrome.cardBorderHex = source.chrome.cardBorderHex
                next.chrome.darkAccentHex = source.chrome.darkAccentHex
                next.chrome.darkCanvasTintHex = source.chrome.darkCanvasTintHex
                next.chrome.darkCardSurfaceHex = source.chrome.darkCardSurfaceHex
                next.chrome.darkInkPrimaryHex = source.chrome.darkInkPrimaryHex
                next.chrome.darkCardBorderHex = source.chrome.darkCardBorderHex
                next.chrome.glassStyle = source.chrome.glassStyle
                next.chrome.glassTintHex = source.chrome.glassTintHex
                next.chrome.darkGlassTintHex = source.chrome.darkGlassTintHex
                next.chrome.glassTintOpacity = source.chrome.glassTintOpacity
                next.chrome.titleFontStyle = source.chrome.titleFontStyle
                next.chrome.listDensity = source.chrome.listDensity
                next.chrome.cardCornerRadius = source.chrome.cardCornerRadius
                next.chrome.cardOpacity = source.chrome.cardOpacity
            case .paperAndWallpaper:
                next.chrome.backgroundImageFilename = assetStore.duplicateImage(named: source.chrome.backgroundImageFilename)
                    ?? source.chrome.backgroundImageFilename
                next.chrome.darkBackgroundImageFilename = assetStore.duplicateImage(named: source.chrome.darkBackgroundImageFilename)
                    ?? source.chrome.darkBackgroundImageFilename
                next.chrome.backgroundBlur = source.chrome.backgroundBlur
                next.chrome.backgroundOverlayOpacity = source.chrome.backgroundOverlayOpacity
                var paper = source.readerPaper
                paper.backgroundImageFilename = assetStore.duplicateImage(named: source.readerPaper.backgroundImageFilename)
                    ?? source.readerPaper.backgroundImageFilename
                paper.darkBackgroundImageFilename = assetStore.duplicateImage(named: source.readerPaper.darkBackgroundImageFilename)
                    ?? source.readerPaper.darkBackgroundImageFilename
                next.readerPaper = paper
            case .typography:
                next.typographyPreset = source.typographyPreset
            case .cssStyles:
                next.chapterTitle = source.chapterTitle
                next.commentStyle = source.commentStyle
                next.chapterTitleCSS = source.chapterTitleCSS
                next.commentBubbleCSS = source.commentBubbleCSS
                next.godCommentCSS = source.godCommentCSS
            case .settingsCards:
                var card = source.chrome.settingsCard
                card.backgroundImageFilename = assetStore.duplicateImage(named: card.backgroundImageFilename)
                    ?? card.backgroundImageFilename
                next.chrome.settingsCard = card
            case .headerFooter:
                next.headerFooter = source.headerFooter
                next.readerPaper.dialogueColorHex = source.readerPaper.dialogueColorHex
                next.readerPaper.dialogueHighlightStyle = source.readerPaper.dialogueHighlightStyle
                next.readerPaper.dialogueBubbleStripQuotes = source.readerPaper.dialogueBubbleStripQuotes
                next.readerPaper.immersiveEffects = source.readerPaper.immersiveEffects
                next.readerPaper.ttsHighlightStyle = source.readerPaper.ttsHighlightStyle
                next.readerPaper.ttsHighlightHex = source.readerPaper.ttsHighlightHex
            case .icons:
                var copiedIcons: [String: ThemeIconOverride] = [:]
                for (k, ov) in source.iconOverrides {
                    var copy = ov
                    if let imgName = ov.imageFilename {
                        copy.imageFilename = assetStore.duplicateImage(named: imgName) ?? imgName
                    }
                    copiedIcons[k] = copy
                }
                next.iconOverrides = copiedIcons
            }
        }
        draft = Self.sanitizeForEditor(next)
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
        p.chrome.cardOpacity = clamp(p.chrome.cardOpacity, 0.0...1.0, fallback: 1.0)
        p.chrome.settingsCard.cardOpacity = clamp(p.chrome.settingsCard.cardOpacity, 0.0...1.0, fallback: 1.0)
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
        lastUndoPushAt = nil
        draft = initial
        cleanupCreatedAssets(using: manager, keeping: draft.referencedAssetFilenames)
    }

    /// Resets only the fields belonging to a single editor module back to `initial` as one undoable step.
    func resetModule(
        typography: Bool = false,
        chapterTitle: Bool = false,
        commentBubble: Bool = false,
        godComment: Bool = false,
        chapterBar: Bool = false,
        paperAndWallpaper: Bool = false,
        colorsAndGlass: Bool = false,
        settingsCards: Bool = false,
        icons: Bool = false,
        headerFooter: Bool = false,
        dialogueHighlight: Bool = false
    ) {
        lastUndoPushAt = nil
        var next = draft
        if typography { next.typographyPreset = initial.typographyPreset }
        if chapterTitle {
            next.chapterTitle = initial.chapterTitle
            next.chapterTitleCSS = initial.chapterTitleCSS
        }
        if commentBubble {
            next.commentStyle = initial.commentStyle
            next.commentBubbleCSS = initial.commentBubbleCSS
        }
        if godComment {
            next.commentStyle.godCommentStyle = initial.commentStyle.godCommentStyle
            next.godCommentCSS = initial.godCommentCSS
        }
        if chapterBar {
            next.commentStyle.chapterBar = initial.commentStyle.chapterBar
        }
        if paperAndWallpaper {
            next.chrome.backgroundImageFilename = initial.chrome.backgroundImageFilename
            next.chrome.darkBackgroundImageFilename = initial.chrome.darkBackgroundImageFilename
            next.chrome.backgroundBlur = initial.chrome.backgroundBlur
            next.chrome.backgroundOverlayOpacity = initial.chrome.backgroundOverlayOpacity
            next.readerPaper = initial.readerPaper
        }
        if colorsAndGlass {
            next.baseSkin = initial.baseSkin
            next.chrome.accentHex = initial.chrome.accentHex
            next.chrome.canvasTintHex = initial.chrome.canvasTintHex
            next.chrome.cardSurfaceHex = initial.chrome.cardSurfaceHex
            next.chrome.inkPrimaryHex = initial.chrome.inkPrimaryHex
            next.chrome.cardBorderHex = initial.chrome.cardBorderHex
            next.chrome.darkAccentHex = initial.chrome.darkAccentHex
            next.chrome.darkCanvasTintHex = initial.chrome.darkCanvasTintHex
            next.chrome.darkCardSurfaceHex = initial.chrome.darkCardSurfaceHex
            next.chrome.darkInkPrimaryHex = initial.chrome.darkInkPrimaryHex
            next.chrome.darkCardBorderHex = initial.chrome.darkCardBorderHex
            next.chrome.glassStyle = initial.chrome.glassStyle
            next.chrome.glassTintHex = initial.chrome.glassTintHex
            next.chrome.darkGlassTintHex = initial.chrome.darkGlassTintHex
            next.chrome.glassTintOpacity = initial.chrome.glassTintOpacity
            next.chrome.titleFontStyle = initial.chrome.titleFontStyle
            next.chrome.listDensity = initial.chrome.listDensity
            next.chrome.cardCornerRadius = initial.chrome.cardCornerRadius
            next.chrome.cardOpacity = initial.chrome.cardOpacity
        }
        if settingsCards { next.chrome.settingsCard = initial.chrome.settingsCard }
        if icons { next.iconOverrides = initial.iconOverrides }
        if headerFooter {
            next.headerFooter = initial.headerFooter
        }
        if dialogueHighlight {
            next.readerPaper.dialogueColorHex = initial.readerPaper.dialogueColorHex
            next.readerPaper.dialogueHighlightStyle = initial.readerPaper.dialogueHighlightStyle
            next.readerPaper.dialogueBubbleStripQuotes = initial.readerPaper.dialogueBubbleStripQuotes
            next.readerPaper.immersiveEffects = initial.readerPaper.immersiveEffects
            next.readerPaper.ttsHighlightStyle = initial.readerPaper.ttsHighlightStyle
            next.readerPaper.ttsHighlightHex = initial.readerPaper.ttsHighlightHex
        }
        draft = Self.sanitizeForEditor(next)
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
