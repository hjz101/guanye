import ActivityKit
import SwiftUI
import UIKit
import WidgetKit

@main
struct NovelReaderWidgetsBundle: WidgetBundle {
    var body: some Widget {
        ReadingShelfWidget()
        AudiobookLiveActivityWidget()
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

    private var canvasBg: Color {
        colorScheme == .dark
            ? Color(red: 0.11, green: 0.10, blue: 0.09)
            : Color(red: 0.965, green: 0.945, blue: 0.90)
    }
    private var inkPrimary: Color {
        colorScheme == .dark
            ? Color(red: 0.94, green: 0.91, blue: 0.86)
            : Color(red: 0.18, green: 0.14, blue: 0.10)
    }
    private var inkMuted: Color {
        colorScheme == .dark
            ? Color(red: 0.65, green: 0.60, blue: 0.54)
            : Color(red: 0.50, green: 0.43, blue: 0.35)
    }
    private var accent: Color {
        colorScheme == .dark
            ? Color(red: 0.85, green: 0.44, blue: 0.30)
            : Color(red: 0.72, green: 0.24, blue: 0.17)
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
                        Link(destination: URL(string: "guanye://open?bookId=\(item.id)")!) {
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
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AudiobookActivityAttributes.self) { context in
            // Lock Screen / Notification Center Banner
            HStack(spacing: 12) {
                Image(systemName: context.state.isPlaying ? "waveform" : "headphones")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color(red: 0.85, green: 0.44, blue: 0.30))
                    .frame(width: 40, height: 40)
                    .background(Color(red: 0.85, green: 0.44, blue: 0.30).opacity(0.16), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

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
                        .tint(Color(red: 0.85, green: 0.44, blue: 0.30))
                }
            }
            .padding(14)
            .environment(\.colorScheme, .dark)
            .widgetURL(URL(string: "guanye://audio"))
            .activityBackgroundTint(Color(red: 0.13, green: 0.11, blue: 0.10))
            .activitySystemActionForegroundColor(Color(red: 0.94, green: 0.91, blue: 0.86))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: context.state.isPlaying ? "waveform" : "pause.circle.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color(red: 0.85, green: 0.44, blue: 0.30))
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
                    HStack(spacing: 8) {
                        ProgressView(value: context.state.progress)
                            .tint(Color(red: 0.85, green: 0.44, blue: 0.30))
                        if !context.state.sleepTimerLabel.isEmpty {
                            Text(context.state.sleepTimerLabel)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: context.state.isPlaying ? "waveform" : "headphones")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(red: 0.85, green: 0.44, blue: 0.30))
            } compactTrailing: {
                Text("\(Int(context.state.progress * 100))%")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(Color(red: 0.94, green: 0.91, blue: 0.86))
            } minimal: {
                Image(systemName: "waveform")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color(red: 0.85, green: 0.44, blue: 0.30))
            }
            .widgetURL(URL(string: "guanye://audio"))
        }
    }
}
