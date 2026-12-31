import test from "node:test";
import assert from "node:assert/strict";
import { deflateRawSync } from "node:zlib";
import { isLocalDevRequest, sha256Hex, timingSafeEqualStrings, validateResourcePayload } from "../worker/security";
import { sanitizePreviewManifest } from "../worker/catalog";
import { extractCloudSyncSummary } from "../worker/cloudAndBooklists";
import { blobStorage } from "../worker/storage";
import { sendSmtpEmail } from "../worker/smtp";
import { extractThemeJsonFromZip, parseResourceFile, parseThemeObject } from "../src/qtheme";
import { buildFullCloudNotesMarkdown } from "../src/workspaceAndBooklists";
import { setMockSocketConnect } from "./cloudflare-sockets-stub";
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

function createMockEnv(overrides: Partial<Env> = {}): { env: Env; otps: OtpRec[]; kvGetTypes: Array<string | undefined> } {
  const otps: OtpRec[] = [];
  const kvGetTypes: Array<string | undefined> = [];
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
            const excludeRejected = sql.includes("invite_rejected");
            const found = otps.find(
              (r) =>
                r.email === email &&
                r.created_at > cutoff &&
                (!excludeRejected || r.code_hash !== "invite_rejected")
            );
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
            if (args.length === 7) {
              const [id, email, code_hash, ip_hash, expires_at, consumed, created_at] = args as [
                string,
                string,
                string,
                string,
                string,
                number,
                string,
              ];
              otps.push({ id, email, code_hash, expires_at, attempts: 0, consumed: Number(consumed), created_at, ip_hash });
            } else {
              const [id, email, code_hash, expires_at, created_at, ip_hash] = args as [
                string,
                string,
                string,
                string,
                string,
                string,
              ];
              const consumed = /consumed[^)]*\)\s*VALUES\s*\([^)]*,\s*1\s*,/i.test(sql) ? 1 : 0;
              otps.push({ id, email, code_hash, expires_at, attempts: 0, consumed, created_at, ip_hash });
            }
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
      const buf: ArrayBuffer =
        typeof value === "string" ? new Uint8Array(new TextEncoder().encode(value)).buffer : value;
      kvStore.set(key, { value: buf, metadata: opts?.metadata });
    },
    async getWithMetadata(key: string, type?: string) {
      kvGetTypes.push(type);
      const item = kvStore.get(key);
      if (!item) return { value: null, metadata: null };
      if (type === "stream") {
        const copy = new Uint8Array(item.value);
        const stream = new ReadableStream<Uint8Array>({
          start(controller) {
            controller.enqueue(copy);
            controller.close();
          },
        });
        return { value: stream, metadata: item.metadata ?? null };
      }
      return { value: item.value, metadata: item.metadata ?? null };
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
  return { env, otps, kvGetTypes };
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
    } else if (sql.includes("UPDATE booklists SET likes_count = (SELECT COUNT(*)")) {
      const bid = String(args[0]);
      const row = booklists.get(String(args[1]));
      if (row) row.likes_count = Array.from(booklistLikes).filter((k) => k.startsWith(`${bid}:`)).length;
    } else if (sql.includes("UPDATE booklists SET likes_count = ? WHERE id = ?")) {
      const row = booklists.get(String(args[1]));
      if (row) row.likes_count = Number(args[0]);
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
        if (sql.includes("FROM booklists WHERE author_id = ? AND created_at > ?")) {
          const [authorId, cutoff] = args as [string, string];
          for (const row of booklists.values()) {
            if (row.author_id === authorId && String(row.created_at) > cutoff) {
              return { id: row.id };
            }
          }
          return null;
        }
        if (sql.includes("FROM booklists WHERE id = ?")) {
          return booklists.get(String(args[0])) ?? null;
        }
        if (sql.includes("COUNT(*) AS cnt FROM booklist_likes WHERE booklist_id = ?")) {
          const bid = String(args[0]);
          const cnt = Array.from(booklistLikes).filter((k) => k.startsWith(`${bid}:`)).length;
          return { cnt };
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

test("GET /api/v1/booklists pushes q and tag into SQL BEFORE LIMIT 120 so older matches beyond 120 rows are returned", async () => {
  const { env } = createMockEnv();
  const allRows: Array<Record<string, unknown>> = [];

  allRows.push({
    id: "bl_old_gem",
    author_id: "u_old",
    author_name: "老书虫",
    title: "克苏鲁诡秘冷门神作单",
    tagline: "压箱底珍藏",
    tags_json: JSON.stringify(["克苏鲁", "完结"]),
    items_json: JSON.stringify([{ title: "诡秘之主", author: "爱潜水的乌贼", rating: 5, review: "蒸汽朋克经典" }]),
    books_count: 1,
    likes_count: 10,
    imports_count: 5,
    status: "published",
    created_at: "2026-01-01T00:00:00.000Z",
    updated_at: "2026-01-01T00:00:00.000Z",
  });
  for (let i = 0; i < 135; i++) {
    const ts = new Date(Date.UTC(2026, 5, 1, 0, 0, i)).toISOString();
    allRows.push({
      id: `bl_newer_${i}`,
      author_id: "u_new",
      author_name: "新晋推书官",
      title: `日常都市甜宠书单 #${i}`,
      tagline: "轻松下饭",
      tags_json: JSON.stringify(["都市", "日常"]),
      items_json: JSON.stringify([{ title: `甜宠作品${i}`, author: "佚名", rating: 4, review: "好看" }]),
      books_count: 1,
      likes_count: 0,
      imports_count: 0,
      status: "published",
      created_at: ts,
      updated_at: ts,
    });
  }

  const sqlLikeToRegex = (pattern: string): RegExp => {
    let out = "^";
    for (let i = 0; i < pattern.length; i++) {
      const ch = pattern[i];
      if (ch === "\\" && i + 1 < pattern.length) {
        out += pattern[++i].replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
      } else if (ch === "%") {
        out += "[\\s\\S]*";
      } else if (ch === "_") {
        out += ".";
      } else {
        out += ch.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
      }
    }
    return new RegExp(out + "$", "i");
  };

  let capturedSql = "";
  env.DB.prepare = ((sql: string) => {
    let args: unknown[] = [];
    const stmt = {
      bind(...values: unknown[]) {
        args = values;
        return stmt;
      },
      async first() {
        return null;
      },
      async all() {
        if (sql.includes("FROM booklists WHERE status = 'published'")) {
          capturedSql = sql;
          let filtered = allRows.filter((r) => r.status === "published");
          let argIdx = 0;
          if (sql.includes("tags_json LIKE ?")) {
            const re = sqlLikeToRegex(String(args[argIdx++]));
            filtered = filtered.filter((r) => re.test(String(r.tags_json)));
          }
          if (sql.includes("LOWER(title) LIKE ?")) {
            const rTitle = sqlLikeToRegex(String(args[argIdx++]));
            const rTagline = sqlLikeToRegex(String(args[argIdx++]));
            const rAuthor = sqlLikeToRegex(String(args[argIdx++]));
            const rTags = sqlLikeToRegex(String(args[argIdx++]));
            const rItems = sqlLikeToRegex(String(args[argIdx++]));
            filtered = filtered.filter(
              (r) =>
                rTitle.test(String(r.title).toLowerCase()) ||
                rTagline.test(String(r.tagline).toLowerCase()) ||
                rAuthor.test(String(r.author_name).toLowerCase()) ||
                rTags.test(String(r.tags_json).toLowerCase()) ||
                rItems.test(String(r.items_json).toLowerCase())
            );
          }
          filtered.sort((a, b) => String(b.updated_at).localeCompare(String(a.updated_at)));
          return { results: filtered.slice(0, 120) };
        }
        return { results: [] };
      },
      async run() {
        return { success: true };
      },
    };
    return stmt;
  }) as unknown as typeof env.DB.prepare;

  const unfilteredRes = await app.fetch(new Request("https://themes.huaiju.xyz/api/v1/booklists"), env);
  const unfilteredJson = (await unfilteredRes.json()) as { booklists: Array<{ id: string }> };
  assert.equal(unfilteredJson.booklists.length, 120);
  assert.equal(unfilteredJson.booklists.some((b) => b.id === "bl_old_gem"), false);

  const qRes = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/booklists?q=%E4%B9%8C%E8%B4%BC"),
    env
  );
  assert.equal(qRes.status, 200);
  assert.ok(capturedSql.includes("LOWER(items_json) LIKE ? ESCAPE '\\'"));
  const qJson = (await qRes.json()) as { booklists: Array<{ id: string }> };
  assert.equal(qJson.booklists.length, 1);
  assert.equal(qJson.booklists[0]?.id, "bl_old_gem");

  const tagRes = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/booklists?tag=%E5%85%8B%E8%8B%8F%E9%B2%81"),
    env
  );
  assert.equal(tagRes.status, 200);
  const tagJson = (await tagRes.json()) as { booklists: Array<{ id: string }> };
  assert.equal(tagJson.booklists.length, 1);
  assert.equal(tagJson.booklists[0]?.id, "bl_old_gem");
});

