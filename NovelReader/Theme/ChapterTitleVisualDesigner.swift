import Foundation
import SwiftUI
import UIKit

// MARK: - Chapter Title Visual Designer Specification (Compiles to Native CoreText CSS + SVG)

enum ChapterTitleVisualAlignment: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case leading
    case center
    case trailing

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .leading: return "左对齐"
        case .center: return "居中"
        case .trailing: return "右对齐"
        }
    }

    var cssValue: String {
        switch self {
        case .leading: return "left"
        case .center: return "center"
        case .trailing: return "right"
        }
    }

    var swiftUIAlignment: Alignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    var horizontalAlignment: HorizontalAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    var textAlignment: TextAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}

enum ChapterTitleDividerStyle: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case none
    case thinLine
    case doubleLine
    case dashed
    case leftAccentBar

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "无分割线"
        case .thinLine: return "极简细线"
        case .doubleLine: return "古籍双线"
        case .dashed: return "虚线"
        case .leftAccentBar: return "左竖条"
        }
    }
}

enum ChapterTitleOrnamentPreset: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case none
    case diamond
    case brush
    case cloudWave
    case starBurst
    case cinnabarSeal

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "无装饰"
        case .diamond: return "古籍菱花"
        case .brush: return "水墨笔刷"
        case .cloudWave: return "云纹波浪"
        case .starBurst: return "星芒点缀"
        case .cinnabarSeal: return "朱砂方印"
        }
    }

    var symbolName: String {
        switch self {
        case .none: return "minus"
        case .diamond: return "diamond.fill"
        case .brush: return "paintbrush.pointed.fill"
        case .cloudWave: return "water.waves"
        case .starBurst: return "sparkle"
        case .cinnabarSeal: return "seal.fill"
        }
    }

    var svgXML: String? {
        switch self {
        case .none:
            return nil
        case .diamond:
            return ReaderCSSTemplates.diamondDividerSVG
        case .brush:
            return ReaderCSSTemplates.brushDividerSVG
        case .cloudWave:
            return "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 180 14'><path d='M4,9 Q24,2 44,9 T84,9 T124,9 T164,9 L176,9' fill='none' stroke='currentColor' stroke-width='1.5' stroke-linecap='round' opacity='0.72'/></svg>"
        case .starBurst:
            return "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 160 14'><line x1='8' y1='7' x2='64' y2='7' stroke='currentColor' stroke-width='0.9' opacity='0.42'/><path d='M80,1 L82,5.2 L86.5,7 L82,8.8 L80,13 L78,8.8 L73.5,7 L78,5.2 Z' fill='currentColor' opacity='0.88'/><line x1='96' y1='7' x2='152' y2='7' stroke='currentColor' stroke-width='0.9' opacity='0.42'/></svg>"
        case .cinnabarSeal:
            return "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 160 16'><line x1='8' y1='8' x2='66' y2='8' stroke='currentColor' stroke-width='0.9' opacity='0.38'/><rect x='72' y='2' width='16' height='12' rx='2' fill='none' stroke='currentColor' stroke-width='1.4' opacity='0.88'/><rect x='75' y='5' width='10' height='6' rx='1' fill='currentColor' opacity='0.22'/><line x1='94' y1='8' x2='152' y2='8' stroke='currentColor' stroke-width='0.9' opacity='0.38'/></svg>"
        }
    }

    var svgWidthPt: Int {
        switch self {
        case .none: return 0
        case .diamond, .starBurst, .cinnabarSeal: return 160
        case .brush, .cloudWave: return 180
        }
    }

    var svgHeightPt: Int {
        switch self {
        case .none: return 0
        case .diamond, .brush: return 12
        case .cloudWave, .starBurst: return 14
        case .cinnabarSeal: return 16
        }
    }
}

