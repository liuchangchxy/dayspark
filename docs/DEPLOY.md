# Deployment Guide / 部署指南

Optional self-hosted DaySpark sync server (Docker + Docker Compose, e.g. on a NAS). DaySpark is local-first and prefers bring-your-own storage (WebDAV / S3-compatible object storage); see Section 8 below and [`cloud-sync-providers.md`](cloud-sync-providers.md).
可选的自托管 DaySpark 同步后端（Docker + Docker Compose，适用于 NAS 等常开设备）。DaySpark 为本地优先，同步首选自备存储（WebDAV / S3 兼容对象存储），详见下文第 8 节与 [`cloud-sync-providers.md`](cloud-sync-providers.md)。

All state lives inside the `dayspark-data` volume: the SQLite file `/data/dayspark.db` plus attachment blobs in `/data/attachments` (`ATTACHMENT_DIR`, pinned in the image). Backing up the volume backs up both — a db-only copy restores rows whose attachment files are gone.
全部数据都在 `dayspark-data` 卷里：SQLite 文件 `/data/dayspark.db`，以及 `/data/attachments` 里的附件文件（`ATTACHMENT_DIR`，镜像里已固定）。备份该卷即备份两者 —— 只拷数据库会恢复出「有行、没文件」的附件。

---

## 1. Generate a JWT secret / 生成 JWT 密钥

The server refuses to start without a non-default `JWT_SECRET` (both in Docker where `REQUIRE_JWT_SECRET=1` is pinned, and for direct local launches). Only local non-Docker development can opt out with `ALLOW_INSECURE_DEV_SECRET=1`; when `REQUIRE_JWT_SECRET=1`, that escape hatch is ignored.
服务端在缺失或使用默认 `JWT_SECRET` 时拒绝启动（Docker 内固定 `REQUIRE_JWT_SECRET=1`，本地直接启动也默认拒绝）。仅非 Docker 本地开发可显式设置 `ALLOW_INSECURE_DEV_SECRET=1` 放行；当 `REQUIRE_JWT_SECRET=1` 时该开发开关无效。

```bash
openssl rand -hex 32
```

Put it in `server/.env` (gitignored — never commit it):
写入 `server/.env`（已被 gitignore，切勿提交）：

```bash
cd server
cp .env.example .env
# edit .env → JWT_SECRET=<output of openssl rand -hex 32>
```

Rotating the secret later invalidates every access/refresh token — all users just log in again.
后续更换密钥会使所有令牌失效 —— 用户重新登录即可。

---

## 2. Deploy with Compose / 用 Compose 部署（NAS）

Prerequisites / 前置条件： Docker with the Compose plugin（`docker compose version` 可用），and the DaySpark repo on the device / 并将仓库放到设备上：

```bash
git clone https://github.com/liuchangchxy/dayspark.git
cd dayspark/server
cp .env.example .env   # fill JWT_SECRET (section 1) / 填入第 1 节的密钥
docker compose up -d --build
```

Verify / 验证：

```bash
curl http://<nas-ip>:8787/health
# {"ok":true,"version":"0.1.0"}
docker compose ps        # STATUS should show (healthy) / 应显示 (healthy)
```

Then in the app: **Settings → Server URL** = `http://<nas-ip>:8787`（局域网内）, log in.
应用内：**设置 → 服务器地址** 填 `http://<nas-ip>:8787`，登录。

### First-time registration / 首次注册

Open self-registration is disabled by default (`ALLOW_OPEN_REGISTER=0`). If you already have an account in the `dayspark-data` volume, keep it disabled and just log in. For a brand-new server with no accounts yet:
开放注册默认关闭（`ALLOW_OPEN_REGISTER=0`）。若 `dayspark-data` 卷中已有账号，保持关闭直接登录即可；若为全新空库，按以下三步创建首个账号：

1. Temporarily set `ALLOW_OPEN_REGISTER=1` in `server/.env` and apply it: `docker compose up -d`.
   临时在 `server/.env` 中设置 `ALLOW_OPEN_REGISTER=1`，执行 `docker compose up -d` 重建容器。
2. Register your account in the app (**Settings → Server URL**) or via `POST /auth/register`.
   在应用内（或调用 `POST /auth/register`）完成注册。
3. Immediately set `ALLOW_OPEN_REGISTER=0` (or remove the line) and run `docker compose up -d` again.
   完成后立即改回 `ALLOW_OPEN_REGISTER=0`（或删掉该行），再次执行 `docker compose up -d`。

