import SwiftUI
import WidgetKit

// MARK: - Daily Quote Widget (Home Screen & Lock Screen)

struct DailyQuoteEntryItem: TimelineEntry {
    let date: Date
    let quote: WidgetDailyQuoteSnapshot?
}

struct DailyQuoteProvider: TimelineProvider {
    func placeholder(in context: Context) -> DailyQuoteEntryItem {
        DailyQuoteEntryItem(date: .now, quote: Self.sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (DailyQuoteEntryItem) -> Void) {
        completion(DailyQuoteEntryItem(date: .now, quote: DailyQuoteWidgetStore.load() ?? Self.sample))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DailyQuoteEntryItem>) -> Void) {
        let entry = DailyQuoteEntryItem(date: .now, quote: DailyQuoteWidgetStore.load())
        let nextRefresh = Calendar.current.date(byAdding: .hour, value: 3, to: .now) ?? .now.addingTimeInterval(10_800)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }

    private static let sample = WidgetDailyQuoteSnapshot(
        quoteText: "立秋后的长安城，暮色比往日来得更早些。檐下烛光轻晃，翻开书页即是另一个世界。",
        noteText: "",
        bookID: "",
        bookTitle: "长安夜雨",
        chapterIndex: 0,
        chapterTitle: "第一章",
        paragraphIndex: 0,
        inkHex: "#B83D2B",
        dayKey: "今日"
    )
}

struct DailyQuoteWidget: Widget {
    let kind: String = "DailyQuoteWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: DailyQuoteProvider()) { entry in
            DailyQuoteWidgetView(entry: entry)
        }
        .configurationDisplayName("观页 · 每日一签")
        .description("每天在桌面或锁屏展示一条你的阅读书摘金句，点击直达原文。")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

private struct DailyQuoteWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme

    let entry: DailyQuoteEntryItem

    private var theme: WidgetThemePaletteSnapshot {
        WidgetThemePaletteStore.load()
    }

    private var canvasBg: Color {
        colorScheme == .dark
            ? Color(widgetHex: theme.darkCanvasHex, fallback: Color(red: 0.11, green: 0.10, blue: 0.09))
            : Color(widgetHex: theme.lightCanvasHex, fallback: Color(red: 0.968, green: 0.950, blue: 0.910))
    }

    private var inkPrimary: Color {
        colorScheme == .dark
            ? Color(widgetHex: theme.darkInkPrimaryHex, fallback: Color(red: 0.94, green: 0.91, blue: 0.86))
            : Color(widgetHex: theme.lightInkPrimaryHex, fallback: Color(red: 0.18, green: 0.14, blue: 0.10))
    }

    private var inkMuted: Color {
        colorScheme == .dark
            ? Color(widgetHex: theme.darkInkMutedHex, fallback: Color(red: 0.65, green: 0.60, blue: 0.54))
            : Color(widgetHex: theme.lightInkMutedHex, fallback: Color(red: 0.48, green: 0.42, blue: 0.35))
    }

    private var accent: Color {
        colorScheme == .dark
            ? Color(widgetHex: theme.darkAccentHex, fallback: Color(red: 0.85, green: 0.44, blue: 0.30))
            : Color(widgetHex: theme.lightAccentHex, fallback: Color(red: 0.72, green: 0.24, blue: 0.17))
    }

    var body: some View {
        Group {
            if family == .accessoryRectangular {
                lockScreenView
            } else if let q = entry.quote {
                homeScreenView(q)
            } else {
                emptyView
            }
        }
        .widgetURL(entry.quote?.deepLinkURL)
        .containerBackground(for: .widget) {
            if family == .accessoryRectangular {
                Color.clear
            } else {
                canvasBg
            }
        }
    }

    private var lockScreenView: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.quote.map { "「\($0.quoteText)」" } ?? "观页 · 每日一签")
                .font(.caption.weight(.medium))
                .lineLimit(2)
            Text(entry.quote.map { "—《\($0.bookTitle)》" } ?? "划线摘录后自动展示")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func homeScreenView(_ q: WidgetDailyQuoteSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("每日一签", systemImage: "quote.opening")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(accent)
                Spacer()
                Text("观页")
                    .font(.system(size: 10, weight: .bold, design: .serif))
                    .foregroundStyle(inkMuted)
            }

            Text("「\(q.quoteText)」")
                .font(.system(size: family == .systemSmall ? 13 : 15, weight: .medium, design: .serif))
                .foregroundStyle(inkPrimary)
                .lineSpacing(3)
                .lineLimit(family == .systemSmall ? 4 : 3)

            Spacer(minLength: 2)

            HStack {
                Spacer()
                Text("——《\(q.bookTitle.isEmpty ? "书摘" : q.bookTitle)》")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(inkMuted)
                    .lineLimit(1)
            }
        }
    }

    private var emptyView: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("每日一签", systemImage: "quote.opening")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(accent)
            Spacer()
            Text("长按正文划线记下金句，每日自动轮播于桌面。")
                .font(.caption)
                .foregroundStyle(inkMuted)
        }
    }
}
