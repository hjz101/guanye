import { sanitizeHexColor, sanitizeResourceKind } from "./security";
import { blobStorage } from "./storage";
import type { CatalogThemeEntry, Env, PreviewManifest, ThemeCatalogPayload, ThemeRow } from "./types";

export const CATALOG_R2_KEY = "catalog/v1.json";

export function sanitizePreviewManifest(raw: string | null | undefined): PreviewManifest | null {
  if (!raw || raw.length > 8192) return null;
  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  } catch {
    return null;
  }
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return null;
  const obj = parsed as Record<string, unknown>;
  const out: PreviewManifest = {};
  const hexFields = [
    "lightBg",
    "lightPaper",
    "lightInk",
    "lightAccent",
    "darkBg",
    "darkPaper",
    "darkInk",
    "darkAccent",
  ] as const;
  for (const key of hexFields) {
    const val = obj[key];
    if (typeof val === "string" && /^#[0-9a-fA-F]{6,8}$/.test(val.trim())) {
      out[key] = sanitizeHexColor(val, "");
    }
  }
  if (typeof obj.iconCount === "number" && Number.isFinite(obj.iconCount)) {
    out.iconCount = Math.max(0, Math.min(200, Math.round(obj.iconCount)));
  }
  if (typeof obj.hasWallpaper === "boolean") {
    out.hasWallpaper = obj.hasWallpaper;
  }
  if (typeof obj.sampleLine === "string" && obj.sampleLine.trim()) {
    out.sampleLine = obj.sampleLine.trim().slice(0, 120);
  }
  if (typeof obj.bubbleStyle === "string" && obj.bubbleStyle.trim()) {
    out.bubbleStyle = obj.bubbleStyle.trim().slice(0, 80);
  }
  return Object.keys(out).length > 0 ? out : null;
}

export function resolvePublicBaseUrl(requestUrl: string, env: Env): string {
  const configured = env.PUBLIC_BASE_URL?.trim();
  if (configured) {
    return configured.replace(/\/+$/, "");
  }
  const u = new URL(requestUrl);
  return `${u.protocol}//${u.host}`;
}

export function rowToCatalogEntry(row: ThemeRow, baseUrl: string): CatalogThemeEntry {
  let tags: string[] = [];
  let previewKeys: string[] = [];
  try {
    const parsedTags = JSON.parse(row.tags_json);
    if (Array.isArray(parsedTags)) tags = parsedTags.map(String);
  } catch {
    tags = [];
  }
  try {
    const parsedKeys = JSON.parse(row.preview_keys_json);
    if (Array.isArray(parsedKeys)) previewKeys = parsedKeys.map(String);
  } catch {
    previewKeys = [];
  }

  const kind = sanitizeResourceKind(row.kind);
  const fileExt = (row.file_ext ?? "").trim() || (kind === "theme" ? "qtheme" : kind === "bubble" ? "css" : kind === "widget" ? "guanyewidget.json" : "guanyedetail.json");
  const previewManifest = sanitizePreviewManifest(row.preview_manifest_json);

  return {
    id: row.id,
    kind,
    fileExt,
    name: row.name,
    tagline: row.tagline,
    author: row.author_name,
    authorId: row.author_id,
    baseSkin: row.base_skin,
    accentHex: row.accent_hex,
    canvasLightHex: row.canvas_light_hex,
    canvasDarkHex: row.canvas_dark_hex,
    tags,
    revision: row.current_revision,
    minAppSchema: row.min_app_schema,
    changelog: row.latest_changelog,
    previewImages: previewKeys.map((key) => `${baseUrl}/files/${key}`),
    previewManifest,
    downloadURL: `${baseUrl}/api/v1/themes/${encodeURIComponent(row.id)}/download?rev=${row.current_revision}`,
    fileSizeBytes: row.current_file_size,
    sha256: row.current_sha256,
    downloads: row.downloads,
    likesCount: Number(row.likes_count ?? 0),
    updatedAt: row.updated_at,
  };
}

export async function rebuildAndPublishCatalog(env: Env, requestUrl: string): Promise<ThemeCatalogPayload> {
  const baseUrl = resolvePublicBaseUrl(requestUrl, env);
  const result = await env.DB.prepare(
    `SELECT * FROM themes WHERE status = 'published' ORDER BY updated_at DESC LIMIT 500`
  ).all<ThemeRow>();

  const rows = result.results ?? [];
  const payload: ThemeCatalogPayload = {
    catalogVersion: 1,
    hubName: env.APP_NAME || "观页主题广场",
    updatedAt: new Date().toISOString(),
    themes: rows.map((row) => rowToCatalogEntry(row, baseUrl)),
  };

  await blobStorage.put(env, CATALOG_R2_KEY, JSON.stringify(payload), {
    contentType: "application/json; charset=utf-8",
    cacheControl: "public, max-age=30, stale-while-revalidate=120",
  });

  return payload;
}
