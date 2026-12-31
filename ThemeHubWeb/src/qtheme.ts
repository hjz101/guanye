import type { PreviewManifest, ResourceKind } from "./api";

export interface ResourceKindInfo {
  key: ResourceKind;
  label: string;
  shortLabel: string;
  dropzoneTitle: string;
  dropzoneHint: string;
  defaultTag: string;
  namePlaceholder: string;
  taglinePlaceholder: string;
  defaultAccent: string;
}

export const RESOURCE_KINDS: readonly ResourceKindInfo[] = [
  {
    key: "theme",
    label: "完整主题",
    shortLabel: "主题",
    dropzoneTitle: "点击选择 .qtheme 主题包（上限 25 MB）",
    dropzoneHint: "支持 .qtheme / .zip 完整包或主题清单 .json，自动解析名称与色板",
    defaultTag: "清朗极简",
    namePlaceholder: "例如：寒梅映雪",
    taglinePlaceholder: "宣纸红梅 · 浅深双模液态玻璃",
    defaultAccent: "#B43E32",
  },
  {
    key: "bubble",
    label: "气泡",
    shortLabel: "气泡",
    dropzoneTitle: "点击选择段评气泡文件（上限 5 MB）",
    dropzoneHint: "支持 .css / .styles / .json / .svg 气泡样式与矢量素材",
    defaultTag: "气泡",
    namePlaceholder: "例如：云朵耳段评气泡",
    taglinePlaceholder: "手绘透明云朵异形气泡 · 浅深双模适配",
    defaultAccent: "#3B82F6",
  },
  {
    key: "widget",
    label: "手帐小组件",
    shortLabel: "手帐小组件",
    dropzoneTitle: "点击选择手帐小组件文件（上限 5 MB）",
    dropzoneHint: "支持从观页导出的 .guanyewidget / .guanyewidget.json / .json",
    defaultTag: "手帐小组件",
    namePlaceholder: "例如：书斋每日打卡签",
    taglinePlaceholder: "阅读时长与连续打卡进度卡片",
    defaultAccent: "#2A7B5F",
  },
  {
    key: "bookDetail",
    label: "书籍详情页",
    shortLabel: "书籍详情页",
    dropzoneTitle: "点击选择书籍详情页模板（上限 5 MB）",
    dropzoneHint: "支持 .guanyedetail / .guanyedetail.json 或详情页模板 .json",
    defaultTag: "书籍详情页",
    namePlaceholder: "例如：古籍函套详情卡",
    taglinePlaceholder: "竖排书签头图 · 玻璃卡片详情布局",
    defaultAccent: "#8B5CF6",
  },
];

export function resourceKindInfo(kind: ResourceKind | undefined): ResourceKindInfo {
  return RESOURCE_KINDS.find((k) => k.key === kind) ?? RESOURCE_KINDS[0];
}

export interface ParsedResourceMetadata {
  name: string;
  tagline: string;
  baseSkin: string;
  accentHex: string;
  canvasLightHex: string;
  canvasDarkHex: string;
  schemaVersion: number;
  summaryNote: string;
  fileExt: string;
  previewManifest?: PreviewManifest;
}

function stripMarkdownFences(raw: string): string {
  const trimmed = raw.trim();
  const match = trimmed.match(/^```(?:json|css|svg|styles)?\s*\n([\s\S]*?)\n```$/i);
  return match ? match[1].trim() : trimmed;
}

function stripKnownExt(fileName: string): string {
  return fileName
    .replace(/\.(qtheme|guanyewidget\.json|guanyedetail\.json|guanyewidget|guanyedetail|styles|css|svg|json|zip)$/i, "")
    .trim();
}

function isZipMagic(bytes: Uint8Array): boolean {
  return (
    bytes.byteLength >= 4 &&
    bytes[0] === 0x50 &&
    bytes[1] === 0x4b &&
    (bytes[2] === 0x03 || bytes[2] === 0x05) &&
    (bytes[3] === 0x04 || bytes[3] === 0x06)
  );
}

const MAX_THEME_ARCHIVE_BYTES = 25 * 1024 * 1024; // 25 MB
const MAX_OTHER_RESOURCE_BYTES = 5 * 1024 * 1024; // 5 MB
const MAX_EXTRACTED_THEME_JSON_BYTES = 2 * 1024 * 1024; // 2 MB

