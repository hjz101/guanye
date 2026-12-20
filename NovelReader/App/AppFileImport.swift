import Foundation
import Observation
import SwiftData
import SwiftUI
import UIKit
import ZIPFoundation

/// Recognized semantic category for an externally imported file.
enum ExternalImportCategory: String, Sendable, Equatable {
    case book
    case audiobook
    case manga
    case bookSource
    case theme
    case styleAsset
    case ttsVoice
    case replaceRule
    case widget
    case launchAnimation
    case loadingAnimation
    case font
    case backup
    case mixed

    var badgeTitle: String {
        switch self {
        case .book: return "电子书"
        case .audiobook: return "有声书"
        case .manga: return "漫画"
        case .bookSource: return "书源 3.0"
        case .theme: return "主题包"
        case .styleAsset: return "主题素材"
        case .ttsVoice: return "听书语音"
        case .replaceRule: return "净化规则"
        case .widget: return "手帐组件"
        case .launchAnimation: return "启动动画"
        case .loadingAnimation: return "加载动画"
        case .font: return "自定义字体"
        case .backup: return "时光机快照"
        case .mixed: return "批量导入"
        }
    }

    var systemImage: String {
        switch self {
        case .book: return "book.closed.fill"
        case .audiobook: return "headphones"
        case .manga: return "photo.on.rectangle.angled"
        case .bookSource: return "doc.text.magnifyingglass"
        case .theme: return "paintpalette.fill"
        case .styleAsset: return "paintbrush.pointed.fill"
        case .ttsVoice: return "waveform.circle.fill"
        case .replaceRule: return "wand.and.stars"
        case .widget: return "square.grid.2x2.fill"
        case .launchAnimation: return "sparkles.tv.fill"
        case .loadingAnimation: return "sparkles"
        case .font: return "textformat"
        case .backup: return "clock.arrow.circlepath"
        case .mixed: return "archivebox.fill"
        }
    }
}

/// Structured result of committing a prepared external import.
struct ExternalImportOutcome: Sendable, Equatable {
    let category: ExternalImportCategory
    let message: String
    let importedBooksCount: Int
}

/// Process-wide visual feedback store for external Open-In / Files imports so progress and results
/// remain clearly visible across MainTabView and full-screen readers.
@Observable
@MainActor
final class ExternalImportFeedbackStore {
    static let shared = ExternalImportFeedbackStore()

    enum Status: Equatable {
        case importing(fileName: String)
        case succeeded(category: ExternalImportCategory, message: String)
        case failed(message: String)
    }

    private(set) var status: Status?
    @ObservationIgnored private var dismissTask: Task<Void, Never>?

    func begin(fileName: String) {
        dismissTask?.cancel()
        dismissTask = nil
        status = .importing(fileName: fileName)
    }

    func succeed(category: ExternalImportCategory, message: String) {
        status = .succeeded(category: category, message: message)
        scheduleDismiss(afterSeconds: 6.5)
    }

    func fail(message: String) {
        status = .failed(message: message)
        scheduleDismiss(afterSeconds: 8.0)
    }

    func refreshDismissTimerIfActive() {
        switch status {
        case .succeeded:
            scheduleDismiss(afterSeconds: 6.5)
        case .failed:
            scheduleDismiss(afterSeconds: 8.0)
        case .importing, .none:
            break
        }
    }

    func dismiss() {
        dismissTask?.cancel()
        dismissTask = nil
        status = nil
    }

    private func scheduleDismiss(afterSeconds seconds: Double) {
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.status = nil
        }
    }
}

/// Compact iOS 27 Liquid Glass top banner showing live external-import recognition & outcome.
struct ExternalImportBannerView: View {
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPrivacyLocked) private var appPrivacyLocked
    @State private var feedback = ExternalImportFeedbackStore.shared

    var body: some View {
        if !appPrivacyLocked, let status = feedback.status {
            let palette = themeManager.resolvedPalette(colorScheme: colorScheme)
            HStack(spacing: 10) {
                leadingBadge(for: status, palette: palette)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(for: status))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(statusIsFailure(status) ? palette.destructiveInk : palette.accent)
                        .lineLimit(1)
                    Text(subtitle(for: status))
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if !statusIsImporting(status) {
                    Button {
                        withAnimation(AppMotion.snappy) {
                            feedback.dismiss()
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(palette.inkSecondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭导入提示")
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, statusIsImporting(status) ? 14 : 4)
            .padding(.vertical, 10)
            .frame(maxWidth: 460, alignment: .leading)
            .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .transition(.move(edge: .top).combined(with: .opacity))
            .animation(AppMotion.snappy, value: feedback.status)
        }
    }

    private func statusIsImporting(_ status: ExternalImportFeedbackStore.Status) -> Bool {
        if case .importing = status { return true }
        return false
    }

    private func statusIsFailure(_ status: ExternalImportFeedbackStore.Status) -> Bool {
        if case .failed = status { return true }
        return false
    }

    @ViewBuilder
    private func leadingBadge(for status: ExternalImportFeedbackStore.Status, palette: AppSkinPalette) -> some View {
        switch status {
        case .importing:
            ProgressView()
                .controlSize(.small)
                .tint(palette.accent)
                .frame(width: 28, height: 28)
        case .succeeded(let category, _):
            Image(systemName: category.systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.accent)
                .frame(width: 28, height: 28)
                .background(palette.accent.opacity(0.14), in: Circle())
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.destructiveInk)
                .frame(width: 28, height: 28)
                .background(palette.destructiveInk.opacity(0.14), in: Circle())
        }
    }

    private func title(for status: ExternalImportFeedbackStore.Status) -> String {
        switch status {
        case .importing: return "正在自动识别并导入"
        case .succeeded(let category, _): return "已识别 · \(category.badgeTitle)"
        case .failed: return "文件导入失败"
        }
    }

    private func subtitle(for status: ExternalImportFeedbackStore.Status) -> String {
        switch status {
        case .importing(let fileName): return fileName
        case .succeeded(_, let message): return message
        case .failed(let message): return message
        }
    }
}

/// Pass-through scene-level window so external import banners stay visible above sheets & fullScreenCovers.
private final class PassthroughImportBannerWindow: UIWindow {
    var allowsTopBannerHit = false

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard allowsTopBannerHit, point.y <= safeAreaInsets.top + 124 else { return nil }
        let hit = super.hitTest(point, with: event)
        if hit === self || hit === rootViewController?.view { return nil }
        return hit
    }
}

@MainActor
final class ExternalImportBannerWindowController {
    private weak var sourceWindow: UIWindow?
    private var bannerWindow: PassthroughImportBannerWindow?
    private var isVisible = false
    private var currentContent = AnyView(EmptyView())

    func attach(to window: UIWindow?) {
        guard let window, sourceWindow !== window else { return }
        hide()
        sourceWindow = window
        refresh()
    }

