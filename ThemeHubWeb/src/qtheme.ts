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
 * Extracts `theme.json` from a `.qtheme` ZIP archive using the browser's native
 * `DecompressionStream("deflate-raw")` API (zero third-party bundle overhead).
 */
async function extractThemeJsonFromZip(bytes: Uint8Array): Promise<string> {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  // Locate End of Central Directory signature (0x06054b50)
  const minOffset = Math.max(0, bytes.length - 65557);
  let eocdOffset = -1;
  for (let i = bytes.length - 22; i >= minOffset; i--) {
    if (view.getUint32(i, true) === 0x06054b50) {
      eocdOffset = i;
      break;
    }
  }
  if (eocdOffset < 0) {
    throw new Error("无效的 ZIP / .qtheme 归档结构");
  }

  const totalEntries = view.getUint16(eocdOffset + 10, true);
  let offset = view.getUint32(eocdOffset + 16, true);
  const decoder = new TextDecoder();

  for (let i = 0; i < totalEntries && offset + 46 <= bytes.length; i++) {
    if (view.getUint32(offset, true) !== 0x02014b50) break;
    const method = view.getUint16(offset + 10, true);
    const compSize = view.getUint32(offset + 20, true);
    const nameLen = view.getUint16(offset + 28, true);
    const extraLen = view.getUint16(offset + 30, true);
    const commentLen = view.getUint16(offset + 32, true);
    const localHeaderOffset = view.getUint32(offset + 42, true);
    const entryName = decoder.decode(bytes.subarray(offset + 46, offset + 46 + nameLen));
    offset += 46 + nameLen + extraLen + commentLen;

    if (entryName === "theme.json" || entryName.toLowerCase().endsWith("/theme.json")) {
      const localNameLen = view.getUint16(localHeaderOffset + 26, true);
      const localExtraLen = view.getUint16(localHeaderOffset + 28, true);
      const dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen;
      const slice = bytes.subarray(dataStart, dataStart + compSize);
      if (method === 0) {
        return decoder.decode(slice);
      }
      if (method === 8) {
        const ds = new DecompressionStream("deflate-raw");
        const stream = new Blob([new Uint8Array(slice)]).stream().pipeThrough(ds);
        return await new Response(stream).text();
      }
      throw new Error(`不支持的压缩方式 (${method})`);
    }
  }
  throw new Error("压缩包内未找到 theme.json，请确认是从观页导出的 .qtheme 主题包");
}

export async function parseQThemeFile(file: File): Promise<ParsedQThemeMetadata> {
  const bytes = new Uint8Array(await file.arrayBuffer());
  const raw = await extractThemeJsonFromZip(bytes);
  const parsed = JSON.parse(raw) as Record<string, unknown>;

  const name =
    typeof parsed.name === "string" && parsed.name.trim()
      ? parsed.name.trim()
      : file.name.replace(/\.qtheme$/i, "");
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

    const blob = await new Promise<Blob | null>((resolve) => canvas.toBlob((b) => resolve(b), "image/webp", 0.84));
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
