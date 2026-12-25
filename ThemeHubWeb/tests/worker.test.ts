import test from "node:test";
import assert from "node:assert/strict";
import { isLocalDevRequest, validateResourcePayload } from "../worker/security";
import { sanitizePreviewManifest } from "../worker/catalog";
import { extractCloudSyncSummary } from "../worker/cloudAndBooklists";
import app from "../worker/index";
import type { Env } from "../worker/types";

function buildStoredZip(entries: Array<{ name: string; content: string; overrideUncompressedSize?: number }>): Uint8Array {
  const enc = new TextEncoder();
  const localParts: Uint8Array[] = [];
  const cdParts: Uint8Array[] = [];
  let offset = 0;

  for (const entry of entries) {
    const nameBytes = enc.encode(entry.name);
    const dataBytes = enc.encode(entry.content);
    const uncompSize = entry.overrideUncompressedSize ?? dataBytes.byteLength;

    const local = new Uint8Array(30 + nameBytes.byteLength + dataBytes.byteLength);
    const lv = new DataView(local.buffer);
    lv.setUint32(0, 0x04034b50, true);
    lv.setUint16(4, 20, true);
    lv.setUint16(8, 0, true);
    lv.setUint32(18, dataBytes.byteLength, true);
    lv.setUint32(22, uncompSize, true);
    lv.setUint16(26, nameBytes.byteLength, true);
    local.set(nameBytes, 30);
    local.set(dataBytes, 30 + nameBytes.byteLength);
    localParts.push(local);

    const cd = new Uint8Array(46 + nameBytes.byteLength);
    const cv = new DataView(cd.buffer);
    cv.setUint32(0, 0x02014b50, true);
    cv.setUint16(4, 20, true);
    cv.setUint16(6, 20, true);
    cv.setUint16(10, 0, true);
    cv.setUint32(20, dataBytes.byteLength, true);
    cv.setUint32(24, uncompSize, true);
    cv.setUint16(28, nameBytes.byteLength, true);
    cv.setUint32(42, offset, true);
    cd.set(nameBytes, 46);
    cdParts.push(cd);

    offset += local.byteLength;
  }

  const cdOffset = offset;
  const cdSize = cdParts.reduce((s, p) => s + p.byteLength, 0);
  const eocd = new Uint8Array(22);
  const ev = new DataView(eocd.buffer);
  ev.setUint32(0, 0x06054b50, true);
  ev.setUint16(8, entries.length, true);
  ev.setUint16(10, entries.length, true);
  ev.setUint32(12, cdSize, true);
  ev.setUint32(16, cdOffset, true);

  const out = new Uint8Array(offset + cdSize + eocd.byteLength);
  let pos = 0;
  for (const p of [...localParts, ...cdParts, eocd]) {
    out.set(p, pos);
    pos += p.byteLength;
  }
  return out;
}

interface OtpRec {
  id: string;
  email: string;
  code_hash: string;
  expires_at: string;
  attempts: number;
  consumed: number;
  created_at: string;
  ip_hash: string | null;
}