test("Concurrent booklist likes stay exact (likesCount === 1) and rapid repeat imports deduplicate", async () => {
  const { env } = createMockEnv();
  const authedUser = {
    id: "u_conc_1",
    email: "conc@example.com",
    github_id: null,
    display_name: "并发测试员",
    avatar_url: null,
    role: "user",
    is_banned: 0,
    created_at: "2026-12-25T00:00:00Z",
  };
  const booklistRow: Record<string, unknown> = {
    id: "bl_atomic_1",
    author_id: "u_author",
    author_name: "原作者",
    title: "并发原子计数测试单",
    tagline: "",
    tags_json: "[]",
    items_json: JSON.stringify([{ title: "绍宋", author: "榴弹怕水", rating: 5, review: "好" }]),
    books_count: 1,
    likes_count: 99,
    imports_count: 0,
    status: "published",
    created_at: "2026-12-25T00:00:00Z",
    updated_at: "2026-12-25T00:00:00Z",
  };
  const likesSet = new Set<string>();
  let forceRaceNullReads = 2;

  env.DB.prepare = ((sql: string) => {
    let args: unknown[] = [];
    const stmt = {
      bind(...values: unknown[]) {
        args = values;
        return stmt;
      },
      async first() {
        if (sql.includes("FROM sessions s")) return authedUser;
        if (sql.includes("FROM booklists WHERE id = ?")) {
          return args[0] === "bl_atomic_1" ? booklistRow : null;
        }
        if (sql.includes("SELECT 1 AS ok FROM booklist_likes")) {
          if (forceRaceNullReads > 0) {
            forceRaceNullReads -= 1;
            return null;
          }
          return likesSet.has(`${args[0]}:${args[1]}`) ? { ok: 1 } : null;
        }
        if (sql.includes("COUNT(*) AS cnt FROM booklist_likes WHERE booklist_id = ?")) {
          const cnt = Array.from(likesSet).filter((k) => k.startsWith(`${args[0]}:`)).length;
          return { cnt };
        }
        return null;
      },
      async all() {
        return { results: [] };
      },
      async run() {
        if (sql.includes("INSERT OR IGNORE INTO booklist_likes")) {
          likesSet.add(`${args[0]}:${args[1]}`);
        } else if (sql.includes("DELETE FROM booklist_likes")) {
          likesSet.delete(`${args[0]}:${args[1]}`);
        } else if (sql.includes("UPDATE booklists SET likes_count = (SELECT COUNT(*)")) {
          booklistRow.likes_count = Array.from(likesSet).filter((k) => k.startsWith(`${args[0]}:`)).length;
        } else if (sql.includes("UPDATE booklists SET likes_count = ? WHERE id = ?")) {
          booklistRow.likes_count = Number(args[0]);
        } else if (sql.includes("UPDATE booklists SET imports_count = imports_count + 1")) {
          booklistRow.imports_count = Number(booklistRow.imports_count) + 1;
        }
        return { success: true };
      },
    };
    return stmt;
  }) as unknown as typeof env.DB.prepare;

  const authHeaders = { Cookie: "guanye_hub_session=ok", "CF-Connecting-IP": "203.0.113.77" };
  const [r1, r2] = await Promise.all([
    app.fetch(new Request("https://themes.huaiju.xyz/api/v1/booklists/bl_atomic_1/like", { method: "POST", headers: authHeaders }), env),
    app.fetch(new Request("https://themes.huaiju.xyz/api/v1/booklists/bl_atomic_1/like", { method: "POST", headers: authHeaders }), env),
  ]);
  assert.equal(r1.status, 200);
  assert.equal(r2.status, 200);
  const j2 = (await r2.json()) as { liked: boolean; likesCount: number };
  assert.equal(j2.likesCount, 1);
  assert.equal(booklistRow.likes_count, 1);

  const imp1 = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/booklists/bl_atomic_1/import", {
      method: "POST",
      headers: { "CF-Connecting-IP": "198.51.100.42" },
    }),
    env
  );
  assert.equal(imp1.status, 200);
  const imp1Json = (await imp1.json()) as { ok: boolean; deduplicated?: boolean };
  assert.equal(imp1Json.ok, true);
  assert.equal(imp1Json.deduplicated, undefined);
  assert.equal(booklistRow.imports_count, 1);

  const imp2 = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/booklists/bl_atomic_1/import", {
      method: "POST",
      headers: { "CF-Connecting-IP": "198.51.100.42" },
    }),
    env
  );
  assert.equal(imp2.status, 200);
  const imp2Json = (await imp2.json()) as { ok: boolean; deduplicated?: boolean };
  assert.equal(imp2Json.ok, true);
  assert.equal(imp2Json.deduplicated, true);
  assert.equal(booklistRow.imports_count, 1);
});