/**
 * Extracts `theme.json` from a `.qtheme` ZIP archive using the standard
 * `DecompressionStream("deflate-raw")` API with strict bounds & 2 MB output cap.
 */
export async function extractThemeJsonFromZip(bytes: Uint8Array): Promise<string> {
  if (bytes.byteLength < 22) {
    throw new Error("无效的 ZIP / .qtheme 归档结构");
  }
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const minOffset = Math.max(0, bytes.byteLength - 65557);
  let eocdOffset = -1;
  for (let i = bytes.byteLength - 22; i >= minOffset; i--) {
    if (view.getUint32(i, true) === 0x06054b50) {
      eocdOffset = i;
      break;
    }
  }
  if (eocdOffset < 0) {
    throw new Error("无效的 ZIP / .qtheme 归档结构");
  }

  const totalEntries = view.getUint16(eocdOffset + 10, true);
  const cdSize = view.getUint32(eocdOffset + 12, true);
  let offset = view.getUint32(eocdOffset + 16, true);
  if (offset > eocdOffset || offset + cdSize > eocdOffset) {
    throw new Error("主题包 ZIP 目录索引越界或已损坏");
  }
  const decoder = new TextDecoder();

  for (let i = 0; i < totalEntries; i++) {
    if (offset + 46 > eocdOffset || view.getUint32(offset, true) !== 0x02014b50) {
      throw new Error("主题包 ZIP 目录项已损坏");
    }
    const method = view.getUint16(offset + 10, true);
    const compSize = view.getUint32(offset + 20, true);
    const nameLen = view.getUint16(offset + 28, true);
    const extraLen = view.getUint16(offset + 30, true);
    const commentLen = view.getUint16(offset + 32, true);
    const localHeaderOffset = view.getUint32(offset + 42, true);
    if (offset + 46 + nameLen + extraLen + commentLen > eocdOffset) {
      throw new Error("主题包 ZIP 文件名越界");
    }
    const entryName = decoder.decode(bytes.subarray(offset + 46, offset + 46 + nameLen));
    offset += 46 + nameLen + extraLen + commentLen;

    if (entryName === "theme.json" || entryName.toLowerCase().endsWith("/theme.json")) {
      if (
        localHeaderOffset < 0 ||
        localHeaderOffset + 30 > bytes.byteLength ||
        view.getUint32(localHeaderOffset, true) !== 0x04034b50
      ) {
        throw new Error("主题包 ZIP 本地数据头偏移越界或已损坏");
      }
      const localNameLen = view.getUint16(localHeaderOffset + 26, true);
      const localExtraLen = view.getUint16(localHeaderOffset + 28, true);
      const dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen;
      if (dataStart < 0 || compSize < 0 || dataStart + compSize > bytes.byteLength) {
        throw new Error("主题包 ZIP 数据区间越界或已损坏");
      }
      const slice = bytes.subarray(dataStart, dataStart + compSize);
      if (method === 0) {
        if (compSize > MAX_EXTRACTED_THEME_JSON_BYTES) {
          throw new Error("theme.json 解压体积超过 2 MB 安全上限");
        }
        return decoder.decode(slice);
      }
      if (method === 8) {
        const ds = new DecompressionStream("deflate-raw");
        const stream = new Blob([new Uint8Array(slice)]).stream().pipeThrough(ds);
        const reader = stream.getReader();
        const chunks: Uint8Array[] = [];
        let total = 0;
        try {
          while (true) {
            const { done, value } = await reader.read();
            if (done) break;
            if (value && value.byteLength > 0) {
              total += value.byteLength;
              if (total > MAX_EXTRACTED_THEME_JSON_BYTES) {
                await reader.cancel().catch(() => {});
                throw new Error("theme.json 解压体积超过 2 MB 安全上限");
              }
              chunks.push(value);
            }
          }
        } finally {
          try {
            reader.releaseLock();
          } catch {
            // ignore
          }
        }
        const merged = new Uint8Array(total);
        let pos = 0;
        for (const chunk of chunks) {
          merged.set(chunk, pos);
          pos += chunk.byteLength;
        }
        return decoder.decode(merged);
      }
      throw new Error(`不支持的压缩方式 (${method})`);
    }
  }
  throw new Error("压缩包内未找到 theme.json，请确认是从观页导出的 .qtheme 主题包");
}

