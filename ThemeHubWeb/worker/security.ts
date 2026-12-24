import type { Env } from "./types";

export const MAX_QTHEME_BYTES = 25 * 1024 * 1024; // 25 MB
export const MAX_PREVIEW_BYTES = 2 * 1024 * 1024; // 2 MB
export const MAX_PREVIEW_COUNT = 4;
export const DAILY_UPLOAD_LIMIT = 5;
export const SESSION_COOKIE_NAME = "guanye_hub_session";
export const SESSION_TTL_SECONDS = 60 * 60 * 24 * 30; // 30 days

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

function bytesToHex(bytes: Uint8Array): string {
  return Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
}

/** Verify ZIP local file header (`PK\x03\x04`) or JSON-fallback theme bytes. */
export function validateQThemeArchiveBytes(bytes: Uint8Array): { ok: true; isZip: boolean } | { ok: false; error: string } {
  if (bytes.byteLength < 32) {
    return { ok: false, error: "主题包文件为空或已损坏" };
  }
  if (bytes.byteLength > MAX_QTHEME_BYTES) {
    return { ok: false, error: "主题包超过 25 MB 大小上限" };
  }
  const isZip =
    bytes[0] === 0x50 &&
    bytes[1] === 0x4b &&
    (bytes[2] === 0x03 || bytes[2] === 0x05) &&
    (bytes[3] === 0x04 || bytes[3] === 0x06);

  if (isZip) {
    return { ok: true, isZip: true };
  }
  return { ok: false, error: "请上传有效的 .qtheme 压缩主题包（ZIP 格式）" };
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