function createMockEnv(overrides: Partial<Env> = {}): { env: Env; otps: OtpRec[] } {
  const otps: OtpRec[] = [];
  const kvStore = new Map<string, { value: ArrayBuffer; metadata?: Record<string, unknown> }>();

  const db = {
    prepare(sql: string) {
      let args: unknown[] = [];
      const stmt = {
        bind(...values: unknown[]) {
          args = values;
          return stmt;
        },
        async first<T = Record<string, unknown>>(): Promise<T | null> {
          if (sql.includes("FROM auth_otps WHERE email = ? AND created_at > ?")) {
            const [email, cutoff] = args as [string, string];
            const found = otps.find((r) => r.email === email && r.created_at > cutoff);
            return (found ? { id: found.id } : null) as T | null;
          }
          if (sql.includes("COUNT(*) AS cnt FROM auth_otps WHERE ip_hash = ?")) {
            const [ipHash, cutoff] = args as [string, string];
            const cnt = otps.filter((r) => r.ip_hash === ipHash && r.created_at > cutoff).length;
            return { cnt } as T;
          }
          if (sql.includes("UPDATE auth_otps") && sql.includes("SET attempts = attempts + 1")) {
            const [email, nowIso] = args as [string, string];
            const candidates = otps
              .filter((r) => r.email === email && r.consumed === 0 && r.expires_at > nowIso && r.attempts < 5)
              .sort((a, b) => b.created_at.localeCompare(a.created_at));
            const target = candidates[0];
            if (!target) return null;
            target.attempts += 1;
            return { id: target.id, code_hash: target.code_hash, attempts: target.attempts } as T;
          }
          if (sql.includes("SELECT expires_at, attempts, consumed FROM auth_otps")) {
            const [email] = args as [string];
            const latest = otps
              .filter((r) => r.email === email)
              .sort((a, b) => b.created_at.localeCompare(a.created_at))[0];
            return (latest ?? null) as T | null;
          }
          return null;
        },
        async run() {
          if (sql.includes("INSERT INTO auth_otps")) {
            const [id, email, code_hash, expires_at, created_at, ip_hash] = args as [
              string,
              string,
              string,
              string,
              string,
              string,
            ];
            otps.push({ id, email, code_hash, expires_at, attempts: 0, consumed: 0, created_at, ip_hash });
            return { meta: { changes: 1 } };
          }
          if (sql.includes("UPDATE auth_otps SET consumed = 1")) {
            const [id] = args as [string];
            const row = otps.find((r) => r.id === id && r.consumed === 0);
            if (!row) return { meta: { changes: 0 } };
            row.consumed = 1;
            return { meta: { changes: 1 } };
          }
          return { meta: { changes: 0 } };
        },
        async all() {
          return { results: [] };
        },
      };
      return stmt;
    },
    async batch(stmts: Array<{ run(): Promise<unknown> }>) {
      return Promise.all(stmts.map((s) => s.run()));
    },
  } as unknown as D1Database;

  const kv = {
    async put(key: string, value: ArrayBuffer | string, opts?: { metadata?: Record<string, unknown> }) {
      const buf = typeof value === "string" ? new TextEncoder().encode(value).buffer : value;
      kvStore.set(key, { value: buf, metadata: opts?.metadata });
    },
    async getWithMetadata(key: string) {
      const item = kvStore.get(key);
      return item ? { value: item.value, metadata: item.metadata ?? null } : { value: null, metadata: null };
    },
    async delete(key: string) {
      kvStore.delete(key);
    },
  } as unknown as KVNamespace;

  const env: Env = {
    DB: db,
    STORAGE_KV: kv,
    ASSETS: { fetch: async () => new Response("not found", { status: 404 }) } as unknown as Fetcher,
    APP_NAME: "观页主题广场",
    PUBLIC_BASE_URL: "https://themes.huaiju.xyz",
    ADMIN_EMAILS: "admin@example.com",
    RESEND_FROM_EMAIL: "noreply@example.com",
    ...overrides,
  };
  return { env, otps };
}

test("validateResourcePayload accepts valid .qtheme ZIP and rejects fake/traversal/bomb ZIPs", () => {
  const validZip = buildStoredZip([{ name: "theme.json", content: '{"name":"Test"}' }]);
  assert.deepEqual(validateResourcePayload(validZip, "theme", "ok.qtheme"), { ok: true, fileExt: "qtheme" });

  const missingThemeJson = buildStoredZip([{ name: "evil.apk", content: "not a theme" }]);
  assert.equal(validateResourcePayload(missingThemeJson, "theme", "fake.qtheme").ok, false);

  const traversalZip = buildStoredZip([{ name: "../theme.json", content: '{"name":"Bad"}' }]);
  assert.equal(validateResourcePayload(traversalZip, "theme", "slip.qtheme").ok, false);

  const zipBomb = buildStoredZip([
    { name: "theme.json", content: '{"name":"Bomb"}', overrideUncompressedSize: 200 * 1024 * 1024 },
  ]);
  assert.equal(validateResourcePayload(zipBomb, "theme", "bomb.qtheme").ok, false);

  const xssSvg = new TextEncoder().encode('<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>');
  assert.equal(validateResourcePayload(xssSvg, "bubble", "bad.svg").ok, false);
});

