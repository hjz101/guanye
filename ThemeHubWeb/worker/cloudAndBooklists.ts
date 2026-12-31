import type { Hono } from "hono";
import { cors } from "hono/cors";
import { blobStorage } from "./storage";
import {
  MAX_CLOUD_SNAPSHOT_BYTES,
  randomTokenHex,
  readRequestBytesWithLimit,
  sanitizeTags,
  scheduleBackground,
  sha256Hex,
} from "./security";
import type {
  BooklistItemEntry,
  BooklistPublicEntry,
  BooklistRow,
  CloudSyncBookPreview,
  CloudSyncNotePreview,
  CloudSyncSnapshotRow,
  CloudSyncSummary,
  Env,
  UserRow,
} from "./types";

const MAX_BOOKLIST_ITEMS = 50;
const BOOKLIST_IMPORT_TTL_MS = 10 * 60_000;
const BOOKLIST_IMPORT_CACHE_MAX = 2000;
const recentBooklistImports = new Map<string, number>();

function escapeSqlLike(raw: string): string {
  return raw.replace(/[\\%_]/g, (ch) => `\\${ch}`);
}

function shouldDeduplicateBooklistImport(key: string, nowMs = Date.now()): boolean {
  const expiresAt = recentBooklistImports.get(key);
  if (expiresAt !== undefined) {
    if (expiresAt > nowMs) return true;
    recentBooklistImports.delete(key);
  }
  if (recentBooklistImports.size >= BOOKLIST_IMPORT_CACHE_MAX) {
    for (const [k, exp] of recentBooklistImports) {
      if (exp <= nowMs) recentBooklistImports.delete(k);
    }
    while (recentBooklistImports.size >= BOOKLIST_IMPORT_CACHE_MAX) {
      const oldest = recentBooklistImports.keys().next().value;
      if (oldest === undefined) break;
      recentBooklistImports.delete(oldest);
    }
  }
  recentBooklistImports.set(key, nowMs + BOOKLIST_IMPORT_TTL_MS);
  return false;
}

type AppVariables = {
  user: UserRow | null;
};

function requireSignedIn(
  user: UserRow | null
): { ok: true; user: UserRow } | { ok: false; status: 401 | 403; message: string } {
  if (!user) return { ok: false, status: 401, message: "请先登录观页账号后再操作" };
  if (user.is_banned) return { ok: false, status: 403, message: "当前账号已被限制操作，请联系管理员" };
  return { ok: true, user };
}

function asString(v: unknown, maxLen: number): string {
  return typeof v === "string" ? v.trim().slice(0, maxLen) : "";
}

function asInt(v: unknown, fallback = 0): number {
  const n = typeof v === "number" ? v : Number(v);
  return Number.isFinite(n) ? Math.max(0, Math.floor(n)) : fallback;
}

export function extractCloudSyncSummary(payload: unknown): CloudSyncSummary {
  const obj = payload && typeof payload === "object" ? (payload as Record<string, unknown>) : {};
  const books = Array.isArray(obj.books) ? obj.books : [];
  const notes = Array.isArray(obj.localNotes)
    ? obj.localNotes
    : Array.isArray(obj.notes)
      ? obj.notes
      : [];
  const bookmarks = Array.isArray(obj.bookmarks) ? obj.bookmarks : [];
  const sources = Array.isArray(obj.bookSources)
    ? obj.bookSources
    : Array.isArray(obj.sources)
      ? obj.sources
      : [];
  const aiMemories = Array.isArray(obj.aiCompanionMemories) ? obj.aiCompanionMemories : [];

  const recentBooks: CloudSyncBookPreview[] = books
    .filter((b): b is Record<string, unknown> => Boolean(b && typeof b === "object"))
    .slice(0, 50)
    .map((b) => ({
      title: asString(b.title, 100) || "未命名书籍",
      author: asString(b.author, 60),
      currentChapterIndex: asInt(b.currentChapterIndex, 0),
      totalChapters: asInt(b.totalChapters, 0),
      lastReadAt: typeof b.lastReadAt === "string" ? b.lastReadAt : null,
    }));

  const recentNotes: CloudSyncNotePreview[] = notes
    .filter((n): n is Record<string, unknown> => Boolean(n && typeof n === "object"))
    .slice(0, 80)
    .map((n) => ({
      bookTitle: asString(n.bookTitle, 100) || "未命名书籍",
      chapterTitle: asString(n.chapterTitle, 80),
      excerpt: asString(n.paragraphExcerpt ?? n.excerpt, 240),
      content: asString(n.content, 400),
      createdAt: typeof n.createdAt === "string" ? n.createdAt : null,
    }));

  return {
    booksCount: books.length,
    notesCount: notes.length,
    bookmarksCount: bookmarks.length,
    sourcesCount: sources.length,
    aiArchivesCount: aiMemories.length,
    recentBooks,
    recentNotes,
  };
}

