import ActivityKit
import AppIntents
import SwiftUI
import UIKit
import WidgetKit

extension Color {
    init(widgetHex: String, fallback: Color) {
        if let rgb = WidgetHexColorParser.rgb(from: widgetHex) {
            self = Color(red: rgb.r, green: rgb.g, blue: rgb.b)
        } else {
            self = fallback
        }
    }
}

@main
struct NovelReaderWidgetsBundle: WidgetBundle {
    var body: some Widget {
        ReadingShelfWidget()
        ReadingJournalWidget()
        DailyQuoteWidget()
        AudiobookLiveActivityWidget()
        GuanyeTaskLiveActivityWidget()
        ContinueReadingControlWidget()
        ContinueListeningControlWidget()
        ToggleNightModeControlWidget()
    }
}

// MARK: - Home Screen Widget: Currently Reading (Bookcraft Style)

struct ReadingShelfEntry: TimelineEntry {
    let date: Date
    let books: [WidgetBookSnapshot]
}

struct ReadingShelfProvider: TimelineProvider {
    func placeholder(in context: Context) -> ReadingShelfEntry {
        ReadingShelfEntry(date: .now, books: [Self.sampleBook])
    }

    func getSnapshot(in context: Context, completion: @escaping (ReadingShelfEntry) -> Void) {
        let loaded = ReadingWidgetSnapshotStore.load()
        completion(ReadingShelfEntry(date: .now, books: loaded.isEmpty ? [Self.sampleBook] : loaded))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ReadingShelfEntry>) -> Void) {
        let loaded = ReadingWidgetSnapshotStore.load()
        let entry = ReadingShelfEntry(date: .now, books: loaded)
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 30, to: .now) ?? .now.addingTimeInterval(1800)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }

    private static let sampleBook = WidgetBookSnapshot(
        id: "sample",
        title: "长安夜雨",
        author: "观页书房",
        chapterTitle: "第一章 朱雀街的灯笼",
        progress: 0.42,
        isAudio: false,
        updatedAt: .now,
        coverJPEGData: nil
    )
}