test("isLocalDevRequest allows localhost only", () => {
  assert.equal(isLocalDevRequest("http://localhost:5173/api/v1/auth/email/send-otp"), true);
  assert.equal(isLocalDevRequest("http://127.0.0.1:8787/api/v1/auth/email/send-otp"), true);
  assert.equal(isLocalDevRequest("https://themes.huaiju.xyz/api/v1/auth/email/send-otp"), false);
});

test("Worker blocks reflected CORS, blocks prod devCode OTP, enforces IP limit & atomic 5-attempt cap, and locks /files/*", async () => {
  const { env } = createMockEnv();

  // 1. /api/v1/auth/me must NOT reflect arbitrary Origin with credentials
  const corsRes = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/auth/me", { headers: { Origin: "https://evil.example" } }),
    env
  );
  assert.equal(corsRes.headers.get("Access-Control-Allow-Origin"), null);
  assert.equal(corsRes.headers.get("Access-Control-Allow-Credentials"), null);

  // 2. Cross-origin POST is rejected with 403
  const csrfRes = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/auth/logout", {
      method: "POST",
      headers: { Origin: "https://evil.example" },
    }),
    env
  );
  assert.equal(csrfRes.status, 403);

  // 3. Non-localhost send-otp without mail provider returns 503 and NEVER leaks devCode
  const prodOtpRes = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/auth/email/send-otp", {
      method: "POST",
      headers: { "Content-Type": "application/json", "CF-Connecting-IP": "1.2.3.4" },
      body: JSON.stringify({ email: "admin@example.com" }),
    }),
    env
  );
  assert.equal(prodOtpRes.status, 503);
  const prodBody = (await prodOtpRes.json()) as Record<string, unknown>;
  assert.equal(prodBody.devCode, undefined);

  // 4. Localhost dev OTP enforces 5-request per-IP cap across distinct target emails
  for (let i = 1; i <= 5; i++) {
    const r = await app.fetch(
      new Request("http://localhost:8787/api/v1/auth/email/send-otp", {
        method: "POST",
        headers: { "Content-Type": "application/json", "CF-Connecting-IP": "9.9.9.9" },
        body: JSON.stringify({ email: `u${i}@example.com` }),
      }),
      env
    );
    assert.equal(r.status, 200);
  }
  const sixth = await app.fetch(
    new Request("http://localhost:8787/api/v1/auth/email/send-otp", {
      method: "POST",
      headers: { "Content-Type": "application/json", "CF-Connecting-IP": "9.9.9.9" },
      body: JSON.stringify({ email: "u6@example.com" }),
    }),
    env
  );
  assert.equal(sixth.status, 429);

  // 5. Verify caps failed attempts atomically at 5
  for (let attempt = 1; attempt <= 5; attempt++) {
    const bad = await app.fetch(
      new Request("http://localhost:8787/api/v1/auth/email/verify", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ email: "u1@example.com", code: "000000" }),
      }),
      env
    );
    assert.equal(bad.status, 400);
  }
  const locked = await app.fetch(
    new Request("http://localhost:8787/api/v1/auth/email/verify", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ email: "u1@example.com", code: "000000" }),
    }),
    env
  );
  assert.equal(locked.status, 429);

  // 6. /files/* blocks archives/* and sets nosniff + sandbox CSP on previews/*
  const blockedArchive = await app.fetch(new Request("https://themes.huaiju.xyz/files/archives/foo/r1.qtheme"), env);
  assert.equal(blockedArchive.status, 400);

  await env.STORAGE_KV!.put("previews/demo/p1.webp", new Uint8Array([1, 2, 3, 4]).buffer, {
    metadata: { contentType: "image/webp" },
  });
  const okPreview = await app.fetch(new Request("https://themes.huaiju.xyz/files/previews/demo/p1.webp"), env);
  assert.equal(okPreview.status, 200);
  assert.equal(okPreview.headers.get("X-Content-Type-Options"), "nosniff");
  assert.equal(okPreview.headers.get("Content-Security-Policy"), "default-src 'none'; sandbox");
});

