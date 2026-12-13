import ActivityKit
import SwiftUI
import WidgetKit

/// Dynamic Island & Lock Screen Live Activity for Reading Focus Timer, Offline Downloads,
/// and Bookshelf Update Radar.
struct GuanyeTaskLiveActivityWidget: Widget {
    private let accentColor = Color(red: 0.85, green: 0.44, blue: 0.30)
    private let bannerBg = Color(red: 0.13, green: 0.11, blue: 0.10)
    private let inkLight = Color(red: 0.94, green: 0.91, blue: 0.86)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GuanyeTaskActivityAttributes.self) { context in
            HStack(spacing: 12) {
                Image(systemName: context.state.isCompleted ? "checkmark.circle.fill" : context.attributes.taskKind.symbolName)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(accentColor)
                    .frame(width: 40, height: 40)
                    .background(accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(context.attributes.title)
                            .font(.system(size: 14, weight: .bold, design: .serif))
                            .lineLimit(1)
                        Spacer()
                        Text(context.state.statusBadge)
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(accentColor)
                    }
                    Text(context.state.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    ProgressView(value: min(max(0, context.state.progress), 1))
                        .tint(accentColor)
                }
            }
            .padding(14)
            .environment(\.colorScheme, .dark)
            .widgetURL(URL(string: "guanye://resume"))
            .activityBackgroundTint(bannerBg)
            .activitySystemActionForegroundColor(inkLight)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: context.state.isCompleted ? "checkmark.circle.fill" : context.attributes.taskKind.symbolName)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(accentColor)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.statusBadge)
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(inkLight)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.attributes.title)
                            .font(.system(size: 13.5, weight: .bold, design: .serif))
                            .lineLimit(1)
                        Text(context.state.subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ProgressView(value: min(max(0, context.state.progress), 1))
                        .tint(accentColor)
                        .padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: context.attributes.taskKind.symbolName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accentColor)
            } compactTrailing: {
                Text(context.state.statusBadge)
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(inkLight)
            } minimal: {
                Image(systemName: context.attributes.taskKind.symbolName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(accentColor)
            }
            .widgetURL(URL(string: "guanye://resume"))
        }
    }
}
