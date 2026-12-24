import SwiftData
import SwiftUI

struct SerialCatchupBriefItem: Identifiable {
    let bookID: UUID
    let bookTitle: String
    let badgeText: String
    let recapLine: String

    var id: UUID { bookID }
}

/// Compact swipeable 4-card "今日精灵动态" banner hosted at the top of the AI Companion Hub tab.
/// Keeps Level-1 calm and uncluttered while surfacing Daily Recommendations, Serial Catch-Up, Eye-Rest/Late-Night Butler, and Daily Echo / Weekly Review.
struct AICompanionButlerCarouselCard: View {
    let shelfTitles: [String]
    let collectedBooksCount: Int
    let totalArchiveItemsCount: Int
    let todayMinutes: Int
    let dailyEcho: DailyMemoryEcho?
    let catchupBriefs: [SerialCatchupBriefItem]
    let palette: AppSkinPalette
    let onTapMascot: () -> Void
    let onOpenWeeklyReport: () -> Void
    let onOpenEchoBook: (UUID) -> Void

    @State private var butler = AICompanionButlerStore.shared
    @State private var mascotStore = AICompanionMascotStore.shared
    @State private var pageIndex: Int = 0

    var body: some View {
        VStack(spacing: 8) {
            TabView(selection: $pageIndex) {
                dailyRecommendationPage
                    .tag(0)
                serialCatchupPage
                    .tag(1)
                eyeRestButlerPage
                    .tag(2)
                dailyEchoAndWeeklyPage
                    .tag(3)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 158)

            // Subtle capsule pager dots + quick labels
            HStack(spacing: 12) {
                pagerTabButton(title: "每日荐书", index: 0)
                pagerTabButton(title: catchupBriefs.isEmpty ? "追更接续" : "追更(\(catchupBriefs.count))", index: 1)
                pagerTabButton(title: "护眼", index: 2)
                pagerTabButton(title: "温故周报", index: 3)
            }
            .padding(.bottom, 2)
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
    }

    // MARK: - Page 1: Serial Update & Fatten Catch-Up Brief

    private var serialCatchupPage: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("养肥与追更接续")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("用已收集的前情摘要与伏笔，零消耗帮你快速衔接连载")
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                }
                Spacer()
            }

            if !catchupBriefs.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(catchupBriefs.prefix(2)) { item in
                        Button {
                            onOpenEchoBook(item.bookID)
                        } label: {
                            HStack(spacing: 7) {
                                Text("《\(item.bookTitle)》")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)
                                Text(item.badgeText)
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(palette.primaryButtonFg)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(palette.accent, in: Capsule())
                                    .fixedSize(horizontal: true, vertical: false)
                                Text(item.recapLine)
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineLimit(1)
                                Spacer(minLength: 2)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(palette.inkMuted)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(palette.cardSurface.opacity(palette.isDarkAppearance ? 0.55 : 0.78), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                Text("当前书架暂无新更连载或养肥中书籍；追更雷达发现新章时，这里会自动为你拼好上情衔接摘要。")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineSpacing(2.5)
                    .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
    }

    private func pagerTabButton(title: String, index: Int) -> some View {
        let active = (pageIndex == index)
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                pageIndex = index
            }
        } label: {
            HStack(spacing: 4) {
                Circle()
                    .fill(active ? palette.accent : palette.inkMuted.opacity(0.35))
                    .frame(width: active ? 6 : 5, height: active ? 6 : 5)
                Text(title)
                    .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? palette.accent : palette.inkMuted)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Page 0: Daily AI Book Recommendations

    private var dailyRecommendationPage: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(action: onTapMascot) {
                    AIMascotAvatarView(size: 32)
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 1) {
                    Text("每日伴读荐书")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("已整理 \(collectedBooksCount) 本书 · 共 \(totalArchiveItemsCount) 项档案")
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                }
                Spacer()

                Button {
                    triggerRecommendations(force: true)
                } label: {
                    if butler.isGeneratingRecommendations {
                        ProgressView().controlSize(.mini).tint(palette.accent)
                            .frame(width: 28, height: 28)
                    } else {
                        Label(butler.hasFreshDailyRecommendations ? "换一批" : "生成荐书", systemImage: "sparkles")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 9)
                            .frame(minHeight: 28)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                    }
                }
                .buttonStyle(.plain)
                .disabled(butler.isGeneratingRecommendations)
            }

            if !butler.dailyRecommendations.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(butler.dailyRecommendations.prefix(2)) { rec in
                        Button {
                            LegadoUIBridge.shared.openSearch(keyword: rec.title)
                        } label: {
                            HStack(spacing: 6) {
                                Text("《\(rec.title)》")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)
                                if !rec.genre.isEmpty {
                                    Text(rec.genre)
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(palette.accent)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(palette.accent.opacity(0.12), in: Capsule())
                                        .fixedSize(horizontal: true, vertical: false)
                                }
                                Text(rec.reason)
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineLimit(1)
                                Spacer(minLength: 2)
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(palette.accent)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(palette.cardSurface.opacity(palette.isDarkAppearance ? 0.55 : 0.78), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else if let err = butler.recommendationError {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(3)
                    .padding(.top, 4)
            } else {
                Text("结合你书架的在读口味与防雷偏好，点击右上角「生成荐书」获取今日精选书单，点书名即可一键搜源。")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineSpacing(2.5)
                    .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
    }

    // MARK: - Page 1: Eye-Rest & Late-Night Butler

    private var eyeRestButlerPage: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                AIMascotAvatarView(size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(mascotStore.activeDisplayName) · 护眼管家")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("今日已读 \(todayMinutes) 分钟 · 久读/深夜正文主动气泡提醒")
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                }
                Spacer()
                Button("调整", action: onOpenWeeklyReport)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 9)
                    .frame(minHeight: 28)
                    .background(palette.accent.opacity(0.12), in: Capsule())
                    .buttonStyle(.plain)
            }

            HStack(spacing: 10) {
                reminderTogglePill(
                    icon: "eye",
                    title: "连读 \(butler.continuousReadingMinutes) 分钟提醒",
                    isOn: Binding(
                        get: { butler.restReminderEnabled },
                        set: { butler.restReminderEnabled = $0 }
                    )
                )
                reminderTogglePill(
                    icon: "moon.stars",
                    title: "深夜 \(butler.lateNightTimeLabel) 催睡",
                    isOn: Binding(
                        get: { butler.lateNightReminderEnabled },
                        set: { butler.lateNightReminderEnabled = $0 }
                    )
                )
            }

            Text("正文阅读时无需开启额外弹窗，连读达标或夜深时伴读精灵会悄悄冒出温和气泡提醒歇眼。")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
                .lineLimit(2)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
    }

    private func reminderTogglePill(icon: String, title: String, isOn: Binding<Bool>) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(AppMotion.snappy) {
                isOn.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isOn.wrappedValue ? palette.primaryButtonFg : palette.inkMuted)
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isOn.wrappedValue ? palette.primaryButtonFg : palette.inkSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(
                isOn.wrappedValue ? palette.accent : palette.cardSurface.opacity(palette.isDarkAppearance ? 0.6 : 0.85),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isOn.wrappedValue ? Color.clear : palette.cardBorder, lineWidth: 0.6)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Page 2: Daily Echo & Weekly Review

    private var dailyEchoAndWeeklyPage: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "quote.bubble.fill")
                    .font(.subheadline)
                    .foregroundStyle(palette.accent)
                Text(dailyEcho?.badge ?? "温故知新 · 周度简报")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                if let echo = dailyEcho {
                    Text("《\(echo.bookTitle)》")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
                Spacer()
                Button("周报短评 ›", action: onOpenWeeklyReport)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 9)
                    .frame(minHeight: 28)
                    .background(palette.accent.opacity(0.12), in: Capsule())
                    .buttonStyle(.plain)
            }

            if let echo = dailyEcho {
                Button {
                    onOpenEchoBook(echo.bookID)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(echo.content)
                            .font(.caption)
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                            .lineSpacing(2.5)
                        if !echo.chapterLabel.isEmpty {
                            Text(echo.chapterLabel)
                                .font(.caption2)
                                .foregroundStyle(palette.accent)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.cardSurface.opacity(palette.isDarkAppearance ? 0.55 : 0.78), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            } else {
                Text("你在阅读中的划线批注、待回收伏笔和剧情摘要，会每天挑一条在这里回放温故；点右上角可查看本周伴读短评。")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineSpacing(2.5)
                    .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
    }

    private func triggerRecommendations(force: Bool) {
        let taste = TasteProfileStore.shared
        let preferred = taste.topPreferredTags.map(\.tag)
        let avoided = taste.topAvoidedTags.map(\.tag)
        Task {
            await butler.refreshDailyRecommendations(
                shelfTitles: shelfTitles,
                preferredTags: preferred,
                avoidedTags: avoided,
                force: force
            )
        }
    }
}

/// Level-2 sheet combining Weekly AI Reading Review and Eye-Rest / Late-Night reminder settings.
struct AICompanionButlerWeeklySheet: View {
    @Environment(\.dismiss) private var dismiss

    let weeklyMinutes: Int
    let activeDays: Int
    let topBookTitles: [String]
    let totalCharacters: Int
    let totalClues: Int
    let totalCodex: Int
    let palette: AppSkinPalette

    @State private var butler = AICompanionButlerStore.shared

    private let restIntervalOptions = [25, 35, 45, 60]
    private let lateNightOptions: [(Int, Int, String)] = [
        (22, 30, "22:30"),
        (23, 0, "23:00"),
        (23, 30, "23:30"),
        (0, 0, "00:00")
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    weeklyStatsCard
                    weeklyReviewCard
                    butlerReminderSettingsCard
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("伴读管家与周报")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
        }
    }

    private var weeklyStatsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                AIMascotAvatarView(size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text("近 7 天阅读足迹")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text(topBookTitles.isEmpty ? "本周尚未产生阅读记录" : "主要在读：\(topBookTitles.prefix(3).joined(separator: "、"))")
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                }
            }

            HStack(spacing: 8) {
                metricBox(value: "\(weeklyMinutes)", unit: "分钟", label: "本周阅读")
                metricBox(value: "\(activeDays)", unit: "天", label: "活跃天数")
                metricBox(value: "\(totalCharacters + totalClues + totalCodex)", unit: "项", label: "AI 档案")
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private func metricBox(value: String, unit: String, label: String) -> some View {
        VStack(spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(palette.accent)
                Text(unit)
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }
            Text(label)
                .font(.caption2)
                .foregroundStyle(palette.inkSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var weeklyReviewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("AI 伴读周评")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Button {
                    Task {
                        await butler.generateWeeklyReview(
                            totalMinutes: weeklyMinutes,
                            activeDays: activeDays,
                            topBookTitles: topBookTitles,
                            totalCharacters: totalCharacters,
                            totalClues: totalClues,
                            totalCodex: totalCodex,
                            force: true
                        )
                    }
                } label: {
                    if butler.isGeneratingWeeklyReview {
                        ProgressView().controlSize(.mini).tint(palette.accent)
                    } else {
                        Label(butler.weeklyReview == nil ? "生成本周短评" : "重新生成", systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                }
                .buttonStyle(.plain)
                .disabled(butler.isGeneratingWeeklyReview)
            }

            if let review = butler.weeklyReview {
                Text(review.summaryText)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                    .lineSpacing(4)
                Text("生成于 \(review.generatedAt, style: .date) · \(review.weekKey)")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            } else if let err = butler.weeklyReviewError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(palette.accent)
            } else {
                Text("点击右上角，让伴读精灵用当前人设口吻为你的本周阅读写一段 150 字短评。")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 16)
    }

    private var butlerReminderSettingsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("精灵护眼与休息提醒")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)

            Toggle(isOn: Binding(
                get: { butler.restReminderEnabled },
                set: { butler.restReminderEnabled = $0 }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("连读护眼提醒")
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                    Text("连续阅读达到设定时长后，正文小精灵冒出温和歇眼气泡")
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                }
            }
            .tint(palette.accent)

            if butler.restReminderEnabled {
                HStack(spacing: 8) {
                    ForEach(restIntervalOptions, id: \.self) { mins in
                        let active = butler.continuousReadingMinutes == mins
                        Button {
                            butler.continuousReadingMinutes = mins
                        } label: {
                            Text("\(mins) 分钟")
                                .font(.caption2.weight(active ? .semibold : .medium))
                                .foregroundStyle(active ? palette.primaryButtonFg : palette.inkSecondary)
                                .frame(maxWidth: .infinity, minHeight: 32)
                                .background(active ? palette.accent : palette.cardElevated, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider().opacity(0.35)

            Toggle(isOn: Binding(
                get: { butler.lateNightReminderEnabled },
                set: { butler.lateNightReminderEnabled = $0 }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("深夜早睡提醒")
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                    Text("超过设定时间仍在正文阅读时，当晚温和提醒一次")
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                }
            }
            .tint(palette.accent)

            if butler.lateNightReminderEnabled {
                HStack(spacing: 8) {
                    ForEach(lateNightOptions, id: \.2) { h, m, label in
                        let active = butler.lateNightHour == h && butler.lateNightMinute == m
                        Button {
                            butler.lateNightHour = h
                            butler.lateNightMinute = m
                        } label: {
                            Text(label)
                                .font(.caption2.weight(active ? .semibold : .medium))
                                .foregroundStyle(active ? palette.primaryButtonFg : palette.inkSecondary)
                                .frame(maxWidth: .infinity, minHeight: 32)
                                .background(active ? palette.accent : palette.cardElevated, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }
}

/// Sheet launched from the "+" toolbar button in AI Companion Hub so users can start collecting
/// for any unarchived bookshelf novel without cluttering the main archive list.
struct AICompanionAddBookArchiveSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let unarchivedBooks: [Book]
    let palette: AppSkinPalette
    let onStartCollect: (Book) -> Void

    @State private var query = ""
    @State private var showArchiveImporter = false
    @State private var importFeedback: String? = nil

    private var filtered: [Book] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return unarchivedBooks }
        return unarchivedBooks.filter {
            $0.title.lowercased().contains(q) || $0.author.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 10) {
                    Button {
                        showArchiveImporter = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "square.and.arrow.down")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("导入伴读档案包 (.guanyearchive)")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                Text("导入书友分享的人物头像、设定与时间线，按你的进度自动防剧透")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkMuted)
                        }
                        .padding(13)
                        .studyCard(palette, cornerRadius: 14)
                    }
                    .buttonStyle(.plain)

                    if let importFeedback {
                        Text(importFeedback)
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                            .padding(11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .studyCard(palette, cornerRadius: 12)
                    }

                    if unarchivedBooks.isEmpty {
                        VStack(spacing: 10) {
                            AIMascotAvatarView(size: 58)
                            Text("书架里的所有小说都已建档")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                        }
                        .padding(28)
                        .frame(maxWidth: .infinity)
                        .studyCard(palette, cornerRadius: 16)
                    } else {
                        ForEach(filtered) { book in
                            HStack(spacing: 12) {
                                AICompanionBookMiniCover(book: book, palette: palette, width: 42, height: 58)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(book.title)
                                        .font(.bookSerif(size: 15, weight: .semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                        .lineLimit(1)
                                    Text("当前读至第 \(book.currentChapterIndex + 1) 章")
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkSecondary)
                                }
                                Spacer(minLength: 4)
                                Button {
                                    onStartCollect(book)
                                    dismiss()
                                } label: {
                                    Label("开始收集", systemImage: "sparkles")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.primaryButtonFg)
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 34)
                                        .background(palette.accent, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(12)
                            .studyCard(palette, cornerRadius: 14)
                        }
                    }
                }
                .padding(16)
            }
            .searchable(text: $query, prompt: "搜索书架未建档书籍")
            .studyCanvas(palette)
            .navigationTitle("新建书籍 AI 档案")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
            .fileImporter(
                isPresented: $showArchiveImporter,
                allowedContentTypes: [.item]
            ) { result in
                switch result {
                case .success(let url):
                    let granted = url.startAccessingSecurityScopedResource()
                    defer { if granted { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let data = try Data(contentsOf: url)
                        let outcome = try AICompanionArchivePackageService.importPackage(
                            from: data,
                            modelContext: modelContext
                        )
                        importFeedback = outcome.summaryMessage
                    } catch {
                        importFeedback = "导入失败：\(error.localizedDescription)"
                    }
                case .failure(let err):
                    importFeedback = "读取文件失败：\(err.localizedDescription)"
                }
            }
        }
    }
}