struct ReadingShelfWidget: Widget {
    let kind: String = "ReadingShelfWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ReadingShelfProvider()) { entry in
            ReadingShelfWidgetView(entry: entry)
        }
        .configurationDisplayName("观页 · 正在阅读")
        .description("在桌面展示最近在读书籍封面与进度，点击一键续读。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct ReadingShelfWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme

    let entry: ReadingShelfEntry

    private var theme: WidgetThemePaletteSnapshot {
        WidgetThemePaletteStore.load()
    }

    private var canvasBg: Color {
        colorScheme == .dark
            ? Color(widgetHex: theme.darkCanvasHex, fallback: Color(red: 0.11, green: 0.10, blue: 0.09))
            : Color(widgetHex: theme.lightCanvasHex, fallback: Color(red: 0.965, green: 0.945, blue: 0.90))
    }
    private var inkPrimary: Color {
        colorScheme == .dark
            ? Color(widgetHex: theme.darkInkPrimaryHex, fallback: Color(red: 0.94, green: 0.91, blue: 0.86))
            : Color(widgetHex: theme.lightInkPrimaryHex, fallback: Color(red: 0.18, green: 0.14, blue: 0.10))
    }
    private var inkMuted: Color {
        colorScheme == .dark
            ? Color(widgetHex: theme.darkInkMutedHex, fallback: Color(red: 0.65, green: 0.60, blue: 0.54))
            : Color(widgetHex: theme.lightInkMutedHex, fallback: Color(red: 0.50, green: 0.43, blue: 0.35))
    }
    private var accent: Color {
        colorScheme == .dark
            ? Color(widgetHex: theme.darkAccentHex, fallback: Color(red: 0.85, green: 0.44, blue: 0.30))
            : Color(widgetHex: theme.lightAccentHex, fallback: Color(red: 0.72, green: 0.24, blue: 0.17))
    }

    var body: some View {
        Group {
            if let primary = entry.books.first {
                if family == .systemSmall {
                    smallLayout(book: primary)
                        .widgetURL(URL(string: "guanye://open?bookId=\(primary.id)"))
                } else {
                    mediumLayout(primary: primary, secondary: Array(entry.books.dropFirst().prefix(2)))
                        .widgetURL(URL(string: "guanye://open?bookId=\(primary.id)"))
                }
            } else {
                emptyLayout
            }
        }
        .containerBackground(canvasBg, for: .widget)
    }

    private func smallLayout(book: WidgetBookSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                coverThumbnail(book: book, width: 38, height: 52)
                Spacer(minLength: 0)
                Image(systemName: book.isAudio ? "headphones" : "book.pages.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
            }

            Spacer(minLength: 2)

            Text(book.title)
                .font(.system(size: 14, weight: .bold, design: .serif))
                .foregroundStyle(inkPrimary)
                .lineLimit(1)

            Text(book.chapterTitle.isEmpty ? book.author : book.chapterTitle)
                .font(.system(size: 10.5))
                .foregroundStyle(inkMuted)
                .lineLimit(1)

            HStack(spacing: 6) {
                ProgressView(value: book.progress)
                    .tint(accent)
                Text("\(Int(book.progress * 100))%")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(accent)
            }
        }
    }

    private func mediumLayout(primary: WidgetBookSnapshot, secondary: [WidgetBookSnapshot]) -> some View {
        HStack(spacing: 14) {
            // Left: Primary currently reading book
            HStack(spacing: 10) {
                coverThumbnail(book: primary, width: 56, height: 78)

                VStack(alignment: .leading, spacing: 5) {
                    Text(primary.isAudio ? "正在听书" : "继续阅读")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(primary.title)
                        .font(.system(size: 15, weight: .bold, design: .serif))
                        .foregroundStyle(inkPrimary)
                        .lineLimit(2)
                    Text(primary.chapterTitle.isEmpty ? primary.author : primary.chapterTitle)
                        .font(.system(size: 11))
                        .foregroundStyle(inkMuted)
                        .lineLimit(1)

                    Spacer(minLength: 2)

                    HStack(spacing: 6) {
                        ProgressView(value: primary.progress)
                            .tint(accent)
                        Text("\(Int(primary.progress * 100))%")
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(accent)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Right: Secondary recent books if available
            if !secondary.isEmpty {
                Divider().opacity(0.25)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(secondary) { item in
                        let destination: URL = {
                            var components = URLComponents()
                            components.scheme = "guanye"
                            components.host = "open"
                            components.queryItems = [URLQueryItem(name: "bookId", value: item.id)]
                            return components.url ?? URL(string: "guanye://open")!
                        }()
                        Link(destination: destination) {
                            HStack(spacing: 6) {
                                coverThumbnail(book: item, width: 24, height: 34)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.system(size: 11.5, weight: .semibold, design: .serif))
                                        .foregroundStyle(inkPrimary)
                                        .lineLimit(1)
                                    Text("\(Int(item.progress * 100))%")
                                        .font(.system(size: 9.5).monospacedDigit())
                                        .foregroundStyle(inkMuted)
                                }
                            }
                        }
                    }
                }
                .frame(width: 108, alignment: .leading)
            }
        }
    }

    private var emptyLayout: some View {
        VStack(spacing: 6) {
            Image(systemName: "books.vertical.fill")
                .font(.title2)
                .foregroundStyle(accent)
            Text("观页书房")
                .font(.system(size: 14, weight: .bold, design: .serif))
                .foregroundStyle(inkPrimary)
            Text("打开书籍后将在此显示进度")
                .font(.system(size: 10.5))
                .foregroundStyle(inkMuted)
                .multilineTextAlignment(.center)
        }
    }

    @ViewBuilder
    private func coverThumbnail(book: WidgetBookSnapshot, width: CGFloat, height: CGFloat) -> some View {
        if let data = book.coverJPEGData, let img = UIImage(data: data) {
            Image(uiImage: img)
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.25, green: 0.19, blue: 0.15), Color(red: 0.14, green: 0.10, blue: 0.08)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Text(String(book.title.prefix(2)))
                    .font(.system(size: max(9, width * 0.24), weight: .bold, design: .serif))
                    .foregroundStyle(Color(red: 0.96, green: 0.92, blue: 0.85))
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }
}

// MARK: - Dynamic Island & Lock Screen Live Activity for Audiobook / TTS

