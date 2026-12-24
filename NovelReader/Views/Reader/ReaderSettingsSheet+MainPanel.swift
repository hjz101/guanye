import SwiftUI

extension ReaderSettingsSheet {
    // MARK: - Plan 3: Bento Liquid Glass Dashboard (Zero Clutter)

    var mainPanel: some View {
        let twoColumns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10)
        ]

        return ScrollView(showsIndicators: false) {
            VStack(spacing: 10) {
                if let bookID {
                    ReaderBookProfileScopeStrip(
                        bookID: bookID,
                        palette: palette,
                        onProfileChanged: onTypographyChanged
                    )
                }

                if !showHeaderPreview {
                    brightnessStrip
                }

                LazyVGrid(columns: twoColumns, spacing: 10) {
                    typographyBentoTile
                    appearanceBentoTile
                    pageTurnBentoTile
                    preferencesBentoTile
                    eyeCareBentoTile
                    contextualTypesettingBentoTile
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, showHeaderPreview ? 6 : 20)
            .padding(.bottom, 16)
        }
    }

    // MARK: - Brightness Strip

    private var brightnessStrip: some View {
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
        .padding(.horizontal, 14)
        .frame(height: 44)
        .liquidGlassSurface(palette, in: Capsule())
    }

    // MARK: - Tile 1: Typography & Font Size

    private var typographyBentoTile: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                subpage = .fineTypography
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    bentoTileHeader("字体与排版")
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text("Aa")
                            .font(Font(settings.typographyConfig.resolvedUIFont(size: 24, weight: .semibold)))
                            .foregroundStyle(palette.inkPrimary)
                        Text("\(Int(settings.fontSize))")
                            .font(.system(size: 24, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(palette.inkPrimary)
                            .contentTransition(.numericText())
                        Text("pt")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Button {
                    fontBackTarget = .main
                    subpage = .fonts
                } label: {
                    Text(settings.activeFontDisplayName)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                HStack(spacing: 0) {
                    Button {
                        let next = max(14, settings.fontSize - 1)
                        guard next != settings.fontSize else { return }
                        withAnimation(AppMotion.snappy) {
                            settings.fontSize = next
                        }
                        onTypographyChanged()
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(settings.fontSize <= 14 ? palette.inkMuted : palette.inkPrimary)
                            .frame(width: 30, height: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(settings.fontSize <= 14)
                    .accessibilityLabel("减小字号")

                    Divider()
                        .frame(height: 14)
                        .opacity(0.3)

                    Button {
                        let next = min(32, settings.fontSize + 1)
                        guard next != settings.fontSize else { return }
                        withAnimation(AppMotion.snappy) {
                            settings.fontSize = next
                        }
                        onTypographyChanged()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(settings.fontSize >= 32 ? palette.inkMuted : palette.inkPrimary)
                            .frame(width: 30, height: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(settings.fontSize >= 32)
                    .accessibilityLabel("增大字号")
                }
                .liquidGlassSurface(palette, in: Capsule(), interactive: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 126, alignment: .topLeading)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // MARK: - Tile 2: Paper Color & Theme

    private var appearanceBentoTile: some View {
        let quickThemes: [ReaderTheme] = [.paper, .green, .dark, .oledBlack]
        let activePack = themeManager.effectiveReaderPack(for: settings.effectiveIsDark ? .dark : .light)
        let boundName = bookID.flatMap { themeManager.boundThemePackName(for: $0) }
        let themeSummary: String = {
            if let boundName { return "本书 · \(boundName)" }
            if settings.isUsingThemeLinkedPaperColors { return activePack.name }
            if settings.theme == .custom { return "自定义配色" }
            return "\(settings.theme.displayName) · \(activePack.name)"
        }()

        return VStack(alignment: .leading, spacing: 10) {
            Button {
                subpage = .appearance
            } label: {
                bentoTileHeader("纸色与主题")
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                ForEach(quickThemes) { theme in
                    let isSelected = !settings.isUsingThemeLinkedPaperColors && settings.theme == theme
                    Button {
                        withAnimation(AppMotion.gentle) {
                            settings.followThemePaperColors = false
                            settings.theme = theme
                        }
                        onTypographyChanged()
                    } label: {
                        Circle()
                            .fill(theme.backgroundColor)
                            .frame(width: 28, height: 28)
                            .overlay {
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(theme.textColor)
                                }
                            }
                            .overlay(
                                Circle()
                                    .strokeBorder(
                                        isSelected ? palette.accent : palette.cardBorder,
                                        lineWidth: isSelected ? 2 : 1
                                    )
                            )
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("切换\(theme.displayName)纸色")
                }
            }

            Spacer(minLength: 0)

            Button {
                subpage = .appearance
            } label: {
                HStack(spacing: 4) {
                    Text(themeSummary)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(palette.inkMuted)
                }
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 126, alignment: .topLeading)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // MARK: - Tile 3: Page Turn Mode

    private var pageTurnBentoTile: some View {
        Button {
            subpage = .pageTurn
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                bentoTileHeader("翻页方式")

                Image(systemName: settings.pageTurnMode.systemIcon)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(palette.accent)
                    .padding(.top, 2)

                Spacer(minLength: 0)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(settings.pageTurnMode.displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)
                        if isAutoPaging {
                            Text("自动中")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(palette.accent.opacity(0.14), in: Capsule())
                        }
                    }
                    Text("支持 \(PageTurnMode.allCases.count) 种翻页模式")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tile 4: Reading Preferences & Utilities

    private var preferencesBentoTile: some View {
        let activeHighlightCount = highlightRuleStore.enabledRules(forBookTitle: bookTitle).count

        return Button {
            subpage = .ergonomics
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                bentoTileHeader("阅读偏好")

                HStack(spacing: 6) {
                    if isBatchCaching {
                        bentoStatusChip("缓存 \(batchCacheCompleted)/\(batchCacheTotal)", highlighted: true)
                    } else {
                        bentoStatusChip(
                            settings.showInlineComments ? "段评开" : "段评关",
                            highlighted: settings.showInlineComments
                        )
                        bentoStatusChip(
                            settings.keepScreenAwake ? "常亮开" : "常亮关",
                            highlighted: settings.keepScreenAwake
                        )
                    }
                }
                .padding(.top, 2)

                Spacer(minLength: 0)

                VStack(alignment: .leading, spacing: 2) {
                    Text(canBatchCache ? "缓存 · 热区 · 高亮" : "热区 · 手感 · 高亮")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    Text(activeHighlightCount > 0 ? "已启用 \(activeHighlightCount) 条正文高亮" : "九宫格热区与辅助开关")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tile 5: Eye Care & E-Ink

    private var eyeCareBentoTile: some View {
        let eInkActive = eyeCare.isEnabled && eyeCare.eInkEnabled

        return VStack(alignment: .leading, spacing: 8) {
            Button {
                subpage = .eyeCare
            } label: {
                bentoTileHeader("护眼模式")
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        eyeCare.isEnabled.toggle()
                        if !eyeCare.isEnabled && eyeCare.eInkEnabled {
                            onTypographyChanged()
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: eyeCare.isEnabled ? "eye.fill" : "eye")
                            .font(.system(size: 10, weight: .semibold))
                        Text("护眼")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(eyeCare.isEnabled ? palette.primaryButtonFg : palette.inkSecondary)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 26)
                    .background(
                        eyeCare.isEnabled ? palette.accent : palette.cardElevated,
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("快捷切换护眼模式")

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        eyeCare.eInkEnabled.toggle()
                        onTypographyChanged()
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "book.pages.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("墨水屏")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(eInkActive ? palette.primaryButtonFg : palette.inkSecondary)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 26)
                    .background(
                        eInkActive ? palette.accent : palette.cardElevated,
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("快捷切换墨水屏模式")
            }
            .padding(.top, 1)

            Spacer(minLength: 0)

            Button {
                subpage = .eyeCare
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(eyeCare.isEnabled ? "\(eyeCare.resolvedKelvin)K · \(eyeCare.temperatureToneLabel)" : "色温 · 墨水屏")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    Text(eyeCare.isEnabled ? (eInkActive ? "墨水屏高对比已开启" : "护眼色温滤镜已开启") : "点击调节色温与滤镜")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // MARK: - Tile 6: Contextual Typesetting

    private var contextualTypesettingBentoTile: some View {
        let readerPaper = themeManager.effectiveReaderPack(for: settings.effectiveIsDark ? .dark : .light).readerPaper
        let dialogueStyle = contextualTypesettingStore.resolvedDialogueStyle(themePaper: readerPaper)
        let fx = contextualTypesettingStore.resolvedImmersiveEffects(themePaper: readerPaper)
        let bubbleOn = dialogueStyle == .liquidGlassBubbles
        let fxCount = [
            fx.thoughtBubblesEnabled,
            fx.systemAndLetterCardsEnabled,
            fx.poetryCardsEnabled,
            fx.sceneTransitionDividersEnabled,
            fx.hotParagraphGlowBarEnabled
        ].filter { $0 }.count
        let totalActive = contextualTypesettingStore.enabledFeatureCount(themePaper: readerPaper)

        return Button {
            showContextualTypesetting = true
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                bentoTileHeader("语境排版")

                HStack(spacing: 6) {
                    bentoStatusChip(bubbleOn ? "气泡开" : "气泡关", highlighted: bubbleOn)
                    bentoStatusChip(fxCount > 0 ? "卡片 \(fxCount)项" : "卡片关", highlighted: fxCount > 0)
                }
                .padding(.top, 2)

                Spacer(minLength: 0)

                VStack(alignment: .leading, spacing: 2) {
                    Text("对话 · 独白 · 诗笺")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    Text(totalActive > 0 ? "\(contextualTypesettingStore.statusBadgeText(themePaper: readerPaper)) · 液态玻璃" : "气泡、信笺与场景分隔")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Shared Bento Helpers

    private func bentoTileHeader(_ title: String) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(palette.inkMuted)
        }
    }

    private func bentoStatusChip(_ text: String, highlighted: Bool) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(highlighted ? palette.accent : palette.inkSecondary)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                highlighted ? palette.accent.opacity(0.14) : palette.cardElevated,
                in: Capsule()
            )
    }

    // MARK: - Standalone Preview Card (used when opened from SettingsView)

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
        .padding(.leading, min(settings.leftMargin, 24))
        .padding(.trailing, min(settings.rightMargin, 24))
        .padding(.vertical, 12)
        .background(settings.effectiveBackgroundColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
        )
    }
}
