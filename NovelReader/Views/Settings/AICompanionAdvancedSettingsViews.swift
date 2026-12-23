import SwiftUI

/// Extracted companion reading preferences card to keep `AICompanionSettingsView.Body` well below the iOS 8 KB stack budget.
struct AICompanionPreferencesCard: View {
    @Bindable var store: AIReadingCompanionStore
    let palette: AppSkinPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("伴读偏好")
                .font(.bookSerif(size: 15, weight: .semibold))
                .foregroundStyle(palette.inkSecondary)

            VStack(alignment: .leading, spacing: 8) {
                Text("打开时默认模式")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)

                HStack(spacing: 8) {
                    ForEach(AICompanionMode.allCases) { mode in
                        let selected = (store.defaultMode == mode)
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                store.defaultMode = mode
                            }
                        } label: {
                            Label(mode.rawValue, systemImage: mode.systemIcon)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    selected ? palette.primaryButtonBg : palette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider().opacity(0.35)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("防剧透上下文范围")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("仅读取当前章及之前已缓存章节，绝不越章剧透")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }

                Spacer(minLength: 8)

                Stepper(value: $store.contextChapterCount, in: 1...8) {
                    Text("近 \(store.contextChapterCount) 章")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
                .fixedSize()
            }

            Divider().opacity(0.35)

            VStack(alignment: .leading, spacing: 8) {
                Text("伴读人格预设")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(AICompanionPersona.allCases) { persona in
                            let selected = (store.activeCustomPersonaID.isEmpty && store.persona == persona)
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    store.selectBuiltInPersona(persona)
                                }
                            } label: {
                                Label(persona.displayName, systemImage: persona.systemIcon)
                                    .font(.caption.weight(selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 8)
                                    .background(
                                        selected ? palette.primaryButtonBg : palette.cardElevated,
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Text(store.activeCustomPersona.map { "当前启用自定义人设「\($0.name)」：\($0.directive)" } ?? store.persona.shortDescription)
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }

            Divider().opacity(0.35)

            VStack(alignment: .leading, spacing: 6) {
                Text("自定义风格要求（可选）")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
                TextField("例如：多用要点列表、重点标出悬疑伏笔", text: $store.customInstruction)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18)
    }
}

/// Extracted L2 entry links card for Custom Studio and Usage Ledger.
struct AICompanionAdvancedLinksCard: View {
    let store: AIReadingCompanionStore
    let palette: AppSkinPalette

    @State private var mascotStore = AICompanionMascotStore.shared
    @State private var showMascotPicker = false

