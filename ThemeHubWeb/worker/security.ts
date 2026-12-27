import type { Env, ResourceKind } from "./types";

export const MAX_QTHEME_BYTES = 25 * 1024 * 1024; // 25 MB
export const MAX_QTHEME_UNCOMPRESSED_BYTES = 120 * 1024 * 1024; // 120 MB zip-bomb cap
export const MAX_QTHEME_ENTRIES = 250;
export const MAX_THEME_JSON_BYTES = 2 * 1024 * 1024; // 2 MB
export const MAX_RESOURCE_TEXT_BYTES = 5 * 1024 * 1024; // 5 MB for bubble / widget / bookDetail
export const MAX_PREVIEW_BYTES = 2 * 1024 * 1024; // 2 MB
export const MAX_PREVIEW_COUNT = 4;
export const DAILY_UPLOAD_LIMIT = 5;
export const OTP_IP_WINDOW_MS = 10 * 60 * 1000;
export const OTP_IP_MAX_REQUESTS = 5;
export const SESSION_COOKIE_NAME = "guanye_hub_session";
export const SESSION_TTL_SECONDS = 60 * 60 * 24 * 30; // 30 days

export function isLocalDevRequest(requestUrl: string): boolean {
  try {
    const host = new URL(requestUrl).hostname.toLowerCase();
    return host === "localhost" || host === "127.0.0.1" || host === "::1" || host === "[::1]";
  } catch {
    return false;
  }
}

export const VALID_RESOURCE_KINDS: readonly ResourceKind[] = ["theme", "bubble", "widget", "bookDetail"];

export function sanitizeResourceKind(raw: string | null | undefined): ResourceKind {
  const val = (raw ?? "").trim();
  if (val === "bubble" || val === "widget" || val === "bookDetail" || val === "theme") {
    return val;
  }
  return "theme";
}

export function randomTokenHex(byteLength = 32): string {
  const bytes = new Uint8Array(byteLength);
  crypto.getRandomValues(bytes);
  return bytesToHex(bytes);
}

export function randomSixDigitOtp(): string {
  const bytes = new Uint32Array(1);
  crypto.getRandomValues(bytes);
  const code = (bytes[0] % 900000) + 100000;
  return String(code);
}

export async function sha256Hex(input: ArrayBuffer | Uint8Array | string): Promise<string> {
  const bytes: Uint8Array<ArrayBuffer> =
    typeof input === "string"
      ? new TextEncoder().encode(input)
      : input instanceof Uint8Array
        ? new Uint8Array(input)
        : new Uint8Array(input);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return bytesToHex(new Uint8Array(digest));
}

