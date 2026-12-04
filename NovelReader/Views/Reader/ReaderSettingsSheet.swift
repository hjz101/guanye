import SwiftUI
import UniformTypeIdentifiers

struct ReaderSettingsSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    let onTypographyChanged: () -> Void

    @State private var isImportingFont = false
    @State private var fontImportMessage: String?

    private var palette: AppSkinPalette {
        AppSkinPalette.palette(for: settings.appSkin, colorScheme: colorScheme)
    }

    private var customBgColorBinding: Binding<Color> {
        Binding(
            get: { settings.effectiveBackgroundColor },
            set: { newColor in
                let hex = UIColor(newColor).hexString
                settings.customBackgroundHex = hex
                settings.theme = .custom
                onTypographyChanged()
            }
        )
    }

    private var customTextColorBinding: Binding<Color> {
        Binding(
            get: { settings.effectiveTextColor },
            set: { newColor in
                let hex = UIColor(newColor).hexString
                settings.customTextHex = hex
                settings.theme = .custom
                onTypographyChanged()
            }
        )
    }

    private var fontFileTypes: [UTType] {
        var types: [UTType] = [.font]
        if let ttf = UTType(filenameExtension: "ttf") { types.append(ttf) }
        if let otf = UTType(filenameExtension: "otf") { types.append(otf) }
        return types
    }

    var body: some View {
        @Bindable var settings = settings

        NavigationStack {
            Form {
                // Live Typography Preview Card
                Section("实时排版预览") {
                    livePreviewCard
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                }

                // Themes & Custom Colors
                Section("主题与自定义配色") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(ReaderTheme.allCases) { theme in
                                Button {
                                    settings.theme = theme
                                    onTypographyChanged()
                                } label: {
                                    VStack(spacing: 6) {
                                        Circle()
                                            .fill(theme == .custom ? settings.effectiveBackgroundColor : theme.backgroundColor)
                                            .frame(width: 38, height: 38)
                                            .overlay {
                                                if theme == .custom {
                                                    Image(systemName: "eyedropper")
                                                        .font(.caption)
                                                        .foregroundStyle(settings.effectiveTextColor)
                                                }
                                            }
                                            .overlay(
                                                Circle().strokeBorder(
                                                    settings.theme == theme ? Color.accentColor : Color.secondary.opacity(0.35),
                                                    lineWidth: settings.theme == theme ? 2.5 : 1
                                                )
                                            )
                                        Text(theme.displayName)
                                            .font(.caption2)
                                            .foregroundStyle(.primary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    ColorPicker("自定义背景色", selection: customBgColorBinding, supportsOpacity: false)
                    ColorPicker("自定义文字色", selection: customTextColorBinding, supportsOpacity: false)
                }

                // Page Turn Mode
                Section("翻页方式") {
                    Picker("翻页模式", selection: $settings.pageTurnMode) {
                        ForEach(PageTurnMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                // Built-in & Custom Imported Fonts
                Section {
                    ForEach(ReaderFontFamily.allCases) { font in
                        Button {
                            settings.fontFamily = font
                            settings.customFontPostScriptName = ""
                            onTypographyChanged()
                        } label: {
                            HStack {
                                Text(font.displayName)
                                    .font(Font(font.uiFont(size: 16)))
                                    .foregroundStyle(.primary)
                                Spacer()
                                if settings.customFontPostScriptName.isEmpty && settings.fontFamily == font {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                    }

                    ForEach(settings.importedFonts) { imported in
                        Button {
                            settings.customFontPostScriptName = imported.postScriptName
                            onTypographyChanged()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(imported.displayName)
                                        .font(Font(UIFont(name: imported.postScriptName, size: 16) ?? .systemFont(ofSize: 16)))
                                        .foregroundStyle(.primary)
                                    Text("已导入外部字体")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if settings.customFontPostScriptName == imported.postScriptName {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                CustomFontManager.deleteFont(imported)
                                settings.refreshImportedFonts()
                                onTypographyChanged()
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }

                    Button {
                        isImportingFont = true
                    } label: {
                        Label("从「文件」导入字体（.ttf / .otf）", systemImage: "square.and.arrow.down")
                    }

                    if let fontImportMessage {
                        Text(fontImportMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("字体（当前：\(settings.activeFontDisplayName)）")
                }

                // Fine Typography Controls
                Section("精细排版") {
                    VStack(alignment: .leading) {
                        LabeledContent("字号", value: "\(Int(settings.fontSize)) pt")
                        Slider(value: $settings.fontSize, in: 14...32, step: 1)
                            .onChange(of: settings.fontSize) { _, _ in onTypographyChanged() }
                    }

                    VStack(alignment: .leading) {
                        LabeledContent("行距", value: "\(Int(settings.lineSpacing)) pt")
                        Slider(value: $settings.lineSpacing, in: 4...24, step: 1)
                            .onChange(of: settings.lineSpacing) { _, _ in onTypographyChanged() }
                    }

                    VStack(alignment: .leading) {
                        LabeledContent("段距", value: "\(Int(settings.paragraphSpacing)) pt")
                        Slider(value: $settings.paragraphSpacing, in: 4...28, step: 2)
                            .onChange(of: settings.paragraphSpacing) { _, _ in onTypographyChanged() }
                    }

                    VStack(alignment: .leading) {
                        LabeledContent("左右页边距", value: "\(Int(settings.horizontalMargin)) pt")
                        Slider(value: $settings.horizontalMargin, in: 12...40, step: 2)
                            .onChange(of: settings.horizontalMargin) { _, _ in onTypographyChanged() }
                    }

                    Toggle("段首缩进两字符", isOn: $settings.firstLineIndentEnabled)
                        .onChange(of: settings.firstLineIndentEnabled) { _, _ in onTypographyChanged() }

                    Picker("对齐方式", selection: $settings.textAlignment) {
                        ForEach(ReaderTextAlignment.allCases) { align in
                            Text(align.displayName).tag(align)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: settings.textAlignment) { _, _ in onTypographyChanged() }

                    Picker("繁简转换", selection: $settings.chineseScriptMode) {
                        ForEach(ChineseScriptMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: settings.chineseScriptMode) { _, _ in onTypographyChanged() }
                }

                // Reading Ergonomics & Gestures
                Section("阅读手感与交互") {
                    Toggle("显示正文段评与神评", isOn: $settings.showInlineComments)
                        .onChange(of: settings.showInlineComments) { _, _ in onTypographyChanged() }
                    Toggle("音量键单手翻页（听书时自动暂停）", isOn: $settings.volumeKeyPagingEnabled)
                    Toggle("左边缘上下滑调节亮度", isOn: $settings.brightnessGestureEnabled)
                    Toggle("阅读时保持屏幕常亮", isOn: $settings.keepScreenAwake)
                    VStack(alignment: .leading) {
                        LabeledContent("自动翻页间隔", value: "\(Int(settings.autoPageIntervalSeconds)) 秒/页")
                        Slider(value: $settings.autoPageIntervalSeconds, in: 3...20, step: 1)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .studyCanvas(palette)
            .navigationTitle("阅读排版与字体")
            .navigationBarTitleDisplayMode(.inline)
            .fileImporter(
                isPresented: $isImportingFont,
                allowedContentTypes: fontFileTypes,
                allowsMultipleSelection: false
            ) { result in
                handleFontImport(result)
            }
        }
    }

    private var livePreviewCard: some View {
        let cfg = settings.typographyConfig
        let previewFont = Font(cfg.resolvedUIFont(size: min(cfg.fontSize, 22)))
        let indent = settings.firstLineIndentEnabled ? "　　" : ""

        return VStack(alignment: .leading, spacing: min(settings.paragraphSpacing * 0.6, 14)) {
            Text("\(indent)立秋后的长安城，暮色比往日来得更早些。暮鼓三百声刚落，坊门陆续闭紧。")
                .font(previewFont)
                .lineSpacing(min(settings.lineSpacing * 0.8, 16))
                .foregroundStyle(settings.effectiveTextColor)
            Text("\(indent)檐下烛光轻晃，翻开书页即是另一个世界。")
                .font(previewFont)
                .lineSpacing(min(settings.lineSpacing * 0.8, 16))
                .foregroundStyle(settings.effectiveTextColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, min(settings.horizontalMargin, 26))
        .padding(.vertical, 14)
        .background(settings.effectiveBackgroundColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.8)
        )
    }

    private func handleFontImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            fontImportMessage = "导入失败：\(error.localizedDescription)"
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let imported = try CustomFontManager.importFont(from: url)
                settings.refreshImportedFonts()
                settings.customFontPostScriptName = imported.postScriptName
                onTypographyChanged()
                fontImportMessage = "已导入并启用字体「\(imported.displayName)」"
            } catch {
                fontImportMessage = error.localizedDescription
            }
        }
    }
}
