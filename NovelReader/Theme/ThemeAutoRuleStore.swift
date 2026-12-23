import Foundation
import Observation
import SwiftUI

/// Declarative rule for automatically switching theme packs based on book genre keywords,
/// time windows, or dark-mode environment.
struct ThemeAutoRule: Identifiable, Codable, Hashable, Sendable {
    enum TriggerKind: Codable, Hashable, Sendable {
        case bookGenreKeyword(String)
        case timeWindow(startHour: Int, endHour: Int)
        case darkMode(Bool)

        var displayLabel: String {
            switch self {
            case .bookGenreKeyword(let kw):
                return "题材「\(kw)」"
            case .timeWindow(let start, let end):
                return String(format: "时段 %02d:00–%02d:00", start, end)
            case .darkMode(let dark):
                return dark ? "深色环境" : "浅色环境"
            }
        }
    }

    let id: UUID
    var isEnabled: Bool
    var triggerKind: TriggerKind
    var targetThemePackID: String
    var priority: Int

    init(
        id: UUID = UUID(),
        isEnabled: Bool = true,
        triggerKind: TriggerKind,
        targetThemePackID: String,
        priority: Int = 10
    ) {
        self.id = id
        self.isEnabled = isEnabled
        self.triggerKind = triggerKind
        self.targetThemePackID = targetThemePackID
        self.priority = priority
    }
}

struct ThemeAutoRuleResolution: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        case perBookBinding
        case genreRule(UUID)
        case timeWindowRule(UUID)
        case darkModeRule(UUID)
    }

    let targetPackID: String
    let source: Source
}

/// Pure precedence resolver:
/// `perBookTheme > bookGenreKeyword > timeWindow > darkMode`.
enum ThemeAutoRuleEvaluator {
    nonisolated static func matchesGenre(
        ruleKeyword: String,
        bookTitle: String,
        shelfGroup: String,
        intro: String
    ) -> Bool {
        let tokens = ruleKeyword
            .components(separatedBy: CharacterSet(charactersIn: "/,，、| "))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return false }
        let haystack = "\(bookTitle) \(shelfGroup) \(intro)".lowercased()
        return tokens.contains { haystack.contains($0) }
    }

    nonisolated static func matchesTimeWindow(
        startHour: Int,
        endHour: Int,
        hour: Int
    ) -> Bool {
        let s = ((startHour % 24) + 24) % 24
        let e = ((endHour % 24) + 24) % 24
        let h = ((hour % 24) + 24) % 24
        if s == e { return true }
        if s < e {
            return h >= s && h < e
        } else {
            return h >= s || h < e
        }
    }

    nonisolated static func resolve(
        perBookThemePackID: String?,
        bookTitle: String,
        shelfGroup: String,
        intro: String,
        hour: Int,
        isDarkMode: Bool,
        rules: [ThemeAutoRule],
        availablePackIDs: Set<String>
    ) -> ThemeAutoRuleResolution? {
        // Tier 1: Explicit per-book binding always wins.
        if let perBook = perBookThemePackID, !perBook.isEmpty, availablePackIDs.contains(perBook) {
            return ThemeAutoRuleResolution(targetPackID: perBook, source: .perBookBinding)
        }

        let activeRules = rules
            .filter { $0.isEnabled && availablePackIDs.contains($0.targetThemePackID) }
            .sorted { $0.priority > $1.priority }

        // Tier 2: Book genre keyword rules.
        for rule in activeRules {
            if case .bookGenreKeyword(let kw) = rule.triggerKind,
               matchesGenre(ruleKeyword: kw, bookTitle: bookTitle, shelfGroup: shelfGroup, intro: intro) {
                return ThemeAutoRuleResolution(targetPackID: rule.targetThemePackID, source: .genreRule(rule.id))
            }
        }

        // Tier 3: Time window rules.
        for rule in activeRules {
            if case .timeWindow(let start, let end) = rule.triggerKind,
               matchesTimeWindow(startHour: start, endHour: end, hour: hour) {
                return ThemeAutoRuleResolution(targetPackID: rule.targetThemePackID, source: .timeWindowRule(rule.id))
            }
        }

        // Tier 4: Dark/Light environment rules.
        for rule in activeRules {
            if case .darkMode(let expectedDark) = rule.triggerKind, expectedDark == isDarkMode {
                return ThemeAutoRuleResolution(targetPackID: rule.targetThemePackID, source: .darkModeRule(rule.id))
            }
        }

        return nil
    }
}

@Observable
@MainActor
final class ThemeAutoRuleStore {
    static let shared = ThemeAutoRuleStore()

    private enum Keys {
        static let rules = "theme.autoRules.v1"
        static let enabled = "theme.autoRules.enabled.v1"
    }

