import Foundation
import Observation
import SwiftUI

// MARK: - Decoy / Panic Screen (Feature 15)

enum PanicScreenStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case workNotes
    case marketBrief
    case scheduleAgenda

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .workNotes: return "工作备忘录"
        case .marketBrief: return "财经早报"
        case .scheduleAgenda: return "本周日程"
        }
    }
}

@Observable
@MainActor
final class PanicScreenStore {
    static let shared = PanicScreenStore()

    private let styleKey = "reader.panicScreen.style.v1"
    private let defaults: UserDefaults

    var style: PanicScreenStyle {
        didSet { defaults.set(style.rawValue, forKey: styleKey) }
    }
    var isActive: Bool = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.style = PanicScreenStyle(rawValue: defaults.string(forKey: styleKey) ?? "") ?? .workNotes
    }
}

/// Instant decoy overlay ("老板键 / 伪装屏") covering ReaderView with a realistic work notes,
/// finance brief, or calendar view. Double-tap the top title bar to return cleanly to the book.
struct PanicScreenOverlayView: View {
    @Bindable var store: PanicScreenStore

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch store.style {
                    case .workNotes:
                        workNotesDecoy
                    case .marketBrief:
                        marketBriefDecoy
                    case .scheduleAgenda:
                        scheduleDecoy
                    }
                }
                .padding(18)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle(store.style.displayName)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        ForEach(PanicScreenStyle.allCases) { s in
                            Button(s.displayName) { store.style = s }
                        }
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                            .foregroundStyle(.secondary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            store.isActive = false
                        }
                    } label: {
                        Text("完成")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .transition(.opacity)
    }

    private var workNotesDecoy: some View {
        VStack(alignment: .leading, spacing: 12) {
            decoyCard(
                title: "Q4 项目复盘与下阶段排期",
                meta: "今天 14:20 · 会议纪要",
                body: "1. 完成核心链路性能压测，P99 响应耗时下降 18%。\n2. 同步客户端灰度发布节奏，周三前确认回滚预案。\n3. 整理跨团队接口文档并归档至知识库。"
            )
            decoyCard(
                title: "周例会待办清单",
                meta: "昨天 17:45 · 备忘录",
                body: "• 核对本月资源预算与采购审批单\n• 跟进测试环境自动化回归脚本覆盖率\n• 准备周五架构评审演示材料"
            )
            decoyCard(
                title: "阅读材料摘要",
                meta: "3 天前 · 资料",
                body: "系统可观测性建设需优先覆盖关键用户路径的延迟、错误率与饱和度指标，避免日志冗余导致存储膨胀。"
            )
        }
    }

    private var marketBriefDecoy: some View {
        VStack(alignment: .leading, spacing: 12) {
            decoyCard(
                title: "宏观利率与债券市场观察",
                meta: "市场简报 · 实时摘要",
                body: "十年期国债收益率维持窄幅震荡，资金面整体平稳宽松；机构普遍关注后续通胀数据与制造业 PMI 边际变化。"
            )
            decoyCard(
                title: "科技板块研发投入趋势",
                meta: "行业研报 · 节选",
                body: "端侧算力与低功耗推理成为本季度硬件供应链重点，头部厂商持续提升本地化模型部署效率。"
            )
        }
    }

    private var scheduleDecoy: some View {
        VStack(alignment: .leading, spacing: 12) {
            decoyCard(
                title: "10:00 – 11:00  产品需求对齐会",
                meta: "会议室 B-302",
                body: "参会人：产品、研发、设计组\n议题：下迭代核心功能优先级确认"
            )
            decoyCard(
                title: "15:00 – 16:00  代码评审与稳定性例会",
                meta: "线上会议",
                body: "议题：内存峰值优化与启动耗时基线复盘"
            )
            decoyCard(
                title: "17:30 – 18:00  周报整理与同步",
                meta: "个人日程",
                body: "汇总本周交付进度与风险项"
            )
        }
    }

    private func decoyCard(title: String, meta: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)
            Text(meta)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(body)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineSpacing(4)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
