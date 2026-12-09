import SwiftUI

extension ReaderSettingsSheet {
    // MARK: - Row 1~4 Main Compact Panel (Zero Scrolling)

    var mainPanel: some View {
        VStack(spacing: 11) {
            if !showHeaderPreview {
                // Row 0: Compact Screen Brightness Strip
                HStack(spacing: 10) {
                    Image(systemName: "sun.min")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.inkMuted)
                    Slider(
                        value: Binding(
                            get: { screenBrightness },
                            set: { val in
                                screenBrightness = val
                                activeScreen?.brightness = CGFloat(val)
                            }
                        ),
                        in: 0.02...1.0
                    )
                    .tint(palette.accent)
                    Image(systemName: "sun.max.fill")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("\(Int(screenBrightness * 100))%")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(palette.inkMuted)
                        .frame(width: 34, alignment: .trailing)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .studyCard(palette, cornerRadius: 14)
            }

            // Row 1: Font Size Stepper + Font Selector Entry
            HStack(spacing: 10) {
                HStack(spacing: 0) {
                    Button {
                        if settings.fontSize > 14 {
                            settings.fontSize = max(14, settings.fontSize - 1)
                            onTypographyChanged()
                        }
                    } label: {
                        Text("A-")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(settings.fontSize <= 14 ? palette.inkMuted : palette.inkPrimary)
                            .frame(width: 56, height: 38)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(settings.fontSize <= 14)
                    .accessibilityLabel("减小字号")

                    Spacer(minLength: 4)

                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(Int(settings.fontSize))")
                            .font(.body.monospacedDigit().weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("pt")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }

                    Spacer(minLength: 4)

                    Button {
                        if settings.fontSize < 32 {
                            settings.fontSize = min(32, settings.fontSize + 1)
                            onTypographyChanged()
                        }
                    } label: {
                        Text("A+")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(settings.fontSize >= 32 ? palette.inkMuted : palette.inkPrimary)
                            .frame(width: 56, height: 38)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(settings.fontSize >= 32)
                    .accessibilityLabel("增大字号")
                }
                .padding(4)
                .studyCard(palette, cornerRadius: 16)

                Button {
                    subpage = .fonts
                } label: {
                    HStack(spacing: 5) {
                        Text(settings.activeFontDisplayName)
                            .font(Font(settings.typographyConfig.resolvedUIFont(size: 15, weight: .medium)))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .studyCard(palette, cornerRadius: 16)
                }
                .buttonStyle(.plain)
            }

            // Row 2: Paper Theme Cards with Live "Aa" Preview + Theme-Linked Option + Custom Color Entry
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 9) {
                    let activePack = themeManager.effectiveReaderPack(for: settings.effectiveIsDark ? .dark : .light)
                    if let linkedHex = activePack.readerPaper.resolvedPaperHexPair(isDark: settings.effectiveIsDark),
                       let linkedBg = UIColor(hexString: linkedHex.backgroundHex),
                       let linkedText = UIColor(hexString: linkedHex.textHex) {
                        let isLinkedSelected = settings.isUsingThemeLinkedPaperColors
                        Button {
                            settings.followThemePaperColors = true
                            onTypographyChanged()
                        } label: {
                            VStack(spacing: 2) {
                                Text("Aa")
                                    .font(.bookSerif(size: 15, weight: .bold))
                                    .foregroundStyle(Color(uiColor: linkedText))
                                Text("跟随主题")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Color(uiColor: linkedText).opacity(0.86))
                            }
                            .frame(width: 62, height: 52)
                            .background(Color(uiColor: linkedBg), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(
                                        isLinkedSelected ? palette.accent : palette.cardBorder,
                                        lineWidth: isLinkedSelected ? 2.2 : 0.9
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    ForEach(ReaderTheme.presetCases) { theme in
                        let isSelected = (!settings.isUsingThemeLinkedPaperColors && settings.theme == theme)
                        Button {
                            settings.followThemePaperColors = false
                            settings.theme = theme
                            onTypographyChanged()
                        } label: {
                            VStack(spacing: 2) {
                                Text("Aa")
                                    .font(.bookSerif(size: 15, weight: .bold))
                                    .foregroundStyle(theme.textColor)
                                Text(theme.displayName)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(theme.textColor.opacity(0.82))
                            }
                            .frame(width: 58, height: 52)
                            .background(theme.backgroundColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(
                                        isSelected ? palette.accent : palette.cardBorder,
                                        lineWidth: isSelected ? 2.2 : 0.9
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    // Custom Color Card
                    let isCustom = (!settings.isUsingThemeLinkedPaperColors && settings.theme == .custom)
                    Button {
                        settings.followThemePaperColors = false
                        subpage = .customColor
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: "eyedropper")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(isCustom ? settings.effectiveTextColor : palette.accent)
                            Text("自定义")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(isCustom ? settings.effectiveTextColor.opacity(0.85) : palette.inkSecondary)
                        }
                        .frame(width: 58, height: 52)
                        .background(
                            (isCustom ? settings.effectiveBackgroundColor : palette.cardElevated),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(
                                    isCustom ? palette.accent : palette.cardBorder,
                                    lineWidth: isCustom ? 2.2 : 0.9
                                )
                        )
                    }
                    .buttonStyle(.plain)

                    // Independent Reader Theme selector (decoupled from Global App Theme)
                    let dedicatedReaderPack = themeManager.readerPack
                    Menu {
                        Button {
                            themeManager.selectReaderPack(nil)
                            onTypographyChanged()
                        } label: {
                            HStack {
                                Text("跟随全局主题")
                                if dedicatedReaderPack == nil {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                        Divider()
                        ForEach(themeManager.allPacks) { pack in
                            Button {
                                themeManager.selectReaderPack(pack.id)
                                if pack.readerPaper.linkPaperColors {
                                    settings.followThemePaperColors = true
                                }
                                if let preset = pack.typographyPreset {
                                    settings.applyTypographyPreset(preset)
                                }
                                onTypographyChanged()
                            } label: {
                                HStack {
                                    Text(pack.name)
                                    if dedicatedReaderPack?.id == pack.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: dedicatedReaderPack == nil ? "paintpalette" : "paintpalette.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(dedicatedReaderPack == nil ? palette.inkSecondary : palette.accent)
                            Text(dedicatedReaderPack == nil ? "阅读主题" : "独立主题")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(dedicatedReaderPack == nil ? palette.inkSecondary : palette.accent)
                        }
                        .frame(width: 62, height: 52)
                        .background(
                            dedicatedReaderPack == nil ? palette.cardElevated : palette.accent.opacity(0.14),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(dedicatedReaderPack == nil ? palette.cardBorder : palette.accent, lineWidth: dedicatedReaderPack == nil ? 0.9 : 1.5)
                        )
                    }

                    // Per-Book Theme Binding shortcut (only shown when opened inside a book)
                    if let bookID {
                        let boundName = themeManager.boundThemePackName(for: bookID)
                        Menu {
                            Button {
                                themeManager.bindTheme(nil, for: bookID)
                                onTypographyChanged()
                            } label: {
                                HStack {
                                    Text(dedicatedReaderPack == nil ? "跟随全局主题" : "跟随阅读主题")
                                    if boundName == nil {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                            Divider()
                            ForEach(themeManager.allPacks) { pack in
                                Button {
                                    themeManager.bindTheme(pack.id, for: bookID)
                                    if pack.readerPaper.linkPaperColors {
                                        settings.followThemePaperColors = true
                                    }
                                    if let preset = pack.typographyPreset {
                                        settings.applyTypographyPreset(preset)
                                    }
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
                            VStack(spacing: 2) {
                                Image(systemName: boundName == nil ? "book.pages" : "sparkles")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(boundName == nil ? palette.inkSecondary : palette.accent)
                                Text(boundName == nil ? "本书主题" : "已绑专属")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(boundName == nil ? palette.inkSecondary : palette.accent)
                            }
                            .frame(width: 62, height: 52)
                            .background(
                                boundName == nil ? palette.cardElevated : palette.accent.opacity(0.14),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(boundName == nil ? palette.cardBorder : palette.accent, lineWidth: boundName == nil ? 0.9 : 1.5)
                            )
                        }
                    }

                    // Direct shortcut to Highlight Rules (关键词/人名/对话/正则自动高亮)
                    Button {
                        showHighlightRules = true
                    } label: {
                        let activeCount = highlightRuleStore.enabledRules(forBookTitle: bookTitle).count
                        VStack(spacing: 2) {
                            Image(systemName: "highlighter")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(activeCount > 0 ? palette.accent : palette.inkSecondary)
                            Text(activeCount > 0 ? "高亮(\(activeCount))" : "高亮规则")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(activeCount > 0 ? palette.accent : palette.inkSecondary)
                        }
                        .frame(width: 62, height: 52)
                        .background(
                            activeCount > 0 ? palette.accent.opacity(0.14) : palette.cardElevated,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(activeCount > 0 ? palette.accent : palette.cardBorder, lineWidth: activeCount > 0 ? 1.5 : 0.9)
                        )
                    }
                    .buttonStyle(.plain)

                    // Direct shortcut to customize reader wallpaper, chapter title, bubbles & header/footer
                    Button {
                        let current = themeManager.effectivePack(for: settings.effectiveIsDark ? .dark : .light)
                        if current.isBuiltIn {
                            do {
                                let cloned = try themeManager.duplicatePack(current, name: "\(current.name) · 定制")
                                settings.appSkin = cloned.baseSkin
                                openThemeEditor(cloned)
                            } catch { themeSaveError = error.localizedDescription }
                        } else {
                            openThemeEditor(current)
                        }
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(palette.accent)
                            Text("壁纸/主题")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(palette.inkSecondary)
                        }
                        .frame(width: 62, height: 52)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(palette.cardBorder, lineWidth: 0.9)
                        )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 2)
            }

            // Row 3: 3 Spacing Presets + Fine Tune
            HStack(spacing: 8) {
                ForEach(SpacingPreset.allCases) { preset in
                    let selected = (activeSpacingPreset == preset)
                    Button {
                        settings.lineSpacing = preset.lineSpacing
                        settings.paragraphSpacing = preset.paragraphSpacing
                        settings.horizontalMargin = preset.horizontalMargin
                        onTypographyChanged()
                    } label: {
                        VStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: preset.iconLineGap) {
                                Capsule().frame(width: 22, height: 1.6)
                                Capsule().frame(width: 22, height: 1.6)
                                Capsule().frame(width: 14, height: 1.6)
                            }
                            .frame(height: 18, alignment: .center)
                            .foregroundStyle(selected ? palette.accent : palette.inkSecondary)

                            Text(preset.rawValue)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? palette.accent : palette.inkPrimary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            selected ? palette.accent.opacity(0.12) : palette.cardSurface,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(
                                    selected ? palette.accent : palette.cardBorder,
                                    lineWidth: selected ? 1.4 : palette.cardBorderWidth
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }

                let isCustomSpacing = (activeSpacingPreset == nil)
                Button {
                    subpage = .fineTypography
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 14, weight: .medium))
                            .frame(height: 18)
                            .foregroundStyle(isCustomSpacing ? palette.accent : palette.inkSecondary)

                        HStack(spacing: 2) {
                            Text("精调")
                                .font(.caption.weight(isCustomSpacing ? .semibold : .regular))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(isCustomSpacing ? palette.accent : palette.inkPrimary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        isCustomSpacing ? palette.accent.opacity(0.12) : palette.cardSurface,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(
                                isCustomSpacing ? palette.accent : palette.cardBorder,
                                lineWidth: isCustomSpacing ? 1.4 : palette.cardBorderWidth
                            )
                    )
                }
                .buttonStyle(.plain)
            }

            // Row 4: Page Turn Mode Carousel (13 modes) + More Ergonomics Bar
            VStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("翻页方式")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text(settings.pageTurnMode.shortDescription)
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 2)

                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(PageTurnMode.allCases) { mode in
                                    let selected = (settings.pageTurnMode == mode)
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.16)) {
                                            settings.pageTurnMode = mode
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: mode.systemIcon)
                                                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                            Text(mode.displayName)
                                                .font(.caption.weight(selected ? .semibold : .regular))
                                                .lineLimit(1)
                                        }
                                        .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkSecondary)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 7.5)
                                        .background(
                                            selected ? palette.primaryButtonBg : palette.cardSurface,
                                            in: Capsule()
                                        )
                                        .overlay(
                                            Capsule().strokeBorder(
                                                selected ? .clear : palette.cardBorder,
                                                lineWidth: 0.7
                                            )
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .id(mode)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .onAppear {
                            proxy.scrollTo(settings.pageTurnMode, anchor: .center)
                        }
                        .onChange(of: settings.pageTurnMode) { _, newMode in
                            withAnimation(.easeInOut(duration: 0.2)) {
                                proxy.scrollTo(newMode, anchor: .center)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                if onOpenInBookSearch != nil || onToggleAutoPaging != nil || canBatchCache {
                    HStack(spacing: 8) {
                        if let onOpenInBookSearch {
                            Button(action: onOpenInBookSearch) {
                                HStack(spacing: 4) {
                                    Image(systemName: "magnifyingglass")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                    Text(canBatchCache ? "搜索" : "书内搜索")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(palette.inkPrimary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .studyCard(palette, cornerRadius: 14)
                            }
                            .buttonStyle(.plain)
                        }

                        if let onToggleAutoPaging {
                            Button(action: onToggleAutoPaging) {
                                HStack(spacing: 4) {
                                    Image(systemName: isAutoPaging ? "pause.circle.fill" : "play.circle")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(isAutoPaging ? palette.accent : palette.inkPrimary)
                                    Text(isAutoPaging ? "停止" : (canBatchCache ? "自动" : "自动翻页"))
                                        .font(.caption.weight(isAutoPaging ? .semibold : .medium))
                                        .foregroundStyle(isAutoPaging ? palette.accent : palette.inkPrimary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(
                                    isAutoPaging ? palette.accent.opacity(0.12) : palette.cardSurface,
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(
                                            isAutoPaging ? palette.accent : palette.cardBorder,
                                            lineWidth: isAutoPaging ? 1.4 : palette.cardBorderWidth
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        if canBatchCache {
                            if isBatchCaching {
                                Button {
                                    onCancelBatchCache?()
                                } label: {
                                    HStack(spacing: 4) {
                                        ProgressView()
                                            .tint(palette.accent)
                                            .scaleEffect(0.65)
                                        Text("\(batchCacheCompleted)/\(batchCacheTotal)")
                                            .font(.caption2.monospacedDigit().weight(.semibold))
                                            .foregroundStyle(palette.accent)
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(
                                        palette.accent.opacity(0.12),
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(palette.accent, lineWidth: 1.4)
                                    )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("停止离线下载")
                            } else {
                                Menu {
                                    Button("加入队列：后 50 章") { onBatchCache?(50) }
                                    Button("加入队列：后 100 章") { onBatchCache?(100) }
                                    Button("加入队列：全本剩余章节") { onBatchCache?(nil) }
                                    NavigationLink("查看离线下载中心") { OfflineDownloadCenterView() }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "arrow.down.circle")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(palette.inkPrimary)
                                        Text("下载")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(palette.inkPrimary)
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .studyCard(palette, cornerRadius: 14)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Button {
                            subpage = .ergonomics
                        } label: {
                            HStack(spacing: 3) {
                                Text(canBatchCache ? "更多" : "更多设置")
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(palette.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .studyCard(palette, cornerRadius: 14)
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Button {
                        subpage = .ergonomics
                    } label: {
                        HStack {
                            Text("段评显示 · 音量键 · 亮度手势 · 常亮")
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                                .lineLimit(1)
                            Spacer()
                            HStack(spacing: 3) {
                                Text("更多")
                                    .font(.caption.weight(.semibold))
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(palette.accent)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .studyCard(palette, cornerRadius: 14)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, showHeaderPreview ? 6 : 20)
        .padding(.bottom, 16)
    }

    var compactHeaderPreviewCard: some View {
        let cfg = settings.typographyConfig
        let previewFont = Font(cfg.resolvedUIFont(size: min(cfg.fontSize, 20)))
        let indent = settings.firstLineIndentEnabled ? "　　" : ""

        return VStack(alignment: .leading, spacing: min(settings.paragraphSpacing * 0.45, 10)) {
            Text("\(indent)立秋后的长安城，暮色比往日来得更早些。")
                .font(previewFont)
                .lineSpacing(min(settings.lineSpacing * 0.65, 12))
                .foregroundStyle(settings.effectiveTextColor)
            Text("\(indent)檐下烛光轻晃，翻开书页即是另一个世界。")
                .font(previewFont)
                .lineSpacing(min(settings.lineSpacing * 0.65, 12))
                .foregroundStyle(settings.effectiveTextColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, min(settings.horizontalMargin, 24))
        .padding(.vertical, 12)
        .background(settings.effectiveBackgroundColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
        )
    }
}