`docker-compose.yml` exposes port **8787**, mounts the `dayspark-data` volume at `/data`, pins `REQUIRE_JWT_SECRET=1`, injects `JWT_SECRET` from `server/.env` (compose itself errors out if missing), and forwards `ALLOW_OPEN_REGISTER`, `TRUSTED_PROXIES`, `MAX_USER_ATTACHMENT_BYTES`, rate-limit, and SSE cap variables (empty optional values fall back to server defaults).
`docker-compose.yml` 映射 **8787** 端口、挂载 `dayspark-data` 卷到 `/data`、固定 `REQUIRE_JWT_SECRET=1`、从 `server/.env` 注入 `JWT_SECRET`（缺失时 compose 直接报错），并透传 `ALLOW_OPEN_REGISTER`、`TRUSTED_PROXIES`、`MAX_USER_ATTACHMENT_BYTES` 及限流/SSE 配额变量（可选项留空时回退服务端默认值）。

---

## 3. Reverse proxy + SSE / 反向代理与 SSE

The client keeps an SSE stream open (`GET /sync/stream`) for invalidation push. Any buffering reverse proxy would delay or batch those events — nginx must be told not to buffer.
客户端通过 SSE 长连接（`GET /sync/stream`）接收失效推送；反代若缓冲会导致推送延迟/合并 —— nginx 必须关闭缓冲。

The server already sends `X-Accel-Buffering: no` on the SSE response, which nginx honors per-response; belt-and-braces, also disable buffering in the site config:
服务端已在 SSE 响应上发送 `X-Accel-Buffering: no`（nginx 会按响应遵守）；保险起见站点配置里再关一次缓冲：

Open DCR (`POST /oauth/register`) is anonymous and runs argon2 password hashing per registration — put it behind a per-IP rate limit, and cap every body at the server's own 256KB ceiling (except `/attachments`, raised to 25MB to match `maxAttachmentBytes`). Declare the limit zone in the `http` context (`/etc/nginx/nginx.conf` or a file under `conf.d/` — `limit_req_zone` is not valid inside `server {}`); the rate is scoped to `/oauth/register` only (a whole-server `5r/m` would starve sync/SSE traffic from real users):
Open DCR（`POST /oauth/register`）匿名可达且每次注册都跑 argon2 密码哈希 —— 必须按 IP 限流，并在反代处把请求体封顶到服务端同款 256KB（`/attachments` 例外，放宽至 25MB 以对齐 `maxAttachmentBytes`）。`limit_req_zone` 必须声明在 `http` 上下文（`/etc/nginx/nginx.conf` 或 `conf.d/` 下的文件，不能写在 `server {}` 里）；速率只作用于 `/oauth/register`（整站 `5r/m` 会饿死真实用户的 sync/SSE 流量）：

```nginx
# http context / http 上下文
limit_req_zone $binary_remote_addr zone=dcr:10m rate=5r/m;
```

```nginx
server {
    server_name sync.example.com;

    # match the in-app 256KB body cap (readBodyBytes) at the proxy too
    # / 与服务端 readBodyBytes 256KB 上限对齐，超限在反代直接拒
    client_max_body_size 256k;

    # Open DCR only: anonymous + argon2 per registration → tight limit
    # here, everything else unthrottled (already authenticated/body-capped)
    # / 只限 Open DCR：匿名 + 每次注册跑 argon2；其余端点已有鉴权与体上限
    location = /oauth/register {
        limit_req zone=dcr burst=5 nodelay;

        proxy_pass http://127.0.0.1:8787;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        # Single-layer proxy: overwrite X-Forwarded-For instead of appending
        # $proxy_add_x_forwarded_for so clients cannot inject fake left-hand IPs.
        proxy_set_header X-Forwarded-For $remote_addr;
        proxy_set_header X-Forwarded-Proto $scheme;
    }

    # Attachment uploads: match the server-side maxAttachmentBytes (25 MiB)
    # ceiling on POST /attachments/upload instead of the 256KB default.
    # / 附件端点：与服务端 POST /attachments/upload 的 maxAttachmentBytes（25 MiB）对齐
    location /attachments {
        client_max_body_size 25m;

        proxy_pass http://127.0.0.1:8787;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $remote_addr;
        proxy_set_header X-Forwarded-Proto $scheme;
    }

    location / {
        proxy_pass http://127.0.0.1:8787;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $remote_addr;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header Connection "";

        # SSE: never buffer the invalidation stream / SSE 失效流禁止缓冲
        proxy_buffering off;
        proxy_cache off;
        chunked_transfer_encoding on;

        # heartbeat every 25s; generous read timeout for the open stream
        # / 心跳 25s 一次，长连接读超时放宽
        proxy_read_timeout 1h;
        proxy_send_timeout 1h;
    }
}
```