    func update(visible: Bool, content: AnyView) {
        isVisible = visible
        currentContent = content
        refresh()
    }

    private func refresh() {
        guard isVisible else { hide(); return }
        guard let sourceWindow, let scene = sourceWindow.windowScene else { return }
        if let win = bannerWindow, let host = win.rootViewController as? UIHostingController<AnyView> {
            host.rootView = currentContent
            win.allowsTopBannerHit = true
            win.isHidden = false
            return
        }
        let host = UIHostingController(rootView: currentContent)
        host.view.backgroundColor = .clear
        let win = PassthroughImportBannerWindow(windowScene: scene)
        win.frame = sourceWindow.frame
        win.backgroundColor = .clear
        win.windowLevel = .statusBar + 1
        win.allowsTopBannerHit = true
        win.rootViewController = host
        win.isHidden = false
        bannerWindow = win
    }

    func hide() {
        guard let win = bannerWindow else { return }
        win.allowsTopBannerHit = false
        win.isHidden = true
        win.rootViewController = nil
        bannerWindow = nil
    }
}

private final class ImportBannerWindowProbe: UIView {
    var didAttach: ((UIWindow?) -> Void)?
    override func didMoveToWindow() {
        super.didMoveToWindow()
        didAttach?(window)
    }
}

struct ExternalImportBannerWindowBridge: UIViewRepresentable {
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPrivacyLocked) private var appPrivacyLocked
    let status: ExternalImportFeedbackStore.Status?

    func makeCoordinator() -> ExternalImportBannerWindowController {
        ExternalImportBannerWindowController()
    }

    func makeUIView(context: Context) -> UIView {
        let probe = ImportBannerWindowProbe()
        probe.isUserInteractionEnabled = false
        let coordinator = context.coordinator
        probe.didAttach = { [weak coordinator] window in
            coordinator?.attach(to: window)
        }
        return probe
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        let visible = !appPrivacyLocked && status != nil
        let overlay = AnyView(
            VStack(spacing: 0) {
                ExternalImportBannerView()
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .environment(themeManager)
            .environment(\.colorScheme, colorScheme)
            .environment(\.appPrivacyLocked, appPrivacyLocked)
        )
        context.coordinator.update(visible: visible, content: overlay)
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: ExternalImportBannerWindowController) {
        coordinator.hide()
    }
}

/// Result of off-main-thread staging & parsing for an externally opened file or ZIP archive.
struct PreparedExternalImport: Sendable {
    let originalFileName: String
    let resolvedExtension: String
    let book: ImportedLocalBook?
    let stagedFileURL: URL?
    let cleanupDirectory: URL?
    let zipIsThemeBundle: Bool
    let zipIsThemeCollection: Bool
    let zipExtractedBooks: [(book: ImportedLocalBook, fileName: String)]
    let zipExtractedAuxiliaryFiles: [URL]

    func cleanup() {
        if let cleanupDirectory {
            try? FileManager.default.removeItem(at: cleanupDirectory)
        }
    }
}

enum AppFileImport {
    private static let zipAuxiliaryExtensions: Set<String> = [
        "qtheme", "qthemeset", "red", "qitheme", "qipreset", "styles", "css", "svg",
        "json", "guanyesplash", "guanyeloader", "guanyewidget", "guanyedetail", "guanyebackup", "ttf", "otf", "ttc"
    ]
    private static let zipDocumentBookExtensions: Set<String> = [
        "txt", "epub", "pdf", "cbz"
    ]
    private static let knownExtensions: Set<String> =
        zipAuxiliaryExtensions
            .union(zipDocumentBookExtensions)
            .union(LocalAudioProvider.supportedExtensions)
            .union(["zip"])

    /// Only parsing/copying happens before the lock gate; model and UI commits happen afterwards.
    /// Always stages external/iCloud URLs via `NSFileCoordinator` first so FileProvider URLs never fail.
    static func prepare(_ url: URL) async throws -> ImportedLocalBook? {
        let ext = url.pathExtension.lowercased()
        let isAudio = LocalAudioProvider.supportedExtensions.contains(ext)
        guard isAudio || ext == "epub" || ext == "txt" || ext == "pdf" || ext == "cbz" else { return nil }

        let (stagedURL, cleanupDir) = try await Task.detached(priority: .userInitiated) {
            try SystemFilePicker.stageReadableCopy(from: url)
        }.value
        defer { try? FileManager.default.removeItem(at: cleanupDir) }

        if isAudio {
            return try await LocalAudioProvider().importAudioFiles(from: [stagedURL])
        }
        return try await Task.detached(priority: .userInitiated) {
            try parseBookFile(at: stagedURL, ext: ext)
        }.value
    }

