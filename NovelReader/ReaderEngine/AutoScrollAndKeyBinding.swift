import Foundation
import Observation
import QuartzCore
import SwiftUI
import UIKit

// MARK: - Teleprompter Smooth Auto-Scroller (Vertical Scroll Mode)

struct VerticalScrollMetrics: Equatable, Sendable {
    var contentOffsetY: CGFloat = 0
    var contentHeight: CGFloat = 0
    var containerHeight: CGFloat = 0

    var maxScrollableY: CGFloat {
        max(0, contentHeight - containerHeight)
    }

    var isNearBottom: Bool {
        maxScrollableY > 20 && contentOffsetY >= maxScrollableY - 12
    }
}

/// Frame-synchronized smooth pixel auto-scroller (`CADisplayLink`) for continuous vertical reading,
/// supporting stepless speed adjustment, touch-pause with automatic resume, and auto-next-chapter.
@Observable
@MainActor
final class TeleprompterAutoScroller {
    private enum Keys {
        static let pointsPerSecond = "reader.teleprompter.pointsPerSecond"
        static let autoNextChapter = "reader.teleprompter.autoNextChapter"
    }

    static let minSpeed: Double = 16
    static let maxSpeed: Double = 200
    static let defaultSpeed: Double = 46

    private let defaults: UserDefaults
    var isActive: Bool = false
    var isPaused: Bool = false
    var pointsPerSecond: Double {
        didSet {
            let clamped = Self.clampSpeed(pointsPerSecond)
            if clamped != pointsPerSecond {
                pointsPerSecond = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.pointsPerSecond)
        }
    }
    var autoNextChapter: Bool {
        didSet { defaults.set(autoNextChapter, forKey: Keys.autoNextChapter) }
    }

    @ObservationIgnored var onTick: ((CGFloat) -> Void)?
    @ObservationIgnored nonisolated(unsafe) private var displayLink: CADisplayLink?
    @ObservationIgnored private var lastTimestamp: CFTimeInterval = 0
    @ObservationIgnored nonisolated(unsafe) private var resumeTask: Task<Void, Never>?

    deinit {
        resumeTask?.cancel()
        displayLink?.invalidate()
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.double(forKey: Keys.pointsPerSecond)
        self.pointsPerSecond = stored > 0 ? Self.clampSpeed(stored) : Self.defaultSpeed
        self.autoNextChapter = defaults.object(forKey: Keys.autoNextChapter) as? Bool ?? true
    }

    static func clampSpeed(_ speed: Double) -> Double {
        min(max(speed, minSpeed), maxSpeed)
    }

    /// Pure delta calculation clamped to <= 0.08s so app-switch frame gaps never cause sudden jumps.
    func stepDelta(elapsedSeconds: Double) -> CGFloat {
        guard isActive, !isPaused, elapsedSeconds > 0 else { return 0 }
        let safeDt = min(elapsedSeconds, 0.08)
        return CGFloat(pointsPerSecond * safeDt)
    }

    func start() {
        resumeTask?.cancel()
        isActive = true
        isPaused = false
        attachDisplayLink()
    }

    func togglePause() {
        guard isActive else { return }
        resumeTask?.cancel()
        isPaused.toggle()
        if !isPaused {
            lastTimestamp = 0
        }
    }

    func pauseTemporarilyForUserTouch() {
        guard isActive else { return }
        resumeTask?.cancel()
        isPaused = true
    }

    func scheduleResumeAfterTouch(delaySeconds: Double = 1.2) {
        guard isActive else { return }
        resumeTask?.cancel()
        resumeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(delaySeconds * 1000)))
            guard let self, !Task.isCancelled, self.isActive else { return }
            self.lastTimestamp = 0
            self.isPaused = false
        }
    }

    func adjustSpeed(by delta: Double) {
        pointsPerSecond = Self.clampSpeed(pointsPerSecond + delta)
    }

    func stop() {
        resumeTask?.cancel()
        resumeTask = nil
        isActive = false
        isPaused = false
        displayLink?.invalidate()
        displayLink = nil
        lastTimestamp = 0
    }

    private func attachDisplayLink() {
        guard displayLink == nil else { return }
        lastTimestamp = 0
        let proxy = DisplayLinkProxy { [weak self] link in
            self?.handleDisplayLinkTick(link)
        }
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func handleDisplayLinkTick(_ link: CADisplayLink) {
        guard isActive else {
            stop()
            return
        }
        if isPaused {
            lastTimestamp = link.timestamp
            return
        }
        if lastTimestamp == 0 {
            lastTimestamp = link.timestamp
            return
        }
        let dt = link.timestamp - lastTimestamp
        lastTimestamp = link.timestamp
        let dy = stepDelta(elapsedSeconds: dt)
        if dy > 0 {
            onTick?(dy)
        }
    }
}

