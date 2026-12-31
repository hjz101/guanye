import { Hono } from "hono";
import { getCookie, setCookie, deleteCookie } from "hono/cookie";
import { cors } from "hono/cors";
import {
  CATALOG_R2_KEY,
  rebuildAndPublishCatalog,
  resolvePublicBaseUrl,
  rowToCatalogEntry,
  sanitizePreviewManifest,
} from "./catalog";
import { sendSmtpEmail } from "./smtp";
import { blobStorage } from "./storage";
import { registerCloudAndBooklistRoutes } from "./cloudAndBooklists";
import {
  DAILY_UPLOAD_LIMIT,
  MAX_PREVIEW_BYTES,
  MAX_PREVIEW_COUNT,
  MAX_QTHEME_BYTES,
  MAX_RESOURCE_TEXT_BYTES,
  OTP_IP_MAX_REQUESTS,
  OTP_IP_WINDOW_MS,
  SESSION_COOKIE_NAME,
  SESSION_TTL_SECONDS,
  constantTimeEqualHex,
  detectImageContentType,
  isAdminEmail,
  isInviteOnlyEnabled,
  isLocalDevRequest,
  parseMultipartFormWithLimit,
  randomSixDigitOtp,
  randomTokenHex,
  sanitizeHexColor,
  sanitizeResourceKind,
  sanitizeTags,
  scheduleBackground,
  sha256Hex,
  slugifyThemeId,
  timingSafeEqualStrings,
  validateResourcePayload,
  verifyInviteCode,
  verifyTurnstileIfConfigured,
} from "./security";
import type { Env, ThemeCommentRow, ThemeRevisionRow, ThemeRow, UserRow } from "./types";

type Variables = {
  user: UserRow | null;
};

const app = new Hono<{ Bindings: Env; Variables: Variables }>();

app.onError((err, c) => {
  const message = err instanceof Error ? err.message : String(err);
  console.error(
    JSON.stringify({
      event: "unhandled_error",
      method: c.req.method,
      path: c.req.path,
      message,
    })
  );
  return c.json({ error: "服务器内部错误，请稍后重试" }, 500);
});

// Public read-only endpoints consumed by the iOS app without cookies
app.use("/catalog.json", cors({ origin: "*", allowMethods: ["GET", "OPTIONS"] }));
app.use("/files/*", cors({ origin: "*", allowMethods: ["GET", "HEAD", "OPTIONS"] }));
app.use("/api/v1/themes/:id", cors({ origin: "*", allowMethods: ["GET", "OPTIONS"] }));
app.use("/api/v1/themes/:id/download", cors({ origin: "*", allowMethods: ["GET", "HEAD", "OPTIONS"] }));
app.use("/api/v1/themes/:id/comments", cors({ origin: "*", allowMethods: ["GET", "OPTIONS"] }));
app.use("/api/v1/authors/:id", cors({ origin: "*", allowMethods: ["GET", "OPTIONS"] }));

// Reject cross-origin mutating API calls (defense-in-depth CSRF guard alongside SameSite=Lax)
app.use("/api/*", async (c, next) => {
  const method = c.req.method.toUpperCase();
  if (method !== "GET" && method !== "HEAD" && method !== "OPTIONS") {
    const secFetchSite = c.req.header("Sec-Fetch-Site")?.trim().toLowerCase();
    if (secFetchSite && secFetchSite !== "same-origin" && secFetchSite !== "none") {
      return c.json({ error: "不允许跨站提交请求" }, 403);
    }
    const origin = c.req.header("Origin");
    if (origin) {
      const requestOrigin = new URL(c.req.url).origin;
      let publicOrigin: string | null = null;
      try {
        publicOrigin = new URL(resolvePublicBaseUrl(c.req.url, c.env)).origin;
      } catch {
        publicOrigin = null;
      }
      if (origin !== requestOrigin && (!publicOrigin || origin !== publicOrigin)) {
        return c.json({ error: "不允许跨站提交请求" }, 403);
      }
    }
  }
  await next();
});

// Session loader middleware for API routes
app.use("/api/*", async (c, next) => {
  const token = getCookie(c, SESSION_COOKIE_NAME);
  if (token) {
    const tokenHash = await sha256Hex(token);
    const now = new Date().toISOString();
    const user = await c.env.DB.prepare(
      `SELECT u.* FROM sessions s
       JOIN users u ON u.id = s.user_id
       WHERE s.token_hash = ? AND s.expires_at > ?`
    )
      .bind(tokenHash, now)
      .first<UserRow>();
    c.set("user", user ?? null);
  } else {
    c.set("user", null);
  }
  await next();
});

async function createSessionForUser(c: { env: Env; req: { url: string } }, userId: string): Promise<string> {
  const rawToken = randomTokenHex(32);
  const tokenHash = await sha256Hex(rawToken);
  const now = new Date();
  const expiresAt = new Date(now.getTime() + SESSION_TTL_SECONDS * 1000).toISOString();
  await c.env.DB.prepare(`INSERT INTO sessions (token_hash, user_id, expires_at, created_at) VALUES (?, ?, ?, ?)`)
    .bind(tokenHash, userId, expiresAt, now.toISOString())
    .run();
  return rawToken;
}

function setSessionCookie(c: Parameters<typeof setCookie>[0], rawToken: string, reqUrl: string): void {
  const isHttps = reqUrl.startsWith("https://");
  setCookie(c, SESSION_COOKIE_NAME, rawToken, {
    httpOnly: true,
    secure: isHttps,
    sameSite: "Lax",
    path: "/",
    maxAge: SESSION_TTL_SECONDS,
  });
}

function requireAuth(user: UserRow | null): { ok: true; user: UserRow } | { ok: false; status: 401 | 403; message: string } {
  if (!user) return { ok: false, status: 401, message: "请先登录账号后再操作" };
  if (user.is_banned) return { ok: false, status: 403, message: "当前账号已被限制发布，请联系管理员" };
  return { ok: true, user };
}

// MARK: - Public Config & Static Catalog / Files

app.get("/api/v1/config", (c) => {
  const deliveryMode =
    c.env.SMTP_USER && c.env.SMTP_PASS
      ? "smtp"
      : c.env.RESEND_API_KEY
        ? "resend"
        : isLocalDevRequest(c.req.url)
          ? "dev"
          : "unconfigured";
  return c.json({
    appName: c.env.APP_NAME || "观页主题广场",
    baseUrl: resolvePublicBaseUrl(c.req.url, c.env),
    githubOAuthEnabled: Boolean(c.env.GITHUB_CLIENT_ID && c.env.GITHUB_CLIENT_SECRET),
    turnstileSiteKey: c.env.TURNSTILE_SITE_KEY || null,
    emailDeliveryMode: deliveryMode,
    inviteOnly: isInviteOnlyEnabled(c.env),
  });
});

app.get("/catalog.json", async (c) => {
  const cached = await blobStorage.get(c.env, CATALOG_R2_KEY);
  if (cached) {
    return new Response(cached.body, {
      headers: {
        "Content-Type": "application/json; charset=utf-8",
        "Cache-Control": "public, max-age=30, stale-while-revalidate=120",
        "Access-Control-Allow-Origin": "*",
      },
    });
  }
  const rebuilt = await rebuildAndPublishCatalog(c.env, c.req.url);
  return c.json(rebuilt, 200, {
    "Cache-Control": "public, max-age=30, stale-while-revalidate=120",
  });
});