struct AudiobookLiveActivityWidget: Widget {
    private var liveAccent: Color {
        let theme = WidgetThemePaletteStore.load()
        return Color(widgetHex: theme.darkAccentHex, fallback: Color(red: 0.85, green: 0.44, blue: 0.30))
    }

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AudiobookActivityAttributes.self) { context in
            let tint = liveAccent
            // Lock Screen / Notification Center Banner with direct Play/Pause & Blind-Quote actions
            HStack(spacing: 12) {
                Button(intent: LiveActivityTogglePlayIntent()) {
                    Image(systemName: context.state.isPlaying ? "pause.fill" : "play.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(tint)
                        .frame(width: 40, height: 40)
                        .background(tint.opacity(0.18), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(context.attributes.bookTitle)
                            .font(.system(size: 14, weight: .bold, design: .serif))
                            .lineLimit(1)
                        Spacer()
                        if !context.state.sleepTimerLabel.isEmpty {
                            Label(context.state.sleepTimerLabel, systemImage: "moon.zzz.fill")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    Text(context.state.chapterTitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    ProgressView(value: context.state.progress)
                        .tint(tint)
                }

                Button(intent: LiveActivityCaptureQuoteIntent()) {
                    Image(systemName: "quote.opening")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color(red: 0.94, green: 0.91, blue: 0.86))
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(14)
            .environment(\.colorScheme, .dark)
            .widgetURL(URL(string: "guanye://audio"))
            .activityBackgroundTint(Color(red: 0.13, green: 0.11, blue: 0.10))
            .activitySystemActionForegroundColor(Color(red: 0.94, green: 0.91, blue: 0.86))
        } dynamicIsland: { context in
            let tint = liveAccent
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: context.state.isPlaying ? "waveform" : "pause.circle.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(tint)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(Int(context.state.progress * 100))%")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Color(red: 0.94, green: 0.91, blue: 0.86))
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.attributes.bookTitle)
                            .font(.system(size: 13.5, weight: .bold, design: .serif))
                            .lineLimit(1)
                        Text(context.state.chapterTitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            ProgressView(value: context.state.progress)
                                .tint(tint)
                            if !context.state.sleepTimerLabel.isEmpty {
                                Text(context.state.sleepTimerLabel)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        HStack(spacing: 10) {
                            Button(intent: LiveActivityTogglePlayIntent()) {
                                Label(context.state.isPlaying ? "暂停" : "播放", systemImage: context.state.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 5)
                                    .background(tint, in: Capsule())
                            }
                            .buttonStyle(.plain)

                            Button(intent: LiveActivityCaptureQuoteIntent()) {
                                Label("摘金句", systemImage: "quote.opening")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Color(red: 0.94, green: 0.91, blue: 0.86))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5)
                                    .background(Color.white.opacity(0.14), in: Capsule())
                            }
                            .buttonStyle(.plain)

                            Spacer(minLength: 0)
                        }
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: context.state.isPlaying ? "waveform" : "headphones")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
            } compactTrailing: {
                Text("\(Int(context.state.progress * 100))%")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(Color(red: 0.94, green: 0.91, blue: 0.86))
            } minimal: {
                Image(systemName: "waveform")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tint)
            }
            .widgetURL(URL(string: "guanye://audio"))
        }
    }
}

// MARK: - Lock Screen Goal/Streak & Large Home Screen Journal Heatmap Widget

struct ReadingJournalEntry: TimelineEntry {
    let date: Date
    let stats: WidgetJournalStatsSnapshot
    let topBook: WidgetBookSnapshot?
}

struct ReadingJournalProvider: TimelineProvider {
    func placeholder(in context: Context) -> ReadingJournalEntry {
        ReadingJournalEntry(date: .now, stats: Self.sampleStats, topBook: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (ReadingJournalEntry) -> Void) {
        let stats = ReadingJournalWidgetStore.load()
        let book = ReadingWidgetSnapshotStore.load().first
        let resolved = (stats.monthTotalMinutes == 0 && stats.streakDays == 0) ? Self.sampleStats : stats
        completion(ReadingJournalEntry(date: .now, stats: resolved, topBook: book))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ReadingJournalEntry>) -> Void) {
        let entry = ReadingJournalEntry(
            date: .now,
            stats: ReadingJournalWidgetStore.load(),
            topBook: ReadingWidgetSnapshotStore.load().first
        )
        let next = Calendar.current.date(byAdding: .minute, value: 30, to: .now) ?? .now.addingTimeInterval(1800)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    private static let sampleStats = WidgetJournalStatsSnapshot(
        todayReadingMinutes: 24,
        dailyGoalMinutes: 30,
        streakDays: 9,
        monthTotalMinutes: 640,
        recent28DayMinutes: [0, 20, 35, 15, 0, 45, 60, 10, 25, 30, 50, 0, 15, 40, 20, 35, 0, 10, 45, 55, 25, 30, 40, 20, 35, 15, 30, 24],
        updatedAt: .now
    )
}

struct ReadingJournalWidget: Widget {
    let kind: String = "ReadingJournalWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ReadingJournalProvider()) { entry in
            ReadingJournalWidgetView(entry: entry)
        }
        .configurationDisplayName("观页 · 阅读手帐与目标")
        .description("锁屏查看今日阅读目标环与连读天数，桌面大号卡片展示 28 天热力图。")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .systemLarge])
    }
}

