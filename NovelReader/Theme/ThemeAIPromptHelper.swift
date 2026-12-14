import Foundation

/// Builds a concise, up-to-date AI Theme Generation Prompt containing the exact `ThemePack` JSON schema
/// and CSS variable specification so users can generate themes with any LLM and paste-import directly.
enum ThemeAIPromptHelper {
    static func buildGenerationPrompt(userStyleHint: String = "请根据我下面描述的风格") -> String {
        let skins = AppSkinKind.allCases.map(\.rawValue).joined(separator: " | ")
        let glassStyles = LiquidGlassMaterialStyle.allCases.map(\.rawValue).joined(separator: " | ")

        return """
你现在是「观页（Guanye）」iOS 阅读器的主题设计师。\(userStyleHint)，为我设计一套完整的日夜双态主题，并**只输出一个合法 JSON 代码块**（可直接粘贴导入观页 App，无需多余解释）。

## 设计要求
1. 所有十六进制颜色必须使用 `#RRGGBB` 格式，并确保日间与夜间正文对比度 ≥ 7:1（WCAG AAA 护眼标准）。
2. `baseSkin` 可选值：\(skins)
3. `chrome.glassStyle` 可选值：\(glassStyles)
4. 可选 CSS 字段（`chapterTitleCSS`、`commentBubbleCSS`、`godCommentCSS`）支持原生变量：`var(--accent)`、`var(--ink)`、`var(--secondary-ink)`、`var(--paper)`。

## 输出 JSON 模板（请严格保持字段名）
```json
{
  "id": "ai-custom-theme",
  "version": \(ThemePack.schemaVersion),
  "name": "主题名称（4-8字）",
  "tagline": "一句话风格简介",
  "isBuiltIn": false,
  "baseSkin": "pureGlass",
  "chrome": {
    "accentHex": "#8C3B2B",
    "canvasTintHex": "#F7F1E6",
    "cardSurfaceHex": "#FBF7F0",
    "inkPrimaryHex": "#2A221B",
    "darkAccentHex": "#D98A6C",
    "darkCanvasTintHex": "#171412",
    "darkCardSurfaceHex": "#221E1B",
    "darkInkPrimaryHex": "#DDD4C7",
    "glassStyle": "regular",
    "cardCornerRadius": 20,
    "cardOpacity": 0.96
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
  "chapterTitleCSS": ".chapter-title { color: var(--accent); letter-spacing: 1px; border-bottom: 1px solid var(--accent); padding-bottom: 6px; }",
  "commentBubbleCSS": ".comment-bubble { background: var(--accent); color: var(--paper); border-radius: 10px; }",
  "godCommentCSS": ".god-comment { border-left: 3px solid var(--accent); background: var(--paper); border-radius: 10px; }"
}
```

请描述你想要的主题风格（例如：青花瓷古风 / 赛博霓虹夜读 / 莫兰迪抹茶护眼 / 胶片暖棕书房）：
"""
    }
}