app.get("/files/*", async (c) => {
  const key = c.req.path.replace(/^\/files\//, "");
  if (!key || !key.startsWith("previews/") || key.includes("..") || key.includes("\\")) {
    return c.json({ error: "Invalid file path" }, 400);
  }
  const obj = await blobStorage.get(c.env, key);
  if (!obj) {
    return c.json({ error: "File not found" }, 404);
  }
  const headers = new Headers();
  headers.set("Content-Type", obj.contentType || "image/webp");
  headers.set("X-Content-Type-Options", "nosniff");
  headers.set("Content-Security-Policy", "default-src 'none'; sandbox");
  headers.set("Cache-Control", "public, max-age=31536000, immutable");
  headers.set("Access-Control-Allow-Origin", "*");
  if (obj.etag) headers.set("ETag", obj.etag);
  return new Response(obj.body, { headers });
});

// MARK: - Authentication (Email OTP + GitHub OAuth)

app.get("/api/v1/auth/me", (c) => {
  const user = c.get("user");
  if (!user) return c.json({ user: null });
  return c.json({
    user: {
      id: user.id,
      email: user.email,
      displayName: user.display_name,
      avatarUrl: user.avatar_url,
      role: user.role,
      isBanned: Boolean(user.is_banned),
    },
  });
});

app.post("/api/v1/auth/logout", async (c) => {
  const token = getCookie(c, SESSION_COOKIE_NAME);
  if (token) {
    const hash = await sha256Hex(token);
    await c.env.DB.prepare(`DELETE FROM sessions WHERE token_hash = ?`).bind(hash).run();
  }
  deleteCookie(c, SESSION_COOKIE_NAME, { path: "/" });
  return c.json({ ok: true });
});

app.post("/api/v1/auth/email/send-otp", async (c) => {
  const body: { email?: string; turnstileToken?: string; inviteCode?: string } = await c.req
    .json<{ email?: string; turnstileToken?: string; inviteCode?: string }>()
    .catch(() => ({}));
  const email = (body.email ?? "").trim().toLowerCase();
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
    return c.json({ error: "请输入有效的邮箱地址" }, 400);
  }

  const remoteIp = c.req.header("CF-Connecting-IP") ?? null;
  const turnstileOk = await verifyTurnstileIfConfigured(body.turnstileToken, remoteIp, c.env);
  if (!turnstileOk) {
    return c.json({ error: "人机验证未通过，请重试" }, 400);
  }

  // Throttle: max 5 OTP/invite attempts per 10 minutes per client IP across all target emails
  const ipHash = await sha256Hex(remoteIp ?? "unknown");
  const ipCutoff = new Date(Date.now() - OTP_IP_WINDOW_MS).toISOString();
  const ipQuota = await c.env.DB.prepare(
    `SELECT COUNT(*) AS cnt FROM auth_otps WHERE ip_hash = ? AND created_at > ?`
  )
    .bind(ipHash, ipCutoff)
    .first<{ cnt: number }>();
  if ((ipQuota?.cnt ?? 0) >= OTP_IP_MAX_REQUESTS) {
    return c.json({ error: "当前网络请求验证码过于频繁，请 10 分钟后再试" }, 429);
  }

  if (isInviteOnlyEnabled(c.env) && !isAdminEmail(email, c.env)) {
    const existingUser = await c.env.DB.prepare(`SELECT id FROM users WHERE email = ?`)
      .bind(email)
      .first<{ id: string }>();
    if (!existingUser && !(await verifyInviteCode(body.inviteCode, c.env))) {
      const nowIso = new Date().toISOString();
      await c.env.DB.prepare(
        `INSERT INTO auth_otps (id, email, code_hash, ip_hash, expires_at, consumed, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)`
      )
        .bind(crypto.randomUUID(), email, "invite_rejected", ipHash, nowIso, 1, nowIso)
        .run();
      return c.json({ error: "本站当前为邀请制，新账号请输入有效邀请码" }, 403);
    }
  }

  const hasMailProvider = Boolean((c.env.SMTP_USER && c.env.SMTP_PASS) || c.env.RESEND_API_KEY);
  const allowLocalDevFallback = !hasMailProvider && isLocalDevRequest(c.req.url);
  if (!hasMailProvider && !allowLocalDevFallback) {
    return c.json({ error: "邮件发信服务尚未配置，请联系管理员" }, 503);
  }

  // Throttle: max 1 OTP per 45 seconds per email
  const recentCutoff = new Date(Date.now() - 45_000).toISOString();
  const recent = await c.env.DB.prepare(
    `SELECT id FROM auth_otps WHERE email = ? AND created_at > ? AND code_hash != 'invite_rejected' LIMIT 1`
  )
    .bind(email, recentCutoff)
    .first();
  if (recent) {
    return c.json({ error: "验证码发送过于频繁，请 45 秒后再试" }, 429);
  }

  const code = randomSixDigitOtp();
  const codeHash = await sha256Hex(`${email}:${code}`);
  const now = new Date();
  const expiresAt = new Date(now.getTime() + 10 * 60_000).toISOString();

  await c.env.DB.prepare(
    `INSERT INTO auth_otps (id, email, code_hash, expires_at, created_at, ip_hash) VALUES (?, ?, ?, ?, ?, ?)`
  )
    .bind(crypto.randomUUID(), email, codeHash, expiresAt, now.toISOString(), ipHash)
    .run();

  const emailSubject = `【观页主题广场】登录验证码：${code}`;
  const emailHtml = `<div style="font-family:-apple-system,sans-serif;padding:24px;color:#1d1d1f">
          <h2 style="margin:0 0 12px">观页主题广场 · 登录验证码</h2>
          <p style="font-size:28px;font-weight:700;letter-spacing:6px;margin:16px 0;color:#b43e32">${code}</p>
          <p style="color:#6e6e73;font-size:13px">验证码 10 分钟内有效。如非本人操作请忽略本邮件。</p>
        </div>`;

  if (c.env.SMTP_USER && c.env.SMTP_PASS) {
    try {
      await sendSmtpEmail({
        host: c.env.SMTP_HOST || "smtp.qq.com",
        port: Number(c.env.SMTP_PORT || 465) || 465,
        user: c.env.SMTP_USER,
        pass: c.env.SMTP_PASS,
        fromName: c.env.SMTP_FROM_NAME || c.env.APP_NAME || "观页主题广场",
        to: email,
        subject: emailSubject,
        html: emailHtml,
      });
      return c.json({ ok: true, message: "验证码已发送到邮箱，10 分钟内有效" });
    } catch (err) {
      const errMsg = err instanceof Error ? err.message : String(err);
      console.error(JSON.stringify({ event: "smtp_failed", errMsg }));
      return c.json({ error: "邮件发送失败，请检查 SMTP 配置或稍后重试" }, 502);
    }
  }

  if (c.env.RESEND_API_KEY) {
    const res = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${c.env.RESEND_API_KEY}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        from: c.env.RESEND_FROM_EMAIL || "Guanye Theme Hub <noreply@guanye.app>",
        to: [email],
        subject: emailSubject,
        html: emailHtml,
      }),
    });
    if (!res.ok) {
      const errText = await res.text().catch(() => "");
      console.error(JSON.stringify({ event: "resend_failed", status: res.status, errText }));
      return c.json({ error: "邮件发送失败，请稍后重试" }, 502);
    }
    return c.json({ ok: true, message: "验证码已发送到邮箱，10 分钟内有效" });
  }

  // Localhost-only dev fallback when neither SMTP_PASS nor RESEND_API_KEY is configured
  console.log(JSON.stringify({ event: "dev_otp_issued", email, code }));
  return c.json({
    ok: true,
    message: "本地开发模式：未配置发信密钥，验证码已返回供本机测试",
    devCode: code,
  });
});

app.post("/api/v1/auth/email/verify", async (c) => {
  const body: { email?: string; code?: string; displayName?: string; inviteCode?: string } = await c.req
    .json<{ email?: string; code?: string; displayName?: string; inviteCode?: string }>()
    .catch(() => ({}));
  const email = (body.email ?? "").trim().toLowerCase();
  const code = (body.code ?? "").trim();
  if (!email || !/^\d{6}$/.test(code)) {
    return c.json({ error: "请输入邮箱和 6 位数字验证码" }, 400);
  }

  const nowIso = new Date().toISOString();
  // Atomically claim one attempt slot in SQLite/D1 so concurrent requests cannot bypass the 5-attempt cap
  const claimed = await c.env.DB.prepare(
    `UPDATE auth_otps
     SET attempts = attempts + 1
     WHERE id = (
       SELECT id FROM auth_otps
       WHERE email = ? AND consumed = 0 AND expires_at > ? AND attempts < 5
       ORDER BY created_at DESC LIMIT 1
     )
     AND consumed = 0 AND attempts < 5
     RETURNING id, code_hash, attempts`
  )
    .bind(email, nowIso)
    .first<{ id: string; code_hash: string; attempts: number }>();

  if (!claimed) {
    const latest = await c.env.DB.prepare(
      `SELECT expires_at, attempts, consumed FROM auth_otps WHERE email = ? ORDER BY created_at DESC LIMIT 1`
    )
      .bind(email)
      .first<{ expires_at: string; attempts: number; consumed: number }>();
    if (latest && latest.consumed === 0 && latest.expires_at > nowIso && latest.attempts >= 5) {
      return c.json({ error: "验证码错误次数过多，请重新获取" }, 429);
    }
    return c.json({ error: "验证码已过期或不存在，请重新获取" }, 400);
  }

  const expectedHash = await sha256Hex(`${email}:${code}`);
  if (!constantTimeEqualHex(claimed.code_hash, expectedHash)) {
    return c.json({ error: "验证码不正确" }, 400);
  }

  const consumeRes = await c.env.DB.prepare(`UPDATE auth_otps SET consumed = 1 WHERE id = ? AND consumed = 0`)
    .bind(claimed.id)
    .run();
  if ((consumeRes.meta?.changes ?? 0) !== 1) {
    return c.json({ error: "验证码已被使用，请重新获取" }, 400);
  }

  let user = await c.env.DB.prepare(`SELECT * FROM users WHERE email = ?`).bind(email).first<UserRow>();
  const role: "user" | "admin" = isAdminEmail(email, c.env) ? "admin" : "user";

  if (!user) {
    if (isInviteOnlyEnabled(c.env) && role !== "admin" && !(await verifyInviteCode(body.inviteCode, c.env))) {
      return c.json({ error: "本站当前为邀请制，新账号请输入有效邀请码" }, 403);
    }
    const userId = crypto.randomUUID();
    const defaultName = (body.displayName ?? "").trim().slice(0, 24) || email.split("@")[0].slice(0, 20);
    await c.env.DB.prepare(
      `INSERT INTO users (id, email, display_name, role, created_at) VALUES (?, ?, ?, ?, ?)`
    )
      .bind(userId, email, defaultName, role, nowIso)
      .run();
    user = await c.env.DB.prepare(`SELECT * FROM users WHERE id = ?`).bind(userId).first<UserRow>();
  } else if (role === "admin" && user.role !== "admin") {
    await c.env.DB.prepare(`UPDATE users SET role = 'admin' WHERE id = ?`).bind(user.id).run();
    user.role = "admin";
  }

  if (!user) return c.json({ error: "账号创建失败" }, 500);
  if (user.is_banned) return c.json({ error: "该账号已被封禁" }, 403);

  const rawToken = await createSessionForUser(c, user.id);
  setSessionCookie(c, rawToken, c.req.url);
  return c.json({
    ok: true,
    user: {
      id: user.id,
      email: user.email,
      displayName: user.display_name,
      avatarUrl: user.avatar_url,
      role: user.role,
    },
  });
});

