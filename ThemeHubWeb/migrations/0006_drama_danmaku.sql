-- Short Drama timed danmaku layer (可开关剧友时间轴弹幕)

CREATE TABLE IF NOT EXISTS drama_danmaku (
  id TEXT PRIMARY KEY,
  series_key TEXT NOT NULL,
  episode_index INTEGER NOT NULL,
  time_sec REAL NOT NULL DEFAULT 0,
  text TEXT NOT NULL,
  color_hex TEXT NOT NULL DEFAULT '#FFFFFF',
  user_id TEXT NOT NULL,
  author_name TEXT NOT NULL,
  created_at TEXT NOT NULL,
  FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_danmaku_series_ep ON drama_danmaku(series_key, episode_index, time_sec ASC);