function parseBooklistItems(raw: unknown): BooklistItemEntry[] {
  if (!Array.isArray(raw)) return [];
  const out: BooklistItemEntry[] = [];
  for (const entry of raw) {
    if (!entry || typeof entry !== "object") continue;
    const rec = entry as Record<string, unknown>;
    const title = asString(rec.title, 80);
    if (!title) continue;
    const author = asString(rec.author, 50);
    const rawRating = Number(rec.rating ?? 0);
    const rating = Number.isFinite(rawRating) ? Math.min(5, Math.max(0, Math.round(rawRating * 2) / 2)) : 0;
    const review = asString(rec.review, 300);
    const tags = Array.isArray(rec.tags)
      ? rec.tags
          .map((t) => asString(t, 16))
          .filter(Boolean)
          .slice(0, 4)
      : [];
    out.push({ title, author, rating, review, tags });
    if (out.length >= MAX_BOOKLIST_ITEMS) break;
  }
  return out;
}

function rowToBooklistEntry(row: BooklistRow, likedByMe = false): BooklistPublicEntry {
  let tags: string[] = [];
  try {
    const parsed = JSON.parse(row.tags_json);
    if (Array.isArray(parsed)) tags = parsed.map(String).filter(Boolean);
  } catch {
    tags = [];
  }
  let items: BooklistItemEntry[] = [];
  try {
    items = parseBooklistItems(JSON.parse(row.items_json));
  } catch {
    items = [];
  }
  return {
    id: row.id,
    authorId: row.author_id,
    authorName: row.author_name,
    title: row.title,
    tagline: row.tagline,
    tags,
    items,
    booksCount: row.books_count || items.length,
    likesCount: Number(row.likes_count ?? 0),
    importsCount: Number(row.imports_count ?? 0),
    likedByMe,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
  };
}