    private let defaults: UserDefaults

    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Keys.enabled) }
    }

    var rules: [ThemeAutoRule] {
        didSet { persist() }
    }

    /// Snapshot of the reader theme pack before entering a reader session so exit restores cleanly.
    private struct ActiveSessionSnapshot {
        let bookID: UUID
        let previousReaderPackID: String?
        let appliedPackID: String
    }

    private var activeSession: ActiveSessionSnapshot?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isEnabled = defaults.object(forKey: Keys.enabled) as? Bool ?? true
        if let data = defaults.data(forKey: Keys.rules),
           let decoded = try? JSONDecoder().decode([ThemeAutoRule].self, from: data) {
            self.rules = decoded
        } else {
            self.rules = []
        }
    }

    func addRule(_ rule: ThemeAutoRule) {
        rules.append(rule)
    }

    func removeRule(id: UUID) {
        rules.removeAll { $0.id == id }
    }

    func toggleRule(id: UUID) {
        guard let idx = rules.firstIndex(where: { $0.id == id }) else { return }
        rules[idx].isEnabled.toggle()
    }

    /// Evaluates auto-rules when entering ReaderView (never called during scrolling/paging).
    @discardableResult
    func enterReader(
        bookID: UUID,
        bookTitle: String,
        shelfGroup: String,
        intro: String,
        isDarkMode: Bool,
        now: Date = .now,
        themeManager: ThemeManager
    ) -> ThemeAutoRuleResolution? {
        guard isEnabled else { return nil }

        let availableIDs = Set(themeManager.allPacks.map(\.id))
        let perBook = themeManager.boundThemePackID(for: bookID)
            ?? themeManager.boundThemePackID(forShelfGroup: shelfGroup)
        let hour = Calendar.current.component(.hour, from: now)

        guard let resolution = ThemeAutoRuleEvaluator.resolve(
            perBookThemePackID: perBook,
            bookTitle: bookTitle,
            shelfGroup: shelfGroup,
            intro: intro,
            hour: hour,
            isDarkMode: isDarkMode,
            rules: rules,
            availablePackIDs: availableIDs
        ) else {
            return nil
        }

        // Per-book / shelf-group binding is already handled natively by ThemeManager; no temporary override needed.
        if case .perBookBinding = resolution.source {
            return resolution
        }

        activeSession = ActiveSessionSnapshot(
            bookID: bookID,
            previousReaderPackID: themeManager.ephemeralAutoReaderPackID,
            appliedPackID: resolution.targetPackID
        )
        if themeManager.ephemeralAutoReaderPackID != resolution.targetPackID {
            themeManager.ephemeralAutoReaderPackID = resolution.targetPackID
        }
        return resolution
    }

    /// Restores the reader theme pack when leaving ReaderView without mutating persisted UserDefaults.
    func exitReader(bookID: UUID, themeManager: ThemeManager) {
        guard let session = activeSession, session.bookID == bookID else { return }
        activeSession = nil
        if themeManager.ephemeralAutoReaderPackID == session.appliedPackID {
            themeManager.ephemeralAutoReaderPackID = session.previousReaderPackID
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(rules) {
            defaults.set(data, forKey: Keys.rules)
        }
    }
}

/// Zero-size lifecycle host embedded in ReaderView to apply/restore genre theme rules without
/// bloating ReaderView's `@State` stack frame or triggering mid-scroll repaints.
struct ThemeAutoRuleHostView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Environment(ReaderSettingsStore.self) private var settings

    let book: Book

    @State private var previousAmbientSoundID: String? = nil
    @State private var didApplyPerBookAmbient = false

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .onAppear {
                ThemeAutoRuleStore.shared.enterReader(
                    bookID: book.id,
                    bookTitle: book.title,
                    shelfGroup: book.shelfGroup,
                    intro: book.intro,
                    isDarkMode: colorScheme == .dark,
                    themeManager: themeManager
                )
                if let soundID = settings.bookProfile(for: book.id)?.preferredAmbientSoundID,
                   !soundID.isEmpty,
                   let item = AmbientSoundItem.builtInItems.first(where: { $0.id == soundID }) {
                    previousAmbientSoundID = AmbientSoundPlayer.shared.store.selectedSoundID
                    didApplyPerBookAmbient = true
                    AmbientSoundPlayer.shared.selectSound(item)
                }
            }
            .onChange(of: colorScheme) { _, newScheme in
                ThemeAutoRuleStore.shared.enterReader(
                    bookID: book.id,
                    bookTitle: book.title,
                    shelfGroup: book.shelfGroup,
                    intro: book.intro,
                    isDarkMode: newScheme == .dark,
                    themeManager: themeManager
                )
            }
            .onDisappear {
                ThemeAutoRuleStore.shared.exitReader(
                    bookID: book.id,
                    themeManager: themeManager
                )
                if didApplyPerBookAmbient,
                   let prevID = previousAmbientSoundID,
                   let prevItem = AmbientSoundItem.builtInItems.first(where: { $0.id == prevID }) {
                    AmbientSoundPlayer.shared.selectSound(prevItem)
                }
                didApplyPerBookAmbient = false
            }
    }
}

