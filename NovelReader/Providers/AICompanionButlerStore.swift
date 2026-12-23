import Foundation
import Observation

struct DailyBookRecommendation: Identifiable, Equatable, Codable, Sendable {
    let id: UUID
    let title: String
    let author: String
    let genre: String
    let reason: String

    init(
        id: UUID = UUID(),
        title: String,
        author: String = "",
        genre: String = "",
        reason: String
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.genre = genre
        self.reason = reason
    }

    /// Parses lines in format: `书名｜作者｜题材｜推荐理由` (tolerant of list prefixes and half-width `|`).
    nonisolated static func parse(_ raw: String, excludingExistingTitles existing: Set<String> = []) -> [DailyBookRecommendation] {
        var out: [DailyBookRecommendation] = []
        var seen = Set<String>()
        let excludedLower = Set(existing.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })

        for rawLine in raw.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            while let first = line.first, "-*•·0123456789.、)）# ".contains(first) {
                line.removeFirst()
            }
            line = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let parts = line
                .replacingOccurrences(of: "|", with: "｜")
                .components(separatedBy: "｜")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard parts.count >= 2 else { continue }

            let title = parts[0].trimmingCharacters(in: CharacterSet(charactersIn: "《》「」【】\"' *"))
            guard title.count >= 2, title.count <= 26, !title.contains("书名") else { continue }
            let normTitle = title.lowercased()
            guard !seen.contains(normTitle), !excludedLower.contains(normTitle) else { continue }

            let author: String
            let genre: String
            let reason: String
            if parts.count >= 4 {
                author = parts[1].replacingOccurrences(of: "作者：", with: "")
                genre = parts[2].replacingOccurrences(of: "题材：", with: "")
                reason = parts[3].replacingOccurrences(of: "推荐理由：", with: "").replacingOccurrences(of: "理由：", with: "")
            } else if parts.count == 3 {
                author = ""
                genre = parts[1].replacingOccurrences(of: "题材：", with: "")
                reason = parts[2].replacingOccurrences(of: "推荐理由：", with: "").replacingOccurrences(of: "理由：", with: "")
            } else {
                author = ""
                genre = ""
                reason = parts[1]
            }
            guard reason.count >= 4 else { continue }
            seen.insert(normTitle)
            out.append(
                DailyBookRecommendation(
                    title: title,
                    author: String(author.prefix(20)),
                    genre: String(genre.prefix(16)),
                    reason: String(reason.prefix(120))
                )
            )
            if out.count >= 3 { break }
        }
        return out
    }
}

struct ReaderButlerReminder: Identifiable, Equatable, Sendable {
    enum Kind: String, Equatable, Sendable {
        case eyeRest
        case lateNight
    }

    let id: String
    let kind: Kind
    let title: String
    let message: String
}

struct DailyMemoryEcho: Equatable, Sendable {
    let bookID: UUID
    let bookTitle: String
    let badge: String
    let content: String
    let chapterLabel: String
}

struct WeeklyCompanionReview: Equatable, Codable, Sendable {
    let weekKey: String
    let summaryText: String
    let generatedAt: Date
}

private struct DailyRecommendationCachePayload: Codable {
    let dayKey: String
    let items: [DailyBookRecommendation]
}

/// Reading Butler store powering daily AI book recommendations, gentle eye-rest & late-night reminders,
/// local daily memory echoes, and weekly AI reading reviews — all cached locally to keep API usage minimal.
@Observable
@MainActor
final class AICompanionButlerStore {
    static let shared = AICompanionButlerStore()

    private enum Keys {
        static let restReminderEnabled = "ai.butler.restReminderEnabled.v1"
        static let continuousMinutes = "ai.butler.continuousMinutes.v1"
        static let lateNightEnabled = "ai.butler.lateNightEnabled.v1"
        static let lateNightHour = "ai.butler.lateNightHour.v1"
        static let lateNightMinute = "ai.butler.lateNightMinute.v1"
        static let dismissedLateNightDayKey = "ai.butler.dismissedLateNightDayKey.v1"
        static let dailyRecsJSON = "ai.butler.dailyRecsJSON.v1"
        static let weeklyReviewJSON = "ai.butler.weeklyReviewJSON.v1"
    }