private struct ReadingJournalWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme

    let entry: ReadingJournalEntry

    private var theme: WidgetThemePaletteSnapshot {
        WidgetThemePaletteStore.load()
    }

    private var canvasBg: Color {
        colorScheme == .dark
            ? Color(widgetHex: theme.darkCanvasHex, fallback: Color(red: 0.11, green: 0.10, blue: 0.09))
            : Color(widgetHex: theme.lightCanvasHex, fallback: Color(red: 0.965, green: 0.945, blue: 0.90))
    }
    private var inkPrimary: Color {
        colorScheme == .dark
            ? Color(widgetHex: theme.darkInkPrimaryHex, fallback: Color(red: 0.94, green: 0.91, blue: 0.86))
            : Color(widgetHex: theme.lightInkPrimaryHex, fallback: Color(red: 0.18, green: 0.14, blue: 0.10))
    }
    private var inkMuted: Color {
        colorScheme == .dark
            ? Color(widgetHex: theme.darkInkMutedHex, fallback: Color(red: 0.65, green: 0.60, blue: 0.54))
            : Color(widgetHex: theme.lightInkMutedHex, fallback: Color(red: 0.50, green: 0.43, blue: 0.35))
    }
    private var accent: Color {
        colorScheme == .dark
            ? Color(widgetHex: theme.darkAccentHex, fallback: Color(red: 0.85, green: 0.44, blue: 0.30))
            : Color(widgetHex: theme.lightAccentHex, fallback: Color(red: 0.72, green: 0.24, blue: 0.17))
    }

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: entry.stats.goalProgress) {
                Image(systemName: "book.fill")
            } currentValueLabel: {
                Text("\(entry.stats.todayReadingMinutes)m")
                    .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
            }
            .gaugeStyle(.accessoryCircular)
            .containerBackground(.clear, for: .widget)

        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Image(systemName: "flame.fill")
                        .font(.caption2)
                    Text("连读 \(entry.stats.streakDays) 天")
                        .font(.caption.weight(.bold).monospacedDigit())
                    Spacer(minLength: 0)
                    Text("\(entry.stats.todayReadingMinutes)/\(entry.stats.dailyGoalMinutes)m")
                        .font(.caption2.monospacedDigit())
                }
                ProgressView(value: entry.stats.goalProgress)
                Text(entry.topBook.map { "在读《\($0.title)》" } ?? "观页 · 今日阅读目标")
                    .font(.caption2)
                    .lineLimit(1)
            }
            .containerBackground(.clear, for: .widget)

        default:
            largeJournalLayout
                .containerBackground(canvasBg, for: .widget)
        }
    }

    private var largeJournalLayout: some View {
        let stats = entry.stats
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)
        let monthHours = Double(stats.monthTotalMinutes) / 60.0

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("观页手帐 · 近 28 天热力")
                        .font(.system(size: 15, weight: .bold, design: .serif))
                        .foregroundStyle(inkPrimary)
                    Text("今日 \(stats.todayReadingMinutes) / \(stats.dailyGoalMinutes) 分钟 · 本月 \(String(format: "%.1f", monthHours)) 小时")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(inkMuted)
                }
                Spacer(minLength: 4)
                HStack(spacing: 3) {
                    Image(systemName: "flame.fill")
                        .font(.caption2)
                    Text("\(stats.streakDays)天")
                        .font(.caption.weight(.bold).monospacedDigit())
                }
                .foregroundStyle(accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(accent.opacity(0.14), in: Capsule())
            }

            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(Array(stats.recent28DayMinutes.prefix(28).enumerated()), id: \.offset) { _, mins in
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(heatmapFill(minutes: mins))
                        .frame(height: 26)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("今日目标进度")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(inkMuted)
                    Spacer()
                    Text("\(Int(stats.goalProgress * 100))%")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(accent)
                }
                ProgressView(value: stats.goalProgress)
                    .tint(accent)
            }

            Spacer(minLength: 0)

            if let book = entry.topBook {
                HStack(spacing: 10) {
                    Image(systemName: book.isAudio ? "headphones" : "book.pages.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("继续阅读 · 《\(book.title)》")
                            .font(.system(size: 13, weight: .semibold, design: .serif))
                            .foregroundStyle(inkPrimary)
                            .lineLimit(1)
                        Text(book.chapterTitle.isEmpty ? book.author : book.chapterTitle)
                            .font(.caption2)
                            .foregroundStyle(inkMuted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Text("\(Int(book.progress * 100))%")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(accent)
                }
                .padding(10)
                .background(inkPrimary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .widgetURL(URL(string: "guanye://open?bookId=\(book.id)"))
            }
        }
        .padding(4)
    }

    private func heatmapFill(minutes: Int) -> Color {
        if minutes <= 0 { return inkPrimary.opacity(0.08) }
        if minutes < 15 { return accent.opacity(0.28) }
        if minutes < 30 { return accent.opacity(0.52) }
        if minutes < 60 { return accent.opacity(0.76) }
        return accent
    }
}
