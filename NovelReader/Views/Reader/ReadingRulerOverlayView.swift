import SwiftUI

/// Draggable translucent focus band ("阅读标尺") that dims surrounding text to prevent line-skipping
/// during commutes, astigmatism, or deep study.
struct ReadingRulerOverlayView: View {
    @Bindable var store: ReadingEnhancementStore
    let palette: AppSkinPalette

    @State private var dragStartFraction: Double? = nil

    var body: some View {
        GeometryReader { geo in
            let totalH = max(geo.size.height, 200)
            let bandH = CGFloat(min(max(store.readingRulerHeight, 56), 240))
            let centerY = CGFloat(min(max(store.readingRulerYFraction, 0.12), 0.88)) * totalH
            let topMaskH = max(0, centerY - bandH / 2)
            let bottomMaskH = max(0, totalH - (centerY + bandH / 2))

            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    Color.black.opacity(store.readingRulerDimOpacity)
                        .frame(height: topMaskH)
                        .allowsHitTesting(false)

                    // Clear reading window with subtle terracotta guide lines
                    ZStack(alignment: .trailing) {
                        Color.clear
                            .frame(height: bandH)
                            .overlay(alignment: .top) {
                                Rectangle()
                                    .fill(palette.accent.opacity(0.45))
                                    .frame(height: 1)
                            }
                            .overlay(alignment: .bottom) {
                                Rectangle()
                                    .fill(palette.accent.opacity(0.45))
                                    .frame(height: 1)
                            }
                            .allowsHitTesting(false)

                        // Right-edge drag handle so normal taps/swipes on text still pass through
                        Capsule()
                            .fill(palette.accent.opacity(0.75))
                            .frame(width: 5, height: min(bandH * 0.48, 36))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 14)
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 2)
                                    .onChanged { value in
                                        if dragStartFraction == nil {
                                            dragStartFraction = store.readingRulerYFraction
                                        }
                                        let base = dragStartFraction ?? store.readingRulerYFraction
                                        let deltaFrac = Double(value.translation.height / totalH)
                                        store.readingRulerYFraction = min(max(base + deltaFrac, 0.12), 0.88)
                                    }
                                    .onEnded { _ in
                                        dragStartFraction = nil
                                    }
                            )
                            .accessibilityLabel("拖动调整阅读标尺位置")
                    }

                    Color.black.opacity(store.readingRulerDimOpacity)
                        .frame(height: bottomMaskH)
                        .allowsHitTesting(false)
                }
            }
            .ignoresSafeArea()
        }
    }
}

/// Unified Immersion & Reading Enhancement Lab sheet inside the reader.
struct ReadingImmersionToolsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @Bindable var store: ReadingEnhancementStore
    let onTypographyChanged: () -> Void
    let onOpenRSVP: () -> Void
    let onOpenFocusRitual: () -> Void
    let onActivatePanicScreen: () -> Void

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 1. Bionic Reading
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(isOn: Binding(
                            get: { store.bionicReadingEnabled },
                            set: { newVal in
                                store.bionicReadingEnabled = newVal
                                onTypographyChanged()
                            }
                        )) {
                            Label("仿生阅读（词首锚点加粗）", systemImage: "textformat.abc.dottedunderline")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                        }
                        .tint(palette.accent)

                        Text("离线加粗每个词组前 1–2 字，帮助视线快速锁行，中英文皆适用。")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)

                        if store.bionicReadingEnabled {
                            HStack {
                                Text("锚点强度")
                                    .font(.caption)
                                    .foregroundStyle(palette.inkSecondary)
                                Slider(
                                    value: Binding(
                                        get: { store.bionicStrength },
                                        set: { newVal in
                                            store.bionicStrength = newVal
                                            onTypographyChanged()
                                        }
                                    ),
                                    in: 0.30...0.65,
                                    step: 0.05
                                )
                                .tint(palette.accent)
                                Text("\(Int(store.bionicStrength * 100))%")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(palette.inkMuted)
                                    .frame(width: 36, alignment: .trailing)
                            }
                        }
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 16)

                    // 2. Reading Ruler
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(isOn: $store.readingRulerEnabled) {
                            Label("阅读标尺（聚焦防串行）", systemImage: "line.3.horizontal.decrease.circle")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                        }
                        .tint(palette.accent)

                        Text("上下柔和压暗并保留聚焦视窗，拖动右侧朱砂滑柄可上下移动标尺。")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)

                        if store.readingRulerEnabled {
                            HStack {
                                Text("视窗高度")
                                    .font(.caption)
                                    .foregroundStyle(palette.inkSecondary)
                                Slider(value: $store.readingRulerHeight, in: 64...220, step: 8)
                                    .tint(palette.accent)
                                Text("\(Int(store.readingRulerHeight))pt")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(palette.inkMuted)
                                    .frame(width: 44, alignment: .trailing)
                            }
                            HStack {
                                Text("遮罩暗度")
                                    .font(.caption)
                                    .foregroundStyle(palette.inkSecondary)
                                Slider(value: $store.readingRulerDimOpacity, in: 0.15...0.65, step: 0.05)
                                    .tint(palette.accent)
                                Text("\(Int(store.readingRulerDimOpacity * 100))%")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(palette.inkMuted)
                                    .frame(width: 44, alignment: .trailing)
                            }
                        }
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 16)

                    // 3. Dynamic Scene Ambience
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: $store.sceneAmbienceAutoEnabled) {
                            Label("剧情自适应氛围引擎", systemImage: "cloud.rain.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                        }
                        .tint(palette.accent)

                        Text("离线识别章节中的雨夜、客栈炉火、江海与林风等意象，自动平滑切换白噪音；当前识别：\(store.detectedSceneMood.displayName)。")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 16)

                    // 4. Paper Foley & Haptics
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(isOn: $store.paperFoleyEnabled) {
                            Label("纸张声学翻页音效", systemImage: "waveform.path.ecg")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                        }
                        .tint(palette.accent)

                        Toggle(isOn: $store.paperHapticsEnabled) {
                            Label("翻页细腻触感（CoreHaptics）", systemImage: "hand.tap.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                        }
                        .tint(palette.accent)

                        if store.paperFoleyEnabled || store.paperHapticsEnabled {
                            HStack(spacing: 8) {
                                ForEach(PaperFoleyStyle.allCases) { style in
                                    let selected = store.paperFoleyStyle == style
                                    Button {
                                        store.paperFoleyStyle = style
                                        PaperFoleyEngine.shared.playPageTurnFeedback(store: store)
                                    } label: {
                                        Text(style.displayName)
                                            .font(.caption.weight(selected ? .semibold : .regular))
                                            .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 8)
                                            .background(selected ? palette.accent : palette.cardElevated, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            if store.paperFoleyEnabled {
                                Toggle("仅在佩戴耳机时播放音效", isOn: $store.paperFoleyHeadphonesOnly)
                                    .font(.caption)
                                    .tint(palette.accent)
                            }
                        }
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 16)

                    // Quick action launchers
                    HStack(spacing: 10) {
                        Button {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                onOpenRSVP()
                            }
                        } label: {
                            Label("RSVP 闪读速览", systemImage: "bolt.horizontal.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                onOpenFocusRitual()
                            }
                        } label: {
                            Label("焚香专注挑战", systemImage: "flame.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            onActivatePanicScreen()
                        }
                    } label: {
                        Label("立即切换伪装屏（老板键）", systemImage: "eye.slash.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("沉浸与视觉工坊")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
        }
    }
}