    /// Scans `Documents/Inbox` for any files or folders iOS copied into the app sandbox via Share / "Copy to 观页"
    /// that might still be awaiting import after a cold start, warm share, or interrupted launch.
    static func pendingInboxFileURLs(fileManager: FileManager = .default) -> [URL] {
        guard let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else { return [] }
        let inbox = docs.appendingPathComponent("Inbox", isDirectory: true)
        guard let entries = try? fileManager.contentsOfDirectory(
            at: inbox,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return entries
            .filter {
                let rv = try? $0.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey])
                return rv?.isRegularFile == true || rv?.isDirectory == true
            }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Full off-main-thread preparation for external share / Open-in / ZIP imports.
    /// Stages the incoming file via `NSFileCoordinator`, inspects content & magic bytes to distinguish
    /// books, comics, audio, book sources, themes, widgets, splash/loader packages, rules, and fonts.
    static func prepareExternal(_ url: URL) async throws -> PreparedExternalImport {
        let originalFileName = url.lastPathComponent
        let (stagedURL, cleanupDir) = try await Task.detached(priority: .userInitiated) {
            try SystemFilePicker.stageReadableCopy(from: url)
        }.value

        do {
            // Support importing an entire folder dropped/opened from iOS Files
            let isDir = (try? stagedURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            if isDir {
                return try await prepareDirectoryImport(
                    at: stagedURL,
                    cleanupDir: cleanupDir,
                    originalFileName: originalFileName
                )
            }

            var ext = resolveEffectiveExtension(for: stagedURL, fallbackName: originalFileName)

            // Many Chinese book sources / AI theme configs / replace rules / httpTTS files are shared as `.txt`.
            // Sniff structured JSON payloads first so they are auto-routed instead of imported as novels.
            if ext == "txt" {
                let isStructuredJSON = await Task.detached(priority: .userInitiated) {
                    sniffTextFileAsStructuredJSON(at: stagedURL, fileName: originalFileName)
                }.value
                if isStructuredJSON {
                    ext = "json"
                }
            }

            if LocalAudioProvider.supportedExtensions.contains(ext) {
                let imported = try await LocalAudioProvider().importAudioFiles(from: [stagedURL])
                try? FileManager.default.removeItem(at: cleanupDir)
                return PreparedExternalImport(
                    originalFileName: originalFileName,
                    resolvedExtension: ext,
                    book: imported,
                    stagedFileURL: nil,
                    cleanupDirectory: nil,
                    zipIsThemeBundle: false,
                    zipIsThemeCollection: false,
                    zipExtractedBooks: [],
                    zipExtractedAuxiliaryFiles: []
                )
            }

            if zipDocumentBookExtensions.contains(ext) {
                let imported = try await Task.detached(priority: .userInitiated) {
                    try parseBookFile(at: stagedURL, ext: ext)
                }.value
                try? FileManager.default.removeItem(at: cleanupDir)
                return PreparedExternalImport(
                    originalFileName: originalFileName,
                    resolvedExtension: ext,
                    book: imported,
                    stagedFileURL: nil,
                    cleanupDirectory: nil,
                    zipIsThemeBundle: false,
                    zipIsThemeCollection: false,
                    zipExtractedBooks: [],
                    zipExtractedAuxiliaryFiles: []
                )
            }

            if ext == "zip" {
                return try await prepareZIPArchive(
                    at: stagedURL,
                    cleanupDir: cleanupDir,
                    originalFileName: originalFileName
                )
            }

            return PreparedExternalImport(
                originalFileName: originalFileName,
                resolvedExtension: ext,
                book: nil,
                stagedFileURL: stagedURL,
                cleanupDirectory: cleanupDir,
                zipIsThemeBundle: false,
                zipIsThemeCollection: false,
                zipExtractedBooks: [],
                zipExtractedAuxiliaryFiles: []
            )
        } catch {
            try? FileManager.default.removeItem(at: cleanupDir)
            throw error
        }
    }

    /// Prepares a `.zip` archive: detects `.qtheme` (`theme.json`), `.qthemeset` (`themes.json`),
    /// Leaflow `.qitheme`/`.qipreset` (`manifest.json`), `.epub`, mixed payloads, or `.cbz` comics.
    static func prepareZIPArchive(
        at stagedZIPURL: URL,
        cleanupDir: URL,
        originalFileName: String
    ) async throws -> PreparedExternalImport {
        let inspection = try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let extractDir = cleanupDir.appendingPathComponent("zip_extract", isDirectory: true)
            let archive = try Archive(url: stagedZIPURL, accessMode: .read)
            try LocalArchiveSafety.preflight(archive, destination: extractDir)

            var hasThemeManifest = false
            var hasThemeCollectionManifest = false
            var hasLeaflowManifest = false
            var isEPUBArchive = false
            var hasImportablePayloads = false
            var hasImages = false

            for entry in archive where entry.type != .directory {
                let path = entry.path
                let baseName = (path as NSString).lastPathComponent
                if path.contains("__MACOSX") || baseName.hasPrefix(".") { continue }

                let normalizedPath = path.lowercased()
                let lowerBase = baseName.lowercased()
                if normalizedPath == "meta-inf/container.xml" || normalizedPath == "mimetype" {
                    isEPUBArchive = true
                }
                if lowerBase == "theme.json" {
                    hasThemeManifest = true
                    break
                }
                if lowerBase == "themes.json" {
                    hasThemeCollectionManifest = true
                }
                if lowerBase == "manifest.json" {
                    hasLeaflowManifest = true
                }
                let ext = (baseName as NSString).pathExtension.lowercased()
                if zipDocumentBookExtensions.contains(ext)
                    || zipAuxiliaryExtensions.contains(ext)
                    || LocalAudioProvider.supportedExtensions.contains(ext) {
                    hasImportablePayloads = true
                } else if LocalCBZProvider.supportedExtensions.contains(ext) {
                    hasImages = true
                }
            }

            if hasThemeManifest {
                return (
                    isThemeBundle: true,
                    isThemeCollection: false,
                    comicBook: nil as ImportedLocalBook?,
                    extractedBooks: [] as [(book: ImportedLocalBook, fileName: String)],
                    audioURLs: [] as [URL],
                    auxiliaryURLs: [] as [URL]
                )
            }

            if hasThemeCollectionManifest {
                return (
                    isThemeBundle: false,
                    isThemeCollection: true,
                    comicBook: nil as ImportedLocalBook?,
                    extractedBooks: [] as [(book: ImportedLocalBook, fileName: String)],
                    audioURLs: [] as [URL],
                    auxiliaryURLs: [] as [URL]
                )
            }

            if isEPUBArchive {
                let epubBook = try LocalEPUBProvider().importFile(from: stagedZIPURL)
                return (
                    isThemeBundle: false,
                    isThemeCollection: false,
                    comicBook: epubBook as ImportedLocalBook?,
                    extractedBooks: [] as [(book: ImportedLocalBook, fileName: String)],
                    audioURLs: [] as [URL],
                    auxiliaryURLs: [] as [URL]
                )
            }

            if hasLeaflowManifest && looksLikeLeaflowArchive(archive) {
                return (
                    isThemeBundle: true,
                    isThemeCollection: false,
                    comicBook: nil as ImportedLocalBook?,
                    extractedBooks: [] as [(book: ImportedLocalBook, fileName: String)],
                    audioURLs: [] as [URL],
                    auxiliaryURLs: [] as [URL]
                )
            }

            if hasImportablePayloads {
                try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
                try LocalArchiveSafety.extract(archive, to: extractDir)

                let discoveredFiles = collectRegularFiles(in: extractDir)

                var extractedBooks: [(book: ImportedLocalBook, fileName: String)] = []
                var audioURLs: [URL] = []
                var auxiliaryURLs: [URL] = []

                for fileURL in discoveredFiles {
                    let ext = fileURL.pathExtension.lowercased()
                    if ext == "txt" && sniffTextFileAsStructuredJSON(at: fileURL, fileName: fileURL.lastPathComponent) {
                        auxiliaryURLs.append(fileURL)
                    } else if zipDocumentBookExtensions.contains(ext) {
                        if let imported = try? parseBookFile(at: fileURL, ext: ext) {
                            extractedBooks.append((imported, fileURL.lastPathComponent))
                        }
                    } else if LocalAudioProvider.supportedExtensions.contains(ext) {
                        audioURLs.append(fileURL)
                    } else if zipAuxiliaryExtensions.contains(ext) {
                        auxiliaryURLs.append(fileURL)
                    }
                }

                return (
                    isThemeBundle: false,
                    isThemeCollection: false,
                    comicBook: nil as ImportedLocalBook?,
                    extractedBooks: extractedBooks,
                    audioURLs: audioURLs,
                    auxiliaryURLs: auxiliaryURLs
                )
            }

            if hasImages {
                let comic = try LocalCBZProvider().importFile(from: stagedZIPURL)
                return (
                    isThemeBundle: false,
                    isThemeCollection: false,
                    comicBook: comic as ImportedLocalBook?,
                    extractedBooks: [] as [(book: ImportedLocalBook, fileName: String)],
                    audioURLs: [] as [URL],
                    auxiliaryURLs: [] as [URL]
                )
            }

            throw BookProviderError.parseError("ZIP 压缩包内未找到可导入的书籍、书源、主题、动效、字体或漫画图片")
        }.value

        if inspection.isThemeBundle || inspection.isThemeCollection {
            return PreparedExternalImport(
                originalFileName: originalFileName,
                resolvedExtension: "zip",
                book: nil,
                stagedFileURL: stagedZIPURL,
                cleanupDirectory: cleanupDir,
                zipIsThemeBundle: inspection.isThemeBundle,
                zipIsThemeCollection: inspection.isThemeCollection,
                zipExtractedBooks: [],
                zipExtractedAuxiliaryFiles: []
            )
        }

        if let comic = inspection.comicBook {
            try? FileManager.default.removeItem(at: cleanupDir)
            return PreparedExternalImport(
                originalFileName: originalFileName,
                resolvedExtension: "zip",
                book: comic,
                stagedFileURL: nil,
                cleanupDirectory: nil,
                zipIsThemeBundle: false,
                zipIsThemeCollection: false,
                zipExtractedBooks: [],
                zipExtractedAuxiliaryFiles: []
            )
        }

        var allBooks = inspection.extractedBooks
        var preparedSucceeded = false
        defer {
            if !preparedSucceeded {
                for item in allBooks {
                    LocalFileStorage.deleteBookFiles(for: item.book.bookID)
                }
            }
        }
        if !inspection.audioURLs.isEmpty {
            let audioBook = try await LocalAudioProvider().importAudioFiles(from: inspection.audioURLs)
            allBooks.append((audioBook, originalFileName))
        }

        guard !allBooks.isEmpty || !inspection.auxiliaryURLs.isEmpty else {
            throw BookProviderError.parseError("ZIP 压缩包内未解析到有效可导入文件")
        }

        let keepCleanup = !inspection.auxiliaryURLs.isEmpty
        if !keepCleanup {
            try? FileManager.default.removeItem(at: cleanupDir)
        }

        preparedSucceeded = true
        return PreparedExternalImport(
            originalFileName: originalFileName,
            resolvedExtension: "zip",
            book: nil,
            stagedFileURL: nil,
            cleanupDirectory: keepCleanup ? cleanupDir : nil,
            zipIsThemeBundle: false,
            zipIsThemeCollection: false,
            zipExtractedBooks: allBooks,
            zipExtractedAuxiliaryFiles: inspection.auxiliaryURLs
        )
    }

