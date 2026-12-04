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
        self.onComplete = onComplete

        let types = contentTypes.isEmpty ? [UTType.item] : contentTypes
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.delegate = self

        // Slight delay ensures any enclosing SwiftUI Menu popover finishes dismissing first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self, let presenter = Self.topMostViewController() else {
                self?.onComplete = nil
                return
            }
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

    private static func topMostViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let keyWindow = activeScene?.windows.first(where: \.isKeyWindow) ?? activeScene?.windows.first
        var top = keyWindow?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}
