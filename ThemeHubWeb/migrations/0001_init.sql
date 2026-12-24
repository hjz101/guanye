-- Guanye Theme Hub D1 Schema v1

CREATE TABLE IF NOT EXISTS users (
  id TEXT PRIMARY KEY,
  email TEXT UNIQUE,
  github_id TEXT UNIQUE,
  display_name TEXT NOT NULL,
  avatar_url TEXT,
  role TEXT NOT NULL DEFAULT 'user', -- 'user' | 'admin'
  is_banned INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS auth_otps (
  id TEXT PRIMARY KEY,
  email TEXT NOT NULL,
  code_hash TEXT NOT NULL,
  expires_at TEXT NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0,
  consumed INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_auth_otps_email ON auth_otps(email, created_at DESC);

CREATE TABLE IF NOT EXISTS sessions (
  token_hash TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  expires_at TEXT NOT NULL,
  created_at TEXT NOT NULL,
  FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_sessions_user ON sessions(user_id);

CREATE TABLE IF NOT EXISTS themes (
  id TEXT PRIMARY KEY,
  author_id TEXT NOT NULL,
  author_name TEXT NOT NULL,
  name TEXT NOT NULL,
  tagline TEXT NOT NULL DEFAULT '',
  base_skin TEXT NOT NULL DEFAULT 'pureGlass',
  accent_hex TEXT NOT NULL DEFAULT '#B43E32',
  canvas_light_hex TEXT NOT NULL DEFAULT '#F7F5F0',
  canvas_dark_hex TEXT NOT NULL DEFAULT '#141518',
  tags_json TEXT NOT NULL DEFAULT '[]',
  preview_keys_json TEXT NOT NULL DEFAULT '[]',
  current_revision INTEGER NOT NULL DEFAULT 1,
  min_app_schema INTEGER NOT NULL DEFAULT 5,
  current_r2_key TEXT NOT NULL,
  current_file_size INTEGER NOT NULL DEFAULT 0,
  current_sha256 TEXT NOT NULL,
  latest_changelog TEXT NOT NULL DEFAULT '首次发布',
  downloads INTEGER NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'published', -- 'published' | 'takedown'
  takedown_reason TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  FOREIGN KEY (author_id) REFERENCES users(id)
);
CREATE INDEX IF NOT EXISTS idx_themes_status_updated ON themes(status, updated_at DESC);
CREATE INDEX IF NOT EXISTS idx_themes_author ON themes(author_id, updated_at DESC);

CREATE TABLE IF NOT EXISTS theme_revisions (
  id TEXT PRIMARY KEY,
  theme_id TEXT NOT NULL,
  revision INTEGER NOT NULL,
  r2_key TEXT NOT NULL,
  file_size INTEGER NOT NULL,
  sha256 TEXT NOT NULL,
  changelog TEXT NOT NULL DEFAULT '',
  created_at TEXT NOT NULL,
  UNIQUE(theme_id, revision),
  FOREIGN KEY (theme_id) REFERENCES themes(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_revisions_theme ON theme_revisions(theme_id, revision DESC);

CREATE TABLE IF NOT EXISTS upload_events (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  theme_id TEXT NOT NULL,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_upload_events_user_time ON upload_events(user_id, created_at DESC);

CREATE TABLE IF NOT EXISTS reports (
  id TEXT PRIMARY KEY,
  theme_id TEXT NOT NULL,
  reporter_hash TEXT NOT NULL,
  reason TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'open', -- 'open' | 'resolved' | 'dismissed'
  created_at TEXT NOT NULL,
  FOREIGN KEY (theme_id) REFERENCES themes(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_reports_status ON reports(status, created_at DESC);