test("Danmaku cooldown, booklist cooldown, and theme report spam deduplication enforce anti-spam limits", async () => {
  const { env } = createMockEnv();
  const authedUser = {
    id: "u_spam_1",
    email: "spam@example.com",
    github_id: null,
    display_name: "手速党",
    avatar_url: null,
    role: "user",
    is_banned: 0,
    created_at: "2026-12-25T00:00:00Z",
  };
  const danmakuRows: Array<{ id: string; user_id: string; created_at: string }> = [];
  const booklistRows: Array<{ id: string; author_id: string; created_at: string }> = [];
  const reportRows: Array<{ id: string; theme_id: string; reporter_hash: string; reason: string; status: string; created_at: string }> = [];

  env.DB.prepare = ((sql: string) => {
    let args: unknown[] = [];
    const stmt = {
      bind(...values: unknown[]) {
        args = values;
        return stmt;
      },
      async first() {
        if (sql.includes("FROM sessions s")) return authedUser;
        if (sql.includes("SELECT id FROM drama_danmaku WHERE user_id = ? AND created_at > ?")) {
          const [uid, cutoff] = args as [string, string];
          return danmakuRows.find((r) => r.user_id === uid && r.created_at > cutoff) ?? null;
        }
        if (sql.includes("COUNT(*) AS cnt FROM drama_danmaku WHERE user_id = ? AND created_at > ?")) {
          const [uid, cutoff] = args as [string, string];
          return { cnt: danmakuRows.filter((r) => r.user_id === uid && r.created_at > cutoff).length };
        }
        if (sql.includes("SELECT id FROM booklists WHERE author_id = ? AND created_at > ?")) {
          const [uid, cutoff] = args as [string, string];
          return booklistRows.find((r) => r.author_id === uid && r.created_at > cutoff) ?? null;
        }
        if (sql.includes("SELECT id FROM themes WHERE id = ?")) {
          return String(args[0]).startsWith("theme_") ? { id: args[0] } : null;
        }
        if (sql.includes("SELECT id FROM reports WHERE theme_id = ? AND reporter_hash = ? AND status = 'open'")) {
          const [tid, rhash] = args as [string, string];
          return reportRows.find((r) => r.theme_id === tid && r.reporter_hash === rhash && r.status === "open") ?? null;
        }
        if (sql.includes("COUNT(*) AS cnt FROM reports WHERE reporter_hash = ? AND created_at > ?")) {
          const [rhash, cutoff] = args as [string, string];
          return { cnt: reportRows.filter((r) => r.reporter_hash === rhash && r.created_at > cutoff).length };
        }
        return null;
      },
      async all() {
        return { results: [] };
      },
      async run() {
        if (sql.includes("INSERT INTO drama_danmaku")) {
          danmakuRows.push({ id: String(args[0]), user_id: String(args[6]), created_at: String(args[8]) });
        } else if (sql.includes("INSERT INTO booklists")) {
          booklistRows.push({ id: String(args[0]), author_id: String(args[1]), created_at: String(args[8]) });
        } else if (sql.includes("INSERT INTO reports")) {
          reportRows.push({
            id: String(args[0]),
            theme_id: String(args[1]),
            reporter_hash: String(args[2]),
            reason: String(args[3]),
            status: "open",
            created_at: String(args[4]),
          });
        }
        return { success: true };
      },
    };
    return stmt;
  }) as unknown as typeof env.DB.prepare;

  const authHeaders = { Cookie: "guanye_hub_session=ok", "Content-Type": "application/json" };

  const dm1 = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/danmaku", {
      method: "POST",
      headers: authHeaders,
      body: JSON.stringify({ seriesKey: "庆余年", episodeIndex: 1, timeSec: 3, text: "第一条弹幕" }),
    }),
    env
  );
  assert.equal(dm1.status, 201);

  const dm2 = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/danmaku", {
      method: "POST",
      headers: authHeaders,
      body: JSON.stringify({ seriesKey: "庆余年", episodeIndex: 1, timeSec: 3.2, text: "连发刷屏" }),
    }),
    env
  );
  assert.equal(dm2.status, 429);

  const blBody = JSON.stringify({
    title: "测试书单",
    tagline: "简介",
    tags: ["完结"],
    items: [{ title: "绍宋", author: "榴弹怕水", rating: 5, review: "神作" }],
  });
  const bl1 = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/booklists", { method: "POST", headers: authHeaders, body: blBody }),
    env
  );
  assert.equal(bl1.status, 201);
  const bl2 = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/booklists", { method: "POST", headers: authHeaders, body: blBody }),
    env
  );
  assert.equal(bl2.status, 429);

  const repHeaders = { "Content-Type": "application/json", "CF-Connecting-IP": "198.51.100.99" };
  const rep1 = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/themes/theme_1/report", {
      method: "POST",
      headers: repHeaders,
      body: JSON.stringify({ reason: "违规内容举报" }),
    }),
    env
  );
  assert.equal(rep1.status, 200);
  assert.equal(reportRows.length, 1);

  const repDup = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/themes/theme_1/report", {
      method: "POST",
      headers: repHeaders,
      body: JSON.stringify({ reason: "重复刷屏举报同一主题" }),
    }),
    env
  );
  assert.equal(repDup.status, 200);
  assert.equal(reportRows.length, 1);

  for (let i = 2; i <= 10; i++) {
    const r = await app.fetch(
      new Request(`https://themes.huaiju.xyz/api/v1/themes/theme_${i}/report`, {
        method: "POST",
        headers: repHeaders,
        body: JSON.stringify({ reason: `举报主题 ${i}` }),
      }),
      env
    );
    assert.equal(r.status, 200);
  }
  assert.equal(reportRows.length, 10);

  const rep11 = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/themes/theme_11/report", {
      method: "POST",
      headers: repHeaders,
      body: JSON.stringify({ reason: "超过每小时10次上限" }),
    }),
    env
  );
  assert.equal(rep11.status, 429);
});

test("buildFullCloudNotesMarkdown exports >80 notes and >400-char bodies without truncation", () => {
  const longExcerpt = "摘录原文片段".repeat(60);
  const longBody = "深度批注与读后感内容".repeat(60);
  const localNotes = Array.from({ length: 95 }, (_, idx) => ({
    bookID: "book-uuid-1",
    chapterTitle: `第 ${idx + 1} 章`,
    paragraphExcerpt: `${longExcerpt}#${idx + 1}`,
    content: `${longBody}#${idx + 1}`,
    createdAt: new Date(Date.UTC(2026, 11, 1, 0, idx, 0)).toISOString(),
  }));

  const md = buildFullCloudNotesMarkdown(
    {
      books: [{ id: "book-uuid-1", title: "诡秘之主" }],
      localNotes,
    },
    { updatedAt: "2026-12-26T00:00:00Z", deviceName: "iPhone 17 Pro" }
  );

  assert.ok(md.includes("藏书数：1 ｜ 笔记数：95"));
  assert.ok(md.includes("## 《诡秘之主》"));
  assert.ok(md.includes("### 第 1 章"));
  assert.ok(md.includes("### 第 95 章"));
  assert.ok(md.includes(`${longExcerpt}#95`));
  assert.ok(md.includes(`${longBody}#95`));
});

test("INVITE_CODE gate blocks new strangers, allows admins & valid invite codes, and locks anonymous reports", async () => {
  const { env, otps } = createMockEnv({
    INVITE_CODE: "GUANYE-2026",
    ADMIN_EMAILS: "owner@huaiju.xyz",
  });

  // 1. /api/v1/config exposes inviteOnly=true without leaking the secret
  const cfgRes = await app.fetch(new Request("http://127.0.0.1:8787/api/v1/config"), env);
  assert.equal(cfgRes.status, 200);
  const cfgText = await cfgRes.text();
  assert.equal(cfgText.includes("GUANYE-2026"), false);
  const cfg = JSON.parse(cfgText) as { inviteOnly?: boolean };
  assert.equal(cfg.inviteOnly, true);

  // 2. Stranger without inviteCode -> 403, records consumed rate-limit row, no active OTP issued
  const noCode = await app.fetch(
    new Request("http://127.0.0.1:8787/api/v1/auth/email/send-otp", {
      method: "POST",
      headers: { "Content-Type": "application/json", "CF-Connecting-IP": "198.51.100.10" },
      body: JSON.stringify({ email: "stranger@example.com" }),
    }),
    env
  );
  assert.equal(noCode.status, 403);
  assert.equal(otps.filter((o) => o.consumed === 0).length, 0);
  assert.equal(otps.filter((o) => o.code_hash === "invite_rejected" && o.consumed === 1).length, 1);

  // 3. Stranger with wrong inviteCode -> 403
  const badCode = await app.fetch(
    new Request("http://127.0.0.1:8787/api/v1/auth/email/send-otp", {
      method: "POST",
      headers: { "Content-Type": "application/json", "CF-Connecting-IP": "198.51.100.10" },
      body: JSON.stringify({ email: "stranger@example.com", inviteCode: "WRONG-CODE" }),
    }),
    env
  );
  assert.equal(badCode.status, 403);
  assert.equal(otps.filter((o) => o.consumed === 0).length, 0);
  assert.equal(otps.filter((o) => o.code_hash === "invite_rejected" && o.consumed === 1).length, 2);

  // 4. Stranger with valid inviteCode -> 200
  const okFriend = await app.fetch(
    new Request("http://127.0.0.1:8787/api/v1/auth/email/send-otp", {
      method: "POST",
      headers: { "Content-Type": "application/json", "CF-Connecting-IP": "198.51.100.11" },
      body: JSON.stringify({ email: "friend@example.com", inviteCode: "GUANYE-2026" }),
    }),
    env
  );
  assert.equal(okFriend.status, 200);
  assert.equal(otps.filter((o) => o.consumed === 0).length, 1);

  // 5. Admin email bypasses inviteCode requirement -> 200
  const okAdmin = await app.fetch(
    new Request("http://127.0.0.1:8787/api/v1/auth/email/send-otp", {
      method: "POST",
      headers: { "Content-Type": "application/json", "CF-Connecting-IP": "198.51.100.12" },
      body: JSON.stringify({ email: "owner@huaiju.xyz" }),
    }),
    env
  );
  assert.equal(okAdmin.status, 200);
  assert.equal(otps.filter((o) => o.consumed === 0).length, 2);

  // 6. Anonymous theme report is blocked (401) in invite-only mode
  const anonReport = await app.fetch(
    new Request("http://127.0.0.1:8787/api/v1/themes/theme_1/report", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ reason: "spam test" }),
    }),
    env
  );
  assert.equal(anonReport.status, 401);
});

