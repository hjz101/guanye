import SwiftUI
import UIKit

// MARK: - Resolved Poster Visual Tokens (100% derived from AppSkinPalette)

struct MonthlyReportPosterTheme {
    let bg: Color
    let bgSecondary: Color
    let surface: Color
    let elevated: Color
    let ink: Color
    let inkSecondary: Color
    let inkMuted: Color
    let accent: Color
    let accentSecondary: Color
    let border: Color
    let highlightFg: Color
    let texture: ReaderPaperTexture
    let isDark: Bool

    static func resolve(
        paperStyle: MonthlyReportPaperStyle,
        palette: AppSkinPalette,
        colorScheme: ColorScheme
    ) -> MonthlyReportPosterTheme {
        switch paperStyle {
        case .followTheme:
            let dark = palette.isDarkAppearance || colorScheme == .dark
            let secondaryAccent = dark
                ? AppSkinPalette.QuotePaperColors.walnutNight.accent
                : AppSkinPalette.QuotePaperColors.celadon.accent
            return MonthlyReportPosterTheme(
                bg: palette.canvasTop,
                bgSecondary: palette.canvasBottom,
                surface: palette.cardSurface,
                elevated: palette.cardElevated,
                ink: palette.inkPrimary,
                inkSecondary: palette.inkSecondary,
                inkMuted: palette.inkMuted,
                accent: palette.accent,
                accentSecondary: secondaryAccent,
                border: palette.cardBorder,
                highlightFg: AppSkinPalette.covers.highlight,
                texture: dark ? .none : .xuanPaper,
                isDark: dark
            )

        case .warmPaper:
            let paper = AppSkinPalette.QuotePaperColors.parchment
            let celadon = AppSkinPalette.QuotePaperColors.celadon
            return MonthlyReportPosterTheme(
                bg: paper.paper,
                bgSecondary: paper.paper.opacity(0.92),
                surface: AppSkinPalette.QuotePaperColors.warmLinen.paper.opacity(0.76),
                elevated: paper.ink.opacity(0.05),
                ink: paper.ink,
                inkSecondary: paper.ink.opacity(0.72),
                inkMuted: paper.ink.opacity(0.46),
                accent: paper.accent,
                accentSecondary: celadon.accent,
                border: paper.ink.opacity(0.12),
                highlightFg: AppSkinPalette.covers.highlight,
                texture: .xuanPaper,
                isDark: false
            )

        case .midnightInk:
            let night = AppSkinPalette.QuotePaperColors.walnutNight
            let warmAccent = AppSkinPalette.QuotePaperColors.parchment.accent
            return MonthlyReportPosterTheme(
                bg: night.paper,
                bgSecondary: night.paper.opacity(0.94),
                surface: night.ink.opacity(0.08),
                elevated: night.ink.opacity(0.11),
                ink: night.ink,
                inkSecondary: night.ink.opacity(0.74),
                inkMuted: night.ink.opacity(0.48),
                accent: night.accent,
                accentSecondary: warmAccent,
                border: night.ink.opacity(0.14),
                highlightFg: AppSkinPalette.covers.highlight,
                texture: .kraft,
                isDark: true
            )
        }
    }

    var htmlTokens: MonthlyReportHTMLBuilder.ThemeTokens {
        MonthlyReportHTMLBuilder.ThemeTokens(
            isDark: isDark,
            bgHex: Self.hexString(from: bg, fallback: isDark ? "#121419" : "#F6F1E6"),
            surfaceHex: Self.hexString(from: surface, fallback: isDark ? "#1E2128" : "#FAF8F4"),
            elevatedHex: Self.hexString(from: elevated, fallback: isDark ? "#262A33" : "#EFECE4"),
            inkHex: Self.hexString(from: ink, fallback: isDark ? "#EDF0F5" : "#2E241A"),
            inkSecondaryHex: Self.hexString(from: inkSecondary, fallback: isDark ? "#B0B6C2" : "#5D5247"),
            inkMutedHex: Self.hexString(from: inkMuted, fallback: isDark ? "#7F8694" : "#8B8074"),
            accentHex: Self.hexString(from: accent, fallback: isDark ? "#38BDF8" : "#B84733"),
            accentSecondaryHex: Self.hexString(from: accentSecondary, fallback: "#0D9488"),
            borderHex: Self.hexString(from: border, fallback: isDark ? "#2F3542" : "#E2D9C9")
        )
    }

