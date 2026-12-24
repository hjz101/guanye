import SwiftUI
import UIKit

/// A separate scene window covers presented sheets and full-screen covers as well as the root view.
@MainActor
final class StudyPrivacyShieldController {
    private weak var sourceWindow: UIWindow?
    private weak var previousKeyWindow: UIWindow?
    private var sourceAccessibilityHidden = false
    private(set) var shieldWindow: UIWindow?
    private var locked = false
    private var content = AnyView(EmptyView())

    func attach(to window: UIWindow?) {
        // Full-screen presentation may temporarily detach the presenting root view.
        // Keep protecting its scene until the bridge itself is dismantled.
        guard let window else { return }
        guard sourceWindow !== window else { return }
        hide()
        sourceWindow = window
        refresh()
    }

    func update(locked: Bool, content: AnyView) {
        self.locked = locked
        self.content = content
        refresh()
    }

    private func refresh() {
        guard locked else { hide(); return }
        guard let sourceWindow, let scene = sourceWindow.windowScene else { return }
        if let host = shieldWindow?.rootViewController as? UIHostingController<AnyView> {
            host.rootView = content
            return
        }
        sourceWindow.endEditing(true)
        previousKeyWindow = scene.windows.first(where: \.isKeyWindow) ?? sourceWindow
        sourceAccessibilityHidden = sourceWindow.accessibilityElementsHidden
        sourceWindow.accessibilityElementsHidden = true
        let host = UIHostingController(rootView: content)
        host.view.accessibilityViewIsModal = true
        let window = UIWindow(windowScene: scene)
        window.frame = sourceWindow.frame
        window.windowLevel = .alert + 1
        window.rootViewController = host
        shieldWindow = window
        if UIAccessibility.isReduceMotionEnabled {
            window.alpha = 1
            window.makeKeyAndVisible()
        } else {
            window.alpha = 0
            window.makeKeyAndVisible()
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                window.alpha = 1
            }
        }
    }

    func hide() {
        guard let window = shieldWindow else { return }
        let restoreKey = window.isKeyWindow
        let savedA11y = sourceAccessibilityHidden
        let prevKey = previousKeyWindow
        shieldWindow = nil
        previousKeyWindow = nil
        sourceWindow?.accessibilityElementsHidden = savedA11y
        if restoreKey { prevKey?.makeKey() }
        if UIAccessibility.isReduceMotionEnabled {
            window.isHidden = true
            window.rootViewController = nil
        } else {
            window.isUserInteractionEnabled = false
            UIView.animate(withDuration: 0.20, delay: 0, options: [.curveEaseIn]) {
                window.alpha = 0
            } completion: { _ in
                window.isHidden = true
                window.rootViewController = nil
            }
        }
    }
}

private final class PrivacyWindowProbe: UIView {
    var didAttach: ((UIWindow?) -> Void)?
    override func didMoveToWindow() {
        super.didMoveToWindow()
        didAttach?(window)
    }
}

struct StudyPrivacyShield<LockContent: View>: UIViewRepresentable {
    let locked: Bool
    @ViewBuilder let lockContent: () -> LockContent

    func makeCoordinator() -> StudyPrivacyShieldController { StudyPrivacyShieldController() }
    func makeUIView(context: Context) -> UIView {
        let probe = PrivacyWindowProbe()
        probe.isUserInteractionEnabled = false
        let coordinator = context.coordinator
        probe.didAttach = { [weak coordinator] window in coordinator?.attach(to: window) }
        return probe
    }
    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.update(locked: locked, content: AnyView(lockContent()))
    }
    static func dismantleUIView(_ uiView: UIView, coordinator: StudyPrivacyShieldController) {
        coordinator.hide()
    }
}

struct StudyAppLockView: View {
    let manager: AppLockManager
    let palette: AppSkinPalette

    var body: some View {
        ZStack {
            StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 46))
                    .foregroundStyle(palette.accent)
                Text("私人书房已锁定")
                    .font(.bookSerif(size: 24, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                if let error = manager.authError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }
                Button {
                    Task { await manager.authenticate() }
                } label: {
                    Label("使用 \(manager.biometryDisplayName) 解锁", systemImage: "faceid")
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                .padding(.top, 6)
            }
            .padding(32)
        }
    }
}