function pickHex(candidates: unknown[], fallback: string): string {
  for (const c of candidates) {
    if (typeof c === "string" && /^#[0-9a-fA-F]{6,8}$/.test(c.trim())) {
      return c.trim().slice(0, 7).toUpperCase();
    }
  }
  return fallback;
}

function isNonEmptyAssetName(v: unknown): boolean {
  return typeof v === "string" && v.trim().length > 0;
}

function pickSurfaceToken(surfaceTokens: Record<string, unknown>, key: string, mode: "light" | "dark"): unknown {
  const token = surfaceTokens[key];
  if (token && typeof token === "object" && !Array.isArray(token)) {
    return (token as Record<string, unknown>)[mode];
  }
  return undefined;
}

export function parseThemeObject(
  parsed: Record<string, unknown>,
  file: { name: string; size: number },
  fileExt: string
): ParsedResourceMetadata {
  const name = typeof parsed.name === "string" && parsed.name.trim() ? parsed.name.trim() : stripKnownExt(file.name);
  const tagline = typeof parsed.tagline === "string" ? parsed.tagline.trim() : "";
  const baseSkin = typeof parsed.baseSkin === "string" ? parsed.baseSkin : "pureGlass";
  const schemaVersion = typeof parsed.version === "number" ? parsed.version : 5;
  const chrome =
    parsed.chrome && typeof parsed.chrome === "object" && !Array.isArray(parsed.chrome)
      ? (parsed.chrome as Record<string, unknown>)
      : {};
  const surfaceTokens =
    parsed.surfaceTokens && typeof parsed.surfaceTokens === "object" && !Array.isArray(parsed.surfaceTokens)
      ? (parsed.surfaceTokens as Record<string, unknown>)
      : {};
  const readerPaper =
    parsed.readerPaper && typeof parsed.readerPaper === "object" && !Array.isArray(parsed.readerPaper)
      ? (parsed.readerPaper as Record<string, unknown>)
      : {};
  const iconOverrides =
    parsed.iconOverrides && typeof parsed.iconOverrides === "object" && !Array.isArray(parsed.iconOverrides)
      ? (parsed.iconOverrides as Record<string, unknown>)
      : {};
  const iconCount = Object.keys(iconOverrides).length;
  const assets =
    parsed.assets && typeof parsed.assets === "object" && !Array.isArray(parsed.assets)
      ? (parsed.assets as Record<string, unknown>)
      : {};

  const tabOverridesRaw = chrome.tabWallpaperOverrides;
  const hasTabOverrideWallpaper =
    Boolean(tabOverridesRaw && typeof tabOverridesRaw === "object" && !Array.isArray(tabOverridesRaw)) &&
    Object.values(tabOverridesRaw as Record<string, unknown>).some((ov) => {
      if (!ov || typeof ov !== "object" || Array.isArray(ov)) return false;
      const rec = ov as Record<string, unknown>;
      return (
        isNonEmptyAssetName(rec.lightImageFilename) ||
        isNonEmptyAssetName(rec.darkImageFilename) ||
        isNonEmptyAssetName(rec.backgroundImageFilename) ||
        isNonEmptyAssetName(rec.imageFilename)
      );
    });

  const hasWallpaper =
    isNonEmptyAssetName(chrome.backgroundImageFilename) ||
    isNonEmptyAssetName(chrome.darkBackgroundImageFilename) ||
    isNonEmptyAssetName(chrome.landscapeBackgroundImageFilename) ||
    isNonEmptyAssetName(chrome.darkLandscapeBackgroundImageFilename) ||
    hasTabOverrideWallpaper ||
    isNonEmptyAssetName(readerPaper.lightImageFilename) ||
    isNonEmptyAssetName(readerPaper.darkImageFilename) ||
    isNonEmptyAssetName(readerPaper.backgroundImageFilename) ||
    isNonEmptyAssetName(readerPaper.darkBackgroundImageFilename) ||
    isNonEmptyAssetName(assets.lightHomeBackground) ||
    isNonEmptyAssetName(assets.darkHomeBackground) ||
    isNonEmptyAssetName(assets.globalBackground) ||
    isNonEmptyAssetName(assets.lightGlobalBackground);

  const surfaceLightCanvas = pickSurfaceToken(surfaceTokens, "canvasTint", "light");
  const surfaceDarkCanvas = pickSurfaceToken(surfaceTokens, "canvasTint", "dark");
  const surfaceLightCard = pickSurfaceToken(surfaceTokens, "cardSurface", "light");
  const surfaceDarkCard = pickSurfaceToken(surfaceTokens, "cardSurface", "dark");

  const accentHex = pickHex([chrome.accentHex, chrome.lightAccentHex, chrome.darkAccentHex], "#B43E32");
  const canvasLightHex = pickHex(
    [
      surfaceLightCanvas,
      chrome.canvasTintHex,
      chrome.lightCanvasTopHex,
      readerPaper.lightBackgroundHex,
      readerPaper.backgroundHex,
    ],
    "#F7F5F0"
  );
  const canvasDarkHex = pickHex(
    [surfaceDarkCanvas, chrome.darkCanvasTintHex, chrome.darkCanvasTopHex, readerPaper.darkBackgroundHex],
    "#141518"
  );
  const previewManifest: PreviewManifest = {
    lightBg: canvasLightHex,
    lightPaper: pickHex(
      [
        readerPaper.lightBackgroundHex,
        readerPaper.backgroundHex,
        surfaceLightCard,
        chrome.cardSurfaceHex,
        chrome.lightCardSurfaceHex,
      ],
      canvasLightHex
    ),
    lightInk: pickHex(
      [
        readerPaper.lightTextHex,
        chrome.inkPrimaryHex,
        readerPaper.textHex,
        readerPaper.lightInkHex,
        chrome.lightInkPrimaryHex,
      ],
      "#1F1D1A"
    ),
    lightAccent: accentHex,
    darkBg: canvasDarkHex,
    darkPaper: pickHex(
      [readerPaper.darkBackgroundHex, surfaceDarkCard, chrome.darkCardSurfaceHex],
      canvasDarkHex
    ),
    darkInk: pickHex(
      [readerPaper.darkTextHex, chrome.darkInkPrimaryHex, readerPaper.darkInkHex],
      "#ECEAE4"
    ),
    darkAccent: pickHex([chrome.darkAccentHex, chrome.accentHex, chrome.lightAccentHex, accentHex], accentHex),
    iconCount,
    hasWallpaper,
  };

  return {
    name,
    tagline,
    baseSkin,
    accentHex,
    canvasLightHex,
    canvasDarkHex,
    schemaVersion,
    fileExt,
    previewManifest,
    summaryNote: `已解析 ${file.name}（${formatBytes(file.size)} · Schema v${schemaVersion} · ${iconCount} 个自定义图标槽位）`,
  };
}