If a health check or monitor probes `/health` through the proxy it works unchanged; only `/sync/stream` needs the settings above（`/health` 经反代照常可用，仅 `/sync/stream` 需要上述配置）.

`/auth/register`, `/auth/login` (including unknown-email dummy verification) and `/oauth/register` are all anonymous password-hashing entry points. Put the `/auth/*` prefix and `/oauth/register` behind per-IP rate limits at the proxy too, similar to the `dcr` zone above; do not rate-limit the whole site (it would starve sync/SSE traffic).

### In-app security defaults (Scheme A) / 应用层安全默认值（方案 A）

In addition to reverse-proxy rules, the server enforces conservative in-app defaults out of the box (no client protocol changes required):
除反代规则外，服务端内置以下保守默认值（零协议破坏，客户端无需改动）：

- **Open registration (`ALLOW_OPEN_REGISTER`)**: defaults to `0` (`POST /auth/register` returns `403` with the standard `{"error":{"code":"registration_disabled","message":"open registration is disabled"}}` envelope before body parsing or argon2 hashing). Set `ALLOW_OPEN_REGISTER=1` only when intentionally accepting new sign-ups.
  开放注册默认关闭（`POST /auth/register` 在读 body 与 argon2 计算前返回 `403` 与 `error.code = "registration_disabled"`）；仅显式 `ALLOW_OPEN_REGISTER=1` 时放开。
- **Non-default `JWT_SECRET`**: required on startup by default (empty, whitespace-only, or the legacy dev string are rejected). `REQUIRE_JWT_SECRET=1` (set in `server/Dockerfile` and `server/docker-compose.yml`) always takes precedence; `ALLOW_INSECURE_DEV_SECRET=1` works only outside `REQUIRE_JWT_SECRET=1` for local dev.
  默认强制非空且非默认 `JWT_SECRET`；`REQUIRE_JWT_SECRET=1`（Dockerfile 与 docker-compose 已固定）优先拒绝，`ALLOW_INSECURE_DEV_SECRET=1` 仅非 `REQUIRE_JWT_SECRET=1` 本地开发可用。
- **In-memory sliding-window rate limits** (keyed by client IP — by default the server **ignores `X-Forwarded-For`** and uses the direct connection peer IP from `shelf.io.connection_info`, falling back to `unknown` when unavailable; only when `TRUSTED_PROXIES` explicitly lists comma-separated IP/CIDR entries and the direct peer matches does it read `X-Forwarded-For` right-to-left, failing closed to the peer IP on malformed entries; over-limit returns `429`, `error.code = "rate_limited"`, and `Retry-After` seconds):

  | Route | Env var | Default limit | Window |
  | --- | --- | --- | --- |
  | `POST /auth/register` | `RATE_LIMIT_REGISTER_PER_HOUR` | `5` | `1h` |
  | `POST /auth/login` | `RATE_LIMIT_LOGIN_PER_MIN` | `10` | `1m` |
  | `POST /auth/refresh` | `RATE_LIMIT_REFRESH_PER_MIN` | `30` | `1m` |
  | `POST /oauth/register` | `RATE_LIMIT_OAUTH_REGISTER_PER_MIN` | `5` | `1m` |

  For a single-layer reverse proxy, overwrite `X-Forwarded-For` with `$remote_addr` (do not append `$proxy_add_x_forwarded_for`) and set `TRUSTED_PROXIES` to the proxy's peer IP/CIDR as seen by the server (never `0.0.0.0/0`). Invalid `TRUSTED_PROXIES` entries fail fast on startup. Reverse-proxy rate limiting remains recommended as defense in depth.
  单层反代请用 `$remote_addr` 覆写 `X-Forwarded-For`（不要追加 `$proxy_add_x_forwarded_for`），并将 `TRUSTED_PROXIES` 设为服务端实际看到的反代对端 IP/网段（勿填 `0.0.0.0/0`）。非法 `TRUSTED_PROXIES` 会在启动时 fail-fast。仍建议配合反代限流做纵深防御。