test("C11: send-otp runs Turnstile and IP rate limit BEFORE user/invite lookup and throttles 5 wrong invite codes with 429", async () => {
  const { env, otps } = createMockEnv({
    INVITE_CODE: "SECRET-INVITE",
    TURNSTILE_SECRET_KEY: "ts-secret",
  });

  let userLookupCount = 0;
  const origPrepare = env.DB.prepare.bind(env.DB);
  env.DB.prepare = ((sql: string) => {
    if (sql.includes("SELECT id FROM users WHERE email = ?")) {
      userLookupCount += 1;
    }
    return origPrepare(sql);
  }) as typeof env.DB.prepare;

  // Missing turnstileToken -> rejected with 400 BEFORE querying users table (blocks email enumeration)
  const missingTs = await app.fetch(
    new Request("http://127.0.0.1:8787/api/v1/auth/email/send-otp", {
      method: "POST",
      headers: { "Content-Type": "application/json", "CF-Connecting-IP": "203.0.113.50" },
      body: JSON.stringify({ email: "victim@example.com" }),
    }),
    env
  );
  assert.equal(missingTs.status, 400);
  assert.equal(userLookupCount, 0);

  // Without Turnstile configured, 5 wrong invite codes return 403 and record ip_hash; 6th returns 429 BEFORE user lookup
  const envNoTs = createMockEnv({ INVITE_CODE: "SECRET-INVITE" });
  let noTsUserLookups = 0;
  const origPrep2 = envNoTs.env.DB.prepare.bind(envNoTs.env.DB);
  envNoTs.env.DB.prepare = ((sql: string) => {
    if (sql.includes("SELECT id FROM users WHERE email = ?")) {
      noTsUserLookups += 1;
    }
    return origPrep2(sql);
  }) as typeof envNoTs.env.DB.prepare;

  for (let i = 1; i <= 5; i++) {
    const r = await app.fetch(
      new Request("http://127.0.0.1:8787/api/v1/auth/email/send-otp", {
        method: "POST",
        headers: { "Content-Type": "application/json", "CF-Connecting-IP": "203.0.113.51" },
        body: JSON.stringify({ email: `probe${i}@example.com`, inviteCode: `GUESS-${i}` }),
      }),
      envNoTs.env
    );
    assert.equal(r.status, 403);
  }
  assert.equal(envNoTs.otps.length, 5);
  assert.equal(noTsUserLookups, 5);

  const sixthAttempt = await app.fetch(
    new Request("http://127.0.0.1:8787/api/v1/auth/email/send-otp", {
      method: "POST",
      headers: { "Content-Type": "application/json", "CF-Connecting-IP": "203.0.113.51" },
      body: JSON.stringify({ email: "probe6@example.com", inviteCode: "GUESS-6" }),
    }),
    envNoTs.env
  );
  assert.equal(sixthAttempt.status, 429);
  // 6th attempt was blocked by IP rate-limit BEFORE querying users table
  assert.equal(noTsUserLookups, 5);
  assert.equal(otps.length, 0);
});

test("C12: streaming byte limits abort chunked uploads early with 413, cap previews at 4, and check archiveField.size", async () => {
  const { env } = createMockEnv();
  const authedAdmin = {
    id: "u_admin",
    email: "admin@example.com",
    github_id: null,
    display_name: "Admin",
    avatar_url: null,
    role: "admin",
    is_banned: 0,
    created_at: "2026-12-25T00:00:00Z",
  };
  const origPrepare = env.DB.prepare.bind(env.DB);
  env.DB.prepare = ((sql: string) => {
    if (sql.includes("FROM sessions s")) {
      return { bind: () => ({ first: async () => authedAdmin }) };
    }
    if (sql.includes("FROM themes WHERE id = ?")) {
      return {
        bind: () => ({
          first: async () => ({
            id: "demo-theme",
            author_id: "u_admin",
            author_name: "Admin",
            kind: "theme",
            file_ext: "qtheme",
            name: "Demo",
            tagline: "",
            base_skin: "pureGlass",
            accent_hex: "#B43E32",
            canvas_light_hex: "#F7F5F0",
            canvas_dark_hex: "#141518",
            tags_json: "[]",
            preview_keys_json: "[]",
            current_revision: 1,
            min_app_schema: 5,
            current_r2_key: "archives/demo/r1.qtheme",
            current_file_size: 100,
            current_sha256: "abc",
            latest_changelog: "init",
            downloads: 0,
            likes_count: 0,
            status: "published",
            takedown_reason: null,
            created_at: "2026-12-25T00:00:00Z",
            updated_at: "2026-12-25T00:00:00Z",
          }),
        }),
      };
    }
    return origPrepare(sql);
  }) as unknown as typeof env.DB.prepare;

  // 1. Chunked 20 MiB stream (without Content-Length) to PUT /api/v1/cloud-sync/snapshot aborts early with 413
  let cloudChunksPulled = 0;
  const oneMiB = new Uint8Array(1024 * 1024).fill(0x61);
  const cloudStream = new ReadableStream<Uint8Array>({
    pull(controller) {
      cloudChunksPulled += 1;
      if (cloudChunksPulled > 20) {
        controller.close();
        return;
      }
      controller.enqueue(oneMiB);
    },
  });
  const cloudReq = new Request("https://themes.huaiju.xyz/api/v1/cloud-sync/snapshot", {
    method: "PUT",
    headers: { Cookie: "guanye_hub_session=ok", "Content-Type": "application/json" },
    body: cloudStream,
    // @ts-expect-error Node undici requires duplex: "half" for stream bodies
    duplex: "half",
  });
  const cloudRes = await app.fetch(cloudReq, env);
  assert.equal(cloudRes.status, 413);
  assert.ok(cloudChunksPulled <= 18, `Expected early stream abort (<=18 chunks), got ${cloudChunksPulled}`);

  // 2. Chunked 40 MiB stream (without Content-Length) to POST /api/v1/themes aborts early with 413
  let multipartChunksPulled = 0;
  const multipartStream = new ReadableStream<Uint8Array>({
    pull(controller) {
      multipartChunksPulled += 1;
      if (multipartChunksPulled > 40) {
        controller.close();
        return;
      }
      controller.enqueue(oneMiB);
    },
  });
  const mpReq = new Request("https://themes.huaiju.xyz/api/v1/themes", {
    method: "POST",
    headers: {
      Cookie: "guanye_hub_session=ok",
      "Content-Type": "multipart/form-data; boundary=----GuanyeBoundary",
    },
    body: multipartStream,
    // @ts-expect-error Node undici requires duplex: "half" for stream bodies
    duplex: "half",
  });
  const mpRes = await app.fetch(mpReq, env);
  assert.equal(mpRes.status, 413);
  assert.ok(multipartChunksPulled <= 37, `Expected early multipart abort (<=37 chunks), got ${multipartChunksPulled}`);

  // 3. Reject > 4 previews with 400
  const validZip = buildStoredZip([{ name: "theme.json", content: '{"name":"Demo","chrome":{}}' }]);
  const pngHeader = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0, 1, 2, 3, 4]);
  const formTooManyPreviews = new FormData();
  formTooManyPreviews.append("name", "Demo");
  formTooManyPreviews.append("archive", new File([validZip], "demo.qtheme"));
  for (let i = 0; i < 5; i++) {
    formTooManyPreviews.append("previews", new File([pngHeader], `p${i}.png`, { type: "image/png" }));
  }
  const tooManyRes = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/themes", {
      method: "POST",
      headers: { Cookie: "guanye_hub_session=ok" },
      body: formTooManyPreviews,
    }),
    env
  );
  assert.equal(tooManyRes.status, 400);

  // Also reject > 4 previews on POST /api/v1/themes/:id/previews
  const previewsOnlyForm = new FormData();
  for (let i = 0; i < 5; i++) {
    previewsOnlyForm.append("previews", new File([pngHeader], `p${i}.png`, { type: "image/png" }));
  }
  const previewsOnlyRes = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/themes/demo-theme/previews", {
      method: "POST",
      headers: { Cookie: "guanye_hub_session=ok" },
      body: previewsOnlyForm,
    }),
    env
  );
  assert.equal(previewsOnlyRes.status, 400);

  // 4. Oversized bubble (> 5 MiB MAX_RESOURCE_TEXT_BYTES) rejected via archiveField.size check
  const bigBubble = new Uint8Array(5 * 1024 * 1024 + 128).fill(0x20);
  const bigBubbleForm = new FormData();
  bigBubbleForm.append("kind", "bubble");
  bigBubbleForm.append("name", "TooBigBubble");
  bigBubbleForm.append("archive", new File([bigBubble], "huge.css"));
  const bigBubbleRes = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/themes", {
      method: "POST",
      headers: { Cookie: "guanye_hub_session=ok" },
      body: bigBubbleForm,
    }),
    env
  );
  assert.equal(bigBubbleRes.status, 413);
});

