# 观页主题广场 (`ThemeHubWeb`)

单 Cloudflare Worker 全栈架构（**Workers Static Assets + Hono API + D1 SQLite + KV / R2**），零出口流量费，支持注册上传 `.qtheme`、在线预览、作者推新版更新与观页 iOS App 内一键安装/更新。

> 存储自动适配：默认使用 Workers KV（`STORAGE_KV`，免费层 1 GB、单文件上限 25 MiB）；若账号已在 Cloudflare Dashboard 开通 R2，只需在 `wrangler.jsonc` 添加 `r2_buckets`（binding 名 `BUCKET`），Worker 会自动优先切换至 R2。

## 本地运行

```bash
cd ThemeHubWeb
npm install
npm run db:migrate:local
npm run dev
```

未配置 `RESEND_API_KEY` 时，邮箱验证码接口会直接返回 `devCode` 供本地测试。

## 一键部署到 Cloudflare（绑自定义域名）

1. 登录 Cloudflare（`npx wrangler login` 或通过 Cloudflare 插件登录）。
2. 创建 D1 数据库与 R2 存储桶：
   ```bash
   npx wrangler d1 create guanye-theme-hub-db
   npx wrangler r2 bucket create guanye-theme-hub-files
   ```
   将返回的 `database_id` 写入 `wrangler.jsonc`。
3. 在 `wrangler.jsonc` 配置：
   - `PUBLIC_BASE_URL`：你的自定义域名（如 `https://themes.yourdomain.com`）
   - `ADMIN_EMAILS`：你的管理员邮箱（用于治理举报与一键下架）
   - 添加 `routes`: `[{ "pattern": "themes.yourdomain.com", "custom_domain": true }]`
4. 应用线上数据库迁移并配置可选密钥：
   ```bash
   npm run db:migrate:remote
   npx wrangler secret put SMTP_PASS               # QQ 邮箱 SMTP 授权码（推荐：直连 smtp.qq.com:465 TLS）
   npx wrangler secret put RESEND_API_KEY          # 或选 Resend 发码（免费层 3000 封/月）
   npx wrangler secret put GITHUB_CLIENT_ID        # 可选：GitHub OAuth
   npx wrangler secret put GITHUB_CLIENT_SECRET    # 可选：GitHub OAuth
   npx wrangler secret put TURNSTILE_SECRET_KEY    # 可选：防刷人机验证
   ```
5. 构建并发布：
   ```bash
   npm run deploy
   ```