struct ChapterTitleVisualSpec: Codable, Hashable, Sendable {
    var alignment: ChapterTitleVisualAlignment = .center
    var titleFontSize: Double = 24
    var titleBold: Bool = true
    var letterSpacing: Double = 0.5
    var kickerEnabled: Bool = true
    var kickerFontSize: Double = 11.5
    var kickerLetterSpacing: Double = 2.0
    var topMargin: Double = 16
    var bottomMargin: Double = 20
    var dividerStyle: ChapterTitleDividerStyle = .thinLine
    var dividerThickness: Double = 1.5
    var cardFillEnabled: Bool = false
    var cardCornerRadius: Double = 10
    var cardPaddingV: Double = 10
    var cardPaddingH: Double = 14
    var ornamentPreset: ChapterTitleOrnamentPreset = .none
    var useAccentColor: Bool = false
    var customColorHex: String? = nil

    struct Preset: Identifiable, Hashable, Sendable {
        let id: String
        let name: String
        let spec: ChapterTitleVisualSpec
    }

    static let presets: [Preset] = [
        Preset(
            id: "minimalLine",
            name: "极简细线",
            spec: ChapterTitleVisualSpec(
                alignment: .leading,
                titleFontSize: 23,
                titleBold: true,
                letterSpacing: 0.4,
                kickerEnabled: true,
                kickerFontSize: 11.5,
                kickerLetterSpacing: 1.5,
                topMargin: 14,
                bottomMargin: 18,
                dividerStyle: .thinLine,
                dividerThickness: 1.5,
                cardFillEnabled: false,
                ornamentPreset: .none,
                useAccentColor: false
            )
        ),
        Preset(
            id: "classicDouble",
            name: "古籍双线",
            spec: ChapterTitleVisualSpec(
                alignment: .center,
                titleFontSize: 24,
                titleBold: true,
                letterSpacing: 1.5,
                kickerEnabled: true,
                kickerFontSize: 11,
                kickerLetterSpacing: 2.5,
                topMargin: 18,
                bottomMargin: 22,
                dividerStyle: .doubleLine,
                dividerThickness: 1.8,
                cardFillEnabled: false,
                ornamentPreset: .none,
                useAccentColor: false
            )
        ),
        Preset(
            id: "paperCard",
            name: "宣纸雅笺",
            spec: ChapterTitleVisualSpec(
                alignment: .leading,
                titleFontSize: 22,
                titleBold: true,
                letterSpacing: 0.5,
                kickerEnabled: true,
                kickerFontSize: 11,
                kickerLetterSpacing: 1.5,
                topMargin: 14,
                bottomMargin: 18,
                dividerStyle: .leftAccentBar,
                dividerThickness: 3.5,
                cardFillEnabled: true,
                cardCornerRadius: 10,
                cardPaddingV: 10,
                cardPaddingH: 14,
                ornamentPreset: .none,
                useAccentColor: false
            )
        ),
        Preset(
            id: "centerStar",
            name: "居中星芒",
            spec: ChapterTitleVisualSpec(
                alignment: .center,
                titleFontSize: 24,
                titleBold: true,
                letterSpacing: 1.0,
                kickerEnabled: true,
                kickerFontSize: 11,
                kickerLetterSpacing: 2.2,
                topMargin: 18,
                bottomMargin: 20,
                dividerStyle: .none,
                dividerThickness: 1.2,
                cardFillEnabled: false,
                ornamentPreset: .starBurst,
                useAccentColor: false
            )
        ),
        Preset(
            id: "inkBrush",
            name: "水墨笔刷",
            spec: ChapterTitleVisualSpec(
                alignment: .center,
                titleFontSize: 25,
                titleBold: true,
                letterSpacing: 1.2,
                kickerEnabled: true,
                kickerFontSize: 11,
                kickerLetterSpacing: 2.0,
                topMargin: 18,
                bottomMargin: 20,
                dividerStyle: .none,
                dividerThickness: 1.2,
                cardFillEnabled: false,
                ornamentPreset: .brush,
                useAccentColor: false
            )
        ),
        Preset(
            id: "cinnabarSeal",
            name: "朱砂雅印",
            spec: ChapterTitleVisualSpec(
                alignment: .center,
                titleFontSize: 23,
                titleBold: true,
                letterSpacing: 1.4,
                kickerEnabled: true,
                kickerFontSize: 11,
                kickerLetterSpacing: 2.5,
                topMargin: 16,
                bottomMargin: 20,
                dividerStyle: .none,
                dividerThickness: 1.2,
                cardFillEnabled: true,
                cardCornerRadius: 12,
                cardPaddingV: 12,
                cardPaddingH: 16,
                ornamentPreset: .cinnabarSeal,
                useAccentColor: true
            )
        )
    ]