export async function parseResourceFile(file: File, kind: ResourceKind): Promise<ParsedResourceMetadata> {
  const lower = file.name.trim().toLowerCase();
  if (lower.endsWith(".yuejingtheme")) {
    throw new Error("暂不支持 .yuejingtheme 外站格式，请上传观页 .qtheme / 气泡 / 手帐小组件 / 书籍详情页文件");
  }
  if (file.size < 12) {
    throw new Error("所选文件为空或已损坏");
  }
  if (kind === "theme") {
    if (file.size > MAX_THEME_ARCHIVE_BYTES) {
      throw new Error("主题包超过 25 MB 大小上限");
    }
  } else if (file.size > MAX_OTHER_RESOURCE_BYTES) {
    throw new Error("该分类资源不能超过 5 MB");
  }

  const bytes = new Uint8Array(await file.arrayBuffer());
  if (bytes.byteLength < 12) {
    throw new Error("所选文件为空或已损坏");
  }

  if (kind === "theme") {
    if (bytes.byteLength > MAX_THEME_ARCHIVE_BYTES) {
      throw new Error("主题包超过 25 MB 大小上限");
    }
    if (isZipMagic(bytes)) {
      const raw = await extractThemeJsonFromZip(bytes);
      let parsed: Record<string, unknown>;
      try {
        parsed = JSON.parse(raw) as Record<string, unknown>;
      } catch {
        throw new Error("主题包内 theme.json 格式无效");
      }
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
        throw new Error("主题包内 theme.json 结构无效");
      }
      return parseThemeObject(parsed, file, "qtheme");
    }
    const text = stripMarkdownFences(new TextDecoder().decode(bytes));
    let parsed: Record<string, unknown>;
    try {
      parsed = JSON.parse(text) as Record<string, unknown>;
    } catch {
      throw new Error("无法识别该主题文件，请选择观页 .qtheme / .zip 主题包或主题清单 .json");
    }
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      throw new Error("主题清单 JSON 格式无效");
    }
    if ("engine" in parsed && !("chrome" in parsed) && !("readerPaper" in parsed)) {
      throw new Error("检测到这是手帐小组件文件，请先将上方分类切换为「手帐小组件」");
    }
    if ((parsed.format === "guanye.bookDetailTemplate.v1" || "layoutStyle" in parsed) && !("chrome" in parsed)) {
      throw new Error("检测到这是书籍详情页模板，请先将上方分类切换为「书籍详情页」");
    }
    if (!("chrome" in parsed || "readerPaper" in parsed || "baseSkin" in parsed || "surfaceTokens" in parsed)) {
      throw new Error("JSON 中未包含观页主题字段（chrome / readerPaper / baseSkin）");
    }
    return parseThemeObject(parsed, file, "json");
  }

  if (bytes.byteLength > MAX_OTHER_RESOURCE_BYTES) {
    throw new Error("该分类资源不能超过 5 MB");
  }
  if (isZipMagic(bytes)) {
    throw new Error("检测到这是压缩包（如 .qtheme），如为完整主题请切换分类为「完整主题」；否则请上传解压后的 .css / .json / .svg 文件");
  }
  const text = stripMarkdownFences(new TextDecoder().decode(bytes));
  const info = resourceKindInfo(kind);
  const fallbackName = stripKnownExt(file.name) || info.label;

  if (kind === "bubble") {
    if (lower.endsWith(".svg") || /^<svg[\s>]/i.test(text)) {
      if (!/<svg[\s>]/i.test(text)) {
        throw new Error("SVG 气泡文件缺少 <svg> 标签");
      }
      return {
        name: fallbackName,
        tagline: "SVG 异形段评气泡素材",
        baseSkin: "bubble",
        accentHex: info.defaultAccent,
        canvasLightHex: "#F5F8FF",
        canvasDarkHex: "#151926",
        schemaVersion: 5,
        fileExt: "svg",
        summaryNote: `已校验 SVG 气泡素材 ${file.name}（${formatBytes(file.size)}）`,
      };
    }
    if (text.startsWith("{") || text.startsWith("[")) {
      let parsed: unknown;
      try {
        parsed = JSON.parse(text);
      } catch {
        throw new Error("气泡 JSON / .styles 格式不合法");
      }
      const obj = (Array.isArray(parsed) ? parsed[0] : parsed) as Record<string, unknown> | undefined;
      const name = typeof obj?.name === "string" && obj.name.trim() ? obj.name.trim() : fallbackName;
      const ext = lower.endsWith(".styles") ? "styles" : "json";
      return {
        name,
        tagline: typeof obj?.tagline === "string" ? obj.tagline.trim() : "段评气泡样式预设",
        baseSkin: "bubble",
        accentHex: info.defaultAccent,
        canvasLightHex: "#F5F8FF",
        canvasDarkHex: "#151926",
        schemaVersion: 5,
        fileExt: ext,
        summaryNote: `已校验气泡样式包 ${file.name}（${formatBytes(file.size)} · .${ext}）`,
      };
    }
    if (text.includes("{") && text.includes("}")) {
      const ext = lower.endsWith(".styles") ? "styles" : "css";
      return {
        name: fallbackName,
        tagline: "自定义段评气泡 CSS 样式",
        baseSkin: "bubble",
        accentHex: info.defaultAccent,
        canvasLightHex: "#F5F8FF",
        canvasDarkHex: "#151926",
        schemaVersion: 5,
        fileExt: ext,
        summaryNote: `已校验气泡 CSS ${file.name}（${formatBytes(file.size)} · .${ext}）`,
      };
    }
    throw new Error("未检测到有效的气泡样式规则（支持 .css / .styles / .json / .svg）");
  }

  if (kind === "widget") {
    let parsed: Record<string, unknown>;
    try {
      parsed = JSON.parse(text) as Record<string, unknown>;
    } catch {
      throw new Error("手帐小组件必须是合法的 JSON 文件（.guanyewidget / .guanyewidget.json / .json）");
    }
    if (
      !parsed ||
      typeof parsed !== "object" ||
      Array.isArray(parsed) ||
      !("engine" in parsed || "blocks" in parsed || "htmlTemplate" in parsed || "widget" in parsed || "kind" in parsed)
    ) {
      throw new Error("未识别到观页手帐小组件结构（需含 engine / blocks / htmlTemplate 之一）");
    }
    const inner = (parsed.widget && typeof parsed.widget === "object" ? parsed.widget : parsed) as Record<string, unknown>;
    const name = typeof inner.name === "string" && inner.name.trim() ? inner.name.trim() : fallbackName;
    const tagline =
      (typeof inner.subtitle === "string" && inner.subtitle.trim()) ||
      (typeof inner.tagline === "string" && inner.tagline.trim()) ||
      (typeof inner.description === "string" && inner.description.trim()) ||
      "观页阅读手帐小组件";
    return {
      name,
      tagline,
      baseSkin: "widget",
      accentHex: pickHex([inner.accentHex, inner.tintHex], info.defaultAccent),
      canvasLightHex: "#F2F8F5",
      canvasDarkHex: "#131F1B",
      schemaVersion: 5,
      fileExt: "guanyewidget.json",
      summaryNote: `已解析手帐小组件 ${file.name}（${formatBytes(file.size)}）`,
    };
  }

  // kind === "bookDetail"
  let parsed: unknown;
  try {
    parsed = JSON.parse(text);
  } catch {
    throw new Error("书籍详情页模板必须是合法的 JSON 文件（.guanyedetail.json / .json）");
  }
  const isDetailObj = (o: unknown): o is Record<string, unknown> => {
    if (!o || typeof o !== "object" || Array.isArray(o)) return false;
    const d = o as Record<string, unknown>;
    if ("chrome" in d || "readerPaper" in d || "baseSkin" in d || "surfaceTokens" in d) return false;
    return (
      d.format === "guanye.bookDetailTemplate.v1" ||
      "config" in d ||
      "customCSS" in d ||
      "htmlTemplate" in d ||
      "layoutStyle" in d
    );
  };
  let list: Record<string, unknown>[] = [];
  if (Array.isArray(parsed)) {
    list = parsed.filter(isDetailObj);
  } else if (parsed && typeof parsed === "object") {
    const obj = parsed as Record<string, unknown>;
    if (Array.isArray(obj.templates)) list = obj.templates.filter(isDetailObj);
    else if (Array.isArray(obj.bookDetailTemplates)) list = obj.bookDetailTemplates.filter(isDetailObj);
    else if (isDetailObj(obj)) list = [obj];
  }
  if (list.length === 0) {
    throw new Error("未识别到书籍详情页模板字段（需含 config / customCSS / htmlTemplate / layoutStyle 之一）");
  }
  const first = list[0];
  const name = typeof first.name === "string" && first.name.trim() ? first.name.trim() : fallbackName;
  const tagline = typeof first.tagline === "string" && first.tagline.trim() ? first.tagline.trim() : "自定义书籍详情页模板";
  return {
    name,
    tagline,
    baseSkin: "bookDetail",
    accentHex: info.defaultAccent,
    canvasLightHex: "#F6F3FF",
    canvasDarkHex: "#1A1626",
    schemaVersion: 5,
    fileExt: "guanyedetail.json",
    summaryNote: `已解析 ${list.length} 套书籍详情页模板（${file.name} · ${formatBytes(file.size)}）`,
  };
}

export function formatBytes(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(2)} MB`;
}