test("sanitizePreviewManifest whitelists safe palette fields and rejects malformed payloads", () => {
  const clean = sanitizePreviewManifest(
    JSON.stringify({
      lightBg: "#f7f5f0",
      darkBg: "#141518",
      lightAccent: "#b43e32ff",
      iconCount: 14,
      hasWallpaper: true,
      evilScript: "<script>alert(1)</script>",
    })
  );
  assert.deepEqual(clean, {
    lightBg: "#F7F5F0",
    darkBg: "#141518",
    lightAccent: "#B43E32",
    iconCount: 14,
    hasWallpaper: true,
  });
  assert.equal(sanitizePreviewManifest("not-json"), null);
  assert.equal(sanitizePreviewManifest("[]"), null);
  assert.equal(sanitizePreviewManifest("x".repeat(9000)), null);
});

test("GET /t/:id injects sanitized OpenGraph tags and POST /previews requires auth", async () => {
  const { env } = createMockEnv();
  env.ASSETS = {
    fetch: async () =>
      new Response(
        "<!doctype html><html><head><title>观页主题广场</title></head><body><div id='app'></div></body></html>",
        { headers: { "Content-Type": "text/html; charset=utf-8" } }
      ),
  } as unknown as Fetcher;

  const origPrepare = env.DB.prepare.bind(env.DB);
  env.DB.prepare = ((sql: string) => {
    if (sql.includes("FROM themes WHERE id = ? AND status = 'published'")) {
      return {
        bind: (id: string) => ({
          first: async () =>
            id === "song-ink"
              ? {
                  id: "song-ink",
                  author_id: "u1",
                  author_name: "墨客",
                  kind: "theme",
                  file_ext: "qtheme",
                  name: `绍宋<水墨>"典藏"`,
                  tagline: "极净宣纸与朱砂批注",
                  base_skin: "pureGlass",
                  accent_hex: "#B43E32",
                  canvas_light_hex: "#F7F5F0",
                  canvas_dark_hex: "#141518",
                  tags_json: '["古风"]',
                  preview_keys_json: '["previews/song-ink/r1_1.webp"]',
                  current_revision: 3,
                  min_app_schema: 5,
                  current_r2_key: "archives/song-ink/r3.qtheme",
                  current_file_size: 12000,
                  current_sha256: "abc",
                  latest_changelog: "优化暗黑",
                  downloads: 42,
                  likes_count: 9,
                  status: "published",
                  takedown_reason: null,
                  created_at: "2026-12-25T00:00:00Z",
                  updated_at: "2026-12-25T00:00:00Z",
                }
              : null,
        }),
      };
    }
    return origPrepare(sql);
  }) as typeof env.DB.prepare;

  const ogRes = await app.fetch(new Request("https://themes.huaiju.xyz/t/song-ink"), env);
  assert.equal(ogRes.status, 200);
  const html = await ogRes.text();
  assert.match(html, /<meta property="og:title" content="绍宋&lt;水墨&gt;&quot;典藏&quot; \(v3\) · 观页主题广场" \/>/);
  assert.match(html, /<meta property="og:image" content="https:\/\/themes\.huaiju\.xyz\/files\/previews\/song-ink\/r1_1\.webp" \/>/);
  assert.match(html, /<meta name="twitter:card" content="summary_large_image" \/>/);

  const unauthPreviews = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/themes/song-ink/previews", { method: "POST" }),
    env
  );
  assert.equal(unauthPreviews.status, 401);
});

