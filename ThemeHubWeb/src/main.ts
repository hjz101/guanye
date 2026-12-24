import "./styles.css";
import {
  hubApi,
  type AdminReportRow,
  type HubConfig,
  type HubUser,
  type ResourceKind,
  type ThemeItem,
  type ThemeRevisionItem,
} from "./api";
import { RESOURCE_KINDS, compressPreviewImage, formatBytes, parseResourceFile, resourceKindInfo } from "./qtheme";
import { AI_DOCS, extractFirstPromptBlock, getAiDoc, renderMarkdown } from "./docs";

type TabKey = "gallery" | "docs" | "mine" | "admin";

const PRESET_TAGS = ["国风", "清朗极简", "深色护眼", "二次元", "胶片复古", "含图标包"];

const state: {
  dark: boolean;
  tab: TabKey;
  config: HubConfig | null;
  user: HubUser | null;
  themes: ThemeItem[];
  myThemes: ThemeItem[];
  reports: AdminReportRow[];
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
  sortBy: "latest" | "popular";
  copiedCatalog: boolean;
  modal:
    | null
    | { type: "auth"; step: "email" | "verify"; email: string; code: string; displayName: string; hint: string | null; busy: boolean }
    | { type: "detail"; theme: ThemeItem; revisions: ThemeRevisionItem[] }
    | {
        type: "upload";
        mode: "create" | "update";
        existing?: ThemeItem;
        kind: ResourceKind;
        archiveFile: File | null;
        previewFiles: File[];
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
        error: string | null;
        busy: boolean;
      };
} = {
  dark: window.matchMedia?.("(prefers-color-scheme: dark)").matches ?? false,
  tab: "gallery",
  config: null,
  user: null,
  themes: [],
  myThemes: [],
  reports: [],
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
      const mine = await hubApi.listThemes(true).catch(() => ({ themes: [] }));
      state.myThemes = mine.themes;
      if (me.user.role === "admin") {
        const rep = await hubApi.listReports().catch(() => ({ reports: [] }));
        state.reports = rep.reports;
      }
    } else {
      state.myThemes = [];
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
  state.modal = { type: "auth", step: "email", email: "", code: "", displayName: "", hint: null, busy: false };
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

async function openDetailModal(theme: ThemeItem): Promise<void> {
  state.modal = { type: "detail", theme, revisions: [] };
  render();
  try {
    const detail = await hubApi.getThemeDetail(theme.id);
    if (state.modal?.type === "detail" && state.modal.theme.id === theme.id) {
      state.modal = { type: "detail", theme: detail.theme, revisions: detail.revisions };
      render();
    }
  } catch {
    // keep summary
  }
}

function render(): void {
  document.documentElement.dataset.theme = state.dark ? "dark" : "light";
  const root = document.getElementById("root");
  if (!root) return;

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
    .sort((a, b) => (state.sortBy === "popular" ? b.downloads - a.downloads : b.updatedAt.localeCompare(a.updatedAt)));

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
          <button class="nav-pill ${state.tab === "docs" ? "active" : ""}" data-tab="docs">AI 文档</button>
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
      ${state.tab === "docs" ? renderDocs() : ""}
      ${state.tab === "mine" ? renderMine() : ""}
      ${state.tab === "admin" ? renderAdmin() : ""}
      ${renderModal()}
    </div>
  `;

  bindEvents();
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
            <span>by ${esc(t.author)}</span>
            <span>${t.downloads} 次下载 · ${formatBytes(t.fileSizeBytes)}</span>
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
                ? `<a class="btn" style="justify-content:center;padding:10px 14px" href="/api/v1/auth/github">使用 GitHub 一键登录</a>`
                : ""
            }
            <div class="field">
              <label>邮箱地址</label>
              <input id="auth-email" type="email" value="${esc(m.email)}" ${m.step === "verify" ? "disabled" : ""} placeholder="name@example.com" />
            </div>
            ${
              m.step === "verify"
                ? `<div class="field"><label>6 位数字验证码</label><input id="auth-code" value="${esc(m.code)}" maxlength="6" placeholder="123456" /></div>
                   <div class="field"><label>作者昵称（首次注册生效）</label><input id="auth-name" value="${esc(m.displayName)}" placeholder="留空默认使用邮箱前缀" /></div>`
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
              <div class="brand-sub">${esc(kInfo.label)} · 作者：${esc(t.author)} · ${formatBytes(t.fileSizeBytes)} · ${t.downloads} 次下载</div>
            </div>
            <button class="btn btn-icon" id="modal-close">✕</button>
          </div>
          ${
            t.previewImages.length > 0
              ? `<div class="preview-strip" style="margin-bottom:16px">${t.previewImages
                  .map((src, i) => `<img src="${esc(src)}" alt="${esc(t.name)} 预览 ${i + 1}" />`)
                  .join("")}</div>`
              : ""
          }
          <p style="margin-top:0;color:var(--ink-secondary);line-height:1.6">${esc(t.tagline || kInfo.taglinePlaceholder)}</p>
          <div class="tags-strip" style="margin-bottom:16px">${t.tags.map((tag) => `<span class="tag-chip">${esc(tag)}</span>`).join("")}</div>
          <div class="actions-row" style="flex-wrap:wrap;margin-bottom:18px">
            <a class="btn btn-primary" href="${esc(deepLink(t))}">在观页 App 中安装</a>
            <a class="btn" href="${esc(t.downloadURL)}">下载 .${esc(ext)}</a>
            <button class="btn" id="btn-report-theme">举报</button>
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
      if (window.location.hash.startsWith("#docs")) {
        history.replaceState(null, "", window.location.pathname + window.location.search);
      }
      render();
    };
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
      state.sortBy = el.dataset.sort as "latest" | "popular";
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

  document.querySelectorAll<HTMLElement>("[data-open-theme]").forEach((el) => {
    el.onclick = () => {
      const found = state.themes.find((t) => t.id === el.dataset.openTheme);
      if (found) void openDetailModal(found);
    };
  });

  document.querySelectorAll<HTMLElement>("[data-push-rev]").forEach((el) => {
    el.onclick = () => {
      const found = state.myThemes.find((t) => t.id === el.dataset.pushRev);
      if (found) openUploadModal("update", found);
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
      m.busy = true;
      m.hint = null;
      render();
      try {
        const res = await hubApi.sendOtp(m.email);
        m.step = "verify";
        m.hint = res.devCode ? `${res.message}（验证码：${res.devCode}）` : res.message;
      } catch (e) {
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
        const res = await hubApi.verifyOtp(m.email, m.code, m.displayName);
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
    document.getElementById("btn-report-theme")?.addEventListener("click", async () => {
      const reason = prompt("请简要说明举报原因（如侵权、违规图片、包损坏等）：");
      if (!reason || reason.trim().length < 2) return;
      const res = await hubApi.reportTheme(m.theme.id, reason.trim());
      state.banner = res.message;
      render();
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
      m.busy = true;
      m.error = null;
      render();
      try {
        const form = new FormData();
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
        m.error = err instanceof Error ? err.message : "上传失败";
        m.busy = false;
        render();
      }
    });
  }
}

const initialHash = window.location.hash.match(/^#docs(?:\/(theme|bubble|widget|bookDetail))?$/);
if (initialHash) {
  state.tab = "docs";
  state.activeDoc = (initialHash[1] as ResourceKind) || "theme";
  void loadDoc(state.activeDoc);
}

void loadAll();