test("C13 & I13: download rev routing/caching/HEAD, optimistic revision 409, cloud-sync If-Match 412 + versioned cleanup, KV stream, and atomic likes/quota", async () => {
  const { env, kvGetTypes } = createMockEnv();
  const deletedBlobs: string[] = [];
  const kvRef = env.STORAGE_KV!;
  const origKvDelete = kvRef.delete.bind(kvRef);
  kvRef.delete = (async (k: string) => {
    deletedBlobs.push(k);
    return origKvDelete(k);
  }) as KVNamespace["delete"];

  await blobStorage.put(env, "archives/t1/r1.qtheme", new TextEncoder().encode("REV1_DATA"), {
    contentType: "application/octet-stream",
  });
  await blobStorage.put(env, "archives/t1/r2.qtheme", new TextEncoder().encode("REV2_DATA"), {
    contentType: "application/octet-stream",
  });

  // Verify KV get() uses "stream"
  const kvObj = await blobStorage.get(env, "archives/t1/r1.qtheme");
  assert.ok(kvObj);
  assert.ok(kvGetTypes.includes("stream"), `Expected KV getWithMetadata(..., "stream"), got ${JSON.stringify(kvGetTypes)}`);

  let downloads = 10;
  let simulateRevisionRaceConflict = false;
  const themeRow: Record<string, unknown> = {
    id: "t1",
    author_id: "u_user",
    author_name: "Author",
    kind: "theme",
    file_ext: "qtheme",
    name: "SongInk",
    tagline: "",
    base_skin: "pureGlass",
    accent_hex: "#B43E32",
    canvas_light_hex: "#F7F5F0",
    canvas_dark_hex: "#141518",
    tags_json: "[]",
    preview_keys_json: "[]",
    current_revision: 2,
    min_app_schema: 5,
    current_r2_key: "archives/t1/r2.qtheme",
    current_file_size: 9,
    current_sha256: "sha256_rev2",
    latest_changelog: "v2",
    downloads: 10,
    likes_count: 0,
    status: "published",
    takedown_reason: null,
    created_at: "2026-12-25T00:00:00Z",
    updated_at: "2026-12-25T00:00:00Z",
  };
  const authedUser = {
    id: "u_user",
    email: "author@example.com",
    github_id: null,
    display_name: "Author",
    avatar_url: null,
    role: "user",
    is_banned: 0,
    created_at: "2026-12-25T00:00:00Z",
  };
  const cloudRows = new Map<string, Record<string, unknown>>();
  const themeLikes = new Set<string>();
  const uploadEvents: Array<{ id: string; user_id: string; theme_id: string; created_at: string }> = [];
  const executedSqls: string[] = [];

  env.DB.prepare = ((sql: string) => {
    executedSqls.push(sql);
    let args: unknown[] = [];
    const stmt = {
      __sql: sql,
      __args: () => args,
      bind(...values: unknown[]) {
        args = values;
        return stmt;
      },
      async first() {
        if (sql.includes("FROM sessions s")) return authedUser;
        if (sql.includes("FROM themes WHERE id = ?")) return args[0] === "t1" ? { ...themeRow, downloads } : null;
        if (sql.includes("FROM theme_revisions WHERE theme_id = ? AND revision = ?")) {
          if (args[0] === "t1" && Number(args[1]) === 1) {
            return { r2_key: "archives/t1/r1.qtheme", sha256: "sha256_rev1", file_size: 9 };
          }
          return null;
        }
        if (sql.includes("FROM cloud_sync_snapshots WHERE user_id = ?")) {
          return cloudRows.get(String(args[0])) ?? null;
        }
        if (sql.includes("SELECT 1 AS ok FROM theme_likes")) {
          return themeLikes.has(`${args[0]}:${args[1]}`) ? { ok: 1 } : null;
        }
        return null;
      },
      async all() {
        if (sql.includes("FROM themes WHERE status = 'published'")) {
          return { results: [themeRow] };
        }
        return { results: [] };
      },
      async run() {
        if (sql.includes("UPDATE themes SET downloads = downloads + 1")) {
          downloads += 1;
          return { meta: { changes: 1 } };
        }
        if (sql.includes("INSERT INTO upload_events") && sql.includes("WHERE (SELECT COUNT(*)")) {
          const [id, uid, tid, createdAt, countUid, since, limit] = args as [
            string,
            string,
            string,
            string,
            string,
            string,
            number,
          ];
          const current = uploadEvents.filter((e) => e.user_id === countUid && e.created_at > since).length;
          if (current >= Number(limit)) {
            return { meta: { changes: 0 } };
          }
          uploadEvents.push({ id, user_id: uid, theme_id: tid, created_at: createdAt });
          return { meta: { changes: 1 } };
        }
        if (sql.includes("DELETE FROM upload_events WHERE id = ?")) {
          const idx = uploadEvents.findIndex((e) => e.id === String(args[0]));
          if (idx >= 0) uploadEvents.splice(idx, 1);
          return { meta: { changes: idx >= 0 ? 1 : 0 } };
        }
        if (sql.includes("UPDATE upload_events SET theme_id = ? WHERE id = ?")) {
          const ev = uploadEvents.find((e) => e.id === String(args[1]));
          if (ev) ev.theme_id = String(args[0]);
          return { meta: { changes: ev ? 1 : 0 } };
        }
        if (sql.includes("UPDATE themes SET") && sql.includes("current_revision = ?")) {
          if (simulateRevisionRaceConflict) {
            return { meta: { changes: 0 } };
          }
          return { meta: { changes: 1 } };
        }
        if (sql.includes("INSERT OR IGNORE INTO theme_likes")) {
          themeLikes.add(`${args[0]}:${args[1]}`);
          return { meta: { changes: 1 } };
        }
        if (sql.includes("UPDATE themes SET likes_count = (SELECT COUNT(*) FROM theme_likes")) {
          themeRow.likes_count = Array.from(themeLikes).filter((k) => k.startsWith(`${args[0]}:`)).length;
          return { meta: { changes: 1 } };
        }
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
          return { meta: { changes: 1 } };
        }
        return { meta: { changes: 1 } };
      },
    };
    return stmt;
  }) as unknown as typeof env.DB.prepare;

  // 1. Download without rev -> current_r2_key + Cache-Control: no-cache + nosniff + downloads++
  const dlLatest = await app.fetch(new Request("https://themes.huaiju.xyz/api/v1/themes/t1/download"), env);
  assert.equal(dlLatest.status, 200);
  assert.equal(await dlLatest.text(), "REV2_DATA");
  assert.equal(dlLatest.headers.get("Cache-Control"), "no-cache");
  assert.equal(dlLatest.headers.get("X-Content-Type-Options"), "nosniff");
  assert.equal(dlLatest.headers.get("X-Theme-Revision"), "2");
  assert.equal(downloads, 11);

  // 2. Download historical ?rev=1 -> r1 blob + immutable cache + _v1 filename
  const dlRev1 = await app.fetch(new Request("https://themes.huaiju.xyz/api/v1/themes/t1/download?rev=1"), env);
  assert.equal(dlRev1.status, 200);
  assert.equal(await dlRev1.text(), "REV1_DATA");
  assert.equal(dlRev1.headers.get("Cache-Control"), "public, max-age=86400, immutable");
  assert.equal(dlRev1.headers.get("X-Theme-SHA256"), "sha256_rev1");
  assert.equal(dlRev1.headers.get("X-Theme-Revision"), "1");
  assert.match(dlRev1.headers.get("Content-Disposition") ?? "", /_v1\.qtheme/);
  assert.equal(downloads, 12);

  // 3. Invalid rev -> 400; missing rev -> 404; HEAD does NOT bump downloads
  const dlBadRev = await app.fetch(new Request("https://themes.huaiju.xyz/api/v1/themes/t1/download?rev=abc"), env);
  assert.equal(dlBadRev.status, 400);
  const dlMissingRev = await app.fetch(new Request("https://themes.huaiju.xyz/api/v1/themes/t1/download?rev=99"), env);
  assert.equal(dlMissingRev.status, 404);

  const headRes = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/themes/t1/download?rev=2", { method: "HEAD" }),
    env
  );
  assert.equal(headRes.status, 200);
  assert.equal(headRes.headers.get("Cache-Control"), "public, max-age=86400, immutable");
  assert.equal(downloads, 12);

  // 4. Optimistic concurrency on POST /api/v1/themes/:id/revisions -> 409 and cleans up uploaded r2Key
  simulateRevisionRaceConflict = true;
  const revZip = buildStoredZip([{ name: "theme.json", content: '{"name":"Race","chrome":{}}' }]);
  const revForm = new FormData();
  revForm.append("archive", new File([revZip], "race.qtheme"));
  const conflictRes = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/themes/t1/revisions", {
      method: "POST",
      headers: { Cookie: "guanye_hub_session=ok" },
      body: revForm,
    }),
    env
  );
  assert.equal(conflictRes.status, 409);
  await new Promise((r) => setTimeout(r, 10));
  assert.ok(deletedBlobs.some((k) => k.startsWith("archives/t1/r3_")), "Expected orphaned r3 archive blob to be deleted");
  // Quota reservation must be released when 409 conflict aborts the revision upload
  assert.equal(uploadEvents.length, 0);

  // 5. Cloud-sync If-Match 412, versioned key, and previous r2_key cleanup
  const snap1 = JSON.stringify({ schemaVersion: 2, books: [{ title: "Book1" }] });
  const snap1Sha = await sha256Hex(new TextEncoder().encode(snap1));
  const ifMatchEmpty = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/cloud-sync/snapshot", {
      method: "PUT",
      headers: { Cookie: "guanye_hub_session=ok", "If-Match": "*" },
      body: snap1,
    }),
    env
  );
  assert.equal(ifMatchEmpty.status, 412);

  const put1 = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/cloud-sync/snapshot", {
      method: "PUT",
      headers: { Cookie: "guanye_hub_session=ok" },
      body: snap1,
    }),
    env
  );
  assert.equal(put1.status, 200);
  const expectedKey1 = `cloud-sync/u_user/${snap1Sha.slice(0, 16)}.json`;
  assert.equal(cloudRows.get("u_user")?.r2_key, expectedKey1);

  const snap2 = JSON.stringify({ schemaVersion: 2, books: [{ title: "Book1" }, { title: "Book2" }] });
  const badIfMatch = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/cloud-sync/snapshot", {
      method: "PUT",
      headers: { Cookie: "guanye_hub_session=ok", "If-Match": '"wrong_sha"' },
      body: snap2,
    }),
    env
  );
  assert.equal(badIfMatch.status, 412);

  const goodIfMatch = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/cloud-sync/snapshot", {
      method: "PUT",
      headers: { Cookie: "guanye_hub_session=ok", "If-Match": `W/"${snap1Sha}"` },
      body: snap2,
    }),
    env
  );
  assert.equal(goodIfMatch.status, 200);
  await new Promise((r) => setTimeout(r, 10));
  assert.ok(deletedBlobs.includes(expectedKey1), "Expected previous cloud-sync versioned blob to be deleted");

  // 6. Atomic likes single-statement SQL & atomic daily upload quota reservation/rollback
  const likeThemeRes = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/themes/t1/like", {
      method: "POST",
      headers: { Cookie: "guanye_hub_session=ok" },
    }),
    env
  );
  assert.equal(likeThemeRes.status, 200);
  assert.ok(
    executedSqls.some((s) => s.includes("UPDATE themes SET likes_count = (SELECT COUNT(*) FROM theme_likes")),
    "Expected single-statement atomic theme likes_count UPDATE"
  );

  // Invalid theme upload (missing name) must NOT burn quota
  const badThemeForm = new FormData();
  badThemeForm.append("name", "");
  badThemeForm.append("archive", new File([revZip], "noname.qtheme"));
  const badUploadRes = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/themes", {
      method: "POST",
      headers: { Cookie: "guanye_hub_session=ok" },
      body: badThemeForm,
    }),
    env
  );
  assert.equal(badUploadRes.status, 400);
  assert.equal(uploadEvents.length, 0);

  // 7 concurrent valid uploads -> exactly 5 succeed (201) and 2 get 429
  const validUploads = await Promise.all(
    Array.from({ length: 7 }, (_, idx) => {
      const f = new FormData();
      f.append("name", `ConcurrentTheme${idx}`);
      f.append("archive", new File([revZip], `c${idx}.qtheme`));
      return app.fetch(
        new Request("https://themes.huaiju.xyz/api/v1/themes", {
          method: "POST",
          headers: { Cookie: "guanye_hub_session=ok" },
          body: f,
        }),
        env
      );
    })
  );
  const statuses = validUploads.map((r) => r.status).sort();
  assert.deepEqual(statuses, [201, 201, 201, 201, 201, 429, 429]);
});