test("extractCloudSyncSummary builds desktop shelf and notes overview safely", () => {
  const summary = extractCloudSyncSummary({
    books: [
      { title: "绍宋", author: "榴弹怕水", currentChapterIndex: 120, totalChapters: 400 },
      { title: "玄鉴仙族", author: "季越人", currentChapterIndex: 30, totalChapters: 600 },
    ],
    localNotes: [
      { bookTitle: "绍宋", chapterTitle: "第121章", paragraphExcerpt: "山河破碎", content: "气节拉满" },
    ],
    bookmarks: [{ id: "bm1" }],
    bookSources: [{ id: "src1" }, { id: "src2" }],
    aiCompanionMemories: [{ bookID: "b1" }],
  });

  assert.equal(summary.booksCount, 2);
  assert.equal(summary.notesCount, 1);
  assert.equal(summary.bookmarksCount, 1);
  assert.equal(summary.sourcesCount, 2);
  assert.equal(summary.aiArchivesCount, 1);
  assert.equal(summary.recentBooks[0]?.title, "绍宋");
  assert.equal(summary.recentNotes[0]?.content, "气节拉满");
});

test("Cloud Space & Booklist Plaza enforce auth and support CRUD + likes", async () => {
  const { env } = createMockEnv();
  const cloudRows = new Map<string, Record<string, unknown>>();
  const booklists = new Map<string, Record<string, unknown>>();
  const booklistLikes = new Set<string>();
  const authedUser = {
    id: "u_cloud_1",
    email: "reader@example.com",
    github_id: null,
    display_name: "观页书友",
    avatar_url: null,
    role: "user",
    is_banned: 0,
    created_at: "2026-12-25T00:00:00Z",
  };

  const origPrepare = env.DB.prepare.bind(env.DB);
  const runSingle = (sql: string, args: unknown[]) => {
    if (sql.includes("INSERT INTO cloud_sync_snapshots")) {
      cloudRows.set(String(args[0]), {
        user_id: args[0],
        r2_key: args[1],
        device_name: args[2],
        schema_version: args[3],
        payload_bytes: args[4],
        sha256: args[5],
        summary_json: args[6],
        updated_at: args[7],
      });
    } else if (sql.includes("DELETE FROM cloud_sync_snapshots")) {
      cloudRows.delete(String(args[0]));
    } else if (sql.includes("INSERT INTO booklists")) {
      booklists.set(String(args[0]), {
        id: args[0],
        author_id: args[1],
        author_name: args[2],
        title: args[3],
        tagline: args[4],
        tags_json: args[5],
        items_json: args[6],
        books_count: args[7],
        likes_count: 0,
        imports_count: 0,
        status: "published",
        created_at: args[8],
        updated_at: args[9],
      });
    } else if (sql.includes("INSERT OR IGNORE INTO booklist_likes")) {
      booklistLikes.add(`${args[0]}:${args[1]}`);
    } else if (sql.includes("DELETE FROM booklist_likes")) {
      booklistLikes.delete(`${args[0]}:${args[1]}`);
    } else if (sql.includes("UPDATE booklists SET likes_count = likes_count + 1")) {
      const row = booklists.get(String(args[0]));
      if (row) row.likes_count = Number(row.likes_count ?? 0) + 1;
    } else if (sql.includes("UPDATE booklists SET likes_count = MAX(0, likes_count - 1)")) {
      const row = booklists.get(String(args[0]));
      if (row) row.likes_count = Math.max(0, Number(row.likes_count ?? 0) - 1);
    } else if (sql.includes("UPDATE booklists SET imports_count = imports_count + 1")) {
      const row = booklists.get(String(args[0]));
      if (row) row.imports_count = Number(row.imports_count ?? 0) + 1;
    } else if (sql.includes("DELETE FROM booklists WHERE id = ?")) {
      booklists.delete(String(args[0]));
    }
  };

  env.DB.prepare = ((sql: string) => {
    let args: unknown[] = [];
    const stmt = {
      __sql: sql,
      __args: () => args,
      bind(...values: unknown[]) {
        args = values;
        return stmt;
      },
      async first() {
        if (sql.includes("FROM sessions s")) {
          return authedUser;
        }
        if (sql.includes("FROM cloud_sync_snapshots WHERE user_id = ?")) {
          return cloudRows.get(String(args[0])) ?? null;
        }
        if (sql.includes("FROM booklists WHERE id = ?")) {
          return booklists.get(String(args[0])) ?? null;
        }
        if (sql.includes("FROM booklist_likes WHERE booklist_id = ? AND user_id = ?")) {
          return booklistLikes.has(`${args[0]}:${args[1]}`) ? { ok: 1 } : null;
        }
        return origPrepare(sql).bind(...args).first();
      },
      async all() {
        if (sql.includes("FROM booklists WHERE status = 'published'")) {
          return { results: Array.from(booklists.values()) };
        }
        if (sql.includes("SELECT booklist_id FROM booklist_likes WHERE user_id = ?")) {
          const uid = String(args[0]);
          const hits = Array.from(booklistLikes)
            .filter((k) => k.endsWith(`:${uid}`))
            .map((k) => ({ booklist_id: k.split(":")[0] }));
          return { results: hits };
        }
        return { results: [] };
      },
      async run() {
        runSingle(sql, args);
        return { success: true };
      },
    };
    return stmt;
  }) as unknown as typeof env.DB.prepare;

  env.DB.batch = (async (stmts: Array<{ __sql: string; __args: () => unknown[] }>) => {
    for (const s of stmts) runSingle(s.__sql, s.__args());
    return [];
  }) as unknown as typeof env.DB.batch;

  // Unauthenticated cloud sync rejected
  const unauthCloud = await app.fetch(new Request("https://themes.huaiju.xyz/api/v1/cloud-sync/status"), env);
  assert.equal(unauthCloud.status, 401);

  const authHeaders = { Cookie: "guanye_hub_session=valid_test_token" };

  // Upload cloud snapshot
  const payload = JSON.stringify({
    schemaVersion: 2,
    books: [{ title: "绍宋", author: "榴弹怕水", currentChapterIndex: 10, totalChapters: 200 }],
    localNotes: [{ bookTitle: "绍宋", chapterTitle: "第11章", excerpt: "测试", content: "好书" }],
  });
  const putRes = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/cloud-sync/snapshot", {
      method: "PUT",
      headers: { ...authHeaders, "Content-Type": "application/json", "X-Guanye-Device": "iPhone 17 Pro" },
      body: payload,
    }),
    env
  );
  assert.equal(putRes.status, 200);
  const putJson = (await putRes.json()) as { ok: boolean; summary: { booksCount: number; notesCount: number } };
  assert.equal(putJson.ok, true);
  assert.equal(putJson.summary.booksCount, 1);
  assert.equal(putJson.summary.notesCount, 1);

  // Download cloud snapshot back verbatim
  const getSnap = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/cloud-sync/snapshot", { headers: authHeaders }),
    env
  );
  assert.equal(getSnap.status, 200);
  assert.equal(await getSnap.text(), payload);

  // Publish booklist, list it, like it, and delete it
  const createBl = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/booklists", {
      method: "POST",
      headers: { ...authHeaders, "Content-Type": "application/json" },
      body: JSON.stringify({
        title: "历史穿越书荒急救单",
        tagline: "口碑稳、文笔好",
        tags: ["历史", "完结"],
        items: [{ title: "绍宋", author: "榴弹怕水", rating: 5, review: "年度最佳历史文" }],
      }),
    }),
    env
  );
  assert.equal(createBl.status, 201);
  const blData = (await createBl.json()) as { booklist: { id: string; booksCount: number } };
  assert.equal(blData.booklist.booksCount, 1);

  const likeRes = await app.fetch(
    new Request(`https://themes.huaiju.xyz/api/v1/booklists/${blData.booklist.id}/like`, {
      method: "POST",
      headers: authHeaders,
    }),
    env
  );
  assert.equal(likeRes.status, 200);
  const likeJson = (await likeRes.json()) as { liked: boolean; likesCount: number };
  assert.equal(likeJson.liked, true);
  assert.equal(likeJson.likesCount, 1);

  const listRes = await app.fetch(new Request("https://themes.huaiju.xyz/api/v1/booklists"), env);
  assert.equal(listRes.status, 200);
  const listJson = (await listRes.json()) as { booklists: Array<{ id: string; likesCount: number }> };
  assert.equal(listJson.booklists.length, 1);
  assert.equal(listJson.booklists[0]?.likesCount, 1);

  const delRes = await app.fetch(
    new Request(`https://themes.huaiju.xyz/api/v1/booklists/${blData.booklist.id}`, {
      method: "DELETE",
      headers: authHeaders,
    }),
    env
  );
  assert.equal(delRes.status, 200);
});

