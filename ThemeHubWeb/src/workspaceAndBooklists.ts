import type { BooklistEntry, CloudSyncStatusResponse, HubUser } from "./api";
import { formatBytes } from "./qtheme";

function esc(s: string): string {
  return s
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");
}

function renderStars(rating: number): string {
  const full = Math.round(Math.max(0, Math.min(5, rating)));
  return "★".repeat(full) + "☆".repeat(5 - full);
}

export function renderBooklistPlaza(opts: {
  booklists: BooklistEntry[];
  loading: boolean;
  query: string;
  sortBy: "latest" | "liked" | "imported";
  user: HubUser | null;
}): string {
  const q = opts.query.trim().toLowerCase();
  const filtered = opts.booklists
    .filter((b) => {
      if (!q) return true;
      return (
        b.title.toLowerCase().includes(q) ||
        b.tagline.toLowerCase().includes(q) ||
        b.authorName.toLowerCase().includes(q) ||
        b.tags.some((t) => t.toLowerCase().includes(q)) ||
        b.items.some((i) => i.title.toLowerCase().includes(q) || i.author.toLowerCase().includes(q))
      );
    })
    .sort((a, b) => {
      if (opts.sortBy === "liked") return b.likesCount - a.likesCount || b.updatedAt.localeCompare(a.updatedAt);
      if (opts.sortBy === "imported") return b.importsCount - a.importsCount || b.likesCount - a.likesCount;
      return b.updatedAt.localeCompare(a.updatedAt);
    });

  return `
    <div class="hero-controls" style="margin-top:18px">
      <div class="search-box">
        <input id="bl-search-input" value="${esc(opts.query)}" placeholder="搜索书单、书名、作者或标签…" />
      </div>
      <div class="actions-row">
        <button class="tag-chip ${opts.sortBy === "latest" ? "active" : ""}" data-bl-sort="latest">最新分享</button>
        <button class="tag-chip ${opts.sortBy === "liked" ? "active" : ""}" data-bl-sort="liked">最多赞</button>
        <button class="tag-chip ${opts.sortBy === "imported" ? "active" : ""}" data-bl-sort="imported">最多收藏</button>
        <button class="btn btn-primary" id="btn-new-booklist">发布私人书单</button>
      </div>
    </div>
    ${
      opts.loading
        ? `<div class="empty-state">正在载入书荒广场…</div>`
        : filtered.length === 0
          ? `<div class="empty-state">暂无匹配的私人书单，点击右上角「发布私人书单」分享你的宝藏书架吧。</div>`
          : `<div class="theme-grid" style="margin-top:16px">${filtered
              .map(
                (bl) => `
                <article class="theme-card" style="cursor:default">
                  <div class="card-body">
                    <div class="card-title-row">
                      <h3 class="card-title">${esc(bl.title)}</h3>
                      <span style="font-size:12px;color:var(--accent);font-weight:600">${bl.booksCount} 本</span>
                    </div>
                    ${bl.tagline ? `<p class="card-tagline">${esc(bl.tagline)}</p>` : ""}
                    ${
                      bl.tags.length > 0
                        ? `<div class="tags-strip" style="margin:6px 0 10px">${bl.tags
                            .map((t) => `<span class="tag-chip">${esc(t)}</span>`)
                            .join("")}</div>`
                        : ""
                    }
                    <div class="form-stack" style="gap:8px;margin-bottom:12px">
                      ${bl.items
                        .slice(0, 4)
                        .map(
                          (item) => `
                        <div style="padding:8px 10px;border-radius:10px;background:var(--bg);border:1px solid var(--border);font-size:12.5px">
                          <div style="display:flex;justify-content:space-between;gap:8px;font-weight:600">
                            <span>《${esc(item.title)}》${item.author ? ` · ${esc(item.author)}` : ""}</span>
                            ${item.rating > 0 ? `<span style="color:var(--accent)">${renderStars(item.rating)}</span>` : ""}
                          </div>
                          ${item.review ? `<div style="margin-top:3px;color:var(--ink-secondary)">${esc(item.review)}</div>` : ""}
                        </div>`
                        )
                        .join("")}
                      ${bl.items.length > 4 ? `<div class="brand-sub">还有 ${bl.items.length - 4} 本好书，点击在 App 中查看全部…</div>` : ""}
                    </div>
                    <div class="card-meta">
                      <span>by ${esc(bl.authorName)}</span>
                      <span>♥ ${bl.likesCount} · ${bl.importsCount} 次导入</span>
                    </div>
                    <div class="actions-row" style="margin-top:10px;flex-wrap:wrap">
                      <a class="btn btn-primary" data-bl-import="${esc(bl.id)}" href="guanye://booklist?id=${encodeURIComponent(bl.id)}">在观页 App 打开</a>
                      <button class="btn ${bl.likedByMe ? "btn-primary" : ""}" data-bl-like="${esc(bl.id)}">${bl.likedByMe ? "♥ 已赞" : "♡ 点赞"} (${bl.likesCount})</button>
                      ${
                        opts.user && (opts.user.id === bl.authorId || opts.user.role === "admin")
                          ? `<button class="btn btn-danger" data-bl-delete="${esc(bl.id)}">删除</button>`
                          : ""
                      }
                    </div>
                  </div>
                </article>`
              )
              .join("")}</div>`
    }
  `;
}

