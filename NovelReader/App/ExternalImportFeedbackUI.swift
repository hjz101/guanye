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
        bannerWindow = win
        if UIAccessibility.isReduceMotionEnabled {
            win.isHidden = false
        } else {
            host.view.alpha = 0
            host.view.transform = CGAffineTransform(translationX: 0, y: -22)
            win.isHidden = false
            UIView.animate(withDuration: 0.28, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0.4, options: [.allowUserInteraction]) {
                host.view.alpha = 1
                host.view.transform = .identity
            }
        }
    }

    func hide() {
        guard let win = bannerWindow else { return }
        bannerWindow = nil
        win.allowsTopBannerHit = false
        if UIAccessibility.isReduceMotionEnabled {
            win.isHidden = true
            win.rootViewController = nil
        } else {
            let rootView = win.rootViewController?.view
            UIView.animate(withDuration: 0.20, delay: 0, options: [.curveEaseIn]) {
                rootView?.alpha = 0
                rootView?.transform = CGAffineTransform(translationX: 0, y: -18)
            } completion: { _ in
                win.isHidden = true
                win.rootViewController = nil
            }
        }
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