app.get("/api/v1/auth/github", async (c) => {
  const clientId = c.env.GITHUB_CLIENT_ID;
  if (!clientId || !c.env.GITHUB_CLIENT_SECRET) {
    return c.json({ error: "未启用 GitHub 登录" }, 501);
  }
  const state = randomTokenHex(16);
  const baseUrl = resolvePublicBaseUrl(c.req.url, c.env);
  setCookie(c, "guanye_gh_state", state, {
    httpOnly: true,
    secure: c.req.url.startsWith("https://"),
    sameSite: "Lax",
    path: "/",
    maxAge: 600,
  });
  if (isInviteOnlyEnabled(c.env) && (await verifyInviteCode(c.req.query("inviteCode"), c.env))) {
    const inviteSig = await sha256Hex(`gh-invite:${state}:${c.env.INVITE_CODE!.trim()}`);
    setCookie(c, "guanye_gh_invite", inviteSig, {
      httpOnly: true,
      secure: c.req.url.startsWith("https://"),
      sameSite: "Lax",
      path: "/",
      maxAge: 600,
    });
  } else {
    deleteCookie(c, "guanye_gh_invite", { path: "/" });
  }
  const redirectUri = `${baseUrl}/api/v1/auth/github/callback`;
  const url = new URL("https://github.com/login/oauth/authorize");
  url.searchParams.set("client_id", clientId);
  url.searchParams.set("redirect_uri", redirectUri);
  url.searchParams.set("scope", "read:user user:email");
  url.searchParams.set("state", state);
  return c.redirect(url.toString());
});

app.get("/api/v1/auth/github/callback", async (c) => {
  const code = c.req.query("code");
  const state = c.req.query("state");
  const savedState = getCookie(c, "guanye_gh_state");
  const savedInviteSig = getCookie(c, "guanye_gh_invite");
  deleteCookie(c, "guanye_gh_state", { path: "/" });
  deleteCookie(c, "guanye_gh_invite", { path: "/" });

  if (!code || !state || !savedState || !(await timingSafeEqualStrings(state, savedState))) {
    return c.redirect("/?authError=invalid_state");
  }
  if (!c.env.GITHUB_CLIENT_ID || !c.env.GITHUB_CLIENT_SECRET) {
    return c.redirect("/?authError=github_disabled");
  }

  const tokenRes = await fetch("https://github.com/login/oauth/access_token", {
    method: "POST",
    headers: { Accept: "application/json", "Content-Type": "application/json" },
    body: JSON.stringify({
      client_id: c.env.GITHUB_CLIENT_ID,
      client_secret: c.env.GITHUB_CLIENT_SECRET,
      code,
    }),
  });
  const tokenJson = (await tokenRes.json().catch(() => ({}))) as { access_token?: string };
  if (!tokenJson.access_token) {
    return c.redirect("/?authError=token_exchange_failed");
  }

  const ghHeaders = {
    Authorization: `Bearer ${tokenJson.access_token}`,
    Accept: "application/vnd.github+json",
    "User-Agent": "GuanyeThemeHub/1.0",
  };
  const profileRes = await fetch("https://api.github.com/user", { headers: ghHeaders });
  if (!profileRes.ok) return c.redirect("/?authError=profile_failed");
  const profile = (await profileRes.json()) as {
    id: number;
    login: string;
    name?: string | null;
    email?: string | null;
    avatar_url?: string | null;
  };

  let email: string | null = null;
  const emailsRes = await fetch("https://api.github.com/user/emails", { headers: ghHeaders });
  if (emailsRes.ok) {
    const emails = (await emailsRes.json().catch(() => [])) as Array<{
      email?: string;
      primary?: boolean;
      verified?: boolean;
    }>;
    if (Array.isArray(emails)) {
      const verifiedEmails = emails.filter(
        (e): e is { email: string; primary?: boolean; verified: true } =>
          Boolean(e && e.verified === true && typeof e.email === "string" && e.email.trim())
      );
      const chosen = verifiedEmails.find((e) => e.primary) ?? verifiedEmails[0];
      email = chosen ? chosen.email.trim().toLowerCase() : null;
    }
  }

  const githubId = String(profile.id);
  const displayName = (profile.name || profile.login || "创作者").slice(0, 24);
  const role: "user" | "admin" = isAdminEmail(email, c.env) ? "admin" : "user";
  const nowIso = new Date().toISOString();

  let user = await c.env.DB.prepare(`SELECT * FROM users WHERE github_id = ?`).bind(githubId).first<UserRow>();
  if (!user && email) {
    user = await c.env.DB.prepare(`SELECT * FROM users WHERE email = ?`).bind(email).first<UserRow>();
    if (user) {
      await c.env.DB.prepare(`UPDATE users SET github_id = ?, avatar_url = COALESCE(avatar_url, ?) WHERE id = ?`)
        .bind(githubId, profile.avatar_url ?? null, user.id)
        .run();
    }
  }
  if (!user) {
    if (isInviteOnlyEnabled(c.env) && role !== "admin") {
      const expectedInviteSig = await sha256Hex(`gh-invite:${state}:${c.env.INVITE_CODE!.trim()}`);
      if (!savedInviteSig || !(await timingSafeEqualStrings(savedInviteSig, expectedInviteSig))) {
        return c.redirect("/?authError=invite_required");
      }
    }
    const userId = crypto.randomUUID();
    await c.env.DB.prepare(
      `INSERT INTO users (id, email, github_id, display_name, avatar_url, role, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)`
    )
      .bind(userId, email, githubId, displayName, profile.avatar_url ?? null, role, nowIso)
      .run();
    user = await c.env.DB.prepare(`SELECT * FROM users WHERE id = ?`).bind(userId).first<UserRow>();
  } else if (role === "admin" && user.role !== "admin") {
    await c.env.DB.prepare(`UPDATE users SET role = 'admin' WHERE id = ?`).bind(user.id).run();
    user.role = "admin";
  }

  if (!user || user.is_banned) {
    return c.redirect("/?authError=account_banned");
  }

  const rawToken = await createSessionForUser(c, user.id);
  setSessionCookie(c, rawToken, c.req.url);
  return c.redirect("/");
});

// MARK: - Themes: Browse, Detail, Download, Publish, Update, Delete