export function constantTimeEqualHex(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

export function isInviteOnlyEnabled(env: Env): boolean {
  return Boolean(env.INVITE_CODE?.trim());
}

export async function verifyInviteCode(candidate: string | null | undefined, env: Env): Promise<boolean> {
  const configured = env.INVITE_CODE?.trim() ?? "";
  if (!configured) return true;
  const provided = (candidate ?? "").trim();
  if (!provided) return false;
  const [expectedHash, providedHash] = await Promise.all([
    sha256Hex(`invite:${configured}`),
    sha256Hex(`invite:${provided}`),
  ]);
  return constantTimeEqualHex(expectedHash, providedHash);
}

function bytesToHex(bytes: Uint8Array): string {
  return Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
}

function stripMarkdownFences(raw: string): string {
  const trimmed = raw.trim();
  const match = trimmed.match(/^```(?:json|css|svg|styles)?\s*\n([\s\S]*?)\n```$/i);
  return match ? match[1].trim() : trimmed;
}

function isLikelyUtf8Text(bytes: Uint8Array): string | null {
  for (let i = 0; i < Math.min(bytes.byteLength, 8192); i++) {
    if (bytes[i] === 0x00) return null;
  }
  try {
    return new TextDecoder("utf-8", { fatal: true }).decode(bytes);
  } catch {
    return null;
  }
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

function validateQthemeZipStructure(bytes: Uint8Array): { ok: true } | { ok: false; error: string } {
  if (bytes.byteLength < 22) {
    return { ok: false, error: "主题包 ZIP 结构损坏" };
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
    return { ok: false, error: "无效的 ZIP / .qtheme 归档结构" };
  }

  const totalEntries = view.getUint16(eocdOffset + 10, true);
  if (totalEntries === 0 || totalEntries > MAX_QTHEME_ENTRIES) {
    return { ok: false, error: `主题包文件数量异常（需在 1–${MAX_QTHEME_ENTRIES} 个以内）` };
  }
  const cdSize = view.getUint32(eocdOffset + 12, true);
  const cdOffset = view.getUint32(eocdOffset + 16, true);
  if (cdOffset + cdSize > eocdOffset) {
    return { ok: false, error: "主题包目录索引越界或已损坏" };
  }

  const decoder = new TextDecoder("utf-8", { fatal: false });
  let offset = cdOffset;
  let totalUncompressed = 0;
  let foundThemeJson = false;

  for (let i = 0; i < totalEntries; i++) {
    if (offset + 46 > eocdOffset || view.getUint32(offset, true) !== 0x02014b50) {
      return { ok: false, error: "主题包 ZIP 目录项损坏" };
    }
    const compSize = view.getUint32(offset + 20, true);
    const uncompSize = view.getUint32(offset + 24, true);
    const nameLen = view.getUint16(offset + 28, true);
    const extraLen = view.getUint16(offset + 30, true);
    const commentLen = view.getUint16(offset + 32, true);
    const localHeaderOffset = view.getUint32(offset + 42, true);
    if (offset + 46 + nameLen + extraLen + commentLen > eocdOffset) {
      return { ok: false, error: "主题包 ZIP 文件名越界" };
    }
    if (localHeaderOffset + 30 > cdOffset || localHeaderOffset + compSize > cdOffset) {
      return { ok: false, error: "主题包 ZIP 数据偏移异常" };
    }

    const entryName = decoder.decode(bytes.subarray(offset + 46, offset + 46 + nameLen));
    if (entryName.startsWith("/") || entryName.includes("\\") || entryName.split("/").includes("..")) {
      return { ok: false, error: "主题包包含非法路径条目，已拒绝上传" };
    }

    totalUncompressed += uncompSize;
    if (totalUncompressed > MAX_QTHEME_UNCOMPRESSED_BYTES) {
      return { ok: false, error: "主题包解压体积超过 120 MB 安全上限" };
    }

    const lower = entryName.toLowerCase();
    if (lower === "theme.json" || lower.endsWith("/theme.json")) {
      if (uncompSize < 2 || uncompSize > MAX_THEME_JSON_BYTES) {
        return { ok: false, error: "theme.json 体积异常" };
      }
      foundThemeJson = true;
    }

    offset += 46 + nameLen + extraLen + commentLen;
  }

  if (!foundThemeJson) {
    return { ok: false, error: "压缩包内未找到 theme.json，请上传有效的观页 .qtheme 主题包" };
  }
  return { ok: true };
}

function hasUnsafeSvgMarkup(svg: string): boolean {
  return (
    /<script[\s>]/i.test(svg) ||
    /<foreignobject[\s>]/i.test(svg) ||
    /\son[a-z]+\s*=/i.test(svg) ||
    /javascript\s*:/i.test(svg)
  );
}

/** Verify uploaded bytes match the declared Guanye resource category. */
export function validateResourcePayload(
  bytes: Uint8Array,
  kind: ResourceKind,
  fileName: string
): { ok: true; fileExt: string } | { ok: false; error: string } {
  const lowerName = fileName.trim().toLowerCase();
  if (lowerName.endsWith(".yuejingtheme")) {
    return { ok: false, error: "暂不支持 .yuejingtheme 外站格式，请上传观页主题或资源文件" };
  }
  if (bytes.byteLength < 12) {
    return { ok: false, error: "上传文件为空或已损坏" };
  }

  if (kind === "theme") {
    if (bytes.byteLength > MAX_QTHEME_BYTES) {
      return { ok: false, error: "主题包超过 25 MB 大小上限" };
    }
    if (isZipMagic(bytes)) {
      const zipCheck = validateQthemeZipStructure(bytes);
      if (!zipCheck.ok) return zipCheck;
      return { ok: true, fileExt: "qtheme" };
    }
    const text = isLikelyUtf8Text(bytes);
    if (text) {
      try {
        const parsed = JSON.parse(stripMarkdownFences(text)) as Record<string, unknown>;
        if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
          if ("chrome" in parsed || "readerPaper" in parsed || "baseSkin" in parsed || "surfaceTokens" in parsed) {
            return { ok: true, fileExt: "json" };
          }
        }
      } catch {
        // fall through
      }
    }
    return { ok: false, error: "请上传有效的观页主题包（.qtheme / .zip）或主题清单 JSON" };
  }

  if (bytes.byteLength > MAX_RESOURCE_TEXT_BYTES) {
    return { ok: false, error: "该分类资源文件不能超过 5 MB" };
  }
  const rawText = isLikelyUtf8Text(bytes);
  if (!rawText) {
    return { ok: false, error: "文件编码无效，请上传 UTF-8 文本格式资源" };
  }
  const cleaned = stripMarkdownFences(rawText);

  if (kind === "bubble") {
    if (lowerName.endsWith(".svg") || /^<svg[\s>]/i.test(cleaned)) {
      if (!/<svg[\s>]/i.test(cleaned)) {
        return { ok: false, error: "SVG 气泡文件缺少 <svg> 根节点" };
      }
      if (hasUnsafeSvgMarkup(cleaned)) {
        return { ok: false, error: "SVG 气泡文件包含不安全脚本或事件属性，已拒绝上传" };
      }
      return { ok: true, fileExt: "svg" };
    }
    if (cleaned.startsWith("{") || cleaned.startsWith("[")) {
      try {
        JSON.parse(cleaned);
        return { ok: true, fileExt: lowerName.endsWith(".styles") ? "styles" : "json" };
      } catch {
        return { ok: false, error: "气泡 JSON / .styles 格式不合法" };
      }
    }
    if (cleaned.includes("{") && cleaned.includes("}")) {
      return { ok: true, fileExt: lowerName.endsWith(".styles") ? "styles" : "css" };
    }
    return { ok: false, error: "未检测到有效的气泡样式规则（支持 .css / .styles / .json / .svg）" };
  }

  if (kind === "widget") {
    try {
      const parsed = JSON.parse(cleaned) as Record<string, unknown>;
      if (
        parsed &&
        typeof parsed === "object" &&
        !Array.isArray(parsed) &&
        ("engine" in parsed || "blocks" in parsed || "htmlTemplate" in parsed || "widget" in parsed || "kind" in parsed)
      ) {
        return { ok: true, fileExt: "guanyewidget.json" };
      }
    } catch {
      // fall through
    }
    return { ok: false, error: "未识别到有效的观页手帐小组件 JSON（.guanyewidget / .guanyewidget.json）" };
  }

  // kind === "bookDetail"
  try {
    const parsed = JSON.parse(cleaned) as unknown;
    const isBookDetailObj = (obj: unknown): boolean => {
      if (!obj || typeof obj !== "object" || Array.isArray(obj)) return false;
      const d = obj as Record<string, unknown>;
      if ("chrome" in d || "readerPaper" in d || "baseSkin" in d || "surfaceTokens" in d) return false;
      return (
        d.format === "guanye.bookDetailTemplate.v1" ||
        "config" in d ||
        "customCSS" in d ||
        "htmlTemplate" in d ||
        "layoutStyle" in d
      );
    };
    const valid =
      (Array.isArray(parsed) && parsed.length > 0 && parsed.some(isBookDetailObj)) ||
      isBookDetailObj(parsed) ||
      (!!parsed &&
        typeof parsed === "object" &&
        !Array.isArray(parsed) &&
        (Array.isArray((parsed as Record<string, unknown>).templates) ||
          Array.isArray((parsed as Record<string, unknown>).bookDetailTemplates)));
    if (valid) {
      return { ok: true, fileExt: "guanyedetail.json" };
    }
  } catch {
    // fall through
  }
  return { ok: false, error: "未识别到书籍详情页模板字段（需含 config / customCSS / htmlTemplate / layoutStyle 之一）" };
}

export function detectImageContentType(bytes: Uint8Array): { contentType: string; ext: string } | null {
  if (bytes.byteLength < 12) return null;
  // WebP: RIFF....WEBP
  if (
    bytes[0] === 0x52 &&
    bytes[1] === 0x49 &&
    bytes[2] === 0x46 &&
    bytes[3] === 0x46 &&
    bytes[8] === 0x57 &&
    bytes[9] === 0x45 &&
    bytes[10] === 0x42 &&
    bytes[11] === 0x50
  ) {
    return { contentType: "image/webp", ext: "webp" };
  }
  // PNG: 89 50 4E 47
  if (bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47) {
    return { contentType: "image/png", ext: "png" };
  }
  // JPEG: FF D8 FF
  if (bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) {
    return { contentType: "image/jpeg", ext: "jpg" };
  }
  return null;
}

export function sanitizeHexColor(raw: string | null | undefined, fallback: string): string {
  const trimmed = (raw ?? "").trim();
  if (/^#[0-9a-fA-F]{6}$/.test(trimmed)) return trimmed.toUpperCase();
  if (/^#[0-9a-fA-F]{8}$/.test(trimmed)) return trimmed.slice(0, 7).toUpperCase();
  return fallback;
}

export function sanitizeTags(raw: string | null | undefined): string[] {
  if (!raw) return [];
  let items: string[] = [];
  try {
    const parsed = JSON.parse(raw);
    if (Array.isArray(parsed)) {
      items = parsed.map((v) => String(v));
    }
  } catch {
    items = raw.split(/[,，\s]+/);
  }
  const seen = new Set<string>();
  const clean: string[] = [];
  for (const item of items) {
    const t = item.trim().slice(0, 12);
    if (t && !seen.has(t)) {
      seen.add(t);
      clean.push(t);
      if (clean.length >= 6) break;
    }
  }
  return clean;
}

export function isAdminEmail(email: string | null | undefined, env: Env): boolean {
  if (!email) return false;
  const target = email.trim().toLowerCase();
  const list = (env.ADMIN_EMAILS ?? "")
    .split(",")
    .map((s) => s.trim().toLowerCase())
    .filter(Boolean);
  return list.includes(target);
}

export async function verifyTurnstileIfConfigured(
  token: string | null | undefined,
  remoteIp: string | null,
  env: Env
): Promise<boolean> {
  const secret = env.TURNSTILE_SECRET_KEY?.trim();
  if (!secret) return true;
  if (!token) return false;

  const form = new FormData();
  form.append("secret", secret);
  form.append("response", token);
  if (remoteIp) form.append("remoteip", remoteIp);

  const res = await fetch("https://challenges.cloudflare.com/turnstile/v0/siteverify", {
    method: "POST",
    body: form,
  });
  if (!res.ok) return false;
  const payload = (await res.json()) as { success?: boolean };
  return payload.success === true;
}

export function slugifyThemeId(name: string): string {
  const ascii = name
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 24);
  const suffix = randomTokenHex(4);
  return ascii ? `${ascii}-${suffix}` : `theme-${suffix}`;
}
