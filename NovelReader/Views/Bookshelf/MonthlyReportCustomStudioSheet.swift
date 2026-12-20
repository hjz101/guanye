import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Dedicated customization & standalone HTML/CSS template library sheet for Monthly Reports.
/// Kept completely independent of ThemePack (`.guanyetheme`).
struct MonthlyReportCustomStudioSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @Bindable var store: MonthlyReportTemplateStore
    let report: MonthlyReadingReport
    var onTemplateChanged: () -> Void = {}

    @State private var activeTab: StudioTab = .templates
    @State private var showAIPromptPreview = false
    @State private var showPasteImportSheet = false
    @State private var pasteJSONText = ""
    @State private var showFileImporter = false
    @State private var editingTemplate: MonthlyReportHTMLTemplate?
    @State private var isCreatingNew = false
    @State private var exportURL: URL?
    @State private var toastMessage: String?

    private enum StudioTab: String, CaseIterable, Identifiable {
        case templates = "HTML/CSS 模板"
        case visual = "视觉微调"
        var id: String { rawValue }
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Picker("定制分区", selection: $activeTab) {
                        ForEach(StudioTab.allCases) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)

                    if activeTab == .templates {
                        aiPromptBannerCard
                        importAndCreateBar
                        templatesListSection
                    } else {
                        visualTweaksSection
                    }
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("自定义月报")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let toastMessage {
                    Text(toastMessage)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(palette.primaryButtonBg, in: Capsule())
                        .padding(.bottom, 10)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .sheet(isPresented: $showPasteImportSheet) {
                pasteImportSheet
            }
            .sheet(item: $editingTemplate) { tpl in
                MonthlyReportHTMLEditorSheet(
                    template: tpl,
                    isNew: isCreatingNew,
                    onSave: { saved in
                        if isCreatingNew {
                            let created = store.saveNewTemplate(
                                name: saved.name,
                                tagline: saved.tagline,
                                htmlTemplate: saved.htmlTemplate,
                                cssTemplate: saved.cssTemplate
                            )
                            store.selectCustom(created)
                            showToast("已新建并应用「\(created.name)」")
                        } else {
                            store.updateTemplate(saved)
                            showToast("已保存「\(saved.name)」")
                        }
                        onTemplateChanged()
                    }
                )
            }
            .sheet(isPresented: Binding(
                get: { exportURL != nil },
                set: { if !$0 { exportURL = nil } }
            )) {
                if let exportURL {
                    BookExportShareSheet(url: exportURL, onComplete: { self.exportURL = nil })
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.json, .plainText],
                allowsMultipleSelection: false
            ) { result in
                handleFileImport(result)
            }
        }
    }

    // MARK: - AI Prompt Copyable Card

    private var aiPromptBannerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Text("AI 一键生成月报模板")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("独立于主题包")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(palette.inkMuted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(palette.cardElevated, in: Capsule())
            }

            Text("复制提示词发给任意 AI，填入想要的风格（如民国书局、极简瑞士风、胶片画报等），把返回的 JSON 粘贴导入即可生成专属月报。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string = MonthlyReportTemplateStore.aiPromptGuideMarkdown
                    showToast("已复制 AI 月报生成提示词")
                } label: {
                    Label("复制 AI 提示词", systemImage: "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(AppMotion.snappy) {
                        showAIPromptPreview.toggle()
                    }
                } label: {
                    Label(showAIPromptPreview ? "收起文档" : "查看规范", systemImage: showAIPromptPreview ? "chevron.up" : "doc.text")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            if showAIPromptPreview {
                ScrollView {
                    Text(MonthlyReportTemplateStore.aiPromptGuideMarkdown)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(palette.inkSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(maxHeight: 220)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    private var importAndCreateBar: some View {
        HStack(spacing: 8) {
            actionPill("粘贴 JSON", icon: "doc.on.clipboard") {
                pasteJSONText = ""
                showPasteImportSheet = true
            }
            actionPill("文件导入", icon: "folder") {
                showFileImporter = true
            }
            actionPill("新建模板", icon: "plus") {
                isCreatingNew = true
                editingTemplate = MonthlyReportHTMLTemplate(
                    name: "我的月报模板",
                    tagline: "自定义 HTML/CSS 海报",
                    htmlTemplate: MonthlyReportTemplateStore.starterTemplates[0].htmlTemplate,
                    cssTemplate: MonthlyReportTemplateStore.starterTemplates[0].cssTemplate
                )
            }
        }
    }

    private func actionPill(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(palette.cardBorder, lineWidth: 0.7)
                )
        }
        .buttonStyle(.plain)
    }

    private var templatesListSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("HTML/CSS 模板库（点击即应用）")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkMuted)

            ForEach(store.allHTMLTemplates) { tpl in
                let isSelected = store.preferences.selectedTemplateID == tpl.selectionKey
                let isStarter = store.isStarterTemplate(tpl)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 10) {
                        Button {
                            store.selectCustom(tpl)
                            onTemplateChanged()
                            showToast("已切换至「\(tpl.name)」")
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "doc.richtext")
                                    .font(.title3)
                                    .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(tpl.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(palette.inkPrimary)
                                        if isStarter {
                                            Text("内置示例")
                                                .font(.system(size: 9.5, weight: .medium))
                                                .foregroundStyle(palette.inkMuted)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(palette.cardElevated, in: Capsule())
                                        }
                                    }
                                    if !tpl.tagline.isEmpty {
                                        Text(tpl.tagline)
                                            .font(.caption)
                                            .foregroundStyle(palette.inkSecondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Menu {
                            Button("编辑 HTML / CSS", systemImage: "chevron.left.forwardslash.chevron.right") {
                                isCreatingNew = false
                                editingTemplate = tpl
                            }
                            Button("复制副本", systemImage: "plus.square.on.square") {
                                let copy = store.duplicateTemplate(tpl)
                                store.selectCustom(copy)
                                onTemplateChanged()
                                showToast("已创建副本「\(copy.name)」")
                            }
                            Button("导出 JSON", systemImage: "square.and.arrow.up") {
                                if let url = try? store.exportTempFile(for: tpl) {
                                    exportURL = url
                                }
                            }
                            if !isStarter {
                                Button("删除模板", systemImage: "trash", role: .destructive) {
                                    store.deleteTemplate(id: tpl.id)
                                    onTemplateChanged()
                                    showToast("已删除「\(tpl.name)」")
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.body)
                                .foregroundStyle(palette.inkSecondary)
                                .frame(width: 44, height: 44)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    (isSelected ? palette.accent.opacity(0.08) : palette.cardSurface),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(isSelected ? palette.accent.opacity(0.55) : palette.cardBorder, lineWidth: isSelected ? 1.2 : 0.7)
                )
            }
        }
    }

    // MARK: - Visual Tweaks Tab

    private var visualTweaksSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text("文案与印章")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)

                VStack(alignment: .leading, spacing: 4) {
                    Text("月报副标题 / 落款文案")
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                    TextField("默认：一页一页，走过\(report.chineseMonthName)。", text: $store.preferences.customSubtitle)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                        .padding(10)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("印章文字（1~4 字，留空自动生成：\(report.suggestedSealText)）")
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                    TextField("例如：夜读 / 听风 / 沉潜", text: $store.preferences.customSealText)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                        .padding(10)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .padding(14)
            .studyCard(palette, cornerRadius: 18)

            VStack(alignment: .leading, spacing: 6) {
                Text("展示模块开关（原生模板即时生效）")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .padding(.bottom, 4)

                ForEach(MonthlyReportModule.allCases) { mod in
                    Toggle(isOn: Binding(
                        get: { !store.preferences.hiddenModules.contains(mod) },
                        set: { visible in
                            store.preferences.setModuleVisible(mod, visible: visible)
                            onTemplateChanged()
                        }
                    )) {
                        Text(mod.displayName)
                            .font(.subheadline)
                            .foregroundStyle(palette.inkPrimary)
                    }
                    .tint(palette.accent)
                    .frame(minHeight: 40)
                }

                Divider().opacity(0.4).padding(.vertical, 4)

                Toggle(isOn: $store.preferences.hideBookList) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("分享隐私模式（隐藏书单）")
                            .font(.subheadline)
                            .foregroundStyle(palette.inkPrimary)
                        Text("开启后原生与自定义模板均自动隐藏具体书名与封面")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                .tint(palette.accent)
            }
            .padding(14)
            .studyCard(palette, cornerRadius: 18)

            Button {
                store.resetVisualPreferences()
                onTemplateChanged()
                showToast("已重置视觉微调为默认")
            } label: {
                Text("恢复默认微调设置")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.accent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Paste JSON Import Sheet

    private var pasteImportSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("把 AI 生成的 `guanye.monthlyReportTemplate.v1` JSON 粘贴到下方：")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)

                TextEditor(text: $pasteJSONText)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(palette.inkPrimary)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                Button {
                    if let clip = UIPasteboard.general.string, !clip.isEmpty {
                        pasteJSONText = clip
                    }
                } label: {
                    Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            .studyCanvas(palette)
            .navigationTitle("粘贴导入月报模板")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { showPasteImportSheet = false }
                        .foregroundStyle(palette.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("导入") {
                        let data = Data(pasteJSONText.utf8)
                        do {
                            let imported = try store.importTemplates(from: data, selectFirst: true)
                            showPasteImportSheet = false
                            onTemplateChanged()
                            showToast("已导入并应用「\(imported.first?.name ?? "月报模板")」")
                        } catch {
                            showToast(error.localizedDescription)
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .disabled(pasteJSONText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let fallbackName = url.deletingPathExtension().deletingPathExtension().lastPathComponent
            let imported = try store.importTemplates(
                from: data,
                defaultName: fallbackName.isEmpty ? "导入的月报模板" : fallbackName,
                selectFirst: true
            )
            onTemplateChanged()
            showToast("已导入 \(imported.count) 套月报模板")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func showToast(_ text: String) {
        withAnimation(AppMotion.snappy) {
            toastMessage = text
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.4))
            if toastMessage == text {
                withAnimation(AppMotion.snappy) { toastMessage = nil }
            }
        }
    }
}

// MARK: - HTML/CSS Template Code Editor

private struct MonthlyReportHTMLEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @State private var name: String
    @State private var tagline: String
    @State private var htmlTemplate: String
    @State private var cssTemplate: String
    @State private var codeTab: Int = 0

    let originalID: UUID
    let isNew: Bool
    let onSave: (MonthlyReportHTMLTemplate) -> Void

    init(template: MonthlyReportHTMLTemplate, isNew: Bool, onSave: @escaping (MonthlyReportHTMLTemplate) -> Void) {
        self.originalID = template.id
        self.isNew = isNew
        self.onSave = onSave
        _name = State(initialValue: template.name)
        _tagline = State(initialValue: template.tagline)
        _htmlTemplate = State(initialValue: template.htmlTemplate)
        _cssTemplate = State(initialValue: template.cssTemplate)
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                TextField("模板名称", text: $name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .padding(10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                TextField("一句话简介（可选）", text: $tagline)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .padding(10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Picker("代码", selection: $codeTab) {
                    Text("HTML").tag(0)
                    Text("CSS").tag(1)
                }
                .pickerStyle(.segmented)

                TextEditor(text: codeTab == 0 ? $htmlTemplate : $cssTemplate)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(palette.inkPrimary)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .padding(16)
            .studyCanvas(palette)
            .navigationTitle(isNew ? "新建月报模板" : "编辑月报模板")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        onSave(MonthlyReportHTMLTemplate(
                            id: originalID,
                            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "自定义月报" : name,
                            tagline: tagline,
                            htmlTemplate: htmlTemplate,
                            cssTemplate: cssTemplate
                        ))
                        dismiss()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                }
            }
        }
    }
}
