import React, { useEffect, useMemo, useState } from "react";
import {
  Check,
  Copy,
  Download,
  Flag,
  FolderUp,
  LogIn,
  LogOut,
  Moon,
  RefreshCw,
  Search,
  ShieldAlert,
  Smartphone,
  Sparkles,
  Sun,
  Trash2,
  Upload,
  X,
} from "lucide-react";
import { hubApi, type AdminReportRow, type HubConfig, type HubUser, type ThemeItem, type ThemeRevisionItem } from "./api";
import { compressPreviewImage, formatBytes, parseQThemeFile } from "./qtheme";

type TabKey = "gallery" | "mine" | "admin";

const PRESET_TAGS = ["国风", "清朗极简", "深色护眼", "二次元", "胶片复古", "含图标包"];

export default function App() {
  const [dark, setDark] = useState(() => window.matchMedia?.("(prefers-color-scheme: dark)").matches ?? false);
  const [tab, setTab] = useState<TabKey>("gallery");
  const [config, setConfig] = useState<HubConfig | null>(null);
  const [user, setUser] = useState<HubUser | null>(null);
  const [themes, setThemes] = useState<ThemeItem[]>([]);
  const [myThemes, setMyThemes] = useState<ThemeItem[]>([]);
  const [reports, setReports] = useState<AdminReportRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [banner, setBanner] = useState<string | null>(null);

  const [query, setQuery] = useState("");
  const [activeTag, setActiveTag] = useState<string | null>(null);
  const [sortBy, setSortBy] = useState<"latest" | "popular">("latest");
  const [copiedCatalog, setCopiedCatalog] = useState(false);

  const [showAuth, setShowAuth] = useState(false);
  const [showUpload, setShowUpload] = useState(false);
  const [updatingTheme, setUpdatingTheme] = useState<ThemeItem | null>(null);
  const [selectedTheme, setSelectedTheme] = useState<ThemeItem | null>(null);
  const [selectedRevisions, setSelectedRevisions] = useState<ThemeRevisionItem[]>([]);

  useEffect(() => {
    document.documentElement.dataset.theme = dark ? "dark" : "light";
  }, [dark]);

  const loadAll = async () => {
    setLoading(true);
    try {
      const [cfg, me, list] = await Promise.all([hubApi.getConfig(), hubApi.getMe(), hubApi.listThemes(false)]);
      setConfig(cfg);
      setUser(me.user);
      setThemes(list.themes);
      if (me.user) {
        const mine = await hubApi.listThemes(true).catch(() => ({ themes: [] }));
        setMyThemes(mine.themes);
        if (me.user.role === "admin") {
          const rep = await hubApi.listReports().catch(() => ({ reports: [] }));
          setReports(rep.reports);
        }
      } else {
        setMyThemes([]);
        setReports([]);
      }
    } catch (e) {
      setBanner(e instanceof Error ? e.message : "加载失败");
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    void loadAll();
  }, []);

  const catalogUrl = `${config?.baseUrl || window.location.origin}/catalog.json`;

  const allTags = useMemo(() => {
    const set = new Set<string>(PRESET_TAGS);
    for (const t of themes) for (const tag of t.tags) set.add(tag);
    return Array.from(set);
  }, [themes]);

  const filteredThemes = useMemo(() => {
    const q = query.trim().toLowerCase();
    const list = themes.filter((t) => {
      if (activeTag && !t.tags.includes(activeTag)) return false;
      if (!q) return true;
      return (
        t.name.toLowerCase().includes(q) ||
        t.tagline.toLowerCase().includes(q) ||
        t.author.toLowerCase().includes(q) ||
        t.tags.some((tag) => tag.toLowerCase().includes(q))
      );
    });
    return [...list].sort((a, b) =>
      sortBy === "popular" ? b.downloads - a.downloads : b.updatedAt.localeCompare(a.updatedAt)
    );
  }, [themes, query, activeTag, sortBy]);

  const openDetail = async (theme: ThemeItem) => {
    setSelectedTheme(theme);
    setSelectedRevisions([]);
    try {
      const detail = await hubApi.getThemeDetail(theme.id);
      setSelectedTheme(detail.theme);
      setSelectedRevisions(detail.revisions);
    } catch {
      // keep summary item
    }
  };

  const buildDeepLink = (theme: ThemeItem) =>
    `guanye://theme/install?catalog=${encodeURIComponent(catalogUrl)}&id=${encodeURIComponent(theme.id)}`;

  const copyCatalogUrl = async () => {
    await navigator.clipboard.writeText(catalogUrl);
    setCopiedCatalog(true);
    setTimeout(() => setCopiedCatalog(false), 1800);
  };

  const handleLogout = async () => {
    await hubApi.logout();
    setUser(null);
    setMyThemes([]);
    setTab("gallery");
    setBanner("已退出登录");
  };

  return (
    <div className="app-shell">
      <header className="glass-bar">
        <div className="brand">
          <div className="brand-mark">观</div>
          <div>
            <div className="brand-title">{config?.appName || "观页主题广场"}</div>
            <div className="brand-sub">.qtheme 在线浏览 · 一键导入 · 持续更新</div>
          </div>
        </div>

        <nav className="nav-pills">
          <button className={`nav-pill ${tab === "gallery" ? "active" : ""}`} onClick={() => setTab("gallery")}>
            <Sparkles size={14} /> 主题广场
          </button>
          {user && (
            <button className={`nav-pill ${tab === "mine" ? "active" : ""}`} onClick={() => setTab("mine")}>
              <FolderUp size={14} /> 我的主题 ({myThemes.length})
            </button>
          )}
          {user?.role === "admin" && (
            <button className={`nav-pill ${tab === "admin" ? "active" : ""}`} onClick={() => setTab("admin")}>
              <ShieldAlert size={14} /> 治理 ({reports.filter((r) => r.status === "open").length})
            </button>
          )}
        </nav>

        <div className="actions-row">
          <button className="btn btn-icon" onClick={() => setDark((d) => !d)} title="切换浅色/深色">
            {dark ? <Sun size={16} /> : <Moon size={16} />}
          </button>
          <button
            className="btn btn-primary"
            onClick={() => (user ? setShowUpload(true) : setShowAuth(true))}
          >
            <Upload size={15} /> 发布主题
          </button>
          {user ? (
            <button className="btn" onClick={handleLogout} title={user.email ?? user.displayName}>
              <LogOut size={15} /> {user.displayName}
            </button>
          ) : (
            <button className="btn" onClick={() => setShowAuth(true)}>
              <LogIn size={15} /> 登录
            </button>
          )}
        </div>
      </header>

      <div className="catalog-url-box">
        <div>
          <strong>App 订阅源地址：</strong>
          <code>{catalogUrl}</code>
        </div>
        <button className="btn" onClick={copyCatalogUrl}>
          {copiedCatalog ? <Check size={14} /> : <Copy size={14} />}
          {copiedCatalog ? "已复制源地址" : "复制给观页 App"}
        </button>
      </div>

      {banner && <div className="notice-banner">{banner}</div>}

      {tab === "gallery" && (
        <>
          <div className="hero-controls">
            <div className="search-box">
              <Search size={16} color="var(--ink-muted)" />
              <input
                value={query}
                onChange={(e) => setQuery(e.target.value)}
                placeholder="搜索主题名、作者或标签…"
              />
            </div>
            <div className="actions-row">
              <button className={`tag-chip ${sortBy === "latest" ? "active" : ""}`} onClick={() => setSortBy("latest")}>
                最新更新
              </button>
              <button className={`tag-chip ${sortBy === "popular" ? "active" : ""}`} onClick={() => setSortBy("popular")}>
                最多下载
              </button>
              <button className="btn btn-icon" onClick={() => void loadAll()} title="刷新广场">
                <RefreshCw size={15} />
              </button>
            </div>
          </div>

          <div className="tags-strip">
            <button className={`tag-chip ${activeTag === null ? "active" : ""}`} onClick={() => setActiveTag(null)}>
              全部 ({themes.length})
            </button>
            {allTags.map((tag) => (
              <button
                key={tag}
                className={`tag-chip ${activeTag === tag ? "active" : ""}`}
                onClick={() => setActiveTag(activeTag === tag ? null : tag)}
              >
                {tag}
              </button>
            ))}
          </div>

          {loading ? (
            <div className="empty-state">正在载入主题广场…</div>
          ) : filteredThemes.length === 0 ? (
            <div className="empty-state">
              暂无匹配主题，点击右上角「发布主题」上传你的第一个 `.qtheme` 吧。
            </div>
          ) : (
            <div className="theme-grid">
              {filteredThemes.map((theme) => (
                <article key={theme.id} className="theme-card" onClick={() => void openDetail(theme)}>
                  <div className="card-preview">
                    {theme.previewImages[0] ? (
                      <img src={theme.previewImages[0]} alt={theme.name} loading="lazy" />
                    ) : (
                      <div
                        className="palette-fallback"
                        style={{
                          background: `linear-gradient(135deg, ${theme.canvasLightHex}, ${theme.canvasDarkHex})`,
                        }}
                      >
                        <span
                          style={{
                            alignSelf: "flex-start",
                            padding: "4px 10px",
                            borderRadius: 999,
                            background: theme.accentHex,
                            color: "#fff",
                            fontSize: 12,
                            fontWeight: 600,
                          }}
                        >
                          {theme.baseSkin}
                        </span>
                        <span style={{ color: "#fff", fontSize: 18, fontWeight: 700, textShadow: "0 2px 10px rgba(0,0,0,.35)" }}>
                          {theme.name}
                        </span>
                      </div>
                    )}
                    <span className="rev-badge">v{theme.revision}</span>
                  </div>
                  <div className="card-body">
                    <div className="card-title-row">
                      <h3 className="card-title">{theme.name}</h3>
                      <div className="swatch-dots">
                        <span className="swatch-dot" style={{ background: theme.canvasLightHex }} />
                        <span className="swatch-dot" style={{ background: theme.canvasDarkHex }} />
                        <span className="swatch-dot" style={{ background: theme.accentHex }} />
                      </div>
                    </div>
                    <p className="card-tagline">{theme.tagline || "自定义液态玻璃主题"}</p>
                    <div className="card-meta">
                      <span>by {theme.author}</span>
                      <span>
                        {theme.downloads} 次下载 · {formatBytes(theme.fileSizeBytes)}
                      </span>
                    </div>
                  </div>
                </article>
              ))}
            </div>
          )}
        </>
      )}

      {tab === "mine" && user && (
        <div style={{ marginTop: 20 }}>
          {myThemes.length === 0 ? (
            <div className="empty-state">你还没有发布主题，点击「发布主题」上传 `.qtheme`。</div>
          ) : (
            <div className="theme-grid">
              {myThemes.map((t) => (
                <div key={t.id} className="theme-card" style={{ cursor: "default" }}>
                  <div className="card-body">
                    <div className="card-title-row">
                      <h3 className="card-title">
                        {t.name} <small style={{ color: "var(--ink-muted)" }}>v{t.revision}</small>
                      </h3>
                      <span style={{ fontSize: 12, color: t.status === "takedown" ? "#d93829" : "var(--accent)" }}>
                        {t.status === "takedown" ? "已下架" : "已上架"}
                      </span>
                    </div>
                    <p className="card-tagline">{t.changelog}</p>
                    <div className="card-meta">
                      <span>{t.downloads} 次下载</span>
                      <span>{formatBytes(t.fileSizeBytes)}</span>
                    </div>
                    <div className="actions-row" style={{ marginTop: 10 }}>
                      <button className="btn btn-primary" onClick={() => setUpdatingTheme(t)}>
                        <Upload size={14} /> 推送新版本
                      </button>
                      <button
                        className="btn btn-danger"
                        onClick={async () => {
                          if (!confirm(`确认删除主题「${t.name}」？`)) return;
                          await hubApi.deleteTheme(t.id);
                          setBanner(`已删除「${t.name}」`);
                          await loadAll();
                        }}
                      >
                        <Trash2 size={14} /> 删除
                      </button>
                    </div>
                  </div>
                </div>
              ))}
            </div>
          )}
        </div>
      )}

      {tab === "admin" && user?.role === "admin" && (
        <div style={{ marginTop: 20 }} className="form-stack">
          {reports.length === 0 ? (
            <div className="empty-state">暂无举报记录。</div>
          ) : (
            reports.map((r) => (
              <div key={r.id} className="catalog-url-box">
                <div>
                  <strong>{r.theme_name ?? r.theme_id}</strong>（作者：{r.author_name ?? "未知"} · 状态：
                  {r.theme_status ?? "已删"}）
                  <div style={{ marginTop: 4 }}>举报原因：{r.reason}</div>
                </div>
                {r.theme_status === "published" && (
                  <div className="actions-row">
                    <button
                      className="btn btn-danger"
                      onClick={async () => {
                        await hubApi.takedownTheme(r.theme_id, r.reason, false);
                        setBanner("已下架该主题并刷新 catalog.json");
                        await loadAll();
                      }}
                    >
                      仅下架主题
                    </button>
                    <button
                      className="btn btn-danger"
                      onClick={async () => {
                        if (!confirm("确认下架主题并封禁作者账号？")) return;
                        await hubApi.takedownTheme(r.theme_id, r.reason, true);
                        setBanner("已下架并封禁作者");
                        await loadAll();
                      }}
                    >
                      下架并封禁作者
                    </button>
                  </div>
                )}
              </div>
            ))
          )}
        </div>
      )}

      {showAuth && (
        <AuthModal
          githubEnabled={config?.githubOAuthEnabled ?? false}
          onClose={() => setShowAuth(false)}
          onSignedIn={async (u) => {
            setUser(u);
            setShowAuth(false);
            setBanner(`欢迎回来，${u.displayName}`);
            await loadAll();
          }}
        />
      )}

      {showUpload && (
        <ThemeUploadModal
          mode="create"
          onClose={() => setShowUpload(false)}
          onDone={async (item) => {
            setShowUpload(false);
            setBanner(`主题「${item.name}」v${item.revision} 已发布上线，观页 App 内可直接下载！`);
            await loadAll();
          }}
        />
      )}

      {updatingTheme && (
        <ThemeUploadModal
          mode="update"
          existing={updatingTheme}
          onClose={() => setUpdatingTheme(null)}
          onDone={async (item) => {
            setUpdatingTheme(null);
            setBanner(`主题「${item.name}」已更新至 v${item.revision}，已安装用户可在观页内一键更新！`);
            await loadAll();
          }}
        />
      )}

      {selectedTheme && (
        <div className="modal-backdrop" onClick={() => setSelectedTheme(null)}>
          <div className="modal-panel" onClick={(e) => e.stopPropagation()}>
            <div className="modal-header">
              <div>
                <h2>
                  {selectedTheme.name} <small style={{ color: "var(--accent)" }}>v{selectedTheme.revision}</small>
                </h2>
                <div className="brand-sub">
                  作者：{selectedTheme.author} · {formatBytes(selectedTheme.fileSizeBytes)} · {selectedTheme.downloads}{" "}
                  次下载
                </div>
              </div>
              <button className="btn btn-icon" onClick={() => setSelectedTheme(null)}>
                <X size={16} />
              </button>
            </div>

            {selectedTheme.previewImages.length > 0 && (
              <div className="preview-strip" style={{ marginBottom: 16 }}>
                {selectedTheme.previewImages.map((src, i) => (
                  <img key={src} src={src} alt={`${selectedTheme.name} 预览 ${i + 1}`} />
                ))}
              </div>
            )}

            <p style={{ marginTop: 0, color: "var(--ink-secondary)", lineHeight: 1.6 }}>
              {selectedTheme.tagline || "自定义液态玻璃主题"}
            </p>

            <div className="tags-strip" style={{ marginBottom: 16 }}>
              {selectedTheme.tags.map((t) => (
                <span key={t} className="tag-chip">
                  {t}
                </span>
              ))}
            </div>

            <div className="actions-row" style={{ flexWrap: "wrap", marginBottom: 18 }}>
              <a className="btn btn-primary" href={buildDeepLink(selectedTheme)}>
                <Smartphone size={15} /> 在观页 App 中安装
              </a>
              <a className="btn" href={selectedTheme.downloadURL}>
                <Download size={15} /> 下载 .qtheme
              </a>
              <button
                className="btn"
                onClick={async () => {
                  const reason = prompt("请简要说明举报原因（如侵权、违规图片、包损坏等）：");
                  if (!reason || reason.trim().length < 2) return;
                  const res = await hubApi.reportTheme(selectedTheme.id, reason.trim());
                  setBanner(res.message);
                }}
              >
                <Flag size={14} /> 举报
              </button>
            </div>

            <div>
              <strong style={{ fontSize: 13.5 }}>版本更新日志</strong>
              <div className="form-stack" style={{ marginTop: 10 }}>
                {(selectedRevisions.length > 0
                  ? selectedRevisions
                  : [
                      {
                        revision: selectedTheme.revision,
                        changelog: selectedTheme.changelog,
                        fileSizeBytes: selectedTheme.fileSizeBytes,
                        sha256: selectedTheme.sha256,
                        createdAt: selectedTheme.updatedAt,
                      },
                    ]
                ).map((rev) => (
                  <div
                    key={rev.revision}
                    style={{
                      padding: "10px 12px",
                      borderRadius: 12,
                      background: "var(--bg)",
                      border: "1px solid var(--border)",
                      fontSize: 13,
                    }}
                  >
                    <div style={{ display: "flex", justifyContent: "space-between", fontWeight: 600 }}>
                      <span>v{rev.revision}</span>
                      <span style={{ color: "var(--ink-muted)", fontWeight: 400 }}>
                        {new Date(rev.createdAt).toLocaleDateString("zh-CN")} · {formatBytes(rev.fileSizeBytes)}
                      </span>
                    </div>
                    <div style={{ marginTop: 4, color: "var(--ink-secondary)" }}>{rev.changelog}</div>
                  </div>
                ))}
              </div>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

function AuthModal({
  githubEnabled,
  onClose,
  onSignedIn,
}: {
  githubEnabled: boolean;
  onClose: () => void;
  onSignedIn: (user: HubUser) => Promise<void>;
}) {
  const [email, setEmail] = useState("");
  const [code, setCode] = useState("");
  const [displayName, setDisplayName] = useState("");
  const [step, setStep] = useState<"email" | "verify">("email");
  const [hint, setHint] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  const sendOtp = async () => {
    setBusy(true);
    setHint(null);
    try {
      const res = await hubApi.sendOtp(email);
      setStep("verify");
      setHint(res.devCode ? `${res.message}（验证码：${res.devCode}）` : res.message);
    } catch (e) {
      setHint(e instanceof Error ? e.message : "发送失败");
    } finally {
      setBusy(false);
    }
  };

  const verify = async () => {
    setBusy(true);
    setHint(null);
    try {
      const res = await hubApi.verifyOtp(email, code, displayName);
      await onSignedIn(res.user);
    } catch (e) {
      setHint(e instanceof Error ? e.message : "验证失败");
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-panel" style={{ maxWidth: 440 }} onClick={(e) => e.stopPropagation()}>
        <div className="modal-header">
          <h2>登录 / 注册创作者账号</h2>
          <button className="btn btn-icon" onClick={onClose}>
            <X size={16} />
          </button>
        </div>

        <div className="form-stack">
          {githubEnabled && (
            <a className="btn" style={{ justifyContent: "center", padding: "10px 14px" }} href="/api/v1/auth/github">
              使用 GitHub 一键登录
            </a>
          )}

          <div className="field">
            <label>邮箱地址</label>
            <input
              type="email"
              value={email}
              disabled={step === "verify"}
              onChange={(e) => setEmail(e.target.value)}
              placeholder="name@example.com"
            />
          </div>

          {step === "verify" && (
            <>
              <div className="field">
                <label>6 位数字验证码</label>
                <input value={code} onChange={(e) => setCode(e.target.value)} placeholder="123456" maxLength={6} />
              </div>
              <div className="field">
                <label>作者昵称（首次注册生效）</label>
                <input
                  value={displayName}
                  onChange={(e) => setDisplayName(e.target.value)}
                  placeholder="留空默认使用邮箱前缀"
                />
              </div>
            </>
          )}

          {hint && <div className="notice-banner" style={{ marginTop: 0 }}>{hint}</div>}

          <div className="actions-row" style={{ justifyContent: "flex-end" }}>
            {step === "email" ? (
              <button className="btn btn-primary" disabled={busy || !email.includes("@")} onClick={() => void sendOtp()}>
                {busy ? "发送中…" : "发送邮箱验证码"}
              </button>
            ) : (
              <>
                <button className="btn" onClick={() => setStep("email")}>
                  换邮箱
                </button>
                <button className="btn btn-primary" disabled={busy || code.length < 6} onClick={() => void verify()}>
                  {busy ? "验证中…" : "验证并登录"}
                </button>
              </>
            )}
          </div>
        </div>
      </div>
    </div>
  );
}

function ThemeUploadModal({
  mode,
  existing,
  onClose,
  onDone,
}: {
  mode: "create" | "update";
  existing?: ThemeItem;
  onClose: () => void;
  onDone: (item: ThemeItem) => Promise<void>;
}) {
  const [archiveFile, setArchiveFile] = useState<File | null>(null);
  const [previewFiles, setPreviewFiles] = useState<File[]>([]);
  const [name, setName] = useState(existing?.name ?? "");
  const [tagline, setTagline] = useState(existing?.tagline ?? "");
  const [tagsText, setTagsText] = useState(existing?.tags.join(", ") ?? "清朗极简");
  const [changelog, setChangelog] = useState(mode === "update" ? "" : "首次发布");
  const [accentHex, setAccentHex] = useState(existing?.accentHex ?? "#B43E32");
  const [canvasLightHex, setCanvasLightHex] = useState(existing?.canvasLightHex ?? "#F7F5F0");
  const [canvasDarkHex, setCanvasDarkHex] = useState(existing?.canvasDarkHex ?? "#141518");
  const [baseSkin, setBaseSkin] = useState(existing?.baseSkin ?? "pureGlass");
  const [minAppSchema, setMinAppSchema] = useState(existing?.minAppSchema ?? 5);
  const [parseNote, setParseNote] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  const onSelectArchive = async (file: File | undefined) => {
    if (!file) return;
    setError(null);
    try {
      const meta = await parseQThemeFile(file);
      setArchiveFile(file);
      if (mode === "create" || !name) setName(meta.name);
      if (mode === "create" && meta.tagline) setTagline(meta.tagline);
      setAccentHex(meta.accentHex);
      setCanvasLightHex(meta.canvasLightHex);
      setCanvasDarkHex(meta.canvasDarkHex);
      setBaseSkin(meta.baseSkin);
      setMinAppSchema(meta.schemaVersion);
      setParseNote(
        `已解析 ${file.name}（${formatBytes(file.size)} · Schema v${meta.schemaVersion} · ${meta.iconCount} 个自定义图标槽位）`
      );
    } catch (e) {
      setArchiveFile(null);
      setError(e instanceof Error ? e.message : "解析 .qtheme 失败");
    }
  };

  const onSelectPreviews = async (files: FileList | null) => {
    if (!files) return;
    setError(null);
    try {
      const compressed: File[] = [];
      for (const f of Array.from(files).slice(0, 4)) {
        compressed.push(await compressPreviewImage(f));
      }
      setPreviewFiles(compressed);
    } catch (e) {
      setError(e instanceof Error ? e.message : "预览图处理失败");
    }
  };

  const submit = async () => {
    if (!archiveFile) {
      setError("请先选择 .qtheme 主题包");
      return;
    }
    setBusy(true);
    setError(null);
    try {
      const form = new FormData();
      form.append("archive", archiveFile);
      form.append("name", name.trim());
      form.append("tagline", tagline.trim());
      form.append("tags", tagsText);
      form.append("changelog", changelog.trim() || (mode === "update" ? "常规优化与修复" : "首次发布"));
      form.append("accentHex", accentHex);
      form.append("canvasLightHex", canvasLightHex);
      form.append("canvasDarkHex", canvasDarkHex);
      form.append("baseSkin", baseSkin);
      form.append("minAppSchema", String(minAppSchema));
      for (const p of previewFiles) form.append("previews", p);

      const res =
        mode === "update" && existing
          ? await hubApi.pushRevision(existing.id, form)
          : await hubApi.publishTheme(form);
      await onDone(res.theme);
    } catch (e) {
      setError(e instanceof Error ? e.message : "上传失败");
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-panel" onClick={(e) => e.stopPropagation()}>
        <div className="modal-header">
          <h2>{mode === "update" ? `推送新版 · ${existing?.name} (→ v${(existing?.revision ?? 0) + 1})` : "发布新主题"}</h2>
          <button className="btn btn-icon" onClick={onClose}>
            <X size={16} />
          </button>
        </div>

        <div className="form-stack">
          <label className="dropzone">
            <input
              type="file"
              accept=".qtheme,.zip"
              style={{ display: "none" }}
              onChange={(e) => void onSelectArchive(e.target.files?.[0])}
            />
            <div style={{ fontWeight: 600 }}>点击选择 .qtheme 主题包（上限 25 MB）</div>
            <div className="brand-sub" style={{ marginTop: 4 }}>
              浏览器将自动解析 theme.json 并回填主题名与色板
            </div>
          </label>
          {parseNote && <div className="notice-banner" style={{ marginTop: 0 }}>{parseNote}</div>}

          <div className="field">
            <label>主题名称</label>
            <input value={name} onChange={(e) => setName(e.target.value)} placeholder="例如：寒梅映雪" />
          </div>

          <div className="field">
            <label>一句话简介</label>
            <input value={tagline} onChange={(e) => setTagline(e.target.value)} placeholder="宣纸红梅 · 浅深双模液态玻璃" />
          </div>

          <div className="field">
            <label>标签（逗号分隔，最多 6 个）</label>
            <input value={tagsText} onChange={(e) => setTagsText(e.target.value)} placeholder="国风, 浅色优先, 含图标包" />
          </div>

          <div className="field">
            <label>{mode === "update" ? "本次更新日志（App 内用户更新前可见）" : "版本说明"}</label>
            <textarea
              rows={2}
              value={changelog}
              onChange={(e) => setChangelog(e.target.value)}
              placeholder="例如：优化深色模式底栏对比度，补齐伴读图标"
            />
          </div>

          <div className="field">
            <label>预览截图（可选，最多 4 张，自动压成 WebP）</label>
            <input type="file" accept="image/*" multiple onChange={(e) => void onSelectPreviews(e.target.files)} />
            {previewFiles.length > 0 && (
              <div className="brand-sub" style={{ marginTop: 6 }}>
                已准备 {previewFiles.length} 张 WebP 预览图（共{" "}
                {formatBytes(previewFiles.reduce((s, f) => s + f.size, 0))}）
              </div>
            )}
          </div>

          {error && (
            <div className="notice-banner" style={{ marginTop: 0, color: "#d93829" }}>
              {error}
            </div>
          )}

          <div className="actions-row" style={{ justifyContent: "flex-end" }}>
            <button className="btn" onClick={onClose}>
              取消
            </button>
            <button className="btn btn-primary" disabled={busy || !archiveFile || !name.trim()} onClick={() => void submit()}>
              {busy ? "上传发布中…" : mode === "update" ? "发布新版本" : "立即上架"}
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}