app.get("/api/v1/themes", async (c) => {
  const baseUrl = resolvePublicBaseUrl(c.req.url, c.env);
  const mine = c.req.query("mine") === "1";
  const likedOnly = c.req.query("liked") === "1";
  const user = c.get("user");

  let rows: ThemeRow[] = [];
  if (mine) {
    if (!user) return c.json({ error: "请先登录" }, 401);
    const res = await c.env.DB.prepare(
      `SELECT * FROM themes WHERE author_id = ? ORDER BY updated_at DESC`
    )
      .bind(user.id)
      .all<ThemeRow>();
    rows = res.results ?? [];
  } else if (likedOnly) {
    if (!user) return c.json({ error: "请先登录" }, 401);
    const res = await c.env.DB.prepare(
      `SELECT t.* FROM themes t
       JOIN theme_likes l ON l.theme_id = t.id
       WHERE l.user_id = ? AND t.status = 'published'
       ORDER BY l.created_at DESC LIMIT 200`
    )
      .bind(user.id)
      .all<ThemeRow>();
    rows = res.results ?? [];
  } else {
    const res = await c.env.DB.prepare(
      `SELECT * FROM themes WHERE status = 'published' ORDER BY updated_at DESC LIMIT 500`
    ).all<ThemeRow>();
    rows = res.results ?? [];
  }

  let likedIds = new Set<string>();
  if (user && rows.length > 0) {
    const likesRes = await c.env.DB.prepare(`SELECT theme_id FROM theme_likes WHERE user_id = ?`)
      .bind(user.id)
      .all<{ theme_id: string }>();
    likedIds = new Set((likesRes.results ?? []).map((r) => r.theme_id));
  }

  return c.json({
    themes: rows.map((row) => ({
      ...rowToCatalogEntry(row, baseUrl),
      likedByMe: likedIds.has(row.id),
      status: row.status,
      takedownReason: row.takedown_reason,
    })),
  });
});

app.get("/api/v1/themes/:id", async (c) => {
  const id = c.req.param("id");
  const row = await c.env.DB.prepare(`SELECT * FROM themes WHERE id = ?`).bind(id).first<ThemeRow>();
  const user = c.get("user");
  if (!row || (row.status !== "published" && user?.id !== row.author_id && user?.role !== "admin")) {
    return c.json({ error: "主题不存在或已下架" }, 404);
  }
  const revRes = await c.env.DB.prepare(
    `SELECT * FROM theme_revisions WHERE theme_id = ? ORDER BY revision DESC LIMIT 30`
  )
    .bind(id)
    .all<ThemeRevisionRow>();

  let likedByMe = false;
  if (user) {
    const likeRow = await c.env.DB.prepare(`SELECT 1 AS ok FROM theme_likes WHERE theme_id = ? AND user_id = ?`)
      .bind(id, user.id)
      .first();
    likedByMe = Boolean(likeRow);
  }

  const baseUrl = resolvePublicBaseUrl(c.req.url, c.env);
  return c.json({
    theme: {
      ...rowToCatalogEntry(row, baseUrl),
      likedByMe,
    },
    revisions: (revRes.results ?? []).map((rev) => ({
      revision: rev.revision,
      fileSizeBytes: rev.file_size,
      sha256: rev.sha256,
      changelog: rev.changelog,
      createdAt: rev.created_at,
    })),
  });
});

app.get("/api/v1/authors/:id", async (c) => {
  const authorId = c.req.param("id");
  const author = await c.env.DB.prepare(
    `SELECT id, display_name, avatar_url, created_at FROM users WHERE id = ?`
  )
    .bind(authorId)
    .first<{ id: string; display_name: string; avatar_url: string | null; created_at: string }>();
  if (!author) return c.json({ error: "创作者不存在" }, 404);

  const res = await c.env.DB.prepare(
    `SELECT * FROM themes WHERE author_id = ? AND status = 'published' ORDER BY updated_at DESC LIMIT 100`
  )
    .bind(authorId)
    .all<ThemeRow>();
  const rows = res.results ?? [];
  const baseUrl = resolvePublicBaseUrl(c.req.url, c.env);
  const totalDownloads = rows.reduce((sum, r) => sum + Number(r.downloads ?? 0), 0);
  const totalLikes = rows.reduce((sum, r) => sum + Number(r.likes_count ?? 0), 0);

  return c.json({
    author: {
      id: author.id,
      displayName: author.display_name,
      avatarUrl: author.avatar_url,
      joinedAt: author.created_at,
      worksCount: rows.length,
      totalDownloads,
      totalLikes,
    },
    themes: rows.map((row) => rowToCatalogEntry(row, baseUrl)),
  });
});

// MARK: - Social: Likes & Comments

app.post("/api/v1/themes/:id/like", async (c) => {
  const auth = requireAuth(c.get("user"));
  if (!auth.ok) return c.json({ error: auth.message }, auth.status);

  const themeId = c.req.param("id");
  const theme = await c.env.DB.prepare(`SELECT id, status FROM themes WHERE id = ?`)
    .bind(themeId)
    .first<{ id: string; status: string }>();
  if (!theme || theme.status !== "published") {
    return c.json({ error: "主题不存在或已下架" }, 404);
  }

  const existingLike = await c.env.DB.prepare(
    `SELECT 1 AS ok FROM theme_likes WHERE theme_id = ? AND user_id = ?`
  )
    .bind(themeId, auth.user.id)
    .first();

  let liked: boolean;
  if (existingLike) {
    await c.env.DB.prepare(`DELETE FROM theme_likes WHERE theme_id = ? AND user_id = ?`)
      .bind(themeId, auth.user.id)
      .run();
    liked = false;
  } else {
    await c.env.DB.prepare(
      `INSERT OR IGNORE INTO theme_likes (theme_id, user_id, created_at) VALUES (?, ?, ?)`
    )
      .bind(themeId, auth.user.id, new Date().toISOString())
      .run();
    liked = true;
  }

  await c.env.DB.prepare(
    `UPDATE themes SET likes_count = (SELECT COUNT(*) FROM theme_likes WHERE theme_id = ?) WHERE id = ?`
  )
    .bind(themeId, themeId)
    .run();
  const updatedTheme = await c.env.DB.prepare(`SELECT likes_count FROM themes WHERE id = ?`)
    .bind(themeId)
    .first<{ likes_count?: number }>();
  const likesCount = Number(updatedTheme?.likes_count ?? 0);
  scheduleBackground(c, rebuildAndPublishCatalog(c.env, c.req.url), "rebuild_catalog_after_like");

  return c.json({ ok: true, liked, likesCount });
});

app.get("/api/v1/themes/:id/comments", async (c) => {
  const themeId = c.req.param("id");
  const res = await c.env.DB.prepare(
    `SELECT id, theme_id, user_id, author_name, body, created_at
     FROM theme_comments WHERE theme_id = ? ORDER BY created_at DESC LIMIT 50`
  )
    .bind(themeId)
    .all<ThemeCommentRow>();
  return c.json({
    comments: (res.results ?? []).map((row) => ({
      id: row.id,
      themeId: row.theme_id,
      userId: row.user_id,
      authorName: row.author_name,
      body: row.body,
      createdAt: row.created_at,
    })),
  });
});

app.post("/api/v1/themes/:id/comments", async (c) => {
  const auth = requireAuth(c.get("user"));
  if (!auth.ok) return c.json({ error: auth.message }, auth.status);

  const themeId = c.req.param("id");
  const theme = await c.env.DB.prepare(`SELECT id, status FROM themes WHERE id = ?`)
    .bind(themeId)
    .first<{ id: string; status: string }>();
  if (!theme || theme.status !== "published") {
    return c.json({ error: "主题不存在或已下架" }, 404);
  }

  const payload = await c.req.json<{ body?: string }>().catch(() => ({} as { body?: string }));
  const body = (payload.body ?? "").trim().replace(/\s+/g, " ").slice(0, 300);
  if (body.length < 2) {
    return c.json({ error: "评论内容至少需要 2 个字" }, 400);
  }

  const cutoff = new Date(Date.now() - 10_000).toISOString();
  const recent = await c.env.DB.prepare(
    `SELECT id FROM theme_comments WHERE user_id = ? AND created_at > ? LIMIT 1`
  )
    .bind(auth.user.id, cutoff)
    .first();
  if (recent) {
    return c.json({ error: "发言太快了，请 10 秒后再试" }, 429);
  }

  const id = crypto.randomUUID();
  const nowIso = new Date().toISOString();
  await c.env.DB.prepare(
    `INSERT INTO theme_comments (id, theme_id, user_id, author_name, body, created_at) VALUES (?, ?, ?, ?, ?, ?)`
  )
    .bind(id, themeId, auth.user.id, auth.user.display_name, body, nowIso)
    .run();

  return c.json(
    {
      ok: true,
      comment: {
        id,
        themeId,
        userId: auth.user.id,
        authorName: auth.user.display_name,
        body,
        createdAt: nowIso,
      },
    },
    201
  );
});

app.delete("/api/v1/themes/:id/comments/:commentId", async (c) => {
  const auth = requireAuth(c.get("user"));
  if (!auth.ok) return c.json({ error: auth.message }, auth.status);

  const themeId = c.req.param("id");
  const commentId = c.req.param("commentId");
  const existing = await c.env.DB.prepare(
    `SELECT id, user_id FROM theme_comments WHERE id = ? AND theme_id = ?`
  )
    .bind(commentId, themeId)
    .first<{ id: string; user_id: string }>();
  if (!existing) return c.json({ error: "评论不存在" }, 404);
  if (existing.user_id !== auth.user.id && auth.user.role !== "admin") {
    return c.json({ error: "无权删除该评论" }, 403);
  }

  await c.env.DB.prepare(`DELETE FROM theme_comments WHERE id = ?`).bind(commentId).run();
  return c.json({ ok: true });
});

