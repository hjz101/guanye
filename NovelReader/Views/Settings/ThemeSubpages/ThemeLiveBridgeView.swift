import SwiftUI
import UIKit

/// LAN AI Live Theme Bridge control panel (Direction A: Desktop MCP + Skill -> Live iOS Hot Reload).
struct ThemeLiveBridgeView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @State private var bridge = ThemeLiveBridgeCoordinator.shared
    @State private var copiedHint: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var connectCommandText: String {
        "连接观页主题实时联调：\(bridge.endpointURL) 配对码 \(bridge.pairingToken)"
    }

    var body: some View {
        AnyView(
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    heroControlCard
                    if bridge.isRunning {
                        connectionCredentialsCard
                    }
                    if let error = bridge.lastError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .studyCard(palette, cornerRadius: 14, showOrnament: false)
                    }
                    usageTipsCard
                    if !bridge.events.isEmpty {
                        recentEventsCard
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 32)
            }
        )
        .studyCanvas(palette)
        .navigationTitle("AI 实时主题联调")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
    }

    private var heroControlCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: bridge.isRunning ? "antenna.radiowaves.left.and.right" : "sparkles.rectangle.stack")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(bridge.isRunning ? palette.accent : palette.inkMuted)
                    .frame(width: 42, height: 42)
                    .background(palette.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(bridge.isRunning ? "局域网 AI 联调运行中" : "连接电脑 AI 实时制作主题")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(palette.inkPrimary)
                    Text(bridge.isRunning
                         ? "可切回书架 / 阅读页实时看效果"
                         : "配合 Antigravity / MCP 服务，手机秒级热更新配色与壁纸")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                }
                Spacer(minLength: 8)
            }

            Button {
                if bridge.isRunning {
                    bridge.stop()
                } else {
                    bridge.start(themeManager: themeManager)
                }
            } label: {
                Label(bridge.isRunning ? "停止联调服务" : "开启局域网 AI 联调", systemImage: bridge.isRunning ? "stop.fill" : "play.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(bridge.isRunning ? palette.inkPrimary : palette.primaryButtonFg)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(
                        bridge.isRunning ? palette.cardElevated : palette.primaryButtonBg,
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().strokeBorder(bridge.isRunning ? palette.cardBorder : .clear, lineWidth: 0.8)
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 20, showOrnament: false)
    }

    private var connectionCredentialsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("连接信息（仅同 Wi-Fi 有效）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                if let copiedHint {
                    Text(copiedHint)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
            }

            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("服务地址")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                    Text(bridge.endpointURL)
                        .font(.subheadline.monospaced().weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .textSelection(.enabled)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text("6 位配对码")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                    Text(bridge.pairingToken)
                        .font(.title3.monospacedDigit().weight(.bold))
                        .foregroundStyle(palette.accent)
                        .textSelection(.enabled)
                }
            }
            .padding(12)
            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Button {
                UIPasteboard.general.string = connectCommandText
                copiedHint = "已复制到剪贴板"
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    copiedHint = nil
                }
            } label: {
                Label("一键复制连接口令发给 AI", systemImage: "doc.on.doc")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .background(palette.primaryButtonBg, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18, showOrnament: false)
    }

    private var usageTipsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("使用流程")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
            tipRow("1", "点击上方开启联调，复制连接口令发给电脑端 Antigravity / MCP 客户端。")
            tipRow("2", "可返回书架、书籍详情或阅读页，边看实机效果边让 AI 调色、换壁纸或切深浅模式。")
            tipRow("3", "每次启动都会生成新 6 位配对码，做完主题回到本页关闭即可彻底断开。")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 16, showOrnament: false)
    }

    private func tipRow(_ num: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(num)
                .font(.caption2.monospacedDigit().weight(.bold))
                .foregroundStyle(palette.accent)
                .frame(width: 18, height: 18)
                .background(palette.accent.opacity(0.14), in: Circle())
            Text(text)
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var recentEventsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("实时同步动态")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
            ForEach(bridge.events.prefix(10)) { item in
                HStack(spacing: 8) {
                    Circle()
                        .fill(item.isError ? Color.red : palette.accent)
                        .frame(width: 6, height: 6)
                    Text(item.action)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text(item.detail)
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                    Spacer()
                    Text(item.timestamp.formatted(date: .omitted, time: .standard))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.inkMuted)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 16, showOrnament: false)
    }
}