    var body: some View {
        VStack(spacing: 0) {
            Button {
                showMascotPicker = true
            } label: {
                HStack(spacing: 12) {
                    AIMascotAvatarView(size: 28)
                        .frame(width: 28, height: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("伴读卡通形象与正文悬浮")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Text("\(mascotStore.activeDisplayName) · \(mascotStore.showInReader ? "正文悬浮开启" : "正文悬浮已隐藏")")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                }
                .padding(14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Divider().opacity(0.35).padding(.leading, 54)

            NavigationLink {
                AICompanionCustomStudioView()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "wand.and.stars")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("自定义人设与快捷指令")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Text("已保存 \(store.customPersonas.count) 个人设 · \(store.customCommands.count) 条快捷指令")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                }
                .padding(14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Divider().opacity(0.35).padding(.leading, 54)

            NavigationLink {
                AICompanionUsageLedgerView()
            } label: {
                let usage = AICompanionUsageStore.shared
                HStack(spacing: 12) {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("API 用量与消耗账本")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Text("累计 \(usage.totalRequests) 次 · \(AICompanionUsageStore.formattedTokenCount(usage.totalTokens)) Tokens")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                }
                .padding(14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .studyCard(palette, cornerRadius: 18)
        .sheet(isPresented: $showMascotPicker) {
            AIMascotPickerSheet(palette: palette)
        }
    }
}

/// Compact model-routing & rolling-digest card embedded inside `AICompanionSettingsView`.
struct AICompanionModelRoutingCard: View {
    @Bindable var store: AIReadingCompanionStore
    let palette: AppSkinPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("智能分流与自动记忆")
                    .font(.bookSerif(size: 16, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                Text("轻量任务走快模型省钱提速；推进多章自动提醒压缩阶段记忆")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("轻量速答模型")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("用于划词速答、阶段摘要、回归提要与播客闲聊")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
                Spacer(minLength: 8)
                Picker("轻量速答模型", selection: $store.fastProfileID) {
                    Text("跟随主模型").tag("")
                    ForEach(store.profiles) { profile in
                        Text("\(profile.name) · \(profile.modelName.isEmpty ? "默认" : profile.modelName)")
                            .tag(profile.id)
                    }
                }
                .labelsHidden()
                .tint(palette.accent)
            }

            Divider().opacity(0.35)

            Toggle(isOn: $store.autoDigestReminderEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("自动提醒压缩阶段剧情记忆")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("长篇推进多章未整理时，在伴读顶部提供一键压缩胶囊")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .tint(palette.accent)

            if store.autoDigestReminderEnabled {
                HStack {
                    Text("触发章节间隔")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                    Spacer()
                    Stepper(value: $store.autoDigestChapterInterval, in: 3...20) {
                        Text("每 \(store.autoDigestChapterInterval) 章")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                    .fixedSize()
                }
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18)
    }
}

/// Level-2 Settings page for custom AI personas and custom quick-action prompt commands.
struct AICompanionCustomStudioView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @State private var store = AIReadingCompanionStore.shared
    @State private var newPersonaName = ""
    @State private var newPersonaDirective = ""
    @State private var newCommandTitle = ""
    @State private var newCommandPrompt = ""
    @State private var newCommandMode: AICompanionMode = .recap

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private let starterCommands: [(title: String, icon: String, prompt: String, mode: AICompanionMode)] = [
        ("历史考据", "building.columns", "考据本章或近期情节涉及的真实历史背景、官职制度与地理风物。", .recap),
        ("英汉生词", "character.book.closed", "挑选本章值得积累的核心词汇或难句，给出中文释义与原句语境解析。", .chapterSummary),
        ("本章时间线", "list.bullet.indent", "按时间顺序梳理本章已读内容中发生的事件节点与人物去向。", .chapterSummary)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                customPersonasCard
                customCommandsCard
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 36)
        }
        .studyCanvas(palette)
        .navigationTitle("自定义人设与指令")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
    }

    private var customPersonasCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("自定义伴读人设（\(store.customPersonas.count)）")
                .font(.bookSerif(size: 16, weight: .bold))
                .foregroundStyle(palette.inkPrimary)
            Text("保存后可在伴读顶栏一键切换，覆盖内置人格语气")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)

            if !store.customPersonas.isEmpty {
                VStack(spacing: 8) {
                    ForEach(store.customPersonas) { item in
                        let isActive = (store.activeCustomPersonaID == item.id)
                        HStack(alignment: .top, spacing: 10) {
                            Button {
                                if isActive {
                                    store.selectBuiltInPersona(store.persona)
                                } else {
                                    store.selectCustomPersona(item.id)
                                }
                            } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(isActive ? palette.accent : palette.inkMuted)
                                        .padding(.top, 2)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(palette.inkPrimary)
                                        Text(item.directive)
                                            .font(.caption)
                                            .foregroundStyle(palette.inkSecondary)
                                            .multilineTextAlignment(.leading)
                                    }
                                    Spacer(minLength: 4)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                store.deleteCustomPersona(item.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(palette.inkMuted)
                                    .frame(width: 36, height: 36)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(11)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                TextField("人设名称（如：资治通鉴评点）", text: $newPersonaName)
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                TextField("风格指令（如：以史官冷峻笔法点评权谋得失）", text: $newPersonaDirective, axis: .vertical)
                    .lineLimit(2...4)
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Button {
                    let saved = store.saveCustomPersona(
                        AICompanionCustomPersona(name: newPersonaName, directive: newPersonaDirective)
                    )
                    if !saved.name.isEmpty {
                        store.selectCustomPersona(saved.id)
                        newPersonaName = ""
                        newPersonaDirective = ""
                    }
                } label: {
                    Label("保存并启用人设", systemImage: "plus.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                .disabled(
                    newPersonaName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || newPersonaDirective.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18)
    }

    private var customCommandsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("自定义快捷指令（\(store.customCommands.count)）")
                .font(.bookSerif(size: 16, weight: .bold))
                .foregroundStyle(palette.inkPrimary)
            Text("自动显示在伴读底部快捷胶囊栏，一键发送")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(starterCommands, id: \.title) { preset in
                        let exists = store.customCommands.contains { $0.title == preset.title }
                        Button {
                            guard !exists else { return }
                            store.saveCustomCommand(
                                AICompanionCustomCommand(
                                    title: preset.title,
                                    systemIcon: preset.icon,
                                    prompt: preset.prompt,
                                    mode: preset.mode
                                )
                            )
                        } label: {
                            Label(exists ? "已添 · \(preset.title)" : "+ \(preset.title)", systemImage: preset.icon)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(exists ? palette.inkMuted : palette.accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(palette.cardElevated, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(exists)
                    }
                }
            }

            if !store.customCommands.isEmpty {
                VStack(spacing: 8) {
                    ForEach(store.customCommands) { cmd in
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(cmd.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                    Text(cmd.mode.rawValue)
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(palette.accent)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(palette.accent.opacity(0.12), in: Capsule())
                                }
                                Text(cmd.prompt)
                                    .font(.caption)
                                    .foregroundStyle(palette.inkSecondary)
                            }
                            Spacer(minLength: 4)
                            Button {
                                store.deleteCustomCommand(cmd.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(palette.inkMuted)
                                    .frame(width: 36, height: 36)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(11)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                TextField("胶囊短标题（如：梳理战力）", text: $newCommandTitle)
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Picker("绑定模式", selection: $newCommandMode) {
                    ForEach(AICompanionMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                TextField("完整提问指令", text: $newCommandPrompt, axis: .vertical)
                    .lineLimit(2...4)
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Button {
                    store.saveCustomCommand(
                        AICompanionCustomCommand(
                            title: newCommandTitle,
                            systemIcon: newCommandMode.systemIcon,
                            prompt: newCommandPrompt,
                            mode: newCommandMode
                        )
                    )
                    newCommandTitle = ""
                    newCommandPrompt = ""
                } label: {
                    Label("添加到快捷指令栏", systemImage: "plus.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                .disabled(
                    newCommandTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || newCommandPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18)
    }
}

/// Level-2 Settings page showing per-model and per-book AI companion token usage statistics.
struct AICompanionUsageLedgerView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @State private var usageStore = AICompanionUsageStore.shared
    @State private var showClearConfirm = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                summaryGrid
                if !usageStore.byModel.isEmpty {
                    modelBreakdownCard
                }
                if !usageStore.byBook.isEmpty {
                    bookBreakdownCard
                }
                if !usageStore.records.isEmpty {
                    recentRecordsCard
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 36)
        }
        .studyCanvas(palette)
        .navigationTitle("API 用量与消耗账本")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .toolbar {
            if !usageStore.records.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清空") {
                        showClearConfirm = true
                    }
                    .foregroundStyle(palette.destructiveInk)
                }
            }
        }
        .confirmationDialog("清空所有用量记录？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空账本", role: .destructive) {
                usageStore.clearAll()
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var summaryGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("总览（含接口精确值与本地估算）")
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.inkSecondary)

            HStack(spacing: 10) {
                metricBox(title: "今日请求", value: "\(usageStore.todayRequests) 次")
                metricBox(title: "今日 Token", value: AICompanionUsageStore.formattedTokenCount(usageStore.todayTokens))
            }
            HStack(spacing: 10) {
                metricBox(title: "累计请求", value: "\(usageStore.totalRequests) 次")
                metricBox(title: "累计 Token", value: AICompanionUsageStore.formattedTokenCount(usageStore.totalTokens))
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18)
    }

    private func metricBox(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
            Text(value)
                .font(.bookSerif(size: 19, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(palette.inkPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var modelBreakdownCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("按模型分布")
                .font(.bookSerif(size: 15, weight: .bold))
                .foregroundStyle(palette.inkPrimary)
            ForEach(usageStore.byModel) { item in
                HStack {
                    Text(item.modelName)
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    Spacer()
                    Text("\(item.requestCount) 次 · \(AICompanionUsageStore.formattedTokenCount(item.totalTokens))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(palette.accent)
                }
                .padding(.vertical, 3)
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18)
    }

    private var bookBreakdownCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("按书籍分布")
                .font(.bookSerif(size: 15, weight: .bold))
                .foregroundStyle(palette.inkPrimary)
            ForEach(usageStore.byBook.prefix(10)) { item in
                HStack {
                    Text("《\(item.bookTitle)》")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    Spacer()
                    Text("\(item.requestCount) 次 · \(AICompanionUsageStore.formattedTokenCount(item.totalTokens))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(palette.inkSecondary)
                }
                .padding(.vertical, 3)
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18)
    }

    private var recentRecordsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("最近调用记录（近 \(min(usageStore.records.count, 20)) 条）")
                .font(.bookSerif(size: 15, weight: .bold))
                .foregroundStyle(palette.inkPrimary)
            ForEach(usageStore.records.prefix(20)) { record in
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(record.taskTag)\(record.bookTitle.isEmpty ? "" : " · 《\(record.bookTitle)》")")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)
                        Text("\(record.modelName) · \(record.timestamp.formatted(date: .omitted, time: .shortened))")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    Spacer()
                    Text("\(record.isEstimated ? "~" : "")\(AICompanionUsageStore.formattedTokenCount(record.totalTokens))")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
                .padding(.vertical, 2)
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18)
    }
}