test("C14, I14, I15: SVG entity/SMIL sanitizer, /t/:id $ replacement & headers, SMTP timeout/caps, CSRF Sec-Fetch-Site, onError 500, and GitHub verified email", async () => {
  // 1. C14 SVG sanitizer catches XML-prefixed SVG in .styles, entity-encoded javascript:, SMIL, feImage, data:image/svg+xml
  const evilPayloads: Array<[string, string]> = [
    ["evil.styles", '<?xml version="1.0"?><svg xmlns="http://www.w3.org/2000/svg" onload="alert(1)"></svg>'],
    ["smil.svg", '<svg xmlns="http://www.w3.org/2000/svg"><set attributeName="onmouseover" to="alert(1)"/></svg>'],
    ["anim.svg", '<svg xmlns="http://www.w3.org/2000/svg"><animate attributeName="href" values="javascript:alert(1)"/></svg>'],
    ["entity.svg", '<svg xmlns="http://www.w3.org/2000/svg"><a href="&#x6a;&#x61;&#x76;&#x61;&#x73;&#x63;&#x72;&#x69;&#x70;&#x74;&colon;alert(1)">x</a></svg>'],
    ["slash_on.svg", '<svg/onload=alert(1) xmlns="http://www.w3.org/2000/svg"></svg>'],
    ["feimage.svg", '<svg xmlns="http://www.w3.org/2000/svg"><filter><feImage href="https://evil.example/x.svg"/></filter></svg>'],
    ["datasvg.svg", '<svg xmlns="http://www.w3.org/2000/svg"><image href="data:image/svg+xml;base64,PHN2Zz4="/></svg>'],
    ["vb.svg", '<svg xmlns="http://www.w3.org/2000/svg"><a href="vbscript:msgbox(1)">x</a></svg>'],
  ];
  for (const [fname, markup] of evilPayloads) {
    const res = validateResourcePayload(new TextEncoder().encode(markup), "bubble", fname);
    assert.equal(res.ok, false, `Expected unsafe SVG payload ${fname} to be rejected`);
  }

  // 2. I14: GET /t/:id preserves literal $`, $&, $$ without duplicating <head> markup and sets security headers
  const { env } = createMockEnv();
  env.ASSETS = {
    fetch: async () =>
      new Response("<!doctype html><html><head><meta charset='utf-8'><title>Hub</title></head><body>OK</body></html>", {
        headers: { "Content-Type": "text/html; charset=utf-8" },
      }),
  } as unknown as Fetcher;
  const origPrepare = env.DB.prepare.bind(env.DB);
  env.DB.prepare = ((sql: string) => {
    if (sql.includes("FROM themes WHERE id = ? AND status = 'published'")) {
      return {
        bind: () => ({
          first: async () => ({
            id: "dollar-theme",
            author_id: "u1",
            author_name: "Author",
            kind: "theme",
            file_ext: "qtheme",
            name: "Price $` $& $$",
            tagline: "Tag $` $& $$",
            base_skin: "pureGlass",
            accent_hex: "#B43E32",
            canvas_light_hex: "#F7F5F0",
            canvas_dark_hex: "#141518",
            tags_json: "[]",
            preview_keys_json: "[]",
            current_revision: 1,
            min_app_schema: 5,
            current_r2_key: "archives/dollar/r1.qtheme",
            current_file_size: 100,
            current_sha256: "abc",
            latest_changelog: "v1",
            downloads: 0,
            likes_count: 0,
            status: "published",
            takedown_reason: null,
            created_at: "2026-12-25T00:00:00Z",
            updated_at: "2026-12-25T00:00:00Z",
          }),
        }),
      };
    }
    return origPrepare(sql);
  }) as unknown as typeof env.DB.prepare;

  const shareRes = await app.fetch(new Request("https://themes.huaiju.xyz/t/dollar-theme"), env);
  assert.equal(shareRes.status, 200);
  assert.equal(shareRes.headers.get("X-Frame-Options"), "DENY");
  assert.equal(shareRes.headers.get("X-Content-Type-Options"), "nosniff");
  assert.equal(shareRes.headers.get("Referrer-Policy"), "strict-origin-when-cross-origin");
  const shareHtml = await shareRes.text();
  assert.ok(shareHtml.includes("<title>Price $` $&amp; $$ (v1) · 观页主题广场</title>"));
  assert.equal((shareHtml.match(/<!doctype html>/gi) ?? []).length, 1);

  // 3. I14: SMTP socket timeout & 64-line / 32-KB response caps
  let hungSocketClosed = false;
  setMockSocketConnect(() => ({
    readable: new ReadableStream<Uint8Array>({
      start() {
        // intentionally never emits greeting -> simulates hung SMTP server
      },
    }),
    writable: new WritableStream<Uint8Array>(),
    async close() {
      hungSocketClosed = true;
    },
  }));
  try {
    const raceOutcome = await Promise.race([
      sendSmtpEmail({
        host: "smtp.example.com",
        port: 465,
        user: "bot@example.com",
        pass: "secret",
        fromName: "Guanye",
        to: "u@example.com",
        subject: "OTP",
        html: "<p>123456</p>",
        timeoutMs: 40,
      }).then(
        () => "resolved",
        () => "rejected"
      ),
      new Promise<string>((resolve) => setTimeout(() => resolve("watchdog_hung"), 250)),
    ]);
    assert.equal(raceOutcome, "rejected", "Expected sendSmtpEmail to reject on socket hang timeout");
    assert.equal(hungSocketClosed, true);

    // >64 lines multiline SMTP response is rejected
    setMockSocketConnect(() => ({
      readable: new ReadableStream<Uint8Array>({
        start(controller) {
          const lines = Array.from({ length: 70 }, (_, i) => `220-line ${i}\r\n`).join("") + "220 final\r\n";
          controller.enqueue(new TextEncoder().encode(lines));
          controller.close();
        },
      }),
      writable: new WritableStream<Uint8Array>(),
      async close() {},
    }));
    await assert.rejects(() =>
      sendSmtpEmail({
        host: "smtp.example.com",
        port: 465,
        user: "bot@example.com",
        pass: "secret",
        fromName: "Guanye",
        to: "u@example.com",
        subject: "OTP",
        html: "<p>123456</p>",
      })
    );
    // >32 KB single-line SMTP response is rejected
    setMockSocketConnect(() => ({
      readable: new ReadableStream<Uint8Array>({
        start(controller) {
          controller.enqueue(new TextEncoder().encode("220 " + "A".repeat(33 * 1024) + "\r\n"));
          controller.close();
        },
      }),
      writable: new WritableStream<Uint8Array>(),
      async close() {},
    }));
    await assert.rejects(() =>
      sendSmtpEmail({
        host: "smtp.example.com",
        port: 465,
        user: "bot@example.com",
        pass: "secret",
        fromName: "Guanye",
        to: "u@example.com",
        subject: "OTP",
        html: "<p>123456</p>",
      })
    );
  } finally {
    setMockSocketConnect(null);
  }

  // 4. I15: timingSafeEqualStrings + CSRF Sec-Fetch-Site: cross-site rejected even without Origin; malformed PUBLIC_BASE_URL guarded
  assert.equal(await timingSafeEqualStrings("GUANYE-2026", "GUANYE-2026"), true);
  assert.equal(await timingSafeEqualStrings("GUANYE-2026", "GUANYE-2027"), false);
  assert.equal(await timingSafeEqualStrings("short", "a-much-longer-secret-token"), false);

  const secFetchRes = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/auth/logout", {
      method: "POST",
      headers: { "Sec-Fetch-Site": "cross-site" },
    }),
    env
  );
  assert.equal(secFetchRes.status, 403);

  const badBaseEnv = createMockEnv({ PUBLIC_BASE_URL: ":::not_a_valid_url:::" });
  const sameOriginLogout = await app.fetch(
    new Request("https://themes.huaiju.xyz/api/v1/auth/logout", {
      method: "POST",
      headers: { Origin: "https://themes.huaiju.xyz", "Sec-Fetch-Site": "same-origin" },
    }),
    badBaseEnv.env
  );
  assert.equal(sameOriginLogout.status, 200);

  // 5. I15: app.onError returns structured 500 JSON
  const errEnv = createMockEnv();
  errEnv.env.DB.prepare = (() => {
    throw new Error("D1 simulated crash");
  }) as unknown as typeof errEnv.env.DB.prepare;
  const errRes = await app.fetch(new Request("https://themes.huaiju.xyz/api/v1/themes"), errEnv.env);
  assert.equal(errRes.status, 500);
  const errBody = (await errRes.json()) as { error?: string };
  assert.ok(typeof errBody.error === "string" && errBody.error.length > 0);

  // 6. I15: GitHub OAuth callback ignores unverified profile.email and promotes existing admin user
  const ghEnv = createMockEnv({
    GITHUB_CLIENT_ID: "gh_cid",
    GITHUB_CLIENT_SECRET: "gh_sec",
    ADMIN_EMAILS: "verified-admin@example.com,spoofed-admin@example.com",
  });
  const ghUsers: Array<Record<string, unknown>> = [
    {
      id: "existing_u1",
      email: "verified-admin@example.com",
      github_id: null,
      display_name: "Owner",
      avatar_url: null,
      role: "user",
      is_banned: 0,
      created_at: "2026-12-25T00:00:00Z",
    },
  ];
  ghEnv.env.DB.prepare = ((sql: string) => {
    let args: unknown[] = [];
    const stmt = {
      bind(...values: unknown[]) {
        args = values;
        return stmt;
      },
      async first() {
        if (sql.includes("FROM users WHERE github_id = ?")) {
          return ghUsers.find((u) => u.github_id === String(args[0])) ?? null;
        }
        if (sql.includes("FROM users WHERE email = ?")) {
          return ghUsers.find((u) => u.email === String(args[0])) ?? null;
        }
        if (sql.includes("FROM users WHERE id = ?")) {
          return ghUsers.find((u) => u.id === String(args[0])) ?? null;
        }
        return null;
      },
      async run() {
        if (sql.includes("UPDATE users SET github_id = ?")) {
          const u = ghUsers.find((x) => x.id === String(args[2]));
          if (u) u.github_id = String(args[0]);
        } else if (sql.includes("UPDATE users SET role = 'admin' WHERE id = ?")) {
          const u = ghUsers.find((x) => x.id === String(args[0]));
          if (u) u.role = "admin";
        } else if (sql.includes("INSERT INTO users")) {
          ghUsers.push({
            id: args[0],
            email: args[1],
            github_id: args[2],
            display_name: args[3],
            avatar_url: args[4],
            role: args[5],
            is_banned: 0,
            created_at: args[6],
          });
        }
        return { meta: { changes: 1 } };
      },
      async all() {
        return { results: [] };
      },
    };
    return stmt;
  }) as unknown as typeof ghEnv.env.DB.prepare;

  const origFetch = globalThis.fetch;
  globalThis.fetch = (async (input: RequestInfo | URL) => {
    const u = String(input);
    if (u.includes("github.com/login/oauth/access_token")) {
      return new Response(JSON.stringify({ access_token: "gho_test" }), { status: 200 });
    }
    if (u === "https://api.github.com/user") {
      // Attacker sets unverified public profile.email to spoofed-admin@example.com
      return new Response(
        JSON.stringify({ id: 9999, login: "ownergh", name: "Owner", email: "spoofed-admin@example.com" }),
        { status: 200 }
      );
    }
    if (u === "https://api.github.com/user/emails") {
      return new Response(
        JSON.stringify([
          { email: "spoofed-admin@example.com", primary: false, verified: false },
          { email: "verified-admin@example.com", primary: true, verified: true },
        ]),
        { status: 200 }
      );
    }
    return new Response("not mocked", { status: 500 });
  }) as typeof fetch;

  try {
    const cbRes = await app.fetch(
      new Request("https://themes.huaiju.xyz/api/v1/auth/github/callback?code=ok_code&state=state1234", {
        headers: { Cookie: "guanye_gh_state=state1234" },
      }),
      ghEnv.env
    );
    assert.equal(cbRes.status, 302);
    assert.equal(ghUsers.length, 1);
    assert.equal(ghUsers[0]?.github_id, "9999");
    assert.equal(ghUsers[0]?.role, "admin", "Expected existing user matching ADMIN_EMAILS via verified email to be promoted");
  } finally {
    globalThis.fetch = origFetch;
  }
});