    /// Prepares an imported folder (e.g. a directory containing book sources, themes, books, or fonts).
    static func prepareDirectoryImport(
        at directoryURL: URL,
        cleanupDir: URL,
        originalFileName: String
    ) async throws -> PreparedExternalImport {
        let scanned = await Task.detached(priority: .userInitiated) {
            let discoveredFiles = collectRegularFiles(in: directoryURL)
            var extractedBooks: [(book: ImportedLocalBook, fileName: String)] = []
            var audioURLs: [URL] = []
            var auxiliaryURLs: [URL] = []

            for fileURL in discoveredFiles {
                let ext = resolveEffectiveExtension(for: fileURL, fallbackName: fileURL.lastPathComponent)
                if ext == "txt" && sniffTextFileAsStructuredJSON(at: fileURL, fileName: fileURL.lastPathComponent) {
                    auxiliaryURLs.append(fileURL)
                } else if zipDocumentBookExtensions.contains(ext) {
                    if let imported = try? parseBookFile(at: fileURL, ext: ext) {
                        extractedBooks.append((imported, fileURL.lastPathComponent))
                    }
                } else if LocalAudioProvider.supportedExtensions.contains(ext) {
                    audioURLs.append(fileURL)
                } else if zipAuxiliaryExtensions.contains(ext) {
                    auxiliaryURLs.append(fileURL)
                }
            }
            return (extractedBooks: extractedBooks, audioURLs: audioURLs, auxiliaryURLs: auxiliaryURLs)
        }.value

        var allBooks = scanned.extractedBooks
        var preparedSucceeded = false
        defer {
            if !preparedSucceeded {
                for item in allBooks {
                    LocalFileStorage.deleteBookFiles(for: item.book.bookID)
                }
            }
        }
        if !scanned.audioURLs.isEmpty {
            let audioBook = try await LocalAudioProvider().importAudioFiles(from: scanned.audioURLs)
            allBooks.append((audioBook, originalFileName))
        }

        guard !allBooks.isEmpty || !scanned.auxiliaryURLs.isEmpty else {
            throw BookProviderError.parseError("文件夹内未找到可导入的书源、主题、书籍或资源文件")
        }

        let keepCleanup = !scanned.auxiliaryURLs.isEmpty
        if !keepCleanup {
            try? FileManager.default.removeItem(at: cleanupDir)
        }

        preparedSucceeded = true
        return PreparedExternalImport(
            originalFileName: originalFileName,
            resolvedExtension: "folder",
            book: nil,
            stagedFileURL: nil,
            cleanupDirectory: keepCleanup ? cleanupDir : nil,
            zipIsThemeBundle: false,
            zipIsThemeCollection: false,
            zipExtractedBooks: allBooks,
            zipExtractedAuxiliaryFiles: scanned.auxiliaryURLs
        )
    }

    /// Strips UTF-8 BOM, converts UTF-16/GB18030 text to UTF-8, and unwraps Markdown JSON code fences
    /// so external `.json` / `.txt` files exported from Android/Windows/AI decode cleanly.
    nonisolated static func normalizedJSONData(from rawData: Data) -> Data {
        var data = rawData
        if data.count >= 3 && data[0] == 0xEF && data[1] == 0xBB && data[2] == 0xBF {
            data = data.dropFirst(3)
        }
        if (try? JSONSerialization.jsonObject(with: data)) != nil {
            return data
        }

        let text: String? = {
            if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
            if let utf16 = String(data: data, encoding: .utf16) { return utf16 }
            let gbEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
            if let gbk = String(data: data, encoding: String.Encoding(rawValue: gbEnc)) { return gbk }
            return nil
        }()

        guard let rawText = text?.trimmingCharacters(in: .whitespacesAndNewlines), !rawText.isEmpty else {
            return data
        }
        if let utf8 = rawText.data(using: .utf8), (try? JSONSerialization.jsonObject(with: utf8)) != nil {
            return utf8
        }
        if let extracted = ThemeManager.extractJSONObjectString(from: rawText),
           let extractedData = extracted.data(using: .utf8),
           (try? JSONSerialization.jsonObject(with: extractedData)) != nil {
            return extractedData
        }
        if let start = rawText.firstIndex(of: "["), let end = rawText.lastIndex(of: "]"), start < end {
            let slice = String(rawText[start...end])
            if let sliceData = slice.data(using: .utf8), (try? JSONSerialization.jsonObject(with: sliceData)) != nil {
                return sliceData
            }
        }
        return data
    }

