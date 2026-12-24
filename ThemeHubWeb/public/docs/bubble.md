# 观页（Guanye）段评气泡 AI 生成与创作文档

> 严格对照观页源码编写：`ReaderCSSStyleSheet`、`ExternalStylesImporter`、`ThemeAssetLibrary`、`commentBubbleCSS` 与 `commentStyle`。
> 生成后的 `.css` / `.styles` / `.json` / `.svg` 文件可直接上传至观页主题广场「气泡」分类，并在观页 App 内一键导入主题素材库。

---

## 一、一键复制给 AI 的提示词

````markdown
你是「观页（Guanye）」iOS 阅读器的段评气泡视觉设计师。
请根据我指定的风格，为我设计一套**浅色 / 深色双模适配**的段评气泡样式，直接输出一个可保存为 `.css`（或 `.svg`）的代码块。

【我的气泡风格需求】
[在这里写你的风格，例如：软萌云朵猫耳气泡，浅色为奶白描边淡蓝云朵，深色为夜空深蓝星光描边]

【硬性视觉与源码规则】
1. **严禁单调纯色椭圆敷衍**：气泡必须体现我描述的主题造型（异形云朵、花瓣、猫爪、竹简印牌、胶片票根、水彩对话泡等）。
2. **输出格式二选一**：
   - **推荐 `.css`（浅深双模完整样式）**：必须包含 `.comment-bubble { ... }` 与 `.dark .comment-bubble { ... }` 两条规则；
   - **纯矢量 `.svg`**：输出单个带 `viewBox` 的 `<svg xmlns="http://www.w3.org/2000/svg" ...>`，禁 `<script>` / `<foreignObject>` / 外链。
3. **透明贴纸与 SVG 背景规则**：
   - 支持 `background-image: url("data:image/png;base64,...")`（透明底 PNG，建议 `128×96` – `192×140`，`8–28 KB`）或 `background-image: url("data:image/svg+xml,<svg ...>...</svg>")`（单个 SVG ≤ `12 KB`，上限 `32 KB`，带 `viewBox`，`#` 须写成 `%23`）；
   - 必须写 `background-size: 100% 100%; background-repeat: no-repeat;`（或配合 `svg-cap-insets: 上 右 下 左;` 做九宫格保护边拉伸，防止数字变宽时圆角变形）；
   - 气泡中心必须留出干净空白区容纳段评数字（如 `12` / `99+`），并用 `width` / `height` / `font-size` / `text-offset-x` / `text-offset-y` 确保数字居中清晰可读。
4. **对比度与 CSS 变量**：
   - 可用变量：`var(--accent)`、`var(--ink)`、`var(--ink-secondary)`、`var(--paper)`、`currentColor`；
   - 浅色与深色下数字颜色必须与气泡底色保持清晰对比度（≥ 4.5:1），避免暗底暗字或亮底亮字。
5. 只输出最终可直接保存上传的代码，不要夹杂注释说明或无效属性。
````

---

## 二、支持的上传格式与导入位置

| 文件格式 | 说明 | 观页 App 一键安装位置 |
| :--- | :--- | :--- |
| **`.css`**（推荐） | 原生段评气泡样式表，支持 `.comment-bubble` 与 `.dark .comment-bubble` 双模覆盖 | 自动入库至 **主题素材库 → CSS 样式（段评气泡作用域）** |
| **`.styles` / `.json`** | 多规则样式集合（自动按规则拆分为多条气泡预设入库） | 自动入库至 **主题素材库 → CSS 样式（段评气泡作用域）** |
| **`.svg`** | 独立矢量气泡图形（需含 `<svg>` 根节点与 `viewBox`） | 自动入库至 **主题素材库 → 矢量素材** |

> 上传大小上限：`5 MB`（推荐轻量化在 `50 KB` 以内，滚动阅读更流畅）。

---

## 三、受支持的 CSS 选择器与属性白名单

### 3.1 选择器
- `.comment-bubble`（或裸声明）：浅色模式默认样式
- `.dark .comment-bubble` 或 `@media (prefers-color-scheme: dark) { .comment-bubble { ... } }`：深色模式覆盖
- `.comment-bubble::before` / `.comment-bubble::after`：支持 `content: "...";` 与 `color: ...;`（如在数字两侧加轻量符号）

### 3.2 属性白名单
- **颜色**：`color`、`background`、`background-color`、`linear-gradient(...)`、`opacity`
- **贴纸 / SVG 底图**：`background-image`（`data:image/png;base64,...` / `data:image/webp;base64,...` / `data:image/svg+xml,...`）、`background-size`、`background-position`、`background-repeat`、`svg-cap-insets`
- **尺寸与文字居中微调**：`width`（`10–160pt`）、`min-width`、`height`（`10–120pt`）、`min-height`、`font-size`（`6–36pt`）、`font-weight`、`font-family`、`letter-spacing`、`text-offset-x`（`-36–36pt`）、`text-offset-y`（`-36–36pt`）、`vertical-align`、`transform`（`scale` / `translate`）
- **盒模型与描边**：`border`、`border-width`、`border-color`、`border-style`、`border-radius`（`999px` 自动胶囊）、`padding`、`margin`、`box-shadow`

---

## 四、可直接上传的 `.css` 完整示例

### 示例 A：双模具象云朵异形气泡（SVG Data URI）

```css
.comment-bubble {
  width: 36px;
  height: 26px;
  color: #1B3A57;
  font-size: 10px;
  font-weight: 700;
  text-offset-x: 0;
  text-offset-y: 2;
  background-image: url("data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 64 46'><path d='M14 38h36a11 11 0 0 0 2-21.8A14 14 0 0 0 24 12a11 11 0 0 0-10 26Z' fill='%23EDF6FF' stroke='%236B5648' stroke-width='2.4' stroke-linejoin='round'/><circle cx='50' cy='10' r='3' fill='%23FFD966'/></svg>");
  background-size: 100% 100%;
  background-repeat: no-repeat;
}

.dark .comment-bubble {
  color: #E8F4FF;
  background-image: url("data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 64 46'><path d='M14 38h36a11 11 0 0 0 2-21.8A14 14 0 0 0 24 12a11 11 0 0 0-10 26Z' fill='%23203A59' stroke='%236CC0FF' stroke-width='2.2' stroke-linejoin='round'/><circle cx='50' cy='10' r='3' fill='%23FFE082'/></svg>");
  background-size: 100% 100%;
  background-repeat: no-repeat;
}
```

### 示例 B：国风朱砂印章玻璃气泡（纯 CSS 零图片）

```css
.comment-bubble {
  min-width: 24px;
  height: 20px;
  padding: 2px 7px;
  color: #B43E32;
  font-size: 10px;
  font-weight: 700;
  background: linear-gradient(135deg, rgba(180, 62, 50, 0.14), rgba(255, 245, 240, 0.9));
  border: 1px solid rgba(180, 62, 50, 0.42);
  border-radius: 6px;
}

.dark .comment-bubble {
  color: #F4A298;
  background: linear-gradient(135deg, rgba(224, 107, 92, 0.24), rgba(40, 24, 24, 0.86));
  border: 1px solid rgba(224, 107, 92, 0.45);
}
```

---

## 五、发布前自检清单

1. SVG 内联 URL 中所有 `#` 均已转义为 `%23`，且未含 `<script>`、`<foreignObject>` 或外链图片。
2. 透明 PNG 贴纸具备真 Alpha 透明通道（无白底/假棋盘格）。
3. 浅色与深色模式都已编写，评论数字 `1`、`28`、`99+` 在气泡内清晰居中不被图案遮挡。