- **SSE connection caps** on `GET /sync/stream` (over-limit returns `429`, `error.code = "rate_limited"`, `Retry-After: 5`, without attaching or leaking a stream):
  - `SSE_MAX_CONNECTIONS` (default `100`): global concurrent stream cap.
  - `SSE_MAX_CONNECTIONS_PER_USER` (default `5`): per-user concurrent stream cap.
- **Per-account attachment quota (`MAX_USER_ATTACHMENT_BYTES`)**: default `1073741824` (1 GiB); unset, empty, `0`, negative or non-numeric values fall back to the default. Enforced atomically per user on `POST /attachments/upload` (single-file cap remains 25 MiB): over-quota uploads run one per-user orphan-blob sweep before returning `413` with the standard `validation` envelope and keeping remaining files. Capacity is released by `DELETE /attachments/<ref>`, by applied `attachment` deletes or `serverFileRef` replacements in `POST /sync/push` (when no other active `attachment` record references the same ref), and by grace-period-guarded orphan sweeps (`ATTACHMENT_ORPHAN_GRACE_SECONDS`, default `3600`s / 1h; periodic sweep via `ATTACHMENT_ORPHAN_SWEEP_INTERVAL_SECONDS`, default `21600`s / 6h, `0` disables the timer). Before enabling `ALLOW_OPEN_REGISTER=1` on a public deployment, keep this quota enabled (and add reverse-proxy limits as defense in depth).
  单账号附件磁盘配额 `MAX_USER_ATTACHMENT_BYTES`（默认 `1073741824` 即 1 GiB；未设、空、`0`、负数或非法值回退默认值）。`POST /attachments/upload` 按账号原子检查（单文件 25 MiB 上限不变），超额前会先执行一次按用户孤儿 blob 回收，仍超额则返回 `413` 标准 `validation` 信封并保留有效文件；容量可通过 `DELETE /attachments/<ref>`、`POST /sync/push` 中已应用的 `attachment` 删除或 `serverFileRef` 覆盖（无其他活跃记录引用时）以及带保护宽限期的孤儿回收（`ATTACHMENT_ORPHAN_GRACE_SECONDS` 默认 `3600` 秒 / 1h；周期扫描 `ATTACHMENT_ORPHAN_SWEEP_INTERVAL_SECONDS` 默认 `21600` 秒 / 6h，`0` 关闭定时扫描）释放。公网开启 `ALLOW_OPEN_REGISTER=1` 前应保持配额启用（并建议配合反代限流）。

