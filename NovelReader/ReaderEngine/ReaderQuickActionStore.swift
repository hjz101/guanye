import Foundation
import Observation

enum ReaderQuickActionID: String, CaseIterable, Codable, Identifiable, Sendable {
    case panicScreen
    case readingRuler
    case rsvpSpeedReader
    case worldbuildingCodex
    case storyPacingRadar
    case chapterDiff
    case focusRitual
    case physicalBookOCR
    case spacedRepetition
    case inlineBilingual
    case aiCompanion
    case ttsAudio
    case characterGraph
    case highlightRules
    case nightMode

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .panicScreen: return "伪装屏 / 老板键"
        case .readingRuler: return "阅读标尺"
        case .rsvpSpeedReader: return "RSVP 闪读速览"
        case .worldbuildingCodex: return "世界观与境界词典"
        case .storyPacingRadar: return "高能热力与时间轴"
        case .chapterDiff: return "多版本章节对比"
        case .focusRitual: return "焚香 / 沙漏专注"
        case .physicalBookOCR: return "纸书拍照接续"
        case .spacedRepetition: return "间隔重复卡片"
        case .inlineBilingual: return "整章双语对照"
        case .aiCompanion: return "AI 伴读助手"
        case .ttsAudio: return "听书朗读"
        case .characterGraph: return "人物关系图谱"
        case .highlightRules: return "正文高亮规则"
        case .nightMode: return "日夜纸色切换"
        }
    }

    var shortLabel: String {
        switch self {
        case .panicScreen: return "老板键"
        case .readingRuler: return "阅读尺"
        case .rsvpSpeedReader: return "闪读"
        case .worldbuildingCodex: return "世界观"
        case .storyPacingRadar: return "热力轴"
        case .chapterDiff: return "对比"
        case .focusRitual: return "专注"
        case .physicalBookOCR: return "纸书"
        case .spacedRepetition: return "复习"
        case .inlineBilingual: return "双语"
        case .aiCompanion: return "AI伴读"
        case .ttsAudio: return "听书"
        case .characterGraph: return "人物"
        case .highlightRules: return "高亮"
        case .nightMode: return "日夜"
        }
    }

    var systemImage: String {
        switch self {
        case .panicScreen: return "eye.slash.fill"
        case .readingRuler: return "ruler"
        case .rsvpSpeedReader: return "bolt.horizontal.fill"
        case .worldbuildingCodex: return "stairs"
        case .storyPacingRadar: return "waveform.path.ecg"
        case .chapterDiff: return "doc.on.doc"
        case .focusRitual: return "flame.fill"
        case .physicalBookOCR: return "camera.viewfinder"
        case .spacedRepetition: return "brain.head.profile"
        case .inlineBilingual: return "translate"
        case .aiCompanion: return "sparkles"
        case .ttsAudio: return "headphones"
        case .characterGraph: return "person.3.sequence"
        case .highlightRules: return "highlighter"
        case .nightMode: return "moon.stars"
        }
    }
}

enum ReaderCustomGesture: String, CaseIterable, Codable, Identifiable, Sendable {
    case threeFingerTap
    case twoFingerDoubleTap
    case shakeDevice

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .threeFingerTap: return "三指轻点"
        case .twoFingerDoubleTap: return "双指双击"
        case .shakeDevice: return "摇一摇"
        }
    }

    var subtitle: String {
        switch self {
        case .threeFingerTap: return "阅读页任意位置三指轻点，快速拉起/关闭"
        case .twoFingerDoubleTap: return "不阻断单指翻页与双指缩放"
        case .shakeDevice: return "听书定时进行中优先延续睡眠定时器"
        }
    }

    var systemImage: String {
        switch self {
        case .threeFingerTap: return "hand.tap.fill"
        case .twoFingerDoubleTap: return "hand.point.up.left.and.text"
        case .shakeDevice: return "iphone.gen3.radiowaves.left.and.right"
        }
    }
}

@Observable
@MainActor
final class ReaderQuickActionStore {
    static let shared = ReaderQuickActionStore()
    static let maxPinnedActions = 5

    static let defaultPinnedActions: [ReaderQuickActionID] = [
        .panicScreen,
        .readingRuler,
        .worldbuildingCodex,
        .aiCompanion
    ]