    private static func hexString(from color: Color, fallback: String) -> String {
        let ui = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard ui.getRed(&r, green: &g, blue: &b, alpha: &a) else { return fallback }
        return String(format: "#%02X%02X%02X", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
    }
}

// MARK: - Shared Mini Hardcover Book Thumbnail (Sync UIImage for crisp 3x PNG Export)

struct MonthlyReportMiniCover: View {
    let title: String
    let image: UIImage?
    let isAudiobook: Bool
    let theme: MonthlyReportPosterTheme
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: height)
                    .clipped()
            } else {
                ZStack {
                    LinearGradient(
                        colors: [
                            (isAudiobook ? theme.accentSecondary : theme.accent).opacity(theme.isDark ? 0.45 : 0.24),
                            theme.elevated
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    VStack(spacing: 3) {
                        Text(String(title.prefix(4)))
                            .font(.bookSerif(size: max(9, width * 0.21), weight: .bold))
                            .foregroundStyle(theme.ink)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .padding(.horizontal, 4)
                    }
                }
                .frame(width: width, height: height)
            }

            if isAudiobook {
                Image(systemName: "headphones")
                    .font(.system(size: max(8, width * 0.19), weight: .bold))
                    .foregroundStyle(theme.highlightFg)
                    .padding(3)
                    .background(theme.accentSecondary.opacity(0.92), in: Circle())
                    .padding(3)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 0.7)
        )
    }
}

// MARK: - Template 1: 书房月刊 (Plan A · Oriental Study Editorial Journal)

struct MonthlyReportStudyJournalCard: View {
    let report: MonthlyReadingReport
    let preferences: MonthlyReportPreferences
    let theme: MonthlyReportPosterTheme
    let coversByBookKey: [String: UIImage]

