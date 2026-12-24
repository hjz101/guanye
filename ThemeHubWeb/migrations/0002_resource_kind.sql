-- Add resource category (`kind`) and archive extension (`file_ext`) to themes table

ALTER TABLE themes ADD COLUMN kind TEXT NOT NULL DEFAULT 'theme';
ALTER TABLE themes ADD COLUMN file_ext TEXT NOT NULL DEFAULT 'qtheme';
CREATE INDEX IF NOT EXISTS idx_themes_kind_status_updated ON themes(kind, status, updated_at DESC);
