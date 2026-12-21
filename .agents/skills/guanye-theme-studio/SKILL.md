---
name: guanye-theme-studio
description: >-
  Real-time theme authoring workflow for the Guanye (观页) iOS reader app via the
  guanye-theme MCP server. Use when the user wants to design, live-preview, tweak,
  upload wallpapers/icons, validate light/dark contrast, or export .qtheme packs
  directly onto their connected iPhone or iPad.
---

# Guanye Live Theme Studio (MCP Workflow)

Use the `guanye-theme` MCP server to design and hot-reload `ThemePack` (Schema v5)
themes live onto the user's iPhone/iPad while they inspect Bookshelf, Book Detail,
Reader, and Settings in real time.

## Prerequisites

1. Ask the user to open **观页 → 设置 → 主题工坊 → AI 实时主题联调** and tap **开启局域网 AI 联调**.
2. Call `guanye_connect(url, token)` with the LAN URL (e.g. `http://192.168.1.x:8765`) and 6-digit pairing token.

## Authoring Procedure

1. **Inspect current state**:
   - Call `guanye_get_theme()` to read the active `ThemePack` JSON and `appearanceMode`.
   - For exact Schema v5 keys (surface tokens, 74 icon slots, CSS box rules, book detail templates), consult [AI_THEME_PROMPT_GUIDE.md](../../../NovelReader/Resources/AI_THEME_PROMPT_GUIDE.md) only when needed.

2. **Design & validate BEFORE pushing**:
   - Always design both **Light** (`canvasTintHex`, `cardSurfaceHex`, `inkPrimaryHex`, `accentHex`, `readerPaper.backgroundHex`, `readerPaper.textHex`) and **Dark** (`darkCanvasTintHex`, `darkCardSurfaceHex`, `darkInkPrimaryHex`, `darkAccentHex`, `readerPaper.darkBackgroundHex`, `readerPaper.darkTextHex`) tokens.
   - Respect the iOS 27 Liquid Glass design rules: crisp canvas contrast, restrained reader prose area, legible accent colors.
   - Run `guanye_validate_theme(pack_json)` first and resolve all WCAG contrast warnings (`>= 4.5:1` text, `>= 3.0:1` accent) before pushing.

3. **Live-patch in small fast iterations**:
   - Push minimal JSON patches via `guanye_apply_theme_patch(patch_json, name=...)`.
   - If the active theme on the phone is built-in, the app automatically forks an editable live draft copy so built-ins are never corrupted.
   - Call `guanye_set_appearance("light")` and `guanye_set_appearance("dark")` so the user can verify both modes live on device.

4. **Optional AI wallpapers, textures & icons**:
   - Generate assets (e.g. via `image-generator` subagent) as local PNG/JPG files.
   - Push each asset directly into the phone's `ThemeAssetStore` and bind live via `guanye_upload_asset(slot, file_path)`:
     - `chrome_bg` / `chrome_dark_bg` — global light / dark wallpaper
     - `reader_bg` / `reader_dark_bg` — reader light / dark paper texture
     - `settings_card_bg` — Settings "外观与主题" card cover thumbnail
     - `icon:<ThemeIconSlotKey>` — individual icon override (e.g. `icon:tabBookshelfActive`)

5. **Finalize & export**:
   - When the user approves the live look, call `guanye_save_theme(name, author)` to persist cleanly on device.
   - If the user wants a shareable archive on Mac, call `guanye_export_qtheme(output_path, name, author)`.
   - Remind the user to turn off **AI 实时主题联调** on their device when finished.