    /// Unified JSON dispatcher returning a human-readable summary string (used by Wi-Fi transfer).
    @MainActor
    static func commitJSONData(
        _ rawData: Data,
        fileName: String,
        themeManager: ThemeManager,
        settings: ReaderSettingsStore,
        modelContext: ModelContext
    ) throws -> String {
        try commitJSONDataClassified(
            rawData,
            fileName: fileName,
            themeManager: themeManager,
            settings: settings,
            modelContext: modelContext
        ).message
    }

    /// Unified JSON dispatcher with category classification:
    /// detects Themes, Splash/Loader/Widget packages, Book Source 3.0, Legado httpTTS voice configs,
    /// Replace Rules, and `.styles` JSON bundles without silent failures.
    @MainActor
    static func commitJSONDataClassified(
        _ rawData: Data,
        fileName: String,
        themeManager: ThemeManager,
        settings: ReaderSettingsStore,
        modelContext: ModelContext,
        ttsConfig: TTSEngineConfigStore? = nil
    ) throws -> (category: ExternalImportCategory, message: String) {
        let data = normalizedJSONData(from: rawData)
        let lowerName = fileName.lowercased()

        // 1. Explicit or structural Theme JSON detection
        let parsedAny = try? JSONSerialization.jsonObject(with: data)
        let parsedObj = parsedAny as? [String: Any]
        let looksLikeTheme = lowerName.contains(".qtheme")
            || (parsedObj != nil && (parsedObj?["chrome"] != nil || parsedObj?["readerPaper"] != nil || parsedObj?["baseSkin"] != nil || parsedObj?["surfaceTokens"] != nil))
        if looksLikeTheme {
            let pack = try themeManager.importPackJSON(data)
            settings.appSkin = pack.baseSkin
            if let preset = pack.typographyPreset {
                settings.applyTypographyPreset(preset)
            }
            return (.theme, "已导入并启用主题「\(pack.name)」")
        }

        // 2. Custom package JSON (.guanyesplash / .guanyeloader / .guanyewidget)
        if let customPkgMsg = WiFiTransferView.tryImportCustomPackageJSON(data, fileName: fileName) {
            let category: ExternalImportCategory =
                customPkgMsg.contains("小组件") ? .widget
                : customPkgMsg.contains("启动动画") ? .launchAnimation
                : .loadingAnimation
            return (category, customPkgMsg)
        }

        // 2.5 Book Detail Template JSON (.guanyedetail.json or pasted/shared template bundle)
        if BookDetailTemplateImportParser.looksLikeBookDetailTemplateJSON(parsedAny),
           let imported = try? BookDetailTemplateStore.shared.importTemplates(
               from: data,
               defaultName: URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
           ),
           !imported.isEmpty {
            let msg = imported.count == 1
                ? "已导入书籍详情页模板「\(imported[0].name)」至模板库"
                : "已导入 \(imported.count) 套书籍详情页模板至模板库"
            return (.styleAsset, msg)
        }

        // 2.6 Standalone Monthly Report Template JSON (.guanyereport.json)
        if MonthlyReportTemplateImportParser.looksLikeMonthlyReportTemplateJSON(parsedAny),
           let imported = try? MonthlyReportTemplateStore.shared.importTemplates(
               from: data,
               defaultName: URL(fileURLWithPath: fileName).deletingPathExtension().deletingPathExtension().lastPathComponent,
               selectFirst: true
           ),
           !imported.isEmpty {
            let msg = imported.count == 1
                ? "已导入并启用月报模板「\(imported[0].name)」"
                : "已导入 \(imported.count) 套自定义月报模板"
            return (.styleAsset, msg)
        }

        // 3. Book Source 3.0 (single object or array)
        if let sources = try? LegadoBookSource.decodeSources(from: data), !sources.isEmpty {
            let msg = try WiFiTransferView.importBookSources(sources, into: modelContext)
            return (.bookSource, msg)
        }

        // 4. Legado httpTTS (custom audiobook/TTS voice endpoints)
        if looksLikeLegadoHttpTTSJSON(parsedAny),
           let rawJSON = String(data: data, encoding: .utf8) {
            let voiceStore = ttsConfig ?? TTSEngineConfigStore()
            let importedVoices = voiceStore.importLegadoHttpTTSProfiles(rawJSON)
            if !importedVoices.isEmpty {
                let firstName = importedVoices[0].name
                let msg = importedVoices.count == 1
                    ? "已导入自定义听书语音「\(firstName)」"
                    : "已导入 \(importedVoices.count) 条自定义听书语音接口"
                return (.ttsVoice, msg)
            }
        }

        // 5. Replace Rules
        if let rules = try? ReplaceRuleEngine.decodeLegadoRules(from: data), !rules.isEmpty {
            let msg = try ReplaceRuleImporter.importRules(rules, into: modelContext).message
            return (.replaceRule, msg)
        }

        // 6. External `.styles` JSON bundle
        if let entries = try? ExternalStylesImporter.parse(data: data, defaultName: URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent),
           !entries.isEmpty {
            let baseName = URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
            var savedCount = 0
            for entry in entries {
                if (try? themeManager.assetStore.saveLibraryCSS(
                    name: entry.name,
                    rawCSS: entry.css,
                    scope: entry.scope,
                    groupName: entries.count > 1 ? baseName : nil
                )) != nil {
                    savedCount += 1
                }
            }
            if savedCount > 0 {
                return (.styleAsset, "已导入样式预设（共 \(savedCount) 条至主题素材库）")
            }
        }

        // 7. Fallback ThemePack (e.g. minimal theme JSON)
        if let pack = try? themeManager.importPackJSON(data) {
            settings.appSkin = pack.baseSkin
            if let preset = pack.typographyPreset {
                settings.applyTypographyPreset(preset)
            }
            return (.theme, "已导入并启用主题「\(pack.name)」")
        }

        throw BookProviderError.parseError("无法识别 JSON 文件格式（支持书源 3.0、主题配置、听书语音接口、替换规则、样式预设、动效与手帐组件）")
    }