    static let defaultGestureBindings: [ReaderCustomGesture: ReaderQuickActionID] = [
        .threeFingerTap: .panicScreen,
        .twoFingerDoubleTap: .readingRuler
    ]

    private enum Keys {
        static let pinned = "reader.quickActions.pinned.v1"
        static let gestures = "reader.quickActions.gestures.v1"
    }

    private let defaults: UserDefaults

    private(set) var pinnedHUDActions: [ReaderQuickActionID]
    private(set) var gestureBindings: [ReaderCustomGesture: ReaderQuickActionID]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        if let data = defaults.data(forKey: Keys.pinned),
           let decoded = try? JSONDecoder().decode([ReaderQuickActionID].self, from: data) {
            self.pinnedHUDActions = Self.sanitizedPinned(decoded)
        } else {
            self.pinnedHUDActions = Self.defaultPinnedActions
        }

        if let data = defaults.data(forKey: Keys.gestures),
           let rawMap = try? JSONDecoder().decode([String: String].self, from: data) {
            var map: [ReaderCustomGesture: ReaderQuickActionID] = [:]
            for (k, v) in rawMap {
                if let g = ReaderCustomGesture(rawValue: k),
                   let a = ReaderQuickActionID(rawValue: v) {
                    map[g] = a
                }
            }
            self.gestureBindings = map
        } else {
            self.gestureBindings = Self.defaultGestureBindings
        }
    }

    func isPinned(_ id: ReaderQuickActionID) -> Bool {
        pinnedHUDActions.contains(id)
    }

    /// Toggles an action in the HUD quick-slot bar. Returns `false` if already at the 5-item cap.
    @discardableResult
    func togglePin(_ id: ReaderQuickActionID) -> Bool {
        if let idx = pinnedHUDActions.firstIndex(of: id) {
            pinnedHUDActions.remove(at: idx)
            persistPinned()
            return true
        }
        guard pinnedHUDActions.count < Self.maxPinnedActions else { return false }
        pinnedHUDActions.append(id)
        persistPinned()
        return true
    }

    func setPinnedActions(_ actions: [ReaderQuickActionID]) {
        pinnedHUDActions = Self.sanitizedPinned(actions)
        persistPinned()
    }

    func movePinned(from source: IndexSet, to destination: Int) {
        var copy = pinnedHUDActions
        let moving = source.sorted().compactMap { copy.indices.contains($0) ? copy[$0] : nil }
        for index in source.sorted(by: >) where copy.indices.contains(index) {
            copy.remove(at: index)
        }
        let adjustedDest = min(max(0, destination - source.filter { $0 < destination }.count), copy.count)
        copy.insert(contentsOf: moving, at: adjustedDest)
        pinnedHUDActions = Self.sanitizedPinned(copy)
        persistPinned()
    }

    func action(for gesture: ReaderCustomGesture) -> ReaderQuickActionID? {
        gestureBindings[gesture]
    }

    func setAction(_ action: ReaderQuickActionID?, for gesture: ReaderCustomGesture) {
        if let action {
            gestureBindings[gesture] = action
        } else {
            gestureBindings.removeValue(forKey: gesture)
        }
        persistGestures()
    }

    func resetDefaults() {
        pinnedHUDActions = Self.defaultPinnedActions
        gestureBindings = Self.defaultGestureBindings
        persistPinned()
        persistGestures()
    }

    private static func sanitizedPinned(_ raw: [ReaderQuickActionID]) -> [ReaderQuickActionID] {
        var seen = Set<ReaderQuickActionID>()
        var result: [ReaderQuickActionID] = []
        for item in raw where !seen.contains(item) {
            seen.insert(item)
            result.append(item)
            if result.count >= maxPinnedActions { break }
        }
        return result
    }

    private func persistPinned() {
        if let data = try? JSONEncoder().encode(pinnedHUDActions) {
            defaults.set(data, forKey: Keys.pinned)
        }
    }

    private func persistGestures() {
        var rawMap: [String: String] = [:]
        for (g, a) in gestureBindings {
            rawMap[g.rawValue] = a.rawValue
        }
        if let data = try? JSONEncoder().encode(rawMap) {
            defaults.set(data, forKey: Keys.gestures)
        }
    }
}
