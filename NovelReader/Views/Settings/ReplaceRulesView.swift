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
    @State private var showFileImporter = false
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
                }
                .listRowBackground(palette.cardSurface)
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
                .listRowBackground(palette.cardSurface)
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
                        .listRowBackground(palette.cardSurface)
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
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .studyCanvas(palette)
        .navigationTitle("正文净化替换")
        .navigationBarTitleDisplayMode(.inline)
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
                        showFileImporter = true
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
            PasteReplaceRulesSheet { text in
                importRules(from: Data(text.utf8))
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.json, .plainText],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    importRules(from: data)
                }
            }
        }
    }

    private func importRules(from data: Data) {
        do {
            let snapshots = try ReplaceRuleEngine.decodeLegadoRules(from: data)
            for snap in snapshots {
                let rule = ReplaceRule(
                    name: snap.name,
                    pattern: snap.pattern,
                    replacement: snap.replacement,
                    isRegex: snap.isRegex,
                    isEnabled: snap.isEnabled,
                    scope: snap.scope
                )
                modelContext.insert(rule)
            }
            try modelContext.save()
            statusBanner = "成功导入 \(snapshots.count) 条净化规则"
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
                Section("作用范围（可选）") {
                    TextField("留空作用于全部书籍，或填书名（逗号分隔）", text: $scope)
                }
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
    let onImport: (String) -> Void
    @State private var text = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                Text("粘贴 Legado 替换规则 JSON 数组或单对象")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                TextEditor(text: $text)
                    .font(.caption.monospaced())
                    .padding(8)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary, lineWidth: 1))
                    .padding(.horizontal)
            }
            .padding(.top, 12)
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