test("Short Drama danmaku enforces auth on POST and lists by series + episode", async () => {
  const { env } = createMockEnv();
  const rows: Array<Record<string, unknown>> = [];
  const authedUser = {
    id: "u_dm_1",
    email: "dm@example.com",
    github_id: null,
    display_name: "追剧党",
    avatar_url: null,
    role: "user",
    is_banned: 0,
    created_at: "2026-12-25T00:00:00Z",
  };
  const origPrepare = env.DB.prepare.bind(env.DB);
  env.DB.prepare = ((sql: string) => {
    let args: unknown[] = [];
    const stmt = {
      bind(...values: unknown[]) {
        args = values;
        return stmt;
      },
      async first() {
        if (sql.includes("FROM sessions s")) return authedUser;
        if (sql.includes("SELECT user_id FROM drama_danmaku")) {
          return rows.find((r) => r.id === args[0]) ?? null;
        }
        return origPrepare(sql).bind(...args).first();
      },
      async all() {
        if (sql.includes("FROM drama_danmaku")) {
          return {
            results: rows.filter((r) => r.series_key === args[0] && r.episode_index === args[1]),
          };
        }
        return { results: [] };
      },
      async run() {
        if (sql.includes("INSERT INTO drama_danmaku")) {
          rows.push({
            id: args[0],
            series_key: args[1],
            episode_index: args[2],
            time_sec: args[3],
            text: args[4],
            color_hex: args[5],
            user_id: args[6],
            author_name: args[7],
            created_at: args[8],
          });
        } else if (sql.includes("DELETE FROM drama_danmaku")) {
          const idx = rows.findIndex((r) => r.id === args[0]);
          if (idx >= 0) rows.splice(idx, 1);
        }
        return { success: true };
      },
    };
    return stmt;
  }) as unknown as typeof env.DB.prepare;

  const unauth = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/danmaku", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ seriesKey: "庆余年", episodeIndex: 0, timeSec: 12.5, text: "前方高能" }),
    }),
    env
  );
  assert.equal(unauth.status, 401);

  const post = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/danmaku", {
      method: "POST",
      headers: { Cookie: "guanye_hub_session=ok", "Content-Type": "application/json" },
      body: JSON.stringify({ seriesKey: "庆余年", episodeIndex: 0, timeSec: 12.5, text: "前方高能！", colorHex: "#ffd54f" }),
    }),
    env
  );
  assert.equal(post.status, 201);
  const created = (await post.json()) as { item: { id: string; colorHex: string } };
  assert.equal(created.item.colorHex, "#FFD54F");

  const get = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/danmaku?seriesKey=%E5%BA%86%E4%BD%99%E5%B9%B4&episode=0"),
    env
  );
  assert.equal(get.status, 200);
  const list = (await get.json()) as { items: Array<{ text: string }> };
  assert.equal(list.items.length, 1);
  assert.equal(list.items[0]?.text, "前方高能！");
});
