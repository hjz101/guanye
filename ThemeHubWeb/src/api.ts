export interface HubConfig {
  appName: string;
  baseUrl: string;
  githubOAuthEnabled: boolean;
  turnstileSiteKey: string | null;
  emailDeliveryMode: "smtp" | "resend" | "dev" | "unconfigured";
  inviteOnly?: boolean;
}

export interface HubUser {
  id: string;
  email: string | null;
  displayName: string;
  avatarUrl: string | null;
  role: "user" | "admin";
  isBanned?: boolean;
}

export type ResourceKind = "theme" | "bubble" | "widget" | "bookDetail";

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

export interface ThemeCommentItem {
  id: string;
  themeId: string;
  userId: string;
  authorName: string;
  body: string;
  createdAt: string;
}

export interface AuthorProfile {
  id: string;
  displayName: string;
  avatarUrl: string | null;
  joinedAt: string;
  worksCount: number;
  totalDownloads: number;
  totalLikes: number;
}

export interface ThemeItem {
  id: string;
  kind?: ResourceKind;
  fileExt?: string;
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
  likesCount?: number;
  likedByMe?: boolean;
  updatedAt: string;
  status?: "published" | "takedown";
  takedownReason?: string | null;
}

export interface ThemeRevisionItem {
  revision: number;
  fileSizeBytes: number;
  sha256: string;
  changelog: string;
  createdAt: string;
}

export interface AdminReportRow {
  id: string;
  theme_id: string;
  reason: string;
  status: string;
  created_at: string;
  theme_name: string | null;
  author_name: string | null;
  theme_status: string | null;
}

async function apiJson<T>(url: string, init?: RequestInit): Promise<T> {
  const res = await fetch(url, { credentials: "include", ...init } as RequestInit);
  const data = (await res.json().catch(() => ({}))) as T & { error?: string };
  if (!res.ok) {
    throw new Error(data.error || `请求失败 (${res.status})`);
  }
  return data;
}