    var body: some View {
        ZStack {
            LinearGradient(colors: [theme.bg, theme.bgSecondary], startPoint: .top, endPoint: .bottom)
            ProceduralPaperTextureView(texture: theme.texture, intensity: 0.45, isDark: theme.isDark)

            VStack(alignment: .leading, spacing: 18) {
                headerRow
                heroSection
                if preferences.isModuleVisible(.calendarOrRhythm) {
                    calendarSection
                }
                if preferences.isModuleVisible(.metricsGrid) {
                    metricsBentoGrid
                }
                if preferences.isModuleVisible(.topBooks), !report.topBooks.isEmpty {
                    topBooksSection
                } else if preferences.hideBookList {
                    privacyPlaceholder
                }
                if preferences.isModuleVisible(.excerpt), let excerpt = report.topExcerpt {
                    excerptSection(excerpt)
                }
                if preferences.isModuleVisible(.tasteTags), !report.tasteTags.isEmpty {
                    tasteTagsRow
                }
                footerLine
            }
            .padding(22)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
                .padding(8)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var headerRow: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("VOL. \(report.year)·\(String(format: "%02d", report.month))")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .tracking(1.6)
                    .foregroundStyle(theme.inkMuted)
                Text("\(report.chineseMonthName) · 书房月刊")
                    .font(.bookSerif(size: 25, weight: .bold))
                    .foregroundStyle(theme.ink)
            }
            Spacer()
            verticalSealStamp
        }
    }

    private var verticalSealStamp: some View {
        let seal = preferences.resolvedSealText(for: report)
        return VStack(spacing: 1) {
            ForEach(Array(seal.enumerated()), id: \.offset) { _, ch in
                Text(String(ch))
                    .font(.bookSerif(size: 12.5, weight: .bold))
                    .foregroundStyle(theme.highlightFg)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .background(theme.accent, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(theme.highlightFg.opacity(0.42), lineWidth: 0.8)
                .padding(2)
        )
    }

    private var heroSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(report.totalMinutes)")
                    .font(.system(size: 42, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(theme.accent)
                Text("分钟 · \(report.formattedTotalHours) 小时")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(theme.inkSecondary)
                Spacer(minLength: 4)
                if let badge = report.monthOverMonthBadgeText {
                    Text(badge)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(theme.accent.opacity(0.12), in: Capsule())
                }
            }

            if preferences.isModuleVisible(.splitBar) {
                VStack(alignment: .leading, spacing: 6) {
                    GeometryReader { geo in
                        let totalW = max(1, geo.size.width)
                        let readRatio = report.totalSeconds > 0 ? CGFloat(report.readingSeconds) / CGFloat(report.totalSeconds) : 0.5
                        let readW = max(readRatio > 0 ? 6 : 0, totalW * readRatio - 2)
                        HStack(spacing: 3) {
                            if report.readingSeconds > 0 || report.totalSeconds == 0 {
                                Capsule()
                                    .fill(theme.accentSecondary)
                                    .frame(width: readW)
                            }
                            if report.listeningSeconds > 0 || report.totalSeconds == 0 {
                                Capsule()
                                    .fill(theme.accent)
                            }
                        }
                    }
                    .frame(height: 7)

                    HStack {
                        Text("阅读 \(report.readingMinutes)分 (\(report.readingPercent)%)")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(theme.inkSecondary)
                        Spacer()
                        Text("听书 \(report.listeningMinutes)分 (\(report.listeningPercent)%)")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(theme.accent)
                    }

                    Text("偏好时段：\(report.peakHourLabel)")
                        .font(.caption2)
                        .foregroundStyle(theme.inkMuted)
                }
            }

            Rectangle()
                .fill(theme.border)
                .frame(height: 0.7)
        }
    }

    private var calendarSection: some View {
        let weekdays = ["一", "二", "三", "四", "五", "六", "日"]
        let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 7)
        return VStack(alignment: .leading, spacing: 9) {
            Text("\(report.chineseMonthName)阅读足迹")
                .font(.bookSerif(size: 14, weight: .semibold))
                .foregroundStyle(theme.inkSecondary)

            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(weekdays, id: \.self) { wd in
                    Text(wd)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(theme.inkMuted)
                        .frame(maxWidth: .infinity)
                }
                ForEach(0..<report.firstWeekdayMondayBased, id: \.self) { _ in
                    Color.clear.frame(height: 24)
                }
                ForEach(report.calendarDays) { day in
                    calendarCell(day)
                }
            }
        }
    }

    private func calendarCell(_ day: MonthlyReadingReport.DayActivity) -> some View {
        let baseColor = day.dominantListening ? theme.accent : theme.accentSecondary
        let fill: Color = {
            switch day.level {
            case 0: return .clear
            case 1: return baseColor.opacity(0.22)
            case 2: return baseColor.opacity(0.45)
            case 3: return baseColor.opacity(0.72)
            default: return baseColor
            }
        }()
        let fg: Color = day.level >= 3 ? theme.highlightFg : (day.level > 0 ? theme.ink : theme.inkMuted)
        return Text("\(day.day)")
            .font(.system(size: 11, weight: day.level > 0 ? .semibold : .regular, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(fg)
            .frame(maxWidth: .infinity)
            .frame(height: 24)
            .background(fill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var metricsBentoGrid: some View {
        let cards: [(String, String, String)] = [
            ("\(report.activeDays)", "天", "读过 \(report.activeDays) 天"),
            ("\(report.streakDays)", "天", "最长连续 \(report.streakDays) 天"),
            ("\(report.dailyAverageMinutes)", "分钟", "日均 \(report.dailyAverageMinutes) 分钟"),
            ("\(report.distinctBooksCount)", "本书", "涉猎 \(report.distinctBooksCount) 本书")
        ]
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(Array(cards.enumerated()), id: \.offset) { _, card in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(card.0)
                            .font(.system(size: 21, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(theme.ink)
                        Text(card.1)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(theme.inkSecondary)
                    }
                    Text(card.2)
                        .font(.caption2)
                        .foregroundStyle(theme.inkMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(theme.elevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(theme.border, lineWidth: 0.6)
                )
            }
        }
    }

    private var topBooksSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(theme.accent)
                    .frame(width: 14, height: 2.5)
                Text("本月常读")
                    .font(.bookSerif(size: 15, weight: .semibold))
                    .foregroundStyle(theme.inkSecondary)
            }

            VStack(spacing: 10) {
                ForEach(report.topBooks) { book in
                    HStack(spacing: 10) {
                        MonthlyReportMiniCover(
                            title: book.displayTitle,
                            image: coversByBookKey[book.id],
                            isAudiobook: book.isAudiobook,
                            theme: theme,
                            width: 30,
                            height: 41
                        )

                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(book.displayTitle)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(theme.ink)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                Text("\(book.minutes)分")
                                    .font(.caption.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(theme.inkSecondary)
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(theme.elevated)
                                    Capsule()
                                        .fill(book.isAudiobook ? theme.accent : theme.accentSecondary)
                                        .frame(width: max(12, geo.size.width * book.shareOfTop))
                                }
                            }
                            .frame(height: 4.5)
                        }
                    }
                }
            }
        }
    }

    private var privacyPlaceholder: some View {
        HStack(spacing: 6) {
            Image(systemName: "eye.slash")
                .font(.caption)
            Text("已隐藏书单 · 本月涉猎 \(report.distinctBooksCount) 本作品")
                .font(.caption)
        }
        .foregroundStyle(theme.inkMuted)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(theme.elevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func excerptSection(_ excerpt: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("本月摘录")
                .font(.bookSerif(size: 13.5, weight: .semibold))
                .foregroundStyle(theme.inkSecondary)
            Text("「\(excerpt)」")
                .font(.bookSerif(size: 13.5, weight: .regular))
                .foregroundStyle(theme.ink)
                .lineSpacing(5)
                .lineLimit(4)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.elevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(theme.accent)
                        .frame(width: 3)
                        .padding(.vertical, 8)
                }
        }
    }

    private var tasteTagsRow: some View {
        HStack(spacing: 6) {
            ForEach(report.tasteTags, id: \.self) { tag in
                Text("# \(tag)")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(theme.inkSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(theme.elevated, in: Capsule())
            }
            Spacer(minLength: 0)
        }
    }

    private var footerLine: some View {
        VStack(spacing: 10) {
            Rectangle().fill(theme.border).frame(height: 0.7)
            Text("观页 · \(preferences.resolvedSubtitle(for: report))")
                .font(.caption2)
                .foregroundStyle(theme.inkMuted)
                .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Template 2: 液态 Bento (Plan B · iOS 27 Liquid Glass Magazine Brief)

struct MonthlyReportLiquidBentoCard: View {
    let report: MonthlyReadingReport
    let preferences: MonthlyReportPreferences
    let theme: MonthlyReportPosterTheme
    let coversByBookKey: [String: UIImage]

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    theme.bg,
                    theme.accentSecondary.opacity(theme.isDark ? 0.14 : 0.08),
                    theme.accent.opacity(theme.isDark ? 0.12 : 0.07),
                    theme.bgSecondary
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(spacing: 12) {
                heroDonutCard

                if preferences.isModuleVisible(.calendarOrRhythm) || preferences.isModuleVisible(.metricsGrid) {
                    HStack(alignment: .top, spacing: 12) {
                        if preferences.isModuleVisible(.calendarOrRhythm) {
                            rhythmBarCard
                        }
                        if preferences.isModuleVisible(.metricsGrid) {
                            compactOverviewCard
                        }
                    }
                }

                if preferences.isModuleVisible(.topBooks), !report.topBooks.isEmpty {
                    bookPodiumCard
                } else if preferences.hideBookList {
                    bentoCard {
                        HStack(spacing: 6) {
                            Image(systemName: "eye.slash")
                            Text("已隐藏书单 · 本月涉猎 \(report.distinctBooksCount) 本作品")
                        }
                        .font(.caption)
                        .foregroundStyle(theme.inkMuted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                }

                if preferences.isModuleVisible(.excerpt), let excerpt = report.topExcerpt {
                    bentoCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("本月摘录")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.inkMuted)
                            Text("「\(excerpt)」")
                                .font(.bookSerif(size: 13, weight: .regular))
                                .foregroundStyle(theme.ink)
                                .lineSpacing(4)
                                .lineLimit(3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                if preferences.isModuleVisible(.tasteTags), !report.tasteTags.isEmpty {
                    tasteCapsuleCard
                }

                Text("观页 · \(report.year).\(String(format: "%02d", report.month)) 书房月报")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(theme.inkMuted)
                    .padding(.top, 2)
            }
            .padding(16)
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func bentoCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(theme.surface.opacity(theme.isDark ? 0.90 : 0.88), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(theme.border, lineWidth: 0.8)
            )
    }

    private var heroDonutCard: some View {
        let readFrac = report.totalSeconds > 0 ? Double(report.readingSeconds) / Double(report.totalSeconds) : 0.5
        return bentoCard {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(report.displayYearMonthTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.inkMuted)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(report.totalMinutes)")
                            .font(.system(size: 38, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(theme.ink)
                        Text("分钟")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(theme.inkSecondary)
                    }
                    Text("本月共读 \(report.formattedTotalHours) 小时")
                        .font(.caption)
                        .foregroundStyle(theme.inkSecondary)
                    if let badge = report.monthOverMonthBadgeText {
                        Text(badge)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(theme.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(theme.accent.opacity(0.12), in: Capsule())
                    }
                }
                Spacer(minLength: 4)

                if preferences.isModuleVisible(.splitBar) {
                    ZStack {
                        Circle()
                            .stroke(theme.elevated, lineWidth: 10)
                        Circle()
                            .trim(from: 0.015, to: max(0.02, readFrac - 0.015))
                            .stroke(theme.accentSecondary, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                            .rotationEffect(.degrees(90))
                        Circle()
                            .trim(from: min(0.98, readFrac + 0.015), to: 0.985)
                            .stroke(theme.accent, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                            .rotationEffect(.degrees(90))
                        Image(systemName: "book")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(theme.ink)
                    }
                    .frame(width: 68, height: 68)

                    VStack(alignment: .leading, spacing: 8) {
                        legendItem(color: theme.accentSecondary, title: "阅读", pct: "\(report.readingPercent)%")
                        legendItem(color: theme.accent, title: "听书", pct: "\(report.listeningPercent)%")
                    }
                }
            }
        }
    }

    private func legendItem(color: Color, title: String, pct: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(title).font(.caption2).foregroundStyle(theme.inkMuted)
            }
            Text(pct)
                .font(.caption.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(theme.ink)
        }
    }

    private var rhythmBarCard: some View {
        bentoCard {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("本月节律")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.ink)
                    Text(report.peakWeekdayCaption)
                        .font(.caption2)
                        .foregroundStyle(theme.inkMuted)
                }

                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(report.weekdayRhythm) { item in
                        VStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(item.isPeak ? theme.accentSecondary : theme.inkMuted.opacity(0.24))
                                .frame(height: max(10, 62 * item.share))
                            Text(item.label)
                                .font(.system(size: 10, weight: item.isPeak ? .bold : .regular))
                                .foregroundStyle(item.isPeak ? theme.accentSecondary : theme.inkMuted)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 82, alignment: .bottom)
            }
        }
    }

    private var compactOverviewCard: some View {
        bentoCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("数据概览")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.ink)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 12) {
                    miniMetric(value: "\(report.activeDays)", unit: "天", label: "读过")
                    miniMetric(value: "\(report.streakDays)", unit: "天", label: "连读")
                    miniMetric(value: "\(report.dailyAverageMinutes)", unit: "分", label: "日均")
                    miniMetric(value: report.peakHourShortText, unit: "", label: "峰值")
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func miniMetric(value: String, unit: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(theme.ink)
                    .minimumScaleFactor(0.75)
                    .lineLimit(1)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(theme.inkSecondary)
                }
            }
            Text(label)
                .font(.caption2)
                .foregroundStyle(theme.inkMuted)
        }
    }

    private var bookPodiumCard: some View {
        // Order: [#2 (left), #1 (center raised), #3 (right)] when 3 books exist
        let books = report.topBooks
        let arranged: [(rank: Int, book: MonthlyReadingReport.TopBookEntry)] = {
            if books.count == 3 {
                return [(2, books[1]), (1, books[0]), (3, books[2])]
            }
            return books.enumerated().map { ($0.offset + 1, $0.element) }
        }()

        return bentoCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("本月书影")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.ink)
                    Spacer()
                    if let first = books.first {
                        Text("TOP 1 · \(first.minutes)分")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(theme.inkSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(theme.elevated, in: Capsule())
                    }
                }

                HStack(alignment: .bottom, spacing: 10) {
                    ForEach(arranged, id: \.book.id) { item in
                        let isTop1 = item.rank == 1
                        VStack(spacing: 6) {
                            MonthlyReportMiniCover(
                                title: item.book.displayTitle,
                                image: coversByBookKey[item.book.id],
                                isAudiobook: item.book.isAudiobook,
                                theme: theme,
                                width: isTop1 ? 74 : 62,
                                height: isTop1 ? 100 : 84
                            )
                            .shadow(color: theme.ink.opacity(theme.isDark ? 0.25 : 0.12), radius: 6, y: 3)

                            VStack(spacing: 2) {
                                Text(item.book.displayTitle)
                                    .font(.caption.weight(isTop1 ? .semibold : .medium))
                                    .foregroundStyle(theme.ink)
                                    .lineLimit(1)
                                Text("\(item.book.minutes) 分钟")
                                    .font(.system(size: 10))
                                    .monospacedDigit()
                                    .foregroundStyle(theme.inkMuted)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, isTop1 ? 8 : 6)
                            .padding(.horizontal, 4)
                            .background(
                                theme.elevated.opacity(isTop1 ? 1.0 : 0.72),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    private var tasteCapsuleCard: some View {
        let icons = ["safari", "headphones", "moon.stars"]
        return bentoCard {
            HStack(spacing: 8) {
                ForEach(Array(report.tasteTags.enumerated()), id: \.offset) { idx, tag in
                    let tint = idx == 1 ? theme.accent : theme.accentSecondary
                    HStack(spacing: 4) {
                        Image(systemName: icons[idx % icons.count])
                            .font(.system(size: 10, weight: .semibold))
                        Text(tag)
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(tint)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(tint.opacity(0.12), in: Capsule())
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Template 3: 书签票根 (Plan C · Perforated Bookmark Ticket Stub)

struct MonthlyTicketStubShape: Shape {
    let cornerRadius: CGFloat
    let notchRadius: CGFloat
    let notchYRatio: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(cornerRadius, min(rect.width, rect.height) / 4)
        let nr = notchRadius
        let ny = rect.minY + rect.height * notchYRatio

        var path = Path()
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)

        path.addLine(to: CGPoint(x: rect.maxX, y: ny - nr))
        path.addArc(center: CGPoint(x: rect.maxX, y: ny), radius: nr, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: true)

        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)

        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addArc(center: CGPoint(x: rect.minX + r, y: rect.maxY - r), radius: r, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)

        path.addLine(to: CGPoint(x: rect.minX, y: ny + nr))
        path.addArc(center: CGPoint(x: rect.minX, y: ny), radius: nr, startAngle: .degrees(90), endAngle: .degrees(270), clockwise: true)

        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.closeSubpath()
        return path
    }
}

struct MonthlyReportTicketStubCard: View {
    let report: MonthlyReadingReport
    let preferences: MonthlyReportPreferences
    let theme: MonthlyReportPosterTheme
    let coversByBookKey: [String: UIImage]

    private var stubNotchRatio: CGFloat { 0.56 }

    var body: some View {
        let shape = MonthlyTicketStubShape(cornerRadius: 20, notchRadius: 12, notchYRatio: stubNotchRatio)

        ZStack {
            theme.bg
            ProceduralPaperTextureView(texture: theme.texture, intensity: 0.48, isDark: theme.isDark)

            VStack(spacing: 16) {
                // Upper Ticket Section
                VStack(spacing: 14) {
                    HStack {
                        Text("GUANYE MONTHLY · NO.\(report.year)\(String(format: "%02d", report.month))")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .tracking(1.1)
                            .foregroundStyle(theme.inkSecondary)
                        Spacer()
                        Text(preferences.resolvedSealText(for: report))
                            .font(.bookSerif(size: 12, weight: .bold))
                            .foregroundStyle(theme.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .overlay(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .strokeBorder(theme.accent, lineWidth: 1.2)
                            )
                    }

                    Rectangle().fill(theme.border).frame(height: 0.7)

                    VStack(spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text("\(report.totalMinutes)")
                                .font(.bookSerif(size: 46, weight: .bold))
                                .monospacedDigit()
                                .foregroundStyle(theme.ink)
                            Text("MIN")
                                .font(.bookSerif(size: 18, weight: .semibold))
                                .tracking(1.5)
                                .foregroundStyle(theme.inkSecondary)
                        }
                        Text("\(report.chineseMonthName)阅读纪念票")
                            .font(.subheadline)
                            .foregroundStyle(theme.inkSecondary)
                    }
                    .padding(.vertical, 2)

                    if preferences.isModuleVisible(.splitBar) {
                        VStack(spacing: 6) {
                            GeometryReader { geo in
                                let totalW = max(1, geo.size.width)
                                let readRatio = report.totalSeconds > 0 ? CGFloat(report.readingSeconds) / CGFloat(report.totalSeconds) : 0.5
                                HStack(spacing: 3) {
                                    Capsule()
                                        .fill(theme.ink)
                                        .frame(width: max(8, totalW * readRatio - 2))
                                    Capsule()
                                        .fill(theme.accent)
                                }
                            }
                            .frame(height: 6.5)

                            HStack {
                                Text("阅读 \(report.readingMinutes)分")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(theme.ink)
                                Spacer()
                                Text("听书 \(report.listeningMinutes)分")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(theme.accent)
                            }
                        }
                    }

                    if preferences.isModuleVisible(.calendarOrRhythm) {
                        dottedFootprintMatrix
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 22)

                // Perforated dashed divider
                HStack(spacing: 4) {
                    ForEach(0..<28, id: \.self) { _ in
                        Capsule()
                            .fill(theme.border)
                            .frame(height: 1.2)
                    }
                }
                .padding(.horizontal, 18)

                // Lower Ticket Section
                VStack(alignment: .leading, spacing: 14) {
                    if preferences.isModuleVisible(.metricsGrid) {
                        HStack {
                            Text("连读 \(report.streakDays) 天 · 日均 \(report.dailyAverageMinutes) 分")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.ink)
                            Spacer()
                            Text(report.peakHourLabel)
                                .font(.caption2)
                                .foregroundStyle(theme.inkMuted)
                        }
                    }

                    if preferences.isModuleVisible(.topBooks), !report.topBooks.isEmpty {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(report.topBooks) { book in
                                VStack(spacing: 6) {
                                    MonthlyReportMiniCover(
                                        title: book.displayTitle,
                                        image: coversByBookKey[book.id],
                                        isAudiobook: book.isAudiobook,
                                        theme: theme,
                                        width: 68,
                                        height: 92
                                    )
                                    Text(book.displayTitle)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(theme.ink)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                    } else if preferences.hideBookList {
                        Text("已隐藏书单 · 本月涉猎 \(report.distinctBooksCount) 本作品")
                            .font(.caption)
                            .foregroundStyle(theme.inkMuted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(theme.elevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    if preferences.isModuleVisible(.excerpt), let excerpt = report.topExcerpt {
                        Text("「\(excerpt)」")
                            .font(.bookSerif(size: 12.5, weight: .regular))
                            .foregroundStyle(theme.inkSecondary)
                            .lineLimit(2)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(theme.elevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }

                    Rectangle().fill(theme.border).frame(height: 0.7)

                    // Barcode & serial footer
                    HStack(spacing: 12) {
                        ticketBarcode
                        Spacer(minLength: 4)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(report.monthKey)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(theme.inkMuted)
                            Text(preferences.resolvedSubtitle(for: report))
                                .font(.caption2)
                                .foregroundStyle(theme.inkSecondary)
                                .lineLimit(1)
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 22)
            }
        }
        .clipShape(shape)
        .overlay(shape.stroke(theme.border, lineWidth: 1))
    }

    private var dottedFootprintMatrix: some View {
        let cols = Array(repeating: GridItem(.flexible(), spacing: 6), count: 11)
        return VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: cols, spacing: 6) {
                ForEach(report.calendarDays) { day in
                    Circle()
                        .fill(day.level > 0 ? theme.accent.opacity(0.35 + Double(day.level) * 0.16) : theme.inkMuted.opacity(0.22))
                        .frame(width: 11, height: 11)
                }
            }
            Text("\(report.month)月阅读足迹 · 累计打卡 \(report.activeDays) 天")
                .font(.caption2)
                .foregroundStyle(theme.inkMuted)
        }
    }

    private var ticketBarcode: some View {
        let pattern: [CGFloat] = [2, 1, 1, 2.5, 1, 1.5, 2, 1, 1, 2, 1.5, 1, 2.5, 1, 1, 2, 1, 1.5, 2]
        return HStack(spacing: 2) {
            ForEach(Array(pattern.enumerated()), id: \.offset) { idx, w in
                Rectangle()
                    .fill(theme.ink.opacity(idx % 3 == 0 ? 0.85 : 0.65))
                    .frame(width: w, height: 22)
            }
        }
    }
}
