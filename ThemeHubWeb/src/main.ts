import "./styles.css";
import {
  hubApi,
  type AdminReportRow,
  type AuthorProfile,
  type BooklistEntry,
  type CloudSyncStatusResponse,
  type HubConfig,
  type HubUser,
  type PreviewManifest,
  type ResourceKind,
  type ThemeCommentItem,
  type ThemeItem,
  type ThemeRevisionItem,
} from "./api";
import { RESOURCE_KINDS, formatBytes, parseResourceFile, resourceKindInfo } from "./qtheme";
import { AI_DOCS, extractFirstPromptBlock, getAiDoc, renderMarkdown } from "./docs";
import {
  buildCloudNotesMarkdown,
  buildFullCloudNotesMarkdown,
  renderBooklistPlaza,
  renderCloudWorkspace,
} from "./workspaceAndBooklists";

async function compressPreviewImage(file: File): Promise<File> {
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

interface TurnstileApi {
  render: (
    container: HTMLElement | string,
    options: {
      sitekey: string;
      theme?: "light" | "dark" | "auto";
      callback?: (token: string) => void;
      "expired-callback"?: () => void;
      "error-callback"?: () => void;
    }
  ) => string;
  remove: (widgetId: string) => void;
}

declare global {
  interface Window {
    turnstile?: TurnstileApi;
  }
}

let turnstileScriptPromise: Promise<TurnstileApi | null> | null = null;
let activeTurnstileWidgetId: string | null = null;

function ensureTurnstileLoaded(siteKey: string): Promise<TurnstileApi | null> {
  if (!siteKey) return Promise.resolve(null);
  if (window.turnstile) return Promise.resolve(window.turnstile);
  if (turnstileScriptPromise) return turnstileScriptPromise;
  turnstileScriptPromise = new Promise((resolve) => {
    const existing = document.querySelector<HTMLScriptElement>(
      'script[src*="challenges.cloudflare.com/turnstile/v0/api.js"]'
    );
    if (existing) {
      existing.addEventListener("load", () => resolve(window.turnstile ?? null), { once: true });
      existing.addEventListener("error", () => resolve(null), { once: true });
      return;
    }
    const script = document.createElement("script");
    script.src = "https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit";
    script.async = true;
    script.defer = true;
    script.onload = () => resolve(window.turnstile ?? null);
    script.onerror = () => {
      turnstileScriptPromise = null;
      resolve(null);
    };
    document.head.appendChild(script);
  });
  return turnstileScriptPromise;
}

type TabKey = "gallery" | "booklists" | "cloud" | "docs" | "favorites" | "mine" | "admin";

const PRESET_TAGS = ["国风", "清朗极简", "深色护眼", "二次元", "胶片复古", "含图标包"];

const state: {
  dark: boolean;
  tab: TabKey;
  config: HubConfig | null;
  user: HubUser | null;
  themes: ThemeItem[];
  likedThemes: ThemeItem[];
  myThemes: ThemeItem[];
  reports: AdminReportRow[];
  booklists: BooklistEntry[];
  booklistsLoading: boolean;
  booklistQuery: string;
  booklistSort: "latest" | "liked" | "imported";
  cloudStatus: CloudSyncStatusResponse | null;
  cloudLoading: boolean;
  cloudQuery: string;
  loading: boolean;
  banner: string | null;
  query: string;
  activeKind: "all" | ResourceKind;
  activeDoc: ResourceKind;
  docsCache: Partial<Record<ResourceKind, string>>;
  docsLoading: boolean;
  docsError: string | null;
  copiedDocMode: null | "full" | "prompt";
  activeTag: string | null;
  sortBy: "latest" | "popular" | "liked";
  copiedCatalog: boolean;
  modal:
    | null
    | {
        type: "auth";
        step: "email" | "verify";
        email: string;
        code: string;
        displayName: string;
        inviteCode: string;
        turnstileToken?: string;
        hint: string | null;
        busy: boolean;
      }
    | {
        type: "detail";
        theme: ThemeItem;
        revisions: ThemeRevisionItem[];
        comments: ThemeCommentItem[];
        commentDraft: string;
        commentBusy: boolean;
        previewDark: boolean;
        lightboxSrc?: string | null;
        previewBusy?: boolean;
      }
    | { type: "author"; authorId: string; authorName: string; profile: AuthorProfile | null; themes: ThemeItem[]; loading: boolean }
    | { type: "editMeta"; theme: ThemeItem; name: string; tagline: string; tagsText: string; error: string | null; busy: boolean }
    | {
        type: "createBooklist";
        title: string;
        tagline: string;
        tagsText: string;
        rawBooksText: string;
        error: string | null;
        busy: boolean;
      }
    | {
        type: "upload";
        mode: "create" | "update";
        existing?: ThemeItem;
        kind: ResourceKind;
        archiveFile: File | null;
        previewFiles: File[];
        previewManifest?: PreviewManifest;
        name: string;
        tagline: string;
        tagsText: string;
        changelog: string;
        accentHex: string;
        canvasLightHex: string;
        canvasDarkHex: string;
        baseSkin: string;
        minAppSchema: number;
        parseNote: string | null;
        turnstileToken?: string;
        error: string | null;
        busy: boolean;
      };
} = {
  dark: window.matchMedia?.("(prefers-color-scheme: dark)").matches ?? false,
  tab: "gallery",
  config: null,
  user: null,
  themes: [],
  likedThemes: [],
  myThemes: [],
  reports: [],
  booklists: [],
  booklistsLoading: false,
  booklistQuery: "",
  booklistSort: "latest",
  cloudStatus: null,
  cloudLoading: false,
  cloudQuery: "",
  loading: true,
  banner: null,
  query: "",
  activeKind: "all",
  activeDoc: "theme",
  docsCache: {},
  docsLoading: false,
  docsError: null,
  copiedDocMode: null,
  activeTag: null,
  sortBy: "latest",
  copiedCatalog: false,
  modal: null,
};

function esc(s: string): string {
  return s
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");
}

function catalogUrl(): string {
  return `${state.config?.baseUrl || window.location.origin}/catalog.json`;
}

function deepLink(theme: ThemeItem): string {
  return `guanye://theme/install?catalog=${encodeURIComponent(catalogUrl())}&id=${encodeURIComponent(theme.id)}`;
}

async function loadDoc(kind: ResourceKind): Promise<void> {
  state.activeDoc = kind;
  state.docsError = null;
  if (state.docsCache[kind]) {
    render();
    return;
  }
  state.docsLoading = true;
  render();
  try {
    const entry = getAiDoc(kind);
    const res = await fetch(entry.filePath);
    if (!res.ok) throw new Error(`文档加载失败 (${res.status})`);
    state.docsCache[kind] = await res.text();
  } catch (e) {
    state.docsError = e instanceof Error ? e.message : "文档加载失败";
  } finally {
    state.docsLoading = false;
    render();
  }
}

function openDocsTab(kind?: ResourceKind): void {
  state.modal = null;
  state.tab = "docs";
  const target = kind ?? state.activeDoc;
  if (window.location.hash !== `#docs/${target}`) {
    history.replaceState(null, "", `#docs/${target}`);
  }
  void loadDoc(target);
}

async function copyText(text: string): Promise<void> {
  if (navigator.clipboard?.writeText) {
    await navigator.clipboard.writeText(text);
    return;
  }
  const ta = document.createElement("textarea");
  ta.value = text;
  ta.style.position = "fixed";
  ta.style.opacity = "0";
  document.body.appendChild(ta);
  ta.select();
  document.execCommand("copy");
  ta.remove();
}

async function loadAll(): Promise<void> {
  state.loading = true;
  render();
  try {
    const [cfg, me, list] = await Promise.all([hubApi.getConfig(), hubApi.getMe(), hubApi.listThemes(false)]);
    state.config = cfg;
    state.user = me.user;
    state.themes = list.themes;
    if (me.user) {
      const [mine, liked] = await Promise.all([
        hubApi.listThemes(true).catch(() => ({ themes: [] })),
        hubApi.listLikedThemes().catch(() => ({ themes: [] })),
      ]);
      state.myThemes = mine.themes;
      state.likedThemes = liked.themes;
      if (me.user.role === "admin") {
        const rep = await hubApi.listReports().catch(() => ({ reports: [] }));
        state.reports = rep.reports;
      }
    } else {
      state.myThemes = [];
      state.likedThemes = [];
      state.reports = [];
    }
  } catch (e) {
    state.banner = e instanceof Error ? e.message : "加载失败";
  } finally {
    state.loading = false;
    render();
  }
}

function openAuthModal(): void {
  state.modal = { type: "auth", step: "email", email: "", code: "", displayName: "", inviteCode: "", hint: null, busy: false };
  render();
}

function openUploadModal(mode: "create" | "update", existing?: ThemeItem): void {
  const initialKind: ResourceKind = existing?.kind ?? (state.activeKind === "all" ? "theme" : state.activeKind);
  const info = resourceKindInfo(initialKind);
  state.modal = {
    type: "upload",
    mode,
    existing,
    kind: initialKind,
    archiveFile: null,
    previewFiles: [],
    name: existing?.name ?? "",
    tagline: existing?.tagline ?? "",
    tagsText: existing?.tags.join(", ") ?? info.defaultTag,
    changelog: mode === "update" ? "" : "首次发布",
    accentHex: existing?.accentHex ?? info.defaultAccent,
    canvasLightHex: existing?.canvasLightHex ?? "#F7F5F0",
    canvasDarkHex: existing?.canvasDarkHex ?? "#141518",
    baseSkin: existing?.baseSkin ?? (initialKind === "theme" ? "pureGlass" : initialKind),
    minAppSchema: existing?.minAppSchema ?? 5,
    parseNote: null,
    error: null,
    busy: false,
  };
  render();
}

function shareThemeUrl(themeId: string): string {
  const base = (state.config?.baseUrl || window.location.origin).replace(/\/+$/, "");
  return `${base}/t/${encodeURIComponent(themeId)}`;
}

async function openDetailModal(theme: ThemeItem): Promise<void> {
  state.modal = {
    type: "detail",
    theme,
    revisions: [],
    comments: [],
    commentDraft: "",
    commentBusy: false,
    previewDark: state.dark,
  };
  render();
  try {
    const [detail, commentsRes] = await Promise.all([
      hubApi.getThemeDetail(theme.id),
      hubApi.listComments(theme.id).catch(() => ({ comments: [] })),
    ]);
    if (state.modal?.type === "detail" && state.modal.theme.id === theme.id) {
      state.modal = {
        ...state.modal,
        theme: detail.theme,
        revisions: detail.revisions,
        comments: commentsRes.comments,
      };
      render();
    }
  } catch {
    // keep summary
  }
}

async function openAuthorModal(authorId: string, authorName: string): Promise<void> {
  state.modal = { type: "author", authorId, authorName, profile: null, themes: [], loading: true };
  render();
  try {
    const res = await hubApi.getAuthorProfile(authorId);
    if (state.modal?.type === "author" && state.modal.authorId === authorId) {
      state.modal = { ...state.modal, profile: res.author, themes: res.themes, loading: false };
      render();
    }
  } catch (e) {
    if (state.modal?.type === "author" && state.modal.authorId === authorId) {
      state.modal.loading = false;
      state.banner = e instanceof Error ? e.message : "加载创作者主页失败";
      render();
    }
  }
}

function renderSandboxPreview(t: ThemeItem, dark: boolean): string {
  const pm = t.previewManifest;
  const bg = dark ? pm?.darkBg || t.canvasDarkHex : pm?.lightBg || t.canvasLightHex;
  const paper = dark ? pm?.darkPaper || t.canvasDarkHex : pm?.lightPaper || t.canvasLightHex;
  const ink = dark ? pm?.darkInk || "#ECEAE4" : pm?.lightInk || "#1F1D1A";
  const accent = dark ? pm?.darkAccent || t.accentHex : pm?.lightAccent || t.accentHex;
  const cardBg = dark ? "rgba(255,255,255,0.08)" : "rgba(255,255,255,0.78)";
  const border = dark ? "rgba(255,255,255,0.14)" : "rgba(0,0,0,0.08)";
  const kind = t.kind ?? "theme";
  const kindHint =
    kind === "bubble"
      ? `<div class="sandbox-bubble" style="background:${esc(accent)}22;border-color:${esc(accent)}66;color:${esc(ink)}">“这一章伏笔埋得太绝了，前文那枚玉佩果然呼应上了！”</div>`
      : kind === "widget"
        ? `<div class="sandbox-widget" style="background:${cardBg};border-color:${border};color:${esc(ink)}"><div style="font-weight:700;color:${esc(accent)}">${esc(t.name)}</div><div style="font-size:11px;opacity:.75;margin-top:4px">今日已读 42 分钟 · 连续打卡 18 天</div></div>`
        : `<div class="sandbox-reader" style="background:${esc(paper)};border-color:${border};color:${esc(ink)}">
             <div style="font-size:10px;opacity:.6;display:flex;justify-content:space-between"><span>第一章 · 初见</span><span>68%</span></div>
             <div style="margin-top:6px;font-size:12px;line-height:1.65">晚风掠过廊檐，案上青灯摇曳。翻开书页的一瞬，字句间似有墨香浮动。</div>
             <span class="sandbox-pill" style="background:${esc(accent)};color:#fff">液态玻璃 HUD</span>
           </div>`;

  return `
    <div class="sandbox-wrap">
      <div class="sandbox-head">
        <span style="font-size:12.5px;font-weight:600">交互式仿真预览${pm?.iconCount ? ` · 含 ${pm.iconCount} 个自定义图标` : ""}${pm?.hasWallpaper ? " · 含壁纸" : ""}</span>
        <button type="button" class="tag-chip" id="btn-toggle-sandbox-mode">${dark ? "切浅色预览 ☀" : "切深色预览 ☾"}</button>
      </div>
      <div class="sandbox-stage" style="background:${esc(bg)};border-color:${border};color:${esc(ink)}">
        <div class="sandbox-shelf" style="background:${cardBg};border-color:${border}">
          <div style="font-size:12px;font-weight:700">书架 · ${esc(t.name)}</div>
          <div class="sandbox-books">
            <span class="sandbox-book" style="background:${esc(accent)}"></span>
            <span class="sandbox-book" style="background:${esc(accent)}99"></span>
            <span class="sandbox-book" style="background:${esc(accent)}55"></span>
          </div>
          <div class="sandbox-tabbar" style="background:${cardBg};border-color:${border}">
            <span style="color:${esc(accent)};font-weight:700">书架</span><span>发现</span><span>伴读</span><span>手帐</span>
          </div>
        </div>
        ${kindHint}
      </div>
    </div>`;
}

function render(): void {
  document.documentElement.dataset.theme = state.dark ? "dark" : "light";
  const root = document.getElementById("root");
  if (!root) return;

  if (activeTurnstileWidgetId && window.turnstile) {
    try {
      window.turnstile.remove(activeTurnstileWidgetId);
    } catch {
      // ignore stale widget cleanup errors
    }
    activeTurnstileWidgetId = null;
  }

  const q = state.query.trim().toLowerCase();
  const kindScoped = state.themes.filter((t) => state.activeKind === "all" || (t.kind ?? "theme") === state.activeKind);
  const allTags = Array.from(new Set([...PRESET_TAGS, ...kindScoped.flatMap((t) => t.tags)]));
  const filtered = kindScoped
    .filter((t) => {
      if (state.activeTag && !t.tags.includes(state.activeTag)) return false;
      if (!q) return true;
      return (
        t.name.toLowerCase().includes(q) ||
        t.tagline.toLowerCase().includes(q) ||
        t.author.toLowerCase().includes(q) ||
        t.tags.some((tag) => tag.toLowerCase().includes(q))
      );
    })
    .sort((a, b) => {
      if (state.sortBy === "popular") return b.downloads - a.downloads;
      if (state.sortBy === "liked") return (b.likesCount ?? 0) - (a.likesCount ?? 0) || b.downloads - a.downloads;
      return b.updatedAt.localeCompare(a.updatedAt);
    });

  const openReportCount = state.reports.filter((r) => r.status === "open").length;

  root.innerHTML = `
    <div class="app-shell">
      <header class="glass-bar">
        <div class="brand">
          <div class="brand-mark">观</div>
          <div>
            <div class="brand-title">${esc(state.config?.appName || "观页主题广场")}</div>
            <div class="brand-sub">主题 · 气泡 · 手帐小组件 · 书籍详情页 一键导入</div>
          </div>
        </div>
        <nav class="nav-pills">
          <button class="nav-pill ${state.tab === "gallery" ? "active" : ""}" data-tab="gallery">主题广场</button>
          <button class="nav-pill ${state.tab === "booklists" ? "active" : ""}" data-tab="booklists">书荒书单</button>
          <button class="nav-pill ${state.tab === "cloud" ? "active" : ""}" data-tab="cloud">云空间</button>
          <button class="nav-pill ${state.tab === "docs" ? "active" : ""}" data-tab="docs">AI 文档</button>
          ${state.user ? `<button class="nav-pill ${state.tab === "favorites" ? "active" : ""}" data-tab="favorites">收藏 (${state.likedThemes.length})</button>` : ""}
          ${state.user ? `<button class="nav-pill ${state.tab === "mine" ? "active" : ""}" data-tab="mine">我的发布 (${state.myThemes.length})</button>` : ""}
          ${state.user?.role === "admin" ? `<button class="nav-pill ${state.tab === "admin" ? "active" : ""}" data-tab="admin">治理 (${openReportCount})</button>` : ""}
        </nav>
        <div class="actions-row">
          <button class="btn btn-icon" id="btn-theme-mode" title="切换浅色/深色">${state.dark ? "☀" : "☾"}</button>
          <button class="btn btn-primary" id="btn-publish">发布资源</button>
          ${
            state.user
              ? `<button class="btn" id="btn-logout" title="${esc(state.user.email ?? state.user.displayName)}">退出 · ${esc(state.user.displayName)}</button>`
              : `<button class="btn" id="btn-login">登录</button>`
          }
        </div>
      </header>

      <div class="catalog-url-box">
        <div><strong>App 订阅源地址：</strong><code>${esc(catalogUrl())}</code></div>
        <button class="btn" id="btn-copy-catalog">${state.copiedCatalog ? "✓ 已复制源地址" : "复制给观页 App"}</button>
      </div>

      ${state.banner ? `<div class="notice-banner">${esc(state.banner)}</div>` : ""}

      ${state.tab === "gallery" ? renderGallery(filtered, allTags) : ""}
      ${
        state.tab === "booklists"
          ? renderBooklistPlaza({
              booklists: state.booklists,
              loading: state.booklistsLoading,
              query: state.booklistQuery,
              sortBy: state.booklistSort,
              user: state.user,
            })
          : ""
      }
      ${
        state.tab === "cloud"
          ? renderCloudWorkspace({
              user: state.user,
              status: state.cloudStatus,
              loading: state.cloudLoading,
              query: state.cloudQuery,
            })
          : ""
      }
      ${state.tab === "docs" ? renderDocs() : ""}
      ${state.tab === "favorites" ? renderFavorites() : ""}
      ${state.tab === "mine" ? renderMine() : ""}
      ${state.tab === "admin" ? renderAdmin() : ""}
      ${renderModal()}
    </div>
  `;

  bindEvents();
  mountTurnstileWidget();
}

function mountTurnstileWidget(): void {
  const siteKey = state.config?.turnstileSiteKey?.trim() || "";
  if (!siteKey) return;
  const m = state.modal;
  const needsWidget =
    (m?.type === "auth" && m.step === "email" && !m.busy) || (m?.type === "upload" && !m.busy);
  if (!needsWidget || !m) return;
  const slot = document.getElementById("turnstile-slot");
  if (!slot) return;
  m.turnstileToken = "";
  void ensureTurnstileLoaded(siteKey).then((ts) => {
    if (!ts) return;
    const currentSlot = document.getElementById("turnstile-slot");
    if (!currentSlot || currentSlot !== slot || state.modal !== m) return;
    activeTurnstileWidgetId = ts.render(currentSlot, {
      sitekey: siteKey,
      theme: state.dark ? "dark" : "light",
      callback: (token: string) => {
        if (state.modal === m) m.turnstileToken = token;
      },
      "expired-callback": () => {
        if (state.modal === m) m.turnstileToken = "";
      },
      "error-callback": () => {
        if (state.modal === m) m.turnstileToken = "";
      },
    });
  });
}

function renderGallery(filtered: ThemeItem[], allTags: string[]): string {
  const countByKind = (k: ResourceKind) => state.themes.filter((t) => (t.kind ?? "theme") === k).length;
  const cards = filtered
    .map((t) => {
      const kInfo = resourceKindInfo(t.kind);
      return `
      <article class="theme-card" data-open-theme="${esc(t.id)}">
        <div class="card-preview">
          ${
            t.previewImages[0]
              ? `<img src="${esc(t.previewImages[0])}" alt="${esc(t.name)}" loading="lazy" />`
              : `<div class="palette-fallback" style="background:linear-gradient(135deg,${esc(t.canvasLightHex)},${esc(t.canvasDarkHex)})">
                   <span style="align-self:flex-start;padding:4px 10px;border-radius:999px;background:${esc(t.accentHex)};color:#fff;font-size:12px;font-weight:600">${esc(kInfo.label)}</span>
                   <span style="color:#fff;font-size:18px;font-weight:700;text-shadow:0 2px 10px rgba(0,0,0,.35)">${esc(t.name)}</span>
                 </div>`
          }
          <span class="kind-badge">${esc(kInfo.shortLabel)}</span>
          <span class="rev-badge">v${t.revision}</span>
        </div>
        <div class="card-body">
          <div class="card-title-row">
            <h3 class="card-title">${esc(t.name)}</h3>
            <div class="swatch-dots">
              <span class="swatch-dot" style="background:${esc(t.canvasLightHex)}"></span>
              <span class="swatch-dot" style="background:${esc(t.canvasDarkHex)}"></span>
              <span class="swatch-dot" style="background:${esc(t.accentHex)}"></span>
            </div>
          </div>
          <p class="card-tagline">${esc(t.tagline || kInfo.taglinePlaceholder)}</p>
          <div class="card-meta">
            <button type="button" class="author-link" data-open-author="${esc(t.authorId)}" data-author-name="${esc(t.author)}">by ${esc(t.author)}</button>
            <span>♥ ${t.likesCount ?? 0} · ${t.downloads} 下载 · ${formatBytes(t.fileSizeBytes)}</span>
          </div>
        </div>
      </article>`;
    })
    .join("");

  return `
    <div class="kind-strip">
      <button class="kind-pill ${state.activeKind === "all" ? "active" : ""}" data-kind="all">全部 (${state.themes.length})</button>
      ${RESOURCE_KINDS.map(
        (k) =>
          `<button class="kind-pill ${state.activeKind === k.key ? "active" : ""}" data-kind="${k.key}">${esc(k.label)} (${countByKind(k.key)})</button>`
      ).join("")}
    </div>
    <div class="hero-controls">
      <div class="search-box">
        <input id="search-input" value="${esc(state.query)}" placeholder="搜索名称、作者或标签…" />
      </div>
      <div class="actions-row">
        <button class="tag-chip ${state.sortBy === "latest" ? "active" : ""}" data-sort="latest">最新更新</button>
        <button class="tag-chip ${state.sortBy === "liked" ? "active" : ""}" data-sort="liked">最多点赞</button>
        <button class="tag-chip ${state.sortBy === "popular" ? "active" : ""}" data-sort="popular">最多下载</button>
        <button class="btn btn-icon" id="btn-refresh" title="刷新广场">↻</button>
      </div>
    </div>
    <div class="tags-strip">
      <button class="tag-chip ${state.activeTag === null ? "active" : ""}" data-tag="">全部标签</button>
      ${allTags
        .map((tag) => `<button class="tag-chip ${state.activeTag === tag ? "active" : ""}" data-tag="${esc(tag)}">${esc(tag)}</button>`)
        .join("")}
    </div>
    ${
      state.loading
        ? `<div class="empty-state">正在载入广场资源…</div>`
        : filtered.length === 0
          ? `<div class="empty-state">当前分类暂无匹配内容，点击右上角「发布资源」上传你的第一个作品吧。</div>`
          : `<div class="theme-grid">${cards}</div>`
    }
  `;
}

function renderDocs(): string {
  const entry = getAiDoc(state.activeDoc);
  const md = state.docsCache[state.activeDoc] ?? "";
  const hasPrompt = md ? extractFirstPromptBlock(md) !== null : false;
  return `
    <div class="kind-strip">
      ${AI_DOCS.map(
        (d) =>
          `<button class="kind-pill ${state.activeDoc === d.key ? "active" : ""}" data-doc-kind="${d.key}">${esc(d.title)}</button>`
      ).join("")}
    </div>
    <div class="doc-toolbar">
      <div>
        <div class="doc-toolbar-title">${esc(entry.title)}</div>
        <div class="brand-sub">${esc(entry.subtitle)}</div>
      </div>
      <div class="actions-row" style="flex-wrap:wrap">
        <button class="btn btn-primary" id="btn-copy-doc-full" ${!md ? "disabled" : ""}>${state.copiedDocMode === "full" ? "✓ 已复制全文" : "复制全文给 AI"}</button>
        ${
          hasPrompt
            ? `<button class="btn" id="btn-copy-doc-prompt">${state.copiedDocMode === "prompt" ? "✓ 已复制提示词" : "仅复制提示词"}</button>`
            : ""
        }
        <a class="btn" href="${esc(entry.filePath)}" download="${esc(entry.downloadName)}">下载 .md</a>
        <button class="btn" id="btn-doc-publish">去发布${esc(resourceKindInfo(entry.key).shortLabel)}</button>
      </div>
    </div>
    ${
      state.docsLoading
        ? `<div class="empty-state">正在载入 ${esc(entry.title)}…</div>`
        : state.docsError
          ? `<div class="empty-state">${esc(state.docsError)}</div>`
          : `<article class="doc-article">${renderMarkdown(md)}</article>`
    }
  `;
}

function renderFavorites(): string {
  if (!state.user) return "";
  if (state.likedThemes.length === 0) {
    return `<div class="empty-state">你还没有收藏主题，在主题广场点「♥ 点赞收藏」即可归档到这里。</div>`;
  }
  return `<div class="theme-grid" style="margin-top:20px">${state.likedThemes
    .map((t) => {
      const kInfo = resourceKindInfo(t.kind);
      return `
      <article class="theme-card" data-open-theme="${esc(t.id)}">
        <div class="card-body">
          <div class="card-title-row">
            <h3 class="card-title">${esc(t.name)} <small style="color:var(--ink-muted)">${esc(kInfo.shortLabel)} · v${t.revision}</small></h3>
            <span style="color:var(--accent);font-size:12.5px">♥ ${t.likesCount ?? 0}</span>
          </div>
          <p class="card-tagline">${esc(t.tagline || kInfo.taglinePlaceholder)}</p>
          <div class="card-meta">
            <span>by ${esc(t.author)}</span>
            <span>${t.downloads} 下载 · ${formatBytes(t.fileSizeBytes)}</span>
          </div>
        </div>
      </article>`;
    })
    .join("")}</div>`;
}

function renderMine(): string {
  if (!state.user) return "";
  if (state.myThemes.length === 0) {
    return `<div class="empty-state">你还没有发布作品，点击「发布资源」上传主题、气泡、手帐小组件或书籍详情页模板。</div>`;
  }
  return `<div class="theme-grid" style="margin-top:20px">${state.myThemes
    .map(
      (t) => `
      <div class="theme-card" style="cursor:default">
        <div class="card-body">
          <div class="card-title-row">
            <h3 class="card-title">${esc(t.name)} <small style="color:var(--ink-muted)">${esc(resourceKindInfo(t.kind).shortLabel)} · v${t.revision}</small></h3>
            <span style="font-size:12px;color:${t.status === "takedown" ? "#d93829" : "var(--accent)"}">${t.status === "takedown" ? "已下架" : "已上架"}</span>
          </div>
          <p class="card-tagline">${esc(t.changelog)}</p>
          <div class="card-meta"><span>${t.downloads} 次下载</span><span>${formatBytes(t.fileSizeBytes)}</span></div>
          <div class="actions-row" style="margin-top:10px">
            <button class="btn btn-primary" data-push-rev="${esc(t.id)}">推送新版本</button>
            <button class="btn" data-edit-meta="${esc(t.id)}">编辑信息</button>
            <button class="btn btn-danger" data-delete-theme="${esc(t.id)}">删除</button>
          </div>
        </div>
      </div>`
    )
    .join("")}</div>`;
}

function renderAdmin(): string {
  if (state.user?.role !== "admin") return "";
  if (state.reports.length === 0) return `<div class="empty-state">暂无举报记录。</div>`;
  return `<div class="form-stack" style="margin-top:20px">${state.reports
    .map(
      (r) => `
      <div class="catalog-url-box">
        <div>
          <strong>${esc(r.theme_name ?? r.theme_id)}</strong>（作者：${esc(r.author_name ?? "未知")} · 状态：${esc(r.theme_status ?? "已删")}）
          <div style="margin-top:4px">举报原因：${esc(r.reason)}</div>
        </div>
        ${
          r.theme_status === "published"
            ? `<div class="actions-row">
                 <button class="btn btn-danger" data-takedown="${esc(r.theme_id)}" data-reason="${esc(r.reason)}" data-ban="0">仅下架</button>
                 <button class="btn btn-danger" data-takedown="${esc(r.theme_id)}" data-reason="${esc(r.reason)}" data-ban="1">下架并封禁</button>
               </div>`
            : ""
        }
      </div>`
    )
    .join("")}</div>`;
}

function renderModal(): string {
  const m = state.modal;
  if (!m) return "";

  if (m.type === "auth") {
    return `
      <div class="modal-backdrop" id="modal-backdrop">
        <div class="modal-panel" style="max-width:440px" id="modal-inner">
          <div class="modal-header">
            <h2>登录 / 注册创作者账号</h2>
            <button class="btn btn-icon" id="modal-close">✕</button>
          </div>
          <div class="form-stack">
            ${
              state.config?.githubOAuthEnabled
                ? `<a class="btn" id="auth-github-link" style="justify-content:center;padding:10px 14px" href="/api/v1/auth/github${m.inviteCode.trim() ? `?inviteCode=${encodeURIComponent(m.inviteCode.trim())}` : ""}">使用 GitHub 一键登录</a>`
                : ""
            }
            <div class="field">
              <label>邮箱地址</label>
              <input id="auth-email" type="email" value="${esc(m.email)}" ${m.step === "verify" ? "disabled" : ""} placeholder="name@example.com" />
            </div>
            ${
              state.config?.inviteOnly && m.step === "email"
                ? `<div class="field"><label>邀请码（新账号必填，管理员或已有账号可留空）</label><input id="auth-invite" value="${esc(m.inviteCode)}" autocomplete="off" placeholder="请输入站点邀请码" /></div>`
                : ""
            }
            ${
              m.step === "verify"
                ? `<div class="field"><label>6 位数字验证码</label><input id="auth-code" value="${esc(m.code)}" maxlength="6" placeholder="123456" /></div>
                   <div class="field"><label>作者昵称（首次注册生效）</label><input id="auth-name" value="${esc(m.displayName)}" placeholder="留空默认使用邮箱前缀" /></div>`
                : ""
            }
            ${
              m.step === "email" && state.config?.turnstileSiteKey?.trim()
                ? `<div id="turnstile-slot"></div>`
                : ""
            }
            ${m.hint ? `<div class="notice-banner" style="margin-top:0">${esc(m.hint)}</div>` : ""}
            <div class="actions-row" style="justify-content:flex-end">
              ${
                m.step === "email"
                  ? `<button class="btn btn-primary" id="auth-send" ${m.busy ? "disabled" : ""}>${m.busy ? "发送中…" : "发送邮箱验证码"}</button>`
                  : `<button class="btn" id="auth-back">换邮箱</button>
                     <button class="btn btn-primary" id="auth-verify" ${m.busy ? "disabled" : ""}>${m.busy ? "验证中…" : "验证并登录"}</button>`
              }
            </div>
          </div>
        </div>
      </div>`;
  }

  if (m.type === "author") {
    const p = m.profile;
    return `
      <div class="modal-backdrop" id="modal-backdrop">
        <div class="modal-panel" id="modal-inner">
          <div class="modal-header">
            <div>
              <h2>${esc(p?.displayName || m.authorName)}</h2>
              <div class="brand-sub">${p ? `${p.worksCount} 件作品 · ${p.totalLikes} 次获赞 · ${p.totalDownloads} 次下载` : "创作者主页"}</div>
            </div>
            <button class="btn btn-icon" id="modal-close">✕</button>
          </div>
          ${
            m.loading
              ? `<div class="empty-state">正在载入创作者作品…</div>`
              : m.themes.length === 0
                ? `<div class="empty-state">该创作者暂未公开作品。</div>`
                : `<div class="theme-grid" style="margin-top:8px">${m.themes
                    .map(
                      (t) => `
                    <article class="theme-card" data-open-theme="${esc(t.id)}">
                      <div class="card-body">
                        <div class="card-title-row">
                          <h3 class="card-title">${esc(t.name)}</h3>
                          <span style="font-size:12px;color:var(--accent)">v${t.revision}</span>
                        </div>
                        <p class="card-tagline">${esc(t.tagline || resourceKindInfo(t.kind).taglinePlaceholder)}</p>
                        <div class="card-meta"><span>♥ ${t.likesCount ?? 0}</span><span>${t.downloads} 下载</span></div>
                      </div>
                    </article>`
                    )
                    .join("")}</div>`
          }
        </div>
      </div>`;
  }

  if (m.type === "detail") {
    const t = m.theme;
    const kInfo = resourceKindInfo(t.kind);
    const ext = t.fileExt || (t.kind === "bubble" ? "css" : t.kind === "widget" ? "guanyewidget.json" : t.kind === "bookDetail" ? "guanyedetail.json" : "qtheme");
    const revs =
      m.revisions.length > 0
        ? m.revisions
        : [{ revision: t.revision, changelog: t.changelog, fileSizeBytes: t.fileSizeBytes, sha256: t.sha256, createdAt: t.updatedAt }];
    return `
      <div class="modal-backdrop" id="modal-backdrop">
        <div class="modal-panel" id="modal-inner">
          <div class="modal-header">
            <div>
              <h2>${esc(t.name)} <small style="color:var(--accent)">v${t.revision}</small></h2>
              <div class="brand-sub">${esc(kInfo.label)} · 作者：<button type="button" class="author-link" data-open-author="${esc(t.authorId)}" data-author-name="${esc(t.author)}">${esc(t.author)}</button> · ${formatBytes(t.fileSizeBytes)} · ${t.downloads} 次下载</div>
            </div>
            <button class="btn btn-icon" id="modal-close">✕</button>
          </div>
          ${
            t.previewImages.length > 0
              ? `<div class="preview-strip" style="margin-bottom:14px">${t.previewImages
                  .map(
                    (src, i) =>
                      `<img src="${esc(src)}" alt="${esc(t.name)} 预览 ${i + 1}" data-lightbox-src="${esc(src)}" style="cursor:zoom-in" />`
                  )
                  .join("")}</div>`
              : ""
          }
          ${
            m.lightboxSrc
              ? `<div id="preview-lightbox" style="position:fixed;inset:0;z-index:200;background:rgba(0,0,0,0.82);display:flex;align-items:center;justify-content:center;padding:24px;cursor:zoom-out">
                   <img src="${esc(m.lightboxSrc)}" alt="预览大图" style="max-width:92vw;max-height:88vh;border-radius:16px;box-shadow:0 20px 60px rgba(0,0,0,0.45)" />
                 </div>`
              : ""
          }
          ${renderSandboxPreview(t, m.previewDark)}
          <p style="margin-top:14px;color:var(--ink-secondary);line-height:1.6">${esc(t.tagline || kInfo.taglinePlaceholder)}</p>
          <div class="tags-strip" style="margin-bottom:16px">${t.tags.map((tag) => `<span class="tag-chip">${esc(tag)}</span>`).join("")}</div>
          <div class="actions-row" style="flex-wrap:wrap;margin-bottom:18px">
            <a class="btn btn-primary" href="${esc(deepLink(t))}">在观页 App 中安装</a>
            <a class="btn" href="${esc(t.downloadURL)}">下载 .${esc(ext)}</a>
            <button class="btn ${t.likedByMe ? "btn-primary" : ""}" id="btn-like-theme">${t.likedByMe ? "♥ 已收藏" : "♡ 点赞收藏"} (${t.likesCount ?? 0})</button>
            <button class="btn" id="btn-share-theme">复制分享链</button>
            ${
              state.user && (state.user.id === t.authorId || state.user.role === "admin")
                ? `<button class="btn" id="btn-replace-previews" ${m.previewBusy ? "disabled" : ""}>${m.previewBusy ? "上传截图中…" : "更换预览图"}</button>
                   <input id="replace-previews-input" type="file" accept="image/*" multiple style="display:none" />`
                : ""
            }
            <button class="btn" id="btn-report-theme">举报</button>
          </div>
          <div style="margin-bottom:18px">
            <strong style="font-size:13.5px">评论讨论 (${m.comments.length})</strong>
            <div class="comment-composer">
              <input id="comment-input" value="${esc(m.commentDraft)}" maxlength="300" placeholder="${state.user ? "说说这套主题的配色或使用感受…" : "登录后可发表评论"}" ${state.user ? "" : "disabled"} />
              <button class="btn btn-primary" id="btn-post-comment" ${!state.user || m.commentBusy ? "disabled" : ""}>${m.commentBusy ? "发送中…" : "发送"}</button>
            </div>
            <div class="form-stack" style="margin-top:10px">
              ${
                m.comments.length === 0
                  ? `<div class="brand-sub">暂无评论，来抢第一个沙发。</div>`
                  : m.comments
                      .map(
                        (c) => `
                    <div class="comment-item">
                      <div style="display:flex;justify-content:space-between;align-items:center;font-size:12px">
                        <strong>${esc(c.authorName)}</strong>
                        <span style="color:var(--ink-muted)">${new Date(c.createdAt).toLocaleDateString("zh-CN")}${
                          state.user && (state.user.id === c.userId || state.user.role === "admin")
                            ? ` · <button type="button" class="author-link" data-del-comment="${esc(c.id)}" style="color:#d93829">删除</button>`
                            : ""
                        }</span>
                      </div>
                      <div style="margin-top:4px;font-size:13px;color:var(--ink-secondary)">${esc(c.body)}</div>
                    </div>`
                      )
                      .join("")
              }
            </div>
          </div>
          <div>
            <strong style="font-size:13.5px">版本更新日志</strong>
            <div class="form-stack" style="margin-top:10px">
              ${revs
                .map(
                  (rev) => `
                  <div style="padding:10px 12px;border-radius:12px;background:var(--bg);border:1px solid var(--border);font-size:13px">
                    <div style="display:flex;justify-content:space-between;font-weight:600">
                      <span>v${rev.revision}</span>
                      <span style="color:var(--ink-muted);font-weight:400">${new Date(rev.createdAt).toLocaleDateString("zh-CN")} · ${formatBytes(rev.fileSizeBytes)}</span>
                    </div>
                    <div style="margin-top:4px;color:var(--ink-secondary)">${esc(rev.changelog)}</div>
                  </div>`
                )
                .join("")}
            </div>
          </div>
        </div>
      </div>`;
  }

  if (m.type === "createBooklist") {
    return `
      <div class="modal-backdrop" id="modal-backdrop">
        <div class="modal-panel" id="modal-inner">
          <div class="modal-header">
            <h2>发布私人书单</h2>
            <button class="btn btn-icon" id="modal-close">✕</button>
          </div>
          <div class="form-stack">
            <div class="field"><label>书单标题</label><input id="bl-title" value="${esc(m.title)}" maxlength="60" placeholder="例如：近三年最稳的历史穿越神作" /></div>
            <div class="field"><label>一句话导语</label><input id="bl-tagline" value="${esc(m.tagline)}" maxlength="160" placeholder="适合书荒急救，节奏紧凑不水字数" /></div>
            <div class="field"><label>标签（逗号分隔，最多 6 个）</label><input id="bl-tags" value="${esc(m.tagsText)}" placeholder="历史, 权谋, 完结" /></div>
            <div class="field">
              <label>推荐书籍列表（每行一本，格式：书名 | 作者 | 评分1-5 | 短评）</label>
              <textarea id="bl-books" rows="6" placeholder="绍宋 | 榴弹怕水 | 5 | 历史文天花板，气节与细节拉满">${esc(m.rawBooksText)}</textarea>
            </div>
            ${m.error ? `<div class="notice-banner" style="margin-top:0;color:#d93829">${esc(m.error)}</div>` : ""}
            <div class="actions-row" style="justify-content:flex-end">
              <button class="btn" id="bl-cancel">取消</button>
              <button class="btn btn-primary" id="bl-submit" ${m.busy ? "disabled" : ""}>${m.busy ? "发布中…" : "发布到书荒广场"}</button>
            </div>
          </div>
        </div>
      </div>`;
  }

  if (m.type === "editMeta") {
    return `
      <div class="modal-backdrop" id="modal-backdrop">
        <div class="modal">
          <div class="modal-head">
            <h2 class="modal-title">编辑作品信息 · ${esc(m.theme.name)}</h2>
            <button class="btn" id="modal-close">关闭</button>
          </div>
          <div class="form-stack">
            <div class="field"><label>作品名称</label><input id="em-name" value="${esc(m.name)}" maxlength="40" /></div>
            <div class="field"><label>一句话简介</label><input id="em-tagline" value="${esc(m.tagline)}" maxlength="80" /></div>
            <div class="field"><label>标签（逗号分隔，最多 6 个）</label><input id="em-tags" value="${esc(m.tagsText)}" /></div>
            ${m.error ? `<div class="banner" style="border-color:rgba(217,56,41,.4);color:#d93829">${esc(m.error)}</div>` : ""}
            <div class="actions-row" style="justify-content:flex-end">
              <button class="btn" id="em-cancel">取消</button>
              <button class="btn btn-primary" id="em-submit" ${m.busy ? "disabled" : ""}>${m.busy ? "保存中…" : "保存修改"}</button>
            </div>
          </div>
        </div>
      </div>`;
  }

  // Upload / Push Revision modal
  const kInfo = resourceKindInfo(m.kind);
  return `
    <div class="modal-backdrop" id="modal-backdrop">
      <div class="modal-panel" id="modal-inner">
        <div class="modal-header">
          <h2>${m.mode === "update" ? `推送新版 · ${esc(m.existing?.name ?? "")} (→ v${(m.existing?.revision ?? 0) + 1})` : `发布新${esc(kInfo.label)}`}</h2>
          <button class="btn btn-icon" id="modal-close">✕</button>
        </div>
        <div class="form-stack">
          <div class="field">
            <label>资源分类</label>
            <div class="kind-strip" style="margin-top:0">
              ${RESOURCE_KINDS.map(
                (k) =>
                  `<button type="button" class="kind-pill ${m.kind === k.key ? "active" : ""}" data-upload-kind="${k.key}" ${m.mode === "update" ? "disabled" : ""}>${esc(k.label)}</button>`
              ).join("")}
            </div>
            <div class="brand-sub" style="margin-top:6px">
              需要让 AI 帮你生成？<a href="#docs/${m.kind}" id="up-open-doc" style="color:var(--accent);font-weight:600;text-decoration:none">查看「${esc(getAiDoc(m.kind).title)}」→</a>
            </div>
          </div>
          <label class="dropzone">
            <!-- Omit accept attribute so iOS Safari Files picker never grays out custom extensions (.qtheme / .guanyewidget / .styles) -->
            <input id="up-archive" type="file" style="display:none" />
            <div style="font-weight:600">${m.archiveFile ? esc(m.archiveFile.name) : esc(kInfo.dropzoneTitle)}</div>
            <div class="brand-sub" style="margin-top:4px">${esc(kInfo.dropzoneHint)}</div>
          </label>
          ${m.parseNote ? `<div class="notice-banner" style="margin-top:0">${esc(m.parseNote)}</div>` : ""}
          <div class="field"><label>名称</label><input id="up-name" value="${esc(m.name)}" placeholder="${esc(kInfo.namePlaceholder)}" /></div>
          <div class="field"><label>一句话简介</label><input id="up-tagline" value="${esc(m.tagline)}" placeholder="${esc(kInfo.taglinePlaceholder)}" /></div>
          <div class="field"><label>标签（逗号分隔，最多 6 个）</label><input id="up-tags" value="${esc(m.tagsText)}" /></div>
          <div class="field"><label>${m.mode === "update" ? "本次更新日志（App 内可见）" : "版本说明"}</label><textarea id="up-changelog" rows="2">${esc(m.changelog)}</textarea></div>
          <div class="field">
            <label>预览截图（可选，最多 4 张，自动压成 WebP）</label>
            <input id="up-previews" type="file" accept="image/*" multiple />
            ${m.previewFiles.length ? `<div class="brand-sub" style="margin-top:6px">已准备 ${m.previewFiles.length} 张 WebP（共 ${formatBytes(m.previewFiles.reduce((s, f) => s + f.size, 0))}）</div>` : ""}
          </div>
          ${state.config?.turnstileSiteKey?.trim() ? `<div id="turnstile-slot"></div>` : ""}
          ${m.error ? `<div class="notice-banner" style="margin-top:0;color:#d93829">${esc(m.error)}</div>` : ""}
          <div class="actions-row" style="justify-content:flex-end">
            <button class="btn" id="up-cancel">取消</button>
            <button class="btn btn-primary" id="up-submit" ${m.busy || !m.archiveFile ? "disabled" : ""}>${m.busy ? "上传发布中…" : m.mode === "update" ? "发布新版本" : "立即上架"}</button>
          </div>
        </div>
      </div>
    </div>`;
}

function bindEvents(): void {
  document.querySelectorAll<HTMLElement>("[data-tab]").forEach((el) => {
    el.onclick = () => {
      const next = el.dataset.tab as TabKey;
      if (next === "docs") {
        openDocsTab();
        return;
      }
      state.tab = next;
      if (next === "booklists" && state.booklists.length === 0 && !state.booklistsLoading) {
        void loadBooklists();
      }
      if (next === "cloud" && state.user && !state.cloudLoading) {
        void loadCloudStatus();
      }
      if (window.location.hash.startsWith("#docs")) {
        history.replaceState(null, "", window.location.pathname + window.location.search);
      }
      render();
    };
  });

  (document.getElementById("bl-search-input") as HTMLInputElement | null)?.addEventListener("input", (e) => {
    state.booklistQuery = (e.target as HTMLInputElement).value;
    render();
    const el = document.getElementById("bl-search-input") as HTMLInputElement | null;
    if (el) {
      el.focus();
      el.setSelectionRange(el.value.length, el.value.length);
    }
  });

  document.querySelectorAll<HTMLElement>("[data-bl-sort]").forEach((el) => {
    el.onclick = () => {
      state.booklistSort = (el.dataset.blSort as "latest" | "liked" | "imported") || "latest";
      render();
    };
  });

  document.getElementById("btn-new-booklist")?.addEventListener("click", () => {
    if (!state.user) {
      openAuthModal();
      return;
    }
    state.modal = {
      type: "createBooklist",
      title: "",
      tagline: "",
      tagsText: "完结, 口碑",
      rawBooksText: "",
      error: null,
      busy: false,
    };
    render();
  });

  document.querySelectorAll<HTMLElement>("[data-bl-like]").forEach((el) => {
    el.onclick = async () => {
      if (!state.user) {
        openAuthModal();
        return;
      }
      const id = el.dataset.blLike;
      if (!id) return;
      try {
        const res = await hubApi.toggleBooklistLike(id);
        state.booklists = state.booklists.map((b) =>
          b.id === id ? { ...b, likedByMe: res.liked, likesCount: res.likesCount } : b
        );
        render();
      } catch (err) {
        state.banner = err instanceof Error ? err.message : "操作失败";
        render();
      }
    };
  });

  document.querySelectorAll<HTMLElement>("[data-bl-import]").forEach((el) => {
    el.onclick = () => {
      const id = el.dataset.blImport;
      if (id) void hubApi.recordBooklistImport(id).catch(() => {});
    };
  });

  document.querySelectorAll<HTMLElement>("[data-bl-delete]").forEach((el) => {
    el.onclick = async () => {
      const id = el.dataset.blDelete;
      if (!id || !confirm("确认删除这份书单？")) return;
      try {
        await hubApi.deleteBooklist(id);
        state.booklists = state.booklists.filter((b) => b.id !== id);
        render();
      } catch (err) {
        state.banner = err instanceof Error ? err.message : "删除失败";
        render();
      }
    };
  });

  document.getElementById("btn-cloud-login")?.addEventListener("click", () => openAuthModal());
  document.getElementById("btn-cloud-refresh")?.addEventListener("click", () => void loadCloudStatus());
  document.getElementById("btn-cloud-export-md")?.addEventListener("click", async () => {
    if (!state.cloudStatus) return;
    try {
      const snapshot = await hubApi.getCloudSyncSnapshot();
      const hasNotesArray = Array.isArray(snapshot.localNotes) || Array.isArray(snapshot.notes);
      const md = hasNotesArray
        ? buildFullCloudNotesMarkdown(snapshot, {
            updatedAt: state.cloudStatus.updatedAt,
            deviceName: state.cloudStatus.deviceName,
          })
        : buildCloudNotesMarkdown(state.cloudStatus);
      const blob = new Blob([md], { type: "text/markdown;charset=utf-8" });
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = "guanye-cloud-notes.md";
      a.click();
      URL.revokeObjectURL(url);
    } catch (err) {
      state.banner = err instanceof Error ? err.message : "导出云端阅读笔记失败";
      render();
    }
  });
  (document.getElementById("cloud-search-input") as HTMLInputElement | null)?.addEventListener("input", (e) => {
    state.cloudQuery = (e.target as HTMLInputElement).value;
    render();
    const el = document.getElementById("cloud-search-input") as HTMLInputElement | null;
    if (el) {
      el.focus();
      el.setSelectionRange(el.value.length, el.value.length);
    }
  });

  document.querySelectorAll<HTMLElement>("[data-doc-kind]").forEach((el) => {
    el.onclick = () => {
      const k = el.dataset.docKind as ResourceKind;
      if (k) openDocsTab(k);
    };
  });

  document.getElementById("btn-copy-doc-full")?.addEventListener("click", async () => {
    const md = state.docsCache[state.activeDoc];
    if (!md) return;
    await copyText(md);
    state.copiedDocMode = "full";
    render();
    setTimeout(() => {
      if (state.copiedDocMode === "full") {
        state.copiedDocMode = null;
        render();
      }
    }, 1800);
  });

  document.getElementById("btn-copy-doc-prompt")?.addEventListener("click", async () => {
    const md = state.docsCache[state.activeDoc];
    const promptText = md ? extractFirstPromptBlock(md) : null;
    if (!promptText) return;
    await copyText(promptText);
    state.copiedDocMode = "prompt";
    render();
    setTimeout(() => {
      if (state.copiedDocMode === "prompt") {
        state.copiedDocMode = null;
        render();
      }
    }, 1800);
  });

  document.getElementById("btn-doc-publish")?.addEventListener("click", () => {
    state.activeKind = state.activeDoc;
    if (state.user) openUploadModal("create");
    else openAuthModal();
  });

  document.getElementById("btn-theme-mode")?.addEventListener("click", () => {
    state.dark = !state.dark;
    render();
  });

  document.getElementById("btn-publish")?.addEventListener("click", () => {
    if (state.user) openUploadModal("create");
    else openAuthModal();
  });

  document.getElementById("btn-login")?.addEventListener("click", openAuthModal);

  document.getElementById("btn-logout")?.addEventListener("click", async () => {
    await hubApi.logout();
    state.user = null;
    state.myThemes = [];
    state.tab = "gallery";
    state.banner = "已退出登录";
    render();
  });

  document.getElementById("btn-copy-catalog")?.addEventListener("click", async () => {
    await navigator.clipboard.writeText(catalogUrl());
    state.copiedCatalog = true;
    render();
    setTimeout(() => {
      state.copiedCatalog = false;
      render();
    }, 1800);
  });

  document.getElementById("btn-refresh")?.addEventListener("click", () => void loadAll());

  const searchInput = document.getElementById("search-input") as HTMLInputElement | null;
  if (searchInput) {
    searchInput.oninput = () => {
      const pos = searchInput.selectionStart ?? searchInput.value.length;
      state.query = searchInput.value;
      render();
      const next = document.getElementById("search-input") as HTMLInputElement | null;
      next?.focus();
      next?.setSelectionRange(pos, pos);
    };
  }

  document.querySelectorAll<HTMLElement>("[data-sort]").forEach((el) => {
    el.onclick = () => {
      state.sortBy = el.dataset.sort as "latest" | "popular" | "liked";
      render();
    };
  });

  document.querySelectorAll<HTMLElement>("[data-kind]").forEach((el) => {
    el.onclick = () => {
      state.activeKind = (el.dataset.kind as "all" | ResourceKind) || "all";
      state.activeTag = null;
      render();
    };
  });

  document.querySelectorAll<HTMLElement>("[data-tag]").forEach((el) => {
    el.onclick = () => {
      const t = el.dataset.tag || null;
      state.activeTag = state.activeTag === t ? null : t;
      render();
    };
  });

  document.querySelectorAll<HTMLElement>("[data-open-author]").forEach((el) => {
    el.onclick = (e) => {
      e.stopPropagation();
      const authorId = el.dataset.openAuthor;
      const authorName = el.dataset.authorName || "创作者";
      if (authorId) void openAuthorModal(authorId, authorName);
    };
  });

  document.querySelectorAll<HTMLElement>("[data-open-theme]").forEach((el) => {
    el.onclick = () => {
      const id = el.dataset.openTheme;
      const found =
        state.themes.find((t) => t.id === id) ||
        state.likedThemes.find((t) => t.id === id) ||
        (state.modal?.type === "author" ? state.modal.themes.find((t) => t.id === id) : undefined);
      if (found) void openDetailModal(found);
    };
  });

  document.querySelectorAll<HTMLElement>("[data-push-rev]").forEach((el) => {
    el.onclick = () => {
      const found = state.myThemes.find((t) => t.id === el.dataset.pushRev);
      if (found) openUploadModal("update", found);
    };
  });

  document.querySelectorAll<HTMLElement>("[data-edit-meta]").forEach((el) => {
    el.onclick = () => {
      const found = state.myThemes.find((t) => t.id === el.dataset.editMeta);
      if (!found) return;
      state.modal = {
        type: "editMeta",
        theme: found,
        name: found.name,
        tagline: found.tagline || "",
        tagsText: (found.tags || []).join(", "),
        error: null,
        busy: false,
      };
      render();
    };
  });

  document.querySelectorAll<HTMLElement>("[data-delete-theme]").forEach((el) => {
    el.onclick = async () => {
      const found = state.myThemes.find((t) => t.id === el.dataset.deleteTheme);
      if (!found || !confirm(`确认删除主题「${found.name}」？`)) return;
      await hubApi.deleteTheme(found.id);
      state.banner = `已删除「${found.name}」`;
      await loadAll();
    };
  });

  document.querySelectorAll<HTMLElement>("[data-takedown]").forEach((el) => {
    el.onclick = async () => {
      const id = el.dataset.takedown!;
      const reason = el.dataset.reason || "违反社区规范";
      const ban = el.dataset.ban === "1";
      if (ban && !confirm("确认下架主题并封禁作者账号？")) return;
      await hubApi.takedownTheme(id, reason, ban);
      state.banner = ban ? "已下架并封禁作者" : "已下架主题并刷新 catalog.json";
      await loadAll();
    };
  });

  // Modal bindings
  const closeModal = () => {
    state.modal = null;
    render();
  };
  document.getElementById("modal-backdrop")?.addEventListener("click", (e) => {
    if (e.target === e.currentTarget) closeModal();
  });
  document.getElementById("modal-close")?.addEventListener("click", closeModal);
  document.getElementById("up-cancel")?.addEventListener("click", closeModal);

  const m = state.modal;
  if (m?.type === "auth") {
    (document.getElementById("auth-email") as HTMLInputElement | null)?.addEventListener("input", (e) => {
      m.email = (e.target as HTMLInputElement).value;
    });
    (document.getElementById("auth-invite") as HTMLInputElement | null)?.addEventListener("input", (e) => {
      m.inviteCode = (e.target as HTMLInputElement).value;
      const ghLink = document.getElementById("auth-github-link") as HTMLAnchorElement | null;
      if (ghLink) {
        ghLink.href = `/api/v1/auth/github${m.inviteCode.trim() ? `?inviteCode=${encodeURIComponent(m.inviteCode.trim())}` : ""}`;
      }
    });
    (document.getElementById("auth-code") as HTMLInputElement | null)?.addEventListener("input", (e) => {
      m.code = (e.target as HTMLInputElement).value;
    });
    (document.getElementById("auth-name") as HTMLInputElement | null)?.addEventListener("input", (e) => {
      m.displayName = (e.target as HTMLInputElement).value;
    });
    document.getElementById("auth-back")?.addEventListener("click", () => {
      m.step = "email";
      m.hint = null;
      render();
    });
    document.getElementById("auth-send")?.addEventListener("click", async () => {
      const siteKey = state.config?.turnstileSiteKey?.trim() || "";
      if (siteKey && !m.turnstileToken) {
        m.hint = "请先完成人机验证后再发送验证码";
        render();
        return;
      }
      const turnstileToken = m.turnstileToken;
      m.busy = true;
      m.hint = null;
      render();
      try {
        const res = await hubApi.sendOtp(m.email, turnstileToken, m.inviteCode);
        m.step = "verify";
        m.hint = res.devCode ? `${res.message}（验证码：${res.devCode}）` : res.message;
      } catch (e) {
        m.turnstileToken = "";
        m.hint = e instanceof Error ? e.message : "发送失败";
      } finally {
        m.busy = false;
        render();
      }
    });
    document.getElementById("auth-verify")?.addEventListener("click", async () => {
      m.busy = true;
      m.hint = null;
      render();
      try {
        const res = await hubApi.verifyOtp(m.email, m.code, m.displayName, m.inviteCode);
        state.user = res.user;
        state.modal = null;
        state.banner = `欢迎回来，${res.user.displayName}`;
        await loadAll();
      } catch (e) {
        m.hint = e instanceof Error ? e.message : "验证失败";
        m.busy = false;
        render();
      }
    });
  } else if (m?.type === "detail") {
    document.getElementById("btn-toggle-sandbox-mode")?.addEventListener("click", () => {
      m.previewDark = !m.previewDark;
      render();
    });
    document.querySelectorAll<HTMLElement>("[data-lightbox-src]").forEach((el) => {
      el.onclick = () => {
        m.lightboxSrc = el.dataset.lightboxSrc || null;
        render();
      };
    });
    document.getElementById("preview-lightbox")?.addEventListener("click", () => {
      m.lightboxSrc = null;
      render();
    });
    document.getElementById("btn-share-theme")?.addEventListener("click", async () => {
      const url = shareThemeUrl(m.theme.id);
      await copyText(url);
      state.banner = `已复制分享链接：${url}`;
      render();
    });
    document.getElementById("btn-replace-previews")?.addEventListener("click", () => {
      (document.getElementById("replace-previews-input") as HTMLInputElement | null)?.click();
    });
    (document.getElementById("replace-previews-input") as HTMLInputElement | null)?.addEventListener("change", async (e) => {
      const picked = Array.from((e.target as HTMLInputElement).files ?? []).slice(0, 3);
      if (picked.length === 0) return;
      m.previewBusy = true;
      render();
      try {
        const form = new FormData();
        for (const f of picked) {
          form.append("previews", await compressPreviewImage(f));
        }
        const res = await hubApi.updateThemePreviews(m.theme.id, form);
        if (res.theme) {
          m.theme = res.theme;
          const idx = state.themes.findIndex((x) => x.id === res.theme.id);
          if (idx >= 0) state.themes[idx] = res.theme;
          const myIdx = state.myThemes.findIndex((x) => x.id === res.theme.id);
          if (myIdx >= 0) state.myThemes[myIdx] = res.theme;
        }
        state.banner = `已更新「${m.theme.name}」的预览截图（${m.theme.previewImages.length} 张）`;
      } catch (err) {
        state.banner = err instanceof Error ? err.message : "上传预览图失败";
      } finally {
        m.previewBusy = false;
        render();
      }
    });
    document.getElementById("btn-like-theme")?.addEventListener("click", async () => {
      if (!state.user) {
        openAuthModal();
        return;
      }
      try {
        const res = await hubApi.toggleLike(m.theme.id);
        m.theme.likedByMe = res.liked;
        m.theme.likesCount = res.likesCount;
        const inList = state.themes.find((x) => x.id === m.theme.id);
        if (inList) {
          inList.likedByMe = res.liked;
          inList.likesCount = res.likesCount;
        }
        state.likedThemes = res.liked
          ? [m.theme, ...state.likedThemes.filter((x) => x.id !== m.theme.id)]
          : state.likedThemes.filter((x) => x.id !== m.theme.id);
        render();
      } catch (err) {
        state.banner = err instanceof Error ? err.message : "操作失败";
        render();
      }
    });
    (document.getElementById("comment-input") as HTMLInputElement | null)?.addEventListener("input", (e) => {
      m.commentDraft = (e.target as HTMLInputElement).value;
    });
    document.getElementById("btn-post-comment")?.addEventListener("click", async () => {
      if (!state.user) {
        openAuthModal();
        return;
      }
      if (m.commentDraft.trim().length < 2) {
        state.banner = "评论至少需要 2 个字";
        render();
        return;
      }
      m.commentBusy = true;
      render();
      try {
        const res = await hubApi.postComment(m.theme.id, m.commentDraft.trim());
        m.comments = [res.comment, ...m.comments];
        m.commentDraft = "";
      } catch (err) {
        state.banner = err instanceof Error ? err.message : "发表评论失败";
      } finally {
        m.commentBusy = false;
        render();
      }
    });
    document.querySelectorAll<HTMLElement>("[data-del-comment]").forEach((el) => {
      el.onclick = async () => {
        const cid = el.dataset.delComment;
        if (!cid) return;
        await hubApi.deleteComment(m.theme.id, cid);
        m.comments = m.comments.filter((c) => c.id !== cid);
        render();
      };
    });
    document.getElementById("btn-report-theme")?.addEventListener("click", async () => {
      const reason = prompt("请简要说明举报原因（如侵权、违规图片、包损坏等）：");
      if (!reason || reason.trim().length < 2) return;
      const res = await hubApi.reportTheme(m.theme.id, reason.trim());
      state.banner = res.message;
      render();
    });
  } else if (m?.type === "editMeta") {
    document.getElementById("em-cancel")?.addEventListener("click", closeModal);
    (document.getElementById("em-name") as HTMLInputElement | null)?.addEventListener("input", (e) => {
      m.name = (e.target as HTMLInputElement).value;
    });
    (document.getElementById("em-tagline") as HTMLInputElement | null)?.addEventListener("input", (e) => {
      m.tagline = (e.target as HTMLInputElement).value;
    });
    (document.getElementById("em-tags") as HTMLInputElement | null)?.addEventListener("input", (e) => {
      m.tagsText = (e.target as HTMLInputElement).value;
    });
    document.getElementById("em-submit")?.addEventListener("click", async () => {
      if (m.name.trim().length < 2) {
        m.error = "名称长度需在 2-40 字之间";
        render();
        return;
      }
      m.busy = true;
      m.error = null;
      render();
      try {
        const res = await hubApi.updateThemeMeta(m.theme.id, {
          name: m.name.trim(),
          tagline: m.tagline.trim(),
          tags: m.tagsText,
        });
        state.modal = null;
        state.banner = `已更新作品信息「${res.theme.name}」`;
        await loadAll();
      } catch (err) {
        m.error = err instanceof Error ? err.message : "保存失败";
        m.busy = false;
        render();
      }
    });
  } else if (m?.type === "createBooklist") {
    document.getElementById("bl-cancel")?.addEventListener("click", () => {
      state.modal = null;
      render();
    });
    (document.getElementById("bl-title") as HTMLInputElement | null)?.addEventListener("input", (e) => {
      m.title = (e.target as HTMLInputElement).value;
    });
    (document.getElementById("bl-tagline") as HTMLInputElement | null)?.addEventListener("input", (e) => {
      m.tagline = (e.target as HTMLInputElement).value;
    });
    (document.getElementById("bl-tags") as HTMLInputElement | null)?.addEventListener("input", (e) => {
      m.tagsText = (e.target as HTMLInputElement).value;
    });
    (document.getElementById("bl-books") as HTMLTextAreaElement | null)?.addEventListener("input", (e) => {
      m.rawBooksText = (e.target as HTMLTextAreaElement).value;
    });
    document.getElementById("bl-submit")?.addEventListener("click", async () => {
      const items = m.rawBooksText
        .split(/\r?\n/)
        .map((line) => line.trim())
        .filter(Boolean)
        .map((line) => {
          const [title = "", author = "", ratingRaw = "5", review = ""] = line.split("|").map((s) => s.trim());
          return { title, author, rating: Number(ratingRaw) || 5, review };
        })
        .filter((i) => i.title.length > 0);
      if (!m.title.trim() || items.length === 0) {
        m.error = "请填写书单标题，并至少添加 1 本书籍";
        render();
        return;
      }
      m.busy = true;
      m.error = null;
      render();
      try {
        const res = await hubApi.createBooklist({
          title: m.title.trim(),
          tagline: m.tagline.trim(),
          tags: m.tagsText
            .split(/[,，]/)
            .map((s) => s.trim())
            .filter(Boolean)
            .slice(0, 6),
          items,
        });
        state.booklists = [res.booklist, ...state.booklists];
        state.modal = null;
        state.banner = `书单「${res.booklist.title}」已发布！`;
        render();
      } catch (err) {
        m.error = err instanceof Error ? err.message : "发布失败";
        m.busy = false;
        render();
      }
    });
  } else if (m?.type === "upload") {
    document.getElementById("up-open-doc")?.addEventListener("click", (e) => {
      e.preventDefault();
      openDocsTab(m.kind);
    });
    document.querySelectorAll<HTMLElement>("[data-upload-kind]").forEach((el) => {
      el.onclick = () => {
        if (m.mode === "update") return;
        const nextKind = el.dataset.uploadKind as ResourceKind;
        if (!nextKind || nextKind === m.kind) return;
        const prevInfo = resourceKindInfo(m.kind);
        const nextInfo = resourceKindInfo(nextKind);
        m.kind = nextKind;
        m.archiveFile = null;
        m.parseNote = null;
        m.error = null;
        if (!m.tagsText.trim() || m.tagsText.trim() === prevInfo.defaultTag) {
          m.tagsText = nextInfo.defaultTag;
        }
        m.accentHex = nextInfo.defaultAccent;
        m.baseSkin = nextKind === "theme" ? "pureGlass" : nextKind;
        render();
      };
    });
    (document.getElementById("up-name") as HTMLInputElement | null)?.addEventListener("input", (e) => {
      m.name = (e.target as HTMLInputElement).value;
    });
    (document.getElementById("up-tagline") as HTMLInputElement | null)?.addEventListener("input", (e) => {
      m.tagline = (e.target as HTMLInputElement).value;
    });
    (document.getElementById("up-tags") as HTMLInputElement | null)?.addEventListener("input", (e) => {
      m.tagsText = (e.target as HTMLInputElement).value;
    });
    (document.getElementById("up-changelog") as HTMLTextAreaElement | null)?.addEventListener("input", (e) => {
      m.changelog = (e.target as HTMLTextAreaElement).value;
    });
    (document.getElementById("up-archive") as HTMLInputElement | null)?.addEventListener("change", async (e) => {
      const file = (e.target as HTMLInputElement).files?.[0];
      if (!file) return;
      m.error = null;
      try {
        const meta = await parseResourceFile(file, m.kind);
        m.archiveFile = file;
        if (m.mode === "create" || !m.name) m.name = meta.name;
        if (m.mode === "create" && meta.tagline) m.tagline = meta.tagline;
        m.accentHex = meta.accentHex;
        m.canvasLightHex = meta.canvasLightHex;
        m.canvasDarkHex = meta.canvasDarkHex;
        m.baseSkin = meta.baseSkin;
        m.minAppSchema = meta.schemaVersion;
        m.previewManifest = meta.previewManifest;
        m.parseNote = meta.summaryNote;
      } catch (err) {
        m.archiveFile = null;
        m.error = err instanceof Error ? err.message : "解析文件失败";
      }
      render();
    });
    (document.getElementById("up-previews") as HTMLInputElement | null)?.addEventListener("change", async (e) => {
      const files = (e.target as HTMLInputElement).files;
      if (!files) return;
      m.error = null;
      try {
        const out: File[] = [];
        for (const f of Array.from(files).slice(0, 4)) out.push(await compressPreviewImage(f));
        m.previewFiles = out;
      } catch (err) {
        m.error = err instanceof Error ? err.message : "预览图处理失败";
      }
      render();
    });
    document.getElementById("up-submit")?.addEventListener("click", async () => {
      if (!m.archiveFile || !m.name.trim()) {
        m.error = "请先选择文件并填写名称";
        render();
        return;
      }
      const siteKey = state.config?.turnstileSiteKey?.trim() || "";
      if (siteKey && !m.turnstileToken) {
        m.error = "请先完成人机验证后再发布";
        render();
        return;
      }
      const turnstileToken = m.turnstileToken;
      m.busy = true;
      m.error = null;
      render();
      try {
        const form = new FormData();
        if (turnstileToken) {
          form.append("turnstileToken", turnstileToken);
        }
        form.append("kind", m.kind);
        form.append("archive", m.archiveFile);
        form.append("name", m.name.trim());
        form.append("tagline", m.tagline.trim());
        form.append("tags", m.tagsText);
        form.append("changelog", m.changelog.trim() || (m.mode === "update" ? "常规优化与修复" : "首次发布"));
        form.append("accentHex", m.accentHex);
        form.append("canvasLightHex", m.canvasLightHex);
        form.append("canvasDarkHex", m.canvasDarkHex);
        form.append("baseSkin", m.baseSkin);
        form.append("minAppSchema", String(m.minAppSchema));
        if (m.previewManifest) {
          form.append("previewManifest", JSON.stringify(m.previewManifest));
        }
        for (const p of m.previewFiles) form.append("previews", p);

        const res =
          m.mode === "update" && m.existing
            ? await hubApi.pushRevision(m.existing.id, form)
            : await hubApi.publishTheme(form);
        const kindLabel = resourceKindInfo(m.kind).shortLabel;
        state.modal = null;
        state.banner =
          m.mode === "update"
            ? `${kindLabel}「${res.theme.name}」已更新至 v${res.theme.revision}！`
            : `${kindLabel}「${res.theme.name}」v${res.theme.revision} 已发布上线！`;
        await loadAll();
      } catch (err) {
        m.turnstileToken = "";
        m.error = err instanceof Error ? err.message : "上传失败";
        m.busy = false;
        render();
      }
    });
  }
}

async function loadBooklists(): Promise<void> {
  state.booklistsLoading = true;
  render();
  try {
    const res = await hubApi.listBooklists({ sort: state.booklistSort });
    state.booklists = res.booklists;
  } catch (e) {
    state.banner = e instanceof Error ? e.message : "加载书荒广场失败";
  } finally {
    state.booklistsLoading = false;
    render();
  }
}

async function loadCloudStatus(): Promise<void> {
  if (!state.user) return;
  state.cloudLoading = true;
  render();
  try {
    state.cloudStatus = await hubApi.getCloudSyncStatus();
  } catch (e) {
    state.banner = e instanceof Error ? e.message : "加载云空间状态失败";
  } finally {
    state.cloudLoading = false;
    render();
  }
}

const initialHash = window.location.hash.match(/^#docs(?:\/(theme|bubble|widget|bookDetail))?$/);
if (initialHash) {
  state.tab = "docs";
  state.activeDoc = (initialHash[1] as ResourceKind) || "theme";
  void loadDoc(state.activeDoc);
}

void loadAll().then(async () => {
  const pathMatch = window.location.pathname.match(/^\/t\/([^/?#]+)/);
  const queryTheme = new URLSearchParams(window.location.search).get("theme");
  const deepThemeId = pathMatch ? decodeURIComponent(pathMatch[1]) : queryTheme;
  if (!deepThemeId) return;
  const hit = state.themes.find((t) => t.id === deepThemeId);
  if (hit) {
    await openDetailModal(hit);
    return;
  }
  try {
    const detail = await hubApi.getThemeDetail(deepThemeId);
    if (detail.theme) {
      await openDetailModal(detail.theme);
    }
  } catch {
    // theme not found; stay on gallery
  }
});