app.get("/api/v1/themes/:id/download", async (c) => {
  const id = c.req.param("id");
  const row = await c.env.DB.prepare(`SELECT * FROM themes WHERE id = ? AND status = 'published'`)
    .bind(id)
    .first<ThemeRow>();
  if (!row) {
    return c.json({ error: "主题不存在或已下架" }, 404);
  }

  const rawRev = c.req.query("rev");
  let targetRev = row.current_revision;
  let targetR2Key = row.current_r2_key;
  let targetSha256 = row.current_sha256;
  let targetSize: number | undefined = row.current_file_size;
  let cacheControl = "no-cache";

  if (rawRev !== undefined) {
    const trimmedRev = rawRev.trim();
    if (!/^[1-9]\d*$/.test(trimmedRev) || !Number.isSafeInteger(Number(trimmedRev))) {
      return c.json({ error: "无效的版本号参数 rev" }, 400);
    }
    const parsedRev = Number(trimmedRev);
    cacheControl = "public, max-age=86400, immutable";
    if (parsedRev !== row.current_revision) {
      const revRow = await c.env.DB.prepare(
        `SELECT r2_key, sha256, file_size FROM theme_revisions WHERE theme_id = ? AND revision = ?`
      )
        .bind(id, parsedRev)
        .first<{ r2_key: string; sha256: string; file_size: number }>();
      if (!revRow) {
        return c.json({ error: "指定历史版本不存在" }, 404);
      }
      targetRev = parsedRev;
      targetR2Key = revRow.r2_key;
      targetSha256 = revRow.sha256;
      targetSize = revRow.file_size;
    }
  }

  const obj = await blobStorage.get(c.env, targetR2Key);
  if (!obj) {
    return c.json({ error: "主题包文件缺失" }, 404);
  }

  if (c.req.method === "GET") {
    scheduleBackground(
      c,
      c.env.DB.prepare(`UPDATE themes SET downloads = downloads + 1 WHERE id = ?`).bind(id).run(),
      "bump_theme_downloads"
    );
  }

  const safeExt = (row.file_ext ?? "").replace(/[^a-z0-9.]/gi, "") || "qtheme";
  const safeFileName = `${row.name.replace(/[^\w\u4e00-\u9fa5-]+/g, "_")}_v${targetRev}.${safeExt}`;
  const headers = new Headers();
  headers.set("Content-Type", "application/octet-stream");
  headers.set("X-Content-Type-Options", "nosniff");
  headers.set("Content-Disposition", `attachment; filename*=UTF-8''${encodeURIComponent(safeFileName)}`);
  headers.set("X-Theme-SHA256", targetSha256);
  headers.set("X-Theme-Revision", String(targetRev));
  headers.set("X-Theme-Kind", sanitizeResourceKind(row.kind));
  headers.set("Cache-Control", cacheControl);
  headers.set("Access-Control-Allow-Origin", "*");
  const resolvedSize = obj.size ?? targetSize;
  if (resolvedSize) headers.set("Content-Length", String(resolvedSize));

  return new Response(obj.body, { headers });
});

async function reserveDailyUploadQuota(
  db: D1Database,
  user: UserRow,
  initialThemeId: string
): Promise<{ ok: true; reservationId: string | null } | { ok: false }> {
  if (user.role === "admin") {
    return { ok: true, reservationId: null };
  }
  const reservationId = crypto.randomUUID();
  const nowIso = new Date().toISOString();
  const since = new Date(Date.now() - 24 * 60 * 60 * 1000).toISOString();
  const res = await db
    .prepare(
      `INSERT INTO upload_events (id, user_id, theme_id, created_at)
       SELECT ?, ?, ?, ?
       WHERE (SELECT COUNT(*) FROM upload_events WHERE user_id = ? AND created_at > ?) < ?`
    )
    .bind(reservationId, user.id, initialThemeId, nowIso, user.id, since, DAILY_UPLOAD_LIMIT)
    .run();
  if ((res.meta?.changes ?? 0) === 0) {
    return { ok: false };
  }
  return { ok: true, reservationId };
}

async function releaseDailyUploadQuota(db: D1Database, reservationId: string | null): Promise<void> {
  if (!reservationId) return;
  await db.prepare(`DELETE FROM upload_events WHERE id = ?`).bind(reservationId).run().catch(() => {});
}

async function uploadPreviewFiles(
  env: Env,
  themeId: string,
  revision: number,
  files: File[]
): Promise<{ ok: true; keys: string[] } | { ok: false; error: string }> {
  const keys: string[] = [];
  const slice = files.slice(0, MAX_PREVIEW_COUNT);
  for (let i = 0; i < slice.length; i++) {
    const file = slice[i];
    if (file.size === 0) continue;
    if (file.size > MAX_PREVIEW_BYTES) {
      return { ok: false, error: `第 ${i + 1} 张预览图超过 2 MB 上限` };
    }
    const buf = new Uint8Array(await file.arrayBuffer());
    const detected = detectImageContentType(buf);
    if (!detected) {
      return { ok: false, error: `第 ${i + 1} 张预览图格式不受支持（仅限 WebP / PNG / JPEG）` };
    }
    const key = `previews/${themeId}/r${revision}_${i + 1}_${randomTokenHex(4)}.${detected.ext}`;
    await blobStorage.put(env, key, buf, {
      contentType: detected.contentType,
      cacheControl: "public, max-age=31536000, immutable",
    });
    keys.push(key);
  }
  return { ok: true, keys };
}

