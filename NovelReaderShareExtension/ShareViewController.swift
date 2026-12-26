import Foundation
import UIKit
import UniformTypeIdentifiers

/// Lightweight iOS Share Extension (`< 120 MB` memory ceiling).
/// Deliberately avoids SwiftData or large-file parsing: it only writes a small JSON envelope
/// (plus any copied file) into `<AppGroupContainer>/ShareInbox/` and auto-dismisses after 0.8s.
final class ShareViewController: UIViewController {
    private enum PayloadKind: String, Codable {
        case webURL
        case plainText
        case file
    }

    private struct InboxEnvelope: Codable {
        let id: UUID
        let kind: PayloadKind
        let title: String
        let urlString: String?
        let textContent: String?
        let relativeFilePath: String?
        let originalFileName: String?
        let createdAt: Date
    }

    private static let primaryAppGroupID = "group.com.novelreader.app"
    private let statusLabel = UILabel()
    private let iconView = UIImageView()
    private var didStartHandling = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        setupToastBanner()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didStartHandling else { return }
        didStartHandling = true
        Task { [weak self] in
            await self?.processSharedItems()
        }
    }

    // MARK: - Minimal Liquid Glass Toast UI

    private func setupToastBanner() {
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
        blur.translatesAutoresizingMaskIntoConstraints = false
        blur.layer.cornerRadius = 22
        blur.layer.cornerCurve = .continuous
        blur.clipsToBounds = true
        blur.layer.borderWidth = 0.5
        blur.layer.borderColor = UIColor.separator.withAlphaComponent(0.35).cgColor

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = UIImage(systemName: "tray.and.arrow.down.fill")
        iconView.tintColor = .label
        iconView.contentMode = .scaleAspectFit

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.text = "正在加入观页收件箱…"
        statusLabel.font = .preferredFont(forTextStyle: .subheadline)
        statusLabel.textColor = .label
        statusLabel.numberOfLines = 2
        statusLabel.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [iconView, statusLabel])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 10

        blur.contentView.addSubview(stack)
        view.addSubview(blur)

        NSLayoutConstraint.activate([
            blur.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            blur.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            blur.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 28),
            blur.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -28),
            blur.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),

            iconView.widthAnchor.constraint(equalToConstant: 20),
            iconView.heightAnchor.constraint(equalToConstant: 20),

            stack.topAnchor.constraint(equalTo: blur.contentView.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: blur.contentView.bottomAnchor, constant: -14),
            stack.leadingAnchor.constraint(equalTo: blur.contentView.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: blur.contentView.trailingAnchor, constant: -18)
        ])
    }

    // MARK: - Share Handling

    private func resolveInboxDirectory() -> URL? {
        let fm = FileManager.default
        var candidates = [Self.primaryAppGroupID]
        if let bundleID = Bundle.main.bundleIdentifier {
            // Strip `.ShareExtension` suffix to match host app group if re-signed.
            let parts = bundleID.split(separator: ".")
            if parts.count > 1 {
                let hostID = parts.dropLast().joined(separator: ".")
                candidates.append("group.\(hostID)")
            }
        }
        for groupID in candidates {
            if let container = fm.containerURL(forSecurityApplicationGroupIdentifier: groupID) {
                let inbox = container.appendingPathComponent("ShareInbox", isDirectory: true)
                try? fm.createDirectory(at: inbox, withIntermediateDirectories: true)
                return inbox
            }
        }
        return nil
    }

    private func processSharedItems() async {
        guard let inboxDir = resolveInboxDirectory() else {
            finish(message: "当前签名环境未启用共享容器", symbol: "exclamationmark.triangle.fill")
            return
        }

        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        guard !providers.isEmpty else {
            finish(message: "未检测到可导入内容", symbol: "xmark.circle.fill")
            return
        }

        var savedCount = 0
        for provider in providers.prefix(5) {
            if await handleProvider(provider, inboxDir: inboxDir) {
                savedCount += 1
            }
        }

        if savedCount > 0 {
            let label = savedCount == 1 ? "已加入观页收件箱" : "已将 \(savedCount) 项加入观页收件箱"
            finish(message: label, symbol: "checkmark.circle.fill")
        } else {
            finish(message: "暂不支持此分享格式", symbol: "exclamationmark.circle.fill")
        }
    }

    private func handleProvider(_ provider: NSItemProvider, inboxDir: URL) async -> Bool {
        // 1. File URLs (TXT, EPUB, PDF, CBZ, QTHEME, GUANYEDETAIL, GUANYEBACKUP, JSON, etc.)
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            if let fileURL = await loadURL(from: provider, typeIdentifier: UTType.fileURL.identifier),
               fileURL.isFileURL {
                return saveFilePayload(from: fileURL, inboxDir: inboxDir)
            }
        }

        // 2. Web URLs (Safari, WeChat, Xiaohongshu, Zhihu)
        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let url = await loadURL(from: provider, typeIdentifier: UTType.url.identifier) {
                if url.isFileURL {
                    return saveFilePayload(from: url, inboxDir: inboxDir)
                }
                let scheme = url.scheme?.lowercased() ?? ""
                if scheme == "http" || scheme == "https" {
                    let envelope = InboxEnvelope(
                        id: UUID(),
                        kind: .webURL,
                        title: provider.suggestedName ?? url.host ?? "网页长文",
                        urlString: url.absoluteString,
                        textContent: nil,
                        relativeFilePath: nil,
                        originalFileName: nil,
                        createdAt: Date()
                    )
                    return writeEnvelope(envelope, to: inboxDir)
                }
            }
        }

        // 3. Plain text (could contain an embedded web link or a long passage)
        if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            if let text = await loadText(from: provider) {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return false }
                if let detectedURL = firstWebURL(in: trimmed), trimmed.count <= 260 {
                    let envelope = InboxEnvelope(
                        id: UUID(),
                        kind: .webURL,
                        title: provider.suggestedName ?? "网页长文",
                        urlString: detectedURL,
                        textContent: trimmed,
                        relativeFilePath: nil,
                        originalFileName: nil,
                        createdAt: Date()
                    )
                    return writeEnvelope(envelope, to: inboxDir)
                } else {
                    let firstLine = trimmed.components(separatedBy: .newlines).first?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let title = String((firstLine.isEmpty ? "剪藏文本" : firstLine).prefix(32))
                    let envelope = InboxEnvelope(
                        id: UUID(),
                        kind: .plainText,
                        title: title,
                        urlString: nil,
                        textContent: trimmed,
                        relativeFilePath: nil,
                        originalFileName: nil,
                        createdAt: Date()
                    )
                    return writeEnvelope(envelope, to: inboxDir)
                }
            }
        }

        // 4. Generic file representation fallback
        if provider.hasItemConformingToTypeIdentifier(UTType.data.identifier) {
            if let tempCopy = await copyFileRepresentation(from: provider, typeIdentifier: UTType.data.identifier) {
                defer { try? FileManager.default.removeItem(at: tempCopy) }
                return saveFilePayload(from: tempCopy, inboxDir: inboxDir)
            }
        }

        return false
    }

    private func saveFilePayload(from sourceURL: URL, inboxDir: URL) -> Bool {
        let fm = FileManager.default
        let filesDir = inboxDir.appendingPathComponent("Files", isDirectory: true)
        try? fm.createDirectory(at: filesDir, withIntermediateDirectories: true)

        let id = UUID()
        let rawName = sourceURL.lastPathComponent
        let sanitizedName = sanitizeFileName(rawName.isEmpty ? "shared_file.dat" : rawName)
        let storedName = "\(id.uuidString)_\(sanitizedName)"
        let destination = filesDir.appendingPathComponent(storedName)

        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

        do {
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.copyItem(at: sourceURL, to: destination)
            let envelope = InboxEnvelope(
                id: id,
                kind: .file,
                title: sanitizedName,
                urlString: nil,
                textContent: nil,
                relativeFilePath: "Files/\(storedName)",
                originalFileName: sanitizedName,
                createdAt: Date()
            )
            guard writeEnvelope(envelope, to: inboxDir) else {
                try? fm.removeItem(at: destination)
                return false
            }
            return true
        } catch {
            try? fm.removeItem(at: destination)
            return false
        }
    }

    private func writeEnvelope(_ envelope: InboxEnvelope, to inboxDir: URL) -> Bool {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(envelope) else { return false }
        let fileURL = inboxDir.appendingPathComponent("\(envelope.id.uuidString).json")
        do {
            try data.write(to: fileURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func sanitizeFileName(_ name: String) -> String {
        let base = (name as NSString).lastPathComponent
        let cleaned = base
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: "..", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "shared_file.dat" : cleaned
    }

    private func firstWebURL(in text: String) -> String? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        for match in detector.matches(in: text, options: [], range: range) {
            if let url = match.url,
               let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                return url.absoluteString
            }
        }
        return nil
    }

    private func loadURL(from provider: NSItemProvider, typeIdentifier: String) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                if let url = item as? URL {
                    continuation.resume(returning: url)
                } else if let str = item as? String, let url = URL(string: str) {
                    continuation.resume(returning: url)
                } else if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func loadText(from provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                if let str = item as? String {
                    continuation.resume(returning: str)
                } else if let data = item as? Data, let str = String(data: data, encoding: .utf8) {
                    continuation.resume(returning: str)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func copyFileRepresentation(from provider: NSItemProvider, typeIdentifier: String) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, _ in
                guard let url else {
                    continuation.resume(returning: nil)
                    return
                }
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString + "_" + url.lastPathComponent)
                do {
                    try FileManager.default.copyItem(at: url, to: tmp)
                    continuation.resume(returning: tmp)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func finish(message: String, symbol: String) {
        statusLabel.text = message
        iconView.image = UIImage(systemName: symbol)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
    }
}
