export interface Env {
  DB: D1Database;
  BUCKET?: R2Bucket;
  STORAGE_KV?: KVNamespace;
  ASSETS: Fetcher;

  APP_NAME: string;
  PUBLIC_BASE_URL: string;
  ADMIN_EMAILS: string;
  RESEND_FROM_EMAIL: string;
  SMTP_HOST?: string;
  SMTP_PORT?: string;
  SMTP_USER?: string;
  SMTP_FROM_NAME?: string;

  // Secrets (configured via Cloudflare Dashboard / `wrangler secret put` / `.dev.vars`)
  SMTP_PASS?: string;
  RESEND_API_KEY?: string;
  GITHUB_CLIENT_ID?: string;
  GITHUB_CLIENT_SECRET?: string;
  TURNSTILE_SECRET_KEY?: string;
  TURNSTILE_SITE_KEY?: string;
  INVITE_CODE?: string;
}

export interface UserRow {
  id: string;
  email: string | null;
  github_id: string | null;
  display_name: string;
  avatar_url: string | null;
  role: "user" | "admin";
  is_banned: number;
  created_at: string;
}

export type ResourceKind = "theme" | "bubble" | "widget" | "bookDetail";

export interface ThemeRow {
  id: string;
  author_id: string;
  author_name: string;
  kind?: ResourceKind | string;
  file_ext?: string;
  name: string;
  tagline: string;
  base_skin: string;
  accent_hex: string;
  canvas_light_hex: string;
  canvas_dark_hex: string;
  tags_json: string;
  preview_keys_json: string;
  current_revision: number;
  min_app_schema: number;
  current_r2_key: string;
  current_file_size: number;
  current_sha256: string;
  latest_changelog: string;
  downloads: number;
  likes_count?: number;
  preview_manifest_json?: string | null;
  status: "published" | "takedown";
  takedown_reason: string | null;
  created_at: string;
  updated_at: string;
}

export interface ThemeRevisionRow {
  id: string;
  theme_id: string;
  revision: number;
  r2_key: string;
  file_size: number;
  sha256: string;
  changelog: string;
  created_at: string;
}

export interface ThemeCommentRow {
  id: string;
  theme_id: string;
  user_id: string;
  author_name: string;
  body: string;
  created_at: string;
}

export interface PreviewManifest {
  lightBg?: string;
  lightPaper?: string;
  lightInk?: string;
  lightAccent?: string;
  darkBg?: string;
  darkPaper?: string;
  darkInk?: string;
  darkAccent?: string;
  iconCount?: number;
  hasWallpaper?: boolean;
  sampleLine?: string;
  bubbleStyle?: string;
}

export interface CatalogThemeEntry {
  id: string;
  kind: ResourceKind;
  fileExt: string;
  name: string;
  tagline: string;
  author: string;
  authorId: string;
  baseSkin: string;
  accentHex: string;
  canvasLightHex: string;
  canvasDarkHex: string;
  tags: string[];
  revision: number;
  minAppSchema: number;
  changelog: string;
  previewImages: string[];
  previewManifest?: PreviewManifest | null;
  downloadURL: string;
  fileSizeBytes: number;
  sha256: string;
  downloads: number;
  likesCount: number;
  likedByMe?: boolean;
  updatedAt: string;
}

export interface CloudSyncBookPreview {
  title: string;
  author: string;
  currentChapterIndex: number;
  totalChapters: number;
  lastReadAt?: string | null;
}

export interface CloudSyncNotePreview {
  bookTitle: string;
  chapterTitle: string;
  excerpt: string;
  content: string;
  createdAt?: string | null;
}

export interface CloudSyncSummary {
  booksCount: number;
  notesCount: number;
  bookmarksCount: number;
  sourcesCount: number;
  aiArchivesCount: number;
  recentBooks: CloudSyncBookPreview[];
  recentNotes: CloudSyncNotePreview[];
}

export interface CloudSyncSnapshotRow {
  user_id: string;
  r2_key: string;
  device_name: string;
  schema_version: number;
  payload_bytes: number;
  sha256: string;
  summary_json: string;
  updated_at: string;
}

export interface BooklistItemEntry {
  title: string;
  author: string;
  rating: number;
  review: string;
  tags?: string[];
}

export interface BooklistRow {
  id: string;
  author_id: string;
  author_name: string;
  title: string;
  tagline: string;
  tags_json: string;
  items_json: string;
  books_count: number;
  likes_count: number;
  imports_count: number;
  status: "published" | "takedown";
  created_at: string;
  updated_at: string;
}

export interface BooklistPublicEntry {
  id: string;
  authorId: string;
  authorName: string;
  title: string;
  tagline: string;
  tags: string[];
  items: BooklistItemEntry[];
  booksCount: number;
  likesCount: number;
  importsCount: number;
  likedByMe?: boolean;
  createdAt: string;
  updatedAt: string;
}

export interface ThemeCatalogPayload {
  catalogVersion: number;
  hubName: string;
  updatedAt: string;
  themes: CatalogThemeEntry[];
}
