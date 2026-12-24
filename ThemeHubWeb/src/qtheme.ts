import JSZip from "jszip";

export interface ParsedQThemeMetadata {
  name: string;
  tagline: string;
  baseSkin: string;
  accentHex: string;
  canvasLightHex: string;
  canvasDarkHex: string;
  schemaVersion: number;
  iconCount: number;
}

/**
 * Inspects a `.qtheme` archive directly in the browser before upload so users get instant
 * auto-filled name/tagline/palette preview and fail fast on invalid files.
 */
export async function parseQThemeFile(file: File): Promise<ParsedQThemeMetadata> {
  const zip = await JSZip.loadAsync(file);
  const themeEntry = zip.file("theme.json") ?? zip.file(/theme\.json$/i)[0];
  if (!themeEntry) {
    throw new Error("压缩包内未找到 theme.json，请确认是从观页导出的 .qtheme 主题包");
  }
  const raw = await themeEntry.async("string");
  const parsed = JSON.parse(raw) as Record<string, unknown>;

  const name = typeof parsed.name === "string" && parsed.name.trim() ? parsed.name.trim() : file.name.replace(/\.qtheme$/i, "");
  const tagline = typeof parsed.tagline === "string" ? parsed.tagline.trim() : "";
  const baseSkin = typeof parsed.baseSkin === "string" ? parsed.baseSkin : "pureGlass";
  const schemaVersion = typeof parsed.version === "number" ? parsed.version : 5;

  const chrome = (parsed.chrome ?? {}) as Record<string, unknown>;
  const readerPaper = (parsed.readerPaper ?? {}) as Record<string, unknown>;
  const iconOverrides = (parsed.iconOverrides ?? {}) as Record<string, unknown>;

  const pickHex = (candidates: unknown[], fallback: string): string => {
    for (const c of candidates) {
      if (typeof c === "string" && /^#[0-9a-fA-F]{6,8}$/.test(c.trim())) {
        return c.trim().slice(0, 7).toUpperCase();
      }
    }
    return fallback;
  };

  return {
    name,
    tagline,
    baseSkin,
    accentHex: pickHex([chrome.lightAccentHex, chrome.accentHex, chrome.darkAccentHex], "#B43E32"),
    canvasLightHex: pickHex([chrome.lightCanvasTopHex, readerPaper.lightBackgroundHex], "#F7F5F0"),
    canvasDarkHex: pickHex([chrome.darkCanvasTopHex, readerPaper.darkBackgroundHex], "#141518"),
    schemaVersion,
    iconCount: Object.keys(iconOverrides).length,
  };
}

/** Downscales & encodes user-selected preview screenshots to WebP (<= 1080px wide) before upload. */
export async function compressPreviewImage(file: File): Promise<File> {
  if (!file.type.startsWith("image/")) {
    throw new Error("请选择图片文件作为预览图");
  }
  const bitmap = await createImageBitmap(file);
  try {
    const maxDim = 1080;
    const scale = Math.min(1, maxDim / Math.max(bitmap.width, bitmap.height));
    const width = Math.max(1, Math.round(bitmap.width * scale));
    const height = Math.max(1, Math.round(bitmap.height * scale));
    const canvas = document.createElement("canvas");
    canvas.width = width;
    canvas.height = height;
    const ctx = canvas.getContext("2d");
    if (!ctx) return file;
    ctx.drawImage(bitmap, 0, 0, width, height);

    const blob = await new Promise<Blob | null>((resolve) =>
      canvas.toBlob((b) => resolve(b), "image/webp", 0.84)
    );
    if (!blob || blob.size === 0) return file;
    return new File([blob], file.name.replace(/\.[^.]+$/, "") + ".webp", { type: "image/webp" });
  } finally {
    bitmap.close();
  }
}

export function formatBytes(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(2)} MB`;
}