    /// Commits a single auxiliary file (`.qtheme`, `.json`, `.guanyesplash`, `.guanyeloader`, `.guanyewidget`, `.styles`, `.css`, `.svg`, font).
    @MainActor
    static func commitAuxiliaryFile(
        at localURL: URL,
        displayFileName: String,
        themeManager: ThemeManager,
        settings: ReaderSettingsStore,
        modelContext: ModelContext,
        ttsConfig: TTSEngineConfigStore? = nil
    ) throws -> (category: ExternalImportCategory, message: String) {
        var ext = resolveEffectiveExtension(for: localURL, fallbackName: displayFileName)
        if ext == "txt" && sniffTextFileAsStructuredJSON(at: localURL, fileName: displayFileName) {
            ext = "json"
        }
        switch ext {
        case "json":
            let data = try Data(contentsOf: localURL)
            return try commitJSONDataClassified(
                data,
                fileName: displayFileName,
                themeManager: themeManager,
                settings: settings,
                modelContext: modelContext,
                ttsConfig: ttsConfig
            )

        case "qtheme", "red", "qitheme", "qipreset":
            let result = try themeManager.importPackArchiveBundle(from: localURL)
            if !result.importedFontNames.isEmpty {
                settings.refreshImportedFonts()
            }
            settings.appSkin = result.pack.baseSkin
            if let preset = result.pack.typographyPreset {
                settings.applyTypographyPreset(preset)
            }
            if let extras = result.extrasSummaryText {
                return (.theme, "已导入完整主题包「\(result.pack.name)」（含 \(extras)）")
            }
            return (.theme, "已导入并启用主题包「\(result.pack.name)」")

        case "qthemeset":
            let importedPacks = try ThemeCollectionArchiveService.importCollection(from: localURL, assetStore: themeManager.assetStore)
            var added = 0
            for pack in importedPacks.reversed() {
                if themeManager.updatePack(pack, pruneOrphans: false) {
                    added += 1
                }
            }
            if let first = importedPacks.first {
                themeManager.selectPack(first.id)
                settings.appSkin = first.baseSkin
            }
            let msg = added > 0 ? "已导入主题合集包（共 \(added) 套主题）" : "合集包内未发现可导入的主题"
            return (.theme, msg)

        case "styles", "css":
            let saved = try ExternalStylesImporter.importIntoLibrary(from: localURL, assetStore: themeManager.assetStore)
            return (.styleAsset, "已导入样式预设（共 \(saved.count) 条至主题素材库）")

        case "svg":
            let rawSVG = try String(contentsOf: localURL, encoding: .utf8)
            let name = URL(fileURLWithPath: displayFileName).deletingPathExtension().lastPathComponent
            let saved = try themeManager.assetStore.saveLibrarySVG(name: name, rawSVG: rawSVG)
            return (.styleAsset, "已导入矢量素材「\(saved.name)」至主题素材库")

        case "guanyesplash":
            let item = try LaunchAnimationStore.shared.importFile(from: localURL)
            LaunchAnimationStore.shared.activeAnimationID = item.id
            LaunchAnimationStore.shared.isEnabled = true
            return (.launchAnimation, "已导入并启用启动动画「\(item.name)」")

        case "guanyeloader":
            let item = try LoadingAnimationStore.shared.importFile(from: localURL)
            LoadingAnimationStore.shared.activeAnimationID = item.id
            return (.loadingAnimation, "已导入并启用加载动画「\(item.name)」")

        case "guanyewidget":
            let data = try Data(contentsOf: localURL)
            let widget = try JournalWidgetStore.shared.importWidget(from: data, addToBoard: true)
            return (.widget, "已导入手帐小组件「\(widget.name)」")

        case "guanyedetail":
            let data = try Data(contentsOf: localURL)
            let fallbackName = URL(fileURLWithPath: displayFileName)
                .deletingPathExtension()
                .deletingPathExtension()
                .lastPathComponent
            let imported = try BookDetailTemplateStore.shared.importTemplates(
                from: data,
                defaultName: fallbackName.isEmpty ? "导入的详情页" : fallbackName
            )
            let msg = imported.count == 1
                ? "已导入书籍详情页模板「\(imported[0].name)」至模板库"
                : "已导入 \(imported.count) 套书籍详情页模板至模板库"
            return (.styleAsset, msg)

        case "guanyereport":
            let data = try Data(contentsOf: localURL)
            let fallbackName = URL(fileURLWithPath: displayFileName)
                .deletingPathExtension()
                .deletingPathExtension()
                .lastPathComponent
            let imported = try MonthlyReportTemplateStore.shared.importTemplates(
                from: data,
                defaultName: fallbackName.isEmpty ? "导入的月报模板" : fallbackName,
                selectFirst: true
            )
            let msg = imported.count == 1
                ? "已导入并启用月报模板「\(imported[0].name)」"
                : "已导入 \(imported.count) 套自定义月报模板"
            return (.styleAsset, msg)

        case "guanyebackup":
            let savedURL = try LocalBackupSnapshotService.shared.importExternalBackupFile(from: localURL)
            return (.backup, "已收录时光机快照「\(savedURL.lastPathComponent)」，请前往 设置 → 本地时光机快照 预览差异并确认恢复")

        case "ttf", "otf", "ttc":
            let font = try CustomFontManager.importFont(from: localURL)
            settings.refreshImportedFonts()
            settings.customFontPostScriptName = font.postScriptName
            return (.font, "已导入并启用字体「\(font.displayName)」")

        default:
            throw BookProviderError.parseError("暂不支持导入 .\(ext.isEmpty ? "未知" : ext) 文件")
        }
    }

