-- Add hashed client IP to auth_otps for per-IP rate limiting

ALTER TABLE auth_otps ADD COLUMN ip_hash TEXT;
CREATE INDEX IF NOT EXISTS idx_auth_otps_ip_time ON auth_otps(ip_hash, created_at DESC);