export function registerCloudAndBooklistRoutes(
  app: Hono<{ Bindings: Env; Variables: AppVariables }>
): void {
  // Public read CORS for iOS app
  app.use("/api/v1/booklists", cors({ origin: "*", allowMethods: ["GET", "OPTIONS"] }));
  app.use("/api/v1/booklists/:id", cors({ origin: "*", allowMethods: ["GET", "OPTIONS"] }));
  app.use("/api/v1/danmaku", cors({ origin: "*", allowMethods: ["GET", "OPTIONS"] }));

  // MARK: - Guanye Cloud Space (跨端同步 + 网页工作台)

  app.get("/api/v1/cloud-sync/status", async (c) => {
    const auth = requireSignedIn(c.get("user"));
    if (!auth.ok) return c.json({ error: auth.message }, auth.status);

    const row = await c.env.DB.prepare(`SELECT * FROM cloud_sync_snapshots WHERE user_id = ?`)
      .bind(auth.user.id)
      .first<CloudSyncSnapshotRow>();

    if (!row) {
      return c.json({
        hasSnapshot: false,
        updatedAt: null,
        deviceName: null,
        schemaVersion: 0,
        payloadBytes: 0,
        sha256: null,
        summary: null,
      });
    }

    let summary: CloudSyncSummary | null = null;
    try {
      summary = JSON.parse(row.summary_json) as CloudSyncSummary;
    } catch {
      summary = null;
    }

    return c.json({
      hasSnapshot: true,
      updatedAt: row.updated_at,
      deviceName: row.device_name,
      schemaVersion: row.schema_version,
      payloadBytes: row.payload_bytes,
      sha256: row.sha256,
      summary,
    });
  });

  function matchesIfMatchHeader(ifMatchHeader: string, currentSha256: string | null): boolean {
    if (!currentSha256) return false;
    const tokens = ifMatchHeader
      .split(",")
      .map((t) => t.trim())
      .filter(Boolean);
    if (tokens.length === 0) return false;
    const target = currentSha256.toLowerCase();
    for (const token of tokens) {
      if (token === "*") return true;
      const normalized = token
        .replace(/^W\//i, "")
        .trim()
        .replace(/^"(.*)"$/, "$1")
        .trim()
        .toLowerCase();
      if (normalized && normalized === target) return true;
    }
    return false;
  }

  app.put("/api/v1/cloud-sync/snapshot", async (c) => {
    const auth = requireSignedIn(c.get("user"));
    if (!auth.ok) return c.json({ error: auth.message }, auth.status);

    const readRes = await readRequestBytesWithLimit(c.req.raw, MAX_CLOUD_SNAPSHOT_BYTES);
    if (!readRes.ok) {
      return c.json({ error: "云同步快照超过 16 MiB 上限，请精简本地附件或改用本地时间机器备份" }, 413);
    }
    const rawBytes = readRes.bytes;
    if (rawBytes.byteLength === 0) {
      return c.json({ error: "同步内容不能为空" }, 400);
    }

    const text = new TextDecoder().decode(rawBytes);
    let parsed: unknown;
    try {
      parsed = JSON.parse(text);
    } catch {
      return c.json({ error: "无效的同步 JSON 数据" }, 400);
    }
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return c.json({ error: "同步数据结构无效" }, 400);
    }

    const existing = await c.env.DB.prepare(`SELECT sha256, r2_key FROM cloud_sync_snapshots WHERE user_id = ?`)
      .bind(auth.user.id)
      .first<{ sha256: string; r2_key: string }>();

    const ifMatchHeader = c.req.header("If-Match");
    if (ifMatchHeader !== undefined) {
      if (!existing || !matchesIfMatchHeader(ifMatchHeader, existing.sha256)) {
        return c.json({ error: "云端快照版本冲突（If-Match 不匹配），请先拉取最新云端快照" }, 412);
      }
    }

    const summary = extractCloudSyncSummary(parsed);
    const sha256 = await sha256Hex(rawBytes);
    const deviceName = asString(
      c.req.header("X-Guanye-Device") ?? (parsed as Record<string, unknown>).deviceName ?? "观页 iOS",
      60
    );
    const schemaVersion = asInt((parsed as Record<string, unknown>).schemaVersion, 1);
    const key = `cloud-sync/${auth.user.id}/${sha256.slice(0, 16)}.json`;
    const nowIso = new Date().toISOString();

    await blobStorage.put(c.env, key, rawBytes, {
      contentType: "application/json; charset=utf-8",
      cacheControl: "no-store",
    });

    await c.env.DB.prepare(
      `INSERT INTO cloud_sync_snapshots (user_id, r2_key, device_name, schema_version, payload_bytes, sha256, summary_json, updated_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT(user_id) DO UPDATE SET
         r2_key = excluded.r2_key,
         device_name = excluded.device_name,
         schema_version = excluded.schema_version,
         payload_bytes = excluded.payload_bytes,
         sha256 = excluded.sha256,
         summary_json = excluded.summary_json,
         updated_at = excluded.updated_at`
    )
      .bind(
        auth.user.id,
        key,
        deviceName,
        schemaVersion,
        rawBytes.byteLength,
        sha256,
        JSON.stringify(summary),
        nowIso
      )
      .run();

    if (existing?.r2_key && existing.r2_key !== key) {
      scheduleBackground(c, blobStorage.deleteMany(c.env, [existing.r2_key]), "cleanup_old_cloud_snapshot");
    }

    return c.json(
      {
        ok: true,
        updatedAt: nowIso,
        deviceName,
        payloadBytes: rawBytes.byteLength,
        sha256,
        summary,
      },
      200,
      { ETag: `"${sha256}"` }
    );
  });

  app.get("/api/v1/cloud-sync/snapshot", async (c) => {
    const auth = requireSignedIn(c.get("user"));
    if (!auth.ok) return c.json({ error: auth.message }, auth.status);

    const row = await c.env.DB.prepare(`SELECT * FROM cloud_sync_snapshots WHERE user_id = ?`)
      .bind(auth.user.id)
      .first<CloudSyncSnapshotRow>();
    if (!row) {
      return c.json({ error: "云空间暂无同步快照" }, 404);
    }

    const blob = await blobStorage.get(c.env, row.r2_key);
    if (!blob) {
      return c.json({ error: "云空间快照文件缺失，请重新上传" }, 404);
    }

    const headers = new Headers();
    headers.set("Content-Type", "application/json; charset=utf-8");
    headers.set("Cache-Control", "no-store");
    headers.set("ETag", `"${row.sha256}"`);
    headers.set("X-Guanye-Updated-At", row.updated_at);
    headers.set("X-Guanye-Device", encodeURIComponent(row.device_name));
    return new Response(blob.body, { status: 200, headers });
  });

  app.delete("/api/v1/cloud-sync/snapshot", async (c) => {
    const auth = requireSignedIn(c.get("user"));
    if (!auth.ok) return c.json({ error: auth.message }, auth.status);

    const row = await c.env.DB.prepare(`SELECT r2_key FROM cloud_sync_snapshots WHERE user_id = ?`)
      .bind(auth.user.id)
      .first<{ r2_key: string }>();
    if (row) {
      await c.env.DB.prepare(`DELETE FROM cloud_sync_snapshots WHERE user_id = ?`).bind(auth.user.id).run();
      await blobStorage.deleteMany(c.env, [row.r2_key]);
    }
    return c.json({ ok: true });
  });

  // MARK: - Booklist Plaza (书荒广场 · 私人书单与短评社区)

  app.get("/api/v1/booklists", async (c) => {
    const user = c.get("user");
    const mine = c.req.query("mine") === "1";
    const sort = c.req.query("sort") || "latest";
    const tag = (c.req.query("tag") || "").trim();
    const q = (c.req.query("q") || "").trim().toLowerCase();

    let rows: BooklistRow[] = [];
    if (mine) {
      if (!user) return c.json({ error: "请先登录" }, 401);
      const res = await c.env.DB.prepare(
        `SELECT * FROM booklists WHERE author_id = ? ORDER BY updated_at DESC LIMIT 100`
      )
        .bind(user.id)
        .all<BooklistRow>();
      rows = res.results ?? [];
    } else {
      const orderBy =
        sort === "liked"
          ? "likes_count DESC, updated_at DESC"
          : sort === "imported"
            ? "imports_count DESC, likes_count DESC, updated_at DESC"
            : "updated_at DESC";
      const whereClauses = ["status = 'published'"];
      const whereArgs: unknown[] = [];
      if (tag) {
        whereClauses.push(`tags_json LIKE ? ESCAPE '\\'`);
        whereArgs.push(`%${escapeSqlLike(tag)}%`);
      }
      if (q) {
        const qPat = `%${escapeSqlLike(q)}%`;
        whereClauses.push(
          `(LOWER(title) LIKE ? ESCAPE '\\' OR LOWER(tagline) LIKE ? ESCAPE '\\' OR LOWER(author_name) LIKE ? ESCAPE '\\' OR LOWER(tags_json) LIKE ? ESCAPE '\\' OR LOWER(items_json) LIKE ? ESCAPE '\\')`
        );
        whereArgs.push(qPat, qPat, qPat, qPat, qPat);
      }
      const stmt = c.env.DB.prepare(
        `SELECT * FROM booklists WHERE ${whereClauses.join(" AND ")} ORDER BY ${orderBy} LIMIT 120`
      );
      const res = await (whereArgs.length > 0 ? stmt.bind(...whereArgs) : stmt).all<BooklistRow>();
      rows = res.results ?? [];
    }

    let likedIds = new Set<string>();
    if (user && rows.length > 0) {
      const likesRes = await c.env.DB.prepare(`SELECT booklist_id FROM booklist_likes WHERE user_id = ?`)
        .bind(user.id)
        .all<{ booklist_id: string }>();
      likedIds = new Set((likesRes.results ?? []).map((r) => r.booklist_id));
    }

    let entries = rows.map((r) => rowToBooklistEntry(r, likedIds.has(r.id)));
    if (tag) {
      entries = entries.filter((e) => e.tags.includes(tag));
    }
    if (q) {
      entries = entries.filter(
        (e) =>
          e.title.toLowerCase().includes(q) ||
          e.tagline.toLowerCase().includes(q) ||
          e.authorName.toLowerCase().includes(q) ||
          e.tags.some((t) => t.toLowerCase().includes(q)) ||
          e.items.some(
            (b) =>
              b.title.toLowerCase().includes(q) ||
              b.author.toLowerCase().includes(q) ||
              b.review.toLowerCase().includes(q)
          )
      );
    }

    return c.json({ booklists: entries });
  });

  app.get("/api/v1/booklists/:id", async (c) => {
    const id = c.req.param("id");
    const user = c.get("user");
    const row = await c.env.DB.prepare(`SELECT * FROM booklists WHERE id = ? AND status = 'published'`)
      .bind(id)
      .first<BooklistRow>();
    if (!row) return c.json({ error: "书单不存在或已删除" }, 404);

    let likedByMe = false;
    if (user) {
      const likeRow = await c.env.DB.prepare(
        `SELECT 1 AS ok FROM booklist_likes WHERE booklist_id = ? AND user_id = ?`
      )
        .bind(id, user.id)
        .first();
      likedByMe = Boolean(likeRow);
    }
    return c.json({ booklist: rowToBooklistEntry(row, likedByMe) });
  });

  app.post("/api/v1/booklists", async (c) => {
    const auth = requireSignedIn(c.get("user"));
    if (!auth.ok) return c.json({ error: auth.message }, auth.status);

    const body = await c.req
      .json<{ title?: string; tagline?: string; tags?: string[] | string; items?: unknown[] }>()
      .catch(() => ({} as Record<string, unknown>));

    const title = asString(body.title, 60);
    if (!title) return c.json({ error: "书单标题不能为空" }, 400);

    const tagline = asString(body.tagline, 160);
    const rawTags = Array.isArray(body.tags) ? body.tags.join(",") : asString(body.tags, 120);
    const tags = sanitizeTags(rawTags);
    const items = parseBooklistItems(body.items);
    if (items.length === 0) {
      return c.json({ error: "请至少添加 1 本推荐书籍" }, 400);
    }

    const cooldownCutoff = new Date(Date.now() - 15_000).toISOString();
    const recentBooklist = await c.env.DB.prepare(
      `SELECT id FROM booklists WHERE author_id = ? AND created_at > ? LIMIT 1`
    )
      .bind(auth.user.id, cooldownCutoff)
      .first<{ id: string }>();
    if (recentBooklist) {
      return c.json({ error: "发布书单过于频繁，请 15 秒后再试" }, 429);
    }

    const id = `bl_${randomTokenHex(8)}`;
    const nowIso = new Date().toISOString();
    await c.env.DB.prepare(
      `INSERT INTO booklists (id, author_id, author_name, title, tagline, tags_json, items_json, books_count, likes_count, imports_count, status, created_at, updated_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0, 0, 'published', ?, ?)`
    )
      .bind(
        id,
        auth.user.id,
        auth.user.display_name,
        title,
        tagline,
        JSON.stringify(tags),
        JSON.stringify(items),
        items.length,
        nowIso,
        nowIso
      )
      .run();

    const row: BooklistRow = {
      id,
      author_id: auth.user.id,
      author_name: auth.user.display_name,
      title,
      tagline,
      tags_json: JSON.stringify(tags),
      items_json: JSON.stringify(items),
      books_count: items.length,
      likes_count: 0,
      imports_count: 0,
      status: "published",
      created_at: nowIso,
      updated_at: nowIso,
    };

    return c.json({ ok: true, booklist: rowToBooklistEntry(row, false) }, 201);
  });

  app.post("/api/v1/booklists/:id/like", async (c) => {
    const auth = requireSignedIn(c.get("user"));
    if (!auth.ok) return c.json({ error: auth.message }, auth.status);

    const id = c.req.param("id");
    const target = await c.env.DB.prepare(`SELECT id FROM booklists WHERE id = ? AND status = 'published'`)
      .bind(id)
      .first();
    if (!target) return c.json({ error: "书单不存在" }, 404);

    const existing = await c.env.DB.prepare(
      `SELECT 1 AS ok FROM booklist_likes WHERE booklist_id = ? AND user_id = ?`
    )
      .bind(id, auth.user.id)
      .first();

    let liked: boolean;
    if (existing) {
      await c.env.DB.prepare(`DELETE FROM booklist_likes WHERE booklist_id = ? AND user_id = ?`)
        .bind(id, auth.user.id)
        .run();
      liked = false;
    } else {
      await c.env.DB.prepare(
        `INSERT OR IGNORE INTO booklist_likes (booklist_id, user_id, created_at) VALUES (?, ?, ?)`
      )
        .bind(id, auth.user.id, new Date().toISOString())
        .run();
      liked = true;
    }

    await c.env.DB.prepare(
      `UPDATE booklists SET likes_count = (SELECT COUNT(*) FROM booklist_likes WHERE booklist_id = ?) WHERE id = ?`
    )
      .bind(id, id)
      .run();
    const updatedRow = await c.env.DB.prepare(`SELECT likes_count FROM booklists WHERE id = ?`)
      .bind(id)
      .first<{ likes_count?: number }>();
    const likesCount = Number(updatedRow?.likes_count ?? 0);

    return c.json({ ok: true, liked, likesCount });
  });

  app.post("/api/v1/booklists/:id/import", async (c) => {
    const id = c.req.param("id");
    const target = await c.env.DB.prepare(`SELECT id FROM booklists WHERE id = ? AND status = 'published'`)
      .bind(id)
      .first();
    if (!target) return c.json({ error: "书单不存在" }, 404);

    const clientId = c.get("user")?.id || c.req.header("CF-Connecting-IP")?.trim() || "anonymous";
    const dedupKey = `${id}:${await sha256Hex(clientId)}`;
    if (shouldDeduplicateBooklistImport(dedupKey)) {
      return c.json({ ok: true, deduplicated: true });
    }

    await c.env.DB.prepare(`UPDATE booklists SET imports_count = imports_count + 1 WHERE id = ?`).bind(id).run();
    return c.json({ ok: true });
  });

  app.delete("/api/v1/booklists/:id", async (c) => {
    const auth = requireSignedIn(c.get("user"));
    if (!auth.ok) return c.json({ error: auth.message }, auth.status);

    const id = c.req.param("id");
    const existing = await c.env.DB.prepare(`SELECT author_id FROM booklists WHERE id = ?`)
      .bind(id)
      .first<{ author_id: string }>();
    if (!existing) return c.json({ error: "书单不存在" }, 404);
    if (existing.author_id !== auth.user.id && auth.user.role !== "admin") {
      return c.json({ error: "仅书单作者或管理员可删除" }, 403);
    }

    await c.env.DB.prepare(`DELETE FROM booklists WHERE id = ?`).bind(id).run();
    return c.json({ ok: true });
  });

  // MARK: - Short Drama Timed Danmaku (短剧时间轴弹幕)

  app.get("/api/v1/danmaku", async (c) => {
    const seriesKey = asString(c.req.query("seriesKey"), 80);
    const episodeIndex = asInt(c.req.query("episode"), -1);
    if (!seriesKey || episodeIndex < 0) {
      return c.json({ items: [] });
    }
    const res = await c.env.DB.prepare(
      `SELECT id, series_key, episode_index, time_sec, text, color_hex, user_id, author_name, created_at
       FROM drama_danmaku
       WHERE series_key = ? AND episode_index = ?
       ORDER BY time_sec ASC, created_at ASC
       LIMIT 300`
    )
      .bind(seriesKey, episodeIndex)
      .all<{
        id: string;
        series_key: string;
        episode_index: number;
        time_sec: number;
        text: string;
        color_hex: string;
        user_id: string;
        author_name: string;
        created_at: string;
      }>();

    return c.json({
      items: (res.results ?? []).map((r) => ({
        id: r.id,
        seriesKey: r.series_key,
        episodeIndex: Number(r.episode_index),
        timeSec: Number(r.time_sec),
        text: r.text,
        colorHex: r.color_hex,
        userId: r.user_id,
        authorName: r.author_name,
        createdAt: r.created_at,
      })),
    });
  });

  app.post("/api/v1/danmaku", async (c) => {
    const auth = requireSignedIn(c.get("user"));
    if (!auth.ok) return c.json({ error: auth.message }, auth.status);

    const body = await c.req
      .json<{ seriesKey?: string; episodeIndex?: number; timeSec?: number; text?: string; colorHex?: string }>()
      .catch(() => ({} as Record<string, unknown>));

    const seriesKey = asString(body.seriesKey, 80);
    const episodeIndex = asInt(body.episodeIndex, 0);
    const rawTime = Number(body.timeSec ?? 0);
    const timeSec = Number.isFinite(rawTime) ? Math.max(0, Math.round(rawTime * 10) / 10) : 0;
    const text = asString(body.text, 80);
    const rawColor = asString(body.colorHex, 16);
    const colorHex = /^#[0-9a-fA-F]{6}$/.test(rawColor) ? rawColor.toUpperCase() : "#FFFFFF";

    if (!seriesKey || !text) {
      return c.json({ error: "弹幕内容不能为空" }, 400);
    }

    const nowMs = Date.now();
    const cooldownCutoff = new Date(nowMs - 2_000).toISOString();
    const recentDanmaku = await c.env.DB.prepare(
      `SELECT id FROM drama_danmaku WHERE user_id = ? AND created_at > ? LIMIT 1`
    )
      .bind(auth.user.id, cooldownCutoff)
      .first<{ id: string }>();
    if (recentDanmaku) {
      return c.json({ error: "发送弹幕过于频繁，请稍后再试" }, 429);
    }

    const windowCutoff = new Date(nowMs - 10 * 60_000).toISOString();
    const quotaRow = await c.env.DB.prepare(
      `SELECT COUNT(*) AS cnt FROM drama_danmaku WHERE user_id = ? AND created_at > ?`
    )
      .bind(auth.user.id, windowCutoff)
      .first<{ cnt: number }>();
    if (Number(quotaRow?.cnt ?? 0) >= 60) {
      return c.json({ error: "10 分钟内发送弹幕已达上限，请稍后再试" }, 429);
    }

    const id = `dm_${randomTokenHex(8)}`;
    const nowIso = new Date().toISOString();
    await c.env.DB.prepare(
      `INSERT INTO drama_danmaku (id, series_key, episode_index, time_sec, text, color_hex, user_id, author_name, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`
    )
      .bind(id, seriesKey, episodeIndex, timeSec, text, colorHex, auth.user.id, auth.user.display_name, nowIso)
      .run();

    return c.json(
      {
        ok: true,
        item: {
          id,
          seriesKey,
          episodeIndex,
          timeSec,
          text,
          colorHex,
          userId: auth.user.id,
          authorName: auth.user.display_name,
          createdAt: nowIso,
        },
      },
      201
    );
  });

  app.delete("/api/v1/danmaku/:id", async (c) => {
    const auth = requireSignedIn(c.get("user"));
    if (!auth.ok) return c.json({ error: auth.message }, auth.status);

    const id = c.req.param("id");
    const row = await c.env.DB.prepare(`SELECT user_id FROM drama_danmaku WHERE id = ?`)
      .bind(id)
      .first<{ user_id: string }>();
    if (!row) return c.json({ error: "弹幕不存在" }, 404);
    if (row.user_id !== auth.user.id && auth.user.role !== "admin") {
      return c.json({ error: "仅发布者或管理员可删除" }, 403);
    }
    await c.env.DB.prepare(`DELETE FROM drama_danmaku WHERE id = ?`).bind(id).run();
    return c.json({ ok: true });
  });
}
