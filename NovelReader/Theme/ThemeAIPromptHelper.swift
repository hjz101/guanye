import Foundation

/// Builds a concise, up-to-date AI Theme Generation Prompt containing the exact Schema v5 `ThemePack`
/// structure, CSS-first / SVG-auxiliary authoring rules, and verified CSS variable names.
enum ThemeAIPromptHelper {
    static func buildGenerationPrompt(userStyleHint: String = "请根据我下面描述的风格") -> String {
        let skins = AppSkinKind.allCases.map(\.rawValue).joined(separator: " | ")
        let glassStyles = LiquidGlassMaterialStyle.allCases.map(\.rawValue).joined(separator: " | ")
        let slotCount = ThemeIconSlot.allCases.count

        return """
你现在是「观页（Guanye）」iOS 27 液态玻璃阅读器的主题设计师。\(userStyleHint)，为我设计一套完整的日夜双态主题，并**只输出一个合法 JSON 代码块**（可直接粘贴导入观页 App，无需注释与尾逗号）。

## 核心规范（CSS 为优先，SVG 为辅）
1. **以 CSS 为优先**：卡片盒模型（`.card`）、角花纹饰（`ornamentCSS` / `.card-ornament`）、图标底座（`iconBadgeCSS` / `.icon-badge`）、章节标题（`chapterTitleCSS`）、段评气泡（`commentBubbleCSS`）、神评卡片（`godCommentCSS`）全部优先用原生 CSS 实现（支持边框、双线、`linear-gradient`、`border-radius`、`box-shadow`、`::before`/`::after` 符号与 `.dark` / `@media (prefers-color-scheme: dark)`）。
2. **SVG 仅作点缀辅助**：仅在纯 CSS 难以表达的异形曲线/纹饰时使用极简内联 SVG（≤ 4 KB，上限 32 KB，必须带 `viewBox`、禁 `<script>` 与外链），优先嵌入在 CSS 的 `background-image: url("data:image/svg+xml,...")` 中；注意 `ornamentCSS` 优先级高于 `decorationSVG`。
3. **动态变量（精确拼写）**：`var(--accent)`、`var(--ink)`、`var(--ink-secondary)`、`var(--paper)`。
4. **色彩与对比度**：所有 `*Hex` 使用 `#RRGGBB`，浅色正文对比度 ≥ 7:1、深色正文对比度 ≥ 6:1；必须提供日夜双模配色并开启 `readerPaper.linkPaperColors: true`。
5. **枚举值**：
   - `baseSkin`: \(skins)
   - `chrome.glassStyle`: \(glassStyles)
   - `iconOverrides` 支持全站 \(slotCount) 个槽位（仅填真实存在的 iOS SF Symbols 名称，省略的槽位自动使用默认图标）。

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
    "canvasTint": { "light": "#F7F1E6", "dark": "#171412" },
    "glassTint": { "light": "#8C3B2B", "dark": "#D98A6C" },
    "cardSurface": { "light": "#FBF7F0", "dark": "#221E1B" },
    "cardBorder": { "light": "#E5D8C6", "dark": "#332C27" },
    "specularHighlightEnabled": true,
    "specularRimIntensity": 0.28
  },
  "chrome": {
    "accentHex": "#8C3B2B",
    "canvasTintHex": "#F7F1E6",
    "cardSurfaceHex": "#FBF7F0",
    "inkPrimaryHex": "#2A221B",
    "cardBorderHex": "#E5D8C6",
    "darkAccentHex": "#D98A6C",
    "darkCanvasTintHex": "#171412",
    "darkCardSurfaceHex": "#221E1B",
    "darkInkPrimaryHex": "#DDD4C7",
    "darkCardBorderHex": "#332C27",
    "canvasGlowIntensity": 0.4,
    "glassStyle": "regular",
    "cardCornerRadius": 20,
    "cardOpacity": 0.96,
    "settingsCard": {
      "iconBadgeStyle": "tintedRounded",
      "iconBadgeCSS": ".icon-badge { background: linear-gradient(135deg, rgba(140, 59, 43, 0.16), rgba(140, 59, 43, 0.05)); border: 1px solid rgba(140, 59, 43, 0.28); border-radius: 10px; color: var(--accent); }\n.dark .icon-badge { background: linear-gradient(135deg, rgba(217, 138, 108, 0.20), rgba(217, 138, 108, 0.06)); border: 1px solid rgba(217, 138, 108, 0.30); color: var(--accent); }",
      "ornamentCSS": ".card-ornament { width: 18px; height: 18px; border-top: 1.8px solid var(--accent); border-right: 1.8px solid var(--accent); opacity: 0.55; }",
      "decorationSVG": null,
      "decorationPosition": "topTrailing",
      "customCSS": ".card { border-radius: 20px; border: 0.8px solid rgba(140, 59, 43, 0.18); }\n.dark .card { border: 0.8px solid rgba(217, 138, 108, 0.20); }"
    }
  },
  "readerPaper": {
    "linkPaperColors": true,
    "lightBackgroundHex": "#F6EFE2",
    "lightTextHex": "#2A231C",
    "darkBackgroundHex": "#161412",
    "darkTextHex": "#D8D0C3",
    "texture": "xuanPaper",
    "textureIntensity": 0.28,
    "dialogueColorHex": "#8C3B2B"
  },
  "chapterTitleCSS": ".chapter-kicker { font-size: 12px; letter-spacing: 2px; color: var(--accent); text-align: center; margin-bottom: 6px; }\n.chapter-title { font-family: songti; font-size: 24px; font-weight: 700; text-align: center; color: var(--ink); padding: 6px 12px 10px 12px; border-bottom: 1.5px double var(--accent); }",
  "commentBubbleCSS": ".comment-bubble { background: rgba(140, 59, 43, 0.12); color: var(--accent); border: 0.8px solid rgba(140, 59, 43, 0.30); border-radius: 999px; padding: 2px 7px; font-size: 12px; font-weight: 600; }\n.dark .comment-bubble { background: rgba(217, 138, 108, 0.16); border: 0.8px solid rgba(217, 138, 108, 0.34); }",
  "godCommentCSS": ".god-comment { border-left: 2.5px solid var(--accent); background: rgba(140, 59, 43, 0.07); border-radius: 12px; padding: 10px 12px; }\n.dark .god-comment { background: rgba(217, 138, 108, 0.09); }"
}
```

请描述你想要的主题风格（例如：青花瓷古风 / 赛博霓虹夜读 / 莫兰迪抹茶护眼 / 胶片暖棕书房）：
"""
    }
}
