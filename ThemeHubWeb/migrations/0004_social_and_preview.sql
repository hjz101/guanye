-- Social interactions (likes, comments) and lightweight interactive preview manifest

ALTER TABLE themes ADD COLUMN likes_count INTEGER NOT NULL DEFAULT 0;
ALTER TABLE themes ADD COLUMN preview_manifest_json TEXT;

CREATE TABLE IF NOT EXISTS theme_likes (
  theme_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  created_at TEXT NOT NULL,
  PRIMARY KEY (theme_id, user_id),
  FOREIGN KEY (theme_id) REFERENCES themes(id) ON DELETE CASCADE,
  FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_theme_likes_user ON theme_likes(user_id, created_at DESC);

CREATE TABLE IF NOT EXISTS theme_comments (
  id TEXT PRIMARY KEY,
  theme_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  author_name TEXT NOT NULL,
  body TEXT NOT NULL,
  created_at TEXT NOT NULL,
  FOREIGN KEY (theme_id) REFERENCES themes(id) ON DELETE CASCADE,
  FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_theme_comments_theme ON theme_comments(theme_id, created_at DESC);