export function renderCloudWorkspace(opts: {
  user: HubUser | null;
  status: CloudSyncStatusResponse | null;
  loading: boolean;
  query: string;
}): string {
  if (!opts.user) {
    return `
      <div class="empty-state" style="margin-top:24px">
        <div style="font-size:18px;font-weight:700;margin-bottom:8px">观页云空间 · 跨端同步与电脑网页工作台</div>
        <div style="color:var(--ink-secondary);max-width:520px;margin:0 auto 16px;line-height:1.6">
          使用同一个邮箱验证码登录，即可在电脑端实时查阅 iPhone / iPad 同步上来的书架进度、全部划线批注，并一键导出 Markdown 笔记合集。
        </div>
        <button class="btn btn-primary" id="btn-cloud-login">登录观页云空间</button>
      </div>`;
  }

  if (opts.loading) {
    return `<div class="empty-state" style="margin-top:24px">正在读取云空间快照…</div>`;
  }

  if (!opts.status || !opts.status.hasSnapshot || !opts.status.summary) {
    return `
      <div class="empty-state" style="margin-top:24px">
        <div style="font-size:17px;font-weight:700;margin-bottom:8px">云空间尚无同步快照</div>
        <div style="color:var(--ink-secondary);max-width:520px;margin:0 auto;line-height:1.6">
          请在观页 App 内前往「设置 → 观页云空间」，登录同一邮箱并点击「立即上传到云空间」，即可在此浏览书架与导出笔记。
        </div>
      </div>`;
  }

  const s = opts.status.summary;
  const q = opts.query.trim().toLowerCase();
  const books = s.recentBooks.filter(
    (b) => !q || b.title.toLowerCase().includes(q) || b.author.toLowerCase().includes(q)
  );
  const notes = s.recentNotes.filter(
    (n) =>
      !q ||
      n.bookTitle.toLowerCase().includes(q) ||
      n.excerpt.toLowerCase().includes(q) ||
      n.content.toLowerCase().includes(q)
  );

  return `
    <div class="doc-toolbar" style="margin-top:18px">
      <div>
        <div class="doc-toolbar-title">我的观页云空间</div>
        <div class="brand-sub">最近同步：${opts.status.updatedAt ? new Date(opts.status.updatedAt).toLocaleString("zh-CN") : "未知"} · 设备：${esc(opts.status.deviceName || "观页 App")} · ${formatBytes(opts.status.payloadBytes)}</div>
      </div>
      <div class="actions-row" style="flex-wrap:wrap">
        <button class="btn btn-primary" id="btn-cloud-export-md">导出笔记 Markdown</button>
        <a class="btn" href="/api/v1/cloud-sync/snapshot" download="guanye-cloud-backup.json">下载原始备份 JSON</a>
        <button class="btn" id="btn-cloud-refresh">刷新</button>
      </div>
    </div>

    <div class="theme-grid" style="grid-template-columns:repeat(auto-fit,minmax(150px,1fr));margin-top:14px">
      <div class="theme-card" style="cursor:default"><div class="card-body"><div class="brand-sub">书架藏书</div><div style="font-size:26px;font-weight:700;color:var(--accent)">${s.booksCount}</div></div></div>
      <div class="theme-card" style="cursor:default"><div class="card-body"><div class="brand-sub">划线批注</div><div style="font-size:26px;font-weight:700;color:var(--accent)">${s.notesCount}</div></div></div>
      <div class="theme-card" style="cursor:default"><div class="card-body"><div class="brand-sub">已同步书源</div><div style="font-size:26px;font-weight:700;color:var(--accent)">${s.sourcesCount}</div></div></div>
      <div class="theme-card" style="cursor:default"><div class="card-body"><div class="brand-sub">AI 伴读档案</div><div style="font-size:26px;font-weight:700;color:var(--accent)">${s.aiArchivesCount}</div></div></div>
    </div>

    <div class="hero-controls" style="margin-top:18px">
      <div class="search-box">
        <input id="cloud-search-input" value="${esc(opts.query)}" placeholder="在云端书架和阅读笔记中筛选关键词…" />
      </div>
    </div>

    <h3 style="margin:18px 0 10px;font-size:15px">云端书架进度 (${books.length})</h3>
    <div class="theme-grid">
      ${
        books.length === 0
          ? `<div class="brand-sub">没有匹配的书籍</div>`
          : books
              .map((b) => {
                const pct = b.totalChapters > 0 ? Math.min(100, Math.round(((b.currentChapterIndex + 1) / b.totalChapters) * 100)) : 0;
                return `
                  <div class="theme-card" style="cursor:default">
                    <div class="card-body">
                      <div class="card-title-row">
                        <h4 class="card-title">${esc(b.title)}</h4>
                        <span style="font-size:12px;color:var(--accent);font-weight:600">${pct}%</span>
                      </div>
                      <div class="card-meta">
                        <span>${esc(b.author || "未知作者")}</span>
                        <span>第 ${b.currentChapterIndex + 1} / ${Math.max(1, b.totalChapters)} 章</span>
                      </div>
                    </div>
                  </div>`;
              })
              .join("")
      }
    </div>

    <h3 style="margin:22px 0 10px;font-size:15px">云端划线与批注 (${notes.length})</h3>
    <div class="form-stack">
      ${
        notes.length === 0
          ? `<div class="brand-sub">没有匹配的划线或批注</div>`
          : notes
              .map(
                (n) => `
              <div class="comment-item">
                <div style="display:flex;justify-content:space-between;font-size:12px;color:var(--ink-muted)">
                  <strong>《${esc(n.bookTitle)}》${n.chapterTitle ? ` · ${esc(n.chapterTitle)}` : ""}</strong>
                  <span>${n.createdAt ? new Date(n.createdAt).toLocaleDateString("zh-CN") : ""}</span>
                </div>
                ${n.excerpt ? `<blockquote style="margin:6px 0;padding-left:10px;border-left:3px solid var(--accent);color:var(--ink-secondary);font-size:13px">${esc(n.excerpt)}</blockquote>` : ""}
                ${n.content ? `<div style="margin-top:4px;font-size:13.5px">${esc(n.content)}</div>` : ""}
              </div>`
              )
              .join("")
      }
    </div>
  `;
}