function buildDeflateZip(name: string, uncompressed: Uint8Array, opts?: { corruptLocalOffset?: number; corruptCompSize?: number }): Uint8Array {
  const enc = new TextEncoder();
  const nameBytes = enc.encode(name);
  const compressed = new Uint8Array(deflateRawSync(uncompressed));

  const local = new Uint8Array(30 + nameBytes.byteLength + compressed.byteLength);
  const lv = new DataView(local.buffer);
  lv.setUint32(0, 0x04034b50, true);
  lv.setUint16(4, 20, true);
  lv.setUint16(8, 8, true); // method 8 = deflate
  lv.setUint32(18, compressed.byteLength, true);
  lv.setUint32(22, uncompressed.byteLength, true);
  lv.setUint16(26, nameBytes.byteLength, true);
  local.set(nameBytes, 30);
  local.set(compressed, 30 + nameBytes.byteLength);

  const cd = new Uint8Array(46 + nameBytes.byteLength);
  const cv = new DataView(cd.buffer);
  cv.setUint32(0, 0x02014b50, true);
  cv.setUint16(4, 20, true);
  cv.setUint16(6, 20, true);
  cv.setUint16(10, 8, true);
  cv.setUint32(20, opts?.corruptCompSize ?? compressed.byteLength, true);
  cv.setUint32(24, uncompressed.byteLength, true);
  cv.setUint16(28, nameBytes.byteLength, true);
  cv.setUint32(42, opts?.corruptLocalOffset ?? 0, true);
  cd.set(nameBytes, 46);

  const eocd = new Uint8Array(22);
  const ev = new DataView(eocd.buffer);
  ev.setUint32(0, 0x06054b50, true);
  ev.setUint16(8, 1, true);
  ev.setUint16(10, 1, true);
  ev.setUint32(12, cd.byteLength, true);
  ev.setUint32(16, local.byteLength, true);

  const out = new Uint8Array(local.byteLength + cd.byteLength + eocd.byteLength);
  out.set(local, 0);
  out.set(cd, local.byteLength);
  out.set(eocd, local.byteLength + cd.byteLength);
  return out;
}