    @MainActor
    static func commitPreparedExternal(
        _ prepared: PreparedExternalImport,
        originalURL: URL,
        themeManager: ThemeManager,
        settings: ReaderSettingsStore,
        modelContext: ModelContext,
        ttsConfig: TTSEngineConfigStore? = nil
    ) throws -> ExternalImportOutcome {
        defer {
            prepared.cleanup()
            cleanupInboxFileIfNeeded(originalURL)
        }

        if let book = prepared.book {
            try commitBook(book, originalURL: originalURL, modelContext: modelContext, fileName: prepared.originalFileName)
            let category: ExternalImportCategory = switch book.sourceType {
            case .localAudio: .audiobook
            case .localCBZ: .manga
            default: .book
            }
            return ExternalImportOutcome(category: category, message: "已导入《\(book.title)》至书架", importedBooksCount: 1)
        }

        if prepared.zipIsThemeCollection, let stagedURL = prepared.stagedFileURL {
            let importedPacks = try ThemeCollectionArchiveService.importCollection(from: stagedURL, assetStore: themeManager.assetStore)
            var added = 0
            for pack in importedPacks.reversed() {
                if themeManager.updatePack(pack, pruneOrphans: false) {
                    added += 1
                }
            }
            if let first = importedPacks.first {
                themeManager.selectPack(first.id)
                settings.appSkin = first.baseSkin
            }
            let msg = added > 0 ? "已导入主题合集包（共 \(added) 套主题）" : "合集包内未发现可导入的主题"
            return ExternalImportOutcome(category: .theme, message: msg, importedBooksCount: 0)
        }

        if prepared.zipIsThemeBundle, let stagedURL = prepared.stagedFileURL {
            let result = try themeManager.importPackArchiveBundle(from: stagedURL)
            if !result.importedFontNames.isEmpty {
                settings.refreshImportedFonts()
            }
            settings.appSkin = result.pack.baseSkin
            if let preset = result.pack.typographyPreset {
                settings.applyTypographyPreset(preset)
            }
            if let extras = result.extrasSummaryText {
                return ExternalImportOutcome(category: .theme, message: "已导入完整主题包「\(result.pack.name)」（含 \(extras)）", importedBooksCount: 0)
            }
            return ExternalImportOutcome(category: .theme, message: "已导入并启用主题包「\(result.pack.name)」", importedBooksCount: 0)
        }

        if !prepared.zipExtractedBooks.isEmpty || !prepared.zipExtractedAuxiliaryFiles.isEmpty {
            var bookCount = 0
            do {
                for item in prepared.zipExtractedBooks {
                    try commitBook(item.book, originalURL: originalURL, modelContext: modelContext, fileName: item.fileName)
                    bookCount += 1
                }
            } catch {
                for idx in bookCount..<prepared.zipExtractedBooks.count {
                    LocalFileStorage.deleteBookFiles(for: prepared.zipExtractedBooks[idx].book.bookID)
                }
                throw error
            }

            var auxResults: [(category: ExternalImportCategory, message: String)] = []
            for auxURL in prepared.zipExtractedAuxiliaryFiles {
                if let res = try? commitAuxiliaryFile(
                    at: auxURL,
                    displayFileName: auxURL.lastPathComponent,
                    themeManager: themeManager,
                    settings: settings,
                    modelContext: modelContext,
                    ttsConfig: ttsConfig
                ) {
                    auxResults.append(res)
                }
            }

            if bookCount == 0 && auxResults.isEmpty {
                throw BookProviderError.parseError("ZIP 压缩包内文件无法识别或格式不受支持")
            }
            if bookCount == 0 && auxResults.count == 1 {
                return ExternalImportOutcome(category: auxResults[0].category, message: auxResults[0].message, importedBooksCount: 0)
            }
            var parts: [String] = []
            if bookCount > 0 { parts.append("\(bookCount) 本书") }
            if !auxResults.isEmpty { parts.append("\(auxResults.count) 项配置/资源") }
            let category: ExternalImportCategory = (bookCount > 0 && auxResults.isEmpty) ? .book : .mixed
            let sourceLabel = prepared.resolvedExtension == "folder" ? "文件夹" : "ZIP"
            return ExternalImportOutcome(category: category, message: "已从\(sourceLabel)导入 \(parts.joined(separator: "、"))", importedBooksCount: bookCount)
        }

        if let stagedURL = prepared.stagedFileURL {
            let result = try commitAuxiliaryFile(
                at: stagedURL,
                displayFileName: prepared.originalFileName,
                themeManager: themeManager,
                settings: settings,
                modelContext: modelContext,
                ttsConfig: ttsConfig
            )
            return ExternalImportOutcome(category: result.category, message: result.message, importedBooksCount: 0)
        }

        let ext = prepared.resolvedExtension
        throw BookProviderError.parseError("暂不支持导入 .\(ext.isEmpty ? "未知" : ext) 文件")
    }

    @MainActor
    static func commitBook(_ imported: ImportedLocalBook, originalURL: URL, modelContext: ModelContext, fileName: String? = nil) throws {
        let book = Book(
            id: imported.bookID, title: imported.title, author: imported.author, intro: imported.intro,
            sourceType: imported.sourceType, sourceIdentifier: imported.bookID.uuidString,
            bookURL: fileName ?? originalURL.lastPathComponent, coverLocalPath: imported.coverLocalPath,
            totalChapters: imported.chapters.count
        )
        modelContext.insert(book)
        for meta in imported.chapters {
            modelContext.insert(Chapter(index: meta.index, title: meta.title, url: meta.url,
                byteOffset: meta.byteOffset, byteLength: meta.byteLength, book: book))
        }
        do {
            try modelContext.save()
        } catch {
            modelContext.delete(book)
            LocalFileStorage.deleteBookFiles(for: imported.bookID)
            throw error
        }
    }