app.post("/api/v1/themes", async (c) => {
  const auth = requireAuth(c.get("user"));
  if (!auth.ok) return c.json({ error: auth.message }, auth.status);

  const formRes = await parseMultipartFormWithLimit(c.req.raw);
  if (!formRes.ok) {
    return c.json({ error: formRes.error }, formRes.status);
  }
  const form = formRes.form;

  const quota = await reserveDailyUploadQuota(c.env.DB, auth.user, "__pending__");
  if (!quota.ok) {
    return c.json({ error: `每个账号 24 小时内最多发布/更新 ${DAILY_UPLOAD_LIMIT} 次主题` }, 429);
  }

  let committed = false;
  try {
    const rawPreviewEntries = form.getAll("previews");
    if (rawPreviewEntries.length > MAX_PREVIEW_COUNT) {
      return c.json({ error: `最多只能上传 ${MAX_PREVIEW_COUNT} 张预览图` }, 400);
    }

    const remoteIp = c.req.header("CF-Connecting-IP") ?? null;
    const turnstileToken = String(form.get("turnstileToken") ?? "");
    if (!(await verifyTurnstileIfConfigured(turnstileToken, remoteIp, c.env))) {
      return c.json({ error: "人机验证未通过" }, 400);
    }

    const kind = sanitizeResourceKind(String(form.get("kind") ?? "theme"));
    const archiveField = form.get("archive");
    if (!(archiveField instanceof File)) {
      return c.json({ error: "请先选择要上传的资源文件" }, 400);
    }

    const maxArchiveBytes = kind === "theme" ? MAX_QTHEME_BYTES : MAX_RESOURCE_TEXT_BYTES;
    if (archiveField.size > maxArchiveBytes) {
      return c.json(
        { error: kind === "theme" ? "主题包超过 25 MB 大小上限" : "该分类资源文件不能超过 5 MB" },
        413
      );
    }

    const archiveBytes = new Uint8Array(await archiveField.arrayBuffer());
    const archiveCheck = validateResourcePayload(archiveBytes, kind, archiveField.name || "");
    if (!archiveCheck.ok) {
      return c.json({ error: archiveCheck.error }, 400);
    }

    const name = String(form.get("name") ?? "").trim().slice(0, 40);
    if (name.length < 1) {
      return c.json({ error: "请填写名称" }, 400);
    }
    const tagline = String(form.get("tagline") ?? "").trim().slice(0, 80);
    const baseSkin = String(form.get("baseSkin") ?? "pureGlass").trim().slice(0, 32) || "pureGlass";
    const accentHex = sanitizeHexColor(String(form.get("accentHex") ?? ""), "#B43E32");
    const canvasLightHex = sanitizeHexColor(String(form.get("canvasLightHex") ?? ""), "#F7F5F0");
    const canvasDarkHex = sanitizeHexColor(String(form.get("canvasDarkHex") ?? ""), "#141518");
    const tags = sanitizeTags(String(form.get("tags") ?? ""));
    const changelog = String(form.get("changelog") ?? "首次发布").trim().slice(0, 240) || "首次发布";
    const minAppSchema = Math.max(1, Math.min(20, Number(form.get("minAppSchema") ?? 5) || 5));
    const previewManifestObj = sanitizePreviewManifest(
      form.get("previewManifest") !== null ? String(form.get("previewManifest")) : null
    );
    const previewManifestJson = previewManifestObj ? JSON.stringify(previewManifestObj) : null;

    const themeId = slugifyThemeId(name);
    const sha256 = await sha256Hex(archiveBytes);
    const r2Key = `archives/${themeId}/r1_${sha256.slice(0, 12)}.${archiveCheck.fileExt}`;

    const previewFields = rawPreviewEntries.filter((f): f is File => f instanceof File && f.size > 0);
    const uploadedPreviews = await uploadPreviewFiles(c.env, themeId, 1, previewFields);
    if (!uploadedPreviews.ok) {
      return c.json({ error: uploadedPreviews.error }, 400);
    }

    await blobStorage.put(c.env, r2Key, archiveBytes, {
      contentType: "application/octet-stream",
      cacheControl: "public, max-age=31536000, immutable",
    });

    const nowIso = new Date().toISOString();
    const uploadEventStmt = quota.reservationId
      ? c.env.DB.prepare(`UPDATE upload_events SET theme_id = ? WHERE id = ?`).bind(themeId, quota.reservationId)
      : c.env.DB.prepare(`INSERT INTO upload_events (id, user_id, theme_id, created_at) VALUES (?, ?, ?, ?)`).bind(
          crypto.randomUUID(),
          auth.user.id,
          themeId,
          nowIso
        );

    await c.env.DB.batch([
      c.env.DB.prepare(
        `INSERT INTO themes (
           id, author_id, author_name, kind, file_ext, name, tagline, base_skin,
           accent_hex, canvas_light_hex, canvas_dark_hex, tags_json, preview_keys_json,
           preview_manifest_json, current_revision, min_app_schema, current_r2_key,
           current_file_size, current_sha256, latest_changelog, downloads, likes_count,
           status, created_at, updated_at
         ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1, ?, ?, ?, ?, ?, 0, 0, 'published', ?, ?)`
      ).bind(
        themeId,
        auth.user.id,
        auth.user.display_name,
        kind,
        archiveCheck.fileExt,
        name,
        tagline,
        baseSkin,
        accentHex,
        canvasLightHex,
        canvasDarkHex,
        JSON.stringify(tags),
        JSON.stringify(uploadedPreviews.keys),
        previewManifestJson,
        minAppSchema,
        r2Key,
        archiveBytes.byteLength,
        sha256,
        changelog,
        nowIso,
        nowIso
      ),
      c.env.DB.prepare(
        `INSERT INTO theme_revisions (id, theme_id, revision, r2_key, file_size, sha256, changelog, created_at)
         VALUES (?, ?, 1, ?, ?, ?, ?, ?)`
      ).bind(crypto.randomUUID(), themeId, r2Key, archiveBytes.byteLength, sha256, changelog, nowIso),
      uploadEventStmt,
    ]);
    committed = true;

    await rebuildAndPublishCatalog(c.env, c.req.url);

    const inserted = await c.env.DB.prepare(`SELECT * FROM themes WHERE id = ?`).bind(themeId).first<ThemeRow>();
    return c.json(
      {
        ok: true,
        theme: inserted ? rowToCatalogEntry(inserted, resolvePublicBaseUrl(c.req.url, c.env)) : null,
      },
      201
    );
  } finally {
    if (!committed) {
      await releaseDailyUploadQuota(c.env.DB, quota.reservationId);
    }
  }
});

app.post("/api/v1/themes/:id/revisions", async (c) => {
  const auth = requireAuth(c.get("user"));
  if (!auth.ok) return c.json({ error: auth.message }, auth.status);

  const themeId = c.req.param("id");
  const existing = await c.env.DB.prepare(`SELECT * FROM themes WHERE id = ?`).bind(themeId).first<ThemeRow>();
  if (!existing) return c.json({ error: "主题不存在" }, 404);
  if (existing.author_id !== auth.user.id && auth.user.role !== "admin") {
    return c.json({ error: "仅主题原作者可推送新版本" }, 403);
  }
  if (existing.status === "takedown" && auth.user.role !== "admin") {
    return c.json({ error: "该主题已被管理员下架，无法更新" }, 403);
  }

  const formRes = await parseMultipartFormWithLimit(c.req.raw);
  if (!formRes.ok) {
    return c.json({ error: formRes.error }, formRes.status);
  }
  const form = formRes.form;

  const quota = await reserveDailyUploadQuota(c.env.DB, auth.user, themeId);
  if (!quota.ok) {
    return c.json({ error: `每个账号 24 小时内最多发布/更新 ${DAILY_UPLOAD_LIMIT} 次主题` }, 429);
  }

  let committed = false;
  try {
    const rawPreviewEntries = form.getAll("previews");
    if (rawPreviewEntries.length > MAX_PREVIEW_COUNT) {
      return c.json({ error: `最多只能上传 ${MAX_PREVIEW_COUNT} 张预览图` }, 400);
    }

    const remoteIp = c.req.header("CF-Connecting-IP") ?? null;
    const turnstileToken = String(form.get("turnstileToken") ?? "");
    if (!(await verifyTurnstileIfConfigured(turnstileToken, remoteIp, c.env))) {
      return c.json({ error: "人机验证未通过" }, 400);
    }

    const kind = sanitizeResourceKind(existing.kind);
    const archiveField = form.get("archive");
    if (!(archiveField instanceof File)) {
      return c.json({ error: "请上传新版资源文件" }, 400);
    }

    const maxArchiveBytes = kind === "theme" ? MAX_QTHEME_BYTES : MAX_RESOURCE_TEXT_BYTES;
    if (archiveField.size > maxArchiveBytes) {
      return c.json(
        { error: kind === "theme" ? "主题包超过 25 MB 大小上限" : "该分类资源文件不能超过 5 MB" },
        413
      );
    }

    const archiveBytes = new Uint8Array(await archiveField.arrayBuffer());
    const archiveCheck = validateResourcePayload(archiveBytes, kind, archiveField.name || "");
    if (!archiveCheck.ok) return c.json({ error: archiveCheck.error }, 400);

    const sha256 = await sha256Hex(archiveBytes);
    const nextRevision = existing.current_revision + 1;
    const r2Key = `archives/${themeId}/r${nextRevision}_${sha256.slice(0, 12)}.${archiveCheck.fileExt}`;

    const name = String(form.get("name") ?? "").trim().slice(0, 40) || existing.name;
    const tagline = form.get("tagline") !== null ? String(form.get("tagline")).trim().slice(0, 80) : existing.tagline;
    const accentHex = form.get("accentHex")
      ? sanitizeHexColor(String(form.get("accentHex")), existing.accent_hex)
      : existing.accent_hex;
    const canvasLightHex = form.get("canvasLightHex")
      ? sanitizeHexColor(String(form.get("canvasLightHex")), existing.canvas_light_hex)
      : existing.canvas_light_hex;
    const canvasDarkHex = form.get("canvasDarkHex")
      ? sanitizeHexColor(String(form.get("canvasDarkHex")), existing.canvas_dark_hex)
      : existing.canvas_dark_hex;
    const tagsJson =
      form.get("tags") !== null ? JSON.stringify(sanitizeTags(String(form.get("tags")))) : existing.tags_json;
    const changelog = String(form.get("changelog") ?? "").trim().slice(0, 240) || `更新至 v${nextRevision}`;
    const incomingManifest =
      form.get("previewManifest") !== null ? sanitizePreviewManifest(String(form.get("previewManifest"))) : null;
    const previewManifestJson = incomingManifest
      ? JSON.stringify(incomingManifest)
      : existing.preview_manifest_json ?? null;

    let previewKeysJson = existing.preview_keys_json;
    let replacedPreviewKeys: string[] = [];
    let newlyUploadedPreviewKeys: string[] = [];
    const previewFields = rawPreviewEntries.filter((f): f is File => f instanceof File && f.size > 0);
    if (previewFields.length > 0) {
      const uploadedPreviews = await uploadPreviewFiles(c.env, themeId, nextRevision, previewFields);
      if (!uploadedPreviews.ok) return c.json({ error: uploadedPreviews.error }, 400);
      newlyUploadedPreviewKeys = uploadedPreviews.keys;
      try {
        const oldParsed = JSON.parse(existing.preview_keys_json);
        if (Array.isArray(oldParsed)) replacedPreviewKeys = oldParsed.map(String);
      } catch {
        // ignore malformed json
      }
      previewKeysJson = JSON.stringify(uploadedPreviews.keys);
    }

    await blobStorage.put(c.env, r2Key, archiveBytes, {
      contentType: "application/octet-stream",
      cacheControl: "public, max-age=31536000, immutable",
    });

    const nowIso = new Date().toISOString();
    const updateRes = await c.env.DB.prepare(
      `UPDATE themes SET
         file_ext = ?, name = ?, tagline = ?, accent_hex = ?, canvas_light_hex = ?, canvas_dark_hex = ?,
         tags_json = ?, preview_keys_json = ?, preview_manifest_json = ?, current_revision = ?, current_r2_key = ?,
         current_file_size = ?, current_sha256 = ?, latest_changelog = ?, updated_at = ?
       WHERE id = ? AND current_revision = ?`
    )
      .bind(
        archiveCheck.fileExt,
        name,
        tagline,
        accentHex,
        canvasLightHex,
        canvasDarkHex,
        tagsJson,
        previewKeysJson,
        previewManifestJson,
        nextRevision,
        r2Key,
        archiveBytes.byteLength,
        sha256,
        changelog,
        nowIso,
        themeId,
        existing.current_revision
      )
      .run();

    if ((updateRes.meta?.changes ?? 0) === 0) {
      scheduleBackground(
        c,
        blobStorage.deleteMany(c.env, [r2Key, ...newlyUploadedPreviewKeys]),
        "cleanup_conflicted_revision"
      );
      return c.json({ error: "版本并发冲突，请刷新后重试" }, 409);
    }

    const postUpdateStmts: D1PreparedStatement[] = [
      c.env.DB.prepare(
        `INSERT INTO theme_revisions (id, theme_id, revision, r2_key, file_size, sha256, changelog, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)`
      ).bind(crypto.randomUUID(), themeId, nextRevision, r2Key, archiveBytes.byteLength, sha256, changelog, nowIso),
    ];
    if (!quota.reservationId) {
      postUpdateStmts.push(
        c.env.DB.prepare(`INSERT INTO upload_events (id, user_id, theme_id, created_at) VALUES (?, ?, ?, ?)`).bind(
          crypto.randomUUID(),
          auth.user.id,
          themeId,
          nowIso
        )
      );
    }
    await c.env.DB.batch(postUpdateStmts);
    committed = true;

    await rebuildAndPublishCatalog(c.env, c.req.url);
    if (replacedPreviewKeys.length > 0) {
      scheduleBackground(c, blobStorage.deleteMany(c.env, replacedPreviewKeys), "cleanup_replaced_previews");
    }

    const updated = await c.env.DB.prepare(`SELECT * FROM themes WHERE id = ?`).bind(themeId).first<ThemeRow>();
    return c.json({
      ok: true,
      theme: updated ? rowToCatalogEntry(updated, resolvePublicBaseUrl(c.req.url, c.env)) : null,
    });
  } finally {
    if (!committed) {
      await releaseDailyUploadQuota(c.env.DB, quota.reservationId);
    }
  }
});

