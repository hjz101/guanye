# 小鲤鱼历险记主题包

一套按 `docs/AI_THEME_PROMPT_GUIDE.md` 的 Schema v4 制作的可导入主题，主视觉取材于水下冒险、泡泡、珊瑚、海藻与“鲤跃龙门”。这是非官方同人风格设计；图片、图标、动画、环境声和预览图均为本仓库内程序绘制/合成，不含剧照、官方标志或外链素材。

## 素材一览

- `theme.json`：双模 UI / 阅读配色、排版、章节标题、评论卡片和 40 个图标槽位。
- `assets/ocean_light.png` / `ocean_dark.png`：浅色与深色水下壁纸，含原创小鲤鱼与龙门。
- `assets/paper_light.png` / `paper_dark.png`：可平铺的气泡水纹纸张底纹。
- `assets/icon_*.png`：透明鲤鱼、龙门、泡泡、海浪、珊瑚图标。
- `ambient/underwater_glimmer.wav`：18 秒原创程序合成、可循环的柔和水底环境声，无语音或采样素材。
- `splash/dragon_gate.guanyesplash`：离线 SVG/CSS 启动动效包（包内名称“鲤跃龙门”）。
- `loader/bubble_cruise.guanyeloader`：离线 CSS/SVG 加载动效包（包内名称“泡泡巡游”）。
- `widgets/adventure_journal.guanyewidget.json`：显示真实阅读统计的手帐小组件（显示名“今日冒险日志”）。
- `主题展示.png`：主视觉、配色与素材内容总览。

## 导入与再生成

直接导入同目录的 `小鲤鱼历险记.qtheme`；也可在「外观与主题」导入 `theme.json`，但单独导入 JSON 不会带入配套图片、动效、环境音和 Widget。

如需调整绘图参数，可运行：

```sh
swift Themes/LittleCarpAdventure/generate_assets.swift
```

重新生成素材后，从 `Themes/LittleCarpAdventure` 目录用 ZIP 工具把 `theme.json`、`bundle.json`、`assets/`、`ambient/`、`splash/`、`loader/`、`widgets/` 打成 `.qtheme`。`generate_assets.swift` 与 `README.md` 不必放进包内。