export function buildCloudNotesMarkdown(status: CloudSyncStatusResponse): string {
  const s = status.summary;
  if (!s) return "";
  const lines: string[] = [
    `# 观页云空间阅读笔记导出`,
    ``,
    `- 同步时间：${status.updatedAt ?? ""}`,
    `- 同步设备：${status.deviceName ?? "观页 App"}`,
    `- 藏书数：${s.booksCount} ｜ 笔记数：${s.notesCount}`,
    ``,
  ];
  const byBook = new Map<string, typeof s.recentNotes>();
  for (const n of s.recentNotes) {
    const list = byBook.get(n.bookTitle) ?? [];
    list.push(n);
    byBook.set(n.bookTitle, list);
  }
  for (const [bookTitle, notes] of byBook.entries()) {
    lines.push(`## 《${bookTitle}》`, ``);
    for (const n of notes) {
      if (n.chapterTitle) lines.push(`### ${n.chapterTitle}`);
      if (n.excerpt) lines.push(`> ${n.excerpt}`);
      if (n.content) lines.push(``, n.content);
      lines.push(``);
    }
  }
  return lines.join("\n");
}

export function buildFullCloudNotesMarkdown(
  snapshot: Record<string, unknown>,
  meta?: { updatedAt?: string | null; deviceName?: string | null }
): string {
  const rawBooks = Array.isArray(snapshot.books) ? snapshot.books : [];
  const bookTitleById = new Map<string, string>();
  for (const b of rawBooks) {
    if (!b || typeof b !== "object") continue;
    const rec = b as Record<string, unknown>;
    const id =
      typeof rec.id === "string"
        ? rec.id.trim()
        : typeof rec.bookID === "string"
          ? rec.bookID.trim()
          : typeof rec.bookId === "string"
            ? rec.bookId.trim()
            : "";
    const title = typeof rec.title === "string" ? rec.title.trim() : "";
    if (id && title) bookTitleById.set(id, title);
  }

  const rawNotes = Array.isArray(snapshot.localNotes)
    ? snapshot.localNotes
    : Array.isArray(snapshot.notes)
      ? snapshot.notes
      : [];

  interface FullNoteItem {
    bookTitle: string;
    chapterTitle: string;
    excerpt: string;
    content: string;
    sortKey: number | null;
    index: number;
  }

  const parsedNotes: FullNoteItem[] = [];
  for (let i = 0; i < rawNotes.length; i++) {
    const entry = rawNotes[i];
    if (!entry || typeof entry !== "object") continue;
    const n = entry as Record<string, unknown>;
    const directTitle = typeof n.bookTitle === "string" ? n.bookTitle.trim() : "";
    const bookId =
      typeof n.bookID === "string"
        ? n.bookID.trim()
        : typeof n.bookId === "string"
          ? n.bookId.trim()
          : "";
    const bookTitle = directTitle || (bookId ? bookTitleById.get(bookId) : "") || "未命名书籍";
    const chapterTitle = typeof n.chapterTitle === "string" ? n.chapterTitle.trim() : "";
    const rawExcerpt = n.paragraphExcerpt ?? n.excerpt;
    const excerpt = typeof rawExcerpt === "string" ? rawExcerpt.trim() : "";
    const content = typeof n.content === "string" ? n.content.trim() : "";
    const rawTime = n.createdAt ?? n.updatedAt;
    let sortKey: number | null = null;
    if (typeof rawTime === "number" && Number.isFinite(rawTime)) {
      sortKey = rawTime;
    } else if (typeof rawTime === "string" && rawTime.trim()) {
      const t = Date.parse(rawTime);
      if (Number.isFinite(t)) sortKey = t;
    }
    parsedNotes.push({ bookTitle, chapterTitle, excerpt, content, sortKey, index: i });
  }

  const updatedAt =
    meta?.updatedAt ??
    (typeof snapshot.updatedAt === "string"
      ? snapshot.updatedAt
      : typeof snapshot.exportedAt === "string"
        ? snapshot.exportedAt
        : "");
  const deviceName =
    meta?.deviceName ?? (typeof snapshot.deviceName === "string" ? snapshot.deviceName : "观页 App");

  const lines: string[] = [
    `# 观页云空间阅读笔记导出`,
    ``,
    `- 同步时间：${updatedAt}`,
    `- 同步设备：${deviceName}`,
    `- 藏书数：${rawBooks.length} ｜ 笔记数：${parsedNotes.length}`,
    ``,
  ];

  const byBook = new Map<string, FullNoteItem[]>();
  for (const n of parsedNotes) {
    const list = byBook.get(n.bookTitle) ?? [];
    list.push(n);
    byBook.set(n.bookTitle, list);
  }

  for (const [bookTitle, notes] of byBook.entries()) {
    notes.sort((a, b) => {
      if (a.sortKey !== null && b.sortKey !== null && a.sortKey !== b.sortKey) {
        return a.sortKey - b.sortKey;
      }
      return a.index - b.index;
    });
    lines.push(`## 《${bookTitle}》`, ``);
    for (const n of notes) {
      if (n.chapterTitle) lines.push(`### ${n.chapterTitle}`);
      if (n.excerpt) {
        for (const exLine of n.excerpt.split(/\r?\n/)) {
          lines.push(`> ${exLine}`);
        }
      }
      if (n.content) lines.push(``, n.content);
      lines.push(``);
    }
  }
  return lines.join("\n");
}
