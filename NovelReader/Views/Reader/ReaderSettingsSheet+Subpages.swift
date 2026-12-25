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

    // MARK: - Subpage 2: Reader Theme & Paper Color Mode

    var appearanceSubpage: some View {
        let activePack = themeManager.effectiveReaderPack(for: settings.effectiveIsDark ? .dark : .light)
        let dedicatedReaderPack = themeManager.readerPack
        let boundName = bookID.flatMap { themeManager.boundThemePackName(for: $0) }
        let orderedThemePacks = themeManager.customPacks + ThemePack.builtInPacks
        let isDarkMode = settings.effectiveIsDark
        let isFollowingThemePaper = settings.isUsingThemeLinkedPaperColors

        return ScrollView {
            VStack(spacing: 12) {
                // Card 1: Reader Theme Gallery (Imported Custom Packs First + Built-In) + Actions
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Text("阅读主题")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkSecondary)

                            if !themeManager.customPacks.isEmpty {
                                Text("已导入 \(themeManager.customPacks.count) 套")
                                    .font(.caption2.weight(.medium).monospacedDigit())
                                    .foregroundStyle(palette.accent)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(palette.accent.opacity(0.12), in: Capsule())
                            }

                            Spacer(minLength: 4)

                            if dedicatedReaderPack != nil {
                                Button {
                                    withAnimation(AppMotion.snappy) {
                                        themeManager.selectReaderPack(nil)
                                        onTypographyChanged()
                                    }
                                } label: {
                                    Text("恢复跟随全局")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(palette.accent)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(palette.accent.opacity(0.10), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            } else {
                                Text("跟随全局：\(activePack.name)")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                                    .lineLimit(1)
                            }
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 10) {
                                ForEach(orderedThemePacks) { pack in
                                    let isDedicatedSelected = (dedicatedReaderPack?.id == pack.id)
                                    let isSelected = (activePack.id == pack.id)
                                    Button {
                                        applyReaderThemeSelection(pack: pack, isDarkMode: isDarkMode)
                                    } label: {
                                        readerThemeMiniCard(
                                            pack: pack,
                                            isDark: isDarkMode,
                                            isSelected: isSelected,
                                            isDedicated: isDedicatedSelected
                                        )
                                    }
                                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.96))
                                    .contextMenu {
                                        Button {
                                            applyReaderThemeSelection(pack: pack, isDarkMode: isDarkMode)
                                        } label: {
                                            Label("设为阅读主题", systemImage: "paintpalette")
                                        }

                                        if let bookID {
                                            Button {
                                                themeManager.bindTheme(pack.id, for: bookID)
                                                if pack.readerPaper.linkPaperColors || pack.readerPaper.resolvedPaperHexPair(isDark: isDarkMode) != nil {
                                                    settings.followThemePaperColors = true
                                                }
                                                settings.applyTypographyPresetIfAllowed(pack.typographyPreset, includeFont: false)
                                                onTypographyChanged()
                                            } label: {
                                                Label("设为本书专属主题", systemImage: "book.pages")
                                            }
                                        }

                                        if !pack.isBuiltIn {
                                            Button {
                                                openThemeEditor(pack)
                                            } label: {
                                                Label("编辑此主题", systemImage: "slider.horizontal.3")
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .padding(14)

                    Divider().opacity(0.35).padding(.horizontal, 14)

                    if let bookID {
                        Menu {
                            Button {
                                themeManager.bindTheme(nil, for: bookID)
                                onTypographyChanged()
                            } label: {
                                HStack {
                                    Text(dedicatedReaderPack == nil ? "跟随全局主题" : "跟随阅读主题")
                                    if boundName == nil { Image(systemName: "checkmark") }
                                }
                            }
                            Divider()
                            ForEach(orderedThemePacks) { pack in
                                Button {
                                    themeManager.bindTheme(pack.id, for: bookID)
                                    if pack.readerPaper.linkPaperColors {
                                        settings.followThemePaperColors = true
                                    }
                                    settings.applyTypographyPresetIfAllowed(pack.typographyPreset, includeFont: false)
                                    onTypographyChanged()
                                } label: {
                                    HStack {
                                        Text(pack.name)
                                        if themeManager.boundThemePackID(for: bookID) == pack.id {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            appearanceActionRow(
                                icon: boundName == nil ? "book.pages" : "sparkles",
                                title: "本书专属主题",
                                value: boundName ?? "未单独绑定"
                            )
                        }

                        Divider().opacity(0.35).padding(.horizontal, 14)
                    }

                    Button {
                        if activePack.isBuiltIn {
                            do {
                                let cloned = try themeManager.duplicatePack(
                                    activePack,
                                    name: "\(activePack.name) · 定制",
                                    activateGlobal: false
                                )
                                themeManager.selectReaderPack(cloned.id)
                                openThemeEditor(cloned)
                            } catch {
                                themeSaveError = error.localizedDescription
                            }
                        } else {
                            openThemeEditor(activePack)
                        }
                    } label: {
                        appearanceActionRow(
                            icon: "photo.on.rectangle.angled",
                            title: "编辑壁纸与版式",
                            value: activePack.name
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.985))

                    if let onOpenFreeMarginEditor {
                        let hf = activePack.headerFooter
                        Divider().opacity(0.35).padding(.horizontal, 14)

                        Button {
                            onOpenFreeMarginEditor()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "rectangle.topthird.inset.filled")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("页眉页脚")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                    Text(hf.layoutMode == .freeCanvas
                                         ? "全屏自由排版 · \(hf.freeWidgets.count) 项 · 高 \(Int(hf.headerHeight))/\(Int(hf.footerHeight))pt"
                                         : "全屏自由拖拽摆放 · 首页与正文独立配置")
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkMuted)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 6)
                                Text("去排版 ›")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.primaryButtonFg)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(palette.accent, in: Capsule())
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.985))
                    }
                }
                .studyCard(palette, cornerRadius: 16)

                // Card 2: Paper Color Mode (Follow Theme vs. Custom Colors Only)
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text("纸色配色")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkSecondary)
                            Spacer()
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(settings.effectiveBackgroundColor)
                                    .frame(width: 12, height: 12)
                                    .overlay(Circle().strokeBorder(palette.cardBorder, lineWidth: 0.8))
                                Circle()
                                    .fill(settings.effectiveTextColor)
                                    .frame(width: 12, height: 12)
                                    .overlay(Circle().strokeBorder(palette.cardBorder, lineWidth: 0.8))
                            }
                        }

                        HStack(spacing: 8) {
                            paperColorModeButton(
                                title: "跟随主题",
                                icon: "sparkles",
                                selected: isFollowingThemePaper
                            ) {
                                withAnimation(AppMotion.snappy) {
                                    settings.followThemePaperColors = true
                                    onTypographyChanged()
                                }
                            }

                            paperColorModeButton(
                                title: "自定义配色",
                                icon: "paintpalette",
                                selected: !isFollowingThemePaper
                            ) {
                                withAnimation(AppMotion.snappy) {
                                    if settings.theme != .custom {
                                        settings.customBackgroundHex = UIColor(settings.effectiveBackgroundColor).hexString
                                        settings.customTextHex = UIColor(settings.effectiveTextColor).hexString
                                    }
                                    settings.followThemePaperColors = false
                                    settings.theme = .custom
                                    onTypographyChanged()
                                }
                            }
                        }
                    }
                    .padding(14)

                    if !isFollowingThemePaper {
                        Divider().opacity(0.35).padding(.horizontal, 14)

                        ColorPicker("背景色", selection: customBgColorBinding, supportsOpacity: false)
                            .font(.subheadline)
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 46)

                        Divider().opacity(0.35).padding(.horizontal, 14)

                        ColorPicker("文字色", selection: customTextColorBinding, supportsOpacity: false)
                            .font(.subheadline)
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 46)
                    }
                }
                .studyCard(palette, cornerRadius: 16)
                .animation(AppMotion.snappy, value: isFollowingThemePaper)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
        }
    }

    private func paperColorModeButton(
        title: String,
        icon: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                Text(title)
                    .font(.subheadline.weight(selected ? .semibold : .medium))
            }
            .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
                selected ? palette.primaryButtonBg : palette.cardElevated,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? .clear : palette.cardBorder, lineWidth: 0.85)
            )
        }
        .buttonStyle(.plain)
    }

    /// Applies a reader theme selection immediately without animating heavy repagination,
    /// clearing any per-book override or F14 auto-switch rule that would otherwise shadow the choice.
    private func applyReaderThemeSelection(pack: ThemePack, isDarkMode: Bool) {
        if let bookID, themeManager.boundThemePackID(for: bookID) != nil {
            themeManager.bindTheme(nil, for: bookID)
        }
        themeManager.selectReaderPack(pack.id)
        if pack.readerPaper.linkPaperColors || pack.readerPaper.resolvedPaperHexPair(isDark: isDarkMode) != nil {
            settings.followThemePaperColors = true
        }
        settings.applyTypographyPresetIfAllowed(pack.typographyPreset, includeFont: false)
        onTypographyChanged()
    }

    private func readerThemeMiniCard(
        pack: ThemePack,
        isDark: Bool,
        isSelected: Bool,
        isDedicated: Bool
    ) -> some View {
        let swatch = AppSkinPalette.lightweightSwatchColors(for: pack, isDark: isDark)
        let cardBg = swatch.paperBackground
        let cardFg = swatch.paperInk
        let bgFilename = pack.readerPaper.resolvedBackgroundImageFilename(isDark: isDark)
            ?? (isDark ? pack.chrome.darkBackgroundImageFilename : pack.chrome.backgroundImageFilename)
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        return VStack(spacing: 5) {
            ZStack {
                cardBg
                if let bgFilename, !bgFilename.isEmpty {
                    ThemeAssetThumbnailView(
                        filename: bgFilename,
                        assetStore: themeManager.assetStore,
                        maxPixelSize: 180,
                        contentMode: .fill,
                        placeholderColor: .clear
                    )
                    cardBg.opacity(min(max(pack.readerPaper.backgroundOverlayOpacity, 0.25), 0.72))
                }

                VStack(spacing: 4) {
                    Text("观页")
                        .font(.bookSerif(size: 13.5, weight: .bold))
                        .foregroundStyle(cardFg)
                    HStack(spacing: 4) {
                        Circle()
                            .fill(swatch.accent)
                            .frame(width: 6, height: 6)
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(cardFg.opacity(0.42))
                            .frame(width: 24, height: 2.5)
                    }
                }
            }
            .frame(width: 84, height: 54)
            .clipShape(shape)
            .overlay(alignment: .topTrailing) {
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.primaryButtonFg, palette.accent)
                        .padding(4)
                } else if !pack.isBuiltIn {
                    Text("导入")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(cardFg.opacity(0.85))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(cardBg.opacity(0.82), in: Capsule())
                        .padding(4)
                }
            }
            .overlay {
                shape.strokeBorder(
                    isSelected ? palette.accent : palette.cardBorder,
                    lineWidth: isSelected ? 2.0 : 0.85
                )
            }

            HStack(spacing: 3) {
                Text(pack.name)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? palette.accent : palette.inkPrimary)
                    .lineLimit(1)
                if isDedicated {
                    Circle()
                        .fill(palette.accent)
                        .frame(width: 4, height: 4)
                }
            }
            .frame(width: 84)
        }
        .contentShape(Rectangle())
    }

    private func appearanceActionRow(icon: String, title: String, value: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(palette.accent)
                .frame(width: 22)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
            Spacer(minLength: 8)
            Text(value)
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.inkSecondary)
                .lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.inkMuted)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
        .contentShape(Rectangle())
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
                // Font Selector & 3 Quick Spacing Presets
                VStack(spacing: 10) {
                    Button {
                        fontBackTarget = .fineTypography
                        subpage = .fonts
                    } label: {
                        HStack(spacing: 8) {
                            Text("阅读字体")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            Text(settings.activeFontDisplayName)
                                .font(Font(settings.typographyConfig.resolvedUIFont(size: 14, weight: .medium)))
                                .foregroundStyle(palette.inkSecondary)
                                .lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.inkMuted)
                        }
                        .frame(minHeight: 36)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Divider().opacity(0.35)

                    HStack(spacing: 8) {
                        ForEach(SpacingPreset.allCases) { preset in
                            let selected = (activeSpacingPreset == preset)
                            Button {
                                settings.lineSpacing = preset.lineSpacing
                                settings.paragraphSpacing = preset.paragraphSpacing
                                settings.horizontalMargin = preset.horizontalMargin
                                onTypographyChanged()
                            } label: {
                                HStack(spacing: 6) {
                                    VStack(alignment: .leading, spacing: preset.iconLineGap) {
                                        Capsule().frame(width: 16, height: 1.5)
                                        Capsule().frame(width: 16, height: 1.5)
                                        Capsule().frame(width: 10, height: 1.5)
                                    }
                                    .foregroundStyle(selected ? palette.accent : palette.inkMuted)
                                    Text(preset.rawValue)
                                        .font(.caption.weight(selected ? .semibold : .medium))
                                        .foregroundStyle(selected ? palette.accent : palette.inkPrimary)
                                }
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(
                                    selected ? palette.accent.opacity(0.14) : palette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(selected ? palette.accent : .clear, lineWidth: 1.4)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 16)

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
                                range: 0...100,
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

                if let onOpenFreeMarginEditor {
                    let hf = settings.readerActivePack.headerFooter
                    Button {
                        onOpenFreeMarginEditor()
                    } label: {
                        appearanceActionRow(
                            icon: "hand.draw",
                            title: "页眉页脚自由拖拽排版",
                            value: hf.layoutMode == .freeCanvas
                                ? "自由 · \(hf.freeWidgets.count) 项"
                                : "经典六宫格"
                        )
                    }
                    .buttonStyle(.plain)
                    .studyCard(palette, cornerRadius: 16)
                }

                VStack(spacing: 12) {
                    Toggle("段首缩进两字符", isOn: $settings.firstLineIndentEnabled)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                        .tint(palette.accent)
                        .onChange(of: settings.firstLineIndentEnabled) { _, _ in onTypographyChanged() }

                    Divider().opacity(0.35)

                    Toggle(isOn: $settings.panguSpacingEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("中西文混排微距（盘古之白）")
                                .font(.subheadline)
                                .foregroundStyle(palette.inkPrimary)
                            Text("中文与英文数字间自动加微距，不改变原文定位")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                    .tint(palette.accent)
                    .onChange(of: settings.panguSpacingEnabled) { _, _ in onTypographyChanged() }

                    Divider().opacity(0.35)

                    Toggle(isOn: $settings.punctuationCompressionEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("连续中文标点挤压")
                                .font(.subheadline)
                                .foregroundStyle(palette.inkPrimary)
                            Text("出版级精排，自动收紧「。”」「，“」等连续全角标点空隙")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                    .tint(palette.accent)
                    .onChange(of: settings.punctuationCompressionEnabled) { _, _ in onTypographyChanged() }

                    Divider().opacity(0.35)

                    Toggle(isOn: $settings.landscapeDualColumnEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("横屏双栏摊开排版")
                                .font(.subheadline)
                                .foregroundStyle(palette.inkPrimary)
                            Text("横屏或宽屏设备自动分左右双栏阅读")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                    .tint(palette.accent)
                    .onChange(of: settings.landscapeDualColumnEnabled) { _, _ in onTypographyChanged() }

                    Divider().opacity(0.35)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("宽屏单栏阅读行宽")
                                .font(.subheadline)
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            Text(settings.readerSingleColumnWidthMode.displayName)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(palette.inkMuted)
                        }
                        Picker("宽屏单栏阅读行宽", selection: $settings.readerSingleColumnWidthMode) {
                            ForEach(ReaderSingleColumnWidthMode.allCases) { mode in
                                Text(mode.shortName).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: settings.readerSingleColumnWidthMode) { _, _ in onTypographyChanged() }
                    }

                    Divider().opacity(0.35)

                    Toggle(isOn: $settings.pencilDirectHighlightEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Apple Pencil 直接划线批注")
                                .font(.subheadline)
                                .foregroundStyle(palette.inkPrimary)
                            Text("iPad 上用 Pencil 划过正文直接弹出高亮与笔记，手指仍正常翻页")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                    .tint(palette.accent)

                    Divider().opacity(0.35)

                    Toggle(isOn: $settings.verticalWritingEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("真·古籍竖排模式")
                                .font(.subheadline)
                                .foregroundStyle(palette.inkPrimary)
                            Text("从右向左竖向列排，标点自动竖排化并默认反向翻页")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                    .tint(palette.accent)
                    .onChange(of: settings.verticalWritingEnabled) { _, _ in onTypographyChanged() }

                    if settings.verticalWritingEnabled {
                        Toggle(isOn: $settings.verticalWritingStandardTapDirection) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("竖排保持标准翻页方向")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(palette.inkSecondary)
                                Text("关闭时点左侧翻下一页（贴合古籍翻阅习惯）")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                        }
                        .tint(palette.accent)
                    }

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

    // MARK: - Subpage 4: Page Turn Modes & Auto-Paging

    var pageTurnSubpage: some View {
        @Bindable var settings = settings
        let twoColumns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10)
        ]

        return ScrollView {
            VStack(spacing: 12) {
                PageTurnModePreviewStage(
                    mode: settings.pageTurnMode,
                    palette: palette,
                    paperColor: settings.effectiveBackgroundColor,
                    inkColor: settings.effectiveTextColor,
                    isDark: settings.effectiveIsDark,
                    tuning: settings.pageTurnTuning
                )

                LazyVGrid(columns: twoColumns, spacing: 10) {
                    ForEach(PageTurnMode.allCases) { mode in
                        let selected = (settings.pageTurnMode == mode)
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                settings.pageTurnMode = mode
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: mode.systemIcon)
                                    .font(.system(size: 16, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? palette.accent : palette.inkSecondary)
                                    .frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(mode.displayName)
                                        .font(.subheadline.weight(selected ? .semibold : .medium))
                                        .foregroundStyle(selected ? palette.accent : palette.inkPrimary)
                                        .lineLimit(1)
                                    Text(mode.shortDescription)
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkMuted)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 11)
                            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                            .background(
                                selected ? palette.accent.opacity(0.14) : palette.cardElevated,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(selected ? palette.accent : palette.cardBorder, lineWidth: selected ? 1.5 : 0.8)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
                .studyCard(palette, cornerRadius: 16)

                PageTurnTuningCard(
                    mode: settings.pageTurnMode,
                    palette: palette,
                    settings: settings
                )

                VStack(spacing: 10) {
                    if let onToggleAutoPaging {
                        Button(action: onToggleAutoPaging) {
                            HStack(spacing: 8) {
                                Image(systemName: isAutoPaging ? "pause.circle.fill" : "play.circle.fill")
                                    .font(.system(size: 18))
                                    .foregroundStyle(palette.accent)
                                Text(isAutoPaging ? "停止自动翻页" : "开启自动翻页")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                Spacer()
                                Text(isAutoPaging ? "运行中" : "已关闭")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(isAutoPaging ? palette.accent : palette.inkMuted)
                            }
                            .frame(minHeight: 36)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Divider().opacity(0.35)
                    }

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

    // MARK: - Subpage 5: Preferences, Utilities & Tap Zones

    var ergonomicsSubpage: some View {
        @Bindable var settings = settings
        let activeHighlightCount = highlightRuleStore.enabledRules(forBookTitle: bookTitle).count

        return ScrollView {
            VStack(spacing: 12) {
                if let bookID {
                    ReaderBookProfileOverridesCard(
                        bookID: bookID,
                        palette: palette,
                        onProfileChanged: onTypographyChanged,
                        onPurificationRulesChanged: { onPurificationRulesChanged?() }
                    )
                }

                ReadingFocusTimerSettingsCard(palette: palette)

                ReaderKeyBindingSettingsCard(palette: palette)

                ReaderQuickActionSettingsCard(palette: palette)

                // Utility Actions: Search, Highlight Rules, Offline Cache
                VStack(spacing: 0) {
                    if let onOpenInBookSearch {
                        Button(action: onOpenInBookSearch) {
                            appearanceActionRow(
                                icon: "magnifyingglass",
                                title: "书内全文搜索",
                                value: "定位章节"
                            )
                        }
                        .buttonStyle(.plain)

                        Divider().opacity(0.35).padding(.horizontal, 14)
                    }

                    Button {
                        subpage = .ambientSound
                    } label: {
                        let activePackID = themeManager.effectiveReaderPack(for: settings.effectiveIsDark ? .dark : .light).id
                        let store = AmbientSoundStore.shared
                        let soundName = store.resolvedSound(forThemePackID: activePackID).name
                        appearanceActionRow(
                            icon: store.isEnabled ? "waveform.circle.fill" : "waveform.circle",
                            title: "伴读环境白噪音",
                            value: store.isEnabled ? "\(soundName) · 开" : "已关闭"
                        )
                    }
                    .buttonStyle(.plain)

                    Divider().opacity(0.35).padding(.horizontal, 14)

                    Button {
                        showHighlightRules = true
                    } label: {
                        appearanceActionRow(
                            icon: "highlighter",
                            title: "正文高亮规则",
                            value: activeHighlightCount > 0 ? "\(activeHighlightCount) 条启用" : "未启用"
                        )
                    }
                    .buttonStyle(.plain)

                    Divider().opacity(0.35).padding(.horizontal, 14)

                    Button {
                        showContextualTypesetting = true
                    } label: {
                        let readerPaper = themeManager.effectiveReaderPack(for: settings.effectiveIsDark ? .dark : .light).readerPaper
                        appearanceActionRow(
                            icon: "sparkles.rectangle.stack",
                            title: "语境排版",
                            value: contextualTypesettingStore.statusBadgeText(themePaper: readerPaper)
                        )
                    }
                    .buttonStyle(.plain)

                    if canBatchCache {
                        Divider().opacity(0.35).padding(.horizontal, 14)

                        if isBatchCaching {
                            Button {
                                onCancelBatchCache?()
                            } label: {
                                HStack(spacing: 10) {
                                    ProgressView()
                                        .tint(palette.accent)
                                        .scaleEffect(0.75)
                                        .frame(width: 22)
                                    Text("正在离线缓存（\(batchCacheCompleted)/\(batchCacheTotal)）")
                                        .font(.subheadline)
                                        .foregroundStyle(palette.accent)
                                    Spacer()
                                    Text("停止")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.accent)
                                }
                                .padding(.horizontal, 14)
                                .frame(minHeight: 46)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        } else {
                            Menu {
                                Button("加入队列：后 50 章") { onBatchCache?(50) }
                                Button("加入队列：后 100 章") { onBatchCache?(100) }
                                Button("加入队列：全本剩余章节") { onBatchCache?(nil) }
                                Divider()
                                Button("查看离线下载中心") { showOfflineDownloads = true }
                            } label: {
                                appearanceActionRow(
                                    icon: "arrow.down.circle",
                                    title: "离线下载后续章节",
                                    value: "选择范围"
                                )
                            }
                        }
                    }
                }
                .studyCard(palette, cornerRadius: 16)

                VStack(spacing: 10) {
                    if let onOpenFreeMarginEditor {
                        let hf = settings.readerActivePack.headerFooter
                        Button {
                            onOpenFreeMarginEditor()
                        } label: {
                            HStack {
                                Label("页眉页脚自由拖拽排版", systemImage: "hand.draw")
                                    .font(.subheadline)
                                    .foregroundStyle(palette.inkPrimary)
                                Spacer()
                                Text(hf.layoutMode == .freeCanvas ? "自由 · \(hf.freeWidgets.count) 项" : "去排版")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(palette.accent)
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.inkMuted)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider().opacity(0.35)
                    }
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
                    Toggle("上滑手势退出阅读", isOn: $settings.swipeUpToExitEnabled)
                    Divider().opacity(0.35)
                    Toggle("阅读时保持屏幕常亮", isOn: $settings.keepScreenAwake)
                }
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
                .tint(palette.accent)
                .padding(14)
                .studyCard(palette, cornerRadius: 16)

                tapZoneEditor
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

/// Global page-turn feel & animation tuning card shared across all books.
private struct PageTurnTuningCard: View {
    let mode: PageTurnMode
    let palette: AppSkinPalette
    @Bindable var settings: ReaderSettingsStore

    private enum FeelPreset: String, CaseIterable, Identifiable {
        case snappy = "极速"
        case balanced = "平衡"
        case gentle = "舒缓"

        var id: String { rawValue }
        var tuning: PageTurnTuning {
            switch self {
            case .snappy: return .snappy
            case .balanced: return .balanced
            case .gentle: return .gentle
            }
        }
    }

    var body: some View {
        let tuning = settings.pageTurnTuning
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("翻页手感与动效")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer(minLength: 4)
                if mode.supportsCustomTurnTuning {
                    HStack(spacing: 6) {
                        ForEach(FeelPreset.allCases) { preset in
                            let isActive = matches(tuning, preset.tuning)
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    settings.pageTurnTuning = preset.tuning
                                }
                            } label: {
                                Text(preset.rawValue)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(isActive ? palette.accent : palette.inkSecondary)
                                    .padding(.horizontal, 10)
                                    .frame(minHeight: 28)
                                    .background(
                                        isActive ? palette.accent.opacity(0.16) : palette.cardElevated,
                                        in: Capsule()
                                    )
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(isActive ? palette.accent : palette.cardBorder, lineWidth: isActive ? 1.1 : 0.7)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if mode.supportsCustomTurnTuning {
                let speedActive = (mode != .none)
                let durationMs = Int(round(tuning.effectiveDuration(for: mode) * 1000))
                let speedText = speedActive
                    ? String(format: "%.1fx · %dms", tuning.clampedSpeed, durationMs)
                    : "0ms 瞬切"

                tuningSlider(
                    title: "翻页速度",
                    valueText: speedText,
                    footnote: speedActive ? "数值越大翻页越快，全局共用" : "无动画模式始终零延迟切换",
                    disabled: !speedActive
                ) {
                    Slider(
                        value: $settings.pageTurnSpeedScale,
                        in: PageTurnTuning.speedRange,
                        step: 0.1
                    )
                    .tint(palette.accent)
                    .disabled(!speedActive)
                }

                Divider().opacity(0.35)

                let respPercent = Int(round(tuning.clampedResponsiveness * 100))
                tuningSlider(
                    title: "触控响应",
                    valueText: "\(tuning.responsivenessLabel) · \(respPercent)%",
                    footnote: "右调轻划即翻更跟手，左调抬高门槛防误触",
                    disabled: false
                ) {
                    Slider(
                        value: $settings.pageTurnResponsiveness,
                        in: PageTurnTuning.responsivenessRange,
                        step: 0.05
                    )
                    .tint(palette.accent)
                }

                Divider().opacity(0.35)

                let intensityActive = mode.supportsAnimationIntensity
                let intensityPercent = Int(round(tuning.clampedIntensity * 100))
                tuningSlider(
                    title: "动画强度",
                    valueText: intensityActive ? "\(intensityPercent)%" : "当前模式无",
                    footnote: intensityActive
                        ? "调节阴影、卷折、景深、3D 透视与水墨晕染幅度"
                        : "「\(mode.displayName)」不含阴影或水墨等视觉强度项",
                    disabled: !intensityActive
                ) {
                    Slider(
                        value: $settings.pageTurnAnimationIntensity,
                        in: PageTurnTuning.intensityRange,
                        step: 0.1
                    )
                    .tint(palette.accent)
                    .disabled(!intensityActive)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("「\(mode.displayName)」为系统原生翻页，速度与动效幅度由 iOS 控制；切换「柔滑仿真」或其它自研模式即可自定义全部手感。")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if mode == .curl {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                settings.pageTurnMode = .customCurl
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: PageTurnMode.customCurl.systemIcon)
                                    .font(.caption.weight(.semibold))
                                Text("切换至「柔滑仿真」以启用自定义")
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .background(palette.accent.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private func matches(_ lhs: PageTurnTuning, _ rhs: PageTurnTuning) -> Bool {
        abs(lhs.clampedSpeed - rhs.clampedSpeed) < 0.02
            && abs(lhs.clampedResponsiveness - rhs.clampedResponsiveness) < 0.02
            && abs(lhs.clampedIntensity - rhs.clampedIntensity) < 0.02
    }

    private func tuningSlider<Control: View>(
        title: String,
        valueText: String,
        footnote: String,
        disabled: Bool,
        @ViewBuilder control: () -> Control
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(disabled ? palette.inkMuted : palette.inkPrimary)
                Spacer()
                Text(valueText)
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(disabled ? palette.inkMuted : palette.inkSecondary)
            }
            control()
                .opacity(disabled ? 0.45 : 1.0)
            Text(footnote)
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
        }
    }
}