    private let defaults: UserDefaults

    var restReminderEnabled: Bool {
        didSet { defaults.set(restReminderEnabled, forKey: Keys.restReminderEnabled) }
    }

    var continuousReadingMinutes: Int {
        didSet { defaults.set(continuousReadingMinutes, forKey: Keys.continuousMinutes) }
    }

    var lateNightReminderEnabled: Bool {
        didSet { defaults.set(lateNightReminderEnabled, forKey: Keys.lateNightEnabled) }
    }

    var lateNightHour: Int {
        didSet { defaults.set(lateNightHour, forKey: Keys.lateNightHour) }
    }

    var lateNightMinute: Int {
        didSet { defaults.set(lateNightMinute, forKey: Keys.lateNightMinute) }
    }

    private(set) var dailyRecommendations: [DailyBookRecommendation] = []
    private(set) var dailyRecommendationsDayKey: String = ""
    private(set) var isGeneratingRecommendations = false
    private(set) var recommendationError: String? = nil

    private(set) var weeklyReview: WeeklyCompanionReview? = nil
    private(set) var isGeneratingWeeklyReview = false
    private(set) var weeklyReviewError: String? = nil

    private var lastEyeRestAcknowledgedMinute: Int = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Keys.restReminderEnabled) == nil {
            self.restReminderEnabled = true
        } else {
            self.restReminderEnabled = defaults.bool(forKey: Keys.restReminderEnabled)
        }
        let mins = defaults.integer(forKey: Keys.continuousMinutes)
        self.continuousReadingMinutes = mins >= 15 ? mins : 45
        if defaults.object(forKey: Keys.lateNightEnabled) == nil {
            self.lateNightReminderEnabled = true
        } else {
            self.lateNightReminderEnabled = defaults.bool(forKey: Keys.lateNightEnabled)
        }
        if defaults.object(forKey: Keys.lateNightHour) == nil {
            self.lateNightHour = 23
            self.lateNightMinute = 30
        } else {
            self.lateNightHour = defaults.integer(forKey: Keys.lateNightHour)
            self.lateNightMinute = defaults.integer(forKey: Keys.lateNightMinute)
        }
        loadCaches()
    }

    var lateNightTimeLabel: String {
        String(format: "%02d:%02d", lateNightHour, lateNightMinute)
    }

    var hasFreshDailyRecommendations: Bool {
        !dailyRecommendations.isEmpty && dailyRecommendationsDayKey == Self.todayKey()
    }

    // MARK: - Eye-Rest & Late-Night Reminder Evaluation

    func resetSessionEyeRestCounter() {
        lastEyeRestAcknowledgedMinute = 0
    }

    func acknowledgeReminder(_ reminder: ReaderButlerReminder, currentContinuousMinutes: Int, now: Date = Date()) {
        switch reminder.kind {
        case .eyeRest:
            lastEyeRestAcknowledgedMinute = max(lastEyeRestAcknowledgedMinute, currentContinuousMinutes)
        case .lateNight:
            defaults.set(Self.todayKey(for: now), forKey: Keys.dismissedLateNightDayKey)
        }
    }

    func evaluateReminder(
        continuousMinutes: Int,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> ReaderButlerReminder? {
        let interval = max(15, continuousReadingMinutes)
        if restReminderEnabled,
           continuousMinutes >= interval,
           continuousMinutes - lastEyeRestAcknowledgedMinute >= interval {
            return ReaderButlerReminder(
                id: "eye-\(continuousMinutes / interval)",
                kind: .eyeRest,
                title: "护眼休息提醒",
                message: "已经连续阅读 \(continuousMinutes) 分钟啦，远眺 20 秒让眼睛歇歇吧～"
            )
        }

        if lateNightReminderEnabled {
            let today = Self.todayKey(for: now)
            let dismissedDay = defaults.string(forKey: Keys.dismissedLateNightDayKey) ?? ""
            if dismissedDay != today {
                let comps = calendar.dateComponents([.hour, .minute], from: now)
                let h = comps.hour ?? 0
                let m = comps.minute ?? 0
                let isLate: Bool
                if lateNightHour >= 20 {
                    isLate = (h > lateNightHour) || (h == lateNightHour && m >= lateNightMinute) || (h < 5)
                } else {
                    isLate = (h > lateNightHour) || (h == lateNightHour && m >= lateNightMinute)
                }
                if isLate {
                    return ReaderButlerReminder(
                        id: "night-\(today)",
                        kind: .lateNight,
                        title: "深夜休息提醒",
                        message: "现在已经超过 \(lateNightTimeLabel) 了，今晚先读到这里，早点休息护眼哦～"
                    )
                }
            }
        }
        return nil
    }

    // MARK: - Daily AI Book Recommendations

    func refreshDailyRecommendations(
        shelfTitles: [String],
        preferredTags: [String],
        avoidedTags: [String],
        force: Bool = false
    ) async {
        let today = Self.todayKey()
        if !force, hasFreshDailyRecommendations { return }
        guard !isGeneratingRecommendations else { return }

        isGeneratingRecommendations = true
        recommendationError = nil
        defer { isGeneratingRecommendations = false }

        let config: AICompanionRequestConfiguration
        do {
            config = try AIReadingCompanionStore.shared.captureRequestConfiguration(tier: .fast)
        } catch {
            recommendationError = error.localizedDescription
            return
        }

        let recentList = shelfTitles.prefix(10).joined(separator: "、")
        let liked = preferredTags.prefix(6).joined(separator: "、")
        let avoided = avoidedTags.prefix(6).joined(separator: "、")

        let system = """
        你是「观页」书房的 AI 伴读荐书官。根据读者书架的近期偏好，每天精选 3 本口碑扎实、风格契合的中文小说推荐（不要推荐已在书架里的书）。
        严格按每行一条、全角竖线「｜」分隔输出，不要编号或多余说明：
        书名｜作者｜题材｜一句话推荐理由（35字以内，突出看点且不剧透）
        """
        let user = """
        今日日期：\(today)
        读者近期在读书单：\(recentList.isEmpty ? "（暂无，推荐高口碑经典网文或出版小说）" : recentList)
        偏好标签：\(liked.isEmpty ? "不限" : liked)
        避雷标签（严禁推荐）：\(avoided.isEmpty ? "无" : avoided)
        """

        do {
            let reply = try await AIReadingCompanionStore.shared.askWithPrompt(
                systemPrompt: system,
                userPrompt: user,
                maxTokens: 600,
                tier: .fast,
                configuration: config,
                usageContext: AICompanionUsageContext(bookTitle: "今日荐书", taskTag: "每日荐书")
            )
            let parsed = DailyBookRecommendation.parse(reply, excludingExistingTitles: Set(shelfTitles))
            if parsed.isEmpty {
                recommendationError = "模型返回格式暂无法解析，请稍后再试"
                return
            }
            dailyRecommendations = parsed
            dailyRecommendationsDayKey = today
            if let data = try? JSONEncoder().encode(DailyRecommendationCachePayload(dayKey: today, items: parsed)) {
                defaults.set(data, forKey: Keys.dailyRecsJSON)
            }
        } catch {
            recommendationError = error.localizedDescription
        }
    }

    // MARK: - Weekly AI Reading Review

    func generateWeeklyReview(
        totalMinutes: Int,
        activeDays: Int,
        topBookTitles: [String],
        totalCharacters: Int,
        totalClues: Int,
        totalCodex: Int,
        force: Bool = false
    ) async {
        let weekKey = Self.currentWeekKey()
        if !force, let cached = weeklyReview, cached.weekKey == weekKey { return }
        guard !isGeneratingWeeklyReview else { return }

        isGeneratingWeeklyReview = true
        weeklyReviewError = nil
        defer { isGeneratingWeeklyReview = false }

        let config: AICompanionRequestConfiguration
        do {
            config = try AIReadingCompanionStore.shared.captureRequestConfiguration(tier: .fast)
        } catch {
            weeklyReviewError = error.localizedDescription
            return
        }

        let personaName = AIReadingCompanionStore.shared.persona.displayName
        let system = """
        你是「观页」书房的 AI 伴读管家（当前口吻：\(personaName)）。
        请根据读者本周的阅读统计，写一段 110–170 字温暖、具体、有书卷气的周度伴读短评，末尾给一句护眼或下周阅读小建议。不要使用 Markdown 标题。
        """
        let booksPart = topBookTitles.isEmpty ? "暂无记录" : topBookTitles.prefix(5).joined(separator: "、")
        let user = """
        本周统计（\(weekKey)）：
        - 阅读时长：\(totalMinutes) 分钟（活跃 \(activeDays) 天）
        - 主要在读：\(booksPart)
        - 已归档 AI 档案：人物 \(totalCharacters) 位、伏笔 \(totalClues) 条、设定 \(totalCodex) 项
        """

        do {
            let reply = try await AIReadingCompanionStore.shared.askWithPrompt(
                systemPrompt: system,
                userPrompt: user,
                maxTokens: 450,
                tier: .fast,
                configuration: config,
                usageContext: AICompanionUsageContext(bookTitle: "周度伴读简报", taskTag: "阅读周报")
            )
            let cleaned = reply.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else {
                weeklyReviewError = "未生成有效周评，请重试"
                return
            }
            let record = WeeklyCompanionReview(weekKey: weekKey, summaryText: cleaned, generatedAt: Date())
            weeklyReview = record
            if let data = try? JSONEncoder().encode(record) {
                defaults.set(data, forKey: Keys.weeklyReviewJSON)
            }
        } catch {
            weeklyReviewError = error.localizedDescription
        }
    }

    // MARK: - Deterministic Daily Local Memory Echo (Zero Token)

    nonisolated static func pickDailyEcho(
        notes: [(bookID: UUID, bookTitle: String, excerpt: String, content: String, chapterTitle: String)],
        clues: [ForeshadowingClue],
        digests: [(bookID: UUID, bookTitle: String, digest: AICompanionPlotDigest)],
        dayKey: String = AICompanionButlerStore.todayKey()
    ) -> DailyMemoryEcho? {
        var candidates: [DailyMemoryEcho] = []
        for n in notes {
            let text = !n.excerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? n.excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
                : n.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.count >= 6 else { continue }
            candidates.append(
                DailyMemoryEcho(
                    bookID: n.bookID,
                    bookTitle: n.bookTitle,
                    badge: "书摘回响",
                    content: String(text.prefix(110)),
                    chapterLabel: n.chapterTitle
                )
            )
        }
        for c in clues where c.status == .pending {
            guard c.note.count >= 6 else { continue }
            candidates.append(
                DailyMemoryEcho(
                    bookID: c.bookID,
                    bookTitle: c.bookTitle,
                    badge: "待回收伏笔",
                    content: String(c.note.prefix(110)),
                    chapterLabel: "第 \(c.chapterIndex + 1) 章"
                )
            )
        }
        for d in digests {
            guard d.digest.summary.count >= 10 else { continue }
            candidates.append(
                DailyMemoryEcho(
                    bookID: d.bookID,
                    bookTitle: d.bookTitle,
                    badge: "前情温故",
                    content: String(d.digest.summary.prefix(110)),
                    chapterLabel: d.digest.rangeLabel
                )
            )
        }
        guard !candidates.isEmpty else { return nil }
        let hash = dayKey.utf8.reduce(5381) { (($0 << 5) &+ $0) &+ Int($1) }
        let idx = abs(hash) % candidates.count
        return candidates[idx]
    }

    // MARK: - Helpers

    private func loadCaches() {
        if let data = defaults.data(forKey: Keys.dailyRecsJSON),
           let decoded = try? JSONDecoder().decode(DailyRecommendationCachePayload.self, from: data) {
            dailyRecommendations = decoded.items
            dailyRecommendationsDayKey = decoded.dayKey
        }
        if let data = defaults.data(forKey: Keys.weeklyReviewJSON),
           let decoded = try? JSONDecoder().decode(WeeklyCompanionReview.self, from: data) {
            weeklyReview = decoded
        }
    }

    nonisolated static func todayKey(for date: Date = Date()) -> String {
        ReadingStatsCalculator.dayKey(for: date)
    }

    nonisolated static func currentWeekKey(for date: Date = Date(), calendar: Calendar = .current) -> String {
        let year = calendar.component(.yearForWeekOfYear, from: date)
        let week = calendar.component(.weekOfYear, from: date)
        return String(format: "%04d-W%02d", year, week)
    }
}