@MainActor
private final class DisplayLinkProxy: NSObject {
    private let onTick: @MainActor (CADisplayLink) -> Void

    init(onTick: @escaping @MainActor (CADisplayLink) -> Void) {
        self.onTick = onTick
    }

    @objc func tick(_ link: CADisplayLink) {
        onTick(link)
    }
}

/// Compact Liquid Glass control capsule for active teleprompter auto-scrolling.
struct TeleprompterControlPill: View {
    @Bindable var scroller: TeleprompterAutoScroller
    let palette: AppSkinPalette
    let onStop: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button {
                scroller.adjustSpeed(by: -10)
            } label: {
                Image(systemName: "minus")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(width: 36, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("减慢滚屏速度")

            Button {
                scroller.togglePause()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: scroller.isPaused ? "play.fill" : "pause.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.accent)
                    Text("\(Int(round(scroller.pointsPerSecond)))")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(minWidth: 24)
                }
                .padding(.horizontal, 6)
                .frame(height: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(scroller.isPaused ? "继续匀速滚屏" : "暂停匀速滚屏")

            Button {
                scroller.adjustSpeed(by: 10)
            } label: {
                Image(systemName: "plus")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(width: 36, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("加快滚屏速度")

            Divider()
                .frame(height: 18)
                .opacity(0.35)

            Button(action: onStop) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(palette.inkSecondary)
                    .frame(width: 36, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("退出匀速滚屏")
        }
        .padding(.horizontal, 6)
        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
    }
}

// MARK: - Bluetooth Page-Turner & Hardware Keyboard Key Bindings

enum ReaderHardwareAction: String, CaseIterable, Identifiable, Codable, Sendable {
    case nextPage = "nextPage"
    case previousPage = "previousPage"
    case toggleHUD = "toggleHUD"
    case toggleTTS = "toggleTTS"
    case toggleAutoScroll = "toggleAutoScroll"
    case openTOC = "openTOC"
    case openSearch = "openSearch"
    case none = "none"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .nextPage: return "下一页"
        case .previousPage: return "上一页"
        case .toggleHUD: return "显隐菜单"
        case .toggleTTS: return "语音朗读"
        case .toggleAutoScroll: return "自动滚屏/翻页"
        case .openTOC: return "打开目录"
        case .openSearch: return "书内搜索"
        case .none: return "无动作"
        }
    }
}

enum ReaderHardwareKey: String, CaseIterable, Identifiable, Codable, Sendable {
    case rightArrow = "rightArrow"
    case leftArrow = "leftArrow"
    case downArrow = "downArrow"
    case upArrow = "upArrow"
    case space = "space"
    case pageDown = "pageDown"
    case pageUp = "pageUp"
    case returnKey = "returnKey"
    case escape = "escape"
    case keyJ = "j"
    case keyK = "k"
    case keyS = "s"
    case keyT = "t"
    case keyF = "f"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .rightArrow: return "右方向键 →"
        case .leftArrow: return "左方向键 ←"
        case .downArrow: return "下方向键 ↓"
        case .upArrow: return "上方向键 ↑"
        case .space: return "空格键 Space"
        case .pageDown: return "Page Down"
        case .pageUp: return "Page Up"
        case .returnKey: return "回车键 Return"
        case .escape: return "Esc 键"
        case .keyJ: return "J 键"
        case .keyK: return "K 键"
        case .keyS: return "S 键"
        case .keyT: return "T 键"
        case .keyF: return "F 键"
        }
    }