Put TLS in front (section 4's `tailscale serve`, or certbot + the block above).
TLS 终止见第 4 节（`tailscale serve`）或 certbot + 上面的配置。

---

## 4. Access from outside the home (Tailscale) / 出门访问（Tailscale）

Do **not** port-forward 8787 to the public internet. Use a tailnet instead:
**不要**把 8787 直接映射到公网；用 tailnet（WireGuard 全 mesh）访问：

1. Install Tailscale on the NAS and on every client device（NAS 与每台客户端设备安装 Tailscale）, `tailscale up`, all in the same tailnet / 加入同一 tailnet.
2. Pick one / 二选一：
   - **Plain（局域网式）**: app Server URL = `http://100.x.y.z:8787`（NAS 的 tailnet IP）— traffic is encrypted by WireGuard / 流量由 WireGuard 加密，应用填 http 即可。
   - **TLS + stable hostname（推荐）**: on the NAS run `tailscale serve --bg http://127.0.0.1:8787`, then the app uses `https://<nas-machine>.<tailnet>.ts.net` — automatic证书, works through any NAT / 自动签证书、穿 NAT。
3. `tailscale serve` terminates TLS and forwards to the container on loopback — the compose port mapping can then stay LAN-only if you also firewall 8787（可选加固）。

Clients outside the home just keep Tailscale connected; sync behaves exactly as on the LAN.
出门时保持 Tailscale 连接即可，同步行为与局域网一致。

---

## 5. Backup / 备份

Stop → copy → start（停服拷贝最稳妥，包含可能存在的 `-wal`/`-shm` 文件）:

```bash
cd server
docker compose stop
docker run --rm -v dayspark-data:/data -v "$PWD":/backup alpine \
  tar czf "/backup/dayspark-db-$(date +%Y%m%d-%H%M).tar.gz" -C /data .
docker compose start
```

The archive holds `dayspark.db` (+ `-wal`/`-shm`) and `attachments/` — that is the entire server state（压缩包里的 `dayspark.db` 与 `attachments/` 即服务端全部状态）. Copy it off-device（再拷到别处做异地备份）.

## 6. Restore / 恢复

```bash
cd server
docker compose stop
docker run --rm -v dayspark-data:/data -v "$PWD":/backup alpine \
  tar xzf /backup/dayspark-db-YYYYMMDD-HHMM.tar.gz -C /data
docker compose start
curl http://<nas-ip>:8787/health   # {"ok":true,...}
```

Convergence is **not** unconditional. Pull is watermark-based: everything at or below a client's stored cursor counts as already seen, and pull only returns `seq > cursor` — a client whose cursor sits **ahead of the restored head** would therefore pull nothing, forever.
收敛**并非**无条件。pull 按水位线增量：客户端游标及以下视为已见过，pull 只返回 `seq > 游标` —— 游标**高于恢复后 head** 的客户端会永远拉不到数据。

What covers you / 兜底如下：

- **SSE initial-head self-heal / SSE 初始 head 自愈** — every SSE connection's first `{"cursor":N}` frame is the server head at connect time; when it lands **below** the client's stored cursor (server restored/rewound), the client resets its cursor to that head and re-rounds from there. Clients whose stored cursor is ahead of the restore **auto-reset** on their next connection. / 每条 SSE 连接的首个 `{"cursor":N}` 帧即连接时的服务端 head；若它**低于**客户端已存游标（服务端被恢复/回卷），客户端把游标回卷到该 head 并从那里重新同步。游标超前于恢复点的客户端会在下次连接时**自动复位**。
- **Still stalled → logout + login / 仍停滞 → 退出后重新登录** — a login whose server/user differs from the stored sync identity (`last_sync_identity`) clears the cursor, snapshots and row sync state, re-baselining the device against the restored dataset; for identity-same devices the self-heal above covers the rewind, no logout needed. / 登录身份（服务器/用户）与已存同步身份不同时，会清空游标、快照与行同步状态，按恢复后的数据集整体重建基线；同身份设备由上述自愈覆盖，无需退出重登。
- **Prefer fresh-enough backups / 尽量恢复足够新的备份** — when possible, restore a backup **no older than the least-recently-synced device**; edits made after the backup exist only on clients and re-propagate on their next push. / 尽量恢复**不早于最久未同步设备**的备份；备份之后的编辑只存在于客户端，会在该设备下次 push 时重新传播。

## 7. Update / 升级

```bash
cd dayspark && git pull         # or rsync new sources / 或同步新源码
cd server && docker compose up -d --build
```

Rebuild replaces the image; the `dayspark-data` volume is untouched, so data survives（重建只换镜像，`dayspark-data` 卷不受影响，数据保留）. Schema migrations run automatically at startup（schema 迁移在启动时自动执行）.

---

## 8. BYO Cloud Storage (WebDAV / S3) Self-Test Matrix / 自备存储（WebDAV / S3）自测矩阵

DaySpark defaults to local-first storage and prefers bring-your-own **WebDAV / S3-compatible** object storage for centerless sync; the self-hosted server in Sections 1–7 is optional. Background scheduling (`WorkManager` / `BGAppRefreshTask`) applies **only** to the self-hosted server — activating a cloud-drive source automatically cancels and skips background wake-ups (`lib/domain/sync/background_sync.dart`, `lib/domain/providers/background_sync_provider.dart`).

DaySpark 默认本地优先，无中心同步首选自备 **WebDAV / S3 兼容对象存储**；第 1–7 节的自托管 Server 为可选模式。后台调度（`WorkManager` / `BGAppRefreshTask`）**仅**服务自托管 Server——启用云盘源时会自动取消并跳过后台唤醒。

- **Single-document transport / 单文档传输**：WebDAV defaults to `/dayspark/state.json`; S3 defaults to `<prefix>/dayspark/state.json` (or `dayspark/state.json` when prefix is empty). Retries up to `maxMergeRetries = 3` on `CloudPreconditionFailed` (`lib/domain/sync/cloud/cloud_sync_engine.dart`).
- **E2E encryption / 端到端加密**：Optional, configured via a sync passphrase (PBKDF2-HMAC-SHA256, default `120000` iterations, AES-256-GCM) or raw 32-byte key (`base64:` / `hex:`). Leaving it blank stores **plaintext JSON**. When the remote document is encrypted, a missing or wrong passphrase/key fails closed (`CloudDecryptionException`) without overwriting the remote object (`lib/domain/sync/cloud/cloud_state_cipher.dart`).
- **Local baseline / 本地基线**：`S3Backend` uses `aws_signature_v4` and enables pre-write `HEAD` ETag check by default (`verifyEtagBeforeWrite = true`) alongside `If-Match` / `If-None-Match: *`; local `moto 5.2.7` verified native conditional writes (see `cloud-sync-providers.md` §6). **No real cloud vendor API has been integration-tested yet.**

### 8.1 S3-compatible providers / S3 兼容云厂商矩阵

| 厂商 | 状态 | ETag 返回（GET/PUT/HEAD） | 过期条件写拒绝（412/409） | 冲突重合并 | 双端收敛 | `forcePathStyle` 注意点 |
| --- | --- | --- | --- | --- | --- | --- |
| AWS S3 | 未验证（需真实凭据授权后逐家联调） | 未验证 | 未验证 | 未验证 | 未验证 | 未验证；需确认区域端点与路径/虚拟主机样式 |
| Cloudflare R2 | 未验证（需真实凭据授权后逐家联调） | 未验证 | 未验证 | 未验证 | 未验证 | 未验证；需确认自定义/S3 API 端点样式 |
| 阿里云 OSS | 未验证（需真实凭据授权后逐家联调） | 未验证 | 未验证 | 未验证 | 未验证 | 未验证；需实测是否强制虚拟主机样式 |
| 腾讯 COS | 未验证（需真实凭据授权后逐家联调） | 未验证 | 未验证 | 未验证 | 未验证 | 未验证；需实测是否强制虚拟主机样式 |
| 七牛 Kodo | 未验证（需真实凭据授权后逐家联调） | 未验证 | 未验证 | 未验证 | 未验证 | 未验证；需实测是否强制虚拟主机样式 |

> **`forcePathStyle` 实现现状**：配置层 `CloudS3Config` 支持 `forcePathStyle`（默认 `true`，即路径样式 `https://endpoint/bucket/key`；设为 `false` 为虚拟主机样式 `https://bucket.endpoint/key`，见 `lib/domain/sync/cloud/cloud_s3_config.dart`）。提交 `5c7c8f78` 起设置页（`lib/ui/r9/pages/settings/account_settings.dart`）已提供 S3 高级「路径样式访问」开关（默认开启，读取/测试连接/保存/清除全链路生效，清除配置后重置为默认开启）；若某厂商要求虚拟主机样式，在设置页关闭该开关后完成 UI 联调。另注意：`verifyEtagBeforeWrite = true` 仅缩小忽略条件头网关的并发窗口，不能替代服务端原子 `If-Match` / `If-None-Match`。

### 8.2 WebDAV providers / WebDAV 服务矩阵

优先级：**Nextcloud（首选）→ 坚果云（其次）→ AList（仅作兼容参考）**。

| 服务端 | 优先级 | 状态 | ETag 返回（GET/PUT/HEAD） | 过期条件写拒绝（412） | 冲突重合并 | 双端收敛 | 备注 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Nextcloud | 首选 | 未验证（需真实实例/凭据联调） | 未验证 | 未验证 | 未验证 | 未验证 | — |
| 坚果云 | 其次 | 未验证（需真实账号/应用密码联调） | 未验证 | 未验证 | 未验证 | 未验证 | — |
| AList | 兼容参考 | 未验证（需真实实例/凭据联调） | 未验证 | 未验证 | 未验证 | 未验证 | 仅作兼容参考，具体行为依底层存储挂载而异，未实测 |

### 8.3 Acceptance checklist per provider / 逐家联调验收项

- [ ] **ETag**：`GET` 与 `PUT`（或 `PUT` 后回查 `HEAD`）均返回非空 ETag；若服务端省略 ETag，客户端必须拒绝盲写（`webdav_backend.dart` / `s3_backend.dart`）。
- [ ] **过期条件写拒绝**：使用过期 ETag 发 `If-Match`、或对已存在对象发 `If-None-Match: *`，服务端应拒绝覆盖（WebDAV 判定 `412`；S3 判定 `412` 或 `409`）。
- [ ] **冲突重合并**：双端离线改动同一文档后先后同步，触发 `CloudPreconditionFailed` 后自动重读、字段级 LWW 重合并并重新写入（`maxMergeRetries = 3`）。
- [ ] **双端收敛**：覆盖新增、修改、软删（tombstone）与端到端加密文档；校验两轮同步后双端结果一致，且缺失/错误口令不覆盖远端密文。
- [ ] **`forcePathStyle`（仅 S3）**：记录目标厂商实际所需的 URL 样式（`true` 路径样式 / `false` 虚拟主机样式），并在设置页对应切换「路径样式访问」开关后复验。