    /// Removes temporary copies iOS places in `Documents/Inbox` after external import completes.
    nonisolated static func cleanupInboxFileIfNeeded(_ url: URL) {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let inboxPath = docs.appendingPathComponent("Inbox", isDirectory: true).resolvingSymlinksInPath().path
        let targetPath = url.resolvingSymlinksInPath().path
        if targetPath.hasPrefix(inboxPath + "/") {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - Helpers & Content Sniffing

    /// Returns true when a `.txt` file actually carries structured JSON (book sources, theme config,
    /// Legado httpTTS voices, replace rules, splash/loader/widget package, or `.styles` JSON)
    /// rather than novel prose.
    private nonisolated static func sniffTextFileAsStructuredJSON(at localURL: URL, fileName: String) -> Bool {
        let fileSize = (try? localURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard fileSize > 2, fileSize <= 20 * 1024 * 1024 else { return false }

        // Fast header pre-check before reading full file into memory
        guard let handle = try? FileHandle(forReadingFrom: localURL) else { return false }
        let head = (try? handle.read(upToCount: 4096)) ?? Data()
        try? handle.close()
        guard !head.isEmpty else { return false }

        let strippedHead: Data = (head.count >= 3 && head[0] == 0xEF && head[1] == 0xBB && head[2] == 0xBF)
            ? head.dropFirst(3)
            : head
        let headText: String? = String(data: strippedHead, encoding: .utf8)
            ?? String(data: strippedHead, encoding: .utf16)
            ?? {
                let gbEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
                return String(data: strippedHead, encoding: String.Encoding(rawValue: gbEnc))
            }()
        guard let trimmedHead = headText?.trimmingCharacters(in: .whitespacesAndNewlines),
              trimmedHead.hasPrefix("{") || trimmedHead.hasPrefix("[") || trimmedHead.hasPrefix("```") else {
            return false
        }

        guard let fullData = try? Data(contentsOf: localURL) else { return false }
        let normalized = normalizedJSONData(from: fullData)
        guard let parsed = try? JSONSerialization.jsonObject(with: normalized) else { return false }

        // Confirm it matches one of our concrete structured JSON domains (never hijack random JSON novels)
        if let obj = parsed as? [String: Any] {
            if obj["chrome"] != nil || obj["readerPaper"] != nil || obj["baseSkin"] != nil || obj["surfaceTokens"] != nil {
                return true
            }
            if obj["schemaVersion"] != nil && (obj["engine"] != nil || obj["kind"] != nil) {
                return true
            }
            if obj["bookSourceUrl"] != nil || obj["bookSourceName"] != nil {
                return true
            }
            if obj["pattern"] != nil && (obj["replacement"] != nil || obj["name"] != nil) {
                return true
            }
        }
        if let sources = try? LegadoBookSource.decodeSources(from: normalized), !sources.isEmpty {
            return true
        }
        if looksLikeLegadoHttpTTSJSON(parsed) {
            return true
        }
        if let rules = try? ReplaceRuleEngine.decodeLegadoRules(from: normalized), !rules.isEmpty {
            return true
        }
        if let entries = try? ExternalStylesImporter.parse(data: normalized, defaultName: fileName), !entries.isEmpty {
            return true
        }
        return false
    }

    private nonisolated static func looksLikeLegadoHttpTTSJSON(_ json: Any?) -> Bool {
        let items: [[String: Any]]
        if let arr = json as? [[String: Any]] {
            items = arr
        } else if let obj = json as? [String: Any] {
            items = [obj]
        } else {
            return false
        }
        guard !items.isEmpty else { return false }
        return items.contains { item in
            // Must not be a book source or theme
            guard item["bookSourceUrl"] == nil, item["chrome"] == nil else { return false }
            guard let url = item["url"] as? String, !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return false
            }
            let hasTTSHint = item["contentType"] != nil
                || item["concurrentRate"] != nil
                || item["enabledCookieJar"] != nil
                || url.contains("{{speakText}}")
                || url.contains("{{java.encodeURI(speakText")
                || (item["header"] != nil && item["name"] != nil)
            return hasTTSHint
        }
    }

    private nonisolated static func looksLikeLeaflowArchive(_ archive: Archive) -> Bool {
        for entry in archive where entry.type != .directory {
            let base = (entry.path as NSString).lastPathComponent.lowercased()
            guard base == "manifest.json" else { continue }
            var data = Data()
            _ = try? archive.extract(entry) { chunk in
                if data.count < 512 * 1024 { data.append(chunk) }
            }
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               obj["preset"] != nil || obj["theme"] != nil || obj["lightPalette"] != nil || obj["formatVersion"] != nil {
                return true
            }
        }
        return false
    }

    private nonisolated static func collectRegularFiles(in directory: URL) -> [URL] {
        let fm = FileManager.default
        var discovered: [URL] = []
        if let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let fileURL as URL in enumerator {
                if fileURL.path.contains("__MACOSX") { continue }
                let rv = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard rv?.isRegularFile == true, rv?.isSymbolicLink != true else { continue }
                discovered.append(fileURL)
            }
        }
        discovered.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        return discovered
    }

    private nonisolated static func parseBookFile(at localURL: URL, ext: String) throws -> ImportedLocalBook {
        switch ext {
        case "epub": return try LocalEPUBProvider().importFile(from: localURL)
        case "pdf": return try LocalPDFProvider().importFile(from: localURL)
        case "cbz": return try LocalCBZProvider().importFile(from: localURL)
        default: return try LocalTXTProvider().importFile(from: localURL)
        }
    }

    private nonisolated static func resolveEffectiveExtension(for localURL: URL, fallbackName: String) -> String {
        let candidateNames = [fallbackName, localURL.lastPathComponent]

        // 1. Compound / multi-segment extensions often created by iOS Share, WeChat, QQ, or Safari
        for rawName in candidateNames {
            let lower = rawName.lowercased()
            if lower.hasSuffix(".guanyewidget.json") { return "guanyewidget" }
            if lower.hasSuffix(".guanyesplash.json") { return "guanyesplash" }
            if lower.hasSuffix(".guanyeloader.json") { return "guanyeloader" }
            if lower.hasSuffix(".guanyedetail.json") { return "guanyedetail" }
            if lower.hasSuffix(".guanyebackup.zip") { return "guanyebackup" }
            if lower.hasSuffix(".qthemeset.zip") { return "qthemeset" }
            if lower.hasSuffix(".qtheme.zip") { return "qtheme" }
            if lower.hasSuffix(".qitheme.zip") { return "qitheme" }
            if lower.hasSuffix(".qipreset.zip") { return "qipreset" }
            if lower.hasSuffix(".json.txt") { return "json" }
            if lower.hasSuffix(".styles.txt") || lower.hasSuffix(".styles.json") { return "styles" }
        }

        // 2. Direct known extension on URL or fallback name
        let ext = localURL.pathExtension.lowercased()
        if knownExtensions.contains(ext) { return ext }
        let fallbackExt = URL(fileURLWithPath: fallbackName).pathExtension.lowercased()
        if knownExtensions.contains(fallbackExt) { return fallbackExt }

        // 3. Penultimate extension when download managers append `.1` / `.bin` / `.dat` / `.download`
        for rawName in candidateNames {
            let stripped = URL(fileURLWithPath: rawName).deletingPathExtension().pathExtension.lowercased()
            if knownExtensions.contains(stripped) { return stripped }
        }

        // 4. Content magic-byte sniffing when extension is missing or unrecognized
        if let handle = try? FileHandle(forReadingFrom: localURL) {
            defer { try? handle.close() }
            if let head = try? handle.read(upToCount: 256), !head.isEmpty {
                if head.count >= 4 && head[0] == 0x52 && head[1] == 0x45 && head[2] == 0x44 && head[3] == 0x04 {
                    return "red"
                }
                if head.count >= 5 && head[0] == 0x25 && head[1] == 0x50 && head[2] == 0x44 && head[3] == 0x46 && head[4] == 0x2D {
                    return "pdf"
                }
                if head.count >= 4 && head[0] == 0x50 && head[1] == 0x4B {
                    return "zip"
                }
                if head.count >= 4 {
                    if head[0] == 0x00 && head[1] == 0x01 && head[2] == 0x00 && head[3] == 0x00 { return "ttf" }
                    if head[0] == 0x4F && head[1] == 0x54 && head[2] == 0x54 && head[3] == 0x4F { return "otf" }
                    if head[0] == 0x74 && head[1] == 0x74 && head[2] == 0x63 && head[3] == 0x66 { return "ttc" }
                    if head[0] == 0x66 && head[1] == 0x4C && head[2] == 0x61 && head[3] == 0x43 { return "flac" }
                    if head[0] == 0x4F && head[1] == 0x67 && head[2] == 0x67 && head[3] == 0x53 { return "ogg" }
                }
                if head.count >= 12 && head[0] == 0x52 && head[1] == 0x49 && head[2] == 0x46 && head[3] == 0x46
                    && head[8] == 0x57 && head[9] == 0x41 && head[10] == 0x56 && head[11] == 0x45 {
                    return "wav"
                }
                if head.count >= 3 && head[0] == 0x49 && head[1] == 0x44 && head[2] == 0x33 {
                    return "mp3"
                }
                if head.count >= 12 && head[4] == 0x66 && head[5] == 0x74 && head[6] == 0x79 && head[7] == 0x70 {
                    let brand = String(bytes: head[8..<12], encoding: .ascii)?.uppercased() ?? ""
                    if brand.hasPrefix("M4B") { return "m4b" }
                    if brand.hasPrefix("M4A") { return "m4a" }
                }
                let textHead: Data = (head.count >= 3 && head[0] == 0xEF && head[1] == 0xBB && head[2] == 0xBF)
                    ? head.dropFirst(3)
                    : head
                if let str = String(data: textHead, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty {
                    if str.hasPrefix("{") || str.hasPrefix("[") { return "json" }
                    if str.lowercased().hasPrefix("<svg") || str.lowercased().contains("<svg ") { return "svg" }
                    return "txt"
                }
            }
        }
        return !ext.isEmpty ? ext : fallbackExt
    }
}