    var uiKeyInput: String {
        switch self {
        case .rightArrow: return UIKeyCommand.inputRightArrow
        case .leftArrow: return UIKeyCommand.inputLeftArrow
        case .downArrow: return UIKeyCommand.inputDownArrow
        case .upArrow: return UIKeyCommand.inputUpArrow
        case .space: return " "
        case .pageDown: return UIKeyCommand.inputPageDown
        case .pageUp: return UIKeyCommand.inputPageUp
        case .returnKey: return "\r"
        case .escape: return UIKeyCommand.inputEscape
        case .keyJ: return "j"
        case .keyK: return "k"
        case .keyS: return "s"
        case .keyT: return "t"
        case .keyF: return "f"
        }
    }
}

enum ReaderKeyBindingPreset: String, CaseIterable, Identifiable, Sendable {
    case standardKeyboard = "标准外接键盘"
    case bluetoothClicker = "蓝牙指环翻页器"
    case oneHandSpace = "单手盲按流"

    var id: String { rawValue }

    var bindings: [ReaderHardwareKey: ReaderHardwareAction] {
        switch self {
        case .standardKeyboard:
            return [
                .rightArrow: .nextPage,
                .downArrow: .nextPage,
                .space: .nextPage,
                .pageDown: .nextPage,
                .keyJ: .nextPage,
                .leftArrow: .previousPage,
                .upArrow: .previousPage,
                .pageUp: .previousPage,
                .keyK: .previousPage,
                .returnKey: .toggleHUD,
                .escape: .toggleHUD,
                .keyS: .toggleAutoScroll,
                .keyT: .openTOC,
                .keyF: .openSearch
            ]
        case .bluetoothClicker:
            return [
                .rightArrow: .nextPage,
                .downArrow: .nextPage,
                .space: .nextPage,
                .pageDown: .nextPage,
                .returnKey: .nextPage,
                .leftArrow: .previousPage,
                .upArrow: .previousPage,
                .pageUp: .previousPage,
                .escape: .toggleHUD,
                .keyJ: .nextPage,
                .keyK: .previousPage,
                .keyS: .toggleAutoScroll,
                .keyT: .openTOC,
                .keyF: .openSearch
            ]
        case .oneHandSpace:
            return [
                .rightArrow: .nextPage,
                .downArrow: .nextPage,
                .upArrow: .nextPage,
                .space: .nextPage,
                .returnKey: .nextPage,
                .pageDown: .nextPage,
                .leftArrow: .previousPage,
                .pageUp: .previousPage,
                .escape: .toggleHUD,
                .keyJ: .nextPage,
                .keyK: .previousPage,
                .keyS: .toggleAutoScroll,
                .keyT: .openTOC,
                .keyF: .openSearch
            ]
        }
    }
}

@Observable
@MainActor
final class ReaderKeyBindingStore {
    static let shared = ReaderKeyBindingStore()

    private enum Keys {
        static let enabled = "reader.hardwareKeys.enabled.v1"
        static let bindings = "reader.hardwareKeys.bindings.v1"
    }

    private let defaults: UserDefaults
    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Keys.enabled) }
    }
    private(set) var bindings: [ReaderHardwareKey: ReaderHardwareAction]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isEnabled = defaults.object(forKey: Keys.enabled) as? Bool ?? true
        if let data = defaults.data(forKey: Keys.bindings),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            var map = ReaderKeyBindingPreset.standardKeyboard.bindings
            for (kRaw, aRaw) in decoded {
                if let key = ReaderHardwareKey(rawValue: kRaw),
                   let action = ReaderHardwareAction(rawValue: aRaw) {
                    map[key] = action
                }
            }
            self.bindings = map
        } else {
            self.bindings = ReaderKeyBindingPreset.standardKeyboard.bindings
        }
    }

    func action(for key: ReaderHardwareKey) -> ReaderHardwareAction {
        guard isEnabled else { return .none }
        return bindings[key] ?? .none
    }

    func setAction(_ action: ReaderHardwareAction, for key: ReaderHardwareKey) {
        bindings[key] = action
        persist()
    }

    func applyPreset(_ preset: ReaderKeyBindingPreset) {
        bindings = preset.bindings
        persist()
    }

    private func persist() {
        let raw = Dictionary(uniqueKeysWithValues: bindings.map { ($0.key.rawValue, $0.value.rawValue) })
        if let data = try? JSONEncoder().encode(raw) {
            defaults.set(data, forKey: Keys.bindings)
        }
    }
}