test("I12: src/qtheme.ts checks file.size before arrayBuffer(), enforces ZIP/deflate bounds, and parses Schema v5 tokens", async () => {
  // 1. file.size check BEFORE file.arrayBuffer()
  const fakeOversizedFile = {
    name: "giant.qtheme",
    size: 26 * 1024 * 1024,
    async arrayBuffer(): Promise<ArrayBuffer> {
      throw new Error("ARRAY_BUFFER_CALLED_BEFORE_SIZE_CHECK");
    },
  } as unknown as File;
  await assert.rejects(
    () => parseResourceFile(fakeOversizedFile, "theme"),
    (err: Error) => !err.message.includes("ARRAY_BUFFER_CALLED_BEFORE_SIZE_CHECK") && err.message.includes("25 MB")
  );

  // 2. Malformed localHeaderOffset & deflate bomb > 2 MB
  const corruptOffsetZip = buildDeflateZip("theme.json", new TextEncoder().encode('{"name":"Bad"}'), {
    corruptLocalOffset: 999_999,
  });
  await assert.rejects(() => parseResourceFile(new File([corruptOffsetZip], "corrupt.qtheme"), "theme"));

  const hugeThemeJson = new Uint8Array(2 * 1024 * 1024 + 4096).fill(0x20);
  const deflateBombZip = buildDeflateZip("theme.json", hugeThemeJson);
  await assert.rejects(
    () => parseResourceFile(new File([deflateBombZip], "bomb.qtheme"), "theme"),
    /2 MB|上限|损坏/
  );

  // 3. Schema v5 theme.json fields + surfaceTokens + tabWallpaperOverrides
  const v5Manifest = {
    version: 5,
    name: "寒梅映雪",
    tagline: "宣纸红梅 · Schema v5",
    baseSkin: "pureGlass",
    chrome: {
      accentHex: "#C0392B",
      darkAccentHex: "#E74C3C",
      canvasTintHex: "#FAF6EE",
      darkCanvasTintHex: "#121417",
      cardSurfaceHex: "#FFFFFF",
      darkCardSurfaceHex: "#1C1F24",
      inkPrimaryHex: "#221E1A",
      darkInkPrimaryHex: "#F1EFEA",
      tabWallpaperOverrides: {
        bookshelf: { lightImageFilename: "shelf_bg.webp" },
      },
    },
    surfaceTokens: {
      canvasTint: { light: "#FDF9F0", dark: "#101216" },
    },
    readerPaper: {
      lightBackgroundHex: "#F5EFE2",
      darkBackgroundHex: "#181A1F",
      lightTextHex: "#2B2620",
      darkTextHex: "#E6E2D8",
    },
  };
  const v5Zip = buildDeflateZip("theme.json", new TextEncoder().encode(JSON.stringify(v5Manifest)));
  const parsed = await parseResourceFile(new File([v5Zip], "hanmei.qtheme"), "theme");
  assert.equal(parsed.name, "寒梅映雪");
  assert.equal(parsed.accentHex, "#C0392B");
  assert.equal(parsed.canvasLightHex, "#FDF9F0");
  assert.equal(parsed.canvasDarkHex, "#101216");
  assert.equal(parsed.previewManifest?.lightPaper, "#F5EFE2");
  assert.equal(parsed.previewManifest?.darkPaper, "#181A1F");
  assert.equal(parsed.previewManifest?.lightInk, "#2B2620");
  assert.equal(parsed.previewManifest?.darkInk, "#E6E2D8");
  assert.equal(parsed.previewManifest?.darkAccent, "#E74C3C");
  assert.equal(parsed.previewManifest?.hasWallpaper, true);

  const corruptCompSizeZip = buildDeflateZip("theme.json", new TextEncoder().encode('{"name":"Bad"}'), {
    corruptCompSize: 999_999,
  });
  await assert.rejects(() => extractThemeJsonFromZip(corruptCompSizeZip));

  const directObj = parseThemeObject(
    {
      name: "宣纸墨韵",
      chrome: {
        canvasTintHex: "#F8F4EC",
        darkCanvasTintHex: "#15171C",
        inkPrimaryHex: "#201C18",
        darkInkPrimaryHex: "#EFECE6",
      },
      readerPaper: {
        lightImageFilename: "xuan_paper.webp",
      },
    },
    { name: "xuan.qtheme", size: 4096 },
    "qtheme"
  );
  assert.equal(directObj.canvasLightHex, "#F8F4EC");
  assert.equal(directObj.canvasDarkHex, "#15171C");
  assert.equal(directObj.previewManifest?.lightInk, "#201C18");
  assert.equal(directObj.previewManifest?.darkInk, "#EFECE6");
  assert.equal(directObj.previewManifest?.hasWallpaper, true);
});