app.patch("/api/v1/themes/:id", async (c) => {
  const auth = requireAuth(c.get("user"));
  if (!auth.ok) return c.json({ error: auth.message }, auth.status);

  const themeId = c.req.param("id");
  const existing = await c.env.DB.prepare(`SELECT * FROM themes WHERE id = ?`).bind(themeId).first<ThemeRow>();
  if (!existing) return c.json({ error: "主题不存在" }, 404);
  if (existing.author_id !== auth.user.id && auth.user.role !== "admin") {
    return c.json({ error: "仅原作者或管理员可编辑作品信息" }, 403);
  }
  if (existing.status === "takedown" && auth.user.role !== "admin") {
    return c.json({ error: "该作品已被下架，无法修改" }, 403);
  }

  const body = (await c.req.json().catch(() => ({}))) as {
    name?: string;
    tagline?: string;
    tags?: string | string[];
  };
  const nextName =
    typeof body.name === "string" && body.name.trim().length > 0
      ? body.name.trim().slice(0, 40)
      : existing.name;
  if (nextName.length < 2) {
    return c.json({ error: "名称长度需在 2-40 字之间" }, 400);
  }
  const nextTagline =
    typeof body.tagline === "string" ? body.tagline.trim().slice(0, 80) : existing.tagline;
  const rawTags =
    Array.isArray(body.tags)
      ? body.tags.join(",")
      : typeof body.tags === "string"
        ? body.tags
        : null;
  const nextTagsJson = rawTags !== null ? JSON.stringify(sanitizeTags(rawTags)) : existing.tags_json;
  const nowIso = new Date().toISOString();

  await c.env.DB.prepare(
    `UPDATE themes SET name = ?, tagline = ?, tags_json = ?, updated_at = ? WHERE id = ?`
  )
    .bind(nextName, nextTagline, nextTagsJson, nowIso, themeId)
    .run();

  await rebuildAndPublishCatalog(c.env, c.req.url);
  const updated = await c.env.DB.prepare(`SELECT * FROM themes WHERE id = ?`).bind(themeId).first<ThemeRow>();
  return c.json({
    ok: true,
    theme: updated ? rowToCatalogEntry(updated, resolvePublicBaseUrl(c.req.url, c.env)) : null,
  });
});

app.post("/api/v1/themes/:id/previews", async (c) => {
  const auth = requireAuth(c.get("user"));
  if (!auth.ok) return c.json({ error: auth.message }, auth.status);

  const themeId = c.req.param("id");
  const existing = await c.env.DB.prepare(`SELECT * FROM themes WHERE id = ?`).bind(themeId).first<ThemeRow>();
  if (!existing) return c.json({ error: "主题不存在" }, 404);
  if (existing.author_id !== auth.user.id && auth.user.role !== "admin") {
    return c.json({ error: "仅原作者或管理员可更新预览截图" }, 403);
  }
  if (existing.status === "takedown" && auth.user.role !== "admin") {
    return c.json({ error: "该作品已被下架，无法修改" }, 403);
  }

  const formRes = await parseMultipartFormWithLimit(c.req.raw);
  if (!formRes.ok) {
    return c.json({ error: formRes.error }, formRes.status);
  }
  const form = formRes.form;

  const rawPreviewEntries = form.getAll("previews");
  if (rawPreviewEntries.length > MAX_PREVIEW_COUNT) {
    return c.json({ error: `最多只能上传 ${MAX_PREVIEW_COUNT} 张预览图` }, 400);
  }

  const previewFields = rawPreviewEntries.filter((f): f is File => f instanceof File && f.size > 0);
  if (previewFields.length === 0) {
    return c.json({ error: `请至少选择 1 张预览图（最多 ${MAX_PREVIEW_COUNT} 张）` }, 400);
  }

  const uploaded = await uploadPreviewFiles(c.env, themeId, existing.current_revision, previewFields);
  if (!uploaded.ok) {
    return c.json({ error: uploaded.error }, 400);
  }

  let oldKeys: string[] = [];
  try {
    const parsed = JSON.parse(existing.preview_keys_json);
    if (Array.isArray(parsed)) oldKeys = parsed.map(String);
  } catch {
    oldKeys = [];
  }

  const nowIso = new Date().toISOString();
  await c.env.DB.prepare(`UPDATE themes SET preview_keys_json = ?, updated_at = ? WHERE id = ?`)
    .bind(JSON.stringify(uploaded.keys), nowIso, themeId)
    .run();

  if (oldKeys.length > 0) {
    scheduleBackground(c, blobStorage.deleteMany(c.env, oldKeys), "cleanup_old_previews");
  }

  await rebuildAndPublishCatalog(c.env, c.req.url);
  const updated = await c.env.DB.prepare(`SELECT * FROM themes WHERE id = ?`).bind(themeId).first<ThemeRow>();
  return c.json({
    ok: true,
    theme: updated ? rowToCatalogEntry(updated, resolvePublicBaseUrl(c.req.url, c.env)) : null,
  });
});

app.delete("/api/v1/themes/:id", async (c) => {
  const auth = requireAuth(c.get("user"));
  if (!auth.ok) return c.json({ error: auth.message }, auth.status);

  const themeId = c.req.param("id");
  const existing = await c.env.DB.prepare(`SELECT * FROM themes WHERE id = ?`).bind(themeId).first<ThemeRow>();
  if (!existing) return c.json({ error: "主题不存在" }, 404);
  if (existing.author_id !== auth.user.id && auth.user.role !== "admin") {
    return c.json({ error: "无权删除该主题" }, 403);
  }

  const revs = await c.env.DB.prepare(`SELECT r2_key FROM theme_revisions WHERE theme_id = ?`)
    .bind(themeId)
    .all<{ r2_key: string }>();
  const r2Keys: string[] = (revs.results ?? []).map((r) => r.r2_key);
  try {
    const previews = JSON.parse(existing.preview_keys_json);
    if (Array.isArray(previews)) r2Keys.push(...previews.map(String));
  } catch {
    // ignore malformed preview json
  }

  await c.env.DB.prepare(`DELETE FROM themes WHERE id = ?`).bind(themeId).run();
  if (r2Keys.length > 0) {
    scheduleBackground(c, blobStorage.deleteMany(c.env, r2Keys), "delete_theme_blobs");
  }
  await rebuildAndPublishCatalog(c.env, c.req.url);
  return c.json({ ok: true });
});

