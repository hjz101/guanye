import PhotosUI
import SwiftUI

extension ThemeEditorView {

    // MARK: - Section 1: Global Chrome & Background

    var chromeControls: some View {
        let lightBase = AppSkinPalette.palette(for: session.draft.baseSkin, colorScheme: .light)
        let darkBase = AppSkinPalette.palette(for: session.draft.baseSkin, colorScheme: .dark)
        let pickerPalette = editorChromePalette

        return VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text("基础信息与基底皮肤")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkMuted)

                TextField("主题名称", text: $session.draft.name)
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(editorChromePalette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                TextField("主题简介（可选）", text: $session.draft.tagline)
                    .font(.caption)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(editorChromePalette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Picker("基底风格", selection: $session.draft.baseSkin) {
                    ForEach(AppSkinKind.allCases) { skin in
                        Text(skin.displayName).tag(skin)
                    }
                }
                .pickerStyle(.segmented)
            }
            .padding(14)
            .studyCard(editorChromePalette)

            // Curated Study Color Palettes
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("书房精选色板（一键配齐日/夜）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkMuted)
                    Spacer()
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(CuratedThemePalette.presets) { preset in
                            let isMatched = (session.draft.chrome.accentHex == preset.lightAccentHex && session.draft.chrome.canvasTintHex == preset.lightCanvasHex)
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    preset.apply(to: &session.draft, includeReaderPaper: true)
                                    session.draft.readerPaper.linkPaperColors = true
                                }
                                feedbackNotice = "已套用「\(preset.name)」日/夜双态配色及联动纸色"
                            } label: {
                                VStack(spacing: 5) {
                                    HStack(spacing: 0) {
                                        Color(uiColor: UIColor(hexString: preset.lightAccentHex) ?? UIColor(editorChromePalette.accent))
                                        Color(uiColor: UIColor(hexString: preset.lightCanvasHex) ?? UIColor(editorChromePalette.canvasTop))
                                        Color(uiColor: UIColor(hexString: preset.darkCanvasHex) ?? UIColor(editorChromePalette.canvasTop))
                                    }
                                    .frame(width: 54, height: 22)
                                    .clipShape(Capsule())
                                    .overlay(Capsule().strokeBorder(editorChromePalette.cardBorder, lineWidth: 0.6))

                                    Text(preset.name)
                                        .font(.system(size: 10.5, weight: isMatched ? .semibold : .regular))
                                        .foregroundStyle(isMatched ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 7)
                                .background(
                                    isMatched ? editorChromePalette.accent.opacity(0.10) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(isMatched ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .padding(14)
            .studyCard(editorChromePalette)

            // Dual-mode Light & Dark Colors
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("浅色模式配色")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkMuted)
                    Spacer()
                }
                optionalColorPickerRow(
                    title: "浅色强调色",
                    hex: $session.draft.chrome.accentHex,
                    fallbackColor: lightBase.accent
                )
                Divider().opacity(0.35)
                optionalColorPickerRow(
                    title: "浅色画布底色",
                    hex: $session.draft.chrome.canvasTintHex,
                    fallbackColor: lightBase.canvasTop
                )

                Divider().opacity(0.45)

                HStack {
                    Text("深色模式配色（留空时自动护眼转换）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkMuted)
                    Spacer()
                }
                optionalColorPickerRow(
                    title: "深色强调色",
                    hex: $session.draft.chrome.darkAccentHex,
                    fallbackColor: darkBase.accent
                )
                Divider().opacity(0.35)
                optionalColorPickerRow(
                    title: "深色画布底色",
                    hex: $session.draft.chrome.darkCanvasTintHex,
                    fallbackColor: darkBase.canvasTop
                )
            }
            .padding(14)
            .studyCard(editorChromePalette)

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("全局背景壁纸（支持浅/深独立）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkPrimary)
                    Spacer()
                    if session.draft.chrome.backgroundImageFilename != nil || session.draft.chrome.darkBackgroundImageFilename != nil {
                        Button("清除全部") {
                            session.clearPhoto(.global)
                            session.clearPhoto(.globalDark)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(editorChromePalette.accent)
                    }
                }

                HStack(spacing: 8) {
                    PhotosPicker(selection: $globalPhotoItem, matching: .images) {
                        Label(
                            session.draft.chrome.backgroundImageFilename == nil ? "浅色全局壁纸" : "更换浅色壁纸",
                            systemImage: "sun.max"
                        )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(pickerPalette.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(pickerPalette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    PhotosPicker(selection: $globalDarkPhotoItem, matching: .images) {
                        Label(
                            session.draft.chrome.darkBackgroundImageFilename == nil ? "深色全局壁纸" : "更换深色壁纸",
                            systemImage: "moon.stars"
                        )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(pickerPalette.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(pickerPalette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }

                if let filename = session.draft.chrome.backgroundImageFilename,
                   let img = themeManager.assetStore.image(named: filename) {
                    Button {
                        applyExtractedColors(from: img, sourceLabel: "全局壁纸")
                    } label: {
                        Label("从全局壁纸一键智能取色", systemImage: "wand.and.stars")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(editorChromePalette.primaryButtonFg)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(editorChromePalette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    labeledSlider("背景模糊", valueText: "\(themeSafeInt(session.draft.chrome.backgroundBlur)) pt") {
                        Slider(value: $session.draft.chrome.backgroundBlur, in: 0...24, step: 1)
                            .tint(editorChromePalette.accent)
                    }
                    labeledSlider("蒙层压暗（保可读性）", valueText: "\(themeSafeInt(session.draft.chrome.backgroundOverlayOpacity * 100))%") {
                        Slider(value: $session.draft.chrome.backgroundOverlayOpacity, in: 0.15...0.90, step: 0.05)
                            .tint(editorChromePalette.accent)
                    }
                }

                Divider().opacity(0.35)

                labeledSlider("卡片圆角", valueText: "\(themeSafeInt(session.draft.chrome.cardCornerRadius)) pt") {
                    Slider(value: $session.draft.chrome.cardCornerRadius, in: 8...26, step: 2)
                        .tint(editorChromePalette.accent)
                }

                labeledSlider("卡片不透明度", valueText: "\(themeSafeInt(session.draft.chrome.cardOpacity * 100))%") {
                    Slider(value: $session.draft.chrome.cardOpacity, in: 0.55...1.0, step: 0.05)
                        .tint(editorChromePalette.accent)
                }
            }
            .padding(14)
            .studyCard(editorChromePalette)

            // Liquid Glass Material, Typography & Density (ThemePack v3)
            VStack(alignment: .leading, spacing: 12) {
                Text("液态玻璃材质与界面质感")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkPrimary)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(LiquidGlassMaterialStyle.allCases) { style in
                        let selected = (session.draft.chrome.glassStyle == style)
                        Button {
                            session.draft.chrome.glassStyle = style
                        } label: {
                            Text(style.displayName)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                labeledSlider("玻璃染色强度", valueText: "\(themeSafeInt(session.draft.chrome.glassTintOpacity * 100))%") {
                    Slider(value: $session.draft.chrome.glassTintOpacity, in: 0...0.45, step: 0.05)
                        .tint(editorChromePalette.accent)
                }

                Divider().opacity(0.35)

                HStack {
                    Text("页面标题字体")
                        .font(.subheadline)
                        .foregroundStyle(editorChromePalette.inkPrimary)
                    Spacer()
                    Picker("标题字体", selection: $session.draft.chrome.titleFontStyle) {
                        ForEach(ThemeTitleFontStyle.allCases) { fontStyle in
                            Text(fontStyle.displayName).tag(fontStyle)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 200)
                }

                HStack {
                    Text("列表呼吸密度")
                        .font(.subheadline)
                        .foregroundStyle(editorChromePalette.inkPrimary)
                    Spacer()
                    Picker("密度", selection: $session.draft.chrome.listDensity) {
                        ForEach(ThemeListDensity.allCases) { density in
                            Text(density.displayName).tag(density)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 170)
                }
            }
            .padding(14)
            .studyCard(editorChromePalette)

            // Bookshelf Plank & Floating Dock Style
            VStack(alignment: .leading, spacing: 12) {
                Text("书架木板材质")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkPrimary)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                    ForEach(ShelfPlankStyle.allCases) { plank in
                        let selected = (session.draft.chrome.shelfPlankStyle == plank)
                        Button {
                            session.draft.chrome.shelfPlankStyle = plank
                        } label: {
                            Text(plank.displayName)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider().opacity(0.35)

                Text("悬浮导航与阅读 HUD 风格")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkPrimary)

                HStack(spacing: 8) {
                    ForEach(DockChromeStyle.allCases) { style in
                        let selected = (session.draft.chrome.dockStyle == style)
                        Button {
                            session.draft.chrome.dockStyle = style
                        } label: {
                            Text(style.displayName)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider().opacity(0.35)

                Text("无封面书默认装帧风格")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkPrimary)

                HStack(spacing: 8) {
                    ForEach(CoverlessBookStyle.allCases) { style in
                        let selected = (session.draft.chrome.coverlessBookStyle == style)
                        Button {
                            session.draft.chrome.coverlessBookStyle = style
                        } label: {
                            Text(style.displayName)
                                .font(.caption2.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .padding(.horizontal, 4)
                                .background(
                                    selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider().opacity(0.35)

                Text("听书播放器舞台风格")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkPrimary)

                HStack(spacing: 8) {
                    ForEach(AudiobookStageStyle.allCases) { style in
                        let selected = (session.draft.chrome.audiobookStageStyle == style)
                        Button {
                            session.draft.chrome.audiobookStageStyle = style
                        } label: {
                            Text(style.displayName)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .studyCard(editorChromePalette)

            // Optional Theme-Bundled Typography Preset
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: Binding(
                    get: { session.draft.typographyPreset != nil },
                    set: { enabled in
                        session.draft.typographyPreset = enabled ? settings.currentTypographyPreset() : nil
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("绑定推荐阅读排版到主题")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(editorChromePalette.inkPrimary)
                        Text("切换或分享本主题包时，一并应用字体、字号、行距与页边距")
                            .font(.caption2)
                            .foregroundStyle(editorChromePalette.inkMuted)
                    }
                }
                .tint(editorChromePalette.accent)

                if let preset = session.draft.typographyPreset {
                    HStack {
                        Text("\(preset.fontFamily.displayName) · \(Int(preset.fontSize))pt · 行距 \(Int(preset.lineSpacing)) · 边距 \(Int(preset.horizontalMargin))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(editorChromePalette.inkSecondary)
                            .lineLimit(1)
                        Spacer()
                        Button("更新为当前排版") {
                            session.draft.typographyPreset = settings.currentTypographyPreset()
                            feedbackNotice = "已捕获当前阅读排版参数"
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(editorChromePalette.accent)
                        .buttonStyle(.plain)
                    }
                    .padding(10)
                    .background(editorChromePalette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .padding(14)
            .studyCard(editorChromePalette)
        }
    }

    // MARK: - Section 2: Reader Paper Texture, Linked Colors & Wallpaper

    var paperControls: some View {
        let lightPhotoTitle = session.draft.readerPaper.backgroundImageFilename == nil ? "日间壁纸" : "更换日间图"
        let darkPhotoTitle = session.draft.readerPaper.darkBackgroundImageFilename == nil ? "夜间壁纸" : "更换夜间图"
        let pickerPalette = editorChromePalette
        return VStack(spacing: 12) {
            // Built-in procedural paper texture
            VStack(alignment: .leading, spacing: 10) {
                Text("内置程序化纸纹（零图片体积 · 120Hz 流畅）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkMuted)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                    ForEach(ReaderPaperTexture.allCases) { tex in
                        let selected = (session.draft.readerPaper.texture == tex)
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                session.draft.readerPaper.texture = tex
                            }
                        } label: {
                            Text(tex.displayName)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                if session.draft.readerPaper.texture != .none {
                    labeledSlider("纸纹清晰度", valueText: "\(themeSafeInt(session.draft.readerPaper.textureIntensity * 100))%") {
                        Slider(value: $session.draft.readerPaper.textureIntensity, in: 0.15...1.0, step: 0.05)
                            .tint(editorChromePalette.accent)
                    }
                }

                Divider().opacity(0.35)

                Text("内置书房矢量底图与古籍页框")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkMuted)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                    ForEach(ReaderBackdropArtwork.allCases) { art in
                        let selected = (session.draft.readerPaper.backdropArtwork == art)
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                session.draft.readerPaper.backdropArtwork = art
                            }
                        } label: {
                            Text(art.displayName)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .studyCard(editorChromePalette)

            // Linked Reader Paper Colors
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: $session.draft.readerPaper.linkPaperColors) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("联动阅读正文纸张配色")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(editorChromePalette.inkPrimary)
                        Text("启用本主题或导出分享时，一并切换阅读器日/夜纸色与墨色")
                            .font(.caption2)
                            .foregroundStyle(editorChromePalette.inkMuted)
                    }
                }
                .tint(editorChromePalette.accent)
                .onChange(of: session.draft.readerPaper.linkPaperColors) { _, enabled in
                    if enabled {
                        if session.draft.readerPaper.lightBackgroundHex == nil { session.draft.readerPaper.lightBackgroundHex = "#F6EFE2" }
                        if session.draft.readerPaper.lightTextHex == nil { session.draft.readerPaper.lightTextHex = "#2C241B" }
                        if session.draft.readerPaper.darkBackgroundHex == nil { session.draft.readerPaper.darkBackgroundHex = "#181512" }
                        if session.draft.readerPaper.darkTextHex == nil { session.draft.readerPaper.darkTextHex = "#CEC5B8" }
                    }
                }

                if session.draft.readerPaper.linkPaperColors {
                    Divider().opacity(0.35)
                    optionalColorPickerRow(
                        title: "日间纸张底色",
                        hex: $session.draft.readerPaper.lightBackgroundHex,
                        fallbackColor: ReaderTheme.paper.backgroundColor
                    )
                    optionalColorPickerRow(
                        title: "日间正文墨色",
                        hex: $session.draft.readerPaper.lightTextHex,
                        fallbackColor: ReaderTheme.paper.textColor
                    )
                    contrastAuditBanner(
                        modeLabel: "日间",
                        bgHex: session.draft.readerPaper.lightBackgroundHex ?? "#F6EFE2",
                        textHex: session.draft.readerPaper.lightTextHex ?? "#2C241B"
                    ) { fixedHex in
                        session.draft.readerPaper.lightTextHex = fixedHex
                        feedbackNotice = "已优化日间护眼正文墨色（对比度 ≥ 7:1）"
                    }
                    Divider().opacity(0.35)
                    optionalColorPickerRow(
                        title: "夜间纸张底色",
                        hex: $session.draft.readerPaper.darkBackgroundHex,
                        fallbackColor: ReaderTheme.dark.backgroundColor
                    )
                    optionalColorPickerRow(
                        title: "夜间正文墨色",
                        hex: $session.draft.readerPaper.darkTextHex,
                        fallbackColor: ReaderTheme.dark.textColor
                    )
                    contrastAuditBanner(
                        modeLabel: "夜间",
                        bgHex: session.draft.readerPaper.darkBackgroundHex ?? "#181512",
                        textHex: session.draft.readerPaper.darkTextHex ?? "#CEC5B8"
                    ) { fixedHex in
                        session.draft.readerPaper.darkTextHex = fixedHex
                        feedbackNotice = "已优化夜间护眼正文墨色（对比度 ≥ 7:1）"
                    }
                }
            }
            .padding(14)
            .studyCard(editorChromePalette)

            // Custom Reader Wallpaper (Day + Night Independent)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("阅读器正文壁纸（日 / 夜独立）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkPrimary)
                    Spacer()
                    if session.draft.readerPaper.backgroundImageFilename != nil || session.draft.readerPaper.darkBackgroundImageFilename != nil {
                        Button("清除全部") {
                            session.clearPhoto(.readerLight)
                            session.clearPhoto(.readerDark)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(editorChromePalette.accent)
                    }
                }

                Text("导入时自动压缩并缓存模糊结果，确保仿真翻页 120Hz 流畅不掉帧；支持日间与夜间分别选图。")
                    .font(.caption2)
                    .foregroundStyle(editorChromePalette.inkMuted)

                HStack(spacing: 8) {
                    PhotosPicker(selection: $readerPhotoItem, matching: .images) {
                        Label(
                            lightPhotoTitle,
                            systemImage: "sun.max.fill"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(pickerPalette.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(pickerPalette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }

                    PhotosPicker(selection: $readerDarkPhotoItem, matching: .images) {
                        Label(
                            darkPhotoTitle,
                            systemImage: "moon.stars.fill"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(pickerPalette.inkPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(pickerPalette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                }

                let activePreviewFilename = session.draft.readerPaper.resolvedBackgroundImageFilename(isDark: previewIsDark)
                if let filename = activePreviewFilename,
                   let img = themeManager.assetStore.image(named: filename) {
                    Button {
                        applyExtractedColors(from: img, sourceLabel: "阅读壁纸")
                    } label: {
                        Label("从阅读壁纸一键智能取色", systemImage: "wand.and.stars")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(editorChromePalette.primaryButtonFg)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(editorChromePalette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    labeledSlider("护眼蒙层浓度", valueText: "\(themeSafeInt(session.draft.readerPaper.backgroundOverlayOpacity * 100))%") {
                        Slider(value: $session.draft.readerPaper.backgroundOverlayOpacity, in: 0.15...0.92, step: 0.05)
                            .tint(editorChromePalette.accent)
                    }

                    labeledSlider("壁纸柔焦模糊", valueText: "\(themeSafeInt(session.draft.readerPaper.backgroundBlur)) pt") {
                        Slider(value: $session.draft.readerPaper.backgroundBlur, in: 0...20, step: 1)
                            .tint(editorChromePalette.accent)
                    }

                    Toggle(isOn: $session.draft.readerPaper.backgroundTileMode) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("无缝纹理平铺模式")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(editorChromePalette.inkPrimary)
                            Text("适合宣纸、方格、木纹等循环底图；关闭则整页等比铺满")
                                .font(.caption2)
                                .foregroundStyle(editorChromePalette.inkMuted)
                        }
                    }
                    .tint(editorChromePalette.accent)

                    if session.draft.readerPaper.backgroundOverlayOpacity < 0.35 {
                        Label("蒙层过低可能影响复杂图片上的正文对比度，建议保持 45% 以上。", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(editorChromePalette.accent)
                    }
                }
            }
            .padding(14)
            .studyCard(editorChromePalette)

            // Body Dialogue Tint & TTS Spoken Highlight Style
            VStack(alignment: .leading, spacing: 12) {
                Text("正文对话与听书跟读高亮")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkPrimary)

                optionalColorPickerRow(
                    title: "对话引号独立染色",
                    hex: $session.draft.readerPaper.dialogueColorHex,
                    fallbackColor: editorChromePalette.accent
                )

                Divider().opacity(0.35)

                Text("听书朗读当前段高亮样式")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(editorChromePalette.inkSecondary)

                HStack(spacing: 8) {
                    ForEach(TTSHighlightStyle.allCases) { style in
                        let selected = (session.draft.readerPaper.ttsHighlightStyle == style)
                        Button {
                            session.draft.readerPaper.ttsHighlightStyle = style
                        } label: {
                            Text(style.displayName)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                optionalColorPickerRow(
                    title: "跟读高亮独立配色",
                    hex: $session.draft.readerPaper.ttsHighlightHex,
                    fallbackColor: editorChromePalette.accent
                )
            }
            .padding(14)
            .studyCard(editorChromePalette)
        }
    }
}
