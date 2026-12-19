import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct ReplaceRulesView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @Query(sort: \ReplaceRule.createdAt, order: .reverse)
    private var rules: [ReplaceRule]

    @State private var showAddSheet = false
    @State private var showPasteSheet = false
    @State private var statusBanner: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        List {
            if let statusBanner {
                Section {
                    Text(statusBanner)
                        .font(.footnote)
                        .foregroundStyle(palette.inkSecondary)
                        .studyListRow(palette)
                }
            }

            Section("一键净读净化套装") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(ReplaceRulePack.curatedPacks) { pack in
                            Button {
                                let added = pack.install(into: modelContext, existingRules: rules)
                                statusBanner = added > 0
                                    ? "已安装「\(pack.title)」(\(added) 条规则)"
                                    : "「\(pack.title)」中的规则已全部存在"
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Label(pack.title, systemImage: pack.systemImage)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                    Text(pack.subtitle)
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkMuted)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .frame(width: 210, alignment: .leading)
                                .studyCard(palette, cornerRadius: 14)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .studyListRow(palette)
            }

            if rules.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "wand.and.stars")
                        .font(.largeTitle)
                        .foregroundStyle(palette.accent)
                    Text("尚无正文净化规则")
                        .font(.bookSerif(size: 18, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("可手动新建正则替换规则，或直接导入 Legado 3.0 净化规则 JSON，自动去除广告水印与乱码。")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .studyListRow(palette)
            } else {
                Section("规则列表（\(rules.filter(\.isEnabled).count)/\(rules.count) 启用）") {
                    ForEach(rules) { rule in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(rule.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                    if rule.isRegex {
                                        StudyBadge(text: "正则", palette: palette)
                                    }
                                }
                                Text(rule.pattern)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(palette.inkMuted)
                                    .lineLimit(1)
                                if !rule.scope.isEmpty {
                                    Text("适用：\(rule.scope)")
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkSecondary)
                                }
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { rule.isEnabled },
                                set: { val in
                                    rule.isEnabled = val
                                    try? modelContext.save()
                                }
                            ))
                            .labelsHidden()
                        }
                        .studyListRow(palette)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                modelContext.delete(rule)
                                try? modelContext.save()
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .tint(palette.accent)
        .scrollContentBackground(.hidden)
        .studyCanvas(palette)
        .navigationTitle("正文净化替换")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showAddSheet = true
                    } label: {
                        Label("新建规则", systemImage: "plus")
                    }
                    Button {
                        showPasteSheet = true
                    } label: {
                        Label("粘贴 Legado 规则 JSON", systemImage: "doc.on.clipboard")
                    }
                    Button {
                        SystemFilePicker.present(contentTypes: [.item], allowsMultipleSelection: false) { urls in
                            guard let url = urls.first else { return }
                            do {
                                let data = try SystemFilePicker.readFileData(from: url)
                                importRules(from: data)
                            } catch {
                                statusBanner = "读取文件失败：\(error.localizedDescription)"
                            }
                        }
                    } label: {
                        Label("从文件导入 JSON", systemImage: "folder")
                    }
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showAddSheet) {
            AddReplaceRuleSheet(palette: palette) { rule in
                modelContext.insert(rule)
                try? modelContext.save()
                statusBanner = "已添加规则「\(rule.name)」"
            }
        }
        .sheet(isPresented: $showPasteSheet) {
            PasteReplaceRulesSheet(palette: palette) { text in
                importRules(from: Data(text.utf8))
            }
        }
    }

    private func importRules(from data: Data) {
        do {
            let snapshots = try ReplaceRuleEngine.decodeLegadoRules(from: data)
            statusBanner = try ReplaceRuleImporter.importRules(snapshots, into: modelContext).message
        } catch {
            statusBanner = "导入失败：\(error.localizedDescription)"
        }
    }
}

private struct AddReplaceRuleSheet: View {
    @Environment(\.dismiss) private var dismiss
    let palette: AppSkinPalette
    let onSave: (ReplaceRule) -> Void

    @State private var name = ""
    @State private var pattern = ""
    @State private var replacement = ""
    @State private var isRegex = true
    @State private var scope = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("规则信息") {
                    TextField("规则名称（如：去除网址水印）", text: $name)
                    TextField("匹配内容 / 正则表达式", text: $pattern)
                        .font(.body.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("替换为（留空表示删除）", text: $replacement)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Toggle("使用正则表达式", isOn: $isRegex)
                }
                .listRowBackground(palette.cardSurface)
                Section("作用范围（可选）") {
                    TextField("留空作用于全部书籍，或填书名（逗号分隔）", text: $scope)
                }
                .listRowBackground(palette.cardSurface)
            }
            .scrollContentBackground(.hidden)
            .studyCanvas(palette)
            .navigationTitle("新建净化规则")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let rule = ReplaceRule(
                            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? pattern : name,
                            pattern: pattern,
                            replacement: replacement,
                            isRegex: isRegex,
                            scope: scope
                        )
                        onSave(rule)
                        dismiss()
                    }
                    .disabled(pattern.isEmpty)
                }
            }
        }
    }
}

private struct PasteReplaceRulesSheet: View {
    @Environment(\.dismiss) private var dismiss
    let palette: AppSkinPalette
    let onImport: (String) -> Void
    @State private var text = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                Text("粘贴 Legado 替换规则 JSON 数组或单对象")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .padding(.horizontal)
                TextEditor(text: $text)
                    .font(.caption.monospaced())
                    .foregroundStyle(palette.inkPrimary)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .studyCard(palette, cornerRadius: 10)
                    .padding(.horizontal)
            }
            .padding(.top, 12)
            .studyCanvas(palette)
            .tint(palette.accent)
            .navigationTitle("导入净化规则")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入") {
                        onImport(text)
                        dismiss()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