    /// Compiles this visual spec into clean, native Guanye `.chapter-title` CSS + inline SVG
    /// rendered 100% by CoreText with zero `WKWebView` overhead.
    func compileToCSS() -> String {
        let clampedFontSize = min(max(titleFontSize, 14), 40)
        let clampedLetterSpacing = min(max(letterSpacing, 0), 8)
        let clampedTop = min(max(topMargin, 0), 120)
        let clampedBottom = min(max(bottomMargin, 0), 80)
        let clampedThickness = min(max(dividerThickness, 0.5), 6.0)
        let clampedRadius = min(max(cardCornerRadius, 0), 28)

        let hasOrnament = ornamentPreset != .none && ornamentPreset.svgXML != nil
        let padTop = cardFillEnabled ? max(4, cardPaddingV) : 4
        let padHoriz = cardFillEnabled ? max(4, cardPaddingH) : (dividerStyle == .leftAccentBar ? 12 : 0)
        var padBottom = cardFillEnabled ? max(4, cardPaddingV) : 4
        if dividerStyle == .thinLine || dividerStyle == .doubleLine || dividerStyle == .dashed {
            padBottom = max(padBottom, 10)
        }
        if hasOrnament {
            padBottom = max(padBottom, Double(ornamentPreset.svgHeightPt) + 6)
        }

        var titleLines: [String] = [
            "  font-size: \(formatCSSNumber(clampedFontSize))px;",
            "  font-weight: \(titleBold ? "700" : "500");",
            "  text-align: \(alignment.cssValue);"
        ]

        if clampedLetterSpacing > 0.05 {
            titleLines.append("  letter-spacing: \(formatCSSNumber(clampedLetterSpacing))px;")
        }

        if let customHex = sanitizedHex(customColorHex) {
            titleLines.append("  color: \(customHex);")
        } else if useAccentColor {
            titleLines.append("  color: var(--accent);")
        } else {
            titleLines.append("  color: var(--ink);")
        }

        titleLines.append("  margin-top: \(formatCSSNumber(clampedTop))px;")
        titleLines.append("  margin-bottom: \(formatCSSNumber(clampedBottom))px;")
        titleLines.append("  padding: \(formatCSSNumber(padTop))px \(formatCSSNumber(padHoriz))px \(formatCSSNumber(padBottom))px \(formatCSSNumber(padHoriz))px;")

        switch dividerStyle {
        case .none:
            break
        case .thinLine:
            titleLines.append("  border-bottom: \(formatCSSNumber(clampedThickness))px solid var(--accent);")
        case .doubleLine:
            titleLines.append("  border-bottom: \(formatCSSNumber(max(clampedThickness, 1.5)))px double var(--accent);")
        case .dashed:
            titleLines.append("  border-bottom: \(formatCSSNumber(clampedThickness))px dashed var(--accent);")
        case .leftAccentBar:
            titleLines.append("  border-left: \(formatCSSNumber(max(clampedThickness, 2.5)))px solid var(--accent);")
        }

        if cardFillEnabled {
            titleLines.append("  background-color: rgba(128, 128, 128, 0.08);")
            if clampedRadius > 0.5 {
                titleLines.append("  border-radius: \(formatCSSNumber(clampedRadius))px;")
            }
        }

        if let svg = ornamentPreset.svgXML {
            let cleanSVG = svg
                .replacingOccurrences(of: "\n", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let posX: String
            switch alignment {
            case .leading: posX = "left"
            case .center: posX = "center"
            case .trailing: posX = "right"
            }
            titleLines.append("  background-image: url(\"data:image/svg+xml,\(cleanSVG)\");")
            titleLines.append("  background-size: \(ornamentPreset.svgWidthPt)px \(ornamentPreset.svgHeightPt)px;")
            titleLines.append("  background-position: bottom \(posX);")
        }

        var blocks: [String] = [
            ".chapter-title {\n" + titleLines.joined(separator: "\n") + "\n}"
        ]

        if kickerEnabled {
            let clampedKickerSize = min(max(kickerFontSize, 9), 20)
            let clampedKickerTracking = min(max(kickerLetterSpacing, 0), 8)
            var kickerLines: [String] = [
                "  font-size: \(formatCSSNumber(clampedKickerSize))px;",
                "  font-weight: 500;",
                "  text-align: \(alignment.cssValue);",
                "  color: var(--accent);"
            ]
            if clampedKickerTracking > 0.05 {
                kickerLines.append("  letter-spacing: \(formatCSSNumber(clampedKickerTracking))px;")
            }
            blocks.append(".chapter-kicker {\n" + kickerLines.joined(separator: "\n") + "\n}")
        }

        if cardFillEnabled {
            blocks.append("""
            .dark .chapter-title {
              background-color: rgba(255, 255, 255, 0.08);
            }
            """)
        }

        return blocks.joined(separator: "\n\n")
    }

    /// Exports this visual chapter title specification as a `.styles` file compatible with
    /// `ExternalStylesImporter.parse(data:defaultName:)`.
    func exportStylesFile(name: String, outputDirectory: URL? = nil) throws -> URL {
        let dir = outputDirectory ?? FileManager.default.temporaryDirectory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let rawName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeStem = (rawName.isEmpty ? "章节标题样式" : rawName)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\n", with: " ")

        let fileURL = dir.appendingPathComponent("\(safeStem)-\(UUID().uuidString.prefix(6)).styles")
        let header = "/* Guanye Chapter Title Style: \(safeStem) */\n"
        let payload = header + compileToCSS() + "\n"
        try Data(payload.utf8).write(to: fileURL, options: .atomic)
        return fileURL
    }

    private func formatCSSNumber(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if abs(rounded - rounded.rounded()) < 0.01 {
            return "\(Int(rounded.rounded()))"
        }
        return String(format: "%.1f", rounded)
    }

    private func sanitizedHex(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let clean = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        let validLengths = [3, 6, 8]
        guard validLengths.contains(clean.count),
              clean.allSatisfy({ $0.isHexDigit }) else {
            return nil
        }
        return "#\(clean.uppercased())"
    }
}

// MARK: - WYSIWYG Visual Chapter Title Designer Sheet

struct ChapterTitleVisualDesignerSheet: View {
    @Environment(\.dismiss) private var dismiss