// MARK: - Moderation (Reports & Admin Takedown)

app.post("/api/v1/themes/:id/report", async (c) => {
  if (isInviteOnlyEnabled(c.env)) {
    const auth = requireAuth(c.get("user"));
    if (!auth.ok) return c.json({ error: auth.message }, auth.status);
  }
  const themeId = c.req.param("id");
  const body: { reason?: string } = await c.req.json<{ reason?: string }>().catch(() => ({}));
  const reason = (body.reason ?? "").trim().slice(0, 200);
  if (reason.length < 2) return c.json({ error: "请简要说明举报原因" }, 400);

  const exists = await c.env.DB.prepare(`SELECT id FROM themes WHERE id = ?`).bind(themeId).first();
  if (!exists) return c.json({ error: "主题不存在" }, 404);

  const reporterIp = c.req.header("CF-Connecting-IP") ?? c.get("user")?.id ?? "anonymous";
  const reporterHash = await sha256Hex(reporterIp);

  const duplicateOpen = await c.env.DB.prepare(
    `SELECT id FROM reports WHERE theme_id = ? AND reporter_hash = ? AND status = 'open' LIMIT 1`
  )
    .bind(themeId, reporterHash)
    .first<{ id: string }>();
  if (duplicateOpen) {
    return c.json({ ok: true, message: "已收到举报，管理员将尽快处理" });
  }

  const hourCutoff = new Date(Date.now() - 60 * 60_000).toISOString();
  const hourlyQuota = await c.env.DB.prepare(
    `SELECT COUNT(*) AS cnt FROM reports WHERE reporter_hash = ? AND created_at > ?`
  )
    .bind(reporterHash, hourCutoff)
    .first<{ cnt: number }>();
  if (Number(hourlyQuota?.cnt ?? 0) >= 10) {
    return c.json({ error: "举报操作过于频繁，请稍后再试" }, 429);
  }

  await c.env.DB.prepare(
    `INSERT INTO reports (id, theme_id, reporter_hash, reason, created_at) VALUES (?, ?, ?, ?, ?)`
  )
    .bind(crypto.randomUUID(), themeId, reporterHash, reason, new Date().toISOString())
    .run();

  return c.json({ ok: true, message: "已收到举报，管理员将尽快处理" });
});

app.get("/api/v1/admin/reports", async (c) => {
  const user = c.get("user");
  if (!user || user.role !== "admin") return c.json({ error: "需要管理员权限" }, 403);

  const res = await c.env.DB.prepare(
    `SELECT r.id, r.theme_id, r.reason, r.status, r.created_at, t.name AS theme_name, t.author_name, t.status AS theme_status
     FROM reports r
     LEFT JOIN themes t ON t.id = r.theme_id
     ORDER BY r.created_at DESC LIMIT 100`
  ).all();

  return c.json({ reports: res.results ?? [] });
});

app.post("/api/v1/admin/themes/:id/takedown", async (c) => {
  const user = c.get("user");
  if (!user || user.role !== "admin") return c.json({ error: "需要管理员权限" }, 403);

  const themeId = c.req.param("id");
  const body: { reason?: string; banAuthor?: boolean } = await c.req
    .json<{ reason?: string; banAuthor?: boolean }>()
    .catch(() => ({}));
  const reason = (body.reason ?? "违反社区规范").trim().slice(0, 200);

  const theme = await c.env.DB.prepare(`SELECT author_id, preview_keys_json FROM themes WHERE id = ?`)
    .bind(themeId)
    .first<{ author_id: string; preview_keys_json: string }>();
  if (!theme) return c.json({ error: "主题不存在" }, 404);

  let previewKeysToDelete: string[] = [];
  try {
    const parsed = JSON.parse(theme.preview_keys_json);
    if (Array.isArray(parsed)) previewKeysToDelete = parsed.map(String);
  } catch {
    // ignore malformed json
  }

  const statements: D1PreparedStatement[] = [
    c.env.DB.prepare(
      `UPDATE themes SET status = 'takedown', takedown_reason = ?, preview_keys_json = '[]', updated_at = ? WHERE id = ?`
    ).bind(reason, new Date().toISOString(), themeId),
    c.env.DB.prepare(`UPDATE reports SET status = 'resolved' WHERE theme_id = ?`).bind(themeId),
  ];
  if (body.banAuthor) {
    statements.push(c.env.DB.prepare(`UPDATE users SET is_banned = 1 WHERE id = ?`).bind(theme.author_id));
  }
  await c.env.DB.batch(statements);
  if (previewKeysToDelete.length > 0) {
    scheduleBackground(c, blobStorage.deleteMany(c.env, previewKeysToDelete), "takedown_delete_previews");
  }
  await rebuildAndPublishCatalog(c.env, c.req.url);

  return c.json({ ok: true });
});

function escapeHtmlAttr(raw: string): string {
  return raw
    .replace(/&/g, "&amp;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;");
}

// Dynamic OpenGraph & Twitter Card share page for individual themes (/t/:id)
app.get("/t/:id", async (c) => {
  const themeId = c.req.param("id");
  const baseUrl = resolvePublicBaseUrl(c.req.url, c.env);
  const appName = c.env.APP_NAME || "观页主题广场";
  const indexRes = await c.env.ASSETS.fetch(new Request(new URL("/", c.req.url)));
  const html = await indexRes.text();
  const baseSecHeaders = {
    "Content-Type": "text/html; charset=utf-8",
    "X-Frame-Options": "DENY",
    "X-Content-Type-Options": "nosniff",
    "Referrer-Policy": "strict-origin-when-cross-origin",
  };

  const row = await c.env.DB.prepare(`SELECT * FROM themes WHERE id = ? AND status = 'published'`)
    .bind(themeId)
    .first<ThemeRow>();
  if (!row) {
    return new Response(html, {
      status: 200,
      headers: {
        ...baseSecHeaders,
        "Cache-Control": "public, max-age=30",
      },
    });
  }

  const entry = rowToCatalogEntry(row, baseUrl);
  const shareUrl = `${baseUrl}/t/${encodeURIComponent(entry.id)}`;
  const titleText = `${entry.name} (v${entry.revision}) · ${appName}`;
  const descText =
    (entry.tagline && entry.tagline.trim()) ||
    `${entry.author} 分享的观页主题 · 支持在观页 App 内一键下载安装`;
  const coverImage = entry.previewImages[0] ?? null;

  const ogBlock = [
    `<meta name="description" content="${escapeHtmlAttr(descText)}" />`,
    `<meta property="og:type" content="website" />`,
    `<meta property="og:site_name" content="${escapeHtmlAttr(appName)}" />`,
    `<meta property="og:title" content="${escapeHtmlAttr(titleText)}" />`,
    `<meta property="og:description" content="${escapeHtmlAttr(descText)}" />`,
    `<meta property="og:url" content="${escapeHtmlAttr(shareUrl)}" />`,
    coverImage ? `<meta property="og:image" content="${escapeHtmlAttr(coverImage)}" />` : "",
    `<meta name="twitter:card" content="${coverImage ? "summary_large_image" : "summary"}" />`,
    `<meta name="twitter:title" content="${escapeHtmlAttr(titleText)}" />`,
    `<meta name="twitter:description" content="${escapeHtmlAttr(descText)}" />`,
    coverImage ? `<meta name="twitter:image" content="${escapeHtmlAttr(coverImage)}" />` : "",
  ]
    .filter(Boolean)
    .join("\n    ");

  const withTitle = html.replace(/<title>[^<]*<\/title>/i, () => `<title>${escapeHtmlAttr(titleText)}</title>`);
  const injected = withTitle.includes("</head>")
    ? withTitle.replace("</head>", () => `    ${ogBlock}\n  </head>`)
    : `${withTitle}\n${ogBlock}`;

  return new Response(injected, {
    status: 200,
    headers: {
      ...baseSecHeaders,
      "Cache-Control": "public, max-age=60, stale-while-revalidate=300",
    },
  });
});

// Register Cloud Space Sync & Booklist Plaza routes
registerCloudAndBooklistRoutes(app);

// Fallback: serve React SPA static assets
app.all("*", (c) => c.env.ASSETS.fetch(c.req.raw));

export default app;
