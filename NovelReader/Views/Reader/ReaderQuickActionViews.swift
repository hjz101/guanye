import SwiftUI
import UIKit

// MARK: - HUD Quick Action Strip (Standalone Subview for Stack Safety)

struct ReaderHUDQuickActionBar: View {
    let palette: AppSkinPalette
    let onTrigger: (ReaderQuickActionID) -> Void

    @State private var store = ReaderQuickActionStore.shared
    @State private var showConfigSheet = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(store.pinnedHUDActions) { action in
                    Button {
                        onTrigger(action)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: action.systemImage)
                                .font(.system(size: 12.5, weight: .semibold))
                            Text(action.shortLabel)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(palette.inkPrimary)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .contentShape(Capsule())
                        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(action.displayName)
                }

                Button {
                    showConfigSheet = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                        .liquidGlassSurface(palette, in: Circle(), interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("自定义快捷槽与手势")
            }
            .padding(.horizontal, 2)
        }
        .sheet(isPresented: $showConfigSheet) {
            ReaderQuickActionConfigSheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }
}

// MARK: - Quick Action & Gesture Configuration Sheet

struct ReaderQuickActionConfigSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @State private var store = ReaderQuickActionStore.shared
    @State private var capWarningVisible = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if store.pinnedHUDActions.isEmpty {
                        Text("未固定快捷工具，可从下方列表勾选（最多 \(ReaderQuickActionStore.maxPinnedActions) 项）。")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                    } else {
                        ForEach(store.pinnedHUDActions) { action in
                            HStack(spacing: 10) {
                                Image(systemName: action.systemImage)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .frame(width: 24)
                                Text(action.displayName)
                                    .font(.subheadline)
                                    .foregroundStyle(palette.inkPrimary)
                                Spacer()
                                Button {
                                    store.togglePin(action)
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .font(.subheadline)
                                        .foregroundStyle(palette.inkMuted)
                                        .frame(minWidth: 44, minHeight: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("移除 \(action.displayName)")
                            }
                            .listRowBackground(palette.cardSurface)
                        }
                        .onMove { source, destination in
                            store.movePinned(from: source, to: destination)
                        }
                    }
                } header: {
                    HStack {
                        Text("已固定至 HUD 快捷槽（\(store.pinnedHUDActions.count)/\(ReaderQuickActionStore.maxPinnedActions)）")
                        Spacer()
                        EditButton()
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                } footer: {
                    Text(capWarningVisible
                         ? "最多固定 \(ReaderQuickActionStore.maxPinnedActions) 个快捷槽，请先移除一项再添加。"
                         : "点击右上角「编辑」可拖拽调整快捷槽顺序。")
                        .foregroundStyle(capWarningVisible ? palette.accent : palette.inkMuted)
                }

                Section("全部阅读工具") {
                    ForEach(ReaderQuickActionID.allCases) { action in
                        let pinned = store.isPinned(action)
                        Button {
                            let ok = store.togglePin(action)
                            capWarningVisible = !ok
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: action.systemImage)
                                    .font(.subheadline)
                                    .foregroundStyle(pinned ? palette.accent : palette.inkSecondary)
                                    .frame(width: 24)
                                Text(action.displayName)
                                    .font(.subheadline)
                                    .foregroundStyle(palette.inkPrimary)
                                Spacer()
                                Image(systemName: pinned ? "checkmark.circle.fill" : "circle")
                                    .font(.subheadline)
                                    .foregroundStyle(pinned ? palette.accent : palette.inkMuted)
                            }
                            .frame(minHeight: 40)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(palette.cardSurface)
                    }
                }

                Section {
                    ForEach(ReaderCustomGesture.allCases) { gesture in
                        HStack(spacing: 10) {
                            Image(systemName: gesture.systemImage)
                                .font(.subheadline)
                                .foregroundStyle(palette.accent)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(gesture.displayName)
                                    .font(.subheadline)
                                    .foregroundStyle(palette.inkPrimary)
                                Text(gesture.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                            Spacer(minLength: 8)
                            Picker(
                                gesture.displayName,
                                selection: Binding<ReaderQuickActionID?>(
                                    get: { store.action(for: gesture) },
                                    set: { store.setAction($0, for: gesture) }
                                )
                            ) {
                                Text("不绑定").tag(Optional<ReaderQuickActionID>.none)
                                ForEach(ReaderQuickActionID.allCases) { action in
                                    Text(action.shortLabel).tag(Optional(action))
                                }
                            }
                            .labelsHidden()
                            .tint(palette.accent)
                        }
                        .listRowBackground(palette.cardSurface)
                    }
                } header: {
                    Text("自定义快捷手势")
                }

                Section {
                    Button(role: .destructive) {
                        store.resetDefaults()
                        capWarningVisible = false
                    } label: {
                        Text("恢复默认快捷槽与手势")
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .listRowBackground(palette.cardSurface)
                }
            }
            .scrollContentBackground(.hidden)
            .studyCanvas(palette)
            .navigationTitle("快捷槽与手势映射")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
        }
    }
}