/// Settings card embedded directly inside `SceneAutomationSettingsView` for managing
/// genre-keyword & environment theme auto-switch rules.
struct ThemeAutoRulesSettingsSection: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    private enum RuleDraftKind: String, CaseIterable, Identifiable {
        case genre = "题材关键词"
        case timeWindow = "固定时段"
        case darkMode = "深色模式"
        var id: String { rawValue }
    }

    @State private var ruleStore = ThemeAutoRuleStore.shared
    @State private var draftKind: RuleDraftKind = .genre
    @State private var newKeyword = ""
    @State private var startHour = 22
    @State private var endHour = 6
    @State private var matchDarkMode = true
    @State private var selectedPackID = ""

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private let presetKeywords = ["仙侠/武侠/古言", "科幻/赛博", "悬疑/推理/诡异", "历史/权谋"]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: $ruleStore.isEnabled) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("按书籍题材自动切主题")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("进入阅读器时匹配书名/分组/简介关键词自动切换主题，退出后还原（单书固定主题优先）")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                }
            }
            .tint(palette.accent)

            if ruleStore.isEnabled {
                Divider().opacity(0.22)

                VStack(alignment: .leading, spacing: 10) {
                    Picker("触发类型", selection: $draftKind) {
                        ForEach(RuleDraftKind.allCases) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)

                    switch draftKind {
                    case .genre:
                        TextField("题材关键词（可用 / 分隔，如 仙侠/武侠/古言）", text: $newKeyword)
                            .textFieldStyle(.plain)
                            .font(.subheadline)
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(presetKeywords, id: \.self) { preset in
                                    Button {
                                        newKeyword = preset
                                    } label: {
                                        Text(preset)
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(palette.inkSecondary)
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 5)
                                            .background(palette.cardElevated, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    case .timeWindow:
                        HStack(spacing: 10) {
                            Stepper("起 \(startHour):00", value: $startHour, in: 0...23)
                                .font(.caption)
                            Stepper("止 \(endHour):00", value: $endHour, in: 0...23)
                                .font(.caption)
                        }
                        .foregroundStyle(palette.inkPrimary)
                    case .darkMode:
                        Toggle(matchDarkMode ? "进入深色外观时自动切换" : "进入浅色外观时自动切换", isOn: $matchDarkMode)
                            .font(.caption)
                            .tint(palette.accent)
                    }

                    HStack(spacing: 10) {
                        Picker("目标主题", selection: $selectedPackID) {
                            ForEach(themeManager.allPacks) { pack in
                                Text(pack.name).tag(pack.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(palette.accent)

                        Spacer()

                        Button {
                            addRuleFromDraft()
                        } label: {
                            Text("添加规则")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.primaryButtonFg)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .background(palette.primaryButtonBg, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(draftKind == .genre && newKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                if !ruleStore.rules.isEmpty {
                    Divider().opacity(0.22)

                    VStack(spacing: 8) {
                        ForEach(ruleStore.rules) { rule in
                            HStack(spacing: 10) {
                                Toggle("", isOn: Binding(
                                    get: { rule.isEnabled },
                                    set: { _ in ruleStore.toggleRule(id: rule.id) }
                                ))
                                .labelsHidden()
                                .tint(palette.accent)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(rule.triggerKind.displayLabel)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                    Text("→ \(packName(for: rule.targetThemePackID))")
                                        .font(.caption2)
                                        .foregroundStyle(palette.accent)
                                }

                                Spacer()

                                Button {
                                    ruleStore.removeRule(id: rule.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                        .foregroundStyle(palette.inkMuted)
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("删除规则")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 20, showOrnament: false)
        .onAppear {
            if selectedPackID.isEmpty, let first = themeManager.allPacks.first {
                selectedPackID = first.id
            }
        }
    }

    private func packName(for id: String) -> String {
        themeManager.allPacks.first(where: { $0.id == id })?.name ?? "未知主题"
    }

    private func addRuleFromDraft() {
        let targetID = selectedPackID.isEmpty ? (themeManager.allPacks.first?.id ?? "") : selectedPackID
        guard !targetID.isEmpty else { return }
        let trigger: ThemeAutoRule.TriggerKind
        let priority: Int
        switch draftKind {
        case .genre:
            let trimmed = newKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            trigger = .bookGenreKeyword(trimmed)
            priority = 20
            newKeyword = ""
        case .timeWindow:
            trigger = .timeWindow(startHour: startHour, endHour: endHour)
            priority = 15
        case .darkMode:
            trigger = .darkMode(matchDarkMode)
            priority = 10
        }
        ruleStore.addRule(
            ThemeAutoRule(
                isEnabled: true,
                triggerKind: trigger,
                targetThemePackID: targetID,
                priority: priority
            )
        )
    }
}
