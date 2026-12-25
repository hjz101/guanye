import Foundation

/// Builds an up-to-date AI Theme Generation Prompt containing the exact Schema v5 `ThemePack`
/// structure, anti-plain-line visual rules (CSS skeleton + transparent theme PNG stickers / rich
/// figurative theme SVG fallback), and verified CSS variable names.
enum ThemeAIPromptHelper {
    static func buildGenerationPrompt(userStyleHint: String = "请根据我下面描述的风格") -> String {
        let skins = AppSkinKind.allCases.map(\.rawValue).joined(separator: " | ")
        let glassStyles = LiquidGlassMaterialStyle.allCases.map(\.rawValue).joined(separator: " | ")
        let slotCount = ThemeIconSlot.allCases.count

        return """
你现在是「观页（Guanye）」iOS 27 液态玻璃阅读器的首席视觉美术与主题设计师。\(userStyleHint)，为我设计一套**高度贴合主题、日夜双态完整**的主题。

## 视觉铁律（严禁普通线条敷衍！）
1. **禁止简单线条应付**：卡片角花（`ornamentCSS`）、顶边装饰、章节标题（`chapterTitleCSS`）、段评气泡（`commentBubbleCSS`）、神评卡片（`godCommentCSS`）、启幕启动动画与加载动画**一律禁止**只用普通直角折线、单调横线、空白圆圈或通用字符（如 `✦`）敷衍！所有装饰必须围绕我指定的主题形象/IP/意象定制；**严禁在主题包中附带阅读手帐小组件（不要生成 `widgets/*.guanyewidget.json`）**。
2. **分工原则（CSS 为骨架与动效 × 透明底 PNG 贴纸为主体插画 × 具象 SVG 为兜底）**：
   - **若你支持生图/抠图/打包 `.qtheme` 压缩包（强烈推荐）**：请生成一整套统一画风的**真透明背景 PNG 贴纸（RGBA 透明通道，无白底/假棋盘格，主体占画布 80%–90%）**，并全部落地：
     * 全站 \(slotCount) 个图标槽位（含书荒广场 `discoverBooklistPlaza`、AI 知识大脑 `companionKnowledgeBrain`、双人播客 `audioPodcast`、实时字幕 `audioSubtitles`、观页云空间 `settingsCloudSpace`、在线主题广场 `themeOnlineStore`、动效氛围套件 `themeVibeBundle` 等）中核心图标放 `assets/icon_*.png`（`useOriginalColors: true`，设置 Bento 卡片命中自定义图标时会自动去掉异色圆底）；
     * `settingsCard` 支持琉璃微光 Bento 卡片皮肤：主题自带全局壁纸、九宫格、贴图或 `settingsCard.customCSS`/`ornamentCSS` 时，系统宋瓷釉色自动让位、徽章对齐主题主色；
     * `ornamentCSS` / `iconBadgeCSS` / `chapterTitleCSS` / `commentBubbleCSS`（浅深双模）/ `godCommentCSS` 均支持 `background-image: url("data:image/png;base64,..."); background-size: contain; background-repeat: no-repeat;`（气泡可配 `commentStyle.bubbleWidth`/`bubbleHeight`/`bubbleTextOffsetX`/`bubbleTextOffsetY` 精调数字居中）；
     * 启幕动画（`splash/*.guanyesplash`）支持 `<img src="data:image/png;base64,...">` + CSS `@keyframes`；
     * 加载动画（`loader/*.guanyeloader`）首选 `kind: "customSticker"`（透明 PNG `mediaBase64` + `stickerMotion: "bounce"|"pulse"|"spin"`）或 `animatedImage` 透明动图。
   - **若当前仅为纯文本对话（无法输出 PNG）**：请用 **原生 CSS 负责盒模型/玻璃/排版/日夜切换 + 具象主题多层彩色内联 SVG**（画出呼应主题的云朵/樱花/萌宠/折扇/印章/船舵等真实物件，带多层填色与描边，单个 ≤ 12 KB，上限 32 KB，带 `viewBox`、禁 `<script>` 与外链），只输出一个合法 JSON 代码块（无注释、无尾逗号，可直接粘贴导入）。
3. **动态变量（精确拼写）**：`var(--accent)`、`var(--ink)`、`var(--ink-secondary)`、`var(--paper)`。
4. **色彩与对比度**：所有 `*Hex` 使用 `#RRGGBB`，浅色正文对比度 ≥ 7:1、深色正文对比度 ≥ 6:1；必须提供日夜双模配色并开启 `readerPaper.linkPaperColors: true`。
5. **枚举值**：
   - `baseSkin`: \(skins)
   - `chrome.glassStyle`: \(glassStyles)
   - `iconOverrides` 支持全站 \(slotCount) 个槽位（图片放 `assets/` 并设 `useOriginalColors: true`；未画图槽位仅填真实存在的 iOS SF Symbols 名称，省略自动用默认图标）。

## 输出 JSON 模板（Schema v\(ThemePack.schemaVersion)，请严格保持字段名）
```json
{
  "id": "ai-custom-theme",
  "version": \(ThemePack.schemaVersion),
  "name": "主题名称（4-8字）",
  "tagline": "一句话风格简介",
  "isBuiltIn": false,
  "baseSkin": "pureGlass",
  "surfaceTokens": {
    "canvasTint": { "light": "#F2F8FF", "dark": "#0D1726" },
    "glassTint": { "light": "#2B8AE8", "dark": "#6CC0FF" },
    "cardSurface": { "light": "#FFFFFF", "dark": "#15243A" },
    "cardBorder": { "light": "#CFE4FA", "dark": "#264060" },
    "specularHighlightEnabled": true,
    "specularRimIntensity": 0.30
  },
  "chrome": {
    "accentHex": "#2B8AE8",
    "canvasTintHex": "#F2F8FF",
    "cardSurfaceHex": "#FFFFFF",
    "inkPrimaryHex": "#1B334D",
    "cardBorderHex": "#CFE4FA",
    "darkAccentHex": "#6CC0FF",
    "darkCanvasTintHex": "#0D1726",
    "darkCardSurfaceHex": "#15243A",
    "darkInkPrimaryHex": "#E4F1FD",
    "darkCardBorderHex": "#264060",
    "canvasGlowIntensity": 0.45,
    "glassStyle": "regular",
    "cardCornerRadius": 22,
    "cardOpacity": 0.95,
    "settingsCard": {
      "iconBadgeStyle": "glassCircle",
      "iconBadgeCSS": ".icon-badge { background: linear-gradient(135deg, rgba(43, 138, 232, 0.16), rgba(147, 213, 255, 0.08)); border: 1px solid rgba(43, 138, 232, 0.28); border-radius: 12px; color: var(--accent); }\\n.dark .icon-badge { background: linear-gradient(135deg, rgba(108, 192, 255, 0.22), rgba(108, 192, 255, 0.07)); border: 1px solid rgba(108, 192, 255, 0.32); color: var(--accent); }",
      "ornamentCSS": ".card-ornament { width: 46px; height: 32px; background-image: url(\\"data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 64 42'><path d='M16 33h32a10 10 0 0 0 2-19.8A13 13 0 0 0 25 10a10 10 0 0 0-9 23Z' fill='%23EBF6FF' stroke='%236B5648' stroke-width='2.4' stroke-linejoin='round'/><path d='M48 8l2 4 4 2-4 2-2 4-2-4-4-2 4-2Z' fill='%23FFD966'/></svg>\\"); background-size: contain; background-position: center; background-repeat: no-repeat; }",
      "decorationSVG": null,
      "decorationPosition": "topTrailing",
      "customCSS": ".card { border-radius: 22px; border: 0.8px solid rgba(43, 138, 232, 0.20); }\\n.dark .card { border: 0.8px solid rgba(108, 192, 255, 0.24); }"
    }
  },
  "readerPaper": {
    "linkPaperColors": true,
    "lightBackgroundHex": "#F5FAFF",
    "lightTextHex": "#1B334D",
    "darkBackgroundHex": "#0E1826",
    "darkTextHex": "#D9EAF8",
    "dialogueColorHex": "#2B8AE8"
  },
  "commentStyle": {
    "bubbleWidth": 34,
    "bubbleHeight": 24,
    "bubbleTextSize": 10,
    "bubbleTextOffsetX": 0,
    "bubbleTextOffsetY": 1,
    "godCommentMaxLines": 3,
    "godCommentMaxCount": 1
  },
  "headerFooter": {
    "fontSize": 11,
    "opacity": 0.48,
    "chromeStyle": "minimal",
    "headerHeight": 28,
    "footerHeight": 26,
    "progressBarStyle": "glowCapsule",
    "progressBarHeight": 3.5,
    "progressBarCornerRadius": 2.0,
    "progressBarWidthRatio": 0.85,
    "progressBarFillColorHex": "#2B8AE8",
    "progressBarTrackColorHex": "#CFE4FA"
  },
  "chapterTitleCSS": ".chapter-kicker { font-size: 12px; letter-spacing: 2.2px; color: var(--accent); text-align: center; margin-bottom: 6px; }\\n.chapter-title { font-family: kaiti; font-size: 23px; font-weight: 700; text-align: center; color: var(--ink); padding: 6px 14px 44px 14px; background-image: url(\\"data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 180 40'><path d='M72 30h36a8 8 0 0 0 1-15.8A11 11 0 0 0 88 8a9 9 0 0 0-16 22Z' fill='%23EBF6FF' stroke='%236B5648' stroke-width='2' stroke-linejoin='round'/><path d='M90 15l1.8 3.6 3.8 1.6-3.8 1.6-1.8 3.6-1.8-3.6-3.8-1.6 3.8-1.6Z' fill='%23FFD966'/></svg>\\"); background-size: 168px 36px; background-position: bottom center; background-repeat: no-repeat; }",
  "commentBubbleCSS": ".comment-bubble { color: #1B3A57; font-size: 10px; font-weight: 700; background-image: url(\\"data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 56 40'><path d='M12 33h32a10 10 0 0 0 2-19.8A13 13 0 0 0 21 10a10 10 0 0 0-9 23Z' fill='%23EBF6FF' stroke='%236B5648' stroke-width='2.4' stroke-linejoin='round'/></svg>\\"); background-size: 100% 100%; background-repeat: no-repeat; }\\n.dark .comment-bubble { color: #E8F4FF; background-image: url(\\"data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 56 40'><path d='M12 33h32a10 10 0 0 0 2-19.8A13 13 0 0 0 21 10a10 10 0 0 0-9 23Z' fill='%23203A59' stroke='%236CC0FF' stroke-width='2.2' stroke-linejoin='round'/></svg>\\"); }",
  "godCommentCSS": ".god-comment { background: linear-gradient(135deg, rgba(235, 246, 255, 0.94), rgba(255, 255, 255, 0.96)); border: 0.8px solid rgba(43, 138, 232, 0.24); border-radius: 18px; padding: 12px 44px 12px 14px; background-image: url(\\"data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 44 44'><path d='M22 6l4 9 9 4-9 4-4 9-4-9-9-4 9-4Z' fill='%23FFD966' stroke='%236B5648' stroke-width='1.8' stroke-linejoin='round'/></svg>\\"); background-size: 30px 30px; background-position: right bottom; background-repeat: no-repeat; }\\n.dark .god-comment { background: linear-gradient(135deg, rgba(22, 41, 64, 0.94), rgba(15, 29, 46, 0.95)); border: 0.8px solid rgba(108, 192, 255, 0.26); }",
  "bookDetail": {
    "layoutStyle": "bento",
    "introLineLimit": 4,
    "tocPreviewCount": 3,
    "enableAICharacters": true,
    "customCSS": ".bd-page { --layout: bento; --intro-lines: 4; --toc-preview-count: 3; }\\n.bd-card { border-radius: 20px; }\\n.bd-rank-badge { background: rgba(43, 138, 232, 0.14); color: #2B8AE8; }\\n.dark .bd-rank-badge { background: rgba(108, 192, 255, 0.20); color: #6CC0FF; }",
    "htmlTemplate": null,
    "htmlHeight": 220
  }
}
```
（如生成 `.qtheme` 主题包，请把上述 CSS 中的示例 SVG 全部替换为同画风**透明底 PNG 主题贴纸** `data:image/png;base64,...`！）

请描述你想要的主题风格（例如：玉桂狗晴空水彩 / 樱花星夜手账 / 剑来水墨山水 / 草莓奶油猫爪）：
"""
    }

    /// Loads the full bundled `AI_THEME_PROMPT_GUIDE.md` shipped in `Bundle.main`, falling back to
    /// the generated concise prompt when running in environments without app resources.
    static func loadBundledFullGuide(bundle: Bundle = .main) -> String {
        if let url = bundle.url(forResource: "AI_THEME_PROMPT_GUIDE", withExtension: "md"),
           let text = try? String(contentsOf: url, encoding: .utf8),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return text
        }
        return buildGenerationPrompt()
    }

    /// Writes the full AI Theme Prompt Guide to a temporary `.md` file suitable for system Share / Save to Files.
    static func exportGuideMarkdownFile(bundle: Bundle = .main) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("GuanyeAIGuideExport", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = dir.appendingPathComponent("观页-AI主题创作指南.md")
        try loadBundledFullGuide(bundle: bundle).write(to: target, atomically: true, encoding: .utf8)
        return target
    }
}
