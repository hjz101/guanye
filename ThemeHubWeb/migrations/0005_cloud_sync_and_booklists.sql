-- Cloud Space cross-device sync snapshots & Booklist Plaza (书荒广场)

CREATE TABLE IF NOT EXISTS cloud_sync_snapshots (
  user_id TEXT PRIMARY KEY,
  r2_key TEXT NOT NULL,
  device_name TEXT NOT NULL DEFAULT '',
  schema_version INTEGER NOT NULL DEFAULT 1,
  payload_bytes INTEGER NOT NULL DEFAULT 0,
  sha256 TEXT NOT NULL,
  summary_json TEXT NOT NULL DEFAULT '{}',
  updated_at TEXT NOT NULL,
  FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS booklists (
  id TEXT PRIMARY KEY,
  author_id TEXT NOT NULL,
  author_name TEXT NOT NULL,
  title TEXT NOT NULL,
  tagline TEXT NOT NULL DEFAULT '',
  tags_json TEXT NOT NULL DEFAULT '[]',
  items_json TEXT NOT NULL DEFAULT '[]',
  books_count INTEGER NOT NULL DEFAULT 0,
  likes_count INTEGER NOT NULL DEFAULT 0,
  imports_count INTEGER NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'published',
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  FOREIGN KEY (author_id) REFERENCES users(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_booklists_updated ON booklists(status, updated_at DESC);
CREATE INDEX IF NOT EXISTS idx_booklists_likes ON booklists(status, likes_count DESC, updated_at DESC);
CREATE INDEX IF NOT EXISTS idx_booklists_author ON booklists(author_id, updated_at DESC);

CREATE TABLE IF NOT EXISTS booklist_likes (
  booklist_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  created_at TEXT NOT NULL,
  PRIMARY KEY (booklist_id, user_id),
  FOREIGN KEY (booklist_id) REFERENCES booklists(id) ON DELETE CASCADE,
  FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_booklist_likes_user ON booklist_likes(user_id, created_at DESC);