// MARK: - Settings Entry Card (Standalone Subview for ReaderSettingsSheet Stack Safety)

struct ReaderQuickActionSettingsCard: View {
    let palette: AppSkinPalette
    @State private var store = ReaderQuickActionStore.shared
    @State private var showSheet = false

    var body: some View {
        Button {
            showSheet = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "hand.tap")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(palette.accent)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text("交互与手势 · 快捷槽")
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                    Text("已固定 \(store.pinnedHUDActions.count) 项 · 三指轻点/双指双击/摇一摇")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.inkMuted)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .studyCard(palette, cornerRadius: 16)
        .sheet(isPresented: $showSheet) {
            ReaderQuickActionConfigSheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }
}

// MARK: - Non-Blocking Multi-Touch & Shake Gesture Bridge

/// Attaches non-blocking 3-finger tap and 2-finger double-tap recognizers to the host window
/// without interfering with single-finger page turns or pinch zoom.
struct ReaderQuickGestureBridgeView: UIViewRepresentable {
    let isActive: Bool
    let onGesture: (ReaderCustomGesture) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onGesture: onGesture)
    }

    func makeUIView(context: Context) -> ReaderQuickGestureHostView {
        let view = ReaderQuickGestureHostView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.onAttachToWindow = { [weak coordinator = context.coordinator] window in
            coordinator?.attach(to: window)
        }
        view.onShakeDetected = { [weak coordinator = context.coordinator] in
            coordinator?.fire(.shakeDevice)
        }
        return view
    }

    func updateUIView(_ uiView: ReaderQuickGestureHostView, context: Context) {
        context.coordinator.isActive = isActive
        context.coordinator.onGesture = onGesture
        if let window = uiView.window {
            context.coordinator.attach(to: window)
        }
    }

    static func dismantleUIView(_ uiView: ReaderQuickGestureHostView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class ReaderQuickGestureHostView: UIView {
        var onAttachToWindow: ((UIWindow?) -> Void)?
        var onShakeDetected: (() -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onAttachToWindow?(window)
            if window != nil {
                becomeFirstResponder()
            }
        }

        override var canBecomeFirstResponder: Bool { true }

        override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
            super.motionEnded(motion, with: event)
            if motion == .motionShake {
                onShakeDetected?()
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isActive: Bool = true
        var onGesture: (ReaderCustomGesture) -> Void
        private weak var attachedWindow: UIWindow?
        private var threeFingerTap: UITapGestureRecognizer?
        private var twoFingerDoubleTap: UITapGestureRecognizer?

        init(onGesture: @escaping (ReaderCustomGesture) -> Void) {
            self.onGesture = onGesture
        }

        func attach(to window: UIWindow?) {
            guard attachedWindow !== window else { return }
            detach()
            guard let window else { return }
            attachedWindow = window

            let threeTap = UITapGestureRecognizer(target: self, action: #selector(handleThreeFingerTap))
            threeTap.numberOfTouchesRequired = 3
            threeTap.numberOfTapsRequired = 1
            threeTap.cancelsTouchesInView = false
            threeTap.delaysTouchesBegan = false
            threeTap.delaysTouchesEnded = false
            threeTap.delegate = self
            window.addGestureRecognizer(threeTap)
            threeFingerTap = threeTap

            let twoDouble = UITapGestureRecognizer(target: self, action: #selector(handleTwoFingerDoubleTap))
            twoDouble.numberOfTouchesRequired = 2
            twoDouble.numberOfTapsRequired = 2
            twoDouble.cancelsTouchesInView = false
            twoDouble.delaysTouchesBegan = false
            twoDouble.delaysTouchesEnded = false
            twoDouble.delegate = self
            window.addGestureRecognizer(twoDouble)
            twoFingerDoubleTap = twoDouble
        }

        func detach() {
            if let window = attachedWindow {
                if let r = threeFingerTap { window.removeGestureRecognizer(r) }
                if let r = twoFingerDoubleTap { window.removeGestureRecognizer(r) }
            }
            threeFingerTap = nil
            twoFingerDoubleTap = nil
            attachedWindow = nil
        }

        func fire(_ gesture: ReaderCustomGesture) {
            guard isActive else { return }
            onGesture(gesture)
        }

        @objc private func handleThreeFingerTap() {
            fire(.threeFingerTap)
        }

        @objc private func handleTwoFingerDoubleTap() {
            fire(.twoFingerDoubleTap)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}
