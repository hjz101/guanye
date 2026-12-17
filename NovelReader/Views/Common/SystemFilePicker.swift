import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Reliable UIKit-backed file picker (`UIDocumentPickerViewController` with `asCopy: true`).
/// Avoids SwiftUI `.fileImporter` modal collisions with `.sheet` / `.photosPicker` / `Menu` dismissal
/// and lets iOS automatically download iCloud files and copy them into a readable sandbox path.
@MainActor
final class SystemFilePicker: NSObject, UIDocumentPickerDelegate {
    static let shared = SystemFilePicker()

    private var onComplete: (([URL]) -> Void)?
    private var isPresentingPending = false

    /// Presents the system document picker from the active top-most view controller.
    /// Defaults to `[.item]` so `.txt`, `.epub`, `.json`, `.ttf`, `.otf`, `.qtheme` files downloaded
    /// from WeChat/QQ/Safari/iCloud with generic `public.data` UTIs are never falsely greyed out.
    static func present(
        contentTypes: [UTType] = [.item],
        allowsMultipleSelection: Bool = false,
        onComplete: @escaping ([URL]) -> Void
    ) {
        shared.presentPicker(
            contentTypes: contentTypes,
            allowsMultipleSelection: allowsMultipleSelection,
            onComplete: onComplete
        )
    }

    private func presentPicker(
        contentTypes: [UTType],
        allowsMultipleSelection: Bool,
        onComplete: @escaping ([URL]) -> Void
    ) {
        guard !isPresentingPending else { return }
        isPresentingPending = true
        self.onComplete = onComplete

        let types = contentTypes.isEmpty ? [UTType.item] : contentTypes
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.delegate = self

        // Wait for any enclosing SwiftUI Menu / popover dismissal transition before presenting.
        attemptPresent(picker, retriesRemaining: 8)
    }

    private func attemptPresent(_ picker: UIDocumentPickerViewController, retriesRemaining: Int) {
        let delay: TimeInterval = retriesRemaining == 8 ? 0.08 : 0.07
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            guard let presenter = Self.topMostViewController() else {
                if retriesRemaining > 0 {
                    self.attemptPresent(picker, retriesRemaining: retriesRemaining - 1)
                } else {
                    self.isPresentingPending = false
                    self.onComplete = nil
                }
                return
            }
            if presenter is UIDocumentPickerViewController {
                self.isPresentingPending = false
                self.onComplete = nil
                return
            }
            // If a Menu popover or sheet is mid-dismissal on iOS 26/27, wait for its transition to finish.
            if presenter.isBeingDismissed || presenter.presentedViewController != nil || presenter.transitionCoordinator != nil {
                if let coordinator = presenter.transitionCoordinator {
                    coordinator.animate(alongsideTransition: nil) { _ in
                        Task { @MainActor in
                            self.attemptPresent(picker, retriesRemaining: max(0, retriesRemaining - 1))
                        }
                    }
                    return
                }
                if retriesRemaining > 0 {
                    self.attemptPresent(picker, retriesRemaining: retriesRemaining - 1)
                    return
                }
            }
            self.isPresentingPending = false
            presenter.present(picker, animated: true)
        }
    }

    nonisolated func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Task { @MainActor in
            let callback = self.onComplete
            self.onComplete = nil
            callback?(urls)
        }
    }

    nonisolated func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        Task { @MainActor in
            self.onComplete = nil
        }
    }

    /// Safely reads file bytes from either an `asCopy: true` sandbox URL or an external security-scoped URL
    /// (including iCloud Drive files via `NSFileCoordinator`).
    nonisolated static func readFileData(from url: URL) throws -> Data {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }

        if let direct = try? Data(contentsOf: url) {
            return direct
        }

        var coordinatorError: NSError?
        var readResult: Result<Data, Error>?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinatorError) { coordinatedURL in
            do {
                readResult = .success(try Data(contentsOf: coordinatedURL))
            } catch {
                readResult = .failure(error)
            }
        }
        if let coordinatorError {
            throw coordinatorError
        }
        switch readResult {
        case .success(let data):
            return data
        case .failure(let error):
            throw error
        case .none:
            return try Data(contentsOf: url)
        }
    }

    /// Coordinates reading an external/iCloud/FileProvider URL and stages a local sandbox copy
    /// preserving the original filename so downstream parsers never fail on security scopes or
    /// unmaterialized iCloud Drive items. Caller must remove `cleanupDir` when finished.
    nonisolated static func stageReadableCopy(from url: URL) throws -> (localURL: URL, cleanupDir: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }

        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory
            .appendingPathComponent("IncomingImports", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        let rawName = url.lastPathComponent
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let safeName = (rawName.isEmpty || rawName == "." || rawName == "..") ? "import.bin" : rawName
        let destURL = stagingDir.appendingPathComponent(safeName)

        var coordinatorError: NSError?
        var copyResult: Result<URL, Error>?
        let coordinator = NSFileCoordinator()
        // Use default reading options (`[]`) first so iCloud Drive / FileProvider items download on demand.
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinatorError) { coordinatedURL in
            do {
                if fm.fileExists(atPath: destURL.path) {
                    try fm.removeItem(at: destURL)
                }
                do {
                    try fm.copyItem(at: coordinatedURL, to: destURL)
                } catch {
                    let bytes = try Data(contentsOf: coordinatedURL)
                    try bytes.write(to: destURL, options: .atomic)
                }
                copyResult = .success(destURL)
            } catch {
                copyResult = .failure(error)
            }
        }

        if coordinatorError != nil || copyResult == nil {
            var fallbackError: NSError?
            coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &fallbackError) { coordinatedURL in
                do {
                    if fm.fileExists(atPath: destURL.path) {
                        try fm.removeItem(at: destURL)
                    }
                    let bytes = try Data(contentsOf: coordinatedURL)
                    try bytes.write(to: destURL, options: .atomic)
                    copyResult = .success(destURL)
                } catch {
                    copyResult = .failure(error)
                }
            }
            if case .success = copyResult {
                coordinatorError = nil
            } else if let fallbackError, coordinatorError == nil {
                coordinatorError = fallbackError
            }
        }

        if let coordinatorError {
            // Fallback direct copy for non-coordinated local sandbox URLs (supports both files and folders)
            if (try? fm.copyItem(at: url, to: destURL)) != nil {
                return (destURL, stagingDir)
            }
            if let bytes = try? Data(contentsOf: url) {
                try bytes.write(to: destURL, options: .atomic)
                return (destURL, stagingDir)
            }
            try? fm.removeItem(at: stagingDir)
            throw coordinatorError
        }

        switch copyResult {
        case .success(let staged):
            return (staged, stagingDir)
        case .failure(let error):
            try? fm.removeItem(at: stagingDir)
            throw error
        case .none:
            do {
                let bytes = try Data(contentsOf: url)
                try bytes.write(to: destURL, options: .atomic)
                return (destURL, stagingDir)
            } catch {
                try? fm.removeItem(at: stagingDir)
                throw error
            }
        }
    }

    private static func topMostViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let normalWindows = (activeScene?.windows ?? []).filter { $0.windowLevel == .normal && !$0.isHidden }
        let keyWindow = normalWindows.first(where: \.isKeyWindow)
            ?? normalWindows.first
            ?? activeScene?.windows.first(where: \.isKeyWindow)
            ?? activeScene?.windows.first
        var top = keyWindow?.rootViewController
        while let presented = top?.presentedViewController {
            if presented.isBeingDismissed {
                break
            }
            top = presented
        }
        return top
    }
}
