import SwiftUI
import UniformTypeIdentifiers

extension ReaderSettingsSheet {
    // MARK: - Subpage 1: Fonts & Custom Import

    var fontsSubpage: some View {
        ScrollView {
            VStack(spacing: 10) {
                ForEach(ReaderFontFamily.allCases) { font in
                    let isSelected = settings.customFontPostScriptName.isEmpty && settings.fontFamily == font
                    Button {
                        settings.fontFamily = font
                        settings.customFontPostScriptName = ""
                        onTypographyChanged()
                    } label: {
                        HStack {
                            Text("\(font.displayName) · 观页书房")
                                .font(Font(font.uiFont(size: 16)))
                                .foregroundStyle(isSelected ? palette.accent : palette.inkPrimary)
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(palette.accent)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(
                            isSelected ? palette.accent.opacity(0.10) : palette.cardSurface,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(
                                    isSelected ? palette.accent : palette.cardBorder,
                                    lineWidth: isSelected ? 1.4 : palette.cardBorderWidth
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }

                ForEach(settings.importedFonts) { imported in
                    let isSelected = (settings.customFontPostScriptName == imported.postScriptName)
                    HStack {
                        Button {
                            settings.customFontPostScriptName = imported.postScriptName
                            onTypographyChanged()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(imported.displayName)
                                        .font(Font(UIFont(name: imported.postScriptName, size: 16) ?? .systemFont(ofSize: 16)))
                                        .foregroundStyle(isSelected ? palette.accent : palette.inkPrimary)
                                    Text("已导入外部字体")
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkMuted)
                                }
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(palette.accent)
                                }
                            }
                        }
                        .buttonStyle(.plain)

                        Button(role: .destructive) {
                            CustomFontManager.deleteFont(imported)
                            settings.refreshImportedFonts()
                            onTypographyChanged()
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                                .padding(.leading, 10)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("删除导入字体")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(
                        isSelected ? palette.accent.opacity(0.10) : palette.cardSurface,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(
                                isSelected ? palette.accent : palette.cardBorder,
                                lineWidth: isSelected ? 1.4 : palette.cardBorderWidth
                            )
                    )
                }

                Button {
                    SystemFilePicker.present(contentTypes: [.item], allowsMultipleSelection: false) { urls in
                        handleFontImport(.success(urls))
                    }
                } label: {
                    Label("从「文件」导入字体（.ttf / .otf）", systemImage: "square.and.arrow.down")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(palette.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(palette.accent.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                        )
                }
                .buttonStyle(.plain)

                if let fontImportMessage {
                    Text(fontImportMessage)
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
        }
    }

    // MARK: - Subpage 2: Custom Colors

    var customColorSubpage: some View {
        let curatedSwatches: [(name: String, bg: String, fg: String)] = [
            ("古籍宣纸", "#F5EEDB", "#2C2218"),
            ("青瓷护眼", "#DCE9DD", "#1E3022"),
            ("松烟夜墨", "#171A21", "#D2D7E0"),
            ("暖褐深书房", "#1B1612", "#DED4C5")
        ]

        return ScrollView {
            VStack(spacing: 12) {
                VStack(spacing: 0) {
                    ColorPicker("自定义背景色", selection: customBgColorBinding, supportsOpacity: false)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)

                    Divider().opacity(0.35).padding(.horizontal, 14)

                    ColorPicker("自定义文字色", selection: customTextColorBinding, supportsOpacity: false)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                }
                .studyCard(palette, cornerRadius: 16)

                VStack(alignment: .leading, spacing: 8) {
                    Text("推荐配色组合")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkMuted)
                        .padding(.horizontal, 2)

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ForEach(curatedSwatches, id: \.name) { swatch in
                            let bgCol = Color(uiColor: UIColor(hexString: swatch.bg) ?? .white)
                            let fgCol = Color(uiColor: UIColor(hexString: swatch.fg) ?? .black)
                            Button {
                                settings.customBackgroundHex = swatch.bg
                                settings.customTextHex = swatch.fg
                                settings.theme = .custom
                                onTypographyChanged()
                            } label: {
                                HStack {
                                    Text("Aa")
                                        .font(.bookSerif(size: 14, weight: .bold))
                                        .foregroundStyle(fgCol)
                                    Text(swatch.name)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(fgCol.opacity(0.9))
                                    Spacer()
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(bgCol, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(palette.cardBorder, lineWidth: 0.9)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
        }
    }

    // MARK: - Subpage 3: Fine Typography Sliders & Script

    var fineTypographySubpage: some View {
        @Bindable var settings = settings
        let twoColumns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10)
        ]

        return ScrollView {
            VStack(spacing: 12) {
                LazyVGrid(columns: twoColumns, spacing: 10) {
                    compactGridStepperCell(title: "字号") {
                        CapsuleNumericStepper(
                            value: $settings.fontSize,
                            range: 14...32,
                            step: 1,
                            unit: "pt",
                            palette: palette,
                            gridCompact: true,
                            onChanged: onTypographyChanged
                        )
                    }
                    compactGridStepperCell(title: "行距") {
                        CapsuleNumericStepper(
                            value: $settings.lineSpacing,
                            range: 4...24,
                            step: 1,
                            unit: "pt",
                            palette: palette,
                            gridCompact: true,
                            onChanged: onTypographyChanged
                        )
                    }
                    compactGridStepperCell(title: "段距") {
                        CapsuleNumericStepper(
                            value: $settings.paragraphSpacing,
                            range: 4...28,
                            step: 2,
                            unit: "pt",
                            palette: palette,
                            gridCompact: true,
                            onChanged: onTypographyChanged
                        )
                    }
                    compactGridStepperCell(title: "字距") {
                        CapsuleNumericStepper(
                            value: $settings.letterSpacing,
                            range: -1...6,
                            step: 0.5,
                            unit: "pt",
                            decimals: 1,
                            palette: palette,
                            gridCompact: true,
                            onChanged: onTypographyChanged
                        )
                    }
                }
                .padding(12)
                .studyCard(palette, cornerRadius: 16)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("四向独立页边距")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)
                        Spacer()
                        Button("重置默认") {
                            settings.topMargin = 14
                            settings.bottomMargin = 14
                            settings.leftMargin = 22
                            settings.rightMargin = 22
                            onTypographyChanged()
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.accent)
                        .buttonStyle(.plain)
                    }

                    LazyVGrid(columns: twoColumns, spacing: 10) {
                        compactGridStepperCell(title: "上边距") {
                            CapsuleNumericStepper(
                                value: $settings.topMargin,
                                range: 0...60,
                                step: 2,
                                unit: "pt",
                                palette: palette,
                                gridCompact: true,
                                onChanged: onTypographyChanged
                            )
                        }
                        compactGridStepperCell(title: "下边距") {
                            CapsuleNumericStepper(
                                value: $settings.bottomMargin,
                                range: 0...60,
                                step: 2,
                                unit: "pt",
                                palette: palette,
                                gridCompact: true,
                                onChanged: onTypographyChanged
                            )
                        }
                        compactGridStepperCell(title: "左边距") {
                            CapsuleNumericStepper(
                                value: $settings.leftMargin,
                                range: 8...60,
                                step: 2,
                                unit: "pt",
                                palette: palette,
                                gridCompact: true,
                                onChanged: onTypographyChanged
                            )
                        }
                        compactGridStepperCell(title: "右边距") {
                            CapsuleNumericStepper(
                                value: $settings.rightMargin,
                                range: 8...60,
                                step: 2,
                                unit: "pt",
                                palette: palette,
                                gridCompact: true,
                                onChanged: onTypographyChanged
                            )
                        }
                    }
                }
                .padding(12)
                .studyCard(palette, cornerRadius: 16)

                VStack(spacing: 12) {
                    Toggle("段首缩进两字符", isOn: $settings.firstLineIndentEnabled)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                        .tint(palette.accent)
                        .onChange(of: settings.firstLineIndentEnabled) { _, _ in onTypographyChanged() }

                    Divider().opacity(0.35)

                    HStack {
                        Text("对齐方式")
                            .font(.subheadline)
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        HStack(spacing: 6) {
                            ForEach(ReaderTextAlignment.allCases) { align in
                                let selected = (settings.textAlignment == align)
                                Button {
                                    settings.textAlignment = align
                                    onTypographyChanged()
                                } label: {
                                    Text(align.displayName)
                                        .font(.caption.weight(selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? palette.accent : palette.inkSecondary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            selected ? palette.accent.opacity(0.14) : palette.inkPrimary.opacity(0.06),
                                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    Divider().opacity(0.35)

                    HStack {
                        Text("繁简转换")
                            .font(.subheadline)
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        HStack(spacing: 6) {
                            ForEach(ChineseScriptMode.allCases) { mode in
                                let selected = (settings.chineseScriptMode == mode)
                                Button {
                                    settings.chineseScriptMode = mode
                                    onTypographyChanged()
                                } label: {
                                    Text(mode.displayName)
                                        .font(.caption.weight(selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? palette.accent : palette.inkSecondary)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 6)
                                        .background(
                                            selected ? palette.accent.opacity(0.14) : palette.inkPrimary.opacity(0.06),
                                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 16)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
        }
    }

    private func compactGridStepperCell<Control: View>(
        title: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.inkSecondary)
                .lineLimit(1)
            control()
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(palette.inkPrimary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Subpage 4: Reading Ergonomics & Comments Toggle

    /// 3×3 grid editor: tap a cell to cycle its action; a long-press reveals the full action menu.
    private var tapZoneEditor: some View {
        @Bindable var settings = settings
        return VStack(alignment: .leading, spacing: 10) {
            Text("自定义九宫格点击热区")
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)

            // Presets
            HStack(spacing: 6) {
                ForEach(TapZonePreset.allCases) { preset in
                    Button {
                        settings.applyTapZonePreset(preset)
                    } label: {
                        Text(preset.label)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .buttonStyle(.plain)
                }
            }

            // Grid: 3 columns × 3 rows. Body-sized cells are comfortable to hit.
            VStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: 5) {
                        ForEach(0..<3, id: \.self) { column in
                            let action = settings.tapZones[row, column]
                            Button {
                                // Cycle forward through the actions; the menu guard prevents ending
                                // in a state where no cell opens the HUD.
                                let all = TapZoneAction.allCases
                                let next = all[(all.firstIndex(of: action)! + 1) % all.count]
                                var grid = settings.tapZones
                                grid[row, column] = next
                                settings.tapZones = grid
                            } label: {
                                VStack(spacing: 3) {
                                    Image(systemName: action.systemImage)
                                        .font(.system(size: 15, weight: .semibold))
                                    Text(action.label)
                                        .font(.system(size: 9))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.7)
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                                .foregroundStyle(action == .none ? palette.inkMuted : palette.inkPrimary)
                                .background(
                                    action == .toggleHUD
                                        ? palette.accent.opacity(0.16)
                                        : palette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(action == .toggleHUD ? palette.accent : palette.cardBorder, lineWidth: 0.8)
                                )
                            }
                            .buttonStyle(.plain)
                            .onLongPressGesture {
                                editingTapCell = (row, column)
                            }
                        }
                    }
                }
            }

            Text("点格子循环切换动作，长按格子打开完整菜单。菜单格（高亮）至少保留一个，防止唤不出设置。")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
        .confirmationDialog("选择此格动作", isPresented: Binding(
            get: { editingTapCell != nil },
            set: { if !$0 { editingTapCell = nil } }
        )) {
            ForEach(TapZoneAction.allCases, id: \.self) { action in
                Button(action.label) {
                    if let cell = editingTapCell {
                        var grid = settings.tapZones
                        grid[cell.row, cell.column] = action
                        settings.tapZones = grid
                    }
                    editingTapCell = nil
                }
            }
            Button("取消", role: .cancel) { editingTapCell = nil }
        }
    }

    var ergonomicsSubpage: some View {
        @Bindable var settings = settings

        return ScrollView {
            VStack(spacing: 12) {
                VStack(spacing: 10) {
                    Toggle("页脚显示实时时间与电量", isOn: $settings.showFooterTimeAndBattery)
                        .onChange(of: settings.showFooterTimeAndBattery) { _, _ in onTypographyChanged() }
                    Divider().opacity(0.35)
                    Toggle("阅读时隐藏顶部状态栏", isOn: $settings.hideStatusBarWhileReading)
                    Divider().opacity(0.35)
                    Toggle("显示正文段评与神评", isOn: $settings.showInlineComments)
                        .onChange(of: settings.showInlineComments) { _, _ in onTypographyChanged() }
                    Divider().opacity(0.35)
                    Toggle("音量键单手翻页（听书时暂停）", isOn: $settings.volumeKeyPagingEnabled)
                    Divider().opacity(0.35)
                    Toggle("左边缘上下滑调节亮度", isOn: $settings.brightnessGestureEnabled)
                    Divider().opacity(0.35)
                    Toggle("阅读时保持屏幕常亮", isOn: $settings.keepScreenAwake)
                }
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
                .tint(palette.accent)
                .padding(14)
                .studyCard(palette, cornerRadius: 16)

                    tapZoneEditor
                VStack(spacing: 6) {
                    sliderRow(title: "自动翻页间隔", valueText: "\(Int(settings.autoPageIntervalSeconds)) 秒/页") {
                        Slider(value: $settings.autoPageIntervalSeconds, in: 3...20, step: 1)
                            .tint(palette.accent)
                    }
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 16)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
        }
    }

    private func capsuleStepperRow<Control: View>(
        title: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
            Spacer(minLength: 8)
            control()
        }
    }

    private func sliderRow<Control: View>(
        title: String,
        valueText: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text(valueText)
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
            }
            control()
        }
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