    let themeName: String
    let sourcePackID: String
    let palette: AppSkinPalette
    let previewLightPalette: AppSkinPalette
    let previewDarkPalette: AppSkinPalette
    let assetStore: ThemeAssetStore
    let onSavedToLibrary: () -> Void
    let onApply: (_ compiledCSS: String, _ splitChapterNumber: Bool) -> Void

    @State private var spec = ChapterTitleVisualSpec()
    @State private var previewDark = false
    @State private var showCompiledCSS = false
    @State private var statusMessage: String?
    @State private var dragStartTopMargin: Double?
    @State private var dragStartBottomMargin: Double?
    @State private var exportedStylesURL: ExportedStylesItem?

    private struct ExportedStylesItem: Identifiable {
        let id = UUID()
        let url: URL
    }

    private var stagePalette: AppSkinPalette {
        previewDark ? previewDarkPalette : previewLightPalette
    }

    private var compiledCSS: String {
        spec.compileToCSS()
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                AnyView(interactivePreviewStage)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 10)

                if let statusMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                        Text(statusMessage)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .studyCard(palette, cornerRadius: 10, elevated: true)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        AnyView(presetStripSection)
                        AnyView(typographyControlsSection)
                        AnyView(dividerAndOrnamentSection)
                        AnyView(cardAndColorSection)
                        AnyView(compiledCSSPreviewSection)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 20)
                }

                AnyView(actionBar)
            }
            .studyCanvas(palette)
            .navigationTitle("可视化章节标题设计器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            previewDark.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: previewDark ? "moon.stars.fill" : "sun.max.fill")
                                .font(.system(size: 11, weight: .semibold))
                            Text(previewDark ? "夜间" : "日间")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 32)
                        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                }
            }
            .sheet(item: $exportedStylesURL) { item in
                ShareActivitySheet(activityItems: [item.url]) {
                    try? FileManager.default.removeItem(at: item.url)
                    if exportedStylesURL?.id == item.id {
                        exportedStylesURL = nil
                    }
                }
            }
        }
    }

    // MARK: - Interactive WYSIWYG Preview Stage (Drag to Adjust Top/Bottom Spacing)

    private var interactivePreviewStage: some View {
        let p = stagePalette
        let titleColor = spec.useAccentColor ? p.accent : p.inkPrimary

        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("上下拖拽微调留白 · CoreText 零 WebView 原生编译", systemImage: "hand.draw")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(p.inkMuted)
                Spacer()
                Text("上 \(Int(spec.topMargin)) / 下 \(Int(spec.bottomMargin))")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(p.accent)
            }
            .padding(.bottom, 6)

            VStack(alignment: spec.alignment.horizontalAlignment, spacing: 4) {
                if spec.kickerEnabled {
                    Text("第十二章")
                        .font(.system(size: CGFloat(spec.kickerFontSize), weight: .medium))
                        .tracking(CGFloat(spec.kickerLetterSpacing))
                        .foregroundStyle(p.accent)
                        .frame(maxWidth: .infinity, alignment: spec.alignment.swiftUIAlignment)
                }

                Text("孤舟独钓寒江雪")
                    .font(.system(size: CGFloat(spec.titleFontSize), weight: spec.titleBold ? .bold : .medium))
                    .tracking(CGFloat(spec.letterSpacing))
                    .foregroundStyle(titleColor)
                    .multilineTextAlignment(spec.alignment.textAlignment)
                    .frame(maxWidth: .infinity, alignment: spec.alignment.swiftUIAlignment)

                if spec.dividerStyle == .thinLine || spec.dividerStyle == .doubleLine || spec.dividerStyle == .dashed {
                    previewDividerView(accent: p.accent)
                        .padding(.top, 4)
                }

                if spec.ornamentPreset != .none {
                    HStack(spacing: 6) {
                        Rectangle()
                            .fill(p.accent.opacity(0.35))
                            .frame(width: 36, height: 1)
                        Image(systemName: spec.ornamentPreset.symbolName)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(p.accent)
                        Rectangle()
                            .fill(p.accent.opacity(0.35))
                            .frame(width: 36, height: 1)
                    }
                    .frame(maxWidth: .infinity, alignment: spec.alignment.swiftUIAlignment)
                    .padding(.top, 5)
                }
            }
            .padding(.vertical, spec.cardFillEnabled ? CGFloat(spec.cardPaddingV) : 4)
            .padding(.horizontal, spec.cardFillEnabled ? CGFloat(spec.cardPaddingH) : (spec.dividerStyle == .leftAccentBar ? 12 : 0))
            .background {
                if spec.cardFillEnabled {
                    RoundedRectangle(cornerRadius: CGFloat(spec.cardCornerRadius), style: .continuous)
                        .fill(previewDark ? p.cardSurface.opacity(0.65) : p.cardElevated.opacity(0.75))
                }
            }
            .overlay(alignment: .leading) {
                if spec.dividerStyle == .leftAccentBar {
                    Capsule()
                        .fill(p.accent)
                        .frame(width: CGFloat(max(spec.dividerThickness, 2.5)))
                        .padding(.vertical, 4)
                }
            }
            .padding(.top, CGFloat(min(spec.topMargin, 72)))
            .padding(.bottom, CGFloat(min(spec.bottomMargin, 44)))

            Text("　　风雪渐紧，江面浮起一层薄雾。远山隐在苍茫墨色之中，唯有船头那盏昏黄风灯轻轻摇曳。")
                .font(.system(size: 13.5))
                .lineSpacing(5)
                .foregroundStyle(p.inkSecondary)
                .lineLimit(2)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(p.canvasTop, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: 0.8)
        )
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    if dragStartTopMargin == nil {
                        dragStartTopMargin = spec.topMargin
                        dragStartBottomMargin = spec.bottomMargin
                    }
                    let dy = Double(value.translation.height)
                    let baseTop = dragStartTopMargin ?? spec.topMargin
                    let baseBottom = dragStartBottomMargin ?? spec.bottomMargin
                    spec.topMargin = min(max((baseTop + dy * 0.45).rounded(), 0), 120)
                    spec.bottomMargin = min(max((baseBottom + dy * 0.25).rounded(), 4), 64)
                }
                .onEnded { _ in
                    dragStartTopMargin = nil
                    dragStartBottomMargin = nil
                }
        )
    }

    @ViewBuilder
    private func previewDividerView(accent: Color) -> some View {
        switch spec.dividerStyle {
        case .thinLine:
            Rectangle()
                .fill(accent)
                .frame(height: CGFloat(spec.dividerThickness))
        case .doubleLine:
            VStack(spacing: 2) {
                Rectangle().fill(accent).frame(height: max(1, CGFloat(spec.dividerThickness) * 0.6))
                Rectangle().fill(accent).frame(height: max(0.8, CGFloat(spec.dividerThickness) * 0.4))
            }
        case .dashed:
            LineDashPreviewShape()
                .stroke(accent, style: StrokeStyle(lineWidth: CGFloat(spec.dividerThickness), dash: [5, 4]))
                .frame(height: CGFloat(max(1.5, spec.dividerThickness)))
        case .none, .leftAccentBar:
            EmptyView()
        }
    }

    // MARK: - Control Sections

    private var presetStripSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("一键预设风格")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ChapterTitleVisualSpec.presets) { preset in
                        let selected = (spec == preset.spec)
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                spec = preset.spec
                            }
                        } label: {
                            Text(preset.name)
                                .font(.caption.weight(selected ? .semibold : .medium))
                                .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 36)
                                .background(
                                    selected ? palette.accent : palette.cardElevated,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var typographyControlsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("版式与字距")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)

            Picker("对齐方式", selection: $spec.alignment) {
                ForEach(ChapterTitleVisualAlignment.allCases) { align in
                    Text(align.displayName).tag(align)
                }
            }
            .pickerStyle(.segmented)

            sliderRow("标题字号", valueText: "\(Int(spec.titleFontSize)) pt") {
                Slider(value: $spec.titleFontSize, in: 16...36, step: 1)
                    .tint(palette.accent)
            }

            sliderRow("标题字距", valueText: String(format: "%.1f pt", spec.letterSpacing)) {
                Slider(value: $spec.letterSpacing, in: 0...6, step: 0.2)
                    .tint(palette.accent)
            }

            Toggle("标题加粗显示", isOn: $spec.titleBold)
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
                .tint(palette.accent)

            Divider().opacity(0.25)

            Toggle("独立显示章号小标（如「第十二章」）", isOn: $spec.kickerEnabled)
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
                .tint(palette.accent)

            if spec.kickerEnabled {
                sliderRow("章号字号", valueText: String(format: "%.1f pt", spec.kickerFontSize)) {
                    Slider(value: $spec.kickerFontSize, in: 9...18, step: 0.5)
                        .tint(palette.accent)
                }
            }

            Divider().opacity(0.25)

            sliderRow("上留白", valueText: "\(Int(spec.topMargin)) pt") {
                Slider(value: $spec.topMargin, in: 0...120, step: 2)
                    .tint(palette.accent)
            }

            sliderRow("下留白", valueText: "\(Int(spec.bottomMargin)) pt") {
                Slider(value: $spec.bottomMargin, in: 4...64, step: 2)
                    .tint(palette.accent)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var dividerAndOrnamentSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("分割线与矢量 SVG 装饰")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(ChapterTitleDividerStyle.allCases) { style in
                        let selected = (spec.dividerStyle == style)
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                spec.dividerStyle = style
                            }
                        } label: {
                            Text(style.displayName)
                                .font(.caption.weight(selected ? .semibold : .medium))
                                .foregroundStyle(selected ? palette.accent : palette.inkPrimary)
                                .padding(.horizontal, 11)
                                .frame(minHeight: 34)
                                .background(
                                    selected ? palette.accent.opacity(0.14) : palette.cardElevated,
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().strokeBorder(selected ? palette.accent : palette.cardBorder, lineWidth: selected ? 1.1 : 0.6)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if spec.dividerStyle != .none {
                sliderRow("线条粗细", valueText: String(format: "%.1f pt", spec.dividerThickness)) {
                    Slider(value: $spec.dividerThickness, in: 0.5...4.5, step: 0.2)
                        .tint(palette.accent)
                }
            }

            Divider().opacity(0.25)

            Text("底部矢量 SVG 装饰")
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.inkSecondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(ChapterTitleOrnamentPreset.allCases) { ornament in
                        let selected = (spec.ornamentPreset == ornament)
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                spec.ornamentPreset = ornament
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: ornament.symbolName)
                                    .font(.caption2)
                                Text(ornament.displayName)
                                    .font(.caption.weight(selected ? .semibold : .medium))
                            }
                            .foregroundStyle(selected ? palette.accent : palette.inkPrimary)
                            .padding(.horizontal, 11)
                            .frame(minHeight: 34)
                            .background(
                                selected ? palette.accent.opacity(0.14) : palette.cardElevated,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().strokeBorder(selected ? palette.accent : palette.cardBorder, lineWidth: selected ? 1.1 : 0.6)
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

    private var cardAndColorSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("底色衬卡与文字着色")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)

            Toggle("启用柔和标题衬底卡片", isOn: $spec.cardFillEnabled)
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
                .tint(palette.accent)

            if spec.cardFillEnabled {
                sliderRow("卡片圆角", valueText: "\(Int(spec.cardCornerRadius)) pt") {
                    Slider(value: $spec.cardCornerRadius, in: 0...24, step: 1)
                        .tint(palette.accent)
                }
            }

            Divider().opacity(0.25)

            Toggle("标题使用主题强调色（var(--accent)）", isOn: $spec.useAccentColor)
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
                .tint(palette.accent)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var compiledCSSPreviewSection: some View {
        let parsed = ReaderCSSStyleSheet.parse(compiledCSS, defaultScope: .chapterTitle)
        let hasError = parsed.diagnostics.contains(where: { $0.severity == .error })

        return DisclosureGroup(isExpanded: $showCompiledCSS) {
            Text(compiledCSS)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(palette.inkSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.top, 6)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: hasError ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                    .font(.caption)
                    .foregroundStyle(hasError ? palette.destructiveInk : palette.accent)
                Text("查看编译生成的原生 CSS（\(parsed.rules.count) 组规则）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
            }
        }
        .tint(palette.accent)
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var actionBar: some View {
        VStack(spacing: 8) {
            Divider().opacity(0.25)
            HStack(spacing: 8) {
                Button {
                    saveToLibrary()
                } label: {
                    Label("存入素材库", systemImage: "tray.and.arrow.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    exportStyles()
                } label: {
                    Label("导出 .styles", systemImage: "square.and.arrow.up")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    onApply(compiledCSS, spec.kickerEnabled)
                    dismiss()
                } label: {
                    Text("应用到主题")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(palette.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .background(palette.canvasTop)
    }

    private func sliderRow<Control: View>(
        _ title: String,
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

    private func saveToLibrary() {
        let trimmedTheme = themeName.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmedTheme.isEmpty ? "可视化章节标题" : "\(trimmedTheme) · 章节标题"
        do {
            _ = try assetStore.saveLibraryCSS(
                name: title,
                rawCSS: compiledCSS,
                scope: .chapterTitle,
                sourcePackID: sourcePackID,
                groupName: trimmedTheme.isEmpty ? nil : trimmedTheme
            )
            onSavedToLibrary()
            statusMessage = "已将编译样式「\(title)」存入 CSS 素材库"
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func exportStyles() {
        do {
            let trimmedTheme = themeName.trimmingCharacters(in: .whitespacesAndNewlines)
            let url = try spec.exportStylesFile(name: trimmedTheme.isEmpty ? "章节标题样式" : "\(trimmedTheme)-章节标题")
            exportedStylesURL = ExportedStylesItem(url: url)
        } catch {
            statusMessage = "导出失败：\(error.localizedDescription)"
        }
    }
}

private struct LineDashPreviewShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.width, y: rect.midY))
        return path
    }
}