/// Invisible UIKit responder capturing external keyboard & Bluetooth page-turner HID key events
/// without requiring any active TextField focus.
struct ReaderHardwareKeyBridgeView: UIViewControllerRepresentable {
    let isActive: Bool
    let onKey: (ReaderHardwareKey) -> Void

    func makeUIViewController(context: Context) -> ReaderHardwareKeyViewController {
        let vc = ReaderHardwareKeyViewController()
        vc.onKey = onKey
        vc.isCaptureActive = isActive
        return vc
    }

    func updateUIViewController(_ vc: ReaderHardwareKeyViewController, context: Context) {
        vc.onKey = onKey
        vc.isCaptureActive = isActive
        if isActive, vc.viewIfLoaded?.window != nil, !vc.isFirstResponder {
            vc.becomeFirstResponder()
        } else if !isActive, vc.isFirstResponder {
            vc.resignFirstResponder()
        }
    }
}

final class ReaderHardwareKeyViewController: UIViewController {
    var onKey: ((ReaderHardwareKey) -> Void)?
    var isCaptureActive = true

    override var canBecomeFirstResponder: Bool { isCaptureActive }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if isCaptureActive {
            becomeFirstResponder()
        }
    }

    override var keyCommands: [UIKeyCommand]? {
        guard isCaptureActive else { return nil }
        return ReaderHardwareKey.allCases.map { key in
            let cmd = UIKeyCommand(
                input: key.uiKeyInput,
                modifierFlags: [],
                action: #selector(handleKeyCommand(_:))
            )
            cmd.wantsPriorityOverSystemBehavior = true
            return cmd
        }
    }

    @objc private func handleKeyCommand(_ sender: UIKeyCommand) {
        guard let input = sender.input,
              let key = ReaderHardwareKey.allCases.first(where: { $0.uiKeyInput == input }) else {
            return
        }
        onKey?(key)
    }
}

/// Compact settings card for Bluetooth page-turner / external keyboard mapping inside `ergonomicsSubpage`.
struct ReaderKeyBindingSettingsCard: View {
    let palette: AppSkinPalette

    @State private var store = ReaderKeyBindingStore.shared
    @State private var showKeyMappingEditor = false

    private let editableKeys: [ReaderHardwareKey] = [
        .rightArrow, .leftArrow, .downArrow, .upArrow, .space, .returnKey, .pageDown, .pageUp, .keyS, .keyT, .keyF
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $store.isEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("蓝牙翻页器与外接键盘")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("支持指环翻页器、蓝牙自拍器与 iPad 键盘快捷键")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .tint(palette.accent)

            if store.isEnabled {
                HStack(spacing: 6) {
                    ForEach(ReaderKeyBindingPreset.allCases) { preset in
                        Button {
                            store.applyPreset(preset)
                        } label: {
                            Text(preset.rawValue)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                                .padding(.horizontal, 9)
                                .frame(maxWidth: .infinity, minHeight: 34)
                                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }

                DisclosureGroup("自定义单键映射（\(editableKeys.count) 键）", isExpanded: $showKeyMappingEditor) {
                    VStack(spacing: 8) {
                        ForEach(editableKeys) { key in
                            HStack {
                                Text(key.displayName)
                                    .font(.caption)
                                    .foregroundStyle(palette.inkPrimary)
                                Spacer()
                                Picker(key.displayName, selection: Binding(
                                    get: { store.bindings[key] ?? .none },
                                    set: { store.setAction($0, for: key) }
                                )) {
                                    ForEach(ReaderHardwareAction.allCases) { action in
                                        Text(action.displayName).tag(action)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .tint(palette.accent)
                            }
                        }
                    }
                    .padding(.top, 6)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.inkSecondary)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }
}