export const hubApi = {
  getConfig: () => apiJson<HubConfig>("/api/v1/config"),
  getMe: () => apiJson<{ user: HubUser | null }>("/api/v1/auth/me"),
  logout: () => apiJson<{ ok: boolean }>("/api/v1/auth/logout", { method: "POST" }),
  sendOtp: (email: string, turnstileToken?: string, inviteCode?: string) =>
    apiJson<{ ok: boolean; message: string; devCode?: string }>("/api/v1/auth/email/send-otp", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        email,
        ...(turnstileToken ? { turnstileToken } : {}),
        ...(inviteCode?.trim() ? { inviteCode: inviteCode.trim() } : {}),
      }),
    }),
  verifyOtp: (email: string, code: string, displayName?: string, inviteCode?: string) =>
    apiJson<{ ok: boolean; user: HubUser }>("/api/v1/auth/email/verify", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        email,
        code,
        displayName,
        ...(inviteCode?.trim() ? { inviteCode: inviteCode.trim() } : {}),
      }),
    }),
  listThemes: (mine = false) => apiJson<{ themes: ThemeItem[] }>(`/api/v1/themes${mine ? "?mine=1" : ""}`),
  listLikedThemes: () => apiJson<{ themes: ThemeItem[] }>("/api/v1/themes?liked=1"),
  getThemeDetail: (id: string) =>
    apiJson<{ theme: ThemeItem; revisions: ThemeRevisionItem[] }>(`/api/v1/themes/${encodeURIComponent(id)}`),
  getAuthorProfile: (id: string) =>
    apiJson<{ author: AuthorProfile; themes: ThemeItem[] }>(`/api/v1/authors/${encodeURIComponent(id)}`),
  toggleLike: (id: string) =>
    apiJson<{ ok: boolean; liked: boolean; likesCount: number }>(`/api/v1/themes/${encodeURIComponent(id)}/like`, {
      method: "POST",
    }),
  listComments: (id: string) =>
    apiJson<{ comments: ThemeCommentItem[] }>(`/api/v1/themes/${encodeURIComponent(id)}/comments`),
  postComment: (id: string, body: string) =>
    apiJson<{ ok: boolean; comment: ThemeCommentItem }>(`/api/v1/themes/${encodeURIComponent(id)}/comments`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ body }),
    }),
  deleteComment: (themeId: string, commentId: string) =>
    apiJson<{ ok: boolean }>(
      `/api/v1/themes/${encodeURIComponent(themeId)}/comments/${encodeURIComponent(commentId)}`,
      { method: "DELETE" }
    ),
  publishTheme: (form: FormData) =>
    apiJson<{ ok: boolean; theme: ThemeItem }>("/api/v1/themes", { method: "POST", body: form }),
  pushRevision: (id: string, form: FormData) =>
    apiJson<{ ok: boolean; theme: ThemeItem }>(`/api/v1/themes/${encodeURIComponent(id)}/revisions`, {
      method: "POST",
      body: form,
    }),
  updateThemeMeta: (id: string, payload: { name: string; tagline: string; tags: string }) =>
    apiJson<{ ok: boolean; theme: ThemeItem }>(`/api/v1/themes/${encodeURIComponent(id)}`, {
      method: "PATCH",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload),
    }),
  updateThemePreviews: (id: string, form: FormData) =>
    apiJson<{ ok: boolean; theme: ThemeItem }>(`/api/v1/themes/${encodeURIComponent(id)}/previews`, {
      method: "POST",
      body: form,
    }),
  deleteTheme: (id: string) =>
    apiJson<{ ok: boolean }>(`/api/v1/themes/${encodeURIComponent(id)}`, { method: "DELETE" }),
  reportTheme: (id: string, reason: string) =>
    apiJson<{ ok: boolean; message: string }>(`/api/v1/themes/${encodeURIComponent(id)}/report`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ reason }),
    }),
  listReports: () => apiJson<{ reports: AdminReportRow[] }>("/api/v1/admin/reports"),
  takedownTheme: (id: string, reason: string, banAuthor: boolean) =>
    apiJson<{ ok: boolean }>(`/api/v1/admin/themes/${encodeURIComponent(id)}/takedown`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ reason, banAuthor }),
    }),
  getCloudSyncStatus: () => apiJson<CloudSyncStatusResponse>("/api/v1/cloud-sync/status"),
  getCloudSyncSnapshot: () => apiJson<Record<string, unknown>>("/api/v1/cloud-sync/snapshot"),
  deleteCloudSyncSnapshot: () => apiJson<{ ok: boolean }>("/api/v1/cloud-sync/snapshot", { method: "DELETE" }),
  listBooklists: (opts?: { sort?: "latest" | "liked" | "imported"; q?: string; tag?: string; mine?: boolean }) => {
    const params = new URLSearchParams();
    if (opts?.sort) params.set("sort", opts.sort);
    if (opts?.q) params.set("q", opts.q);
    if (opts?.tag) params.set("tag", opts.tag);
    if (opts?.mine) params.set("mine", "1");
    const qs = params.toString();
    return apiJson<{ booklists: BooklistEntry[] }>(`/api/v1/booklists${qs ? `?${qs}` : ""}`);
  },
  createBooklist: (payload: {
    title: string;
    tagline: string;
    tags: string[];
    items: BooklistItemEntry[];
  }) =>
    apiJson<{ ok: boolean; booklist: BooklistEntry }>("/api/v1/booklists", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload),
    }),
  toggleBooklistLike: (id: string) =>
    apiJson<{ ok: boolean; liked: boolean; likesCount: number }>(
      `/api/v1/booklists/${encodeURIComponent(id)}/like`,
      { method: "POST" }
    ),
  recordBooklistImport: (id: string) =>
    apiJson<{ ok: boolean }>(`/api/v1/booklists/${encodeURIComponent(id)}/import`, { method: "POST" }),
  deleteBooklist: (id: string) =>
    apiJson<{ ok: boolean }>(`/api/v1/booklists/${encodeURIComponent(id)}`, { method: "DELETE" }),
};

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

export interface CloudSyncStatusResponse {
  hasSnapshot: boolean;
  updatedAt: string | null;
  deviceName: string | null;
  schemaVersion: number;
  payloadBytes: number;
  sha256: string | null;
  summary: CloudSyncSummary | null;
}

export interface BooklistItemEntry {
  title: string;
  author: string;
  rating: number;
  review: string;
  tags?: string[];
}

export interface BooklistEntry {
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
